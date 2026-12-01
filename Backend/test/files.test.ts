import test from "node:test";
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

process.env.DATA_DIR = mkdtempSync(join(tmpdir(), "ag-files-"));
process.env.LOG_LEVEL = "silent";

const execFileAsync = promisify(execFile);
const { initDb } = await import("../src/db.ts");
const { registerUser } = await import("../src/security/auth.ts");
const ws = await import("../src/workspace/projects.ts");

const db = initDb(join(process.env.DATA_DIR!, "test.sqlite"));
const user = registerUser(db, "files@test.dev", "password123");

test("path jail rejects traversal and keeps absolute-looking paths inside", async () => {
  const project = ws.createProject(db, user.id, "jail-test");
  const { root } = ws.projectRoot(db, user.id, project.id);
  assert.throws(() => ws.safeResolve(root, "../escape.txt"), /escapes/);
  assert.throws(() => ws.safeResolve(root, "a/../../escape.txt"), /escapes/);
  const absolute = ws.safeResolve(root, "/etc/passwd");
  assert.ok(absolute.startsWith(root), "absolute path must be treated as relative to project");
});

test("write, read, rename, copy, delete and search", async () => {
  const project = ws.createProject(db, user.id, "files-ops");
  const { root } = ws.projectRoot(db, user.id, project.id);
  await ws.writeTextFile(root, "src/index.ts", "export const answer = 42;\n");
  await ws.writeTextFile(root, "README.md", "# demo\n");

  const read = await ws.readTextFile(root, "src/index.ts");
  assert.equal(read.content.includes("answer = 42"), true);

  const tree = await ws.buildTree(root, "", 3);
  assert.equal(tree.some((n) => n.name === "src"), true);

  await ws.renamePath(root, "README.md", "docs/README.md");
  assert.equal((await ws.readTextFile(root, "docs/README.md")).content.includes("demo"), true);

  await ws.copyPath(root, "docs/README.md", "docs/COPY.md");
  assert.equal((await ws.readTextFile(root, "docs/COPY.md")).content.includes("demo"), true);

  const byName = await ws.searchFiles(root, "index");
  assert.ok(byName.some((f) => f.path.endsWith("index.ts")));

  const grep = await ws.grepFiles(root, "answer");
  assert.ok(grep.length >= 1);
  assert.equal(grep[0]?.line, 1);

  await ws.deletePath(root, "docs/COPY.md");
  await assert.rejects(async () => ws.readTextFile(root, "docs/COPY.md"));
});

test("deleting the project root is refused", async () => {
  const project = ws.createProject(db, user.id, "root-guard");
  const { root } = ws.projectRoot(db, user.id, project.id);
  await assert.rejects(async () => ws.deletePath(root, "."), /Refusing/);
});

test("project export produces a real ZIP", async () => {
  const project = ws.createProject(db, user.id, "zip-test");
  const { root } = ws.projectRoot(db, user.id, project.id);
  await ws.writeTextFile(root, "main.py", "print('hi')\n");
  const exported = await ws.exportProjectZip(db, user.id, project.id);
  assert.ok(exported.size > 0);
  const { stdout } = await execFileAsync("unzip", ["-Z1", exported.path]);
  assert.ok(stdout.includes("main.py"));
});

test("toolchain detection reads package.json scripts", async () => {
  const project = ws.createProject(db, user.id, "toolchain");
  const { root } = ws.projectRoot(db, user.id, project.id);
  await ws.writeTextFile(root, "package.json", JSON.stringify({ scripts: { build: "tsc", test: "vitest" } }));
  const detected = await ws.detectToolchain(root);
  assert.equal(detected.kind, "node");
  assert.equal(detected.build, "npm run build");
  assert.equal(detected.test, "npm test");
});

test("projects are scoped per user", async () => {
  const other = registerUser(db, user.id === "x" ? "x2@test.dev" : "other@test.dev", "password123");
  const project = ws.createProject(db, user.id, "private-scope");
  assert.throws(() => ws.getProject(db, other.id, project.id), /not found/);
});
