import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

process.env.DATA_DIR = mkdtempSync(join(tmpdir(), "ag-parser-"));
process.env.LOG_LEVEL = "silent";

const { parseCommand, autocomplete, tokenize } = await import("../src/commands/parser.ts");
const { COMMANDS, COMMAND_MAP, GROUPS, commandGroups } = await import("../src/commands/registry.ts");

test("tokenize keeps quoted arguments together", () => {
  assert.deepEqual(tokenize('foo "bar baz" qux'), ["foo", "bar baz", "qux"]);
  assert.deepEqual(tokenize("a 'b c'"), ["a", "b c"]);
});

test("parseCommand parses name, args and flags", () => {
  const parsed = parseCommand("/new my-app --confirm");
  assert.ok(parsed);
  assert.equal(parsed.name, "new");
  assert.deepEqual(parsed.args, ["my-app"]);
  assert.ok(parsed.flags.has("confirm"));
  assert.equal(parsed.def?.action, "project.create");
});

test("parseCommand keeps rest for multi-word prompts", () => {
  const parsed = parseCommand('/ask explain this "quoted bit" please');
  assert.ok(parsed);
  assert.equal(parsed.rest, 'explain this "quoted bit" please');
});

test("parseCommand returns null for non-commands", () => {
  assert.equal(parseCommand("hello world"), null);
  assert.equal(parseCommand("/"), null);
});

test("unknown commands still parse with def=null", () => {
  const parsed = parseCommand("/nope-xyz something");
  assert.ok(parsed);
  assert.equal(parsed.def, null);
});

test("registry has >100 commands with unique names", () => {
  assert.ok(COMMANDS.length > 100, `expected >100 commands, got ${COMMANDS.length}`);
  const names = COMMANDS.map((c) => c.name);
  assert.equal(new Set(names).size, names.length, "command names must be unique");
});

test("every unsupported command explains why", () => {
  for (const cmd of COMMANDS.filter((c) => c.capability === "unsupported")) {
    assert.ok(cmd.reason && cmd.reason.length > 10, `/${cmd.name} needs a reason`);
  }
});

test("every command has a description and usage", () => {
  for (const cmd of COMMANDS) {
    assert.ok(cmd.description.length > 3, `/${cmd.name} description`);
    assert.ok(cmd.usage.startsWith("/"), `/${cmd.name} usage must start with /`);
    assert.ok(GROUPS.includes(cmd.group as (typeof GROUPS)[number]), `/${cmd.name} has unknown group`);
  }
});

test("all spec command groups are present", () => {
  const groups = commandGroups().map((g) => g.group);
  assert.deepEqual(groups, [...GROUPS]);
  for (const group of GROUPS) {
    assert.ok(COMMAND_MAP.size > 0);
    assert.ok(commandGroups().find((g) => g.group === group)!.commands.length > 0);
  }
});

test("autocomplete ranks exact match first and filters", () => {
  const exact = autocomplete("model");
  assert.equal(exact[0]?.name, "model");
  const prefixed = autocomplete("/gen");
  assert.ok(prefixed.some((s) => s.name === "generate"));
  assert.equal(autocomplete("zzzzzz").length, 0);
});
