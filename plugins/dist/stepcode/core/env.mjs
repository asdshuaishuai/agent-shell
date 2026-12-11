import { existsSync } from "node:fs";
import { dirname, resolve } from "node:path";

/** Reads a string env var, falling back when unset or empty. */
export function envStr(name, fallback = "") {
  const raw = process.env[name];
  return raw == null || raw === "" ? fallback : raw;
}

/** Reads an integer env var, falling back when unset, empty or unparsable. */
export function envInt(name, fallback) {
  const raw = process.env[name];
  if (raw == null || raw === "") return fallback;
  const value = Number.parseInt(raw, 10);
  return Number.isFinite(value) ? value : fallback;
}

export function envFlag(name) {
  return process.env[name] === "1";
}

export function homeDir() {
  return process.env.HOME || process.env.USERPROFILE || "";
}

/**
 * Environment for a spawned agent process.
 *
 * Agent CLIs are usually `#!/usr/bin/env node` shims, so they follow the PATH
 * of whoever started the bridge — a desktop host often has an older Node
 * first, and dsh exits silently on it. Prepending this process's own Node
 * keeps every agent on a runtime that works.
 */
export function agentEnv(extra = {}) {
  const bin = dirname(process.execPath);
  const parts = (process.env.PATH || "").split(":").filter(Boolean);
  if (!parts.includes(bin)) parts.unshift(bin);
  const env = { ...process.env };
  // The bridge token authenticates the plugin to the hub. A spawned agent is
  // a separate trust domain (some are downloaded through npx), so it must not
  // inherit a credential that lets it impersonate the plugin.
  delete env.AGENT_SHELL_TOKEN;
  delete env.AGENT_SHELL_TLS_KEY;
  delete env.AGENT_SHELL_TLS_CA;
  return { ...env, PATH: parts.join(":"), ...extra };
}

/**
 * A directory that exists, for a process whose workspace does not matter
 * (catalog listing). Node refuses to spawn in a directory that is gone, so a
 * stale default would otherwise take the whole catalog down with it.
 */
export function existingDir(path, fallback = homeDir()) {
  for (const candidate of [path, fallback]) {
    if (candidate && existsSync(resolve(candidate))) return resolve(candidate);
  }
  return process.cwd();
}

/** First path that exists on disk, or null. */
export function firstExisting(paths) {
  for (const path of paths) {
    if (path && existsSync(path)) return path;
  }
  return null;
}
