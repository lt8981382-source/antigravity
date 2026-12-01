#!/usr/bin/env node
/**
 * Verify the structural integrity of an .ipa produced by CI or scripts/build-ipa.sh.
 * This checks the zip layout and the app bundle contents. It never claims that a
 * build is signed: signing must be checked with `codesign` on macOS.
 *
 * Usage: node scripts/verify-ipa.mjs path/to/AntigravityAI-unsigned.ipa
 */
import { execFileSync } from "node:child_process";
import { existsSync, statSync } from "node:fs";
import { basename, resolve } from "node:path";

const file = process.argv[2];
if (!file) {
  console.error("Usage: node scripts/verify-ipa.mjs <file.ipa>");
  process.exit(1);
}
const target = resolve(file);
if (!existsSync(target)) {
  console.error(`Not found: ${target}`);
  process.exit(1);
}
if (!target.endsWith(".ipa")) {
  console.error("Expected a .ipa file");
  process.exit(1);
}

const size = statSync(target).size;
if (size < 200_000) {
  console.error(`IPA is suspiciously small (${size} bytes). A real app bundle is bigger.`);
  process.exit(1);
}

let listing;
try {
  listing = execFileSync("unzip", ["-Z1", target], { encoding: "utf8" });
} catch (error) {
  console.error("Cannot read zip. Install `unzip` or rebuild the IPA.");
  console.error(String(error.message ?? error));
  process.exit(1);
}

const entries = listing.split("\n").filter(Boolean);
const apps = new Set(
  entries
    .map((entry) => entry.match(/^Payload\/([^/]+\.app)(?:\/|$)/)?.[1])
    .filter(Boolean),
);

const problems = [];
if (apps.size !== 1) problems.push(`expected exactly one app under Payload/, found ${apps.size}`);

const appName = [...apps][0];
if (appName) {
  const base = `Payload/${appName}`;
  const executable = appName.replace(/\.app$/, "");
  if (!entries.includes(`${base}/Info.plist`)) problems.push("missing Info.plist");
  if (!entries.includes(`${base}/${executable}`)) problems.push(`missing executable ${executable}`);
  if (!entries.some((entry) => entry.startsWith(`${base}/_CodeSignature/`))) {
    console.log("ℹ︎  No _CodeSignature directory: this is expected for an UNSIGNED build.");
  }
}

if (problems.length > 0) {
  console.error(`✖︎ ${basename(target)} is not a valid app bundle:`);
  for (const problem of problems) console.error(`   - ${problem}`);
  process.exit(1);
}

console.log(`✓ ${basename(target)} looks structurally valid`);
console.log(`   app:  ${appName}`);
console.log(`   size: ${(size / 1024 / 1024).toFixed(1)} MB`);
console.log(`   files: ${entries.length}`);
console.log("   Signed: not verified by this script. Check with `codesign -dv` on macOS.");
