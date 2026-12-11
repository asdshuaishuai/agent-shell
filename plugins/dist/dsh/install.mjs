#!/usr/bin/env node
/**
 * Installs this plugin into a dsh profile.
 *
 * dsh composes a profile from the bundles named in its package.json, so a
 * plugin needs two steps: the package has to be installed, and its name has to
 * appear in dsh.profile.bundles. This script does both.
 *
 *   node install.mjs --profile acp              # through dsh plugin (pnpm)
 *   node install.mjs --profile acp --manual     # symlink only, no pnpm
 *   node install.mjs --profile acp --uninstall
 */
import { spawnSync } from "node:child_process";
import {
  existsSync,
  mkdirSync,
  readFileSync,
  renameSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const PACKAGE_NAME = "dsh-agent-shell-bridge";
const here = dirname(fileURLToPath(import.meta.url));

function arg(name, fallback) {
  const index = process.argv.indexOf("--" + name);
  return index >= 0 && process.argv[index + 1] ? process.argv[index + 1] : fallback;
}

const profile = arg("profile", "acp");
const uninstall = process.argv.includes("--uninstall");
const manual = process.argv.includes("--manual");
const dshBin = process.env.DSH_BIN || "dsh";
const dshHome = process.env.DSH_HOME || join(homedir(), ".dsh");
if (!/^[A-Za-z0-9._-]{1,64}$/.test(profile) || profile === "." || profile === "..") {
  process.stderr.write("invalid profile name: " + JSON.stringify(profile) + "\n");
  process.exit(2);
}
const profileDir = join(dshHome, "profiles", profile);
const manifestPath = join(profileDir, "package.json");

function run(args) {
  const result = spawnSync(dshBin, args, { stdio: "inherit" });
  if (result.error) throw result.error;
  if (result.status !== 0) process.exit(result.status ?? 1);
}

function editBundles(edit) {
  if (!existsSync(manifestPath)) {
    process.stderr.write("no profile manifest at " + manifestPath + "; boot the profile once first\n");
    process.exit(1);
  }
  let manifest;
  try {
    manifest = JSON.parse(readFileSync(manifestPath, "utf8"));
  } catch (error) {
    process.stderr.write("could not read profile manifest at " + manifestPath + ": " + error + "\n");
    process.exit(1);
  }
  const profileManifest = (manifest.dsh ??= {}).profile ??= {};
  profileManifest.bundles ??= [];
  const before = profileManifest.bundles.join(",");
  profileManifest.bundles = edit(profileManifest.bundles);
  if (profileManifest.bundles.join(",") === before) return;
  const temporary = manifestPath + ".tmp-" + process.pid;
  writeFileSync(temporary, JSON.stringify(manifest, null, 2) + "\n", {
    encoding: "utf8",
    mode: 0o600,
  });
  renameSync(temporary, manifestPath);
}

function link() {
  const modules = join(profileDir, "node_modules");
  mkdirSync(modules, { recursive: true });
  const target = join(modules, PACKAGE_NAME);
  rmSync(target, { recursive: true, force: true });
  symlinkSync(resolve(here), target, "dir");
}

function unlinkPackage() {
  rmSync(join(profileDir, "node_modules", PACKAGE_NAME), { recursive: true, force: true });
}

if (uninstall) {
  editBundles((bundles) => bundles.filter((name) => name !== PACKAGE_NAME));
  if (manual) unlinkPackage();
  else run(["plugin", "--profile", profile, "remove", PACKAGE_NAME]);
  process.stdout.write("removed " + PACKAGE_NAME + " from profile " + profile + "\n");
} else {
  if (manual) link();
  else run(["plugin", "--profile", profile, "add", "link:" + resolve(here)]);
  editBundles((bundles) => (bundles.includes(PACKAGE_NAME) ? bundles : [...bundles, PACKAGE_NAME]));
  process.stdout.write(
    "installed " + PACKAGE_NAME + " into profile " + profile + "\n" +
      "restart dsh (or the Desktop app) to load it; dsh answers on ws://127.0.0.1:8790/dsh\n",
  );
}
