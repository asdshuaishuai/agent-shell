import { join } from "node:path";

import { createAuth, isLoopbackHost } from "./auth.mjs";
import { envFlag, envInt, envStr, homeDir } from "./env.mjs";
import { fileRoutes } from "./files.mjs";
import { createLogger } from "./log.mjs";
import { modelRoutes } from "./models.mjs";
import { BYE, CLOSE, HEALTH, HELLO, OPEN, REGISTER_PATH, TEXT, WELCOME, WORKSPACES } from "./protocol.mjs";
import { startServer } from "./server.mjs";

export const VERSION = "1.0.0";
export const DEFAULT_PORT = 8790;

const ASK_TIMEOUT_MS = 30000;
/** How long an agent's list of workspaces stands before it is asked for again. */
const CATALOG_STANDS_MS = 3000;

/**
 * One plugin process registered with this hub.
 *
 * The plugin keeps its own adapter and its own agent processes; the hub only
 * owns the port. Clients that connect to the agent's path are handed to the
 * plugin as virtual peers, and /workspaces + /health are asked for on demand.
 */
class HubLink {
  constructor(peer, { log, onAgent, onGone }) {
    this.peer = peer;
    this.log = log;
    this.onAgent = onAgent;
    this.onGone = onGone;
    this.agent = null;
    this.peers = new Map();
    this.pending = new Map();
    this.nextPeerId = 1;
    this.nextAskId = 1;
    this.gone = false;
    peer.onText = (text) => this.#onText(text);
    peer.onClose = () => this.#gone("link closed");
  }

  send(message) {
    this.peer.send(JSON.stringify(message));
  }

  #onText(text) {
    let message;
    try {
      message = JSON.parse(text);
    } catch {
      return;
    }
    switch (message.t) {
      case HELLO: {
        const agent = message.agent ?? {};
        if (!agent.id || !agent.wsPath) {
          this.send({ t: "error", message: "hello needs agent.id and agent.wsPath" });
          this.peer.close({ code: 1002, reason: "bad hello" });
          return;
        }
        this.agent = {
          id: String(agent.id),
          title: String(agent.title ?? agent.id),
          protocol: String(agent.protocol ?? "acp"),
          wsPath: String(agent.wsPath),
          available: agent.available !== false,
        };
        this.onAgent(this.agent, this);
        return;
      }
      case TEXT: {
        // This frame comes from the plugin and belongs to the client socket.
        // peer.onText is the inbound direction (client -> plugin), so writing
        // through it here would echo the answer straight back to the plugin.
        const peer = this.peers.get(message.peer);
        if (!peer) return;
        peer.send(message.text);
        return;
      }
      case CLOSE: {
        const peer = this.peers.get(message.peer);
        if (!peer) return;
        this.peers.delete(message.peer);
        peer.close({ code: message.code ?? 1000, reason: message.reason ?? "closed" });
        return;
      }
      case WORKSPACES:
      case HEALTH: {
        const ask = this.pending.get(message.id);
        if (!ask) return;
        this.pending.delete(message.id);
        clearTimeout(ask.timer);
        ask.resolve(message.body ?? message.info ?? null);
        return;
      }
      case BYE:
        this.#gone("bye");
        return;
      default:
        return;
    }
  }

  /** Hands a freshly connected client to the plugin. */
  open(peer) {
    const id = String(this.nextPeerId++);
    this.peers.set(id, peer);
    peer.onText = (text) => this.send({ t: TEXT, peer: id, text });
    peer.onClose = () => {
      if (!this.peers.delete(id)) return;
      this.send({ t: CLOSE, peer: id, code: 1000, reason: "client closed" });
    };
    const forwarded = new URL(peer.url.toString());
    forwarded.searchParams.delete("token");
    this.send({
      t: OPEN,
      peer: id,
      url: forwarded.pathname + forwarded.search,
    });
    // Frames the client sent before this peer was handed over.
    for (const text of peer.pending.splice(0)) peer.onText(text);
  }

  #ask(kind, timeoutMs = ASK_TIMEOUT_MS) {
    if (this.gone) return Promise.resolve(null);
    const id = String(this.nextAskId++);
    return new Promise((resolve) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        resolve(null);
      }, timeoutMs);
      this.pending.set(id, { resolve, timer });
      this.send({ t: kind, id });
    });
  }

  workspaces() {
    return this.#ask(WORKSPACES);
  }

  health() {
    return this.#ask(HEALTH, 5000);
  }

  clientCount() {
    return this.peers.size;
  }

  close(reason = "bridge stopped") {
    this.peer.close({ code: 1001, reason });
  }

  #gone(reason) {
    if (this.gone) return;
    this.gone = true;
    for (const [, ask] of this.pending) {
      clearTimeout(ask.timer);
      ask.resolve(null);
    }
    this.pending.clear();
    for (const [, peer] of this.peers) {
      try {
        peer.close({ code: 1011, reason: "agent plugin disconnected" });
      } catch {
        // already gone
      }
    }
    this.peers.clear();
    this.onGone(this, reason);
  }
}

/**
 * Starts the Agent Shell hub: one port, one path per agent.
 *
 *   WS  /<agent>            attach a client to that agent (also /acp?agent=)
 *   WS  /register           a plugin registers its agent with this hub
 *   GET /health             hub + every agent it serves
 *   GET /workspaces?agent=  workspace/task catalog of one agent
 *   GET /files?agent=&cwd=&path=   one folder of a workspace, read-only
 *   GET /file?agent=&cwd=&path=    one file of a workspace, read-only
 *
 * Agents come from two places: adapters created in this process, and plugins
 * that registered over /register because the port was already taken.
 */
export async function startHub(options = {}) {
  const debug = options.debug ?? envFlag("AGENT_SHELL_BRIDGE_DEBUG");
  const log = options.log ?? createLogger("agent-shell", debug);
  const host = options.host ?? envStr("AGENT_SHELL_BRIDGE_HOST", "127.0.0.1");
  const port = options.port ?? envInt("AGENT_SHELL_BRIDGE_PORT", DEFAULT_PORT);
  const stateDir =
    options.stateDir ??
    envStr("AGENT_SHELL_BRIDGE_STATE_DIR", join(homeDir() || process.cwd(), ".agent-shell"));

  const local = new Map();
  for (const factory of options.adapters ?? []) {
    try {
      const adapter = await factory({ log, debug, stateDir });
      if (adapter) local.set(adapter.id, adapter);
    } catch (error) {
      log("adapter failed: " + error);
    }
  }

  const links = new Set();
  const remote = new Map();
  const auth = createAuth({ stateDir, host, log });
  const secure = Boolean(envStr("AGENT_SHELL_TLS_CERT") && envStr("AGENT_SHELL_TLS_KEY"));

  /** `/health` never returns pids, binaries or workspace paths. */
  function publicHealth(info = {}) {
    const {
      hosts = [],
      cwd: _cwd,
      defaultCwd: _defaultCwd,
      agentDir: _agentDir,
      bin: _bin,
      command: _command,
      pid: _pid,
      ...rest
    } = info;
    return {
      ...rest,
      hosts: (hosts ?? []).map((host) => ({ peers: host.peers ?? 0, busy: host.busy === true })),
    };
  }

  function publicWorkspaces(body) {
    if (!body || typeof body !== "object") return body;
    const { agentDir: _agentDir, hosts = [], ...rest } = body;
    return {
      ...rest,
      hosts: (hosts ?? []).map((host) => ({
        peers: host.peers ?? 0,
        busy: host.busy === true,
      })),
    };
  }

  function agentIds() {
    return [...new Set([...local.keys(), ...remote.keys()])];
  }

  function findEntry(url) {
    const requested = url.searchParams.get("agent");
    const segment = url.pathname.replace(/^\/+/, "").replace(/\/+$/, "");
    const id = requested ?? segment;
    if (local.has(id)) return { id, adapter: local.get(id) };
    if (remote.has(id)) return { id, link: remote.get(id) };
    if (!requested && segment === "acp") {
      const acp = agentIds().filter((candidate) => {
        const adapter = local.get(candidate);
        if (adapter) return adapter.protocol === "acp";
        return remote.get(candidate)?.agent.protocol === "acp";
      });
      if (acp.length === 1) return findEntry(new URL("http://x/?agent=" + acp[0]));
    }
    return null;
  }

  let endpoint = (secure ? "wss://" : "ws://") + host + ":" + port;

  // The folders an agent's tasks run in, as far as the hub knows them. A
  // plugin that registered over /register is asked; what it said stands a
  // moment, so a folder opened in the browser does not ask again each time.
  const catalogs = new Map();

  async function rootsOf(entry) {
    const id = entry.adapter ? entry.adapter.id : entry.link.agent.id;
    const known = catalogs.get(id);
    if (known && Date.now() - known.at < CATALOG_STANDS_MS) return known.roots;
    let body = null;
    try {
      body = entry.adapter ? await entry.adapter.workspacesPayload() : await entry.link.workspaces();
    } catch {
      // Asked again next time; what was said before stands.
    }
    if (!body || typeof body !== "object") return known?.roots ?? null;
    const roots = [
      ...new Set(
        [body.defaultCwd, ...(body.workspaces ?? []).map((workspace) => workspace?.cwd)].filter(
          (cwd) => typeof cwd === "string" && cwd !== "",
        ),
      ),
    ];
    catalogs.set(id, { at: Date.now(), roots });
    return roots;
  }

  const files = fileRoutes({ rootsOf, log });

  // Where an agent's models are served from, as its plugin knows. A plugin
  // that registered over /register is not asked: nothing is defined for it.
  async function providersOf(entry) {
    if (!entry.adapter) return [];
    return (await entry.adapter.modelProviders?.()) ?? [];
  }

  const models = modelRoutes({ providersOf, log });

  async function handleHttp(url) {
    if (url.pathname === "/health") {
      const agents = {};
      let clients = 0;
      for (const [id, adapter] of local) {
        const info = adapter.health();
        agents[id] = {
          title: adapter.title,
          protocol: adapter.protocol,
          path: adapter.wsPath,
          ...publicHealth(info),
        };
        for (const hostStat of info.hosts ?? []) clients += hostStat.peers ?? 0;
      }
      for (const [id, link] of remote) {
        const info = (await link.health()) ?? {};
        agents[id] = {
          title: link.agent.title,
          protocol: link.agent.protocol,
          path: link.agent.wsPath,
          ...publicHealth(info),
        };
        for (const hostStat of (info.hosts ?? [])) clients += hostStat.peers ?? 0;
        clients += link.clientCount();
      }
      return {
        body: {
          ok: true,
          bridge: "agent-shell",
          version: VERSION,
          endpoint,
          authRequired: auth.enforce,
          agents,
          clients,
        },
      };
    }
    if (url.pathname === "/workspaces") {
      const entry = findEntry(url);
      if (!entry) {
        return {
          status: 404,
          body: { ok: false, error: "unknown agent; add ?agent=<id>", agents: agentIds() },
        };
      }
      if (entry.adapter) {
        return { body: publicWorkspaces(await entry.adapter.workspacesPayload()) };
      }
      const body = await entry.link.workspaces();
      if (!body) {
        return { status: 504, body: { ok: false, error: "agent plugin did not answer", agents: agentIds() } };
      }
      return { body: publicWorkspaces(body) };
    }
    if (url.pathname === "/files" || url.pathname === "/file") {
      const entry = findEntry(url);
      if (!entry) {
        return {
          status: 404,
          body: { ok: false, error: "unknown agent; add ?agent=<id>", agents: agentIds() },
        };
      }
      return files(url, entry);
    }
    if (url.pathname === "/models") {
      const entry = findEntry(url);
      if (!entry) {
        return {
          status: 404,
          body: { ok: false, error: "unknown agent; add ?agent=<id>", agents: agentIds() },
        };
      }
      return models(url, entry);
    }
    return null;
  }

  function handleUpgrade(url) {
    // HTTP catalogs are not WebSocket endpoints even when they carry ?agent=.
    const httpOnly = ["/health", "/workspaces", "/files", "/file", "/models"];
    if (httpOnly.includes(url.pathname)) {
      return { accept: false };
    }
    if (url.pathname === REGISTER_PATH) {
      return {
        accept: true,
        attach: (peer) => {
          const link = new HubLink(peer, {
            log,
            onAgent: (agent, self) => {
              if (local.has(agent.id) || remote.has(agent.id)) {
                self.send({ t: "error", message: "agent " + agent.id + " is already served here" });
                self.peer.close({ code: 1002, reason: "duplicate agent" });
                return;
              }
              remote.set(agent.id, self);
              self.send({ t: WELCOME, endpoint });
              log("registered " + agent.id + " (" + agent.title + ")");
            },
            onGone: (self, reason) => {
              links.delete(self);
              if (self.agent && remote.get(self.agent.id) === self) {
                remote.delete(self.agent.id);
                log("unregistered " + self.agent.id + ": " + reason);
              }
            },
          });
          links.add(link);
        },
      };
    }
    const entry = findEntry(url);
    if (!entry) return { accept: false };
    return {
      accept: true,
      attach: (peer) => {
        if (entry.link) {
          entry.link.open(peer);
          return;
        }
        Promise.resolve(entry.adapter.attach(peer)).catch((error) => {
          log("attach failed: " + error);
          peer.close({ code: 1011, reason: String(error) });
        });
      },
    };
  }

  let server;
  try {
    server = await startServer({
      host,
      port,
      debug,
      handleHttp,
      handleUpgrade,
      authorize: auth.check,
    });
  } catch (error) {
    for (const adapter of local.values()) await adapter.close?.();
    if (error?.code === "EADDRINUSE") {
      return {
        alreadyRunning: true,
        config: {
          host,
          port,
          stateDir,
          authRequired: auth.enforce,
          tokenFile: auth.tokenFile,
        },
        endpoint,
      };
    }
    return { error: String(error) };
  }

  endpoint = (server.secure ? "wss://" : "ws://") + host + ":" + server.port;
  if (auth.enforce) {
    log(
      "auth: token required; token file " +
        (auth.tokenFile ?? "(AGENT_SHELL_TOKEN)") +
        (isLoopbackHost(host) ? "" : "; bridge is bound beyond loopback"),
    );
  }
  log("listening on " + endpoint + " for " + (agentIds().join(", ") || "no agent yet"));

  return {
    config: {
      host,
      port: server.port,
      stateDir,
      authRequired: auth.enforce,
      tokenFile: auth.tokenFile,
    },
    endpoint,
    adapters: local,
    links,
    server,
    async close() {
      server.close();
      for (const link of [...links]) link.close();
      for (const adapter of local.values()) await adapter.close?.();
    },
  };
}
