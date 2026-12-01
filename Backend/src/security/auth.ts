/** Authentication: scrypt password hashing + opaque bearer tokens stored hashed. */
import type { IncomingMessage } from "node:http";
import type { Db } from "../db.ts";
import { now } from "../db.ts";
import { hashPassword, newId, randomToken, sha256Hex, verifyPassword } from "./crypto.ts";
import { config } from "../config.ts";
import { HttpError, assertString } from "../http/respond.ts";
import { bearer } from "../http/router.ts";
import type { AuthUser } from "../http/router.ts";

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export interface Session {
  token: string;
  expiresAt: number;
  user: AuthUser;
}

export function normalizeEmail(input: string): string {
  return input.trim().toLowerCase();
}

export function registerUser(db: Db, email: string, password: string, displayName?: string): AuthUser {
  if (!config.allowRegistration) {
    throw new HttpError(403, "registration_disabled", "Registration is disabled");
  }
  const clean = normalizeEmail(assertString(email, "email", 254));
  if (!EMAIL_RE.test(clean)) throw new HttpError(400, "validation_error", "Invalid email address");
  const pwd = assertString(password, "password", 1024);
  if (pwd.length < 8) {
    throw new HttpError(400, "weak_password", "Password must be at least 8 characters");
  }
  const existing = db.prepare("SELECT id FROM users WHERE email = ?").get(clean);
  if (existing) throw new HttpError(409, "email_taken", "Email already registered");

  const user: AuthUser = { id: newId(), email: clean };
  db.prepare(
    "INSERT INTO users (id, email, password_hash, display_name, created_at) VALUES (?,?,?,?,?)",
  ).run(user.id, user.email, hashPassword(pwd), displayName?.slice(0, 80) ?? null, now());
  return user;
}

export function loginUser(db: Db, email: string, password: string, ip: string): Session {
  const clean = normalizeEmail(assertString(email, "email", 254));
  const pwd = assertString(password, "password", 1024);
  const row = db
    .prepare("SELECT id, email, password_hash FROM users WHERE email = ?")
    .get(clean) as { id: string; email: string; password_hash: string } | undefined;
  // Constant-ish behaviour: always run a hash comparison to reduce user enumeration.
  const dummy = "scrypt$16384$8$1$AAAAAAAAAAAAAAAAAAAAAA==$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
  const ok = verifyPassword(pwd, row?.password_hash ?? dummy) && Boolean(row);
  if (!ok || !row) throw new HttpError(401, "invalid_credentials", "Invalid email or password");

  const token = randomToken(32);
  const expiresAt = now() + config.tokenTtlDays * 86_400_000;
  db.prepare(
    "INSERT INTO sessions (token_hash, user_id, created_at, expires_at, ip) VALUES (?,?,?,?,?)",
  ).run(sha256Hex(token), row.id, now(), expiresAt, ip);
  return { token, expiresAt, user: { id: row.id, email: row.email } };
}

export function authenticate(db: Db, req: IncomingMessage): AuthUser | null {
  const token = bearer(req);
  if (!token) return null;
  const row = db
    .prepare(
      `SELECT u.id AS id, u.email AS email FROM sessions s
       JOIN users u ON u.id = s.user_id
       WHERE s.token_hash = ? AND s.expires_at > ?`,
    )
    .get(sha256Hex(token), now()) as { id: string; email: string } | undefined;
  return row ?? null;
}

export function logout(db: Db, token: string | null): void {
  if (!token) return;
  db.prepare("DELETE FROM sessions WHERE token_hash = ?").run(sha256Hex(token));
}

export function purgeExpiredSessions(db: Db): void {
  db.prepare("DELETE FROM sessions WHERE expires_at <= ?").run(now());
}
