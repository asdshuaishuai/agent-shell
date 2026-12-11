import { existsSync, readFileSync, statSync } from "node:fs";
import { delimiter, isAbsolute, join } from "node:path";

// StepCode connects every MCP server of its config before it answers
// `initialize`, and keeps the answer back until the last one is ready or has
// timed out (30 s by default). A server that cannot start therefore shows up
// only as a long, unexplained wait. This reads that config ahead of time and
// names what is going to hold the start up.

const PACKAGE_RUNNERS = new Set(["npx", "npx.cmd", "uvx", "bunx", "pnpm", "dlx"]);
const DEFAULT_STARTUP_TIMEOUT_S = 30;

// ---------------------------------------------------------------------------
// A reader for the `[mcp_servers.<name>]` tables of a TOML file. It understands
// what the preflight needs and ignores the rest; a line it cannot read is
// skipped rather than reported, because a warning must never keep StepCode
// from starting.

function parseValue(text) {
  const value = text.trim().replace(/\s+#.*$/, "");
  if (value.startsWith('"')) {
    try {
      return JSON.parse(value);
    } catch {
      return null;
    }
  }
  if (value.startsWith("'")) return value.replace(/^'|'$/g, "");
  if (value.startsWith("[")) {
    if (!balanced(value)) return null;
    const inner = value.replace(/^\[|\]$/g, "").trim();
    return inner ? splitItems(inner).map(parseValue) : [];
  }
  if (value === "true") return true;
  if (value === "false") return false;
  const number = Number(value);
  return Number.isFinite(number) ? number : null;
}

/** Whether every bracket and brace in [text] is closed, outside strings. */
function balanced(text) {
  let depth = 0;
  let quoted = false;
  for (const char of text) {
    if (char === '"') quoted = !quoted;
    if (quoted) continue;
    if (char === "[" || char === "{") depth += 1;
    if (char === "]" || char === "}") depth -= 1;
    if (depth < 0) return false;
  }
  return depth === 0;
}

function splitItems(text) {
  const items = [];
  let depth = 0;
  let quoted = false;
  let current = "";
  for (const char of text) {
    if (char === '"') quoted = !quoted;
    if (!quoted && (char === "[" || char === "{")) depth += 1;
    if (!quoted && (char === "]" || char === "}")) depth -= 1;
    if (!quoted && char === "," && depth === 0) {
      items.push(current);
      current = "";
      continue;
    }
    current += char;
  }
  if (current.trim()) items.push(current);
  return items;
}

const SERVER_TABLE = /^\s*\[\s*mcp_servers\.("([^"]+)"|([^.\]\s]+))\s*\]\s*(#.*)?$/;
const ANY_TABLE = /^\s*\[/;

/** The MCP server tables of [text], in file order. */
export function readMcpServers(text) {
  const servers = [];
  let current = null;
  const lines = String(text).split(/\r?\n/);
  for (let index = 0; index < lines.length; index += 1) {
    let line = lines[index].trim();
    if (!line || line.startsWith("#")) continue;
    const table = SERVER_TABLE.exec(line);
    if (table) {
      current = { name: table[2] ?? table[3] };
      servers.push(current);
      continue;
    }
    if (ANY_TABLE.test(line)) {
      // Nested tables such as `[mcp_servers.x.env]` hold secrets: never read them.
      current = null;
      continue;
    }
    if (!current) continue;
    const pair = /^([A-Za-z0-9_-]+)\s*=\s*(.+)$/.exec(line);
    if (!pair) continue;
    let value = pair[2];
    // An array may be written over several lines.
    while (value.startsWith("[") && !value.trimEnd().endsWith("]")) {
      index += 1;
      if (index >= lines.length) break;
      value += lines[index].trim();
    }
    const key = pair[1];
    const parsed = parseValue(value);
    if (Array.isArray(parsed) && key === "args") {
      current.args = parsed.map(String);
    } else if (key === "enabled") {
      current.enabled = parsed !== false;
    } else if (key === "startup_timeout_sec") {
      current.startupTimeoutSec = Number.isFinite(parsed) ? parsed : null;
    } else if (key === "command" || key === "url") {
      current[key] = typeof parsed === "string" ? parsed : null;
    }
  }
  return servers;
}

// ---------------------------------------------------------------------------

function executable(path) {
  try {
    const info = statSync(path);
    return info.isFile() && (info.mode & 0o111) !== 0;
  } catch {
    return false;
  }
}

/** Whether [command] can be started from one of the folders of [path]. */
export function onPath(command, path = process.env.PATH ?? "") {
  if (!command) return false;
  if (command.includes("/") || command.includes("\\")) return executable(command);
  return path
    .split(delimiter)
    .filter(Boolean)
    .some((folder) => executable(join(folder, command)));
}

function signature(server) {
  return JSON.stringify([server.url ?? null, server.command ?? null, server.args ?? null]);
}

/**
 * What would hold up StepCode's start, as one sentence per problem.
 *
 * [configLabel] names the file in the suggested fix; [path] is the PATH the
 * commands are looked up in.
 */
export function inspectMcpServers(servers, { configLabel = "~/.stepcode/config.toml", path } = {}) {
  const warnings = [];
  const active = servers.filter((server) => server.enabled !== false && (server.command || server.url));

  for (const server of active) {
    const command = server.command;
    if (!command) continue;
    if (isAbsolute(command) && !existsSync(command)) {
      warnings.push(
        `MCP server '${server.name}' cannot start: ${command} does not exist. ` +
          `StepCode's start waits for it; install it, or add "enabled = false" under ` +
          `[mcp_servers.${server.name}] in ${configLabel}.`,
      );
    } else if (!isAbsolute(command) && !onPath(command, path)) {
      warnings.push(
        `MCP server '${server.name}' cannot start: ${command} was not found on PATH. ` +
          `StepCode's start waits for it; install it, or add "enabled = false" under ` +
          `[mcp_servers.${server.name}] in ${configLabel}.`,
      );
    }
  }

  // Two entries for one server are started twice and wait twice; names that
  // differ only in case are how a re-import leaves them behind.
  const byCase = new Map();
  for (const server of active) {
    const key = server.name.toLowerCase();
    byCase.set(key, [...(byCase.get(key) ?? []), server]);
  }
  for (const group of byCase.values()) {
    for (let first = 0; first < group.length; first += 1) {
      for (let second = first + 1; second < group.length; second += 1) {
        if (signature(group[first]) !== signature(group[second])) continue;
        warnings.push(
          `MCP servers '${group[first].name}' and '${group[second].name}' are the same server twice. ` +
            `StepCode starts both; add "enabled = false" to one of them in ${configLabel}.`,
        );
      }
    }
  }

  // A server that starts through a package runner or the network can stall;
  // without its own limit it holds the start for the full default.
  const unbounded = active.filter((server) => {
    if (server.startupTimeoutSec != null) return false;
    if (server.url) return true;
    const runner = (server.command ?? "").split(/[/\\]/).at(-1);
    return PACKAGE_RUNNERS.has(runner);
  });
  if (unbounded.length > 0) {
    const names = unbounded.map((server) => `'${server.name}'`).join(", ");
    warnings.push(
      `MCP servers ${names} start through the network or a package runner without a startup_timeout_sec, ` +
        `so one that stalls holds StepCode's start for ${DEFAULT_STARTUP_TIMEOUT_S} s. ` +
        `Add "startup_timeout_sec = 10" to each in ${configLabel}.`,
    );
  }

  return warnings;
}

function fileStamp(path) {
  try {
    const info = statSync(path);
    return `${info.mtimeMs}:${info.size}`;
  } catch {
    return null;
  }
}

/**
 * Reads [configPath] when it changes and returns the current warnings, so the
 * check costs nothing per session. A file that is missing or unreadable simply
 * has none.
 */
export function createPreflight({ configPath, configLabel, path = process.env.PATH, log = () => {} }) {
  let stamp;
  let warnings = [];
  return () => {
    const next = fileStamp(configPath);
    if (next === stamp) return warnings;
    stamp = next;
    warnings = [];
    if (next == null) return warnings;
    try {
      warnings = inspectMcpServers(readMcpServers(readFileSync(configPath, "utf8")), { configLabel, path });
    } catch (error) {
      log(`mcp preflight failed: ${error}`);
    }
    for (const warning of warnings) log(`mcp preflight: ${warning}`);
    return warnings;
  };
}
