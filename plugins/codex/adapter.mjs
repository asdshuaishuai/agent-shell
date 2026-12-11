import { isAbsolute, join, resolve } from "node:path";

import { AcpHost, bindAcpPeer } from "../core/acp-host.mjs";
import {
  WorkspaceRegistry,
  finalizeWorkspaces,
  groupSessionsByCwd,
  pickCatalogCwd,
} from "../core/catalog.mjs";
import { envInt, envStr, homeDir } from "../core/env.mjs";
import { codexFirstUserText, readHead, recentJsonlFiles } from "../core/scan.mjs";

const CATALOG_TTL_MS = 60000;
const CATALOG_LIMIT = 300;

function resolveCommand(env) {
  const bin = env.AGENT_SHELL_CODEX_ACP_BIN;
  if (bin) return { command: bin, args: [] };
  return {
    command: "npx",
    args: ["-y", "@agentclientprotocol/codex-acp@2.13.0"],
  };
}

/**
 * Codex ACP adapter.
 *
 * Codex exposes an app-server, but the Agent Client Protocol shim
 * (`codex-acp`) already turns it into ACP. The catalog comes from Codex rollout
 * files under `~/.codex/sessions`, whose first line is `session_meta` with the
 * workspace cwd and session id.
 */
export function createCodexAdapter({ log, stateDir }) {
  const env = process.env;
  const config = {
    ...resolveCommand(env),
    cwd: envStr("AGENT_SHELL_CODEX_CWD", process.cwd()),
    maxHosts: envInt("AGENT_SHELL_CODEX_MAX_HOSTS", 4),
  };
  const registry = new WorkspaceRegistry(join(stateDir, "codex-workspaces.json"), { log });
  const live = new Set();
  let cache = null;

  async function scanSessions() {
    if (cache && Date.now() - cache.at < CATALOG_TTL_MS) return cache.rows;
    const home = homeDir();
    if (!home) return [];
    const root = join(home, ".codex", "sessions");
    const files = await recentJsonlFiles(root, { limit: CATALOG_LIMIT, depth: 4 });
    const rows = [];
    for (const file of files) {
      const head = await readHead(file.path, 48 * 1024);
      const firstLine = head.split("\n", 1)[0];
      let meta;
      try {
        meta = JSON.parse(firstLine);
      } catch {
        continue;
      }
      if (meta?.type !== "session_meta" || !meta?.payload?.cwd) continue;
      rows.push({
        id: meta.payload.id ?? meta.payload.session_id,
        cwd: meta.payload.cwd,
        name: codexFirstUserText(head),
        updatedAt: meta.payload.timestamp ?? new Date(file.mtimeMs).toISOString(),
      });
    }
    cache = { at: Date.now(), rows };
    return rows;
  }

  async function catalogEntries() {
    await registry.load();
    const rows = [...registry.entries()];
    try {
      rows.push(...(await scanSessions()));
    } catch (error) {
      log("codex catalog failed: " + error);
    }
    const byKey = new Map();
    for (const row of rows) {
      if (!row?.cwd || !row?.id) continue;
      byKey.set(`${row.cwd}\u0000${row.id}`, row);
    }
    return [...byKey.values()];
  }

  function startHost(cwd) {
    return new AcpHost({
      command: config.command,
      args: config.args,
      cwd,
      env: { AGENT_SHELL_BRIDGE_CHILD: "1" },
      label: "codex",
      log,
    });
  }

  return {
    id: "codex",
    title: "Codex",
    protocol: "acp",
    wsPath: "/codex",
    available: true,

    async workspacesPayload() {
      return {
        agent: "codex",
        defaultCwd: config.cwd,
        maxHosts: config.maxHosts,
        hosts: [...live].map((host) => ({ key: host.cwd, pid: host.pid, peers: 1, busy: false })),
        source: "codex",
        workspaces: finalizeWorkspaces(groupSessionsByCwd(await catalogEntries()), {
          defaultCwd: isAbsolute(config.cwd) ? resolve(config.cwd) : null,
        }),
      };
    },

    async attach(peer) {
      if (live.size >= config.maxHosts) {
        peer.close({
          code: 1013,
          reason:
            "bridge is running " + config.maxHosts + " Codex processes; close another workspace",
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
        peer.close({ code: 1013, reason: "workspace is not in the Codex catalog" });
        return;
      }
      if (peer.closed) return;
      if (live.size >= config.maxHosts) {
        peer.close({
          code: 1013,
          reason:
            "bridge is running " + config.maxHosts + " Codex processes; close another workspace",
        });
        return;
      }
      const host = startHost(cwd);
      live.add(host);
      bindAcpPeer(peer, host, {
        cwd,
        resumeSessionId: peer.url.searchParams.get("session") || null,
        resumeMethod: "session/load",
        label: "codex",
        onHostGone: () => live.delete(host),
        onSession: (id) =>
          registry.record(cwd, { id, updatedAt: new Date().toISOString() }),
      });
    },

    health() {
      return {
        available: true,
        command: config.command,
        cwd: config.cwd,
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
