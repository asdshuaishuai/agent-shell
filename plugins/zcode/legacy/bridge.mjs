/**
 * Agent Shell ZCode bridge.
 *
 * Runs a small ACP (Agent Client Protocol) server over WebSocket and drives
 * ZCode's headless app-server (`zcode app-server --stdio`) underneath.
 *
 * Why ACP: Agent Shell already speaks ACP, so ZCode can reuse the native chat,
 * tool cards, permission buttons and workspace panel without a second client
 * protocol. The translation is intentionally small: one shared ZCode
 * app-server per workspace (bounded pool), one ZCode session per ACP client.
 *
 * Endpoints:
 *   GET  /health      bridge + backend pool state
 *   WS   /acp         ACP over line-delimited JSON (JSON-RPC 2.0)
 *
 * Environment:
 *   AGENT_SHELL_ZCODE_HOST       bind address (default 127.0.0.1)
 *   AGENT_SHELL_ZCODE_PORT       port (default 8797)
 *   AGENT_SHELL_ZCODE_CWD        default workspace (else ?cwd=, else process.cwd())
 *   AGENT_SHELL_ZCODE_MODE       ZCode session mode (default build)
 *   AGENT_SHELL_ZCODE_MAX_HOSTS  max app-server processes (default 2)
 *   AGENT_SHELL_ZCODE_IDLE_MS    keep an unused backend warm (default 600000)
 *   AGENT_SHELL_ZCODE_NODE       Node >= 22 binary for zcode.cjs
 *   AGENT_SHELL_ZCODE_BIN        zcode CLI / zcode.cjs path
 *   AGENT_SHELL_ZCODE_DEBUG      set to 1 for transport logs
 */

import { spawn } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import { existsSync, readdirSync } from "node:fs";
import http from "node:http";
import { createInterface } from "node:readline";
import { basename, isAbsolute, resolve } from "node:path";

const WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
const MAX_FRAME = 16 * 1024 * 1024;
const REQUEST_TIMEOUT = 60000;

function log(config, message) {
  if (config?.debug) process.stderr.write(`[agent-shell-zcode] ${message}\n`);
}

// ---------------------------------------------------------------------------
// ZCode CLI resolution

function nodeVersionAt(path) {
  try {
    const result = spawn(path, ["--version"], { stdio: ["ignore", "pipe", "ignore"] });
    let out = "";
    result.stdout?.on("data", (chunk) => {
      out += chunk.toString();
    });
    result.on("close", () => {});
    return new Promise((resolvePromise) => {
      const timer = setTimeout(() => resolvePromise(null), 1500);
      result.on("close", () => {
        clearTimeout(timer);
        const match = /v?(\d+)/.exec(out.trim());
        resolvePromise(match ? Number(match[1]) : null);
      });
      result.on("error", () => {
        clearTimeout(timer);
        resolvePromise(null);
      });
    });
  } catch {
    return Promise.resolve(null);
  }
}

let cachedNode = null;
async function resolveNode22(config) {
  if (cachedNode) return cachedNode;
  const candidates = [];
  if (config.nodeBin) candidates.push(config.nodeBin);
  if (process.env.AGENT_SHELL_ZCODE_NODE) {
    candidates.push(process.env.AGENT_SHELL_ZCODE_NODE);
  }
  candidates.push(process.execPath);
  const home = process.env.HOME || "";
  const nvm = home ? `${home}/.nvm/versions/node` : "";
  if (nvm && existsSync(nvm)) {
    for (const entry of readdirSync(nvm).sort().reverse()) {
      candidates.push(`${nvm}/${entry}/bin/node`);
    }
  }
  for (const candidate of candidates) {
    if (!candidate || !existsSync(candidate)) continue;
    const major = await nodeVersionAt(candidate);
    if (major != null && major >= 22) {
      cachedNode = candidate;
      return candidate;
    }
  }
  cachedNode = process.execPath;
  return cachedNode;
}

function resolveZcodeBin(config) {
  if (config.zcodeBin) return config.zcodeBin;
  if (process.env.AGENT_SHELL_ZCODE_BIN) return process.env.AGENT_SHELL_ZCODE_BIN;
  const app = "/Applications/ZCode.app/Contents/Resources/glm/zcode.cjs";
  if (existsSync(app)) return app;
  return "zcode";
}

// ---------------------------------------------------------------------------
// WebSocket framing (Node http upgrade)

function encodeFrame(opcode, payload) {
  const length = payload.length;
  let header;
  if (length < 126) {
    header = Buffer.from([0x80 | opcode, length]);
  } else if (length < 65536) {
    header = Buffer.alloc(4);
    header[0] = 0x80 | opcode;
    header[1] = 126;
    header.writeUInt16BE(length, 2);
  } else {
    header = Buffer.alloc(10);
    header[0] = 0x80 | opcode;
    header[1] = 127;
    header.writeBigUInt64BE(BigInt(length), 2);
  }
  return Buffer.concat([header, payload]);
}

function closePayload(code, reason) {
  const text = Buffer.from(reason || "closed", "utf8");
  const payload = Buffer.alloc(2 + text.length);
  payload.writeUInt16BE(code || 1000, 0);
  text.copy(payload, 2);
  return payload;
}

class WsPeer {
  constructor(socket, { onText, onClose, debug }) {
    this.socket = socket;
    this.onText = onText;
    this.onClose = onClose;
    this.debug = debug;
    this.buffer = Buffer.alloc(0);
    this.fragments = [];
    this.closed = false;
    socket.on("data", (chunk) => this.#onData(chunk));
    socket.on("close", () => this.#closed());
    socket.on("error", () => this.#closed());
  }

  #onData(chunk) {
    this.buffer = Buffer.concat([this.buffer, chunk]);
    while (this.buffer.length >= 2) {
      const first = this.buffer[0];
      const second = this.buffer[1];
      const fin = (first & 0x80) !== 0;
      const opcode = first & 0x0f;
      const masked = (second & 0x80) !== 0;
      let length = second & 0x7f;
      let offset = 2;
      if (length === 126) {
        if (this.buffer.length < 4) return;
        length = this.buffer.readUInt16BE(2);
        offset = 4;
      } else if (length === 127) {
        if (this.buffer.length < 10) return;
        const big = this.buffer.readBigUInt64BE(2);
        if (big > BigInt(MAX_FRAME)) {
          this.close();
          return;
        }
        length = Number(big);
        offset = 10;
      }
      if (length > MAX_FRAME) {
        this.close();
        return;
      }
      let mask = null;
      if (masked) {
        if (this.buffer.length < offset + 4) return;
        mask = this.buffer.subarray(offset, offset + 4);
        offset += 4;
      }
      if (this.buffer.length < offset + length) return;
      let payload = this.buffer.subarray(offset, offset + length);
      this.buffer = this.buffer.subarray(offset + length);
      if (mask) {
        const unmasked = Buffer.allocUnsafe(length);
        for (let i = 0; i < length; i += 1) unmasked[i] = payload[i] ^ mask[i % 4];
        payload = unmasked;
      }
      this.#frame(fin, opcode, payload);
    }
  }

  #frame(fin, opcode, payload) {
    if (opcode === 0x8) {
      this.close();
      return;
    }
    if (opcode === 0x9) {
      this.#write(0xa, payload);
      return;
    }
    if (opcode === 0xa) return;
    if (opcode !== 0x1 && opcode !== 0x0) return;
    if (opcode === 0x1) this.fragments = [payload];
    else this.fragments.push(payload);
    if (!fin) return;
    const text = Buffer.concat(this.fragments).toString("utf8");
    this.fragments = [];
    if (this.debug) console.error(`[agent-shell-zcode] ws text ${text.length}`);
    this.onText(text);
  }

  #write(opcode, payload) {
    if (this.closed) return;
    try {
      this.socket.write(encodeFrame(opcode, payload));
    } catch {
      this.#closed();
    }
  }

  send(text) {
    this.#write(0x1, Buffer.from(text, "utf8"));
  }

  close({ code, reason } = {}) {
    if (this.closed) return;
    try {
      this.socket.write(encodeFrame(0x8, closePayload(code, reason)));
    } catch {
      // gone
    }
    try {
      this.socket.end();
    } catch {
      // gone
    }
    this.#closed();
  }

  #closed() {
    if (this.closed) return;
    this.closed = true;
    this.onClose();
  }
}

// ---------------------------------------------------------------------------
// ZCode app-server backend

class ZcodeBackend {
  constructor({ config, cwd, onExit }) {
    this.config = config;
    this.cwd = cwd;
    this.onExit = onExit;
    this.connections = new Set();
    this.routes = new Map();
    this.child = null;
    this.pending = new Map();
    this.nextId = 1;
    this.closed = false;
    this.alive = false;
    this.lastUsed = Date.now();
    this.idleTimer = null;
    this.ready = Promise.resolve();
  }

  start() {
    this.ready = this.#spawn();
    return this.ready;
  }

  async #spawn() {
    const node = await resolveNode22(this.config);
    const bin = resolveZcodeBin(this.config);
    const args = /\.cjs$/.test(bin)
      ? [bin, "app-server", "--stdio"]
      : ["app-server", "--stdio"];
    const command = /\.cjs$/.test(bin) ? node : bin;
    log(this.config, `spawn ${command} ${args.join(" ")} (cwd=${this.cwd})`);
    this.child = spawn(command, args, {
      cwd: this.cwd,
      env: { ...process.env, AGENT_SHELL_ZCODE_CHILD: "1" },
      stdio: ["pipe", "pipe", "pipe"],
      detached: true,
    });
    this.alive = true;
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
    this.child.on("error", (error) => {
      log(this.config, `backend error: ${error}`);
      this.#dead(String(error));
    });
    this.child.on("exit", (code) => {
      log(this.config, `backend exited ${code}`);
      this.#dead(`zcode app-server exited (${code})`);
    });
    this.child.stderr?.on("data", (chunk) => {
      if (this.config.debug) process.stderr.write(`[zcode] ${chunk.toString().slice(0, 400)}\n`);
    });
  }

  registerConnection(connection) {
    this.connections.add(connection);
  }

  unregisterConnection(connection) {
    this.connections.delete(connection);
    for (const [sessionId, target] of [...this.routes]) {
      if (target === connection) this.routes.delete(sessionId);
    }
  }

  registerSession(sessionId, connection) {
    this.routes.set(sessionId, connection);
  }

  #targetFor(params) {
    const sessionId = params?.sessionId;
    if (sessionId && this.routes.has(sessionId)) return this.routes.get(sessionId);
    if (this.connections.size === 1) return [...this.connections][0];
    return null;
  }

  #route(message) {
    const id = message.id;
    const method = message.method;
    if (id !== undefined && method === undefined) {
      const pending = this.pending.get(id);
      if (pending) {
        this.pending.delete(id);
        clearTimeout(pending.timer);
        pending.resolve(message);
      }
      return;
    }
    if (id !== undefined && method !== undefined) {
      // Server -> client request. Auto-answer the handshakes that do not need
      // a human, and forward interaction requests to the ACP client.
      if (method === "session/requestRuntimePreferences") {
        this.reply(id, {
          nativeSearchEnhancementsEnabled: false,
          memoryEnabled: false,
          askUserQuestionAutoResolutionEnabled: false,
        });
        return;
      }
      if (method === "interaction/requestOfficialMcpAuthHeaders") {
        this.reply(id, { headers: {} });
        return;
      }
      if (method === "session/readReplyLanguage") {
        this.reply(id, {});
        return;
      }
      const params = message.params ?? {};
      const target = this.#targetFor(params);
      if (target) target.onServerRequest({ id, method, params });
      else this.replyError(id, "no client for request");
      return;
    }
    if (method === "session/event") {
      const params = message.params ?? {};
      this.#targetFor(params)?.onBackendEvent(params);
    } else if (method === "state.updated") {
      const params = { ...(message.params ?? {}), type: "state.updated", seq: 0 };
      this.#targetFor(params)?.onBackendEvent(params);
    }
  }

  #dead(reason) {
    if (this.closed) return;
    this.closed = true;
    for (const [, pending] of this.pending) {
      clearTimeout(pending.timer);
      pending.resolve({ id: 0, error: { message: reason } });
    }
    this.pending.clear();
    this.onExit(this, reason);
  }

  async request(method, params, timeoutMs = REQUEST_TIMEOUT) {
    await this.ready;
    if (this.closed) {
      return { id: 0, error: { message: "zcode backend closed" } };
    }
    const id = this.nextId++;
    this.lastUsed = Date.now();
    return new Promise((resolvePromise) => {
      const timer = setTimeout(() => {
        if (this.pending.delete(id)) {
          resolvePromise({ id, error: { message: `timeout: ${method}` } });
        }
      }, timeoutMs);
      this.pending.set(id, { resolve: resolvePromise, timer });
      try {
        this.child.stdin.write(`${JSON.stringify({ id, method, params: params ?? {} })}\n`);
      } catch (error) {
        clearTimeout(timer);
        this.pending.delete(id);
        resolvePromise({ id, error: { message: String(error) } });
      }
    });
  }

  notify(method, params) {
    if (this.closed) return;
    this.lastUsed = Date.now();
    try {
      this.child.stdin.write(`${JSON.stringify({ method, params: params ?? {} })}\n`);
    } catch {
      // gone
    }
  }

  reply(id, result) {
    if (this.closed) return;
    try {
      this.child.stdin.write(`${JSON.stringify({ id, result })}\n`);
    } catch {
      // gone
    }
  }

  replyError(id, message) {
    if (this.closed) return;
    try {
      this.child.stdin.write(
        `${JSON.stringify({ id, error: { code: -32601, message } })}\n`,
      );
    } catch {
      // gone
    }
  }

  touch() {
    this.lastUsed = Date.now();
    if (this.idleTimer) {
      clearTimeout(this.idleTimer);
      this.idleTimer = null;
    }
  }

  scheduleIdle(close) {
    if (this.config.idleMs <= 0) {
      close();
      return;
    }
    this.idleTimer = setTimeout(close, this.config.idleMs);
    this.idleTimer.unref?.();
  }

  close() {
    if (this.closed) return;
    this.closed = true;
    if (this.idleTimer) clearTimeout(this.idleTimer);
    const pid = this.child?.pid;
    try {
      this.child?.stdin?.end();
    } catch {
      // gone
    }
    if (pid) {
      setTimeout(() => {
        try {
          process.kill(-pid, "SIGKILL");
        } catch {
          try {
            process.kill(pid, "SIGKILL");
          } catch {
            // gone
          }
        }
      }, 300).unref?.();
    }
  }
}

// ---------------------------------------------------------------------------
// ACP translation

function normalizeOptionKind(kind) {
  switch (kind) {
    case "allow_once":
    case "allow_always":
    case "reject_once":
    case "reject_always":
      return kind;
    case "allow":
    case "allow_project":
      return "allow_always";
    case "reject":
    case "deny":
      return "reject_once";
    default:
      return "reject_once";
  }
}

function toolStatus(kind) {
  switch (kind) {
    case "scheduled":
    case "started":
    case "progress":
      return "in_progress";
    case "result":
      return "completed";
    case "error":
      return "failed";
    default:
      return "in_progress";
  }
}

class AcpConnection {
  constructor({ config, backend, peer }) {
    this.config = config;
    this.backend = backend;
    this.peer = peer;
    this.acpSessionId = null;
    this.zcodeSessionId = null;
    this.initialized = false;
    this.closed = false;
    this.subscribed = false;
    this.lastSeq = 0;
    this.activePrompt = null;
    this.tools = new Map();
    this.pendingRequests = new Map();
    this.interactions = new Map();
    this.nextRequestId = 1;
  }

  async handle(message) {
    const id = message.id;
    const method = message.method;
    if (id !== undefined && method === undefined) {
      this.#handleResponse(message);
      return;
    }
    if (method === "initialize") {
      this.initialized = true;
      this.#result(id, {
        protocolVersion: 1,
        agentCapabilities: {
          promptCapabilities: {
            image: false,
            audio: false,
            embeddedContext: false,
          },
        },
        authMethods: [],
        agentInfo: { name: "zcode", title: "ZCode", version: "0.1.0" },
      });
      return;
    }
    if (!this.initialized) {
      this.#error(id, -32002, "initialize first");
      return;
    }
    if (method === "session/new") {
      await this.#newSession(id, message.params ?? {});
      return;
    }
    if (method === "session/prompt") {
      await this.#prompt(id, message.params ?? {});
      return;
    }
    if (method === "session/cancel") {
      await this.#cancel(message.params ?? {});
      return;
    }
    if (method === "session/set_mode") {
      const mode = message.params?.modeId ?? message.params?.mode;
      if (this.zcodeSessionId && mode) {
        await this.backend.request("session/setMode", {
          sessionId: this.zcodeSessionId,
          mode,
        });
      }
      if (id !== undefined) this.#result(id, {});
      return;
    }
    if (method === "session/load" || method === "session/resume") {
      await this.#resume(id, message.params ?? {});
      return;
    }
    // authenticate and unknown notifications: acknowledge when an id exists.
    if (id !== undefined) this.#result(id, {});
  }

  async #newSession(id, params) {
    const result = await this.backend.request(
      "session/create",
      {
        workspace: {
          workspacePath: this.backend.cwd,
          workspaceKey: this.backend.cwd,
        },
        mode: this.config.mode,
      },
      120000,
    );
    if (result.error) {
      this.#error(id, -32000, result.error.message ?? "session/create failed");
      return;
    }
    const session = result.result?.session;
    if (!session?.sessionId) {
      this.#error(id, -32000, "zcode did not return a session");
      return;
    }
    this.zcodeSessionId = session.sessionId;
    this.acpSessionId = session.sessionId;
    this.backend.sessions?.add(this.zcodeSessionId);
    this.backend.registerSession(this.zcodeSessionId, this);
    this.#result(id, { sessionId: this.acpSessionId });
    this.#emitUsage(result.result?.projection);
  }

  async #resume(id, params) {
    const requested = params?.sessionId;
    if (!requested) {
      await this.#newSession(id, params);
      return;
    }
    const result = await this.backend.request(
      "session/resume",
      {
        sessionId: requested,
        workspace: {
          workspacePath: this.backend.cwd,
          workspaceKey: this.backend.cwd,
        },
      },
      120000,
    );
    if (result.error) {
      this.#error(id, -32000, result.error.message ?? "session/resume failed");
      return;
    }
    this.zcodeSessionId = requested;
    this.acpSessionId = requested;
    this.backend.sessions?.add(requested);
    this.backend.registerSession(requested, this);
    this.#result(id, { sessionId: requested });
  }

  async #prompt(id, params) {
    if (!this.zcodeSessionId) {
      this.#error(id, -32000, "no active session");
      return;
    }
    if (this.activePrompt) {
      this.#error(id, -32001, "a prompt is already running");
      return;
    }
    const text = (params.prompt ?? [])
      .filter((part) => part?.type === "text")
      .map((part) => part.text)
      .join("\n");
    if (!text.trim()) {
      this.#error(id, -32602, "empty prompt");
      return;
    }
    if (!this.subscribed) {
      const sub = await this.backend.request("session/subscribe", {
        sessionId: this.zcodeSessionId,
        deliveryKind: "desktop-continuous",
        includeSnapshot: false,
        afterSeq: this.lastSeq,
      });
      if (sub.error) {
        this.#error(id, -32000, sub.error.message ?? "subscribe failed");
        return;
      }
      this.subscribed = true;
    }
    this.activePrompt = { id };
    const sent = await this.backend.request(
      "session/send",
      { sessionId: this.zcodeSessionId, content: text },
      120000,
    );
    if (sent.error) {
      this.activePrompt = null;
      this.#error(id, -32000, sent.error.message ?? "session/send failed");
    }
  }

  async #cancel(params) {
    if (!this.zcodeSessionId) return;
    this.backend.notify("session/stop", { sessionId: this.zcodeSessionId });
    if (this.activePrompt) {
      const prompt = this.activePrompt;
      this.activePrompt = null;
      this.#result(prompt.id, { stopReason: "cancelled" });
    }
  }

  onBackendEvent(params) {
    const type = params.type;
    const payload = params.payload ?? {};
    this.backend?.touch?.();
    if (typeof params.seq === "number") this.lastSeq = params.seq;

    switch (type) {
      case "model.streaming":
        if (payload.kind === "text_delta" && payload.delta) {
          this.#update({
            sessionUpdate: "agent_message_chunk",
            content: { type: "text", text: String(payload.delta) },
          });
        } else if (payload.kind === "reasoning_delta" && payload.delta) {
          this.#update({
            sessionUpdate: "agent_thought_chunk",
            content: { type: "text", text: String(payload.delta) },
          });
        } else if (payload.kind === "tool_call") {
          const toolId = payload.toolCallId ?? payload.id;
          if (toolId) {
            this.tools.set(toolId, {
              title: payload.toolName ?? payload.name ?? "Tool",
              input: payload.input,
            });
          }
        }
        return;
      case "tool.updated":
        this.#toolUpdate(payload);
        return;
      case "turn.started":
        return;
      case "turn.completed":
        this.#finishPrompt("end_turn", payload);
        return;
      case "turn.failed":
        this.#failPrompt(payload);
        return;
      case "session.updated":
        if (
          typeof payload.contextUsed === "number" ||
          typeof payload.contextWindow === "number"
        ) {
          this.#emitUsage(payload);
        }
        return;
      default:
        return;
    }
  }

  #toolUpdate(payload) {
    if (payload.kind === "batch") {
      const calls = payload.calls ?? payload.tools ?? payload.items;
      if (Array.isArray(calls)) {
        for (const call of calls) this.#toolUpdate(call ?? {});
      }
      return;
    }
    const toolId = payload.toolCallId ?? payload.id;
    if (!toolId) return;
    const known = this.tools.get(toolId) ?? {};
    const title = payload.toolName ?? known.title ?? "Tool";
    const rawInput = payload.input ?? known.input;
    const status = toolStatus(payload.kind);
    const rawOutput =
      payload.result ??
      payload.output ??
      payload.stdoutTail ??
      payload.stderrTail ??
      payload.message;

    if (!known.announced) {
      known.announced = true;
      known.title = title;
      known.input = rawInput;
      this.tools.set(toolId, known);
      this.#update({
        sessionUpdate: "tool_call",
        toolCallId: toolId,
        title,
        kind: "other",
        status,
        rawInput,
      });
    } else {
      this.#update({
        sessionUpdate: "tool_call_update",
        toolCallId: toolId,
        status,
        ...(rawOutput !== undefined ? { rawOutput } : {}),
      });
    }
  }

  #finishPrompt(stopReason, payload) {
    this.#emitUsage(payload);
    const prompt = this.activePrompt;
    this.activePrompt = null;
    if (prompt) this.#result(prompt.id, { stopReason });
  }

  #failPrompt(payload) {
    const error = payload.error ?? {};
    const message = error.message ?? error.detail ?? "ZCode turn failed";
    this.#update({
      sessionUpdate: "agent_message_chunk",
      content: { type: "text", text: `ZCode error: ${message}` },
    });
    const prompt = this.activePrompt;
    this.activePrompt = null;
    if (prompt) this.#result(prompt.id, { stopReason: "refusal" });
  }

  #emitUsage(payload) {
    if (!payload) return;
    const used = payload.contextUsed ?? payload.used ?? payload.inputTokens;
    const size = payload.contextWindow ?? payload.size;
    if (typeof used !== "number" || typeof size !== "number" || size <= 0) return;
    this.#update({ sessionUpdate: "usage_update", used, size });
  }

  onServerRequest(request) {
    const method = request.method;
    const params = request.params ?? {};
    const sessionId = params.sessionId ?? this.zcodeSessionId;
    if (sessionId && this.zcodeSessionId && sessionId !== this.zcodeSessionId) {
      return false;
    }
    if (method === "interaction/requestPermission") {
      const options = (params.options ?? [])
        .map((option) => ({
          optionId: option.optionId ?? "",
          name: option.name ?? option.optionId ?? "",
          kind: normalizeOptionKind(option.kind),
        }))
        .filter((option) => option.optionId);
      if (options.length === 0) {
        this.backend.reply(request.id, { decision: "deny", reason: "no options" });
        return true;
      }
      this.#askPermission(request, params, options, "permission");
      return true;
    }
    if (method === "interaction/requestUserInput") {
      if (params.schema?.interaction === "plan_approval") {
        this.#askPermission(
          request,
          params,
          [
            { optionId: "approve", name: "Approve — exit plan mode", kind: "allow_once" },
            { optionId: "reject", name: "Reject — keep planning", kind: "reject_once" },
          ],
          "plan",
        );
        return true;
      }
      const question = (params.questions ?? params.input?.questions ?? [])[0];
      const options = (question?.options ?? [])
        .map((option) => ({
          optionId: option.value ?? option.label ?? "",
          name: option.label ?? option.value ?? "",
          kind: "allow_once",
        }))
        .filter((option) => option.optionId);
      if (question && options.length > 0) {
        options.push({ optionId: "__skip__", name: "Skip", kind: "reject_once" });
        this.#askPermission(request, params, options, "question", question.question);
        return true;
      }
      this.backend.reply(request.id, { action: "decline", reason: "unsupported input" });
      return true;
    }
    this.backend.replyError(request.id, `unsupported: ${method}`);
    return true;
  }

  #askPermission(request, params, options, kind, message) {
    // ZCode reannounces an unanswered interaction every ~1s sharing the same
    // requestId. Forward the first one only; answer later reannounces with the
    // cached result (or just record their ids for a unified reply).
    const dedupKey = params.requestId ?? params.toolCallId ?? null;
    if (dedupKey) {
      const existing = this.interactions.get(dedupKey);
      if (existing) {
        if (existing.result !== undefined) {
          this.backend.reply(request.id, existing.result);
        } else {
          existing.zcodeIds.push(request.id);
        }
        return;
      }
    }
    const acpId = `zcode-req-${this.nextRequestId++}`;
    if (dedupKey) {
      this.interactions.set(dedupKey, {
        acpId,
        zcodeIds: [request.id],
        result: undefined,
      });
    }
    this.pendingRequests.set(acpId, {
      request,
      kind,
      question: message,
      params,
      dedupKey,
    });
    this.#request(acpId, "session/request_permission", {
      sessionId: this.acpSessionId,
      toolCall: {
        toolCallId: params.toolCallId ?? `tool-${acpId}`,
        title:
          kind === "plan"
            ? "Exit plan mode"
            : params.toolName ?? message ?? "Permission",
        kind: "other",
        status: "pending",
        rawInput: params.input ?? params,
      },
      options,
    });
  }

  #handleResponse(message) {
    const pending = this.pendingRequests.get(message.id);
    if (!pending) return;
    this.pendingRequests.delete(message.id);
    const outcome = message.result?.outcome ?? {};
    const optionId = outcome.optionId ?? "";
    const cancelled = outcome.outcome === "cancelled";
    const { request, kind, question, dedupKey } = pending;

    let result;
    if (kind === "permission") {
      const allow = ["allow", "allow_once", "allow_always", "allow_project"].includes(optionId);
      result = allow
        ? { decision: "allow" }
        : {
            decision: "deny",
            reason: cancelled ? "cancelled" : `rejected (${optionId})`,
          };
    } else if (kind === "plan") {
      result =
        optionId === "approve"
          ? { action: "accept", content: { answer_0: "approve" } }
          : { action: "decline", reason: "rejected" };
    } else if (cancelled || !optionId || optionId === "__skip__") {
      result = { action: "decline", reason: "skipped" };
    } else {
      result = {
        action: "accept",
        content: { answers: { [question ?? "answer"]: optionId } },
      };
    }

    if (dedupKey) {
      const entry = this.interactions.get(dedupKey);
      if (entry) {
        entry.result = result;
        for (const id of entry.zcodeIds) {
          if (id !== request.id) this.backend.reply(id, result);
        }
        setTimeout(() => this.interactions.delete(dedupKey), 30000).unref?.();
      }
    }
    this.backend.reply(request.id, result);
  }

  #update(update) {
    this.#notify("session/update", {
      sessionId: this.acpSessionId,
      update,
    });
  }

  #result(id, result) {
    if (id === undefined) return;
    this.peer.send(JSON.stringify({ jsonrpc: "2.0", id, result }));
  }

  #error(id, code, message) {
    if (id === undefined) return;
    this.peer.send(
      JSON.stringify({ jsonrpc: "2.0", id, error: { code, message } }),
    );
  }

  #notify(method, params) {
    if (this.closed) return;
    this.peer.send(JSON.stringify({ jsonrpc: "2.0", method, params }));
  }

  #request(id, method, params) {
    if (this.closed) return;
    this.peer.send(
      JSON.stringify({ jsonrpc: "2.0", id, method, params }),
    );
  }

  disconnect() {
    this.closed = true;
    this.backend.unregisterConnection(this);
    if (this.zcodeSessionId) this.backend.sessions?.delete(this.zcodeSessionId);
    if (this.activePrompt) {
      this.backend.notify("session/stop", { sessionId: this.zcodeSessionId });
      this.activePrompt = null;
    }
  }
}

// ---------------------------------------------------------------------------
// Backend pool + HTTP/WS bridge

class BackendPool {
  constructor(config) {
    this.config = config;
    this.backends = new Map();
  }

  acquire(cwd) {
    const existing = this.backends.get(cwd);
    if (existing && !existing.closed) {
      existing.touch();
      return existing;
    }
    if (this.backends.size >= this.config.maxHosts) {
      const idle = [...this.backends.values()]
        .filter((backend) => backend.sessions.size === 0)
        .sort((a, b) => a.lastUsed - b.lastUsed)[0];
      if (!idle) return null;
      idle.close();
      this.backends.delete(idle.cwd);
    }
    const backend = new ZcodeBackend({
      config: this.config,
      cwd,
      onExit: (gone, reason) => {
        if (this.backends.get(gone.cwd) === gone) this.backends.delete(gone.cwd);
        for (const connection of [...gone.connections]) {
          connection.peer.close({ code: 1011, reason: `zcode: ${reason}` });
        }
      },
    });
    backend.sessions = new Set();
    this.backends.set(cwd, backend);
    backend.start().catch((error) => {
      log(this.config, `backend start failed: ${error}`);
      backend.close();
      this.backends.delete(cwd);
    });
    return backend;
  }

  release(backend) {
    if (backend.sessions.size > 0) return;
    backend.scheduleIdle(() => {
      backend.close();
      this.backends.delete(backend.cwd);
    });
  }

  list() {
    return [...this.backends.values()].map((backend) => ({
      cwd: backend.cwd,
      pid: backend.child?.pid ?? null,
      sessions: backend.sessions?.size ?? 0,
      alive: !backend.closed,
    }));
  }

  closeAll() {
    for (const backend of this.backends.values()) backend.close();
    this.backends.clear();
  }
}

export function startBridge(options = {}) {
  const env = process.env;
  const port = Number.parseInt(env.AGENT_SHELL_ZCODE_PORT || "8797", 10);
  const maxHosts = Number.parseInt(env.AGENT_SHELL_ZCODE_MAX_HOSTS || "2", 10);
  const idleMs = Number.parseInt(env.AGENT_SHELL_ZCODE_IDLE_MS || "600000", 10);
  const config = {
    host: env.AGENT_SHELL_ZCODE_HOST || "127.0.0.1",
    port: Number.isFinite(port) ? port : 8797,
    path: "/acp",
    cwd: env.AGENT_SHELL_ZCODE_CWD || options.cwd || process.cwd(),
    mode: env.AGENT_SHELL_ZCODE_MODE || "build",
    maxHosts: Number.isFinite(maxHosts) && maxHosts > 0 ? maxHosts : 2,
    idleMs: Number.isFinite(idleMs) && idleMs >= 0 ? idleMs : 600000,
    nodeBin: env.AGENT_SHELL_ZCODE_NODE || "",
    zcodeBin: env.AGENT_SHELL_ZCODE_BIN || "",
    debug: env.AGENT_SHELL_ZCODE_DEBUG === "1",
  };
  const pool = new BackendPool(config);

  function wsUrl() {
    return `ws://${config.host}:${config.port}${config.path}`;
  }

  function handlerFor(peer, url) {
    const requested = url.searchParams.get("cwd");
    const cwd =
      requested && isAbsolute(requested) ? resolve(requested) : resolve(config.cwd);
    const connection = new AcpConnection({
      config,
      backend: null,
      peer,
    });
    const backend = pool.acquire(cwd);
    if (!backend) {
      peer.close({
        code: 1013,
        reason: `bridge is running ${config.maxHosts} ZCode backends; close another workspace`,
      });
      return;
    }
    connection.backend = backend;
    backend.registerConnection(connection);
    peer.onJson = (message) => {
      void connection.handle(message);
    };
    peer.connection = connection;
    connection.onClose = () => {
      connection.disconnect();
      pool.release(backend);
    };
  }

  const server = http.createServer((request, response) => {
    const url = new URL(
      request.url || "/",
      `http://${request.headers.host || "localhost"}`,
    );
    if (url.pathname === "/health") {
      response.writeHead(200, { "content-type": "application/json" });
      response.end(
        JSON.stringify({
          ok: true,
          agent: "zcode",
          endpoint: wsUrl(),
          cwd: config.cwd,
          mode: config.mode,
          backends: pool.list(),
        }),
      );
      return;
    }
    response.writeHead(404);
    response.end();
  });

  server.on("upgrade", (request, socket) => {
    const url = new URL(
      request.url || "/",
      `http://${request.headers.host || "localhost"}`,
    );
    if (url.pathname !== config.path) {
      socket.destroy();
      return;
    }
    const key = request.headers["sec-websocket-key"];
    if (!key) {
      socket.destroy();
      return;
    }
    const accept = createHash("sha1").update(key + WS_GUID).digest("base64");
    socket.write(
      [
        "HTTP/1.1 101 Switching Protocols",
        "Upgrade: websocket",
        "Connection: Upgrade",
        `Sec-WebSocket-Accept: ${accept}`,
        "",
        "",
      ].join("\r\n"),
    );
    let peer;
    peer = new WsPeer(socket, {
      debug: config.debug,
      onText: (text) => {
        try {
          peer.onJson?.(JSON.parse(text));
        } catch {
          // ignore malformed lines
        }
      },
      onClose: () => {
        peer.connection?.onClose?.();
      },
    });
    handlerFor(peer, url);
  });

  return new Promise((resolvePromise) => {
    server.once("error", (error) => {
      if (error?.code === "EADDRINUSE") {
        resolvePromise({ server: null, config, alreadyRunning: true });
        return;
      }
      resolvePromise({ server: null, config, error });
    });
    server.listen(config.port, config.host, () => {
      resolvePromise({
        server,
        config,
        alreadyRunning: false,
        close: () => {
          pool.closeAll();
          try {
            server.close();
            server.closeAllConnections?.();
          } catch {
            // gone
          }
        },
      });
    });
  });
}

export { AcpConnection, ZcodeBackend };
