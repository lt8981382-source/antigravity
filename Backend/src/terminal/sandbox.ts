/** Sandboxed shell execution: path jail, resource limits, risk gating. */
import { spawn } from "node:child_process";
import { resolve } from "node:path";
import { existsSync } from "node:fs";
import { HttpError } from "../http/respond.ts";
import { config } from "../config.ts";
import { safeResolve } from "../workspace/projects.ts";

export type Risk = "safe" | "normal" | "risky" | "blocked";

const BLOCKED: RegExp[] = [
  /\brm\s+(-[a-zA-Z]+\s+)*-[a-zA-Z]*r[a-zA-Z]*f?[a-zA-Z]*\s+\/(\s|$)/, // rm -rf /
  /\bmkfs(\.[a-z0-9]+)?\b/i,
  /\bdd\b[^\n]*\bof=\/dev\//i,
  /\b(shutdown|reboot|halt|poweroff|init\s+0)\b/i,
  /:\(\)\s*\{\s*:\|:&\s*\};:/, // fork bomb
  /\bchmod\s+(-[a-zA-Z]+\s+)*777\s+\/(\s|$)/i,
  /\b(iptables|nft|ufw)\b/i,
  /\bmount\b|\bumount\b/i,
  /\b(useradd|userdel|passwd)\b/i,
  /\bsudo\b|\bsu\s+-/i,
  /\b(curl|wget)\b[^\n]*\|\s*(ba)?sh\b/i, // pipe to shell
];

const RISKY: RegExp[] = [
  /\brm\b/i,
  /\bmv\b/i,
  /\bchmod\b|\bchown\b/i,
  /\bkill(all)?\b/i,
  /\b(npm|pnpm|yarn|bun)\s+(i|install|add|remove|uninstall)\b/i,
  /\b(pip|pip3|gem|brew|apt|apt-get|apk)\s+(install|add|remove)\b/i,
  /\bgit\s+(push|reset|clean|rebase|merge|checkout\s+--)\b/i,
  /\b(docker|kubectl|terraform|systemctl)\b/i,
  /\b(curl|wget|ssh|scp|nc|netcat)\b/i,
  /\b(find|grep|rg)\b[^\n]*(-exec|--exec)\b/i,
];

const SAFE = /^(ls|pwd|cat|head|tail|wc|grep|rg|find|echo|date|whoami|id|uname|which|env|printenv|node\s+-v|npm\s+-v|python3?\s+--version|git\s+(status|log|diff|show|branch|rev-parse|remote|ls-files)|swift\s+--version|go\s+version|rustc\s+--version)\b/i;

export function classifyCommand(command: string): { risk: Risk; reason?: string } {
  const cmd = command.trim();
  if (!cmd) return { risk: "blocked", reason: "Empty command" };
  for (const re of BLOCKED) {
    if (re.test(cmd)) return { risk: "blocked", reason: "Command matches a destructive pattern and is always denied" };
  }
  for (const re of RISKY) {
    if (re.test(cmd)) return { risk: "risky", reason: "Command can modify files, install packages, or use the network" };
  }
  if (SAFE.test(cmd)) return { risk: "safe" };
  return { risk: "normal" };
}

export interface ExecResult {
  command: string;
  exitCode: number | null;
  stdout: string;
  stderr: string;
  timedOut: boolean;
  truncated: boolean;
  risk: Risk;
}

export interface ExecOptions {
  cwd: string;
  timeoutMs?: number;
  maxOutputBytes?: number;
}

export async function runSandboxed(
  command: string,
  options: ExecOptions,
): Promise<ExecResult> {
  const cwd = options.cwd;
  if (!existsSync(cwd)) throw new HttpError(400, "invalid_cwd", "Working directory does not exist");
  const timeoutMs = Math.min(options.timeoutMs ?? config.terminalTimeoutMs, 120_000);
  const maxBytes = Math.min(options.maxOutputBytes ?? config.terminalMaxOutputBytes, 1024 * 1024);
  const { risk } = classifyCommand(command);

  return await new Promise<ExecResult>((resolvePromise) => {
    const child = spawn("/bin/bash", ["-lc", command], {
      cwd,
      env: {
        PATH: process.env.PATH ?? "/usr/local/bin:/usr/bin:/bin",
        HOME: cwd,
        TMPDIR: resolve(cwd, ".tmp"),
        LANG: "C.UTF-8",
        TERM: "dumb",
        CI: "1",
        GIT_TERMINAL_PROMPT: "0",
      },
      stdio: ["ignore", "pipe", "pipe"],
      detached: false,
    });

    let stdout = "";
    let stderr = "";
    let truncated = false;
    let timedOut = false;

    const append = (target: "out" | "err", chunk: Buffer) => {
      const remaining = maxBytes - (stdout.length + stderr.length);
      if (remaining <= 0) {
        truncated = true;
        return;
      }
      const text = chunk.subarray(0, remaining).toString("utf8");
      if (chunk.length > remaining) truncated = true;
      if (target === "out") stdout += text;
      else stderr += text;
    };

    child.stdout.on("data", (chunk: Buffer) => append("out", chunk));
    child.stderr.on("data", (chunk: Buffer) => append("err", chunk));

    const timer = setTimeout(() => {
      timedOut = true;
      child.kill("SIGKILL");
    }, timeoutMs);

    child.on("error", (err) => {
      clearTimeout(timer);
      resolvePromise({
        command,
        exitCode: null,
        stdout,
        stderr: `${stderr}\n${err.message}`.trim(),
        timedOut,
        truncated,
        risk,
      });
    });

    child.on("close", (code) => {
      clearTimeout(timer);
      resolvePromise({ command, exitCode: code, stdout, stderr, timedOut, truncated, risk });
    });
  });
}

export function projectCwd(root: string, relPath = ""): string {
  return safeResolve(root, relPath);
}
