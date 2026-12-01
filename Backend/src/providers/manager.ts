/** Provider manager: ordered fallback, live model listing, usage-safe streaming. */
import type { Db } from "../db.ts";
import { HttpError } from "../http/respond.ts";
import { getSetting } from "../settings.ts";
import { adapterFor, isProviderKind } from "./adapters.ts";
import { DEFAULT_FALLBACK_ORDER, MODELS, PROVIDERS } from "./catalog.ts";
import { availableKinds, providerStatus, runtimeFor } from "./registry.ts";
import type { ChatMessage, ChatParams, ProviderKind, StreamChunk } from "./types.ts";

export interface ChatOptions {
  messages: ChatMessage[];
  model?: string;
  provider?: ProviderKind;
  allowFallback?: boolean;
  temperature?: number;
  maxTokens?: number;
  signal?: AbortSignal;
}

export interface ChatEvent {
  provider: ProviderKind;
  model: string;
  chunk: StreamChunk;
}

export interface Attempt {
  provider: ProviderKind;
  model: string;
  ok: boolean;
  error?: string;
}

export function fallbackOrder(db: Db, userId: string): ProviderKind[] {
  const stored = getSetting<string[]>(db, userId, "fallback_order", []);
  const valid = stored.filter((k): k is ProviderKind => typeof k === "string" && isProviderKind(k));
  const rest = DEFAULT_FALLBACK_ORDER.filter((k) => !valid.includes(k));
  return [...valid, ...rest];
}

export function candidateKinds(
  db: Db,
  userId: string,
  opts: { provider?: ProviderKind; allowFallback?: boolean },
): ProviderKind[] {
  const order = fallbackOrder(db, userId).filter((k) => {
    const rt = runtimeFor(db, userId, k);
    return rt !== null;
  });
  if (opts.provider) {
    if (opts.allowFallback === false) return [opts.provider];
    return [opts.provider, ...order.filter((k) => k !== opts.provider)];
  }
  // If nothing is configured, surface a clear error instead of an empty stream.
  if (order.length === 0) {
    const envConfigured = availableKinds(db, userId);
    return envConfigured;
  }
  return order;
}

export async function* chatStream(
  db: Db,
  userId: string,
  opts: ChatOptions,
): AsyncGenerator<ChatEvent> {
  if (opts.messages.length === 0) {
    throw new HttpError(400, "validation_error", "messages must not be empty");
  }
  const kinds = candidateKinds(db, userId, {
    provider: opts.provider,
    allowFallback: opts.allowFallback ?? true,
  });
  if (kinds.length === 0) {
    throw new HttpError(
      409,
      "no_provider",
      "No AI provider is configured. Add an API key in Settings → Providers.",
    );
  }

  const attempts: Attempt[] = [];
  for (const kind of kinds) {
    const runtime = runtimeFor(db, userId, kind, { model: opts.model });
    if (!runtime) continue;
    const model = opts.model || runtime.defaultModel;
    const adapter = adapterFor(kind);
    const params: ChatParams = {
      model,
      messages: opts.messages,
      temperature: opts.temperature,
      maxTokens: opts.maxTokens,
      signal: opts.signal,
    };
    let emitted = 0;
    try {
      for await (const chunk of adapter.stream(runtime, params)) {
        if (chunk.type === "text") emitted += chunk.text.length;
        yield { provider: kind, model, chunk };
      }
      if (emitted === 0) {
        throw new Error("Provider returned an empty response");
      }
      return;
    } catch (err) {
      const message = err instanceof Error ? err.message : String(err);
      attempts.push({ provider: kind, model, ok: false, error: message });
      if (emitted > 0 || opts.allowFallback === false) {
        // Tokens already reached the client; cannot safely switch provider.
        throw new HttpError(
          502,
          "provider_stream_failed",
          `Provider ${kind} failed mid-stream: ${message}`,
          { attempts },
        );
      }
      // Otherwise continue to the next configured provider.
    }
  }

  throw new HttpError(502, "all_providers_failed", "Every configured provider failed", {
    attempts,
  });
}

export async function testProvider(db: Db, userId: string, kind: ProviderKind): Promise<{
  ok: boolean;
  detail: string;
  latencyMs: number;
}> {
  const runtime = runtimeFor(db, userId, kind, { allowUnconfigured: true });
  if (!runtime) {
    return { ok: false, detail: "Provider is disabled or unavailable", latencyMs: 0 };
  }
  return adapterFor(kind).test(runtime);
}

export async function listModelsLive(
  db: Db,
  userId: string,
  kind: ProviderKind,
): Promise<{ models: string[]; source: "live" | "catalog" }> {
  const runtime = runtimeFor(db, userId, kind, { allowUnconfigured: true });
  if (runtime) {
    try {
      const live = await adapterFor(kind).listModels(runtime);
      if (live.length > 0) return { models: live.sort(), source: "live" };
    } catch {
      /* fall back to the curated catalog */
    }
  }
  return { models: MODELS[kind] ?? [], source: "catalog" };
}

export function providerCatalog(db: Db, userId: string) {
  return PROVIDERS.map((info) => ({
    ...info,
    status: providerStatus(db, userId, info.kind),
    suggestedModels: MODELS[info.kind] ?? [],
  }));
}
