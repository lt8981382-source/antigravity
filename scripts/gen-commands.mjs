/** Regenerate iOS/AntigravityAI/Resources/commands.json from the backend registry. */
import { writeFileSync, mkdirSync } from "node:fs";
import { resolve, dirname } from "node:path";
import { COMMANDS, GROUPS } from "../Backend/src/commands/registry.ts";

const out = {
  generatedAt: new Date().toISOString(),
  count: COMMANDS.length,
  groups: GROUPS.map((group) => ({
    group,
    commands: COMMANDS.filter((cmd) => cmd.group === group).map((cmd) => ({
      name: cmd.name,
      group: cmd.group,
      description: cmd.description,
      usage: cmd.usage,
      capability: cmd.capability,
      action: cmd.action,
      reason: cmd.reason ?? null,
      shortcut: cmd.shortcut ?? null,
    })),
  })),
};

const target = resolve(import.meta.dirname, "../iOS/AntigravityAI/Resources/commands.json");
mkdirSync(dirname(target), { recursive: true });
writeFileSync(target, `${JSON.stringify(out, null, 2)}\n`);
console.log(`wrote ${COMMANDS.length} commands -> ${target}`);
