/** Public web reader with SSRF protection (no browser automation in MVP). */
import { lookup } from "node:dns/promises";
import { isIP } from "node:net";
import { HttpError } from "../http/respond.ts";

const MAX_BYTES = 2 * 1024 * 1024;
const MAX_REDIRECTS = 3;

function isPrivateAddress(ip: string): boolean {
  if (isIP(ip) === 6) {
    const v6 = ip.toLowerCase();
    return (
      v6 === "::1" ||
      v6 === "::" ||
      v6.startsWith("fc") ||
      v6.startsWith("fd") ||
      v6.startsWith("fe80") ||
      v6.startsWith("::ffff:127.") ||
      v6.startsWith("::ffff:10.") ||
      v6.startsWith("::ffff:192.168.") ||
      v6.startsWith("::ffff:169.254.")
    );
  }
  const parts = ip.split(".").map((p) => Number.parseInt(p, 10));
  if (parts.length !== 4 || parts.some((p) => !Number.isFinite(p))) return true;
  const [a, b] = parts as [number, number, number, number];
  return (
    a === 0 ||
    a === 10 ||
    a === 127 ||
    (a === 169 && b === 254) ||
    (a === 172 && b >= 16 && b <= 31) ||
    (a === 192 && b === 168) ||
    (a === 100 && b >= 64 && b <= 127) ||
    a >= 224
  );
}

export async function assertPublicUrl(raw: string): Promise<URL> {
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    throw new HttpError(400, "invalid_url", "URL is not valid");
  }
  if (url.protocol !== "https:" && url.protocol !== "http:") {
    throw new HttpError(400, "invalid_url", "Only http(s) URLs are allowed");
  }
  if (url.username || url.password) {
    throw new HttpError(400, "invalid_url", "URLs with embedded credentials are not allowed");
  }
  const host = url.hostname.toLowerCase();
  if (host === "localhost" || host.endsWith(".local") || host.endsWith(".internal")) {
    throw new HttpError(400, "blocked_host", "Local hostnames are not allowed");
  }
  const addresses = isIP(host) ? [{ address: host }] : await lookup(host, { all: true });
  if (addresses.length === 0) throw new HttpError(400, "blocked_host", "Host did not resolve");
  for (const addr of addresses) {
    if (isPrivateAddress(addr.address)) {
      throw new HttpError(400, "blocked_host", "Private/link-local addresses are not allowed");
    }
  }
  return url;
}

export interface PageResult {
  url: string;
  finalUrl: string;
  status: number;
  title: string;
  text: string;
  truncated: boolean;
  contentType: string;
}

function stripHtml(html: string): { title: string; text: string } {
  const title = /<title[^>]*>([\s\S]*?)<\/title>/i.exec(html)?.[1]?.trim() ?? "";
  const text = html
    .replace(/<script[\s\S]*?<\/script>/gi, " ")
    .replace(/<style[\s\S]*?<\/style>/gi, " ")
    .replace(/<noscript[\s\S]*?<\/noscript>/gi, " ")
    .replace(/<!--[\s\S]*?-->/g, " ")
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<\/(p|div|h[1-6]|li|tr|section|article)>/gi, "\n")
    .replace(/<[^>]+>/g, " ")
    .replace(/&nbsp;/gi, " ")
    .replace(/&amp;/gi, "&")
    .replace(/&lt;/gi, "<")
    .replace(/&gt;/gi, ">")
    .replace(/&quot;/gi, '"')
    .replace(/&#39;/gi, "'")
    .replace(/[ \t]+/g, " ")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
  return { title, text };
}

export async function fetchPublicPage(rawUrl: string, signal?: AbortSignal): Promise<PageResult> {
  let current = await assertPublicUrl(rawUrl);
  for (let hop = 0; hop <= MAX_REDIRECTS; hop += 1) {
    const res = await fetch(current, {
      redirect: "manual",
      headers: { "user-agent": "AntigravityAI/1.0 (+public research reader)", accept: "text/html,text/plain" },
      signal: signal ?? AbortSignal.timeout(20_000),
    });
    if (res.status >= 300 && res.status < 400) {
      const location = res.headers.get("location");
      if (!location) throw new HttpError(502, "bad_redirect", "Redirect without Location header");
      current = await assertPublicUrl(new URL(location, current).toString());
      continue;
    }
    if (!res.ok) throw new HttpError(502, "fetch_failed", `Upstream returned HTTP ${res.status}`);
    const contentType = res.headers.get("content-type") ?? "application/octet-stream";
    if (!/text\/html|text\/plain|application\/xhtml\+xml/i.test(contentType)) {
      throw new HttpError(415, "unsupported_content", `Unsupported content type: ${contentType}`);
    }
    const buffer = Buffer.from(await res.arrayBuffer());
    const truncated = buffer.length > MAX_BYTES;
    const body = buffer.subarray(0, MAX_BYTES).toString("utf8");
    const parsed = /html/i.test(contentType) ? stripHtml(body) : { title: "", text: body };
    return {
      url: rawUrl,
      finalUrl: current.toString(),
      status: res.status,
      title: parsed.title,
      text: parsed.text,
      truncated,
      contentType,
    };
  }
  throw new HttpError(502, "too_many_redirects", "Too many redirects");
}
