/** HTTP API server. Zero runtime dependencies (Node built-ins only). */
import { createServer, type Server } from "node:http";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { createReadStream, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { basename, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { config, ensureDirs, paths } from "./config.ts";
import { initDb, type Db } from "./db.ts";
import { Router } from "./http/router.ts";
import { HttpError, assertString, clientIp, openSse, readJson, readRawBody, sendJson } from "./http/respond.ts";
import { authenticate, loginUser, logout, purgeExpiredSessions, registerUser } from "./security/auth.ts";
import { maskSecret, sealSecret } from "./security/crypto.ts";
import { rateLimit } from "./security/rateLimit.ts";
import { isProviderKind } from "./providers/adapters.ts";
import { listModelsLive, providerCatalog, testProvider } from "./providers/manager.ts";
import { providerStatus } from "./providers/registry.ts";
import { chatStream } from "./providers/manager.ts";
import { COMMANDS, commandGroups } from "./commands/registry.ts";
import { autocomplete, parseCommand } from "./commands/parser.ts";
import { executeCommand } from "./commands/executor.ts";
import { getSetting, setSetting, allSettings } from "./settings.ts";
import {
  buildTree,
  copyPath,
  createProject,
  deletePath,
  detectToolchain,
  exportProjectZip,
  getProject,
  grepFiles,
  listArtifacts,
  listDir,
  listProjects,
  projectRoot,
  readTextFile,
  renamePath,
  searchFiles,
  writeTextFile,
} from "./workspace/projects.ts";
import { classifyCommand, runSandboxed } from "./terminal/sandbox.ts";
import { runGit } from "./git/run.ts";
import { fetchPublicPage } from "./browser/fetchPage.ts";
import {
  approveTask,
  cancelTask,
  createTask,
  getTask,
  isAgentRole,
  listTasks,
  runTask,
} from "./agents/orchestrator.ts";
import { audit, newId, now } from "./db.ts";
import { estimateTokens } from "./providers/types.ts";

const execFileAsync = promisify(execFile);

interface Body {
  [key: string]: unknown;
}

function obj(body: unknown): Body {
  if (!body || typeof body !== "object" || Array.isArray(body)) {
    throw new HttpError(400, "validation_error", "Body must be a JSON object");
  }
  return body as Body;
}

function str(body: Body, key: string, max = 4096): string {
  return assertString(body[key], key, max);
}

function optStr(body: Body, key: string, max = 4096): string | undefined {
  const value = body[key];
  if (value === undefined || value === null) return undefined;
  if (typeof value !== "string") throw new HttpError(400, "validation_error", `${key} must be a string`);
  if (value.length > max) throw new HttpError(400, "validation_error", `${key} is too long`);
  return value;
}

export interface BuiltServer {
  server: Server;
  db: Db;
}

export function buildServer(opts: { dbFile?: string } = {}): BuiltServer {
  ensureDirs();
  const db = initDb(opts.dbFile);
  purgeExpiredSessions(db);

  const router = new Router((req) => authenticate(db, req));

  /* --------------------------------- public -------------------------------- */
  router.get(
    "/api/health",
    (ctx) => {
      sendJson(ctx.res, 200, {
        status: "ok",
        service: "antigravity-ai-backend",
        version: "1.0.0",
        node: process.versions.node,
        time: new Date().toISOString(),
      });
    },
    { auth: false },
  );

  router.post("/api/auth/register", async (ctx) => {
    rateLimit(`register:${ctx.ip}`, 5, 60_000);
    const body = obj(ctx.body);
    const email = str(body, "email", 254);
    const password = str(body, "password", 1024);
    const displayName = optStr(body, "displayName", 80);
    const user = registerUser(db, email, password, displayName);
    const session = loginUser(db, email, password, ctx.ip);
    audit(db, user.id, "auth.register", { email: user.email }, ctx.ip);
    sendJson(ctx.res, 201, { token: session.token, expiresAt: session.expiresAt, user });
  }, { auth: false });

  router.post("/api/auth/login", (ctx) => {
    rateLimit(`login:${ctx.ip}`, 10, 60_000);
    const body = obj(ctx.body);
    const session = loginUser(db, str(body, "email", 254), str(body, "password", 1024), ctx.ip);
    audit(db, session.user.id, "auth.login", null, ctx.ip);
    sendJson(ctx.res, 200, session);
  }, { auth: false });

  router.post("/api/auth/logout", (ctx) => {
    logout(db, ctx.token);
    audit(db, ctx.user?.id ?? null, "auth.logout", null, ctx.ip);
    sendJson(ctx.res, 200, { ok: true });
  });

  router.get("/api/auth/me", (ctx) => {
    sendJson(ctx.res, 200, { user: ctx.user, settings: allSettings(db, ctx.user!.id) });
  });

  /* -------------------------------- providers ------------------------------ */
  router.get("/api/providers", (ctx) => {
    sendJson(ctx.res, 200, { providers: providerCatalog(db, ctx.user!.id) });
  });

  router.put("/api/providers/:kind", (ctx) => {
    const kind = ctx.params.kind!;
    if (!isProviderKind(kind)) throw new HttpError(400, "validation_error", `Unknown provider: ${kind}`);
    const body = obj(ctx.body);
    const userId = ctx.user!.id;
    const existing = db
      .prepare("SELECT * FROM providers WHERE user_id = ? AND kind = ?")
      .get(userId, kind) as Record<string, unknown> | undefined;

    const apiKey = optStr(body, "apiKey", 8192);
    const label = optStr(body, "label", 80) ?? (existing?.label as string | undefined) ?? kind;
    const baseUrl = optStr(body, "baseUrl", 500) ?? (existing?.base_url as string | null) ?? null;
    const defaultModel = optStr(body, "defaultModel", 200) ?? (existing?.default_model as string | null) ?? null;
    const accountId = optStr(body, "accountId", 200) ?? (existing?.account_id as string | null) ?? null;
    const enabled = body.enabled === undefined ? 1 : body.enabled ? 1 : 0;

    let cipher = (existing?.api_key_cipher as string | null) ?? null;
    let hint = (existing?.key_hint as string | null) ?? null;
    if (apiKey === "") {
      cipher = null;
      hint = null;
    } else if (apiKey) {
      cipher = sealSecret(apiKey);
      hint = maskSecret(apiKey);
    }

    db.prepare(
      `INSERT INTO providers (user_id, kind, label, base_url, default_model, api_key_cipher, key_hint, account_id, enabled, created_at, updated_at)
       VALUES (?,?,?,?,?,?,?,?,?,?,?)
       ON CONFLICT(user_id, kind) DO UPDATE SET
         label = excluded.label, base_url = excluded.base_url, default_model = excluded.default_model,
         api_key_cipher = excluded.api_key_cipher, key_hint = excluded.key_hint,
         account_id = excluded.account_id, enabled = excluded.enabled, updated_at = excluded.updated_at`,
    ).run(userId, kind, label, baseUrl, defaultModel, cipher, hint, accountId, enabled, now(), now());
    audit(db, userId, "provider.upsert", { kind, enabled, hasKey: Boolean(cipher) }, ctx.ip);
    sendJson(ctx.res, 200, { provider: providerStatus(db, userId, kind) });
  });

  router.del("/api/providers/:kind", (ctx) => {
    const kind = ctx.params.kind!;
    db.prepare("DELETE FROM providers WHERE user_id = ? AND kind = ?").run(ctx.user!.id, kind);
    audit(db, ctx.user!.id, "provider.delete", { kind }, ctx.ip);
    sendJson(ctx.res, 200, { ok: true });
  });

  router.post("/api/providers/:kind/test", async (ctx) => {
    const kind = ctx.params.kind!;
    if (!isProviderKind(kind)) throw new HttpError(400, "validation_error", `Unknown provider: ${kind}`);
    const result = await testProvider(db, ctx.user!.id, kind);
    sendJson(ctx.res, 200, result);
  });

  router.get("/api/models", async (ctx) => {
    const kind = ctx.url.searchParams.get("kind") ?? "gemini";
    if (!isProviderKind(kind)) throw new HttpError(400, "validation_error", `Unknown provider: ${kind}`);
    const models = await listModelsLive(db, ctx.user!.id, kind);
    sendJson(ctx.res, 200, { kind, ...models });
  });

  /* ---------------------------------- chat --------------------------------- */
  router.post("/api/chat/stream", async (ctx) => {
    const body = obj(ctx.body);
    const rawMessages = body.messages;
    if (!Array.isArray(rawMessages) || rawMessages.length === 0) {
      throw new HttpError(400, "validation_error", "messages array is required");
    }
    const messages = rawMessages.slice(-50).map((m) => {
      const msg = m as { role?: unknown; content?: unknown };
      const role = msg.role;
      if (role !== "system" && role !== "user" && role !== "assistant") {
        throw new HttpError(400, "validation_error", "Invalid message role");
      }
      if (typeof msg.content !== "string") throw new HttpError(400, "validation_error", "Message content must be a string");
      return { role, content: msg.content.slice(0, 100_000) };
    });
    const projectId = optStr(body, "projectId", 64) ?? null;
    if (projectId) getProject(db, ctx.user!.id, projectId);
    const providerRaw = optStr(body, "provider", 32);
    if (providerRaw && !isProviderKind(providerRaw)) throw new HttpError(400, "validation_error", "Invalid provider");
    const model = optStr(body, "model", 200);
    const allowFallback = body.allowFallback !== false;

    const lastUser = [...messages].reverse().find((m) => m.role === "user");
    if (lastUser) {
      db.prepare(
        "INSERT INTO messages (id, user_id, project_id, role, content, created_at) VALUES (?,?,?,?,?,?)",
      ).run(newId(), ctx.user!.id, projectId, "user", lastUser.content, now());
    }

    const send = openSse(ctx.res);
    const controller = new AbortController();
    ctx.res.on("close", () => controller.abort());
    let text = "";
    let provider = "unknown";
    let modelUsed = "unknown";
    let tokensIn = 0;
    let tokensOut = 0;
    try {
      send("meta", { status: "streaming" });
      for await (const event of chatStream(db, ctx.user!.id, {
        messages,
        provider: providerRaw as never,
        model,
        allowFallback,
        signal: controller.signal,
        temperature: getSetting<number>(db, ctx.user!.id, "temperature", 0.5),
        maxTokens: getSetting<number>(db, ctx.user!.id, "max_tokens", 1200),
      })) {
        provider = event.provider;
        modelUsed = event.model;
        if (event.chunk.type === "text") {
          text += event.chunk.text;
          send("delta", { text: event.chunk.text, provider, model: modelUsed });
        } else if (event.chunk.type === "usage") {
          tokensIn = Math.max(tokensIn, event.chunk.tokensIn);
          tokensOut = Math.max(tokensOut, event.chunk.tokensOut);
        }
      }
      db.prepare(
        "INSERT INTO messages (id, user_id, project_id, role, content, provider, model, tokens_in, tokens_out, created_at) VALUES (?,?,?,?,?,?,?,?,?,?)",
      ).run(newId(), ctx.user!.id, projectId, "assistant", text, provider, modelUsed, tokensIn, tokensOut, now());
      db.prepare(
        "INSERT INTO usage_events (id, user_id, provider, model, tokens_in, tokens_out, created_at) VALUES (?,?,?,?,?,?,?)",
      ).run(newId(), ctx.user!.id, provider, modelUsed, tokensIn || estimateTokens(JSON.stringify(messages)), tokensOut || estimateTokens(text), now());
      send("done", { provider, model: modelUsed, chars: text.length, tokensIn, tokensOut });
    } catch (err) {
      send("error", { message: err instanceof Error ? err.message : "stream failed" });
    } finally {
      ctx.res.end();
    }
  });

  router.get("/api/chat/messages", (ctx) => {
    const projectId = ctx.url.searchParams.get("projectId");
    const rows = db
      .prepare(
        "SELECT id, role, content, provider, model, created_at AS createdAt FROM messages WHERE user_id = ? AND project_id IS ? ORDER BY created_at ASC LIMIT 500",
      )
      .all(ctx.user!.id, projectId);
    sendJson(ctx.res, 200, { messages: rows });
  });

  /* -------------------------------- commands ------------------------------- */
  router.get("/api/commands", (ctx) => {
    const q = ctx.url.searchParams.get("q") ?? "";
    const suggestions = q ? autocomplete(q, 50) : undefined;
    sendJson(ctx.res, 200, {
      total: COMMANDS.length,
      groups: commandGroups(),
      suggestions,
      favorites: (
        db.prepare("SELECT name FROM command_favorites WHERE user_id = ?").all(ctx.user!.id) as Array<{ name: string }>
      ).map((r) => r.name),
    });
  });

  router.get("/api/commands/autocomplete", (ctx) => {
    sendJson(ctx.res, 200, { suggestions: autocomplete(ctx.url.searchParams.get("q") ?? "", 20) });
  });

  router.get("/api/commands/history", (ctx) => {
    const rows = db
      .prepare("SELECT name, args, created_at AS createdAt FROM command_history WHERE user_id = ? ORDER BY created_at DESC LIMIT 100")
      .all(ctx.user!.id);
    sendJson(ctx.res, 200, { history: rows });
  });

  router.post("/api/commands/favorites", (ctx) => {
    const body = obj(ctx.body);
    const name = str(body, "name", 64).replace(/^\//, "");
    db.prepare("INSERT OR REPLACE INTO command_favorites (user_id, name, created_at) VALUES (?,?,?)").run(
      ctx.user!.id,
      name,
      now(),
    );
    sendJson(ctx.res, 200, { ok: true });
  });

  router.del("/api/commands/favorites/:name", (ctx) => {
    db.prepare("DELETE FROM command_favorites WHERE user_id = ? AND name = ?").run(ctx.user!.id, ctx.params.name);
    sendJson(ctx.res, 200, { ok: true });
  });

  router.get("/api/commands/custom", (ctx) => {
    const rows = db
      .prepare("SELECT id, name, description, template, created_at AS createdAt FROM custom_commands WHERE user_id = ?")
      .all(ctx.user!.id);
    sendJson(ctx.res, 200, { commands: rows });
  });

  router.post("/api/commands/custom", (ctx) => {
    const body = obj(ctx.body);
    const name = str(body, "name", 64).toLowerCase().replace(/^\//, "");
    if (!/^[a-z0-9-]+$/.test(name)) throw new HttpError(400, "validation_error", "Custom command name must be a-z0-9-");
    db.prepare(
      "INSERT OR REPLACE INTO custom_commands (id, user_id, name, description, template, created_at) VALUES (?,?,?,?,?,?)",
    ).run(newId(), ctx.user!.id, name, optStr(body, "description", 300) ?? null, str(body, "template", 8000), now());
    sendJson(ctx.res, 201, { ok: true, name });
  });

  router.del("/api/commands/custom/:name", (ctx) => {
    db.prepare("DELETE FROM custom_commands WHERE user_id = ? AND name = ?").run(ctx.user!.id, ctx.params.name);
    sendJson(ctx.res, 200, { ok: true });
  });

  router.post("/api/commands/run", async (ctx) => {
    const body = obj(ctx.body);
    const input = str(body, "input", 20_000);
    const parsed = parseCommand(input);
    if (!parsed) throw new HttpError(400, "validation_error", "Command must start with /");
    const projectId = optStr(body, "projectId", 64) ?? null;
    const result = await executeCommand(db, ctx.user!.id, parsed, { projectId });
    audit(db, ctx.user!.id, "command.run", { command: `/${parsed.name}`, status: result.status }, ctx.ip);
    sendJson(ctx.res, result.ok ? 200 : 400, result);
  });

  /* -------------------------------- projects ------------------------------- */
  router.get("/api/projects", (ctx) => {
    sendJson(ctx.res, 200, { projects: listProjects(db, ctx.user!.id), activeProjectId: getSetting(db, ctx.user!.id, "active_project", null) });
  });

  router.post("/api/projects", (ctx) => {
    const body = obj(ctx.body);
    const project = createProject(db, ctx.user!.id, str(body, "name", 80), optStr(body, "description", 500));
    setSetting(db, ctx.user!.id, "active_project", project.id);
    audit(db, ctx.user!.id, "project.create", { id: project.id }, ctx.ip);
    sendJson(ctx.res, 201, { project });
  });

  router.get("/api/projects/:id", (ctx) => {
    const { project, root } = projectRoot(db, ctx.user!.id, ctx.params.id!);
    sendJson(ctx.res, 200, { project, root });
  });

  router.del("/api/projects/:id", (ctx) => {
    const project = getProject(db, ctx.user!.id, ctx.params.id!);
    const body = { confirm: ctx.url.searchParams.get("confirm") === "true" };
    if (!body.confirm) throw new HttpError(400, "needs_confirm", "Add ?confirm=true to delete a project");
    db.prepare("DELETE FROM projects WHERE id = ? AND user_id = ?").run(project.id, ctx.user!.id);
    audit(db, ctx.user!.id, "project.delete", { id: project.id }, ctx.ip);
    sendJson(ctx.res, 200, { ok: true });
  });

  router.get("/api/projects/:id/files", async (ctx) => {
    const { root } = projectRoot(db, ctx.user!.id, ctx.params.id!);
    const entries = await listDir(root, ctx.url.searchParams.get("path") ?? "");
    sendJson(ctx.res, 200, { entries });
  });

  router.get("/api/projects/:id/tree", async (ctx) => {
    const { root } = projectRoot(db, ctx.user!.id, ctx.params.id!);
    const depth = Math.min(Number.parseInt(ctx.url.searchParams.get("depth") ?? "3", 10) || 3, 6);
    sendJson(ctx.res, 200, { tree: await buildTree(root, ctx.url.searchParams.get("path") ?? "", depth) });
  });

  router.get("/api/projects/:id/file", async (ctx) => {
    const { root } = projectRoot(db, ctx.user!.id, ctx.params.id!);
    const path = ctx.url.searchParams.get("path");
    if (!path) throw new HttpError(400, "validation_error", "path is required");
    sendJson(ctx.res, 200, await readTextFile(root, path));
  });

  router.put("/api/projects/:id/file", async (ctx) => {
    const { root } = projectRoot(db, ctx.user!.id, ctx.params.id!);
    const body = obj(ctx.body);
    const path = str(body, "path", 1000);
    const content = typeof body.content === "string" ? body.content : null;
    if (content === null) throw new HttpError(400, "validation_error", "content must be a string");
    await writeTextFile(root, path, content);
    audit(db, ctx.user!.id, "file.write", { projectId: ctx.params.id, path, bytes: content.length }, ctx.ip);
    sendJson(ctx.res, 200, { ok: true, path, bytes: content.length });
  });

  router.post("/api/projects/:id/file/rename", async (ctx) => {
    const { root } = projectRoot(db, ctx.user!.id, ctx.params.id!);
    const body = obj(ctx.body);
    await renamePath(root, str(body, "from", 1000), str(body, "to", 1000));
    sendJson(ctx.res, 200, { ok: true });
  });

  router.post("/api/projects/:id/file/copy", async (ctx) => {
    const { root } = projectRoot(db, ctx.user!.id, ctx.params.id!);
    const body = obj(ctx.body);
    await copyPath(root, str(body, "from", 1000), str(body, "to", 1000));
    sendJson(ctx.res, 200, { ok: true });
  });

  router.post("/api/projects/:id/file/delete", async (ctx) => {
    const { root } = projectRoot(db, ctx.user!.id, ctx.params.id!);
    const body = obj(ctx.body);
    if (body.confirm !== true) throw new HttpError(400, "needs_confirm", "Set confirm: true to delete a path");
    const path = str(body, "path", 1000);
    await deletePath(root, path);
    audit(db, ctx.user!.id, "file.delete", { projectId: ctx.params.id, path }, ctx.ip);
    sendJson(ctx.res, 200, { ok: true });
  });

  router.get("/api/projects/:id/search", async (ctx) => {
    const { root } = projectRoot(db, ctx.user!.id, ctx.params.id!);
    const q = ctx.url.searchParams.get("q") ?? "";
    const mode = ctx.url.searchParams.get("mode") ?? "name";
    sendJson(ctx.res, 200, mode === "content" ? { hits: await grepFiles(root, q) } : { hits: await searchFiles(root, q) });
  });

  router.get("/api/projects/:id/deps", async (ctx) => {
    const { root } = projectRoot(db, ctx.user!.id, ctx.params.id!);
    sendJson(ctx.res, 200, { toolchain: await detectToolchain(root) });
  });

  router.post("/api/projects/:id/export", async (ctx) => {
    const result = await exportProjectZip(db, ctx.user!.id, ctx.params.id!);
    audit(db, ctx.user!.id, "project.export", { artifact: result.artifact }, ctx.ip);
    sendJson(ctx.res, 200, result);
  });

  router.post("/api/projects/import", async (ctx) => {
    const body = await readRawBody(ctx.req, 50 * 1024 * 1024);
    if (body.length === 0) throw new HttpError(400, "validation_error", "Empty upload");
    const name = (ctx.req.headers["x-project-name"] as string | undefined) ?? `imported-${Date.now().toString(36)}`;
    const tempDir = await mkdtemp(resolve(tmpdir(), "ag-import-"));
    const zipPath = resolve(tempDir, "upload.zip");
    try {
      await writeFile(zipPath, body);
      const { stdout } = await execFileAsync("unzip", ["-Z1", zipPath], { maxBuffer: 10 * 1024 * 1024 });
      const entries = stdout.split("\n").filter(Boolean);
      if (entries.length === 0) throw new HttpError(400, "invalid_zip", "ZIP is empty or unreadable");
      for (const entry of entries) {
        if (entry.startsWith("/") || entry.split("/").includes("..")) {
          throw new HttpError(400, "invalid_zip", `Unsafe ZIP entry: ${entry}`);
        }
      }
      if (entries.length > 2000) throw new HttpError(400, "invalid_zip", "ZIP contains too many entries");
      const project = createProject(db, ctx.user!.id, name.slice(0, 80));
      const { root } = projectRoot(db, ctx.user!.id, project.id);
      await execFileAsync("unzip", ["-q", "-o", zipPath, "-d", root], { timeout: 60_000 });
      setSetting(db, ctx.user!.id, "active_project", project.id);
      audit(db, ctx.user!.id, "project.import", { id: project.id, entries: entries.length }, ctx.ip);
      sendJson(ctx.res, 201, { project, entries: entries.length });
    } finally {
      await rm(tempDir, { recursive: true, force: true });
    }
  }, { rawBody: true });

  router.post("/api/projects/:id/git", async (ctx) => {
    const { root } = projectRoot(db, ctx.user!.id, ctx.params.id!);
    const body = obj(ctx.body);
    const args = Array.isArray(body.args) ? body.args.map((a) => String(a)) : [];
    if (args.length === 0) throw new HttpError(400, "validation_error", "args array is required");
    if (body.confirm !== true) {
      const risky = /^(push|reset|clean|rebase|merge|checkout)$/.test(args[0] ?? "");
      if (risky) throw new HttpError(400, "needs_confirm", "Set confirm: true for this git operation");
    }
    const result = await runGit(root, args);
    audit(db, ctx.user!.id, "git.run", { args }, ctx.ip);
    sendJson(ctx.res, result.ok ? 200 : 409, result);
  });

  /* -------------------------------- terminal ------------------------------- */
  router.post("/api/terminal/exec", async (ctx) => {
    const body = obj(ctx.body);
    const { root } = projectRoot(db, ctx.user!.id, str(body, "projectId", 64));
    const command = str(body, "command", 4000);
    const { risk, reason } = classifyCommand(command);
    if (risk === "blocked") throw new HttpError(403, "command_denied", reason ?? "Command is blocked");
    if (risk === "risky" && body.confirm !== true) {
      throw new HttpError(400, "needs_confirm", reason ?? "Risky command requires confirm: true");
    }
    const result = await runSandboxed(command, { cwd: root });
    db.prepare(
      "INSERT INTO terminal_runs (id, session_id, user_id, command, exit_code, risk, output, created_at) VALUES (?,?,?,?,?,?,?,?)",
    ).run(newId(), null, ctx.user!.id, command.slice(0, 2000), result.exitCode, risk, (result.stdout + result.stderr).slice(0, 20_000), now());
    audit(db, ctx.user!.id, "terminal.exec", { command: command.slice(0, 300), exitCode: result.exitCode, risk }, ctx.ip);
    sendJson(ctx.res, 200, result);
  });

  router.get("/api/terminal/history", (ctx) => {
    const limit = Math.min(Number.parseInt(ctx.url.searchParams.get("limit") ?? "50", 10) || 50, 200);
    const rows = db
      .prepare("SELECT command, exit_code AS exitCode, risk, created_at AS createdAt FROM terminal_runs WHERE user_id = ? ORDER BY created_at DESC LIMIT ?")
      .all(ctx.user!.id, limit);
    sendJson(ctx.res, 200, { runs: rows });
  });

  /* --------------------------------- agents -------------------------------- */
  router.get("/api/agents/tasks", (ctx) => {
    sendJson(ctx.res, 200, { tasks: listTasks(db, ctx.user!.id) });
  });

  router.post("/api/agents/tasks", (ctx) => {
    const body = obj(ctx.body);
    const roleRaw = optStr(body, "role", 32) ?? "coordinator";
    if (!isAgentRole(roleRaw)) throw new HttpError(400, "validation_error", `Unknown role: ${roleRaw}`);
    const task = createTask(db, ctx.user!.id, {
      goal: str(body, "goal", 8000),
      projectId: optStr(body, "projectId", 64) ?? null,
      role: roleRaw,
    });
    audit(db, ctx.user!.id, "agent.create", { taskId: task.id, role: roleRaw }, ctx.ip);
    sendJson(ctx.res, 201, { task });
  });

  router.get("/api/agents/tasks/:id", (ctx) => {
    sendJson(ctx.res, 200, getTask(db, ctx.user!.id, ctx.params.id!));
  });

  router.post("/api/agents/tasks/:id/cancel", (ctx) => {
    cancelTask(db, ctx.user!.id, ctx.params.id!);
    sendJson(ctx.res, 200, { ok: true });
  });

  router.post("/api/agents/tasks/:id/approve", async (ctx) => {
    const task = await approveTask(db, ctx.user!.id, ctx.params.id!);
    sendJson(ctx.res, 200, { task });
  });

  router.post("/api/agents/tasks/:id/run", async (ctx) => {
    const task = await runTask(db, ctx.user!.id, ctx.params.id!);
    sendJson(ctx.res, 200, { task });
  });

  /* --------------------------------- browser ------------------------------- */
  router.post("/api/browser/fetch", async (ctx) => {
    const body = obj(ctx.body);
    const page = await fetchPublicPage(str(body, "url", 2000));
    audit(db, ctx.user!.id, "browser.fetch", { url: page.finalUrl }, ctx.ip);
    sendJson(ctx.res, 200, page);
  });

  /* ---------------------------- usage / audit / misc ----------------------- */
  router.get("/api/usage", (ctx) => {
    const days = Math.min(Number.parseInt(ctx.url.searchParams.get("days") ?? "30", 10) || 30, 365);
    const since = now() - days * 86_400_000;
    const rows = db
      .prepare(
        `SELECT provider, model, SUM(tokens_in) AS tokensIn, SUM(tokens_out) AS tokensOut, COUNT(*) AS calls
         FROM usage_events WHERE user_id = ? AND created_at >= ? GROUP BY provider, model ORDER BY calls DESC`,
      )
      .all(ctx.user!.id, since);
    sendJson(ctx.res, 200, { days, usage: rows });
  });

  router.get("/api/audit", (ctx) => {
    const limit = Math.min(Number.parseInt(ctx.url.searchParams.get("limit") ?? "50", 10) || 50, 200);
    const rows = db
      .prepare("SELECT action, detail, ip, created_at AS createdAt FROM audit_logs WHERE user_id = ? ORDER BY created_at DESC LIMIT ?")
      .all(ctx.user!.id, limit);
    sendJson(ctx.res, 200, { logs: rows });
  });

  router.get("/api/settings", (ctx) => {
    sendJson(ctx.res, 200, { settings: allSettings(db, ctx.user!.id) });
  });

  router.put("/api/settings", (ctx) => {
    const body = obj(ctx.body);
    const key = str(body, "key", 100);
    if (body.value === undefined) throw new HttpError(400, "validation_error", "value is required");
    setSetting(db, ctx.user!.id, key, body.value);
    sendJson(ctx.res, 200, { ok: true, key });
  });

  router.get("/api/artifacts", async (ctx) => {
    sendJson(ctx.res, 200, { artifacts: await listArtifacts() });
  });

  router.get("/api/artifacts/:name", (ctx) => {
    const name = basename(ctx.params.name!);
    const file = resolve(paths.artifacts, name);
    if (!file.startsWith(resolve(paths.artifacts)) || !existsSync(file)) {
      throw new HttpError(404, "not_found", "Artifact not found");
    }
    ctx.res.writeHead(200, {
      "content-type": "application/zip",
      "content-disposition": `attachment; filename="${name}"`,
      "cache-control": "no-store",
    });
    createReadStream(file).pipe(ctx.res);
  });

  const server = createServer((req, res) => {
    router.handle(req, res).catch((err) => {
      sendJson(res, 500, { error: { code: "internal_error", message: err instanceof Error ? err.message : String(err) } });
    });
  });

  return { server, db };
}

export function startServer(): void {
  const { server } = buildServer();
  server.listen(config.port, config.host, () => {
    console.log(`Antigravity AI backend listening on http://${config.host}:${config.port}`);
    console.log(`Data dir: ${config.dataDir}`);
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  startServer();
}
