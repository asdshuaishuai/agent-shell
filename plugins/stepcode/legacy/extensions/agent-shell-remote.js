/**
 * Agent Shell Remote
 *
 * A StepCode extension that exposes the Step Agent SDK (`step --sdk-stdio`)
 * over a WebSocket so Agent Shell (or any SDK client) can connect remotely.
 *
 * Multi-workspace model:
 *   - `/workspaces` reads StepCode's persisted session headers and returns the
 *     workspace + task list without starting a single SDK host.
 *   - A WebSocket may select a workspace with `?cwd=<absolute path>` and a task
 *     with `?session=<id>`; the bridge spawns `step --sdk-stdio` in that cwd
 *     with `--resume <id>` when a task is selected.
 *   - Hosts are pooled per (cwd, session), at most STEP_AGENT_SHELL_MAX_HOSTS
 *     live at once (default 2). Idle hosts stay warm for a while; the least
 *     recently used idle host is evicted before a new one starts.
 *
 * Commands:
 *   /agent-shell            Show status and URL
 *   /agent-shell start      Start the bridge
 *   /agent-shell stop       Stop the bridge
 *   /agent-shell restart    Restart the bridge
 *
 * Environment:
 *   STEP_AGENT_SHELL_HOST        Bind address (default 127.0.0.1)
 *   STEP_AGENT_SHELL_PORT        Port (default 8798)
 *   STEP_AGENT_SHELL_AUTOSTART   Set to 0 to not start on session_start
 *   STEP_AGENT_SHELL_STEP_BIN    step executable (default: installed step CLI)
 *   STEP_AGENT_SHELL_AGENT_DIR   StepCode agent root (default ~/.stepcode/agent)
 *   STEP_AGENT_SHELL_MAX_HOSTS   Max live SDK hosts (default 2)
 *   STEP_AGENT_SHELL_IDLE_MS     Keep an idle host warm for this long (default 600000)
 *   STEP_AGENT_SHELL_DEBUG       Set to 1 for transport logs
 */

import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync } from "node:fs";
import { open, readdir, stat } from "node:fs/promises";
import http from "node:http";
import { basename, isAbsolute, join, resolve } from "node:path";

const WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
const MAX_FRAME = 8 * 1024 * 1024;
const SESSION_READ_BYTES = 96 * 1024;
const MAX_SESSIONS_PER_WORKSPACE = 20;

function resolveStepBin(env) {
  if (env.STEP_AGENT_SHELL_STEP_BIN) return env.STEP_AGENT_SHELL_STEP_BIN;
  const home = env.HOME || env.USERPROFILE || "";
  const installed = home ? join(home, ".stepcode", "bin", "step") : "";
  // StepCode desktop runs Electron: process.execPath is the app, not the CLI.
  if (installed && existsSync(installed) && !/[/\\]step(\.exe)?$/.test(process.execPath)) {
    return installed;
  }
  return process.execPath;
}

function resolveAgentDir(env) {
  if (env.STEP_AGENT_SHELL_AGENT_DIR) return env.STEP_AGENT_SHELL_AGENT_DIR;
  if (env.STEP_CODING_AGENT_DIR) return env.STEP_CODING_AGENT_DIR;
  const home = env.HOME || env.USERPROFILE || "";
  return home ? join(home, ".stepcode", "agent") : join(process.cwd(), ".stepcode", "agent");
}

function envConfig(ctx) {
  const env = process.env;
  const port = Number.parseInt(env.STEP_AGENT_SHELL_PORT || "8798", 10);
  const maxHosts = Number.parseInt(env.STEP_AGENT_SHELL_MAX_HOSTS || "2", 10);
  const idleMs = Number.parseInt(env.STEP_AGENT_SHELL_IDLE_MS || "600000", 10);
  return {
    host: env.STEP_AGENT_SHELL_HOST || "127.0.0.1",
    port: Number.isFinite(port) ? port : 8798,
    path: "/step",
    stepBin: resolveStepBin(env),
    cwd: env.STEP_AGENT_SHELL_CWD || ctx?.cwd || process.cwd(),
    agentDir: resolveAgentDir(env),
    maxHosts: Number.isFinite(maxHosts) && maxHosts > 0 ? maxHosts : 2,
    idleMs: Number.isFinite(idleMs) && idleMs >= 0 ? idleMs : 600000,
    debug: env.STEP_AGENT_SHELL_DEBUG === "1",
  };
}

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
  constructor(socket, { onText, onClose, debug, label }) {
    this.socket = socket;
    this.onText = onText;
    this.onClose = onClose;
    this.debug = debug;
    this.label = label;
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
      if (this.debug) {
        console.error(`[agent-shell] ws frame opcode=${opcode} len=${length} masked=${masked} buffered=${this.buffer.length}`);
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
        for (let i = 0; i < length; i += 1) {
          unmasked[i] = payload[i] ^ mask[i % 4];
        }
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
    if (this.debug) console.error(`[agent-shell] ws text ${text.length}: ${text.slice(0, 80)}`);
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
      // Already gone.
    }
    try {
      this.socket.end();
    } catch {
      // Already gone.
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
// Workspace discovery (no SDK host needed)

const sessionMetaCache = new Map();

async function readSessionMeta(file) {
  const info = await stat(file);
  const cached = sessionMetaCache.get(file);
  if (cached && cached.mtimeMs === info.mtimeMs && cached.size === info.size) {
    return cached.meta;
  }

  const length = Math.min(info.size, SESSION_READ_BYTES);
  const buffer = Buffer.alloc(length);
  if (length > 0) {
    const handle = await open(file, "r");
    try {
      await handle.read(buffer, 0, length, 0);
    } finally {
      await handle.close();
    }
  }

  const meta = {
    id: basename(file, ".jsonl"),
    cwd: null,
    name: null,
    preview: null,
    updatedAt: info.mtime.toISOString(),
  };
  for (const line of buffer.toString("utf8").split("\n")) {
    if (!line.trim()) continue;
    let entry;
    try {
      entry = JSON.parse(line);
    } catch {
      continue;
    }
    if (entry?.type === "session") {
      if (typeof entry.cwd === "string" && entry.cwd) meta.cwd = entry.cwd;
      if (typeof entry.id === "string" && entry.id) meta.id = entry.id;
    } else if (entry?.type === "session_info" && typeof entry.name === "string") {
      meta.name = entry.name;
    } else if (!meta.preview && entry?.type === "message" && entry.message?.role === "user") {
      const content = entry.message.content;
      const block = Array.isArray(content) ? content.find((item) => item?.type === "text") : null;
      const raw = typeof content === "string" ? content : block?.text;
      if (typeof raw === "string" && raw.trim()) {
        meta.preview = raw.replace(/\s+/g, " ").trim().slice(0, 140);
      }
    }
    if (meta.cwd && meta.name && meta.preview) break;
  }

  sessionMetaCache.set(file, { mtimeMs: info.mtimeMs, size: info.size, meta });
  return meta;
}

async function listWorkspaces(config) {
  const sessionsRoot = join(config.agentDir, "sessions");
  let directories = [];
  try {
    directories = await readdir(sessionsRoot, { withFileTypes: true });
  } catch {
    directories = [];
  }

  const byCwd = new Map();
  for (const directory of directories) {
    if (!directory.isDirectory()) continue;
    const dir = join(sessionsRoot, directory.name);
    let files = [];
    try {
      files = (await readdir(dir)).filter((file) => file.endsWith(".jsonl"));
    } catch {
      continue;
    }
    const metas = (
      await Promise.all(
        files.map(async (file) => {
          try {
            return await readSessionMeta(join(dir, file));
          } catch {
            return null;
          }
        }),
      )
    ).filter(Boolean);

    for (const meta of metas) {
      if (!meta.cwd || !isAbsolute(meta.cwd)) continue;
      let workspace = byCwd.get(meta.cwd);
      if (!workspace) {
        workspace = { cwd: meta.cwd, sessions: [] };
        byCwd.set(meta.cwd, workspace);
      }
      workspace.sessions.push({
        id: meta.id,
        name: meta.name,
        preview: meta.preview,
        updatedAt: meta.updatedAt,
      });
    }
  }

  const defaultCwd = isAbsolute(config.cwd) ? resolve(config.cwd) : null;
  if (defaultCwd && !byCwd.has(defaultCwd)) {
    byCwd.set(defaultCwd, { cwd: defaultCwd, sessions: [] });
  }

  return [...byCwd.values()]
    .map((workspace) => {
      workspace.sessions.sort((a, b) => Date.parse(b.updatedAt) - Date.parse(a.updatedAt));
      return {
        cwd: workspace.cwd,
        name: basename(workspace.cwd) || workspace.cwd,
        sessionCount: workspace.sessions.length,
        updatedAt: workspace.sessions[0]?.updatedAt ?? null,
        sessions: workspace.sessions.slice(0, MAX_SESSIONS_PER_WORKSPACE),
      };
    })
    .sort((a, b) => Date.parse(b.updatedAt || 0) - Date.parse(a.updatedAt || 0));
}

function findWorkspace(workspaces, wanted) {
  const target = resolve(wanted);
  return workspaces.find((workspace) => resolve(workspace.cwd) === target) ?? null;
}

// ---------------------------------------------------------------------------
// SDK host pool

class SdkHost {
  constructor({ config, cwd, session, onExit }) {
    this.config = config;
    this.cwd = cwd;
    this.session = session || null;
    this.onExit = onExit;
    this.child = null;
    this.peers = new Set();
    this.stdout = Buffer.alloc(0);
    this.busy = false;
    this.closed = false;
    this.lastUsed = Date.now();
    this.idleTimer = null;
  }

  get key() {
    return `${this.cwd}\u0000${this.session || ""}`;
  }

  get pid() {
    return this.child?.pid ?? null;
  }

  canAttach() {
    return !this.closed && this.peers.size === 0 && !this.busy;
  }

  start() {
    const args = ["--sdk-stdio"];
    if (this.session) args.push("--resume", this.session);
    try {
      this.child = spawn(this.config.stepBin, args, {
        cwd: this.cwd,
        env: { ...process.env, STEP_AGENT_SHELL_CHILD: "1" },
        stdio: ["pipe", "pipe", "pipe"],
      });
    } catch (error) {
      this.#log(`spawn failed: ${error}`);
      this.close("spawn failed");
      return;
    }
    this.#log(`host ${this.cwd}${this.session ? ` (${this.session})` : ""} -> ${this.config.stepBin} pid ${this.child.pid}`);

    this.child.stdout.on("data", (chunk) => this.#fromAgent(chunk));
    this.child.stderr.on("data", (chunk) => {
      if (!this.config.debug) return;
      for (const line of chunk.toString("utf8").split("\n")) {
        if (line.trim()) this.#log(`step: ${line.trim()}`);
      }
    });
    this.child.on("error", (error) => {
      this.#log(`step error: ${error}`);
      this.close("host error");
    });
    this.child.on("exit", (code) => {
      this.#log(`step exited: ${code}`);
      this.close("host exited", { notifyPeers: true });
    });
  }

  attach(peer) {
    if (this.idleTimer) {
      clearTimeout(this.idleTimer);
      this.idleTimer = null;
    }
    this.peers.add(peer);
    this.lastUsed = Date.now();
    peer.host = this;
  }

  detach(peer) {
    if (!this.peers.delete(peer)) return;
    this.lastUsed = Date.now();
    if (this.busy) {
      // Nobody is waiting for a query that has no client.
      this.close("client gone");
      return;
    }
    if (this.config.idleMs > 0 && this.peers.size === 0) {
      this.idleTimer = setTimeout(() => {
        if (this.peers.size === 0) this.close("idle");
      }, this.config.idleMs);
      this.idleTimer.unref?.();
    }
  }

  fromClient(peer, text) {
    this.lastUsed = Date.now();
    try {
      const frame = JSON.parse(text);
      if (frame?.kind === "request" && frame?.method === "query.start") {
        this.busy = true;
      } else if (
        frame?.kind === "event" &&
        frame?.method === "query.message" &&
        frame?.payload?.message?.type === "result"
      ) {
        this.busy = false;
      }
    } catch {
      // Forwarding is the parser's job; a bad frame is reported by the SDK.
    }

    const child = this.child;
    if (!child || this.closed) return;
    const body = Buffer.from(text, "utf8");
    if (body.length > MAX_FRAME) return;
    const header = Buffer.alloc(4);
    header.writeUInt32BE(body.length, 0);
    try {
      child.stdin.write(header);
      child.stdin.write(body);
    } catch {
      this.close("stdin closed");
    }
  }

  #fromAgent(chunk) {
    this.stdout = Buffer.concat([this.stdout, chunk]);
    while (this.stdout.length >= 4) {
      const length = this.stdout.readUInt32BE(0);
      if (length < 2 || length > MAX_FRAME) {
        this.#log(`invalid step frame: ${length}`);
        this.close("bad frame");
        return;
      }
      if (this.stdout.length < 4 + length) return;
      const body = this.stdout.subarray(4, 4 + length);
      this.stdout = this.stdout.subarray(4 + length);
      const text = body.toString("utf8");
      try {
        const frame = JSON.parse(text);
        if (
          frame?.kind === "event" &&
          frame?.method === "query.message" &&
          frame?.payload?.message?.type === "result"
        ) {
          this.busy = false;
        }
      } catch {
        // Not JSON? Forward it so the client can surface the problem.
      }
      for (const peer of this.peers) peer.send(text);
    }
  }

  stats() {
    return {
      cwd: this.cwd,
      session: this.session,
      pid: this.pid,
      peers: this.peers.size,
      busy: this.busy,
      idleMs: Date.now() - this.lastUsed,
    };
  }

  close(reason, { notifyPeers = false } = {}) {
    if (this.closed) return;
    this.closed = true;
    if (this.idleTimer) {
      clearTimeout(this.idleTimer);
      this.idleTimer = null;
    }
    const child = this.child;
    if (child) {
      try {
        child.stdin.end();
      } catch {
        // Already closed.
      }
      const pid = child.pid;
      setTimeout(() => {
        if (pid == null) return;
        try {
          process.kill(pid, "SIGKILL");
        } catch {
          // Already gone.
        }
      }, 300).unref?.();
    }
    const peers = [...this.peers];
    this.peers.clear();
    if (notifyPeers) {
      for (const peer of peers) peer.close({ code: 1011, reason });
    }
    this.onExit(this);
  }

  #log(message) {
    if (this.config.debug) process.stderr.write(`[agent-shell] ${message}\n`);
  }
}

class HostPool {
  constructor(config) {
    this.config = config;
    this.hosts = new Set();
  }

  list() {
    return [...this.hosts].map((host) => host.stats());
  }

  acquire(peer, { cwd, session }) {
    for (const host of this.hosts) {
      if (host.cwd === cwd && (host.session || null) === (session || null) && host.canAttach()) {
        host.attach(peer);
        return host;
      }
    }

    if (this.hosts.size >= this.config.maxHosts) {
      const idle = [...this.hosts]
        .filter((host) => host.peers.size === 0)
        .sort((a, b) => a.lastUsed - b.lastUsed)[0];
      if (!idle) return null;
      idle.close("evicted");
    }

    const host = new SdkHost({
      config: this.config,
      cwd,
      session,
      onExit: (gone) => this.hosts.delete(gone),
    });
    this.hosts.add(host);
    host.start();
    if (host.closed) return null;
    host.attach(peer);
    return host;
  }

  closeAll() {
    for (const host of [...this.hosts]) host.close("bridge stopped");
    this.hosts.clear();
  }
}

// ---------------------------------------------------------------------------
// HTTP + WebSocket bridge

export default function agentShellRemote(pi) {
  let server = null;
  let serverConfig = null;
  let pool = null;

  function stopBridge() {
    pool?.closeAll();
    pool = null;
    if (server) {
      try {
        if (typeof server.stop === "function") {
          server.stop(true);
        } else {
          server.close();
          server.closeAllConnections?.();
        }
      } catch {
        // Already closed.
      }
      server = null;
    }
    serverConfig = null;
  }

  function serverPort() {
    if (!server) return null;
    if (typeof server.port === "number") return server.port;
    return server.address?.()?.port ?? null;
  }

  async function workspacesPayload(config) {
    const workspaces = await listWorkspaces(config).catch(() => []);
    return {
      agentDir: config.agentDir,
      defaultCwd: config.cwd,
      maxHosts: config.maxHosts,
      hosts: pool?.list() ?? [],
      workspaces,
    };
  }

  async function selectWorkspace(config, url) {
    const rawCwd = url.searchParams.get("cwd");
    const session = url.searchParams.get("session") || null;
    const workspaces = await listWorkspaces(config).catch(() => []);
    let cwd;
    if (rawCwd) {
      if (!isAbsolute(rawCwd)) return null;
      const match = findWorkspace(workspaces, rawCwd);
      if (!match) return null;
      cwd = match.cwd;
    } else {
      cwd = config.cwd;
    }
    return { cwd, session };
  }

  function rejectPeer(peer, reason) {
    peer.close({ code: 1013, reason });
  }

  function attachPeer(peer, config) {
    selectWorkspace(config, peer.url)
      .then((selection) => {
        if (peer.closed) return;
        if (!selection) {
          rejectPeer(peer, "unknown workspace");
          return;
        }
        const host = pool.acquire(peer, selection);
        if (!host) {
          rejectPeer(peer, `bridge is running ${config.maxHosts} hosts; close another workspace`);
          return;
        }
        // The client may have written initialize before workspace discovery
        // finished; replay those frames now that the host is attached.
        for (const text of peer.pending?.splice(0) ?? []) {
          host.fromClient(peer, text);
        }
      })
      .catch((error) => {
        peer.close({ code: 1011, reason: String(error) });
      });
  }

  function startBunBridge(config, ctx) {
    const bunServer = Bun.serve({
      hostname: config.host,
      port: config.port,
      async fetch(request, bun) {
        const url = new URL(request.url);
        if (url.pathname === "/health") {
          return Response.json({
            ok: true,
            agent: "step",
            clients: pool?.list().reduce((sum, host) => sum + host.peers, 0) ?? 0,
            hosts: pool?.list() ?? [],
            endpoint: `ws://${config.host}:${bunServer.port}${config.path}`,
          });
        }
        if (url.pathname === "/workspaces") {
          return Response.json(await workspacesPayload(config));
        }
        if (url.pathname !== config.path) {
          return new Response("Not found", { status: 404 });
        }
        if (bun.upgrade(request, { data: { url } })) return;
        return new Response("WebSocket upgrade required", { status: 426 });
      },
      websocket: {
        open(ws) {
          const peer = {
            label: "ws",
            url: ws.data?.url ?? new URL(`ws://${config.host}`),
            closed: false,
            host: null,
            pending: [],
            send: (text) => {
              try {
                ws.send(text);
              } catch {
                // Socket is closing.
              }
            },
            close: ({ code, reason } = {}) => {
              if (peer.closed) return;
              peer.closed = true;
              try {
                ws.close(code ?? 1000, reason ?? "closed");
              } catch {
                // Already closed.
              }
              peer.host?.detach(peer);
            },
          };
          ws.data = { ...(ws.data ?? {}), peer };
          attachPeer(peer, config);
        },
        message(ws, message) {
          const peer = ws.data?.peer;
          const text = typeof message === "string" ? message : new TextDecoder().decode(message);
          if (!peer) return;
          if (peer.host) peer.host.fromClient(peer, text);
          else peer.pending.push(text);
        },
        close(ws) {
          const peer = ws.data?.peer;
          peer?.close({ code: 1000, reason: "client closed" });
        },
      },
    });
    server = bunServer;
    serverConfig = config;
    const url = `ws://${config.host}:${bunServer.port}${config.path}`;
    ctx?.ui?.notify?.(`Agent Shell remote: ${url}`, "info");
    if (config.host !== "127.0.0.1" && config.host !== "localhost") {
      ctx?.ui?.notify?.("Agent Shell bridge has no auth; use it on a trusted LAN only.", "warning");
    }
  }

  async function startBridge(ctx) {
    if (server) return;
    const config = envConfig(ctx);
    pool = new HostPool(config);
    if (typeof Bun !== "undefined") {
      startBunBridge(config, ctx);
      return;
    }

    const httpServer = http.createServer(async (request, response) => {
      const url = new URL(request.url || "/", `http://${request.headers.host || "localhost"}`);
      if (url.pathname === "/health") {
        response.writeHead(200, { "content-type": "application/json" });
        response.end(
          JSON.stringify({
            ok: true,
            agent: "step",
            clients: pool?.list().reduce((sum, host) => sum + host.peers, 0) ?? 0,
            hosts: pool?.list() ?? [],
            endpoint: `ws://${config.host}:${httpServer.address()?.port}${config.path}`,
          }),
        );
        return;
      }
      if (url.pathname === "/workspaces") {
        response.writeHead(200, { "content-type": "application/json" });
        response.end(JSON.stringify(await workspacesPayload(config)));
        return;
      }
      response.writeHead(404);
      response.end();
    });

    httpServer.on("upgrade", (request, socket) => {
      const url = new URL(request.url || "/", `http://${request.headers.host || "localhost"}`);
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

      let bridge;
      const peer = new WsPeer(socket, {
        label: `:${socket.remotePort}`,
        debug: config.debug,
        onText: (text) => {
          if (!bridge) return;
          if (bridge.host) bridge.host.fromClient(bridge, text);
          else bridge.pending.push(text);
        },
        onClose: () => bridge?.host?.detach(bridge),
      });
      bridge = {
        url,
        closed: false,
        host: null,
        pending: [],
        send: (text) => peer.send(text),
        close: ({ code, reason } = {}) => {
          if (bridge.closed) return;
          bridge.closed = true;
          peer.close({ code, reason });
          bridge.host?.detach(bridge);
        },
      };
      attachPeer(bridge, config);
    });

    await new Promise((resolvePromise, reject) => {
      httpServer.once("error", reject);
      httpServer.listen(config.port, config.host, resolvePromise);
    });
    server = httpServer;
    serverConfig = config;
    const port = httpServer.address()?.port;
    const url = `ws://${config.host}:${port}${config.path}`;
    ctx?.ui?.notify?.(`Agent Shell remote: ${url}`, "info");
    if (config.host !== "127.0.0.1" && config.host !== "localhost") {
      ctx?.ui?.notify?.("Agent Shell bridge has no auth; use it on a trusted LAN only.", "warning");
    }
  }

  pi.on("session_start", async (_event, ctx) => {
    // The SDK host is itself a step process with this extension installed.
    // Never start a second bridge from it (that would recurse on the port).
    if (process.argv.includes("--sdk-stdio")) return;
    if (process.env.STEP_AGENT_SHELL_CHILD === "1") return;
    if (process.env.STEP_AGENT_SHELL_AUTOSTART === "0") return;
    try {
      await startBridge(ctx);
    } catch (error) {
      ctx?.ui?.notify?.(`Agent Shell bridge failed: ${error}`, "error");
    }
  });

  pi.on("session_shutdown", async () => {
    stopBridge();
  });

  pi.registerCommand("agent-shell", {
    description: "Show or control the Agent Shell remote bridge",
    handler: async (args, ctx) => {
      const action = (args || "").trim().toLowerCase();
      if (action === "stop") {
        stopBridge();
        ctx.ui.notify("Agent Shell bridge stopped.", "info");
        return;
      }
      if (action === "restart") {
        stopBridge();
        try {
          await startBridge(ctx);
        } catch (error) {
          ctx.ui.notify(`Agent Shell bridge failed: ${error}`, "error");
        }
        return;
      }
      if (action === "start") {
        try {
          await startBridge(ctx);
        } catch (error) {
          ctx.ui.notify(`Agent Shell bridge failed: ${error}`, "error");
        }
        return;
      }
      if (!server || !serverConfig) {
        ctx.ui.notify("Agent Shell bridge is stopped. Use /agent-shell start.", "info");
        return;
      }
      const port = serverPort();
      const hosts = pool?.hosts.size ?? 0;
      ctx.ui.notify(
        `Agent Shell remote: ws://${serverConfig.host}:${port}${serverConfig.path} · ${hosts}/${serverConfig.maxHosts} host(s)`,
        "info",
      );
    },
  });
}
