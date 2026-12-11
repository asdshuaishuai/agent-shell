import { existsSync } from "node:fs";
import { isAbsolute, join, resolve } from "node:path";

import { AcpHost, bindAcpPeer } from "../core/acp-host.mjs";
import { finalizeWorkspaces, groupSessionsByCwd, pickCatalogCwd } from "../core/catalog.mjs";
import { envInt, envStr, existingDir, firstExisting, homeDir } from "../core/env.mjs";

const CATALOG_TTL_MS = 20000;
const CATALOG_TIMEOUT_MS = 20000;

function resolveMcodeBin(env) {
  if (env.AGENT_SHELL_MCODE_BIN) return env.AGENT_SHELL_MCODE_BIN;
  const home = homeDir();
  const found = firstExisting([
    home ? join(home, ".minimax-code", "bin", "mcode") : "",
    home ? join(home, ".local", "bin", "mcode") : "",
    "/opt/homebrew/bin/mcode",
    "/usr/local/bin/mcode",
  ]);
  return found ?? "mcode";
}

/**
 * MiniMax Code speaks ACP over stdio already, so the adapter is a passthrough:
 * JSON-RPC in, JSON-RPC out, plus the workspace catalog from session/list.
 * Every connection gets its own "mcode acp" process.
 */
export function createMcodeAdapter({ log }) {
  const env = process.env;
  const config = {
    mcodeBin: resolveMcodeBin(env),
    profile: envStr("AGENT_SHELL_MCODE_PROFILE", ""),
    cwd: envStr("AGENT_SHELL_MCODE_CWD", process.cwd()),
    maxHosts: envInt("AGENT_SHELL_MCODE_MAX_HOSTS", 4),
  };
  const available = existsSync(config.mcodeBin) || config.mcodeBin === "mcode";
  const live = new Set();
  let cache = null;

  function startHost(cwd) {
    const args = ["acp"];
    if (config.profile) args.push("--profile", config.profile);
    return new AcpHost({
      command: config.mcodeBin,
      args,
      cwd,
      env: { AGENT_SHELL_BRIDGE_CHILD: "1" },
      label: "mcode",
      log,
    });
  }

  /** session/list from a short-lived process: every session with its cwd. */
  async function listSessions() {
    if (cache && Date.now() - cache.at < CATALOG_TTL_MS) return cache.rows;
    const host = startHost(existingDir(config.cwd));
    try {
      const initialized = await host.request(
        "initialize",
        { protocolVersion: 1, clientCapabilities: {} },
        CATALOG_TIMEOUT_MS,
      );
      if (initialized.error) throw new Error(initialized.error.message ?? "initialize failed");
      const listed = await host.request("session/list", {}, CATALOG_TIMEOUT_MS);
      if (listed.error) throw new Error(listed.error.message ?? "session/list failed");
      const rows = (listed.result?.sessions ?? [])
        .map((session) => ({
          id: String(session.sessionId ?? session.id ?? ""),
          cwd: session.cwd ?? null,
          name:
            typeof session.title === "string" && session.title.trim()
              ? session.title.trim()
              : null,
          preview: null,
          updatedAt: session.updatedAt ?? null,
        }))
        .filter((row) => row.id && row.cwd);
      cache = { at: Date.now(), rows };
      return rows;
    } finally {
      host.close();
    }
  }

  return {
    id: "mcode",
    title: "MiniMax Code",
    protocol: "acp",
    wsPath: "/mcode",
    available,

    async workspacesPayload() {
      let rows = [];
      try {
        rows = await listSessions();
      } catch (error) {
        log("mcode session/list failed: " + error);
      }
      return {
        agent: "mcode",
        defaultCwd: config.cwd,
        maxHosts: config.maxHosts,
        hosts: [...live].map((host) => ({ key: host.cwd, pid: host.pid, peers: 1, busy: false })),
        source: "mcode",
        workspaces: finalizeWorkspaces(groupSessionsByCwd(rows), {
          defaultCwd: isAbsolute(config.cwd) ? resolve(config.cwd) : null,
        }),
      };
    },

    async attach(peer) {
      if (live.size >= config.maxHosts) {
        peer.close({
          code: 1013,
          reason:
            "bridge is running " + config.maxHosts + " mcode processes; close another workspace",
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
        peer.close({ code: 1013, reason: "workspace is not in the mcode catalog" });
        return;
      }
      if (peer.closed) return;
      if (live.size >= config.maxHosts) {
        peer.close({
          code: 1013,
          reason:
            "bridge is running " + config.maxHosts + " mcode processes; close another workspace",
        });
        return;
      }
      const host = startHost(cwd);
      live.add(host);
      bindAcpPeer(peer, host, {
        cwd,
        resumeSessionId: peer.url.searchParams.get("session") || null,
        resumeMethod: "session/load",
        label: "mcode",
        onHostGone: () => live.delete(host),
      });
    },

    health() {
      return {
        available,
        bin: config.mcodeBin,
        profile: config.profile || "default",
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
