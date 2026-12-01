/** Provider adapters. Each adapter speaks the provider's real HTTP protocol. */
import type {
  ChatParams,
  ProviderAdapter,
  ProviderKind,
  ProviderRuntime,
  StreamChunk,
} from "./types.ts";
import { estimateTokens } from "./types.ts";
import { iterateSse, sseJson } from "./sse.ts";

export class ProviderError extends Error {
  readonly status: number;
  readonly retryable: boolean;
  readonly provider: string;

  constructor(provider: string, status: number, message: string, retryable = false) {
    super(`[${provider}] ${message}`);
    this.provider = provider;
    this.status = status;
    this.retryable = retryable;
  }
}

const TIMEOUT_MS = 60_000;

function timeoutSignal(outer?: AbortSignal): AbortSignal {
  const timeout = AbortSignal.timeout(TIMEOUT_MS);
  return outer ? AbortSignal.any([outer, timeout]) : timeout;
}

async function ensureOk(res: Response, provider: string): Promise<void> {
  if (res.ok) return;
  const text = (await res.text().catch(() => "")).slice(0, 500);
  throw new ProviderError(provider, res.status, `HTTP ${res.status}: ${text}`, res.status === 429 || res.status >= 500);
}

function trimBase(base: string): string {
  return base.replace(/\/+$/, "");
}

/* ------------------------------- OpenAI ---------------------------------- */

export function openAiCompatible(
  kind: ProviderKind,
  defaultBaseUrl: string,
  opts: { freeTier?: boolean; requireKey?: boolean; label?: string } = {},
): ProviderAdapter {
  const requireKey = opts.requireKey ?? true;
  return {
    kind,
    supportsStreaming: true,
    freeTier: opts.freeTier ?? false,
    defaultBaseUrl,
    async *stream(runtime, params) {
      if (requireKey && !runtime.apiKey) {
        throw new ProviderError(kind, 0, "API key is not configured", false);
      }
      const res = await fetch(`${trimBase(runtime.baseUrl || defaultBaseUrl)}/chat/completions`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          ...(runtime.apiKey ? { authorization: `Bearer ${runtime.apiKey}` } : {}),
        },
        body: JSON.stringify({
          model: params.model,
          messages: params.messages,
          stream: true,
          temperature: params.temperature ?? 0.7,
          max_tokens: params.maxTokens,
        }),
        signal: timeoutSignal(params.signal),
      });
      await ensureOk(res, kind);
      if (!res.body) throw new ProviderError(kind, 0, "Empty response body");

      let outChars = 0;
      let sawUsage = false;
      for await (const frame of iterateSse(res.body)) {
        if (frame.data === "[DONE]") break;
        const payload = sseJson(frame) as {
          choices?: Array<{ delta?: { content?: string } }>;
          usage?: { prompt_tokens?: number; completion_tokens?: number };
        } | null;
        const text = payload?.choices?.[0]?.delta?.content;
        if (typeof text === "string" && text.length > 0) {
          outChars += text.length;
          yield { type: "text", text };
        }
        if (payload?.usage) {
          sawUsage = true;
          yield {
            type: "usage",
            tokensIn: payload.usage.prompt_tokens ?? 0,
            tokensOut: payload.usage.completion_tokens ?? 0,
          };
        }
      }
      if (!sawUsage) yield { type: "usage", tokensIn: 0, tokensOut: estimateTokens("x".repeat(outChars)) };
      yield { type: "done" };
    },
    async listModels(runtime) {
      const res = await fetch(`${trimBase(runtime.baseUrl || defaultBaseUrl)}/models`, {
        headers: runtime.apiKey ? { authorization: `Bearer ${runtime.apiKey}` } : {},
        signal: timeoutSignal(),
      });
      await ensureOk(res, kind);
      const data = (await res.json()) as { data?: Array<{ id?: string }> };
      return (data.data ?? []).map((m) => m.id).filter((id): id is string => Boolean(id));
    },
    async test(runtime) {
      const started = Date.now();
      try {
        const models = await this.listModels(runtime);
        return {
          ok: true,
          detail: models.length > 0 ? `${models.length} models available` : "Endpoint reachable",
          latencyMs: Date.now() - started,
        };
      } catch (err) {
        return { ok: false, detail: (err as Error).message, latencyMs: Date.now() - started };
      }
    },
  };
}

/* ------------------------------ Anthropic -------------------------------- */

const anthropicAdapter: ProviderAdapter = {
  kind: "anthropic",
  supportsStreaming: true,
  freeTier: false,
  defaultBaseUrl: "https://api.anthropic.com",
  async *stream(runtime, params) {
    if (!runtime.apiKey) throw new ProviderError("anthropic", 0, "API key is not configured");
    const system = params.messages.filter((m) => m.role === "system").map((m) => m.content).join("\n\n");
    const messages = params.messages.filter((m) => m.role !== "system");
    const res = await fetch(`${trimBase(runtime.baseUrl || this.defaultBaseUrl)}/v1/messages`, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-api-key": runtime.apiKey,
        "anthropic-version": "2023-06-01",
      },
      body: JSON.stringify({
        model: params.model,
        max_tokens: params.maxTokens ?? 2048,
        temperature: params.temperature ?? 0.7,
        system: system || undefined,
        messages,
        stream: true,
      }),
      signal: timeoutSignal(params.signal),
    });
    await ensureOk(res, "anthropic");
    if (!res.body) throw new ProviderError("anthropic", 0, "Empty response body");
    let chars = 0;
    for await (const frame of iterateSse(res.body)) {
      const payload = sseJson(frame) as {
        type?: string;
        delta?: { text?: string };
        message?: { usage?: { input_tokens?: number } };
        usage?: { output_tokens?: number };
      } | null;
      if (payload?.type === "content_block_delta" && payload.delta?.text) {
        chars += payload.delta.text.length;
        yield { type: "text", text: payload.delta.text };
      }
      if (payload?.type === "message_start" && payload.message?.usage?.input_tokens) {
        yield { type: "usage", tokensIn: payload.message.usage.input_tokens, tokensOut: 0 };
      }
      if (payload?.type === "message_delta" && payload.usage?.output_tokens) {
        yield { type: "usage", tokensIn: 0, tokensOut: payload.usage.output_tokens };
      }
    }
    if (chars === 0) yield { type: "usage", tokensIn: 0, tokensOut: 0 };
    yield { type: "done" };
  },
  async listModels(runtime) {
    const res = await fetch(`${trimBase(runtime.baseUrl || this.defaultBaseUrl)}/v1/models`, {
      headers: { "x-api-key": runtime.apiKey ?? "", "anthropic-version": "2023-06-01" },
      signal: timeoutSignal(),
    });
    await ensureOk(res, "anthropic");
    const data = (await res.json()) as { data?: Array<{ id?: string }> };
    return (data.data ?? []).map((m) => m.id).filter((id): id is string => Boolean(id));
  },
  async test(runtime) {
    const started = Date.now();
    try {
      const models = await this.listModels(runtime);
      return { ok: true, detail: `${models.length} models available`, latencyMs: Date.now() - started };
    } catch (err) {
      return { ok: false, detail: (err as Error).message, latencyMs: Date.now() - started };
    }
  },
};

/* -------------------------------- Gemini --------------------------------- */

const geminiAdapter: ProviderAdapter = {
  kind: "gemini",
  supportsStreaming: true,
  freeTier: true,
  defaultBaseUrl: "https://generativelanguage.googleapis.com",
  async *stream(runtime, params) {
    if (!runtime.apiKey) throw new ProviderError("gemini", 0, "API key is not configured");
    const system = params.messages.filter((m) => m.role === "system");
    const contents = params.messages
      .filter((m) => m.role !== "system")
      .map((m) => ({ role: m.role === "assistant" ? "model" : "user", parts: [{ text: m.content }] }));
    const url = `${trimBase(runtime.baseUrl || this.defaultBaseUrl)}/v1beta/models/${encodeURIComponent(
      params.model,
    )}:streamGenerateContent?alt=sse&key=${encodeURIComponent(runtime.apiKey)}`;
    const res = await fetch(url, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        contents,
        systemInstruction: system.length
          ? { parts: system.map((m) => ({ text: m.content })) }
          : undefined,
        generationConfig: {
          temperature: params.temperature ?? 0.7,
          maxOutputTokens: params.maxTokens ?? 2048,
        },
      }),
      signal: timeoutSignal(params.signal),
    });
    await ensureOk(res, "gemini");
    if (!res.body) throw new ProviderError("gemini", 0, "Empty response body");
    for await (const frame of iterateSse(res.body)) {
      const payload = sseJson(frame) as {
        candidates?: Array<{ content?: { parts?: Array<{ text?: string }> } }>;
        usageMetadata?: { promptTokenCount?: number; candidatesTokenCount?: number };
      } | null;
      const parts = payload?.candidates?.[0]?.content?.parts ?? [];
      for (const part of parts) {
        if (part.text) yield { type: "text", text: part.text };
      }
      if (payload?.usageMetadata) {
        yield {
          type: "usage",
          tokensIn: payload.usageMetadata.promptTokenCount ?? 0,
          tokensOut: payload.usageMetadata.candidatesTokenCount ?? 0,
        };
      }
    }
    yield { type: "done" };
  },
  async listModels(runtime) {
    const res = await fetch(
      `${trimBase(runtime.baseUrl || this.defaultBaseUrl)}/v1beta/models?key=${encodeURIComponent(
        runtime.apiKey ?? "",
      )}`,
      { signal: timeoutSignal() },
    );
    await ensureOk(res, "gemini");
    const data = (await res.json()) as { models?: Array<{ name?: string }> };
    return (data.models ?? [])
      .map((m) => m.name?.replace(/^models\//, ""))
      .filter((id): id is string => Boolean(id));
  },
  async test(runtime) {
    const started = Date.now();
    try {
      const models = await this.listModels(runtime);
      return { ok: true, detail: `${models.length} models available`, latencyMs: Date.now() - started };
    } catch (err) {
      return { ok: false, detail: (err as Error).message, latencyMs: Date.now() - started };
    }
  },
};

/* ----------------------------- Cloudflare -------------------------------- */

const cloudflareAdapter: ProviderAdapter = {
  kind: "cloudflare",
  supportsStreaming: false,
  freeTier: true,
  defaultBaseUrl: "https://api.cloudflare.com/client/v4",
  async *stream(runtime, params) {
    if (!runtime.apiKey) throw new ProviderError("cloudflare", 0, "API token is not configured");
    if (!runtime.accountId) throw new ProviderError("cloudflare", 0, "Account ID is required");
    const prompt = params.messages.map((m) => `${m.role}: ${m.content}`).join("\n");
    const res = await fetch(
      `${trimBase(runtime.baseUrl || this.defaultBaseUrl)}/accounts/${encodeURIComponent(
        runtime.accountId,
      )}/ai/run/${params.model}`,
      {
        method: "POST",
        headers: { "content-type": "application/json", authorization: `Bearer ${runtime.apiKey}` },
        body: JSON.stringify({
          messages: [{ role: "user", content: prompt }],
          max_tokens: params.maxTokens ?? 1024,
        }),
        signal: timeoutSignal(params.signal),
      },
    );
    await ensureOk(res, "cloudflare");
    const data = (await res.json()) as {
      result?: { response?: string };
      errors?: Array<{ message?: string }>;
    };
    const text = data.result?.response ?? "";
    if (!text && data.errors?.length) {
      throw new ProviderError("cloudflare", 502, data.errors.map((e) => e.message).join("; "));
    }
    if (text) yield { type: "text", text };
    yield { type: "usage", tokensIn: estimateTokens(prompt), tokensOut: estimateTokens(text) };
    yield { type: "done" };
  },
  async listModels() {
    // Cloudflare does not expose a simple model list endpoint per account; the
    // curated list lives in the static catalog.
    return [];
  },
  async test(runtime) {
    const started = Date.now();
    try {
      if (!runtime.accountId) throw new Error("Account ID is required");
      const res = await fetch(
        `${trimBase(runtime.baseUrl || this.defaultBaseUrl)}/accounts/${encodeURIComponent(
          runtime.accountId,
        )}/ai/models/search?per_page=1`,
        { headers: { authorization: `Bearer ${runtime.apiKey ?? ""}` }, signal: timeoutSignal() },
      );
      await ensureOk(res, "cloudflare");
      return { ok: true, detail: "Cloudflare account reachable", latencyMs: Date.now() - started };
    } catch (err) {
      return { ok: false, detail: (err as Error).message, latencyMs: Date.now() - started };
    }
  },
};

/* ------------------------------- Registry -------------------------------- */

const ADAPTERS: Record<ProviderKind, ProviderAdapter> = {
  openai: openAiCompatible("openai", "https://api.openai.com/v1", { label: "OpenAI" }),
  deepseek: openAiCompatible("deepseek", "https://api.deepseek.com/v1", { label: "DeepSeek" }),
  groq: openAiCompatible("groq", "https://api.groq.com/openai/v1", { freeTier: true, label: "Groq" }),
  openrouter: openAiCompatible("openrouter", "https://openrouter.ai/api/v1", { freeTier: true }),
  mistral: openAiCompatible("mistral", "https://api.mistral.ai/v1", { label: "Mistral" }),
  qwen: openAiCompatible("qwen", "https://dashscope-intl.aliyuncs.com/compatible-mode/v1"),
  huggingface: openAiCompatible("huggingface", "https://router.huggingface.co/v1", { freeTier: true }),
  ollama: openAiCompatible("ollama", "http://127.0.0.1:11434/v1", { freeTier: true, requireKey: false }),
  custom: openAiCompatible("custom", "", { requireKey: false }),
  anthropic: anthropicAdapter,
  gemini: geminiAdapter,
  cloudflare: cloudflareAdapter,
};

export function adapterFor(kind: ProviderKind): ProviderAdapter {
  const adapter = ADAPTERS[kind];
  if (!adapter) throw new Error(`Unknown provider kind: ${kind}`);
  return adapter;
}

export function isProviderKind(value: string): value is ProviderKind {
  return Object.prototype.hasOwnProperty.call(ADAPTERS, value);
}
