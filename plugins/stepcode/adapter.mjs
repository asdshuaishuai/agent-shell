import { spawn } from "node:child_process";
import { existsSync } from "node:fs";
import { open, readdir, stat } from "node:fs/promises";
import { basename, isAbsolute, join, resolve } from "node:path";

import { finalizeWorkspaces, groupSessionsByCwd } from "../core/catalog.mjs";
import { agentEnv, envInt, envStr, homeDir } from "../core/env.mjs";
import { Host, HostPool } from "../core/pool.mjs";

const MAX_FRAME = 8 * 1024 * 1024;
const SESSION_READ_BYTES = 96 * 1024;

function resolveStepBin(env) {
  if (env.AGENT_SHELL_STEP_BIN) return env.AGENT_SHELL_STEP_BIN;
  if (env.STEP_AGENT_SHELL_STEP_BIN) return env.STEP_AGENT_SHELL_STEP_BIN;
  const home = homeDir();
  const installed = home ? join(home, ".stepcode", "bin", "step") : "";
  // StepCode desktop runs Electron: process.execPath is the app, not the CLI.
  if (installed && existsSync(installed) && !/[/\\]step(\.exe)?$/.test(process.execPath)) {
    return installed;
  }
  return process.execPath;
}

function resolveAgentDir(env) {
  if (env.AGENT_SHELL_STEP_AGENT_DIR) return env.AGENT_SHELL_STEP_AGENT_DIR;
  if (env.STEP_AGENT_SHELL_AGENT_DIR) return env.STEP_AGENT_SHELL_AGENT_DIR;
  if (env.STEP_CODING_AGENT_DIR) return env.STEP_CODING_AGENT_DIR;
  const home = homeDir();
  return home ? join(home, ".stepcode", "agent") : join(process.cwd(), ".stepcode", "agent");
}

// ---------------------------------------------------------------------------
// Workspace catalog, read from StepCode's persisted session headers.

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

  const rows = [];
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
      rows.push({
        id: meta.id,
        cwd: meta.cwd,
        name: meta.name,
        preview: meta.preview,
        updatedAt: meta.updatedAt,
      });
    }
  }

  const defaultCwd = isAbsolute(config.cwd) ? resolve(config.cwd) : null;
  return finalizeWorkspaces(groupSessionsByCwd(rows), { defaultCwd });
}

// ---------------------------------------------------------------------------
// Step Agent SDK host: length-prefixed JSON frames, forwarded verbatim.

class StepHost extends Host {
  constructor({ config, cwd, session, onExit, log }) {
    super({ key: `${cwd}\u0000${session || ""}`, idleMs: config.idleMs, onExit, log });
    this.config = config;
    this.cwd = cwd;
    this.session = session || null;
    this.child = null;
    this.stdout = Buffer.alloc(0);
  }

  get pid() {
    return this.child?.pid ?? null;
  }

  canAttach() {
    return !this.closed && this.peers.size === 0 && !this.busy;
  }

  isIdle() {
    return this.peers.size === 0 && !this.busy;
  }

  start() {
    const args = ["--sdk-stdio"];
    if (this.config.model) args.push("--model", this.config.model);
    if (this.session) args.push("--resume", this.session);
    try {
      this.child = spawn(this.config.stepBin, args, {
        cwd: this.cwd,
        env: agentEnv({ AGENT_SHELL_BRIDGE_CHILD: "1", STEP_AGENT_SHELL_CHILD: "1" }),
        stdio: ["pipe", "pipe", "pipe"],
      });
    } catch (error) {
      this.log(`spawn failed: ${error}`);
      this.close("spawn failed");
      return;
    }
    this.log(`host ${this.cwd}${this.session ? ` (${this.session})` : ""} -> ${this.config.stepBin} pid ${this.child.pid}`);

    this.child.stdout.on("data", (chunk) => this.#fromAgent(chunk));
    this.child.stderr.on("data", (chunk) => {
      for (const line of chunk.toString("utf8").split("\n")) {
        if (line.trim()) this.log(`step: ${line.trim()}`);
      }
    });
    this.child.on("error", (error) => {
      this.log(`step error: ${error}`);
      this.close("host error", { notifyPeers: true });
    });
    this.child.on("exit", (code) => {
      this.log(`step exited: ${code}`);
      this.close("host exited", { notifyPeers: true });
    });
  }

  fromClient(peer, text) {
    this.lastUsed = Date.now();
    try {
      const frame = JSON.parse(text);
      if (frame?.kind === "request" && frame?.method === "query.start") {
        this.busy = true;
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
        this.log(`invalid step frame: ${length}`);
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

  close(reason, options) {
    if (this.closed) return;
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
    super.close(reason, options);
  }
}

// ---------------------------------------------------------------------------

export function createStepAdapter({ log }) {
  const env = process.env;
  const config = {
    stepBin: resolveStepBin(env),
    agentDir: resolveAgentDir(env),
    cwd: envStr("AGENT_SHELL_STEP_CWD", envStr("STEP_AGENT_SHELL_CWD", process.cwd())),
    maxHosts: envInt("AGENT_SHELL_STEP_MAX_HOSTS", envInt("STEP_AGENT_SHELL_MAX_HOSTS", 2)),
    idleMs: envInt("AGENT_SHELL_STEP_IDLE_MS", envInt("STEP_AGENT_SHELL_IDLE_MS", 600000)),
    model: envStr("AGENT_SHELL_STEP_MODEL", envStr("STEP_MODEL", "")),
  };
  const available = existsSync(config.stepBin);
  const pool = new HostPool({
    maxHosts: config.maxHosts,
    log,
    createHost: (selection, { onExit }) =>
      new StepHost({ config, cwd: selection.cwd, session: selection.session, onExit, log }),
  });

  async function select(url) {
    const rawCwd = url.searchParams.get("cwd");
    const rawSession = url.searchParams.get("session");
    // Session ids reach `step --resume`; keep them to a conservative charset so
    // a crafted value cannot be parsed as another CLI flag.
    const session =
      rawSession && /^[A-Za-z0-9._:-]{1,200}$/.test(rawSession) ? rawSession : null;
    if (!rawCwd) return { cwd: config.cwd, session };
    if (!isAbsolute(rawCwd)) return null;
    const workspaces = await listWorkspaces(config).catch(() => []);
    const match = workspaces.find((workspace) => resolve(workspace.cwd) === resolve(rawCwd));
    return match ? { cwd: match.cwd, session } : null;
  }

  return {
    id: "step",
    title: "StepCode",
    protocol: "step-agent-sdk",
    wsPath: "/step",
    available,

    async workspacesPayload() {
      return {
        agent: "step",
        agentDir: config.agentDir,
        defaultCwd: config.cwd,
        maxHosts: config.maxHosts,
        hosts: pool.list(),
        workspaces: await listWorkspaces(config).catch(() => []),
      };
    },

    async attach(peer) {
      const selection = await select(peer.url);
      if (peer.closed) return;
      if (!selection) {
        peer.close({ code: 1013, reason: "unknown workspace" });
        return;
      }
      const host = pool.acquire(peer, selection);
      if (!host) {
        peer.close({
          code: 1013,
          reason: `bridge is running ${config.maxHosts} hosts; close another workspace`,
        });
        return;
      }
      peer.onText = (text) => host.fromClient(peer, text);
      peer.onClose = () => host.detach(peer);
      // The client may have written initialize before workspace discovery
      // finished; replay those frames now that the host is attached.
      for (const text of peer.pending.splice(0)) host.fromClient(peer, text);
    },

    health() {
      return {
        available,
        agentDir: config.agentDir,
        maxHosts: config.maxHosts,
        hosts: pool.list(),
      };
    },

    close() {
      pool.closeAll();
    },
  };
}
