/** Command parsing: "/name arg1 \"arg two\" --flag". */
import { COMMAND_MAP, COMMANDS, type CommandDef } from "./registry.ts";

export interface ParsedCommand {
  name: string;
  args: string[];
  rest: string;
  flags: Set<string>;
  def: CommandDef | null;
}

export function tokenize(input: string): string[] {
  const tokens: string[] = [];
  let current = "";
  let quote: '"' | "'" | null = null;
  for (let i = 0; i < input.length; i += 1) {
    const ch = input[i]!;
    if (quote) {
      if (ch === quote) quote = null;
      else current += ch;
      continue;
    }
    if (ch === '"' || ch === "'") {
      quote = ch;
      continue;
    }
    if (/\s/.test(ch)) {
      if (current) {
        tokens.push(current);
        current = "";
      }
      continue;
    }
    current += ch;
  }
  if (current) tokens.push(current);
  return tokens;
}

/** Returns null when the input does not start with "/". */
export function parseCommand(input: string): ParsedCommand | null {
  const trimmed = input.trim();
  if (!trimmed.startsWith("/")) return null;
  const body = trimmed.slice(1);
  if (!body) return null;
  // The command name ends at the first whitespace; args keep original spacing
  // so multi-line prompts survive.
  const match = /^([a-zA-Z0-9-]+)([\s\S]*)$/.exec(body);
  if (!match) return null;
  const name = match[1]!.toLowerCase();
  const tail = match[2] ?? "";
  const tokens = tokenize(tail);
  const flags = new Set<string>();
  const args: string[] = [];
  for (const token of tokens) {
    if (token.startsWith("--")) flags.add(token.slice(2).toLowerCase());
    else args.push(token);
  }
  return { name, args, rest: tail.trim(), flags, def: COMMAND_MAP.get(name) ?? null };
}

export interface Suggestion {
  name: string;
  group: string;
  description: string;
  usage: string;
  capability: string;
}

export function autocomplete(prefix: string, limit = 20): Suggestion[] {
  const q = prefix.trim().replace(/^\//, "").toLowerCase();
  const scored = COMMANDS.map((cmd) => {
    let score = 0;
    if (!q) score = 1;
    else if (cmd.name === q) score = 100;
    else if (cmd.name.startsWith(q)) score = 50;
    else if (cmd.name.includes(q)) score = 20;
    else if (cmd.description.toLowerCase().includes(q)) score = 5;
    return { cmd, score };
  })
    .filter((entry) => entry.score > 0)
    .sort((a, b) => b.score - a.score || a.cmd.name.localeCompare(b.cmd.name))
    .slice(0, limit);
  return scored.map(({ cmd }) => ({
    name: cmd.name,
    group: cmd.group,
    description: cmd.description,
    usage: cmd.usage,
    capability: cmd.capability,
  }));
}
