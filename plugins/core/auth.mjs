import { randomBytes, timingSafeEqual } from "node:crypto";
import { chmodSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { isIPv6 } from "node:net";

import { envStr, homeDir } from "./env.mjs";

export const TOKEN_FILE = "bridge-token";

const LOOPBACK_NAMES = new Set([
  "127.0.0.1",
  "localhost",
  canonicalV6("::1"),
  canonicalV6("::ffff:127.0.0.1"),
]);

/** True for addresses that never leave the machine. */
export function isLoopbackHost(host) {
  return LOOPBACK_NAMES.has(hostOnly(host));
}

/**
 * Token shared by every agent plugin on this machine.
 *
 * `AGENT_SHELL_TOKEN` wins; otherwise a 256-bit token is generated once in
 * `<stateDir>/bridge-token` with 0600 permissions. Keeping it in the state dir
 * means a phone can be paired by copying one value instead of trusting every
 * process that can reach the port.
 */
export function loadBridgeToken(stateDir) {
  const explicit = envStr("AGENT_SHELL_TOKEN");
  if (explicit) return { token: explicit, file: null };
  const dir = stateDir || join(homeDir() || process.cwd(), ".agent-shell");
  const file = join(dir, TOKEN_FILE);
  try {
    if (existsSync(file)) {
      const token = readFileSync(file, "utf8").trim();
      if (token) return { token, file };
    }
    const token = randomBytes(32).toString("base64url");
    mkdirSync(dir, { recursive: true, mode: 0o700 });
    writeFileSync(file, token + "\n", { mode: 0o600 });
    chmodSync(file, 0o600);
    return { token, file };
  } catch {
    return { token: null, file };
  }
}

function safeEqual(a, b) {
  const left = Buffer.from(String(a));
  const right = Buffer.from(String(b));
  if (left.length !== right.length || left.length === 0) return false;
  return timingSafeEqual(left, right);
}

function headerValue(headers, name) {
  if (!headers) return "";
  if (typeof headers.get === "function") return String(headers.get(name) ?? "");
  return String(headers[name] ?? "");
}

function tokenFrom(url, request) {
  const header = headerValue(request?.headers, "authorization");
  if (header.toLowerCase().startsWith("bearer ")) return header.slice(7).trim();
  const protocol = headerValue(request?.headers, "sec-websocket-protocol");
  const match = /(?:^|,\s*)agent-shell\.token\.([^,\s]+)/.exec(protocol);
  if (match) return match[1];
  return url.searchParams.get("token") ?? "";
}

/**
 * The host a request claims to talk to, without the port and in one spelling.
 * `[::1]:8790`, `[0:0:0:0:0:0:0:1]:8790` and `[::1%lo0]:8790` are the same
 * loopback address and have to compare equal to it.
 */
function hostOnly(value) {
  let text = String(value ?? "").trim().toLowerCase();
  const bracketed = /^\[([^\]]+)\](?::\d+)?$/.exec(text);
  if (bracketed) text = bracketed[1];
  else if (!isIPv6(text)) text = text.replace(/:\d+$/, "");
  text = text.split("%")[0];
  return canonicalV6(text) ?? text;
}

function canonicalV6(text) {
  if (text.includes(":") && isIPv6(text.split("%")[0])) {
    const halves = text.split("::");
    const head = halves[0] ? halves[0].split(":") : [];
    const tail = halves.length > 1 && halves[1] ? halves[1].split(":") : [];
    const missing = 8 - head.length - tail.length;
    return [...head, ...Array(Math.max(0, missing)).fill("0"), ...tail]
      .map((group) => group.replace(/^0+(?=.)/, ""))
      .join(":");
  }
  return null;
}

/**
 * Whether a loopback bind still asks for the token.
 *
 * On by default: a loopback port is reachable by every process of every user
 * on the machine, and it starts agents with the owner's file access.
 * `AGENT_SHELL_REQUIRE_TOKEN=0` restores anonymous loopback access for a
 * single-user machine whose clients cannot send a token. A bind that leaves
 * the machine always requires the token, whatever this says.
 */
export function loopbackTokenRequired() {
  const value = envStr("AGENT_SHELL_REQUIRE_TOKEN").trim().toLowerCase();
  if (value === "") return true;
  return !["0", "false", "no", "off"].includes(value);
}

/**
 * Request gate for HTTP catalogs and WebSocket upgrades.
 *
 * - Every bind requires the token; only loopback can opt out, see
 *   [loopbackTokenRequired].
 * - Any browser `Origin` is rejected so a web page cannot drive local agents.
 * - `AGENT_SHELL_ALLOWED_ORIGINS=https://app.example` opts browser clients in.
 */
export function createAuth({ stateDir, host, log } = {}) {
  const { token, file } = loadBridgeToken(stateDir);
  const loopback = isLoopbackHost(host);
  const enforce = !loopback || loopbackTokenRequired();
  const allowedOrigins = envStr("AGENT_SHELL_ALLOWED_ORIGINS")
    .split(",")
    .map((value) => value.trim())
    .filter(Boolean);

  function check(url, request) {
    const headers = request?.headers ?? {};
    const origin = headerValue(headers, "origin").trim();
    if (origin) {
      if (!allowedOrigins.includes(origin)) {
        return { ok: false, status: 403, error: "browser origins are not allowed" };
      }
    }
    if (loopback) {
      const requestedHost = hostOnly(headerValue(headers, "host"));
      if (requestedHost && !LOOPBACK_NAMES.has(requestedHost)) {
        return { ok: false, status: 403, error: "loopback bridge received a non-local host" };
      }
    }
    const supplied = tokenFrom(url, request);
    if (token && supplied && safeEqual(supplied, token)) return { ok: true };
    if (token && supplied) return { ok: false, status: 401, error: "invalid bridge token" };
    if (enforce) return { ok: false, status: 401, error: "bridge token required" };
    return { ok: true };
  }

  return {
    token,
    tokenFile: file,
    enforce,
    check,
    tokenFrom,
  };
}

/** Redacts credentials and tokens from a URL before it reaches a log. */
export function redactUrl(value) {
  try {
    const url = new URL(String(value));
    if (url.username) url.username = "***";
    if (url.password) url.password = "***";
    for (const key of [
      "token",
      "key",
      "secret",
      "code",
      "password",
      "authorization",
      "api_key",
      "apikey",
      "access_token",
      "refresh_token",
    ]) {
      if (url.searchParams.has(key)) url.searchParams.set(key, "***");
    }
    return url.toString();
  } catch {
    return String(value).replace(
      /([?&](?:token|key|secret|code|password|authorization|api_key|apikey|access_token|refresh_token)=)[^&\s]+/gi,
      "$1***",
    );
  }
}
