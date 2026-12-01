/** Projects + workspace files with strict path jailing. */
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import {
  cp,
  lstat,
  mkdir,
  readdir,
  readFile,
  rename,
  rm,
  stat,
  writeFile,
} from "node:fs/promises";
import { existsSync, mkdirSync } from "node:fs";
import { basename, dirname, join, relative, resolve, sep } from "node:path";
import type { Db } from "../db.ts";
import { newId, now } from "../db.ts";
import { HttpError } from "../http/respond.ts";
import { ensureDirs, paths } from "../config.ts";

const execFileAsync = promisify(execFile);

export interface Project {
  id: string;
  name: string;
  description: string | null;
  createdAt: number;
  updatedAt: number;
}

const HIDDEN = new Set([".git", "node_modules", ".DS_Store", ".build"]);

function toProject(row: Record<string, unknown>): Project {
  return {
    id: String(row.id),
    name: String(row.name),
    description: (row.description as string | null) ?? null,
    createdAt: Number(row.created_at),
    updatedAt: Number(row.updated_at),
  };
}

export function createProject(db: Db, userId: string, name: string, description?: string): Project {
  const clean = name.trim().slice(0, 80);
  if (!/^[A-Za-z0-9][A-Za-z0-9 ._-]*$/.test(clean)) {
    throw new HttpError(400, "validation_error", "Project name may only contain letters, digits, space, . _ -");
  }
  const id = newId();
  db.prepare(
    "INSERT INTO projects (id, user_id, name, description, created_at, updated_at) VALUES (?,?,?,?,?,?)",
  ).run(id, userId, clean, description?.slice(0, 500) ?? null, now(), now());
  mkdirSync(resolve(paths.workspaces, id), { recursive: true });
  return { id, name: clean, description: description ?? null, createdAt: now(), updatedAt: now() };
}

export function listProjects(db: Db, userId: string): Project[] {
  const rows = db
    .prepare("SELECT * FROM projects WHERE user_id = ? ORDER BY updated_at DESC")
    .all(userId) as Array<Record<string, unknown>>;
  return rows.map(toProject);
}

export function getProject(db: Db, userId: string, ref: string): Project {
  const row = db
    .prepare("SELECT * FROM projects WHERE user_id = ? AND (id = ? OR name = ?)")
    .get(userId, ref, ref) as Record<string, unknown> | undefined;
  if (!row) throw new HttpError(404, "project_not_found", `Project "${ref}" not found`);
  return toProject(row);
}

export function touchProject(db: Db, projectId: string): void {
  db.prepare("UPDATE projects SET updated_at = ? WHERE id = ?").run(now(), projectId);
}

export function projectRoot(db: Db, userId: string, ref: string): { project: Project; root: string } {
  const project = getProject(db, userId, ref);
  const root = resolve(paths.workspaces, project.id);
  mkdirSync(root, { recursive: true });
  return { project, root };
}

/** Resolve a user-supplied relative path, guaranteeing it stays inside root. */
export function safeResolve(root: string, relPath: string): string {
  const cleanRel = (relPath ?? "").replace(/^\/+/, "");
  const target = resolve(root, cleanRel);
  const rel = relative(root, target);
  if (rel.startsWith("..") || rel.includes(`..${sep}`) || resolve(root + sep + rel) !== target) {
    throw new HttpError(400, "path_escape", "Path escapes the project workspace");
  }
  if (target !== root && !resolve(target).startsWith(resolve(root) + sep)) {
    throw new HttpError(400, "path_escape", "Path escapes the project workspace");
  }
  return target;
}

export interface FileEntry {
  name: string;
  path: string;
  type: "file" | "dir";
  size: number;
  modifiedAt: number;
}

export async function listDir(root: string, relPath = ""): Promise<FileEntry[]> {
  const dir = safeResolve(root, relPath);
  const entries = await readdir(dir, { withFileTypes: true });
  const out: FileEntry[] = [];
  for (const entry of entries) {
    if (HIDDEN.has(entry.name)) continue;
    const full = join(dir, entry.name);
    const info = await lstat(full);
    out.push({
      name: entry.name,
      path: relative(root, full),
      type: info.isDirectory() ? "dir" : "file",
      size: info.size,
      modifiedAt: Math.round(info.mtimeMs),
    });
  }
  return out.sort((a, b) => (a.type === b.type ? a.name.localeCompare(b.name) : a.type === "dir" ? -1 : 1));
}

export interface TreeNode {
  name: string;
  path: string;
  type: "file" | "dir";
  children?: TreeNode[];
}

export async function buildTree(root: string, relPath = "", depth = 3): Promise<TreeNode[]> {
  if (depth <= 0) return [];
  const entries = await listDir(root, relPath);
  const nodes: TreeNode[] = [];
  for (const entry of entries.slice(0, 500)) {
    const node: TreeNode = { name: entry.name, path: entry.path, type: entry.type };
    if (entry.type === "dir" && depth > 1) node.children = await buildTree(root, entry.path, depth - 1);
    nodes.push(node);
  }
  return nodes;
}

const MAX_READ_BYTES = 2 * 1024 * 1024;

export async function readTextFile(root: string, relPath: string): Promise<{ path: string; content: string; truncated: boolean }> {
  const target = safeResolve(root, relPath);
  const info = await stat(target);
  if (!info.isFile()) throw new HttpError(400, "not_a_file", "Path is not a file");
  const raw = await readFile(target);
  const truncated = raw.length > MAX_READ_BYTES;
  return {
    path: relative(root, target),
    content: raw.subarray(0, MAX_READ_BYTES).toString("utf8"),
    truncated,
  };
}

export async function writeTextFile(root: string, relPath: string, content: string): Promise<void> {
  const target = safeResolve(root, relPath);
  await mkdir(dirname(target), { recursive: true });
  await writeFile(target, content, "utf8");
}

export async function renamePath(root: string, from: string, to: string): Promise<void> {
  const src = safeResolve(root, from);
  const dst = safeResolve(root, to);
  if (!existsSync(src)) throw new HttpError(404, "not_found", `Path not found: ${from}`);
  await mkdir(dirname(dst), { recursive: true });
  await rename(src, dst);
}

export async function movePath(root: string, from: string, to: string): Promise<void> {
  await renamePath(root, from, to);
}

export async function copyPath(root: string, from: string, to: string): Promise<void> {
  const src = safeResolve(root, from);
  const dst = safeResolve(root, to);
  if (!existsSync(src)) throw new HttpError(404, "not_found", `Path not found: ${from}`);
  await mkdir(dirname(dst), { recursive: true });
  await cp(src, dst, { recursive: true, errorOnExist: true, force: false });
}

export async function deletePath(root: string, relPath: string): Promise<void> {
  const target = safeResolve(root, relPath);
  if (target === resolve(root)) throw new HttpError(400, "invalid_path", "Refusing to delete the project root");
  await rm(target, { recursive: true, force: false });
}

export async function searchFiles(root: string, query: string, limit = 50): Promise<FileEntry[]> {
  const needle = query.toLowerCase();
  const hits: FileEntry[] = [];
  const walk = async (dir: string): Promise<void> => {
    if (hits.length >= limit) return;
    for (const entry of await listDir(root, dir)) {
      if (hits.length >= limit) return;
      if (entry.name.toLowerCase().includes(needle) && entry.type === "file") hits.push(entry);
      if (entry.type === "dir") await walk(entry.path);
    }
  };
  await walk("");
  return hits;
}

export interface GrepHit {
  path: string;
  line: number;
  text: string;
}

export async function grepFiles(root: string, query: string, limit = 100): Promise<GrepHit[]> {
  const hits: GrepHit[] = [];
  const walk = async (dir: string): Promise<void> => {
    if (hits.length >= limit) return;
    for (const entry of await listDir(root, dir)) {
      if (hits.length >= limit) return;
      if (entry.type === "dir") {
        await walk(entry.path);
        continue;
      }
      if (entry.size > MAX_READ_BYTES) continue;
      const buf = await readFile(safeResolve(root, entry.path));
      if (buf.includes(0)) continue; // skip binary
      const lines = buf.toString("utf8").split("\n");
      for (let i = 0; i < lines.length && hits.length < limit; i += 1) {
        const line = lines[i]!;
        if (line.toLowerCase().includes(query.toLowerCase())) {
          hits.push({ path: entry.path, line: i + 1, text: line.slice(0, 300) });
        }
      }
    }
  };
  await walk("");
  return hits;
}

/** Project manifests -> best-effort toolchain detection (no execution here). */
export async function detectToolchain(root: string): Promise<{
  kind: string;
  install?: string;
  build?: string;
  test?: string;
  lint?: string;
  format?: string;
}> {
  if (existsSync(resolve(root, "package.json"))) {
    let scripts: Record<string, string> = {};
    try {
      scripts = JSON.parse(await readFile(resolve(root, "package.json"), "utf8")).scripts ?? {};
    } catch {
      /* ignore malformed manifest */
    }
    const has = (n: string) => Boolean(scripts[n]);
    const pm = existsSync(resolve(root, "pnpm-lock.yaml"))
      ? "pnpm"
      : existsSync(resolve(root, "yarn.lock"))
        ? "yarn"
        : existsSync(resolve(root, "bun.lockb"))
          ? "bun"
          : "npm";
    return {
      kind: "node",
      install: `${pm} install`,
      build: has("build") ? `${pm} run build` : undefined,
      test: has("test") ? `${pm} test` : undefined,
      lint: has("lint") ? `${pm} run lint` : undefined,
      format: has("format") ? `${pm} run format` : undefined,
    };
  }
  if (existsSync(resolve(root, "pyproject.toml")) || existsSync(resolve(root, "requirements.txt"))) {
    return { kind: "python", install: "pip install -r requirements.txt", test: "python -m pytest", lint: "python -m ruff check .", format: "python -m ruff format ." };
  }
  if (existsSync(resolve(root, "go.mod"))) {
    return { kind: "go", build: "go build ./...", test: "go test ./...", lint: "go vet ./..." };
  }
  if (existsSync(resolve(root, "Cargo.toml"))) {
    return { kind: "rust", build: "cargo build", test: "cargo test", lint: "cargo clippy", format: "cargo fmt" };
  }
  if (existsSync(resolve(root, "Package.swift"))) {
    return { kind: "swift", build: "swift build", test: "swift test" };
  }
  return { kind: "unknown" };
}

export interface ExportResult {
  artifact: string;
  path: string;
  size: number;
}

export async function exportProjectZip(db: Db, userId: string, ref: string): Promise<ExportResult> {
  ensureDirs();
  const { project, root } = projectRoot(db, userId, ref);
  const stamp = new Date().toISOString().replace(/[:.]/g, "-");
  const zipPath = resolve(paths.artifacts, `${project.name.replace(/\s+/g, "-")}-${stamp}.zip`);
  await execFileAsync("zip", ["-r", "-q", zipPath, "."], { cwd: root, timeout: 60_000 });
  const info = await stat(zipPath);
  return { artifact: basename(zipPath), path: zipPath, size: info.size };
}

export async function listArtifacts(): Promise<Array<{ name: string; size: number; modifiedAt: number }>> {
  if (!existsSync(paths.artifacts)) return [];
  const entries = await readdir(paths.artifacts, { withFileTypes: true });
  const out: Array<{ name: string; size: number; modifiedAt: number }> = [];
  for (const entry of entries) {
    if (!entry.isFile()) continue;
    const info = await stat(resolve(paths.artifacts, entry.name));
    out.push({ name: entry.name, size: info.size, modifiedAt: Math.round(info.mtimeMs) });
  }
  return out.sort((a, b) => b.modifiedAt - a.modifiedAt);
}
