import { mkdir, readFile, rename, writeFile } from "node:fs/promises";
import { basename, dirname, resolve } from "node:path";

import { envFlag } from "./env.mjs";

export const MAX_SESSIONS_PER_WORKSPACE = 20;
const MAX_REGISTRY_WORKSPACES = 200;

/**
 * Only lets a client attach an agent to a workspace the catalog already
 * advertised. Without this, `?cwd=/` would root any agent at `/` or `~/.ssh`
 * and its file tools would run with the user's permissions.
 */
export function pickCatalogCwd(
  requested,
  workspaces,
  fallback,
  { strict = false } = {},
) {
  if (!requested) return fallback;
  const target = resolve(String(requested));
  if (envFlag("AGENT_SHELL_ALLOW_ANY_CWD")) return target;
  const match = (workspaces ?? []).find((workspace) => resolve(workspace.cwd) === target);
  if (match) return match.cwd;
  // Silent fallback would start an agent in the bridge's own directory, which
  // is not what the client selected. Strict callers reject instead.
  return strict ? null : fallback;
}

/** Groups flat `{ id, cwd, name, preview, updatedAt }` rows by workspace. */
export function groupSessionsByCwd(entries) {
  const byCwd = new Map();
  for (const entry of entries) {
    if (!entry?.cwd || !entry?.id) continue;
    let sessions = byCwd.get(entry.cwd);
    if (!sessions) {
      sessions = [];
      byCwd.set(entry.cwd, sessions);
    }
    sessions.push({
      id: entry.id,
      name: entry.name ?? null,
      preview: entry.preview ?? null,
      updatedAt: entry.updatedAt ?? null,
    });
  }
  return byCwd;
}

/**
 * Turns a cwd -> sessions map into the `/workspaces` payload shape the Agent
 * Shell client parses: newest workspace first, newest task first, capped.
 */
export function finalizeWorkspaces(
  byCwd,
  { defaultCwd = null, maxSessions = MAX_SESSIONS_PER_WORKSPACE } = {},
) {
  if (defaultCwd && !byCwd.has(defaultCwd)) byCwd.set(defaultCwd, []);
  return [...byCwd.entries()]
    .map(([cwd, sessions]) => {
      const sorted = [...sessions].sort(
        (a, b) => Date.parse(b.updatedAt || 0) - Date.parse(a.updatedAt || 0),
      );
      return {
        cwd,
        name: basename(cwd) || cwd,
        sessionCount: sorted.length,
        updatedAt: sorted[0]?.updatedAt ?? null,
        sessions: sorted.slice(0, maxSessions),
      };
    })
    .sort((a, b) => Date.parse(b.updatedAt || 0) - Date.parse(a.updatedAt || 0));
}

/**
 * Small JSON-backed catalog for agents whose session store the bridge cannot
 * read directly. Workspaces and tasks are recorded as the bridge sees them,
 * so the picker keeps working without touching the agent's own storage.
 */
export class WorkspaceRegistry {
  constructor(file, { log } = {}) {
    this.file = file;
    this.log = log || (() => {});
    this.loaded = false;
    this.workspaces = new Map();
    this.saveTimer = null;
    this.saving = null;
  }

  async load() {
    if (this.loaded) return;
    this.loaded = true;
    try {
      const raw = JSON.parse(await readFile(this.file, "utf8"));
      for (const [cwd, sessions] of Object.entries(raw.workspaces ?? {})) {
        const map = new Map();
        for (const session of sessions ?? []) {
          if (session?.id) map.set(session.id, session);
        }
        this.workspaces.set(cwd, map);
      }
    } catch (error) {
      if (error?.code !== "ENOENT") this.log(`registry load failed: ${error}`);
    }
  }

  record(cwd, session) {
    if (!cwd || !session?.id) return;
    let sessions = this.workspaces.get(cwd);
    if (!sessions) {
      sessions = new Map();
      this.workspaces.set(cwd, sessions);
    }
    const previous = sessions.get(session.id) ?? {};
    sessions.set(session.id, {
      id: session.id,
      name: session.name ?? previous.name ?? null,
      preview: session.preview ?? previous.preview ?? null,
      updatedAt: session.updatedAt ?? new Date().toISOString(),
    });
    if (sessions.size > MAX_SESSIONS_PER_WORKSPACE) {
      const oldest = [...sessions.values()].sort(
        (a, b) => Date.parse(a.updatedAt || 0) - Date.parse(b.updatedAt || 0),
      )[0];
      if (oldest) sessions.delete(oldest.id);
    }
    while (this.workspaces.size > MAX_REGISTRY_WORKSPACES) {
      const oldestCwd = this.workspaces.keys().next().value;
      if (oldestCwd === undefined) break;
      this.workspaces.delete(oldestCwd);
    }
    this.#scheduleSave();
  }

  entries() {
    const rows = [];
    for (const [cwd, sessions] of this.workspaces) {
      for (const session of sessions.values()) rows.push({ ...session, cwd });
    }
    return rows;
  }

  list({ defaultCwd = null } = {}) {
    return finalizeWorkspaces(groupSessionsByCwd(this.entries()), { defaultCwd });
  }

  async flush() {
    if (this.saveTimer) {
      clearTimeout(this.saveTimer);
      this.saveTimer = null;
    }
    await this.#save();
  }

  #scheduleSave() {
    if (this.saveTimer) return;
    this.saveTimer = setTimeout(() => {
      this.saveTimer = null;
      void this.#save();
    }, 500);
    this.saveTimer.unref?.();
  }

  async #save() {
    if (this.saving) return this.saving;
    this.saving = (async () => {
      try {
        const payload = {
          version: 1,
          workspaces: Object.fromEntries(
            [...this.workspaces.entries()].map(([cwd, sessions]) => [cwd, [...sessions.values()]]),
          ),
        };
        await mkdir(dirname(this.file), { recursive: true, mode: 0o700 });
        const tmp = `${this.file}.${process.pid}.tmp`;
        await writeFile(tmp, `${JSON.stringify(payload, null, 2)}\n`, {
          encoding: "utf8",
          mode: 0o600,
        });
        await rename(tmp, this.file);
      } catch (error) {
        this.log(`registry save failed: ${error}`);
      } finally {
        this.saving = null;
      }
    })();
    return this.saving;
  }
}
