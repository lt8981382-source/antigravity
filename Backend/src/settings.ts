/** Per-user key/value settings with JSON values. */
import type { Db } from "./db.ts";

export function getSetting<T>(db: Db, userId: string, key: string, fallback: T): T {
  const row = db.prepare("SELECT value FROM settings WHERE user_id = ? AND key = ?").get(userId, key) as
    | { value: string }
    | undefined;
  if (!row) return fallback;
  try {
    return JSON.parse(row.value) as T;
  } catch {
    return fallback;
  }
}

export function setSetting(db: Db, userId: string, key: string, value: unknown): void {
  db.prepare(
    `INSERT INTO settings (user_id, key, value) VALUES (?,?,?)
     ON CONFLICT(user_id, key) DO UPDATE SET value = excluded.value`,
  ).run(userId, key, JSON.stringify(value));
}

export function allSettings(db: Db, userId: string): Record<string, unknown> {
  const rows = db.prepare("SELECT key, value FROM settings WHERE user_id = ?").all(userId) as Array<{
    key: string;
    value: string;
  }>;
  const out: Record<string, unknown> = {};
  for (const row of rows) {
    try {
      out[row.key] = JSON.parse(row.value);
    } catch {
      out[row.key] = row.value;
    }
  }
  return out;
}
