import { spawn } from "node:child_process";
import { existsSync, readdirSync, realpathSync } from "node:fs";
import { dirname, isAbsolute, join, resolve } from "node:path";

import {
  WorkspaceRegistry,
  finalizeWorkspaces,
  groupSessionsByCwd,
  pickCatalogCwd,
} from "../core/catalog.mjs";
import { readLines } from "../core/lines.mjs";
import { agentEnv, envInt, envStr, firstExisting } from "../core/env.mjs";
import { Host, HostPool } from "../core/pool.mjs";

const REQUEST_TIMEOUT = 60000;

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

// ---------------------------------------------------------------------------
// What a ZCode session can be set to
//
// The app-server answers session/create, session/resume and every change with
// the session's `settings`: the models of the user's registry, the mode in
// effect, and the thought levels of the model in use. Three requests change
// them (session/setMode, session/setModel, session/setThoughtLevel); each
// answers with those settings and tells every subscriber through
// `state.updated`.

/** The modes ZCode's own picker offers, in its order and in its words. */
const ZCODE_MODES = [
  {
    id: "build",
    name: "Ask before changes",
    description: "Ask before each file changes.",
  },
  {
    id: "guarded",
    name: "Autonomous mode",
    description: "Ask when there\u2019s risk",
  },
  {
    id: "plan",
    name: "Plan mode",
    description: "Inspect the code and present a plan before editing.",
  },
  {
    id: "yolo",
    name: "Full access",
    description: "Edit and run commands with fewer confirmations.",
  },
];

const MODE_CHANGED = "mode_changed";
const MODEL_CHANGED = "model_changed";
const THOUGHT_CHANGED = "thought_level_changed";
const CHANGES = new Set([MODE_CHANGED, MODEL_CHANGED, THOUGHT_CHANGED]);

/**
 * Plan is not a mode a session stays in: the host keeps the mode it had and
 * turns plan on beside it, and says so in its events alone. So the mode shown
 * is plan while plan is on, and the one beneath it once it is off.
 */
function shownMode(execution) {
  return execution.planEnabled ? "plan" : execution.mode;
}

/** `providerId/modelId`: the id a model is asked by. */
function modelRef(option) {
  const ref = option?.ref ?? {};
  return ref.providerId && ref.modelId ? `${ref.providerId}/${ref.modelId}` : null;
}

/** A model the way ACP lists it. */
function acpModel(option) {
  const modelId = modelRef(option);
  if (!modelId) return null;
  return {
    modelId,
    name: option.label || option.ref.modelId,
    ...(option.providerLabel ? { description: option.providerLabel } : {}),
  };
}

/**
 * The thought level a model is chosen with. The host refuses a model that has
 * levels and is asked without one: the level in use goes when the model has
 * it, else the model's own default, else its first.
 */
function thoughtFor(host, current) {
  const levels = (host?.reasoning?.levels ?? [])
    .map((level) => level?.value)
    .filter((level) => typeof level === "string");
  const own = host?.reasoning?.defaultLevel;
  if (levels.includes(current)) return current;
  if (levels.includes(own)) return own;
  return levels[0] ?? null;
}

/** The strings the host names a model by, or null for anything else. */
function selectionOf(value) {
  if (!value || typeof value !== "object") return null;
  const { providerId, modelId } = value;
  return typeof providerId === "string" && typeof modelId === "string"
    ? { providerId, modelId }
    : null;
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
  const app = "/Applications/ZCode.app/Contents/Resources/glm/zcode.cjs";
  if (existsSync(app)) return app;
  return "zcode";
}

/** Env var the ZCode CLI reads to locate its bundled builtin provider config. */
const BUILTIN_CONFIG_ENV = "ZCODE_BUILTIN_PROVIDER_CONFIG_FILE";

/**
 * The builtin provider config the CLI cannot find on its own.
 *
 * The CLI looks for it next to its own entrypoint and five levels above it.
 * ZCode 4.2 moved the app's copy to <resources>/config/provider, which is two
 * levels above the CLI, so `zcode app-server` exits before it serves
 * anything. When the CLI's own lookup would fail, hand it the file through
 * the env var it reads; it then materialises its own endpoint-scoped copy
 * under ~/.zcode/v2/runtime/provider, exactly like the desktop app does.
 *
 * Returns null when nothing has to be injected: an explicit configuration is
 * already in the environment, or the CLI finds the file by itself.
 */
function resolveBuiltinProviderConfig(bin, env = process.env) {
  if (env[BUILTIN_CONFIG_ENV]?.trim()) return null;
  const override = envStr("AGENT_SHELL_ZCODE_BUILTIN_CONFIG", "");
  if (override) return override;
  if (!/\.cjs$/i.test(bin)) return null;

  const dir = dirname(realpathSync(resolve(bin)));
  const own = [
    join(dir, "provider", "zcode-builtin.json"),
    resolve(dir, "../../../../../config/provider/zcode-builtin.json"),
  ];
  if (own.some((candidate) => existsSync(candidate))) return null;

  return firstExisting([
    join(dir, "..", "config", "provider", "zcode-builtin.json"),
    join(dir, "..", "..", "config", "provider", "zcode-builtin.json"),
  ]);
}

// ---------------------------------------------------------------------------
// ZCode app-server backend: one process per workspace, shared by its clients.

class ZcodeBackend extends Host {
  constructor({ config, cwd, onExit, log }) {
    super({ key: cwd, idleMs: config.idleMs, onExit, log });
    this.config = config;
    this.cwd = cwd;
    this.connections = new Set();
    this.routes = new Map();
    this.sessions = new Set();
    this.child = null;
    this.pending = new Map();
    this.nextId = 1;
    this.alive = false;
    this.ready = Promise.resolve();
  }

  get pid() {
    return this.child?.pid ?? null;
  }

  canAttach() {
    return !this.closed;
  }

  isIdle() {
    return this.peers.size === 0 && this.sessions.size === 0;
  }

  start() {
    this.ready = this.#spawn();
    return this.ready;
  }

  async #spawn() {
    const node = await resolveNode22(this.config);
    const bin = resolveZcodeBin(this.config);
    const isScript = /\.cjs$/.test(bin);
    const args = isScript ? [bin, "app-server", "--stdio"] : ["app-server", "--stdio"];
    const command = isScript ? node : bin;
    this.log(`spawn ${command} ${args.join(" ")} (cwd=${this.cwd})`);
    this.child = spawn(command, args, {
      cwd: this.cwd,
      env: agentEnv({
        AGENT_SHELL_BRIDGE_CHILD: "1",
        AGENT_SHELL_ZCODE_CHILD: "1",
        ...(this.config.builtinConfig ? { [BUILTIN_CONFIG_ENV]: this.config.builtinConfig } : {}),
      }),
      stdio: ["pipe", "pipe", "pipe"],
      detached: true,
    });
    this.alive = true;
    // A write that lands after the process went away surfaces as an error
    // event on the pipe; unlistened, it would crash the whole plugin.
    this.child.stdin.on("error", () => this.#dead("stdin error"));
    this.child.stdout.on("error", () => this.#dead("stdout error"));
    this.child.stderr.on("error", () => {});
    readLines(this.child.stdout, (line) => {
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
    this.child.stdout.on("end", () => {
      // stdout usually closes a moment before the exit event, which carries
      // the status code; give it a tick so the reason names the real cause.
      setTimeout(() => this.#dead("stdout closed"), 150).unref?.();
    });
    this.child.on("error", (error) => {
      this.log(`backend error: ${error}`);
      this.#dead(String(error));
    });
    this.child.on("exit", (code) => {
      this.log(`backend exited ${code}`);
      this.#dead(`zcode app-server exited (${code})`);
    });
    this.child.stderr?.on("data", (chunk) => {
      this.log(`zcode: ${chunk.toString().slice(0, 400)}`);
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
    this.sessions.add(sessionId);
  }

  dropSession(sessionId) {
    this.sessions.delete(sessionId);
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
    for (const [, pending] of this.pending) {
      clearTimeout(pending.timer);
      pending.resolve({ id: 0, error: { message: reason } });
    }
    this.pending.clear();
    this.close(reason, { notifyPeers: true });
  }

  async request(method, params, timeoutMs = REQUEST_TIMEOUT) {
    await this.ready;
    if (this.closed) {
      return { id: 0, error: { message: "zcode backend closed" } };
    }
    const id = this.nextId++;
    this.touch();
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
    this.touch();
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
      this.child.stdin.write(`${JSON.stringify({ id, error: { code: -32601, message } })}\n`);
    } catch {
      // gone
    }
  }

  close(reason, options) {
    if (this.closed) return;
    const pid = this.child?.pid;
    try {
      this.child?.stdin?.end();
    } catch {
      // gone
    }
    const child = this.child;
    if (pid) {
      setTimeout(() => {
        // A pid that has already been handed to a new process must not be
        // signalled, least of all as a process group.
        if (!child || child.exitCode !== null || child.signalCode !== null) return;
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
    super.close(reason, options);
  }
}

// ---------------------------------------------------------------------------
// ZCode protocol -> ACP translation. One ACP client per connection.

class AcpConnection {
  constructor({ config, backend, peer, resumeSessionId = null, onSession }) {
    this.config = config;
    this.backend = backend;
    this.peer = peer;
    this.resumeSessionId = resumeSessionId;
    this.onSession = onSession || (() => {});
    this.acpSessionId = null;
    this.zcodeSessionId = null;
    this.initialized = false;
    this.closed = false;
    this.subscribed = false;
    this.lastSeq = 0;
    this.activePrompt = null;
    this.previewRecorded = false;
    // What the host said the session can be set to; `hasSettings` stays
    // false for a host that says nothing, and nothing is offered then.
    this.hasSettings = false;
    this.hostModels = new Map();
    this.currentModel = null;
    this.thought = null;
    this.execution = { mode: "build", planEnabled: false };
    this.saidMode = null;
    this.tools = new Map();
    this.pendingRequests = new Map();
    this.interactions = new Map();
    this.nextRequestId = 1;
  }

  async handle(message) {
    if (!message || typeof message !== "object") return;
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
          promptCapabilities: { image: false, audio: false, embeddedContext: false },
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
      // A workspace task picked in Agent Shell arrives as ?session=<id>; the
      // client's session/new then resumes that task instead of creating one.
      if (this.resumeSessionId) {
        const sessionId = this.resumeSessionId;
        this.resumeSessionId = null;
        await this.#resume(id, { sessionId });
        return;
      }
      await this.#newSession(id, message.params ?? {});
      return;
    }
    if (method === "session/prompt") {
      await this.#prompt(id, message.params ?? {});
      return;
    }
    if (method === "session/cancel") {
      await this.#cancel();
      return;
    }
    if (method === "session/set_mode") {
      await this.#setMode(id, message.params ?? {});
      return;
    }
    if (method === "session/set_model") {
      await this.#setModel(id, message.params ?? {});
      return;
    }
    if (method === "session/set_config_option") {
      await this.#setThought(id, message.params ?? {});
      return;
    }
    if (method === "session/load" || method === "session/resume") {
      await this.#resume(id, message.params ?? {});
      return;
    }
    // authenticate and unknown notifications: acknowledge when an id exists.
    if (id !== undefined) this.#result(id, {});
  }

  async #newSession(id) {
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
    this.#adopt(session.sessionId, result.result);
    const answer = this.#settingsAnswer();
    this.#result(id, { sessionId: this.acpSessionId, ...answer });
    this.#emitUsage(result.result?.projection);
  }

  async #resume(id, params) {
    const requested = params?.sessionId;
    if (!requested) {
      await this.#newSession(id);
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
    this.#adopt(requested, result.result);
    // Plan is not among the settings: the host tells of it in the events.
    const events = await this.backend.request(
      "session/events",
      { sessionId: requested, limit: 40 },
      30000,
    );
    if (this.closed) return;
    this.#hearModes(events.result?.events);
    const answer = this.#settingsAnswer();
    this.#result(id, { sessionId: requested, ...answer });
    // The ACP client subscribes to events right after session/new returns;
    // replay after a tick so the history lands on a settled chat view.
    setTimeout(() => void this.#replayHistory(), 250).unref?.();
  }

  /**
   * Takes the mode and the plan from the last of the [events] that says:
   * plan is told in these alone, and only to a subscriber.
   */
  #hearModes(events) {
    const said = Array.isArray(events) ? events : [];
    for (let index = said.length - 1; index >= 0; index -= 1) {
      const payload = said[index]?.payload;
      if (said[index]?.type !== "session.updated" || typeof payload?.planEnabled !== "boolean") {
        continue;
      }
      this.execution = {
        mode: typeof payload.mode === "string" ? payload.mode : this.execution.mode,
        planEnabled: payload.planEnabled,
      };
      return true;
    }
    return false;
  }

  async #replayHistory() {
    if (!this.zcodeSessionId || this.closed) return;
    const result = await this.backend.request(
      "session/messages",
      { sessionId: this.zcodeSessionId },
      30000,
    );
    if (result.error || this.closed) return;
    const messages = result.result?.messages;
    if (!Array.isArray(messages)) return;
    for (const message of messages.slice(-80)) {
      const info = message?.info ?? {};
      if (info.visibility === "model-only") continue;
      if (info.synthetic && info.semantics?.uiVisibility === "hidden") continue;
      const role = info.role;
      for (const part of message?.parts ?? []) {
        if (role === "user" && part.type === "text" && part.text) {
          this.#update({
            sessionUpdate: "user_message_chunk",
            content: { type: "text", text: String(part.text) },
          });
        } else if (role === "assistant" && part.type === "reasoning" && part.text) {
          this.#update({
            sessionUpdate: "agent_thought_chunk",
            content: { type: "text", text: String(part.text) },
          });
        } else if (role === "assistant" && part.type === "text" && part.text) {
          this.#update({
            sessionUpdate: "agent_message_chunk",
            content: { type: "text", text: String(part.text) },
          });
        } else if (role === "assistant" && part.type === "tool") {
          const status = part.state?.status;
          this.#update({
            sessionUpdate: "tool_call",
            toolCallId: part.callId ?? part.partId ?? "tool",
            title: part.state?.title ?? part.tool ?? "Tool",
            kind: "other",
            status:
              status === "completed"
                ? "completed"
                : status === "failed" || status === "error"
                  ? "failed"
                  : "in_progress",
            rawInput: part.state?.input,
            ...(part.state?.output !== undefined
              ? { rawOutput: part.state.output }
              : {}),
          });
        }
      }
    }
  }

  /** A session of this connection, with whatever the host said it can be. */
  #adopt(sessionId, snapshot) {
    this.zcodeSessionId = sessionId;
    this.acpSessionId = sessionId;
    this.backend.registerSession(sessionId, this);
    this.hasSettings = false;
    this.hostModels = new Map();
    this.currentModel = null;
    this.thought = null;
    this.execution = { mode: this.config.mode, planEnabled: false };
    this.saidMode = null;
    this.#adoptSettings(snapshot?.settings);
    this.onSession({ id: sessionId, updatedAt: new Date().toISOString() });
  }

  /** Takes the settings the host sent with a session or with a change. */
  #adoptSettings(settings) {
    if (!settings?.model || typeof settings.model !== "object") return;
    this.hasSettings = true;
    // After a change the host names the model in effect alone; the list of
    // every model is the one the session began with.
    for (const option of Array.isArray(settings.model.available) ? settings.model.available : []) {
      const modelId = modelRef(option);
      if (modelId) this.hostModels.set(modelId, option);
    }
    const current = settings.model.current;
    const options = current?.options;
    const selection = selectionOf(current);
    this.currentModel = selection
      ? { ...selection, ...(options && typeof options === "object" ? { options } : {}) }
      : null;
    this.thought =
      settings.thoughtLevel && typeof settings.thoughtLevel === "object"
        ? { ...settings.thoughtLevel }
        : null;
    if (typeof settings.mode?.current === "string") {
      this.execution.mode = settings.mode.current;
    }
  }

  /** The id of the model in effect, whether or not the host still lists it. */
  #currentModelId() {
    return modelRef({ ref: this.currentModel });
  }

  /** The thought level in effect, when the host told of one. */
  #currentThought() {
    const thought = this.thought;
    return typeof thought?.current === "string" ? thought.current : undefined;
  }

  /** The modes on offer, and which of them the session is in. */
  #modes() {
    const currentModeId = shownMode(this.execution);
    // A mode the picker does not offer (an older default, a host's own) is
    // still the one in effect, and is listed so that it can be left.
    const availableModes = ZCODE_MODES.some((mode) => mode.id === currentModeId)
      ? ZCODE_MODES
      : [...ZCODE_MODES, { id: currentModeId, name: currentModeId }];
    return { currentModeId, availableModes };
  }

  /**
   * The thought level as an option, under the id the client knows as its
   * thinking setting; null for a model that has none.
   */
  #thoughtOption() {
    const thought = this.thought;
    const options = (Array.isArray(thought?.available) ? thought.available : [])
      .map((level) => ({ value: level?.value, name: level?.label || level?.value }))
      .filter((level) => typeof level.value === "string");
    if (!thought?.enabled || options.length === 0) return null;
    const current = options.some((option) => option.value === thought.current)
      ? thought.current
      : options[0].value;
    return {
      id: "thinking",
      name: "Thought Level",
      category: "thought_level",
      type: "select",
      currentValue: current,
      options,
    };
  }

  /** The settings in the terms ACP asks; nothing for a host that says nothing. */
  #settingsAnswer() {
    const answer = {};
    if (this.hasSettings) {
      answer.modes = this.#modes();
      const currentModelId = this.#currentModelId();
      const availableModels = [...this.hostModels.values()]
        .map(acpModel)
        .filter(Boolean);
      if (currentModelId || availableModels.length > 0) {
        answer.models = { currentModelId, availableModels };
      }
      const thought = this.#thoughtOption();
      if (thought) answer.configOptions = [thought];
    }
    this.saidMode = answer.modes?.currentModeId ?? null;
    return answer;
  }

  /** Tells the mode in effect when it is not the one told last. */
  #sayMode() {
    const currentModeId = shownMode(this.execution);
    if (currentModeId === this.saidMode) return;
    this.saidMode = currentModeId;
    this.#update({ sessionUpdate: "current_mode_update", currentModeId });
  }

  /** Says what changed, once the host's settings are taken. */
  #sayChange(reason) {
    if (reason === MODE_CHANGED) this.#sayMode();
    if (reason === MODEL_CHANGED) {
      const currentModelId = this.#currentModelId();
      if (currentModelId) {
        this.#update({ sessionUpdate: "current_model_update", currentModelId });
      }
    }
    // The whole list, even empty: a model without levels has none to choose.
    if (reason === MODEL_CHANGED || reason === THOUGHT_CHANGED) {
      const thought = this.#thoughtOption();
      this.#update({
        sessionUpdate: "config_option_update",
        configOptions: thought ? [thought] : [],
      });
    }
  }

  /** The host told that the session's settings changed, here or elsewhere. */
  #onStateUpdated(params) {
    if (!CHANGES.has(params.reason) || !params.patch?.model) return;
    this.#adoptSettings(params.patch);
    this.#sayChange(params.reason);
  }

  /** The host refused; its own words are the reason the client shows. */
  #refused(id, fallback, answer) {
    this.#error(id, -32000, answer?.error?.message ?? fallback);
  }

  /** A request for something that is not on offer; nothing reaches the host. */
  #notOffered(id, message) {
    this.#error(id, -32602, message);
  }

  async #setMode(id, params) {
    const sessionId = this.zcodeSessionId;
    const modeId = params.modeId ?? params.mode;
    if (!sessionId) {
      this.#error(id, -32000, "no active session");
      return;
    }
    if (!this.#modes().availableModes.some((mode) => mode.id === modeId)) {
      this.#notOffered(id, "mode is not offered");
      return;
    }
    const answer = await this.backend.request("session/setMode", { sessionId, mode: modeId });
    if (answer.error) {
      this.#refused(id, "session/setMode failed", answer);
      return;
    }
    if (this.closed) return;
    this.#adoptSettings(answer.result?.settings);
    // The host keeps the mode beneath plan and turns plan on beside it.
    this.execution = { ...this.execution, planEnabled: modeId === "plan" };
    this.#sayMode();
    this.#result(id, {});
  }

  async #setModel(id, params) {
    const sessionId = this.zcodeSessionId;
    const modelId = params.modelId;
    if (!sessionId) {
      this.#error(id, -32000, "no active session");
      return;
    }
    const host = typeof modelId === "string" ? this.hostModels.get(modelId) : null;
    if (!host) {
      this.#notOffered(id, "model is not offered");
      return;
    }
    const reasoningLevel = thoughtFor(host, this.#currentThought());
    const answer = await this.backend.request("session/setModel", {
      sessionId,
      model: {
        providerId: host.ref.providerId,
        modelId: host.ref.modelId,
        ...(reasoningLevel ? { options: { reasoningLevel } } : {}),
      },
      // Agent Shell keeps the choice for its own tasks; the workspace's own
      // last-used model, the one ZCode opens with, is left as it was.
      persistAsWorkspaceLastUsed: false,
    });
    if (answer.error) {
      this.#refused(id, "session/setModel failed", answer);
      return;
    }
    if (this.closed) return;
    this.#adoptSettings(answer.result?.settings);
    this.#sayChange(MODEL_CHANGED);
    this.#result(id, {});
  }

  async #setThought(id, params) {
    const sessionId = this.zcodeSessionId;
    const offered = this.#thoughtOption();
    const value = params.value;
    if (!sessionId) {
      this.#error(id, -32000, "no active session");
      return;
    }
    if (params.configId !== offered?.id) {
      this.#notOffered(id, "option is not offered");
      return;
    }
    if (typeof value !== "string" || !offered.options.some((option) => option.value === value)) {
      this.#notOffered(id, "value is not offered");
      return;
    }
    const answer = await this.backend.request("session/setThoughtLevel", {
      sessionId,
      thoughtLevel: value,
      persistAsWorkspaceLastUsed: false,
    });
    if (answer.error) {
      this.#refused(id, "session/setThoughtLevel failed", answer);
      return;
    }
    if (this.closed) return;
    this.#adoptSettings(answer.result?.settings);
    this.#sayChange(THOUGHT_CHANGED);
    this.#result(id, { configOptions: this.#thoughtOption() ? [this.#thoughtOption()] : [] });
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
    const parts = Array.isArray(params?.prompt) ? params.prompt : [];
    const text = parts
      .filter((part) => part?.type === "text" && typeof part.text === "string")
      .map((part) => part.text)
      .join("\n");
    if (!text.trim()) {
      this.#error(id, -32602, "empty prompt");
      return;
    }
    if (!this.previewRecorded) {
      this.previewRecorded = true;
      this.onSession({
        id: this.zcodeSessionId,
        preview: text.replace(/\s+/g, " ").trim().slice(0, 140),
        updatedAt: new Date().toISOString(),
      });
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
      // What changed meanwhile was not told live: the subscription replays it.
      if (this.#hearModes(sub.result?.events)) this.#sayMode();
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

  async #cancel() {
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
    this.backend.touch();
    // A state notice carries no place in the stream.
    if (type !== "state.updated" && typeof params.seq === "number") this.lastSeq = params.seq;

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
        // Plan is told here and nowhere else: the host keeps the mode it had.
        if (typeof payload.planEnabled === "boolean") {
          this.execution = {
            mode: typeof payload.mode === "string" ? payload.mode : this.execution.mode,
            planEnabled: payload.planEnabled,
          };
          this.#sayMode();
        }
        if (
          typeof payload.contextUsed === "number" ||
          typeof payload.contextWindow === "number"
        ) {
          this.#emitUsage(payload);
        }
        return;
      case "state.updated":
        this.#onStateUpdated(params);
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
      this.interactions.set(dedupKey, { acpId, zcodeIds: [request.id], result: undefined });
    }
    this.pendingRequests.set(acpId, { request, kind, question: message, params, dedupKey });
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
    this.#notify("session/update", { sessionId: this.acpSessionId, update });
  }

  #result(id, result) {
    if (id === undefined) return;
    this.peer.send(JSON.stringify({ jsonrpc: "2.0", id, result }));
  }

  #error(id, code, message) {
    if (id === undefined) return;
    this.peer.send(JSON.stringify({ jsonrpc: "2.0", id, error: { code, message } }));
  }

  #notify(method, params) {
    if (this.closed) return;
    this.peer.send(JSON.stringify({ jsonrpc: "2.0", method, params }));
  }

  #request(id, method, params) {
    if (this.closed) return;
    this.peer.send(JSON.stringify({ jsonrpc: "2.0", id, method, params }));
  }

  disconnect() {
    this.closed = true;
    this.backend.unregisterConnection(this);
    if (this.zcodeSessionId) this.backend.dropSession(this.zcodeSessionId);
    if (this.activePrompt) {
      this.backend.notify("session/stop", { sessionId: this.zcodeSessionId });
      this.activePrompt = null;
    }
  }
}

// ---------------------------------------------------------------------------

/**
 * ZCode adapter.
 *
 * The workspace catalog comes from ZCode itself: `session/list` without a
 * workspace filter returns every persisted session together with its own
 * workspace path, which is exactly what the Agent Shell picker needs. The
 * bridge's own registry only adds the first-prompt preview that
 * `session/list` does not carry.
 *
 * A session is answered with what it can be set to — its modes, the models
 * of the user's registry and the thought level of the model in use — read
 * from the settings the host sends with it. The three ACP requests for
 * those become the host's own (session/setMode, session/setModel,
 * session/setThoughtLevel), and what the host tells of a change, made here
 * or in ZCode itself, is passed on.
 */
export function createZcodeAdapter({ log, stateDir }) {
  const config = {
    cwd: envStr("AGENT_SHELL_ZCODE_CWD", process.cwd()),
    mode: envStr("AGENT_SHELL_ZCODE_MODE", "build"),
    maxHosts: envInt("AGENT_SHELL_ZCODE_MAX_HOSTS", 2),
    idleMs: envInt("AGENT_SHELL_ZCODE_IDLE_MS", 600000),
    nodeBin: envStr("AGENT_SHELL_ZCODE_NODE", ""),
    zcodeBin: envStr("AGENT_SHELL_ZCODE_BIN", ""),
  };
  config.builtinConfig = resolveBuiltinProviderConfig(resolveZcodeBin(config));
  if (config.builtinConfig) {
    log("zcode builtin provider config: " + config.builtinConfig);
  }
  const registry = new WorkspaceRegistry(join(stateDir, "zcode-workspaces.json"), { log });
  const pool = new HostPool({
    maxHosts: config.maxHosts,
    log,
    createHost: (selection, { onExit }) =>
      new ZcodeBackend({ config, cwd: selection.cwd, onExit, log }),
  });

  const CATALOG_TTL_MS = 20000;
  const CATALOG_IDLE_MS = 120000;
  let catalogBackend = null;
  let catalogTimer = null;
  let catalogCache = null;

  function toIso(value) {
    if (value == null) return null;
    const date = typeof value === "number" ? new Date(value) : new Date(String(value));
    return Number.isNaN(date.getTime()) ? null : date.toISOString();
  }

  function scheduleCatalogIdle() {
    if (catalogTimer) clearTimeout(catalogTimer);
    catalogTimer = setTimeout(() => {
      catalogTimer = null;
      catalogBackend?.close("idle");
      catalogBackend = null;
    }, CATALOG_IDLE_MS);
    catalogTimer.unref?.();
  }

  /** Reads every persisted ZCode session through its own app-server. */
  async function fetchSessions() {
    if (catalogCache && Date.now() - catalogCache.at < CATALOG_TTL_MS) return catalogCache.rows;
    if (!catalogBackend || catalogBackend.closed) {
      const backend = new ZcodeBackend({
        config,
        cwd: resolve(config.cwd),
        log,
        onExit: () => {
          if (catalogBackend === backend) catalogBackend = null;
        },
      });
      catalogBackend = backend;
      backend.start();
    }
    const result = await catalogBackend.request("session/list", { limit: 200 }, 30000);
    scheduleCatalogIdle();
    if (result.error) throw new Error(result.error.message ?? "session/list failed");
    const rows = (result.result?.sessions ?? [])
      .map((session) => ({
        id: String(session.sessionId ?? session.id ?? ""),
        cwd: session.workspace?.workspacePath ?? null,
        name:
          typeof session.title === "string" && session.title.trim()
            ? session.title.trim()
            : null,
        preview: null,
        updatedAt: toIso(session.updatedAt),
      }))
      .filter((row) => row.id && row.cwd);
    catalogCache = { at: Date.now(), rows };
    return rows;
  }

  async function catalogEntries() {
    await registry.load();
    const rows = [...registry.entries()];
    try {
      rows.push(...(await fetchSessions()));
    } catch (error) {
      log(`zcode session/list failed: ${error}`);
    }
    // The same task can come from both sources; keep one row per (cwd, id) and
    // let the newer non-null fields win.
    const byKey = new Map();
    for (const row of rows) {
      const key = `${row.cwd}\u0000${row.id}`;
      const previous = byKey.get(key);
      if (!previous) {
        byKey.set(key, row);
        continue;
      }
      const merged = { ...previous };
      for (const [field, value] of Object.entries(row)) {
        if (value != null) merged[field] = value;
      }
      byKey.set(key, merged);
    }
    return [...byKey.values()];
  }

  return {
    id: "zcode",
    title: "ZCode",
    protocol: "acp",
    wsPath: "/zcode",
    available: true,

    async workspacesPayload() {
      const rows = await catalogEntries();
      return {
        agent: "zcode",
        defaultCwd: config.cwd,
        maxHosts: config.maxHosts,
        hosts: pool.list(),
        source: "zcode",
        workspaces: finalizeWorkspaces(groupSessionsByCwd(rows), {
          defaultCwd: isAbsolute(config.cwd) ? resolve(config.cwd) : null,
        }),
      };
    },

    async attach(peer) {
      const requested = peer.url.searchParams.get("cwd");
      const resumeSessionId = peer.url.searchParams.get("session") || null;
      const fallback = resolve(config.cwd);
      let cwd = fallback;
      if (requested) {
        const catalog = await this.workspacesPayload().catch(() => null);
        cwd = pickCatalogCwd(requested, catalog?.workspaces ?? [], fallback, {
          strict: true,
        });
      }
      if (cwd == null) {
        peer.close({ code: 1013, reason: "workspace is not in the ZCode catalog" });
        return;
      }
      if (peer.closed) return;
      const backend = pool.acquire(peer, { cwd });
      if (!backend) {
        peer.close({
          code: 1013,
          reason: `bridge is running ${config.maxHosts} ZCode backends; close another workspace`,
        });
        return;
      }
      const connection = new AcpConnection({
        config,
        backend,
        peer,
        resumeSessionId,
        onSession: (session) => registry.record(cwd, session),
      });
      backend.registerConnection(connection);
      peer.onText = (text) => {
        let message;
        try {
          message = JSON.parse(text);
        } catch {
          return;
        }
        connection.handle(message).catch((error) => {
          log("zcode frame failed: " + error);
        });
      };
      peer.onClose = () => {
        connection.disconnect();
        backend.detach(peer);
      };
      for (const text of peer.pending.splice(0)) peer.onText(text);
    },

    health() {
      return {
        available: true,
        cwd: config.cwd,
        mode: config.mode,
        maxHosts: config.maxHosts,
        hosts: pool.list(),
      };
    },

    async close() {
      pool.closeAll();
      if (catalogTimer) clearTimeout(catalogTimer);
      catalogBackend?.close("bridge stopped");
      catalogBackend = null;
      await registry.flush();
    },
  };
}

export { AcpConnection, ZcodeBackend };
