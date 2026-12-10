import { existsSync } from "node:fs";
import { dirname } from "node:path";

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
  return { ...process.env, PATH: parts.join(":"), ...extra };
}

/** First path that exists on disk, or null. */
export function firstExisting(paths) {
  for (const path of paths) {
    if (path && existsSync(path)) return path;
  }
  return null;
}
