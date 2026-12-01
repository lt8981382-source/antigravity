/** Tiny dependency-free router with typed errors and optional bearer auth. */
import type { IncomingMessage, ServerResponse } from "node:http";
import { HttpError, clientIp, readJson, sendError } from "./respond.ts";
import { config } from "../config.ts";

export interface AuthUser {
  id: string;
  email: string;
}

export interface Ctx {
  req: IncomingMessage;
  res: ServerResponse;
  params: Record<string, string>;
  url: URL;
  body: unknown;
  user: AuthUser | null;
  ip: string;
  token: string | null;
}

export type Handler = (ctx: Ctx) => Promise<void> | void;
export type Authenticator = (req: IncomingMessage) => AuthUser | null;

interface Route {
  method: string;
  segments: string[];
  handler: Handler;
  auth: boolean;
  rawBody?: boolean;
}

const METHODS = ["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"];

export class Router {
  #routes: Route[] = [];
  #authenticate: Authenticator;

  constructor(authenticate: Authenticator) {
    this.#authenticate = authenticate;
  }

  add(
    method: string,
    pattern: string,
    handler: Handler,
    opts: { auth?: boolean; rawBody?: boolean } = {},
  ): this {
    this.#routes.push({
      method: method.toUpperCase(),
      segments: pattern.split("/").filter(Boolean),
      handler,
      auth: opts.auth ?? true,
      rawBody: opts.rawBody ?? false,
    });
    return this;
  }

  get(pattern: string, h: Handler, opts?: { auth?: boolean }) {
    return this.add("GET", pattern, h, opts);
  }
  post(pattern: string, h: Handler, opts?: { auth?: boolean; rawBody?: boolean }) {
    return this.add("POST", pattern, h, opts);
  }
  put(pattern: string, h: Handler, opts?: { auth?: boolean }) {
    return this.add("PUT", pattern, h, opts);
  }
  del(pattern: string, h: Handler, opts?: { auth?: boolean }) {
    return this.add("DELETE", pattern, h, opts);
  }

  async handle(req: IncomingMessage, res: ServerResponse): Promise<void> {
    const url = new URL(req.url ?? "/", `http://${req.headers.host ?? "localhost"}`);
    const ip = clientIp(req);
    this.#applyCors(req, res);
    if (req.method === "OPTIONS") {
      res.writeHead(204);
      res.end();
      return;
    }

    const parts = url.pathname.split("/").filter(Boolean);
    let pathMatched = false;
    for (const route of this.#routes) {
      const params = matchSegments(route.segments, parts);
      if (params === null) continue;
      pathMatched = true;
      if (route.method !== req.method) continue;

      try {
        let user: AuthUser | null = null;
        if (route.auth) {
          user = this.#authenticate(req);
          if (!user) {
            throw new HttpError(401, "unauthorized", "Missing or invalid bearer token");
          }
        }
        const body = route.rawBody || req.method === "GET" || req.method === "DELETE"
          ? {}
          : await readJson(req);
        await route.handler({
          req,
          res,
          params,
          url,
          body,
          user,
          ip,
          token: bearer(req),
        });
      } catch (err) {
        if (config.logLevel !== "silent") {
          const status = err instanceof HttpError ? err.status : 500;
          console.error(`[${req.method}] ${url.pathname} -> ${status}: ${(err as Error).message}`);
        }
        sendError(res, err);
      }
      return;
    }

    if (pathMatched) {
      sendError(res, new HttpError(405, "method_not_allowed", `${req.method} not allowed`));
      return;
    }
    sendError(res, new HttpError(404, "not_found", `No route for ${url.pathname}`));
  }

  #applyCors(req: IncomingMessage, res: ServerResponse): void {
    const configured = config.corsOrigin.trim();
    if (!configured) return;
    const origin = req.headers.origin;
    if (!origin) return;
    const allowed = configured === "*" || configured.split(",").map((s) => s.trim()).includes(origin);
    if (!allowed) return;
    res.setHeader("access-control-allow-origin", configured === "*" ? "*" : origin);
    res.setHeader("vary", "origin");
    res.setHeader("access-control-allow-headers", "authorization, content-type");
    res.setHeader("access-control-allow-methods", METHODS.join(", "));
  }
}

function matchSegments(pattern: string[], parts: string[]): Record<string, string> | null {
  if (pattern.length !== parts.length) return null;
  const params: Record<string, string> = {};
  for (let i = 0; i < pattern.length; i += 1) {
    const p = pattern[i]!;
    const value = parts[i]!;
    if (p.startsWith(":")) {
      params[p.slice(1)] = decodeURIComponent(value);
    } else if (p !== value) {
      return null;
    }
  }
  return params;
}

export function bearer(req: IncomingMessage): string | null {
  const raw = req.headers.authorization;
  if (!raw) return null;
  const [scheme, token] = raw.split(" ");
  if (scheme?.toLowerCase() !== "bearer" || !token) return null;
  return token;
}
