import { spawn } from "node:child_process";
import { createInterface } from "node:readline";

import { agentEnv, envFlag } from "./env.mjs";

/**
 * Methods a remote client may ask an ACP agent to run.
 *
 * `session/new` and `session/load` accept `mcpServers`, which are spawned by
 * the agent host; accepting them from the transport would turn every bridge
 * socket into a command-execution endpoint. The params are stripped below and
 * only this allowlist is forwarded.
 */
const SAFE_ACP_METHODS = new Set([
  "initialize",
  "authenticate",
  "session/new",
  "session/load",
  "session/resume",
  "session/prompt",
  "session/cancel",
  "session/close",
  "session/set_mode",
  "session/set_model",
  "session/set_config_option",
  "session/list",
]);

const STRIPPED_PARAMS = ["mcpServers", "additionalDirectories", "systemPrompt", "env"];

export function sanitizeClientMessage(message) {
  if (!message || typeof message !== "object") return null;
  // Responses to agent-initiated requests (permissions, fs, terminal) pass.
  if (message.method === undefined) return message;
  if (!envFlag("AGENT_SHELL_ALLOW_ANY_ACP_METHOD") && !SAFE_ACP_METHODS.has(message.method)) {
    if (message.id === undefined) return null;
    return {
      jsonrpc: "2.0",
      id: message.id,
      error: { code: -32601, message: "method not allowed by Agent Shell bridge" },
    };
  }
  const params = { ...(message.params ?? {}) };
  for (const key of STRIPPED_PARAMS) delete params[key];
  // mcode/dsh validate the field as required even when empty; keep the shape
  // but never forward a caller-supplied launch list.
  if (
    message.method === "session/new" ||
    message.method === "session/load" ||
    message.method === "session/resume"
  ) {
    params.mcpServers = [];
  }
  return { ...message, params };
}

/**
 * Shared ACP backend.
 *
 * Several agents (MiniMax Code, DeepSeek Harness) already speak ACP over
 * stdio, so the bridge only has to own the process and forward JSON-RPC. This
 * class is that process: line-delimited JSON-RPC in, JSON-RPC out, pending
 * requests for the bridge's own catalog calls, and one exit signal.
 */
export class AcpHost {
  constructor({
    command,
    args = [],
    cwd,
    env = {},
    log,
    label = "acp",
    requestTimeoutMs = 30000,
  }) {
    this.label = label;
    this.cwd = cwd;
    this.log = log || (() => {});
    this.requestTimeoutMs = requestTimeoutMs;
    this.pending = new Map();
    this.nextId = 1;
    this.onMessage = null;
    this.onExit = null;
    this.closed = false;

    this.child = spawn(command, args, {
      cwd,
      env: agentEnv(env),
      stdio: ["pipe", "pipe", "pipe"],
    });
    const reader = createInterface({ input: this.child.stdout });
    reader.on("line", (line) => {
      const trimmed = line.trim();
      if (!trimmed) return;
      let message;
      try {
        message = JSON.parse(trimmed);
      } catch {
        return;
      }
      this.#route(message);
    });
    reader.on("close", () => this.#dead("stdout closed"));
    this.child.on("error", (error) => this.#dead(String(error)));
    this.child.on("exit", (code) => this.#dead(this.label + " exited (" + code + ")"));
    this.child.stderr?.on("data", (chunk) => {
      this.log(this.label + ": " + chunk.toString().slice(0, 300));
    });
  }

  get pid() {
    return this.child?.pid ?? null;
  }

  #route(message) {
    if (!message || typeof message !== "object") return;
    if (message.id !== undefined && message.method === undefined) {
      const pending = this.pending.get(message.id);
      if (pending) {
        this.pending.delete(message.id);
        clearTimeout(pending.timer);
        pending.resolve(message);
        return;
      }
    }
    this.onMessage?.(message);
  }

  send(message) {
    if (this.closed) return;
    try {
      this.child.stdin.write(JSON.stringify(message) + "\n");
    } catch {
      // gone
    }
  }

  /** Bridge-side request (catalog, handshakes). Never reaches a client. */
  request(method, params, timeoutMs = this.requestTimeoutMs) {
    if (this.closed) {
      return Promise.resolve({ id: 0, error: { message: this.label + " process closed" } });
    }
    const id = this.nextId++;
    return new Promise((resolvePromise) => {
      const timer = setTimeout(() => {
        if (this.pending.delete(id)) {
          resolvePromise({ id, error: { message: "timeout: " + method } });
        }
      }, timeoutMs);
      this.pending.set(id, { resolve: resolvePromise, timer });
      this.send({ jsonrpc: "2.0", id, method, params: params ?? {} });
    });
  }

  #dead(reason) {
    if (this.closed) return;
    for (const [, pending] of this.pending) {
      clearTimeout(pending.timer);
      pending.resolve({ id: 0, error: { message: reason } });
    }
    this.pending.clear();
    this.onExit?.(reason);
  }

  close() {
    if (this.closed) return;
    this.closed = true;
    for (const [, pending] of this.pending) {
      clearTimeout(pending.timer);
      pending.resolve({ id: 0, error: { message: this.label + " closed" } });
    }
    this.pending.clear();
    try {
      this.child.stdin.end();
    } catch {
      // gone
    }
    const pid = this.child.pid;
    setTimeout(() => {
      if (pid == null) return;
      try {
        process.kill(pid, "SIGKILL");
      } catch {
        // gone
      }
    }, 300).unref?.();
  }
}

/**
 * The session id a request will end up bound to, when the request loads an
 * existing session instead of creating one.
 */
function loadedSessionId(message, resumeSessionId) {
  if (message?.method === "session/new") return resumeSessionId || null;
  if (message?.method === "session/load" || message?.method === "session/resume") {
    return message.params?.sessionId ?? null;
  }
  return null;
}

/** Pins the session to the host workspace and applies the ?session= selection. */
function rewrite(message, { cwd, resumeSessionId, resumeMethod }) {
  const method = message?.method;
  if (method === "session/new") {
    const params = { ...(message.params ?? {}), cwd };
    if (resumeSessionId) {
      return {
        ...message,
        method: resumeMethod,
        params: { ...params, sessionId: resumeSessionId },
      };
    }
    return { ...message, params };
  }
  if (method === "session/load" || method === "session/resume") {
    return { ...message, params: { ...(message.params ?? {}), cwd } };
  }
  return message;
}

/**
 * Binds one transport peer to one ACP host.
 *
 * Both directions are plain JSON-RPC forwarding, plus the three things Agent
 * Shell needs:
 *
 * - the session cwd is the workspace the host was started for, whatever the
 *   client sent;
 * - ?session=<id> turns the client's session/new into the agent's resume
 *   method (session/load for MiniMax Code, session/resume for dsh);
 * - agents answer a resume with modes/models only, while ACP clients read the
 *   id out of the session/new response, so the bridge puts it back.
 */
export function bindAcpPeer(peer, host, options) {
  const {
    cwd,
    resumeSessionId = null,
    resumeMethod = "session/load",
    label = "agent",
    onHostGone,
    onSession,
  } = options;
  let resume = resumeSessionId;
  const pendingLoads = new Map();
  const seenSessions = new Set();
  const reportSession = (sessionId) => {
    if (!sessionId || seenSessions.has(sessionId)) return;
    seenSessions.add(sessionId);
    onSession?.(sessionId);
  };

  host.onMessage = (message) => {
    const sessionId =
      message?.id !== undefined && message.method === undefined
        ? pendingLoads.get(message.id)
        : undefined;
    if (sessionId === undefined) {
      // session/new response carries the new id; report it to the catalog.
      if (message?.id !== undefined && message.method === undefined) {
        reportSession(message.result?.sessionId);
      }
      peer.send(JSON.stringify(message));
      return;
    }
    pendingLoads.delete(message.id);
    const result = message.result
      ? { ...message.result, sessionId: message.result.sessionId ?? sessionId }
      : message.result;
    reportSession(result?.sessionId ?? sessionId);
    peer.send(JSON.stringify({ ...message, result }));
  };
  host.onExit = (reason) => {
    onHostGone?.(reason);
    peer.close({ code: 1011, reason: label + ": " + reason });
  };
  peer.onText = (text) => {
    let message;
    try {
      message = JSON.parse(text);
    } catch {
      return;
    }
    message = sanitizeClientMessage(message);
    if (!message) return;
    const target = loadedSessionId(message, resume);
    if (target && message.id !== undefined) pendingLoads.set(message.id, target);
    host.send(rewrite(message, { cwd, resumeSessionId: resume, resumeMethod }));
    if (message?.method === "session/new" && resume) resume = null;
  };
  peer.onClose = () => {
    onHostGone?.("client gone");
    host.close();
  };
  for (const text of peer.pending.splice(0)) peer.onText(text);
}
