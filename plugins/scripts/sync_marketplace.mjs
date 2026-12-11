#!/usr/bin/env node
// Mirrors the maintained source adapters into the local marketplace packages.
//
// The marketplace packages are shipped as-is (zcode/claude/codex install from
// them), so they must not drift behind plugins/<agent>. Only the runtime
// scripts and the shared core are mirrored; manifests and READMEs stay
// package-specific.
import { cpSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const packages = {
  zcode: "agent-shell-zcode",
  claude: "agent-shell-claude",
  codex: "agent-shell-codex",
};

for (const [source, target] of Object.entries(packages)) {
  const from = join(root, source);
  const to = join(root, "marketplace", "plugins", target);
  mkdirSync(to, { recursive: true });
  for (const file of readdirSync(from)) {
    if (!file.endsWith(".mjs")) continue;
    const code = readFileSync(join(from, file), "utf8").replaceAll("../core/", "./core/");
    writeFileSync(join(to, file), code, "utf8");
  }
  cpSync(join(root, "core"), join(to, "core"), { recursive: true });
  process.stdout.write(`synced ${source} -> marketplace/${target}\n`);
}
