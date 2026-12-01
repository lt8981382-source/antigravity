import test from "node:test";
import assert from "node:assert/strict";
import { createServer, type Server } from "node:http";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

process.env.DATA_DIR = mkdtempSync(join(tmpdir(), "ag-prov-"));
process.env.LOG_LEVEL = "silent";

const { initDb } = await import("../src/db.ts");
const { registerUser } = await import("../src/security/auth.ts");
const { chatStream, candidateKinds } = await import("../src/providers/manager.ts");
const { setSetting } = await import("../src/settings.ts");
const { adapterFor } = await import("../src/providers/adapters.ts");

const db = initDb(join(process.env.DATA_DIR!, "test.sqlite"));
const user = registerUser(db, "prov@test.dev", "password123");

function listen(handler: Parameters<typeof createServer>[0]): Promise<{ server: Server; url: string }> {
  return new Promise((resolve) => {
    const server = createServer(handler);
    server.listen(0, "127.0.0.1", () => {
      const addr = server.address();
      const port = typeof addr === "object" && addr ? addr.port : 0;
      resolve({ server, url: `http://127.0.0.1:${port}` });
    });
  });
}

function openAiSse(textChunks: string[], usage = { prompt_tokens: 7, completion_tokens: 3 }) {
  return async (req: import("node:http").IncomingMessage, res: import("node:http").ServerResponse) => {
    res.writeHead(200, { "content-type": "text/event-stream" });
    for (const text of textChunks) {
      res.write(`data: ${JSON.stringify({ choices: [{ delta: { content: text } }] })}\n\n`);
    }
    res.write(`data: ${JSON.stringify({ choices: [{ delta: {} }], usage })}\n\n`);
    res.write("data: [DONE]\n\n");
    res.end();
  };
}

test("openai-compatible adapter streams text and usage", async () => {
  const { server, url } = await listen((_req, res) => {
    res.writeHead(200, { "content-type": "text/event-stream" });
    res.write('data: {"choices":[{"delta":{"content":"hello "}}]}\n\n');
    res.write('data: {"choices":[{"delta":{"content":"world"}}]}\n\n');
    res.write('data: {"usage":{"prompt_tokens":5,"completion_tokens":2}}\n\n');
    res.write("data: [DONE]\n\n");
    res.end();
  });
  try {
    const adapter = adapterFor("openai");
    const chunks = [];
    for await (const chunk of adapter.stream(
      { kind: "openai", label: "openai", apiKey: "test", defaultModel: "gpt-4o-mini", baseUrl: url },
      { model: "gpt-4o-mini", messages: [{ role: "user", content: "hi" }] },
    )) {
      chunks.push(chunk);
    }
    const text = chunks.filter((c) => c.type === "text").map((c) => (c as { text: string }).text).join("");
    assert.equal(text, "hello world");
    const usage = chunks.find((c) => c.type === "usage") as { tokensIn: number; tokensOut: number };
    assert.equal(usage.tokensIn, 5);
    assert.equal(usage.tokensOut, 2);
    assert.ok(chunks.some((c) => c.type === "done"));
  } finally {
    server.close();
  }
});

test("manager falls back to the next provider when the first fails", async () => {
  const failing = await listen((_req, res) => {
    res.writeHead(500, { "content-type": "application/json" });
    res.end('{"error":"boom"}');
  });
  const good = await listen((_req, res) => {
    res.writeHead(200, { "content-type": "text/event-stream" });
    res.write('data: {"choices":[{"delta":{"content":"fallback-ok"}}]}\n\n');
    res.write("data: [DONE]\n\n");
    res.end();
  });
  try {
    process.env.OPENAI_API_KEY = "test-openai";
    process.env.GROQ_API_KEY = "test-groq";
    db.prepare(
      "INSERT OR REPLACE INTO providers (user_id, kind, label, base_url, default_model, enabled, created_at, updated_at) VALUES (?,?,?,?,?,1,?,?)",
    ).run(user.id, "openai", "OpenAI", failing.url, "gpt-4o-mini", Date.now(), Date.now());
    db.prepare(
      "INSERT OR REPLACE INTO providers (user_id, kind, label, base_url, default_model, enabled, created_at, updated_at) VALUES (?,?,?,?,?,1,?,?)",
    ).run(user.id, "groq", "Groq", good.url, "llama-3.1-8b-instant", Date.now(), Date.now());
    setSetting(db, user.id, "fallback_order", ["openai", "groq"]);

    const events = [];
    for await (const event of chatStream(db, user.id, {
      messages: [{ role: "user", content: "ping" }],
      allowFallback: true,
    })) {
      events.push(event);
    }
    const text = events.filter((e) => e.chunk.type === "text").map((e) => (e.chunk as { text: string }).text).join("");
    assert.equal(text, "fallback-ok");
    assert.equal(events.at(-1)?.provider, "groq");
  } finally {
    failing.server.close();
    good.server.close();
    delete process.env.OPENAI_API_KEY;
    delete process.env.GROQ_API_KEY;
  }
});

test("no configured provider produces a clear no_provider error", async () => {
  const { initDb: freshInit } = await import("../src/db.ts");
  const other = freshInit(join(process.env.DATA_DIR!, "fresh.sqlite"));
  const otherUser = (await import("../src/security/auth.ts")).registerUser(other, "fresh@test.dev", "password123");
  const kinds = candidateKinds(other, otherUser.id, {});
  assert.deepEqual(kinds, []);
  await assert.rejects(async () => {
    for await (const _ of chatStream(other, otherUser.id, { messages: [{ role: "user", content: "x" }] })) {
      /* drain */
    }
  }, /No AI provider is configured/);
});

test("gemini adapter parses SSE candidates", async () => {
  const { server, url } = await listen((_req, res) => {
    res.writeHead(200, { "content-type": "text/event-stream" });
    res.write('data: {"candidates":[{"content":{"parts":[{"text":"xin "}]}}]}\n\n');
    res.write('data: {"candidates":[{"content":{"parts":[{"text":"chào"}]}}]}\n\n');
    res.write('data: {"usageMetadata":{"promptTokenCount":3,"candidatesTokenCount":2}}\n\n');
    res.end();
  });
  try {
    const adapter = adapterFor("gemini");
    const chunks = [];
    for await (const chunk of adapter.stream(
      { kind: "gemini", label: "gemini", apiKey: "k", defaultModel: "gemini-2.0-flash", baseUrl: url },
      { model: "gemini-2.0-flash", messages: [{ role: "user", content: "hi" }] },
    )) {
      chunks.push(chunk);
    }
    const text = chunks.filter((c) => c.type === "text").map((c) => (c as { text: string }).text).join("");
    assert.equal(text, "xin chào");
  } finally {
    server.close();
  }
});

test("adapter factory rejects unknown kinds", async () => {
  const { isProviderKind } = await import("../src/providers/adapters.ts");
  assert.equal(isProviderKind("nope"), false);
  assert.equal(isProviderKind("anthropic"), true);
});
