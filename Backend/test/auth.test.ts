import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

process.env.DATA_DIR = mkdtempSync(join(tmpdir(), "ag-auth-"));
process.env.LOG_LEVEL = "silent";

const { initDb } = await import("../src/db.ts");
const { registerUser, loginUser, authenticate, logout, normalizeEmail } = await import("../src/security/auth.ts");
const { hashPassword, verifyPassword, sealSecret, openSecret, maskSecret } = await import("../src/security/crypto.ts");
const { rateLimit, resetRateLimiter } = await import("../src/security/rateLimit.ts");

const db = initDb(join(process.env.DATA_DIR!, "test.sqlite"));

test("password hashes are salted scrypt and verify correctly", () => {
  const a = hashPassword("correct horse");
  const b = hashPassword("correct horse");
  assert.notEqual(a, b, "salts must differ");
  assert.ok(a.startsWith("scrypt$"));
  assert.equal(verifyPassword("correct horse", a), true);
  assert.equal(verifyPassword("wrong", a), false);
  assert.equal(verifyPassword("x", "garbage"), false);
});

test("secrets are sealed with AES-GCM and round-trip", () => {
  const sealed = sealSecret("sk-secret-value-123");
  assert.ok(sealed.startsWith("v1:"));
  assert.notEqual(sealed, "sk-secret-value-123");
  assert.equal(openSecret(sealed), "sk-secret-value-123");
  assert.equal(maskSecret("sk-secret-value-123"), "sk-s••••-123");
});

test("register + login + authenticate + logout", () => {
  const user = registerUser(db, "  User@Example.COM ", "password123", "User");
  assert.equal(user.email, "user@example.com");

  const session = loginUser(db, "user@example.com", "password123", "127.0.0.1");
  assert.ok(session.token.length > 20);

  const req = { headers: { authorization: `Bearer ${session.token}` } } as never;
  const restored = authenticate(db, req);
  assert.equal(restored?.id, user.id);

  logout(db, session.token);
  assert.equal(authenticate(db, req), null);
});

test("duplicate email, weak password and wrong password are rejected", () => {
  registerUser(db, "dup@test.dev", "password123");
  assert.throws(() => registerUser(db, "dup@test.dev", "password123"), /already registered/);
  assert.throws(() => registerUser(db, "weak@test.dev", "short"), /at least 8/);
  assert.throws(() => registerUser(db, "bad-email", "password123"), /Invalid email/);
  assert.throws(() => loginUser(db, "dup@test.dev", "nope", "ip"), /Invalid email or password/);
});

test("missing/invalid authorization headers return null", () => {
  assert.equal(authenticate(db, { headers: {} } as never), null);
  assert.equal(authenticate(db, { headers: { authorization: "Basic abc" } } as never), null);
  assert.equal(authenticate(db, { headers: { authorization: "Bearer not-a-token" } } as never), null);
});

test("expired sessions are not accepted", () => {
  const user = registerUser(db, "exp@test.dev", "password123");
  const session = loginUser(db, "exp@test.dev", "password123", "ip");
  db.prepare("UPDATE sessions SET expires_at = ? WHERE user_id = ?").run(Date.now() - 1000, user.id);
  assert.equal(authenticate(db, { headers: { authorization: `Bearer ${session.token}` } } as never), null);
});

test("normalizeEmail trims and lowercases", () => {
  assert.equal(normalizeEmail("  A@B.CO "), "a@b.co");
});

test("rate limiter blocks after the limit", () => {
  resetRateLimiter();
  rateLimit("k", 2, 60_000);
  rateLimit("k", 2, 60_000);
  assert.throws(() => rateLimit("k", 2, 60_000), /Too many requests/);
  resetRateLimiter();
});
