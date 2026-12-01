/** Resolve provider runtimes from DB (encrypted keys) or environment fallbacks. */
import type { Db } from "../db.ts";
import { openSecret } from "../security/crypto.ts";
import { ENV_KEYS, MODELS } from "./catalog.ts";
import { isProviderKind } from "./adapters.ts";
import type { ProviderKind, ProviderRuntime } from "./types.ts";

export interface ProviderRow {
  kind: string;
  label: string;
  base_url: string | null;
  default_model: string | null;
  api_key_cipher: string | null;
  key_hint: string | null;
  account_id: string | null;
  enabled: number;
}

export interface ProviderStatus {
  kind: ProviderKind;
  label: string;
  configured: boolean;
  enabled: boolean;
  source: "db" | "env" | "none";
  baseUrl: string | null;
  defaultModel: string | null;
  keyHint: string | null;
  hasAccountId: boolean;
}

export function envValue(kind: ProviderKind): string | undefined {
  for (const name of ENV_KEYS[kind] ?? []) {
    const value = process.env[name];
    if (value) return value;
  }
  return undefined;
}

export function listProviderRows(db: Db, userId: string): ProviderRow[] {
  return db
    .prepare("SELECT * FROM providers WHERE user_id = ? ORDER BY kind")
    .all(userId) as unknown as ProviderRow[];
}

export function runtimeFor(
  db: Db,
  userId: string,
  kind: ProviderKind,
  opts: { model?: string; allowUnconfigured?: boolean } = {},
): ProviderRuntime | null {
  if (!isProviderKind(kind)) return null;
  const row = db
    .prepare("SELECT * FROM providers WHERE user_id = ? AND kind = ?")
    .get(userId, kind) as unknown as ProviderRow | undefined;

  if (row && row.enabled === 0) return null;

  let apiKey = envValue(kind);
  if (row?.api_key_cipher) {
    try {
      apiKey = openSecret(row.api_key_cipher);
    } catch {
      /* keep env fallback */
    }
  }

  const configured = Boolean(row) || Boolean(apiKey) || (kind === "ollama" && Boolean(process.env.OLLAMA_BASE_URL));
  if (!configured && !opts.allowUnconfigured) return null;

  return {
    kind,
    label: row?.label ?? kind,
    apiKey,
    baseUrl: row?.base_url ?? undefined,
    defaultModel: opts.model || row?.default_model || MODELS[kind][0] || "",
    accountId: row?.account_id ?? process.env.CLOUDFLARE_ACCOUNT_ID,
  };
}

export function providerStatus(db: Db, userId: string, kind: ProviderKind): ProviderStatus {
  const row = db
    .prepare("SELECT * FROM providers WHERE user_id = ? AND kind = ?")
    .get(userId, kind) as unknown as ProviderRow | undefined;
  const env = envValue(kind);
  const source: ProviderStatus["source"] = row ? "db" : env ? "env" : "none";
  return {
    kind,
    label: row?.label ?? kind,
    configured: Boolean(row) || Boolean(env),
    enabled: row ? row.enabled === 1 : true,
    source,
    baseUrl: row?.base_url ?? null,
    defaultModel: row?.default_model ?? MODELS[kind][0] ?? null,
    keyHint: row?.key_hint ?? (env ? "env" : null),
    hasAccountId: Boolean(row?.account_id ?? process.env.CLOUDFLARE_ACCOUNT_ID),
  };
}

export function availableKinds(db: Db, userId: string): ProviderKind[] {
  return listProviderRows(db, userId)
    .filter((r) => r.enabled === 1)
    .map((r) => r.kind)
    .filter(isProviderKind);
}
