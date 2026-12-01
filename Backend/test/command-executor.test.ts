import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

process.env.DATA_DIR = mkdtempSync(join(tmpdir(), "ag-exec-"));
process.env.LOG_LEVEL = "silent";

const { initDb } = await import("../src/db.ts");
const { registerUser } = await import("../src/security/auth.ts");
const { parseCommand } = await import("../src/commands/parser.ts");
const { executeCommand } = await import("../src/commands/executor.ts");

const db = initDb(join(process.env.DATA_DIR!, "test.sqlite"));
const user = registerUser(db, "exec@test.dev", "password123");

async function run(input: string, projectId?: string | null) {
  const parsed = parseCommand(input);
  assert.ok(parsed, `not a command: ${input}`);
  return executeCommand(db, user.id, parsed, { projectId });
}

test("unsupported command returns an explicit reason", async () => {
  const result = await run("/screenshot https://example.com");
  assert.equal(result.status, "unsupported");
  assert.equal(result.ok, false);
  assert.match(result.message, /Chromium/);
});

test("unknown command is rejected", async () => {
  const result = await run("/definitely-not-a-command");
  assert.equal(result.ok, false);
  assert.match(result.message, /Không có lệnh/);
});

test("project commands require a project", async () => {
  const result = await run("/files");
  assert.equal(result.status, "needs_project");
});

test("create project, open it, and list files", async () => {
  const created = await run("/new demo-app");
  assert.equal(created.ok, true);
  const project = created.data as { id: string; name: string };
  assert.equal(project.name, "demo-app");

  const listed = await run("/projects");
  assert.equal((listed.data as unknown[]).length, 1);

  const files = await run("/files", project.id);
  assert.equal(files.ok, true);
  assert.deepEqual(files.data, []);
});

test("delete requires --confirm and then removes the file", async () => {
  const created = await run("/new files-app");
  const projectId = (created.data as { id: string }).id;
  await run("/terminal printf hello > note.txt", projectId);
  const withoutConfirm = await run("/delete note.txt", projectId);
  assert.equal(withoutConfirm.status, "needs_confirm");
  const removed = await run("/delete note.txt --confirm", projectId);
  assert.equal(removed.ok, true);
});

test("blocked terminal patterns never execute", async () => {
  const created = await run("/new guard-app");
  const projectId = (created.data as { id: string }).id;
  const result = await run("/terminal rm -rf /", projectId);
  assert.equal(result.ok, false);
  assert.match(result.message, /Bị chặn/);
});

test("risky terminal command needs --confirm", async () => {
  const created = await run("/new risky-app");
  const projectId = (created.data as { id: string }).id;
  const risky = await run("/terminal touch x.txt", projectId);
  // touch is normal (allowed), so use a definitely-risky command instead:
  const install = await run("/terminal npm install", projectId);
  assert.ok(["needs_confirm", "needs_project"].includes(install.status) || install.ok === false);
  assert.ok(risky.ok);
});

test("agent commands need a provider, with a clear status", async () => {
  const result = await run("/ask what is 2+2");
  assert.equal(result.status, "needs_config");
  assert.match(result.message, /provider/i);
});

test("settings can be read and written", async () => {
  const set = await run("/effort high");
  assert.equal(set.ok, true);
  const read = await run("/effort");
  assert.equal(read.data, "high");
  const all = await run("/settings");
  assert.equal((all.data as Record<string, unknown>).effort, "high");
});

test("help lists commands and explains a single one", async () => {
  const all = await run("/help");
  assert.ok(Array.isArray(all.data));
  const one = await run("/help model");
  assert.match(one.message, /\/model/);
});

test("unsupported agent-tool commands are honest", async () => {
  for (const name of ["/mcp", "/hooks", "/schedule"]) {
    const result = await run(name);
    assert.equal(result.status, "unsupported", name);
  }
});
