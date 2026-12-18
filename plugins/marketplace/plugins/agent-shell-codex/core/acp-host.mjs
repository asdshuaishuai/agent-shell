import { spawn } from "node:child_process";
import { existsSync } from "node:fs";
import { agentEnv, envFlag } from "./env.mjs";
import { readLines } from "./lines.mjs";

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
  "auth/login",
  "auth/logout",
  "auth/status",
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
  "session/delete",
  "tool_call/cancel",
  "terminal/cancel",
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
    // Negotiated ACP major version, learned from the agent's initialize reply.
    this.protocolVersion = null;
    // Set once the process is unusable (crashed, failed to spawn, clogged).
    // `closed` alone is not enough: a host that died on its own still has to
    // be reaped, and one that was closed must stop reporting exits.
    this.gone = false;
    this.exited = false;
    this.reaped = false;

    // A session may outlive its directory (a deleted checkout, an unplugged
    // drive). Node will not spawn there, and running the agent somewhere else
    // instead would be worse than refusing.
    this.child = cwd && !existsSync(cwd) ? null : spawn(command, args, {
      cwd,
      env: agentEnv(env),
      stdio: ["pipe", "pipe", "pipe"],
    });
    if (!this.child) {
      setTimeout(() => this.#dead(this.label + " workspace does not exist"), 0).unref?.();
      return;
    }
    // A write to a process that just died surfaces as an error event on the
    // pipe. Without a listener that error is uncaught and takes the whole
    // bridge down, along with every other session it serves.
    this.child.stdin.on("error", () => this.#dead(this.label + " stdin error"));
    this.child.stdout.on("error", () => this.#dead(this.label + " stdout error"));
    this.child.stderr.on("error", () => {});
    readLines(this.child.stdout, (line) => {
      let message;
      try {
        message = JSON.parse(line);
      } catch {
        return;
      }
      this.#route(message);
    });
    this.child.stdout.on("end", () => {
      // stdout usually closes a moment before the exit event, which carries
      // the status code; give it a tick so the reason names the real cause.
      setTimeout(() => this.#dead(this.label + " stdout closed"), 150).unref?.();
    });
    this.child.on("error", (error) => this.#dead(String(error)));
    this.child.on("exit", (code) => {
      this.exited = true;
      this.#dead(this.label + " exited (" + code + ")");
    });
    this.child.stderr?.on("data", (chunk) => {
      this.log(this.label + ": " + chunk.toString().slice(0, 300));
    });
  }

  get pid() {
    return this.child?.pid ?? null;
  }

  #route(message) {
    if (!message || typeof message !== "object") return;
    if (
      message.id !== undefined &&
      message.method === undefined &&
      typeof message.result?.protocolVersion === "number"
    ) {
      this.protocolVersion = message.result.protocolVersion;
    }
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
    if (this.closed || this.gone || !this.child) return;
    if (this.child.stdin.writableLength > 4 * 1024 * 1024) {
      // A stalled agent must not turn the bridge into an unbounded buffer.
      this.#dead(this.label + " stdin backpressure");
      return;
    }
    try {
      this.child.stdin.write(JSON.stringify(message) + "\n");
    } catch {
      // gone
    }
  }

  /** Bridge-side request (catalog, handshakes). Never reaches a client. */
  request(method, params, timeoutMs = this.requestTimeoutMs) {
    if (this.closed || this.gone) {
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

  /** Kills the child unless it has already exited. */
  #reap() {
    if (this.reaped) return;
    this.reaped = true;
    const child = this.child;
    if (!child) return;
    const timer = setTimeout(() => {
      // `exitCode`/`signalCode` are set once the child is gone; a pid that
      // has been recycled by then belongs to somebody else's process.
      if (child.exitCode !== null || child.signalCode !== null) return;
      try {
        process.kill(child.pid, "SIGKILL");
      } catch {
        // Already gone.
      }
    }, 300);
    timer.unref?.();
  }

  #dead(reason) {
    if (this.closed || this.gone) return;
    this.gone = true;
    for (const [, pending] of this.pending) {
      clearTimeout(pending.timer);
      pending.resolve({ id: 0, error: { message: reason } });
    }
    this.pending.clear();
    this.#reap();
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
      this.child?.stdin.end();
    } catch {
      // gone
    }
    this.#reap();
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
function rewrite(message, { cwd, resumeSessionId, resumeMethod, protocolVersion }) {
  const method = message?.method;
  if (method === "session/new") {
    const params = { ...(message.params ?? {}), cwd };
    if (resumeSessionId) {
      const targetMethod = protocolVersion === 2 ? "session/resume" : resumeMethod;
      const resumeParams = { ...params, sessionId: resumeSessionId };
      if (protocolVersion === 2 && message.params?.replayFrom !== undefined) {
        resumeParams.replayFrom = message.params.replayFrom;
      } else {
        delete resumeParams.replayFrom;
      }
      return {
        ...message,
        method: targetMethod,
        params: resumeParams,
      };
    }
    return { ...message, params };
  }
  if (method === "session/load" || method === "session/resume") {
    const params = { ...(message.params ?? {}), cwd };
    if (method === "session/resume" && protocolVersion === 2) {
      if (message.params?.replayFrom !== undefined) {
        params.replayFrom = message.params.replayFrom;
      }
    } else if (protocolVersion === 1) {
      delete params.replayFrom;
    }
    return { ...message, params };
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
    onProtocolVersion,
  } = options;
  if (peer.closed) {
    // The client disconnected while the adapter was resolving its workspace.
    // Never leave a host running with no peer to own it.
    host.close();
    onHostGone?.("client gone");
    return;
  }
  let resume = resumeSessionId;
  let protocolVersion = host.protocolVersion ?? null;
  const pendingLoads = new Map();
  const seenSessions = new Set();
  const reportSession = (sessionId) => {
    if (!sessionId || seenSessions.has(sessionId)) return;
    seenSessions.add(sessionId);
    onSession?.(sessionId);
  };

  host.onMessage = (message) => {
    if (
      message?.id !== undefined &&
      message.method === undefined &&
      typeof message.result?.protocolVersion === "number" &&
      message.result.protocolVersion !== protocolVersion
    ) {
      protocolVersion = message.result.protocolVersion;
      host.protocolVersion = protocolVersion;
      onProtocolVersion?.(protocolVersion);
    }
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
    if (peer.closed) return;
    let message;
    try {
      message = JSON.parse(text);
    } catch {
      return;
    }
    const sanitized = sanitizeClientMessage(message);
    if (!sanitized) return;
    if (sanitized.error && message.method !== undefined) {
      // A refused method is answered here. Forwarding the error would hand the
      // agent a response to a request it never made and leave the client
      // waiting for a reply that never comes.
      peer.send(JSON.stringify(sanitized));
      return;
    }
    message = sanitized;
    const target = loadedSessionId(message, resume);
    if (target && message.id !== undefined) pendingLoads.set(message.id, target);
    host.send(
      rewrite(message, {
        cwd,
        resumeSessionId: resume,
        resumeMethod,
        protocolVersion,
      }),
    );
    if (message?.method === "session/new" && resume) resume = null;
  };
  peer.onClose = () => {
    onHostGone?.("client gone");
    host.close();
  };
  for (const text of peer.pending.splice(0)) peer.onText(text);
}
