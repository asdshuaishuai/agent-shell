#!/usr/bin/env node
/**
 * Packs every plugin with the shared core inside it.
 *
 * In the repository the plugins import ../core; a shipped plugin has to carry
 * its own copy, so this copies core into each package and rewrites the imports
 * to the bundled path. Output: dist/<package>/.
 */
import { cpSync, mkdirSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const packages = ["stepcode", "zcode", "mcode", "dsh", "claude", "codex"];
const skip = new Set(["legacy", "node_modules", "dist"]);

function files(dir, base = dir) {
  const out = [];
  for (const entry of readdirSync(dir)) {
    if (skip.has(entry)) continue;
    const full = join(dir, entry);
    if (statSync(full).isDirectory()) out.push(...files(full, base));
    else out.push(relative(base, full));
  }
  return out;
}

for (const name of packages) {
  const source = join(root, name);
  const target = join(root, "dist", name);
  rmSync(target, { recursive: true, force: true });
  mkdirSync(target, { recursive: true });

  for (const file of files(source)) {
    const from = join(source, file);
    const to = join(target, file);
    mkdirSync(dirname(to), { recursive: true });
    if (/\.(mjs|js|json|yml|md)$/.test(file)) {
      const depth = file.split("/").length - 1;
      const prefix = "../".repeat(depth + 1) + "core/";
      const bundled = depth === 0 ? "./core/" : "../".repeat(depth) + "core/";
      writeFileSync(to, readFileSync(from, "utf8").replaceAll(prefix, bundled), "utf8");
    } else {
      cpSync(from, to);
    }
  }

  cpSync(join(root, "core"), join(target, "core"), { recursive: true });

  const scripts = files(target).filter((file) => /\.(mjs|js)$/.test(file));
  for (const file of scripts) {
    const check = spawnSync(process.execPath, ["--check", join(target, file)], { stdio: "inherit" });
    if (check.status !== 0) {
      process.stderr.write("syntax check failed: " + name + "/" + file + "\n");
      process.exit(1);
    }
  }
  process.stdout.write("packed " + name + " (" + scripts.length + " scripts, core bundled)\n");
}
