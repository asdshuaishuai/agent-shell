import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

import {
  MAX_SESSIONS_PER_WORKSPACE,
  WorkspaceRegistry,
  finalizeWorkspaces,
  groupSessionsByCwd,
  pickCatalogCwd,
} from "../core/catalog.mjs";

const workspaces = [{ cwd: "/Users/me/code/app" }, { cwd: "/Users/me/code/other" }];

test("a catalogued workspace is returned as advertised", () => {
  assert.equal(
    pickCatalogCwd("/Users/me/code/app/", workspaces, "/default", { strict: true }),
    "/Users/me/code/app",
  );
  assert.equal(pickCatalogCwd("/Users/me/code/app/../other", workspaces, "/default"), "/Users/me/code/other");
  assert.equal(pickCatalogCwd("", workspaces, "/default", { strict: true }), "/default");
});

test("strict callers reject a workspace the catalog never advertised", () => {
  assert.equal(pickCatalogCwd("/", workspaces, "/default", { strict: true }), null);
  assert.equal(pickCatalogCwd("/Users/me/.ssh", workspaces, "/default", { strict: true }), null);
  // A sibling with the same prefix is not the same directory.
  assert.equal(
    pickCatalogCwd("/Users/me/code/app-private", workspaces, "/default", { strict: true }),
    null,
  );
  assert.equal(pickCatalogCwd("/not/advertised", workspaces, "/default"), "/default");
});

test("any directory is allowed only with the explicit operator opt-in", async () => {
  process.env.AGENT_SHELL_ALLOW_ANY_CWD = "1";
  try {
    assert.equal(pickCatalogCwd("/tmp", workspaces, "/default", { strict: true }), "/tmp");
  } finally {
    delete process.env.AGENT_SHELL_ALLOW_ANY_CWD;
  }
});

test("workspaces are newest first with at most 20 tasks each", () => {
  const rows = [
    { id: "t1", cwd: "/a", updatedAt: "2026-01-01T00:00:00Z" },
    ...Array.from({ length: 25 }, (_, index) => ({
      id: "b" + index,
      cwd: "/b",
      updatedAt: new Date(Date.UTC(2026, 1, index + 1)).toISOString(),
    })),
    { id: "broken" },
    null,
  ];
  const result = finalizeWorkspaces(groupSessionsByCwd(rows), { defaultCwd: "/c" });
  assert.deepEqual(
    result.map((workspace) => workspace.cwd),
    ["/b", "/a", "/c"],
  );
  assert.equal(result[0].sessionCount, 25);
  assert.equal(result[0].sessions.length, MAX_SESSIONS_PER_WORKSPACE);
  assert.equal(result[0].sessions[0].id, "b24");
  assert.equal(result[2].name, "c");
  assert.deepEqual(result[2].sessions, []);
});

test("the registry caps tasks and workspaces and writes 0600", async () => {
  const dir = await mkdtemp(join(tmpdir(), "agent-shell-registry-"));
  try {
    const file = join(dir, "nested", "registry.json");
    const registry = new WorkspaceRegistry(file, { log: () => {} });
    for (let index = 0; index < 25; index += 1) {
      registry.record("/one", { id: "t" + index, updatedAt: new Date(1_700_000_000_000 + index).toISOString() });
    }
    assert.equal(registry.list().find((workspace) => workspace.cwd === "/one").sessionCount, 20);
    assert.equal(registry.entries().some((entry) => entry.id === "t0"), false);

    for (let index = 0; index < 205; index += 1) registry.record("/ws" + index, { id: "s" });
    assert.ok(registry.workspaces.size <= 200);

    await registry.flush();
    const mode = (await stat(file)).mode & 0o777;
    assert.equal(mode, 0o600);
    const stored = JSON.parse(await readFile(file, "utf8"));
    assert.equal(stored.version, 1);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});

test("a corrupt registry file starts empty instead of throwing", async () => {
  const dir = await mkdtemp(join(tmpdir(), "agent-shell-registry-"));
  try {
    const file = join(dir, "registry.json");
    await writeFile(file, "{not json");
    const registry = new WorkspaceRegistry(file, { log: () => {} });
    await registry.load();
    assert.equal(registry.workspaces.size, 0);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});
