import test from "node:test";
import assert from "node:assert/strict";
import { createServer, type Server } from "node:http";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const dataDir = mkdtempSync(join(tmpdir(), "ag-srv-"));
process.env.DATA_DIR = dataDir;
process.env.LOG_LEVEL = "silent";

const { buildServer } = await import("../src/server.ts");

const { server } = buildServer({ dbFile: join(dataDir, "srv.sqlite") });
await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", () => resolve()));
const addr = server.address();
const base = `http://127.0.0.1:${typeof addr === "object" && addr ? addr.port : 0}`;

let token = "";

async function api(method: string, path: string, body?: unknown, opts: { auth?: boolean; raw?: BodyInit } = {}) {
  const headers: Record<string, string> = {};
  if (opts.auth !== false && token) headers.authorization = `Bearer ${token}`;
  if (opts.raw) headers["content-type"] = "application/octet-stream";
  else if (body !== undefined) headers["content-type"] = "application/json";
  const res = await fetch(base + path, {
    method,
    headers,
    body: opts.raw ?? (body === undefined ? undefined : JSON.stringify(body)),
  });
  const text = await res.text();
  let json: unknown = text;
  try {
    json = JSON.parse(text);
  } catch {
    /* keep text */
  }
  return { status: res.status, json: json as Record<string, any>, text };
}

test.after(() => {
  server.close();
});

test("health endpoint is public", async () => {
  const res = await api("GET", "/api/health", undefined, { auth: false });
  assert.equal(res.status, 200);
  assert.equal(res.json.status, "ok");
});

test("protected endpoints reject missing tokens", async () => {
  const res = await api("GET", "/api/commands", undefined, { auth: false });
  assert.equal(res.status, 401);
  assert.equal(res.json.error.code, "unauthorized");
});

test("register returns a session token", async () => {
  const res = await api("POST", "/api/auth/register", { email: "srv@test.dev", password: "password123" }, { auth: false });
  assert.equal(res.status, 201);
  token = res.json.token;
  assert.ok(token.length > 20);
});

test("command catalog exposes all commands and groups", async () => {
  const res = await api("GET", "/api/commands");
  assert.equal(res.status, 200);
  assert.ok(res.json.total > 100);
  assert.equal(Array.isArray(res.json.groups), true);
  const all = res.json.groups.flatMap((g: { commands: unknown[] }) => g.commands);
  assert.equal(all.length, res.json.total);
});

test("project lifecycle: create, write, read, export", async () => {
  const created = await api("POST", "/api/projects", { name: "api-demo" });
  assert.equal(created.status, 201);
  const projectId = created.json.project.id;

  const write = await api("PUT", `/api/projects/${projectId}/file`, { path: "src/main.ts", content: "console.log(1)\n" });
  assert.equal(write.status, 200);

  const read = await api("GET", `/api/projects/${projectId}/file?path=src/main.ts`);
  assert.equal(read.json.content, "console.log(1)\n");

  const run = await api("POST", "/api/commands/run", { input: "/files", projectId });
  assert.equal(run.json.ok, true);

  const exported = await api("POST", `/api/projects/${projectId}/export`);
  assert.equal(exported.status, 200);
  assert.ok(exported.json.size > 0);

  const artifacts = await api("GET", "/api/artifacts");
  assert.ok(artifacts.json.artifacts.length >= 1);

  const download = await fetch(`${base}/api/artifacts/${exported.json.artifact}`, {
    headers: { authorization: `Bearer ${token}` },
  });
  assert.equal(download.status, 200);
  const bytes = await download.arrayBuffer();
  assert.ok(bytes.byteLength > 0);
});

test("terminal route blocks destructive commands and requires confirm for risky ones", async () => {
  const projects = await api("GET", "/api/projects");
  const projectId = projects.json.projects[0].id;
  const blocked = await api("POST", "/api/terminal/exec", { projectId, command: "rm -rf /" });
  assert.equal(blocked.status, 403);
  const risky = await api("POST", "/api/terminal/exec", { projectId, command: "npm install" });
  assert.equal(risky.status, 400);
  assert.equal(risky.json.error.code, "needs_confirm");
  const safe = await api("POST", "/api/terminal/exec", { projectId, command: "echo ok" });
  assert.equal(safe.status, 200);
  assert.match(safe.json.stdout, /ok/);
});

test("agent task without provider ends in a blocked state, not a fake success", async () => {
  const created = await api("POST", "/api/agents/tasks", { goal: "write a small function" });
  assert.equal(created.status, 201);
  const id = created.json.task.id;
  await new Promise((r) => setTimeout(r, 500));
  const detail = await api("GET", `/api/agents/tasks/${id}`);
  assert.ok(["blocked", "failed"].includes(detail.json.status), JSON.stringify(detail.json.status));
  assert.match(String(detail.json.error ?? ""), /provider/i);
});

test("destructive goals require approval before running", async () => {
  const created = await api("POST", "/api/agents/tasks", { goal: "delete the production database" });
  assert.equal(created.json.task.needsApproval, true);
  assert.equal(created.json.task.status, "awaiting_approval");
});

test("provider upsert + streaming chat through a mock OpenAI-compatible server", async () => {
  const mock: Server = createServer((_req, res) => {
    res.writeHead(200, { "content-type": "text/event-stream" });
    res.write('data: {"choices":[{"delta":{"content":"xin "}}]}\n\n');
    res.write('data: {"choices":[{"delta":{"content":"chào"}}]}\n\n');
    res.write('data: {"usage":{"prompt_tokens":4,"completion_tokens":2}}\n\n');
    res.write("data: [DONE]\n\n");
    res.end();
  });
  await new Promise<void>((resolve) => mock.listen(0, "127.0.0.1", () => resolve()));
  const mockAddr = mock.address();
  const mockUrl = `http://127.0.0.1:${typeof mockAddr === "object" && mockAddr ? mockAddr.port : 0}`;

  try {
    const saved = await api("PUT", "/api/providers/openai", { apiKey: "test-key", baseUrl: mockUrl, defaultModel: "gpt-4o-mini" });
    assert.equal(saved.status, 200);
    assert.equal(saved.json.provider.configured, true);
    assert.equal(String(saved.json.provider.keyHint).includes("test-key"), false, "key must never be returned");

    const res = await fetch(`${base}/api/chat/stream`, {
      method: "POST",
      headers: { "content-type": "application/json", authorization: `Bearer ${token}` },
      body: JSON.stringify({ messages: [{ role: "user", content: "chào" }], provider: "openai", allowFallback: false }),
    });
    assert.equal(res.status, 200);
    const body = await res.text();
    assert.match(body, /event: delta/);
    assert.match(body, /xin /);
    assert.match(body, /event: done/);

    const usage = await api("GET", "/api/usage?days=7");
    assert.ok(usage.json.usage.length >= 1);
  } finally {
    mock.close();
  }
});

test("command with attached command id can be run via /api/commands/run", async () => {
  const res = await api("POST", "/api/commands/run", { input: "/help model" });
  assert.equal(res.status, 200);
  assert.equal(res.json.ok, true);

  const unsupported = await api("POST", "/api/commands/run", { input: "/screenshot https://example.com" });
  assert.equal(unsupported.status, 400);
  assert.equal(unsupported.json.status, "unsupported");
});

test("project delete requires explicit confirmation", async () => {
  const created = await api("POST", "/api/projects", { name: "to-delete" });
  const id = created.json.project.id;
  const noConfirm = await api("DELETE", `/api/projects/${id}`);
  assert.equal(noConfirm.status, 400);
  const yes = await api("DELETE", `/api/projects/${id}?confirm=true`);
  assert.equal(yes.status, 200);
});
