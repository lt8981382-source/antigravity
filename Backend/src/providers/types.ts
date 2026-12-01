/** Provider gateway types. Adapters are pluggable; nothing is faked. */
export type ProviderKind =
  | "gemini"
  | "openai"
  | "anthropic"
  | "deepseek"
  | "groq"
  | "openrouter"
  | "mistral"
  | "qwen"
  | "huggingface"
  | "cloudflare"
  | "ollama"
  | "custom";

export interface ChatMessage {
  role: "system" | "user" | "assistant";
  content: string;
}

export interface ChatParams {
  model: string;
  messages: ChatMessage[];
  temperature?: number;
  maxTokens?: number;
  signal?: AbortSignal;
}

export interface ProviderRuntime {
  kind: ProviderKind;
  label: string;
  apiKey?: string;
  baseUrl?: string;
  defaultModel: string;
  /** Cloudflare Workers AI needs an account id. */
  accountId?: string;
}

export type StreamChunk =
  | { type: "text"; text: string }
  | { type: "usage"; tokensIn: number; tokensOut: number }
  | { type: "done" };

export interface ProviderAdapter {
  kind: ProviderKind;
  /** true when the adapter can stream token by token. */
  supportsStreaming: boolean;
  /** true when the provider has a usable free tier (documented, not assumed). */
  freeTier: boolean;
  defaultBaseUrl: string;
  stream(runtime: ProviderRuntime, params: ChatParams): AsyncGenerator<StreamChunk>;
  listModels(runtime: ProviderRuntime): Promise<string[]>;
  test(runtime: ProviderRuntime): Promise<{ ok: boolean; detail: string; latencyMs: number }>;
}

export interface ProviderInfo {
  kind: ProviderKind;
  label: string;
  freeTier: boolean;
  supportsStreaming: boolean;
  defaultBaseUrl: string;
  requiresApiKey: boolean;
  extraFields?: string[];
  notes?: string;
}

export function estimateTokens(text: string): number {
  // Rough, provider-agnostic estimate (~4 chars/token). Only used when the
  // provider does not return real usage numbers.
  return Math.max(1, Math.ceil(text.length / 4));
}
