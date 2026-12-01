/** Command executor: maps the registry to real backend actions. */
import { cp, readFile } from "node:fs/promises";
import { existsSync } from "node:fs";
import { cpus, platform, release, totalmem } from "node:os";
import { resolve } from "node:path";
import type { Db } from "../db.ts";
import { newId, now } from "../db.ts";
import { REPO_ROOT, paths } from "../config.ts";
import { HttpError } from "../http/respond.ts";
import { getSetting, setSetting, allSettings } from "../settings.ts";
import { providerStatus, runtimeFor } from "../providers/registry.ts";
import { listModelsLive, providerCatalog, testProvider } from "../providers/manager.ts";
import { PROVIDERS, MODELS } from "../providers/catalog.ts";
import { isProviderKind } from "../providers/adapters.ts";
import { chatStream } from "../providers/manager.ts";
import type { ChatMessage, ProviderKind } from "../providers/types.ts";
import { estimateTokens } from "../providers/types.ts";
import {
  createProject,
  detectToolchain,
  exportProjectZip,
  getProject,
  grepFiles,
  listArtifacts,
  listDir,
  listProjects,
  buildTree,
  readTextFile,
  writeTextFile,
  projectRoot,
  renamePath,
  movePath,
  copyPath,
  deletePath,
  searchFiles,
  touchProject,
} from "../workspace/projects.ts";
import { classifyCommand, runSandboxed } from "../terminal/sandbox.ts";
import { isGitRepo, runGit } from "../git/run.ts";
import { fetchPublicPage } from "../browser/fetchPage.ts";
import {
  AGENT_ROLES,
  ROLE_INFO,
  approveTask,
  cancelAll,
  cancelTask,
  createTask,
  getTask,
  isAgentRole,
  listTasks,
  planFor,
  runTask,
  type AgentRole,
} from "../agents/orchestrator.ts";
import { COMMANDS, COMMAND_MAP } from "./registry.ts";
import type { ParsedCommand } from "./parser.ts";

export type ResultStatus =
  | "ok"
  | "queued"
  | "needs_config"
  | "needs_project"
  | "needs_confirm"
  | "unsupported"
  | "error";

export interface CommandResult {
  ok: boolean;
  status: ResultStatus;
  message: string;
  data?: unknown;
  command: string;
}

const CONFIRM_HINT =
  "Hành động này cần xác nhận: thêm `--confirm` vào cuối lệnh nếu bạn chắc chắn.";

function ok(command: string, message: string, data?: unknown): CommandResult {
  return { ok: true, status: "ok", message, data, command };
}
function queued(command: string, message: string, data?: unknown): CommandResult {
  return { ok: true, status: "queued", message, data, command };
}
function fail(command: string, status: ResultStatus, message: string, data?: unknown): CommandResult {
  return { ok: false, status, message, data, command };
}

export function activeProjectId(db: Db, userId: string): string | null {
  const stored = getSetting<string | null>(db, userId, "active_project", null);
  if (!stored) return null;
  const row = db.prepare("SELECT id FROM projects WHERE id = ? AND user_id = ?").get(stored, userId);
  return row ? stored : null;
}

function hasAnyProvider(db: Db, userId: string): boolean {
  return PROVIDERS.some((p) => runtimeFor(db, userId, p.kind) !== null);
}

async function collectChat(db: Db, userId: string, messages: ChatMessage[]): Promise<{ text: string; provider: string; model: string }> {
  let text = "";
  let provider = "unknown";
  let model = "unknown";
  let tokensIn = 0;
  let tokensOut = 0;
  for await (const event of chatStream(db, userId, { messages, allowFallback: true })) {
    provider = event.provider;
    model = event.model;
    if (event.chunk.type === "text") text += event.chunk.text;
    if (event.chunk.type === "usage") {
      tokensIn = Math.max(tokensIn, event.chunk.tokensIn);
      tokensOut = Math.max(tokensOut, event.chunk.tokensOut);
    }
  }
  db.prepare(
    "INSERT INTO usage_events (id, user_id, provider, model, tokens_in, tokens_out, created_at) VALUES (?,?,?,?,?,?,?)",
  ).run(newId(), userId, provider, model, tokensIn || estimateTokens(JSON.stringify(messages)), tokensOut || estimateTokens(text), now());
  return { text, provider, model };
}

function saveChat(db: Db, userId: string, projectId: string | null, role: string, content: string, provider?: string, model?: string): void {
  db.prepare(
    "INSERT INTO messages (id, user_id, project_id, role, content, provider, model, created_at) VALUES (?,?,?,?,?,?,?,?)",
  ).run(newId(), userId, projectId, role, content.slice(0, 100_000), provider ?? null, model ?? null, now());
}

const ROLE_BY_COMMAND: Record<string, AgentRole> = {
  agent: "coordinator",
  goal: "coordinator",
  swarm: "coordinator",
  teamwork: "coordinator",
  review: "reviewer",
  fix: "debugger",
  debug: "debugger",
  refactor: "coder",
  optimize: "coder",
  test: "tester",
  generate: "coder",
  document: "documenter",
};

const QUICK_PREFIX: Record<string, string> = {
  "grill-me": "Critique the following plan or code harshly. List concrete weaknesses, risks and missing evidence:",
  ask: "Answer the question concisely:",
  think: "Think step by step, then give a short final answer:",
  explain: "Explain clearly, with examples where useful:",
};

export async function executeCommand(
  db: Db,
  userId: string,
  parsed: ParsedCommand,
  opts: { projectId?: string | null } = {},
): Promise<CommandResult> {
  const def = parsed.def;
  const name = parsed.name;
  if (!def) {
    const custom = db
      .prepare("SELECT template FROM custom_commands WHERE user_id = ? AND name = ?")
      .get(userId, name) as { template: string } | undefined;
    if (custom) {
      const prompt = custom.template.replaceAll("$ARGUMENTS", parsed.rest).replaceAll("{{args}}", parsed.rest);
      const answer = await collectChat(db, userId, [
        { role: "system", content: "You are Antigravity AI. Follow the custom command instruction precisely." },
        { role: "user", content: prompt },
      ]);
      saveChat(db, userId, activeProjectId(db, userId), "assistant", answer.text, answer.provider, answer.model);
      return ok(`/${name}`, answer.text, answer);
    }
    return fail(name, "error", `Không có lệnh /${name}. Gõ /help để xem danh sách.`);
  }
  const projectId = opts.projectId ?? activeProjectId(db, userId);
  const command = `/${name}`;
  db.prepare("INSERT INTO command_history (id, user_id, name, args, created_at) VALUES (?,?,?,?,?)").run(
    newId(),
    userId,
    name,
    parsed.rest.slice(0, 1000),
    now(),
  );

  if (def.capability === "unsupported") {
    return fail(command, "unsupported", def.reason ?? "Lệnh chưa được hỗ trợ.", {
      reason: def.reason,
      docs: "docs/COMMANDS.md",
    });
  }

  const requiresProject = def.capability === "project" || def.capability === "git";
  if (requiresProject && !projectId) {
    return fail(command, "needs_project", "Chưa chọn project. Dùng /new <name> hoặc /open <name>.");
  }
  const needsProvider =
    def.capability === "provider" ||
    ["chat.quick", "agent.create", "agent.plan", "agent.continue"].includes(def.action);
  if (needsProvider && !hasAnyProvider(db, userId)) {
    return fail(command, "needs_config", "Chưa cấu hình AI provider. Vào Settings → Providers để thêm API key.");
  }
  if (getSetting<boolean>(db, userId, "offline", false) && needsProvider) {
    return fail(command, "needs_config", "Đang bật chế độ offline. Dùng /offline off để gọi provider.");
  }

  const root = projectId ? projectRoot(db, userId, projectId).root : null;

  try {
    switch (def.action) {
      /* ----------------------------- projects ----------------------------- */
      case "project.create": {
        const projectName = parsed.args[0];
        if (!projectName) return fail(command, "error", "Thiếu tên project. Ví dụ: /new my-app");
        const template = parsed.args[1];
        const project = createProject(db, userId, projectName, template ? `template:${template}` : undefined);
        setSetting(db, userId, "active_project", project.id);
        await seedTemplate(rootFor(project.id), template);
        return ok(command, `Đã tạo project "${project.name}".`, project);
      }
      case "project.list":
        return ok(command, `${listProjects(db, userId).length} project.`, listProjects(db, userId));
      case "project.open": {
        const ref = parsed.args[0];
        if (!ref) return fail(command, "error", "Thiếu tên/id project.");
        const project = getProject(db, userId, ref);
        setSetting(db, userId, "active_project", project.id);
        return ok(command, `Đang mở project "${project.name}".`, project);
      }
      case "project.info": {
        if (!projectId) return fail(command, "needs_project", "Chưa chọn project.");
        const project = getProject(db, userId, projectId);
        const files = await listDir(projectRoot(db, userId, projectId).root);
        return ok(command, `Project "${project.name}" — ${files.length} mục ở thư mục gốc.`, { project, entries: files.length });
      }
      case "project.export": {
        if (!projectId) return fail(command, "needs_project", "Chưa chọn project.");
        const result = await exportProjectZip(db, userId, projectId);
        return ok(command, `Đã export ZIP (${result.size} bytes).`, result);
      }
      case "project.import":
        return ok(command, "Upload file ZIP vào endpoint POST /api/projects/import (header x-project-name) để import.", {
          endpoint: "POST /api/projects/import",
        });
      case "project.deps": {
        if (!root) return fail(command, "needs_project", "Chưa chọn project.");
        const toolchain = await detectToolchain(root);
        let manifest: unknown = null;
        if (existsSync(resolve(root, "package.json"))) {
          manifest = JSON.parse(await readFile(resolve(root, "package.json"), "utf8"));
        }
        return ok(command, `Toolchain: ${toolchain.kind}`, { toolchain, manifest });
      }

      /* ------------------------------ files ------------------------------- */
      case "file.list": {
        if (!root) return fail(command, "needs_project", "Chưa chọn project.");
        const entries = await listDir(root, parsed.args[0] ?? "");
        return ok(command, `${entries.length} mục.`, entries);
      }
      case "file.tree": {
        if (!root) return fail(command, "needs_project", "Chưa chọn project.");
        const depth = Number.parseInt(parsed.args[0] ?? "3", 10) || 3;
        const tree = await buildTree(root, "", Math.min(depth, 6));
        return ok(command, `Cây thư mục (depth ${Math.min(depth, 6)}).`, tree);
      }
      case "file.search": {
        if (!root || !projectId) return fail(command, "needs_project", "Chưa chọn project.");
        const hits = await searchFiles(root, parsed.rest);
        return ok(command, `${hits.length} file khớp.`, hits);
      }
      case "file.grep": {
        if (!root) return fail(command, "needs_project", "Chưa chọn project.");
        const hits = await grepFiles(root, parsed.rest);
        return ok(command, `${hits.length} dòng khớp.`, hits.slice(0, 50));
      }
      case "file.read": {
        if (!root) return fail(command, "needs_project", "Chưa chọn project.");
        const target = parsed.args[0];
        if (!target) return fail(command, "error", "Thiếu đường dẫn file.");
        const file = await readTextFile(root, target);
        return ok(command, `Đã đọc ${file.path}.`, file);
      }
      case "copy.dual": {
        if (parsed.args.length >= 2) {
          if (!root) return fail(command, "needs_project", "Chưa chọn project.");
          await copyPath(root, parsed.args[0]!, parsed.args[1]!);
          if (projectId) touchProject(db, projectId);
          return ok(command, `Đã copy ${parsed.args[0]} → ${parsed.args[1]}.`);
        }
        const row = db
          .prepare("SELECT content FROM messages WHERE user_id = ? AND project_id IS ? AND role = 'assistant' ORDER BY created_at DESC LIMIT 1")
          .get(userId, projectId) as { content: string } | undefined;
        return row ? ok(command, "Tin nhắn trợ lý gần nhất.", { text: row.content }) : ok(command, "Chưa có tin nhắn trợ lý.");
      }
      case "file.rename":
      case "file.move":
      case "file.copy": {
        if (!root) return fail(command, "needs_project", "Chưa chọn project.");
        const [from, to] = parsed.args;
        if (!from || !to) return fail(command, "error", "Cần <from> và <to>.");
        if (def.action === "file.rename") await renamePath(root, from, to);
        else if (def.action === "file.move") await movePath(root, from, to);
        else await copyPath(root, from, to);
        if (projectId) touchProject(db, projectId);
        return ok(command, `Đã ${def.action.replace("file.", "")} ${from} → ${to}.`);
      }
      case "file.delete": {
        if (!root) return fail(command, "needs_project", "Chưa chọn project.");
        const target = parsed.args[0];
        if (!target) return fail(command, "error", "Thiếu đường dẫn.");
        if (!parsed.flags.has("confirm")) return fail(command, "needs_confirm", CONFIRM_HINT, { path: target });
        await deletePath(root, target);
        if (projectId) touchProject(db, projectId);
        return ok(command, `Đã xoá ${target}.`);
      }

      /* ----------------------------- terminal ----------------------------- */
      case "terminal.exec":
      case "terminal.run":
      case "terminal.build":
      case "terminal.lint":
      case "terminal.format":
      case "terminal.test": {
        if (!root) return fail(command, "needs_project", "Chưa chọn project.");
        let shellCommand = parsed.rest;
        if (def.action !== "terminal.exec") {
          const toolchain = await detectToolchain(root);
          const key = def.action.split(".")[1] as "build" | "test" | "lint" | "format";
          const detected = toolchain[key];
          if (!detected) return fail(command, "needs_config", `Không phát hiện lệnh ${key} cho project (${toolchain.kind}).`);
          shellCommand = detected;
        }
        if (!shellCommand) return fail(command, "error", "Thiếu lệnh.");
        const { risk, reason } = classifyCommand(shellCommand);
        if (risk === "blocked") return fail(command, "error", `Bị chặn: ${reason}`, { risk });
        if ((risk === "risky" || def.action !== "terminal.exec") && !parsed.flags.has("confirm")) {
          return fail(command, "needs_confirm", `${CONFIRM_HINT} (risk: ${risk}${reason ? ` — ${reason}` : ""})`, {
            command: shellCommand,
            risk,
          });
        }
        const result = await runSandboxed(shellCommand, { cwd: root });
        db.prepare(
          "INSERT INTO terminal_runs (id, session_id, user_id, command, exit_code, risk, output, created_at) VALUES (?,?,?,?,?,?,?,?)",
        ).run(newId(), null, userId, shellCommand.slice(0, 2000), result.exitCode, risk, (result.stdout + result.stderr).slice(0, 20_000), now());
        return ok(command, `exit=${result.exitCode ?? "null"}${result.timedOut ? " (timeout)" : ""}`, result);
      }
      case "terminal.history": {
        const limit = Math.min(Number.parseInt(parsed.args[0] ?? "20", 10) || 20, 100);
        const rows = db
          .prepare("SELECT command, exit_code AS exitCode, risk, created_at AS createdAt FROM terminal_runs WHERE user_id = ? ORDER BY created_at DESC LIMIT ?")
          .all(userId, limit);
        return ok(command, `${rows.length} lần chạy.`, rows);
      }

      /* ------------------------------- git -------------------------------- */
      case "git.status":
      case "git.branch":
      case "git.diff":
      case "git.log":
      case "git.stash":
      case "git.conflicts":
      case "git.commit":
      case "git.push":
      case "git.pull":
      case "git.merge":
      case "git.rebase":
      case "git.rollback":
      case "git.clone": {
        if (!root) return fail(command, "needs_project", "Chưa chọn project.");
        const confirm = parsed.flags.has("confirm");
        if (def.action === "git.clone") {
          const url = parsed.args[0];
          if (!url) return fail(command, "error", "Thiếu URL repository.");
          if (!/^https:\/\/|^git@[A-Za-z0-9.-]+:/.test(url) || /localhost|127\.0\.0\.1|\.local/i.test(url)) {
            return fail(command, "error", "Chỉ hỗ trợ clone https:// hoặc git@host:path tới host công khai.");
          }
          if (!confirm) return fail(command, "needs_confirm", CONFIRM_HINT);
          const repoName = url.split("/").pop()?.replace(/\.git$/, "") ?? "repo";
          const project = createProject(db, userId, `${repoName}-${Date.now().toString(36)}`);
          setSetting(db, userId, "active_project", project.id);
          const cloneRoot = projectRoot(db, userId, project.id).root;
          const cloned = await runGit(cloneRoot, ["clone", url, "."], 120_000);
          return cloned.ok ? ok(command, `Đã clone ${url}.`, cloned) : fail(command, "error", cloned.stderr, cloned);
        }
        if (!(await isGitRepo(root))) {
          if (parsed.args[0] === "init") {
            const init = await runGit(root, ["init"]);
            return init.ok ? ok(command, "Đã git init.") : fail(command, "error", init.stderr, init);
          }
          return fail(command, "error", "Project chưa phải git repo. Dùng `/git init`.");
        }
        if (def.action === "git.status") return ok(command, "git status", await runGit(root, ["status", "--short", "--branch"]));
        if (def.action === "git.log") {
          const n = Math.min(Number.parseInt(parsed.args[0] ?? "20", 10) || 20, 100);
          return ok(command, "git log", await runGit(root, ["log", "--oneline", "-n", String(n)]));
        }
        if (def.action === "git.diff") return ok(command, "git diff", await runGit(root, ["diff", ...(parsed.args[0] ? ["--", parsed.args[0]] : [])]));
        if (def.action === "git.conflicts") return ok(command, "Conflicts", await runGit(root, ["diff", "--name-only", "--diff-filter=U"]));
        if (def.action === "git.branch") {
          if (!parsed.args[0]) return ok(command, "Branches", await runGit(root, ["branch", "-a"]));
          return ok(command, `Switch branch ${parsed.args[0]}`, await runGit(root, ["checkout", parsed.args[0]]));
        }
        if (def.action === "git.commit") {
          const message = parsed.rest.replace(/--confirm/g, "").trim();
          if (!message) return fail(command, "error", "Thiếu commit message.");
          await runGit(root, ["add", "-A"]);
          const result = await runGit(root, ["-c", "user.name=Antigravity AI", "-c", "user.email=ai@localhost", "commit", "-m", message]);
          return result.ok ? ok(command, result.stdout.trim()) : fail(command, "error", result.stderr, result);
        }
        if (def.action === "git.stash") {
          const sub = parsed.args[0] ?? "push";
          if (!["push", "pop", "list"].includes(sub)) return fail(command, "error", "Dùng: /stash push|pop|list");
          return ok(command, `git stash ${sub}`, await runGit(root, ["stash", sub]));
        }
        const risky = def.action !== "git.pull";
        if (risky && !confirm) return fail(command, "needs_confirm", CONFIRM_HINT);
        if (def.action === "git.push") return ok(command, "git push", await runGit(root, ["push", ...parsed.args], 120_000));
        if (def.action === "git.pull") return ok(command, "git pull", await runGit(root, ["pull", ...parsed.args], 120_000));
        if (def.action === "git.merge") return ok(command, "git merge", await runGit(root, ["merge", ...parsed.args]));
        if (def.action === "git.rebase") return ok(command, "git rebase", await runGit(root, ["rebase", ...parsed.args]));
        if (def.action === "git.rollback") {
          const ref = parsed.args[0] ?? "HEAD";
          return ok(command, `git reset --hard ${ref}`, await runGit(root, ["reset", "--hard", ref]));
        }
        return fail(command, "error", "Unhandled git action");
      }

      /* ------------------------------ browser ----------------------------- */
      case "browser.fetch": {
        const url = parsed.args[0];
        if (!url) return fail(command, "error", "Thiếu URL.");
        const page = await fetchPublicPage(url);
        let noteId: string | null = null;
        if (projectId) {
          noteId = newId();
          db.prepare(
            "INSERT INTO browser_sessions (id, user_id, project_id, url, title, text, created_at) VALUES (?,?,?,?,?,?,?)",
          ).run(noteId, userId, projectId, page.finalUrl, page.title, page.text.slice(0, 50_000), now());
        }
        return ok(command, `Đã đọc ${page.title || page.finalUrl} (${page.text.length} ký tự).`, {
          ...page,
          text: page.text.slice(0, 4000),
          noteId,
        });
      }

      /* ------------------------------- logs ------------------------------- */
      case "logs.recent": {
        const limit = Math.min(Number.parseInt(parsed.args[0] ?? "30", 10) || 30, 200);
        const rows = db
          .prepare("SELECT action, detail, created_at AS createdAt FROM audit_logs WHERE user_id = ? ORDER BY created_at DESC LIMIT ?")
          .all(userId, limit);
        return ok(command, `${rows.length} audit entries.`, rows);
      }

      /* --------------------------- agents / chat --------------------------- */
      case "agent.create": {
        const goal = parsed.rest.replace(/--confirm/g, "").trim();
        if (!goal) return fail(command, "error", "Thiếu mục tiêu cho agent.");
        const role: AgentRole = ROLE_BY_COMMAND[name] ?? "coordinator";
        const task = createTask(db, userId, { goal, projectId, role });
        return queued(command, task.needsApproval
          ? `Task ${task.id} đang chờ duyệt: /agent approve ${task.id}`
          : `Đã tạo task ${task.id} (${ROLE_INFO[role].title}).`, task);
      }
      case "agent.plan": {
        const goal = parsed.rest.trim();
        if (!goal) return fail(command, "error", "Thiếu mục tiêu.");
        const task = createTask(db, userId, { goal, projectId, role: "planner", autoRun: false });
        return ok(command, `Kế hoạch cho task ${task.id}.`, { task, steps: planFor("planner") });
      }
      case "agent.roster":
        return ok(command, `${AGENT_ROLES.length} agent roles.`, AGENT_ROLES.map((r) => ({ role: r, ...ROLE_INFO[r] })));
      case "agent.tasks":
        return ok(command, "Agent tasks", listTasks(db, userId));
      case "agent.cancel": {
        const target = parsed.args[0];
        if (target === "all") return ok(command, `Đã huỷ ${cancelAll(db, userId)} task.`);
        if (!target) return fail(command, "error", "Dùng /cancel <task-id> hoặc /cancel all");
        cancelTask(db, userId, target);
        return ok(command, `Đã huỷ task ${target}.`);
      }
      case "agent.continue": {
        const target = parsed.args[0];
        if (!target) return fail(command, "error", "Thiếu task-id.");
        const task = await runTask(db, userId, target);
        return ok(command, `Task ${target}: ${task.status}`, task);
      }
      case "chat.quick": {
        const prefix = QUICK_PREFIX[name] ?? "Answer:";
        const question = parsed.rest.trim();
        if (!question) return fail(command, "error", "Thiếu nội dung.");
        const messages: ChatMessage[] = [
          { role: "system", content: "You are Antigravity AI, a precise software engineering assistant. Answer in Vietnamese unless asked otherwise." },
          { role: "user", content: `${prefix}\n\n${question}` },
        ];
        saveChat(db, userId, projectId, "user", question);
        const answer = await collectChat(db, userId, messages);
        saveChat(db, userId, projectId, "assistant", answer.text, answer.provider, answer.model);
        return ok(command, answer.text, answer);
      }
      case "chat.note": {
        if (!parsed.rest.trim()) return fail(command, "error", "Thiếu nội dung ghi chú.");
        saveChat(db, userId, projectId, "note", parsed.rest.trim());
        return ok(command, "Đã lưu ghi chú.");
      }
      case "chat.rewind": {
        const row = db
          .prepare("SELECT id FROM messages WHERE user_id = ? AND project_id IS ? ORDER BY created_at DESC LIMIT 1")
          .get(userId, projectId);
        if (!row) return ok(command, "Không có tin nhắn để rewind.");
        db.prepare("DELETE FROM messages WHERE id = ?").run((row as { id: string }).id);
        return ok(command, "Đã bỏ tin nhắn cuối.");
      }
      case "chat.clear": {
        if (!parsed.flags.has("confirm")) return fail(command, "needs_confirm", CONFIRM_HINT);
        const info = db.prepare("DELETE FROM messages WHERE user_id = ? AND project_id IS ?").run(userId, projectId);
        return ok(command, `Đã xoá ${Number(info.changes)} tin nhắn.`);
      }
      case "chat.copy": {
        const row = db
          .prepare("SELECT content FROM messages WHERE user_id = ? AND project_id IS ? AND role = 'assistant' ORDER BY created_at DESC LIMIT 1")
          .get(userId, projectId) as { content: string } | undefined;
        return row ? ok(command, "Tin nhắn gần nhất.", { text: row.content }) : ok(command, "Chưa có tin nhắn trợ lý.");
      }
      case "chat.title":
      case "chat.rename": {
        const title = parsed.rest.trim();
        if (!title) return fail(command, "error", "Thiếu tiêu đề.");
        setSetting(db, userId, "chat_title", title.slice(0, 200));
        return ok(command, `Tiêu đề: ${title}`);
      }
      case "chat.fork": {
        if (!projectId) return fail(command, "needs_project", "Chưa chọn project.");
        const source = getProject(db, userId, projectId);
        const fork = createProject(db, userId, `${source.name}-fork-${Date.now().toString(36)}`, `fork of ${source.name}`);
        const sourceRoot = projectRoot(db, userId, source.id).root;
        const targetRoot = projectRoot(db, userId, fork.id).root;
        await cp(sourceRoot, targetRoot, { recursive: true, force: true });
        const rows = db
          .prepare("SELECT role, content, provider, model FROM messages WHERE user_id = ? AND project_id = ?")
          .all(userId, projectId) as Array<{ role: string; content: string; provider: string | null; model: string | null }>;
        for (const row of rows) saveChat(db, userId, fork.id, row.role, row.content, row.provider ?? undefined, row.model ?? undefined);
        setSetting(db, userId, "active_project", fork.id);
        return ok(command, `Đã fork sang project "${fork.name}".`, fork);
      }
      case "session.resume": {
        const id = parsed.args[0];
        if (id) return ok(command, `Task ${id}`, getTask(db, userId, id));
        const latest = listTasks(db, userId, 1)[0];
        return latest ? ok(command, "Task gần nhất", latest) : ok(command, "Chưa có task nào.");
      }
      case "feedback.save": {
        if (!parsed.rest.trim()) return fail(command, "error", "Thiếu nội dung feedback.");
        db.prepare("INSERT INTO audit_logs (id, user_id, action, detail, ip, created_at) VALUES (?,?,?,?,?,?)").run(
          newId(), userId, "feedback", parsed.rest.slice(0, 4000), null, now(),
        );
        return ok(command, "Đã ghi nhận feedback.");
      }

      /* ---------------------------- AI management -------------------------- */
      case "provider.list": {
        if (parsed.args[0] === "test") {
          const kind = parsed.args[1];
          if (!kind || !isProviderKind(kind)) return fail(command, "error", "Dùng /providers test <kind>");
          const result = await testProvider(db, userId, kind as ProviderKind);
          return ok(command, `${kind}: ${result.ok ? "OK" : "FAIL"} — ${result.detail}`, result);
        }
        return ok(command, "Providers", providerCatalog(db, userId));
      }
      case "provider.models": {
        const kind = (parsed.args[0] ?? getSetting<string>(db, userId, "default_provider", "gemini")) as ProviderKind;
        if (!isProviderKind(kind)) return fail(command, "error", `Provider không hợp lệ: ${kind}`);
        const models = await listModelsLive(db, userId, kind);
        return ok(command, `${models.models.length} model (${models.source}).`, { kind, ...models });
      }
      case "usage.summary": {
        const days = Math.min(Number.parseInt(parsed.args[0] ?? "30", 10) || 30, 365);
        const since = now() - days * 86_400_000;
        const rows = db
          .prepare(
            `SELECT provider, model, SUM(tokens_in) AS tokens_in, SUM(tokens_out) AS tokens_out, COUNT(*) AS calls
             FROM usage_events WHERE user_id = ? AND created_at >= ? GROUP BY provider, model ORDER BY calls DESC`,
          )
          .all(userId, since);
        return ok(command, `Usage ${days} ngày`, rows);
      }
      case "context.stats": {
        const row = db
          .prepare("SELECT COUNT(*) AS n, COALESCE(SUM(LENGTH(content)), 0) AS chars FROM messages WHERE user_id = ? AND project_id IS ?")
          .get(userId, projectId) as { n: number; chars: number };
        return ok(command, `${row.n} tin nhắn, ~${estimateTokens("x".repeat(row.chars))} token ước lượng.`, row);
      }
      case "token.count": {
        if (!parsed.rest) return fail(command, "error", "Thiếu text.");
        return ok(command, `~${estimateTokens(parsed.rest)} token (ước lượng).`, { chars: parsed.rest.length, tokens: estimateTokens(parsed.rest) });
      }
      case "fallback.getset": {
        if (!parsed.args[0]) {
          const order = getSetting<string[]>(db, userId, "fallback_order", []);
          return ok(command, "Fallback order", { order, defaulted: order.length === 0 });
        }
        const kinds = parsed.args[0].split(",").map((s) => s.trim()).filter(Boolean);
        const invalid = kinds.filter((k) => !isProviderKind(k));
        if (invalid.length) return fail(command, "error", `Provider không hợp lệ: ${invalid.join(", ")}`);
        setSetting(db, userId, "fallback_order", kinds);
        return ok(command, `Đã đặt fallback: ${kinds.join(" → ")}`);
      }
      case "setting.model": {
        const raw = parsed.args[0];
        if (!raw) return ok(command, "Model hiện tại", {
          provider: getSetting(db, userId, "default_provider", null),
          model: getSetting(db, userId, "default_model", null),
        });
        const [maybeKind, maybeModel] = raw.includes("/") ? raw.split("/", 2) : [null, raw];
        if (maybeKind && !isProviderKind(maybeKind)) return fail(command, "error", `Provider không hợp lệ: ${maybeKind}`);
        if (maybeKind) setSetting(db, userId, "default_provider", maybeKind);
        setSetting(db, userId, "default_model", maybeModel);
        return ok(command, `Model mặc định: ${maybeKind ? `${maybeKind}/` : ""}${maybeModel}`);
      }
      case "setting.effort": {
        const level = parsed.args[0];
        if (!level) return ok(command, "Effort hiện tại", getSetting(db, userId, "effort", "medium"));
        if (!["low", "medium", "high"].includes(level)) return fail(command, "error", "Dùng: /effort low|medium|high");
        setSetting(db, userId, "effort", level);
        setSetting(db, userId, "max_tokens", level === "low" ? 400 : level === "high" ? 3000 : 1200);
        setSetting(db, userId, "temperature", level === "high" ? 0.3 : 0.5);
        return ok(command, `Effort: ${level}`);
      }
      case "setting.boost": {
        const current = getSetting<boolean>(db, userId, "boost", false);
        const next = parsed.args[0] ? parsed.args[0] === "on" : !current;
        setSetting(db, userId, "boost", next);
        setSetting(db, userId, "effort", next ? "high" : "medium");
        return ok(command, `Boost: ${next ? "ON" : "OFF"}`);
      }
      case "setting.offline": {
        const current = getSetting<boolean>(db, userId, "offline", false);
        const next = parsed.args[0] ? parsed.args[0] === "on" : !current;
        setSetting(db, userId, "offline", next);
        return ok(command, `Offline: ${next ? "ON" : "OFF"}`);
      }
      case "setting.all": {
        const key = parsed.args[0];
        if (!key) return ok(command, "Settings", allSettings(db, userId));
        const raw = parsed.args.slice(1).join(" ");
        if (!raw) return ok(command, key, getSetting(db, userId, key, null));
        let value: unknown = raw;
        try {
          value = JSON.parse(raw);
        } catch {
          /* plain string */
        }
        setSetting(db, userId, key, value);
        return ok(command, `${key} = ${raw}`);
      }

      /* ---------------------------- meta / deployment ---------------------- */
      case "skills.list":
        return ok(command, "Agent skills", AGENT_ROLES.map((r) => ({ role: r, ...ROLE_INFO[r] })));
      case "rules.list":
        return ok(command, "Working rules", await readRules());
      case "permissions.list": {
        const counts: Record<string, number> = {};
        for (const cmd of COMMANDS) counts[cmd.capability] = (counts[cmd.capability] ?? 0) + 1;
        return ok(command, "Capability matrix", counts);
      }
      case "artifact.list":
        return ok(command, "Artifacts", await listArtifacts());
      case "env.info":
        return ok(command, "Environment", {
          platform: platform(),
          release: release(),
          cpus: cpus().length,
          memoryMb: Math.round(totalmem() / 1024 / 1024),
          node: process.versions.node,
          repo: REPO_ROOT,
        });
      case "version.info": {
        const pkg = JSON.parse(await readFile(resolve(REPO_ROOT, "Backend", "package.json"), "utf8")) as { version?: string };
        return ok(command, `Antigravity AI backend ${pkg.version ?? "unknown"}`, {
          backend: pkg.version,
          node: process.versions.node,
          iosTarget: "16.0",
          appVersion: "1.0.0",
        });
      }
      case "changelog.show": {
        const file = resolve(REPO_ROOT, "CHANGELOG.md");
        if (!existsSync(file)) return fail(command, "error", "Chưa có CHANGELOG.md.");
        return ok(command, (await readFile(file, "utf8")).slice(0, 8000));
      }
      case "ipa.instructions":
        return ok(command, "Hướng dẫn lấy IPA từ GitHub Actions", {
          steps: [
            "1. Push repo lên GitHub (nhánh main).",
            "2. Mở tab Actions → workflow \"iOS Unsigned IPA\" → Run workflow.",
            "3. Tải artifact AntigravityAI-unsigned-ipa (file .ipa) hoặc tải từ GitHub Release nếu tạo tag v*.",
            "4. Trên iPhone: mở IPA bằng ESign/Feather/AltStore và ký bằng chứng chỉ bạn đã cài.",
            "5. Nếu muốn CI ký sẵn: thêm secrets IOS_CERTIFICATE_BASE64, IOS_CERTIFICATE_PASSWORD, IOS_PROVISION_PROFILE_BASE64, IOS_TEAM_ID, IOS_BUNDLE_ID và chạy workflow \"iOS Signed IPA\".",
          ],
          docs: "docs/BUILD-IOS.md",
        });
      case "ci.instructions":
        return ok(command, "CI", {
          workflows: [".github/workflows/ios-unsigned.yml", ".github/workflows/ios-signed.yml", ".github/workflows/backend.yml"],
          docs: "docs/BUILD-IOS.md",
        });
      case "help.show": {
        const target = parsed.args[0]?.replace(/^\//, "");
        if (target) {
          const def2 = COMMAND_MAP.get(target);
          return def2 ? ok(command, def2.usage, def2) : fail(command, "error", `Không có lệnh /${target}.`);
        }
        return ok(command, `${COMMANDS.length} lệnh. Dùng /help <command> để xem chi tiết.`, COMMANDS.map((c) => c.name));
      }
      case "guide.show":
        return ok(command, "Antigravity AI Guide", {
          intro: "Gõ / để mở Command Palette. Chọn project bằng /new hoặc /open trước khi dùng lệnh file/git/terminal.",
          flows: [
            "/new my-app → /files → /code src/index.ts → /terminal npm test",
            "/agent <goal> → /tasks → /cancel <id>",
            "/providers test gemini → /model gemini/gemini-2.0-flash",
            "/export-ipa → làm theo hướng dẫn GitHub Actions",
          ],
        });
      case "client.exit":
        return ok(command, "Phiên đã kết thúc ở phía client.");

      default:
        return fail(command, "error", `Lệnh /${name} có registry nhưng chưa có handler (${def.action}).`);
    }
  } catch (err) {
    if (err instanceof HttpError) return fail(command, "error", err.message, { code: err.code });
    return fail(command, "error", err instanceof Error ? err.message : String(err));
  }
}

function rootFor(projectId: string): string {
  return resolve(paths.workspaces, projectId);
}

async function readRules(): Promise<string> {
  const file = resolve(REPO_ROOT, "docs", "WORKING_RULES.md");
  if (existsSync(file)) return (await readFile(file, "utf8")).slice(0, 8000);
  return "Đọc kỹ dự án trước khi sửa; hỏi khi mơ hồ; lập kế hoạch và chờ xác nhận; test sau mỗi thay đổi; không xoá dữ liệu quan trọng.";
}

async function seedTemplate(root: string, template?: string): Promise<void> {
  if (!template) return;
  const files: Record<string, string> = {
    "README.md": `# ${template}\n\nCreated by Antigravity AI.\n`,
  };
  if (template === "node" || template === "web") {
    files["package.json"] = JSON.stringify({ name: template, version: "0.1.0", scripts: { test: "node --test" } }, null, 2) + "\n";
    files["index.js"] = "console.log('hello from Antigravity AI');\n";
  }
  if (template === "python") {
    files["main.py"] = "def main():\n    print('hello from Antigravity AI')\n\n\nif __name__ == '__main__':\n    main()\n";
  }
  for (const [path, content] of Object.entries(files)) {
    await writeTextFile(root, path, content);
  }
}
