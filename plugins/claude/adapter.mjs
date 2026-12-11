import { isAbsolute, join, resolve, basename } from "node:path";

import { AcpHost, bindAcpPeer } from "../core/acp-host.mjs";
import {
  WorkspaceRegistry,
  finalizeWorkspaces,
  groupSessionsByCwd,
  pickCatalogCwd,
} from "../core/catalog.mjs";
import { envInt, envStr, homeDir } from "../core/env.mjs";
import {
  claudeFirstUserText,
  claudeSessionCwd,
  readHead,
  recentJsonlFiles,
} from "../core/scan.mjs";

const CATALOG_TTL_MS = 60000;
const CATALOG_LIMIT = 250;

function resolveCommand(env) {
  const bin = env.AGENT_SHELL_CLAUDE_ACP_BIN;
  if (bin) return { command: bin, args: [] };
  return {
    command: "npx",
    args: ["-y", "@agentclientprotocol/claude-agent-acp@0.115.1"],
  };
}

/**
 * Claude Code ACP adapter.
 *
 * Claude Code has no ACP entry of its own; the official Agent Client Protocol
 * shim (`claude-agent-acp`) speaks ACP over stdio. This adapter forwards ACP
 * and reads the task catalog from `~/.claude/projects` JSONL files, which
 * include the workspace cwd and the first user prompt.
 */
export function createClaudeAdapter({ log, stateDir }) {
  const env = process.env;
  const config = {
    ...resolveCommand(env),
    cwd: envStr("AGENT_SHELL_CLAUDE_CWD", process.cwd()),
    maxHosts: envInt("AGENT_SHELL_CLAUDE_MAX_HOSTS", 4),
  };
  const registry = new WorkspaceRegistry(join(stateDir, "claude-workspaces.json"), { log });
  const live = new Set();
  let cache = null;

  async function scanSessions() {
    if (cache && Date.now() - cache.at < CATALOG_TTL_MS) return cache.rows;
    const home = homeDir();
    if (!home) return [];
    const root = join(home, ".claude", "projects");
    const files = await recentJsonlFiles(root, { limit: CATALOG_LIMIT, depth: 2 });
    const rows = [];
    for (const file of files) {
      const head = await readHead(file.path, 64 * 1024);
      const cwd = claudeSessionCwd(head);
      if (!cwd) continue;
      rows.push({
        id: basename(file.path, ".jsonl"),
        cwd,
        name: claudeFirstUserText(head),
        updatedAt: new Date(file.mtimeMs).toISOString(),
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
      log("claude catalog failed: " + error);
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
      label: "claude",
      log,
    });
  }

  return {
    id: "claude",
    title: "Claude Code",
    protocol: "acp",
    wsPath: "/claude",
    available: true,

    async workspacesPayload() {
      return {
        agent: "claude",
        defaultCwd: config.cwd,
        maxHosts: config.maxHosts,
        hosts: [...live].map((host) => ({ key: host.cwd, pid: host.pid, peers: 1, busy: false })),
        source: "claude",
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
            "bridge is running " + config.maxHosts + " Claude Code processes; close another workspace",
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
        peer.close({ code: 1013, reason: "workspace is not in the Claude catalog" });
        return;
      }
      if (peer.closed) return;
      if (live.size >= config.maxHosts) {
        peer.close({
          code: 1013,
          reason:
            "bridge is running " + config.maxHosts + " Claude Code processes; close another workspace",
        });
        return;
      }
      const host = startHost(cwd);
      live.add(host);
      bindAcpPeer(peer, host, {
        cwd,
        resumeSessionId: peer.url.searchParams.get("session") || null,
        resumeMethod: "session/load",
        label: "claude",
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
