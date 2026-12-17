import { execFile } from "node:child_process";
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { dirname, isAbsolute, join, resolve } from "node:path";
import { promisify } from "node:util";
import zlib from "node:zlib";

import { AcpHost, bindAcpPeer } from "../core/acp-host.mjs";
import { finalizeWorkspaces, groupSessionsByCwd, pickCatalogCwd } from "../core/catalog.mjs";
import { envInt, envStr, existingDir, firstExisting, homeDir } from "../core/env.mjs";

const execFileAsync = promisify(execFile);
const CATALOG_TTL_MS = 20000;
const MAX_SESSION_BYTES = 4 * 1024 * 1024;
const PREVIEW_CONCURRENCY = 4;

/**
 * dsh's ACP `session/list` only returns ids and cwds. The local session store
 * has the first user message, so read just enough of each small session file
 * to give the sidebar a real task title instead of a UUID.
 */
async function sessionPreviewIndex(ids) {
  const previews = new Map();
  const zstd = zlib.zstdDecompressSync;
  if (typeof zstd !== "function" || ids.size === 0) return previews;
  const root = join(homeDir() || "", ".dsh", "sessions");
  let cwdDirs = [];
  try {
    cwdDirs = readdirSync(root);
  } catch {
    return previews;
  }
  const queue = [];
  for (const cwdDir of cwdDirs) {
    let sessionDirs = [];
    try {
      sessionDirs = readdirSync(join(root, cwdDir));
    } catch {
      continue;
    }
    for (const sessionDir of sessionDirs) {
      const id = sessionDir.startsWith("session-")
        ? sessionDir.slice("session-".length)
        : sessionDir;
      if (!ids.has(id)) continue;
      queue.push({ id, file: join(root, cwdDir, sessionDir, "session.v4.jsonl.zstd") });
    }
  }
  // Decompress a handful at a time instead of blocking the hub event loop for
  // every session file.
  const workers = Array.from(
    { length: Math.min(PREVIEW_CONCURRENCY, queue.length) },
    async () => {
      while (queue.length > 0) {
        const { id, file } = queue.shift();
        try {
          if (statSync(file).size > MAX_SESSION_BYTES) continue;
          let text;
          try {
            const result = await execFileAsync("zstd", ["-dc", file], {
              maxBuffer: MAX_SESSION_BYTES,
            });
            text = result.stdout.toString("utf8");
          } catch {
            // Node's decoder stops after the first zstd frame; use it only as
            // a fallback when the CLI is unavailable.
            text = zstd(readFileSync(file)).toString("utf8");
          }
          let createdAt = null;
          let cwd = null;
          let preview = null;
          for (const line of text.split("\n").slice(0, 240)) {
            if (!line) continue;
            let record;
            try {
              record = JSON.parse(line);
            } catch {
              continue;
            }
            if (record?.type === "session") {
              createdAt = record.createdAt ?? createdAt;
              cwd = record.cwd ?? cwd;
            }
            if (!preview) preview = firstUserText(record);
          }
          previews.set(id, {
            cwd,
            createdAt: createdAt == null ? null : new Date(createdAt).toISOString(),
            preview: preview ? preview.replace(/\s+/g, " ").slice(0, 120) : null,
          });
        } catch {
          // A live session may be locked or halfway through a write.
        }
      }
    },
  );
  await Promise.all(workers);
  return previews;
}

function firstUserText(record) {
  const candidates = [];
  if (Array.isArray(record?.data?.inserted)) candidates.push(...record.data.inserted);
  if (record?.role === "user") candidates.push(record);
  for (const message of candidates) {
    if (message?.role !== "user" || !Array.isArray(message.content)) continue;
    for (const part of message.content) {
      if (part?.type === "text" && typeof part.text === "string" && part.text.trim()) {
        return part.text.trim();
      }
    }
  }
  return null;
}

function resolveDshBin(env) {
  if (env.AGENT_SHELL_DSH_BIN) return env.AGENT_SHELL_DSH_BIN;
  const home = homeDir();
  const found = firstExisting([
    // The plugin usually runs inside dsh itself, so the CLI sits next to node.
    join(dirname(process.execPath), "dsh"),
    home ? join(home, ".dsh", "bin", "dsh") : "",
    "/opt/homebrew/bin/dsh",
    "/usr/local/bin/dsh",
  ]);
  return found ?? "dsh";
}

/**
 * DeepSeek Harness serves ACP over stdio from its acp profile
 * ("dsh --profile acp"), so the adapter is a passthrough plus the workspace
 * catalog from session/list. dsh answers a resume with configOptions only and
 * has no session/load, which bindAcpPeer takes care of.
 *
 * Every connection gets its own dsh process: booting a profile is expensive
 * and one ACP client owns one process for life.
 */
export function createDshAdapter({ log }) {
  const env = process.env;
  const config = {
    dshBin: resolveDshBin(env),
    profile: envStr("AGENT_SHELL_DSH_PROFILE", "acp"),
    extraArgs: envStr("AGENT_SHELL_DSH_ARGS", "").split(" ").filter(Boolean),
    cwd: envStr("AGENT_SHELL_DSH_CWD", process.cwd()),
    maxHosts: envInt("AGENT_SHELL_DSH_MAX_HOSTS", 2),
    timeoutMs: envInt("AGENT_SHELL_DSH_TIMEOUT_MS", 60000),
  };
  const available = existsSync(config.dshBin) || config.dshBin === "dsh";
  const live = new Set();
  let cache = null;

  function startHost(cwd) {
    return new AcpHost({
      command: config.dshBin,
      args: ["--profile", config.profile, ...config.extraArgs],
      cwd,
      env: { AGENT_SHELL_BRIDGE_CHILD: "1" },
      label: "dsh",
      log,
      requestTimeoutMs: config.timeoutMs,
    });
  }

  /** session/list from a short-lived process: every session with its cwd. */
  async function listSessions() {
    if (cache && Date.now() - cache.at < CATALOG_TTL_MS) return cache.rows;
    const host = startHost(existingDir(config.cwd));
    try {
      const initialized = await host.request("initialize", {
        protocolVersion: 1,
        clientCapabilities: {},
      });
      if (initialized.error) throw new Error(initialized.error.message ?? "initialize failed");
      const listed = await host.request("session/list", {});
      if (listed.error) throw new Error(listed.error.message ?? "session/list failed");
      const rows = (listed.result?.sessions ?? [])
        .map((session) => ({
          id: String(session.sessionId ?? session.id ?? ""),
          cwd: session.cwd ?? null,
          name: null,
          preview: null,
          updatedAt: session.updatedAt ?? null,
        }))
        .filter((row) => row.id && row.cwd);
      const previews = await sessionPreviewIndex(new Set(rows.map((row) => row.id)));
      for (const row of rows) {
        const meta = previews.get(row.id);
        if (!meta) continue;
        if (meta.preview) {
          row.name = meta.preview.slice(0, 60);
          row.preview = meta.preview;
        }
        row.updatedAt = row.updatedAt ?? meta.createdAt;
      }
      for (const row of rows) {
        // Empty/new sessions have no first message; at least avoid a full UUID.
        row.name ??= "#" + row.id.slice(0, 8);
      }
      cache = { at: Date.now(), rows };
      return rows;
    } finally {
      host.close();
    }
  }

  /** dsh refuses to resume a session from another directory, so look it up. */
  async function sessionCwd(sessionId) {
    try {
      const rows = await listSessions();
      return rows.find((row) => row.id === sessionId)?.cwd ?? null;
    } catch (error) {
      log("dsh session lookup failed: " + error);
      return null;
    }
  }

  return {
    id: "dsh",
    title: "DeepSeek Harness",
    protocol: "acp",
    wsPath: "/dsh",
    available,

    async workspacesPayload() {
      let rows = [];
      try {
        rows = await listSessions();
      } catch (error) {
        log("dsh session/list failed: " + error);
      }
      return {
        agent: "dsh",
        defaultCwd: config.cwd,
        maxHosts: config.maxHosts,
        hosts: [...live].map((host) => ({ key: host.cwd, pid: host.pid, peers: 1, busy: false })),
        source: "dsh",
        workspaces: finalizeWorkspaces(groupSessionsByCwd(rows), {
          defaultCwd: isAbsolute(config.cwd) ? resolve(config.cwd) : null,
        }),
      };
    },

    async attach(peer) {
      if (live.size >= config.maxHosts) {
        peer.close({
          code: 1013,
          reason: "bridge is running " + config.maxHosts + " dsh processes; close another workspace",
        });
        return;
      }
      const requested = peer.url.searchParams.get("cwd");
      const fallback = resolve(config.cwd);
      let cwd = fallback;
      if (requested) {
        const catalog = await this.workspacesPayload().catch(() => null);
        cwd = pickCatalogCwd(requested, catalog?.workspaces ?? [], fallback, {
          strict: true,
        });
      }
      if (cwd == null) {
        peer.close({ code: 1013, reason: "workspace is not in the dsh catalog" });
        return;
      }
      const resumeSessionId = peer.url.searchParams.get("session") || null;
      if (resumeSessionId) {
        const known = await sessionCwd(resumeSessionId);
        if (known && known !== cwd) {
          log("dsh session " + resumeSessionId + " lives in " + known + ", not " + cwd);
          cwd = known;
        }
      }
      if (peer.closed) return;
      if (live.size >= config.maxHosts) {
        peer.close({
          code: 1013,
          reason: "bridge is running " + config.maxHosts + " dsh processes; close another workspace",
        });
        return;
      }
      const host = startHost(cwd);
      live.add(host);
      bindAcpPeer(peer, host, {
        cwd,
        resumeSessionId,
        resumeMethod: "session/resume",
        label: "dsh",
        onHostGone: (reason) => {
          live.delete(host);
          cache = null;
        },
        onSession: () => {
          cache = null;
        },
      });
    },

    health() {
      return {
        available,
        bin: config.dshBin,
        profile: config.profile,
        maxHosts: config.maxHosts,
        hosts: [...live].map((host) => ({ key: host.cwd, pid: host.pid, peers: 1, busy: false })),
      };
    },

    close() {
      for (const host of [...live]) host.close();
      live.clear();
    },
  };
}
