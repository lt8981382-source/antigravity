/**
 * Central configuration. Every value can be overridden with an environment
 * variable. Secrets are never hardcoded; the master key is read from env or
 * generated once into DATA_DIR/master.key with 0600 permissions.
 */
import { chmodSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { randomBytes } from "node:crypto";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
export const REPO_ROOT = resolve(here, "..", "..");

function envInt(name: string, fallback: number): number {
  const raw = process.env[name];
  if (!raw) return fallback;
  const n = Number.parseInt(raw, 10);
  return Number.isFinite(n) ? n : fallback;
}

function envBool(name: string, fallback: boolean): boolean {
  const raw = process.env[name];
  if (raw === undefined) return fallback;
  return ["1", "true", "yes", "on"].includes(raw.toLowerCase());
}

export const config = {
  host: process.env.HOST ?? "127.0.0.1",
  port: envInt("PORT", 8787),
  dataDir: resolve(process.env.DATA_DIR ?? resolve(REPO_ROOT, "Backend", "data")),
  maxBodyBytes: envInt("MAX_BODY_BYTES", 1024 * 1024),
  tokenTtlDays: envInt("TOKEN_TTL_DAYS", 30),
  allowRegistration: envBool("ALLOW_REGISTRATION", true),
  corsOrigin: process.env.CORS_ORIGIN ?? "",
  masterKeyEnv: process.env.ANTIGRAVITY_MASTER_KEY ?? "",
  terminalTimeoutMs: envInt("TERMINAL_TIMEOUT_MS", 30_000),
  terminalMaxOutputBytes: envInt("TERMINAL_MAX_OUTPUT_BYTES", 256 * 1024),
  chatTimeoutMs: envInt("CHAT_TIMEOUT_MS", 120_000),
  trustProxy: envBool("TRUST_PROXY", false),
  logLevel: process.env.LOG_LEVEL ?? "info",
} as const;

export const paths = {
  db: resolve(config.dataDir, "antigravity.sqlite"),
  workspaces: resolve(config.dataDir, "workspaces"),
  keyFile: resolve(config.dataDir, "master.key"),
  artifacts: resolve(config.dataDir, "artifacts"),
};

export function ensureDirs(): void {
  for (const dir of [config.dataDir, paths.workspaces, paths.artifacts]) {
    mkdirSync(dir, { recursive: true, mode: 0o700 });
  }
}

let cachedKey: Buffer | null = null;

/** 32-byte master key: env (base64) or a 0600 file generated once. */
export function loadMasterKey(): Buffer {
  if (cachedKey) return cachedKey;
  if (config.masterKeyEnv) {
    const key = Buffer.from(config.masterKeyEnv, "base64");
    if (key.length !== 32) throw new Error("ANTIGRAVITY_MASTER_KEY must be 32 bytes base64");
    cachedKey = key;
    return key;
  }
  ensureDirs();
  if (existsSync(paths.keyFile)) {
    const key = Buffer.from(readFileSync(paths.keyFile, "utf8").trim(), "base64");
    if (key.length !== 32) throw new Error("master.key is corrupt (expected 32 bytes base64)");
    cachedKey = key;
    return key;
  }
  const key = randomBytes(32);
  writeFileSync(paths.keyFile, key.toString("base64") + "\n", { mode: 0o600 });
  try {
    chmodSync(paths.keyFile, 0o600);
  } catch {
    /* best effort on non-POSIX */
  }
  cachedKey = key;
  return key;
}
