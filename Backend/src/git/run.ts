/** Git operations confined to a project workspace, without shell interpolation. */
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { HttpError } from "../http/respond.ts";

const execFileAsync = promisify(execFile);

const ALLOWED = new Set([
  "status", "log", "diff", "show", "branch", "checkout", "switch", "commit", "add",
  "stash", "merge", "rebase", "restore", "reset", "remote", "rev-parse", "ls-files",
  "init", "clone", "config", "tag", "fetch", "pull", "push", "apply", "clean",
]);

const FORBIDDEN_ARG = /(^|\s)(--global|--system)(\s|$)/;

export interface GitResult {
  ok: boolean;
  exitCode: number;
  stdout: string;
  stderr: string;
}

export async function runGit(cwd: string, args: string[], timeoutMs = 60_000): Promise<GitResult> {
  const sub = args[0];
  if (!sub || !ALLOWED.has(sub)) {
    throw new HttpError(400, "git_subcommand_denied", `git ${sub ?? ""} is not allowed`);
  }
  if (args.some((arg) => FORBIDDEN_ARG.test(arg))) {
    throw new HttpError(400, "git_scope_denied", "Global git configuration changes are not allowed");
  }
  try {
    const { stdout, stderr } = await execFileAsync("git", args, {
      cwd,
      timeout: timeoutMs,
      maxBuffer: 2 * 1024 * 1024,
      env: {
        PATH: process.env.PATH ?? "/usr/bin:/bin",
        HOME: cwd,
        GIT_TERMINAL_PROMPT: "0",
        GIT_ASKPASS: "/bin/true",
        LANG: "C.UTF-8",
      },
    });
    return { ok: true, exitCode: 0, stdout, stderr };
  } catch (err) {
    const e = err as { code?: number; stdout?: string; stderr?: string; message?: string };
    return {
      ok: false,
      exitCode: typeof e.code === "number" ? e.code : 1,
      stdout: e.stdout ?? "",
      stderr: e.stderr ?? e.message ?? "git failed",
    };
  }
}

export async function isGitRepo(cwd: string): Promise<boolean> {
  const result = await runGit(cwd, ["rev-parse", "--is-inside-work-tree"]);
  return result.ok && result.stdout.trim() === "true";
}
