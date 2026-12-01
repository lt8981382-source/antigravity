/** In-memory sliding-window rate limiter (per process). */
import { HttpError } from "../http/respond.ts";

const buckets = new Map<string, number[]>();

export function rateLimit(key: string, limit: number, windowMs: number): void {
  const nowMs = Date.now();
  const hits = (buckets.get(key) ?? []).filter((t) => nowMs - t < windowMs);
  if (hits.length >= limit) {
    const retryAfter = Math.max(1, Math.ceil((windowMs - (nowMs - hits[0]!)) / 1000));
    throw new HttpError(429, "rate_limited", `Too many requests. Retry in ${retryAfter}s`, {
      retryAfter,
    });
  }
  hits.push(nowMs);
  buckets.set(key, hits);
}

export function resetRateLimiter(): void {
  buckets.clear();
}

// Periodic cleanup so long-lived processes do not grow unbounded.
setInterval(() => {
  const cutoff = Date.now() - 10 * 60_000;
  for (const [key, hits] of buckets) {
    const kept = hits.filter((t) => t > cutoff);
    if (kept.length === 0) buckets.delete(key);
    else buckets.set(key, kept);
  }
}, 5 * 60_000).unref();
