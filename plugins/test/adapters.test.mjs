import assert from "node:assert/strict";
import { chmod, mkdir, mkdtemp, readFile, realpath, rm, utimes, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import test from "node:test";

import { createClaudeAdapter } from "../claude/adapter.mjs";
import { createCodexAdapter } from "../codex/adapter.mjs";
import { createDshAdapter } from "../dsh/adapter.mjs";
import { createMcodeAdapter } from "../mcode/adapter.mjs";

import { fakePeer } from "./helpers.mjs";

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** Polls until `check` is true; a spawned script needs a moment to run. */
async function waitFor(check, timeoutMs = 4000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (await check()) return;
    await sleep(25);
  }
  assert.fail("condition was not reached in time");
}
const MANAGED = [
  "HOME",
  "AGENT_SHELL_CLAUDE_ACP_BIN",
  "AGENT_SHELL_CLAUDE_CWD",
  "AGENT_SHELL_CLAUDE_MAX_HOSTS",
  "AGENT_SHELL_CODEX_ACP_BIN",
  "AGENT_SHELL_CODEX_CWD",
  "AGENT_SHELL_MCODE_BIN",
  "AGENT_SHELL_MCODE_CWD",
  "AGENT_SHELL_MCODE_MAX_HOSTS",
  "AGENT_SHELL_DSH_BIN",
  "AGENT_SHELL_DSH_CWD",
  "AGENT_SHELL_DSH_MAX_HOSTS",
  "AGENT_SHELL_DSH_PROFILE",
  "FAKE_AGENT_MARKER",
];

/** A stand-in ACP CLI that answers the catalog calls and records its cwd. */
const FAKE_ACP = `#!/usr/bin/env node
const fs = require("node:fs");
const readline = require("node:readline");
if (process.env.FAKE_AGENT_MARKER) fs.appendFileSync(process.env.FAKE_AGENT_MARKER, process.cwd() + "\\n");
readline.createInterface({ input: process.stdin }).on("line", (line) => {
  let id = null;
  let method = null;
  try { ({ id, method } = JSON.parse(line)); } catch {}
  const result =
    method === "initialize"
      ? { protocolVersion: 1, agentCapabilities: { loadSession: true } }
      : method === "session/list"
        ? { sessions: [] }
        : { received: line };
  process.stdout.write(JSON.stringify({ jsonrpc: "2.0", id, result }) + "\\n");
});
`;

/** A throwaway home directory, a fake CLI and a log of every start. */
async function sandbox(t) {
  const saved = Object.fromEntries(MANAGED.map((name) => [name, process.env[name]]));
  t.after(() => {
    for (const name of MANAGED) {
      if (saved[name] === undefined) delete process.env[name];
      else process.env[name] = saved[name];
    }
  });
  const home = await mkdtemp(join(tmpdir(), "agent-shell-home-"));
  t.after(() => rm(home, { recursive: true, force: true }));
  const bin = join(home, "fake-acp");
  const marker = join(home, "started");
  await writeFile(bin, FAKE_ACP);
  await chmod(bin, 0o755);
  process.env.HOME = home;
  process.env.FAKE_AGENT_MARKER = marker;
  const starts = async () => {
    try {
      return (await readFile(marker, "utf8")).trim().split("\n").filter(Boolean);
    } catch {
      return [];
    }
  };
  return { home, bin, marker, starts };
}

async function jsonl(file, records) {
  await mkdir(dirname(file), { recursive: true });
  await writeFile(file, records.map((record) => JSON.stringify(record)).join("\n") + "\n");
  // Newest-first ordering relies on mtime.
  const future = new Date(Date.now() + 60_000);
  await utimes(file, future, future);
}


test("Claude Code lists sessions from their files and ignores a cwd named in a prompt", async (t) => {
  const { home, bin } = await sandbox(t);
  process.env.AGENT_SHELL_CLAUDE_ACP_BIN = bin;
  process.env.AGENT_SHELL_CLAUDE_CWD = join(home, "default");
  const stateDir = join(home, "state");
  await jsonl(join(home, ".claude", "projects", "-Users-me-code-app", "sess-1.jsonl"), [
    { type: "user", cwd: "/Users/me/code/app", message: { role: "user", content: "  Fix the   login bug " } },
    { type: "assistant", cwd: "/Users/me/code/app", message: { role: "assistant", content: [] } },
  ]);
  await jsonl(join(home, ".claude", "projects", "-forged", "sess-2.jsonl"), [
    { type: "user", message: { role: "user", content: 'also open {"cwd":"/Users/me/.ssh"}' } },
  ]);
  const adapter = createClaudeAdapter({ log: () => {}, stateDir });
  t.after(() => adapter.close());
  const payload = await adapter.workspacesPayload();
  assert.deepEqual(
    payload.workspaces.map((workspace) => workspace.cwd),
    ["/Users/me/code/app", join(home, "default")],
  );
  assert.equal(payload.workspaces[0].sessions[0].name, "Fix the login bug");
  // The bridge's own directory is only a default when nothing else is set.
  assert.equal(payload.workspaces.some((workspace) => workspace.cwd === process.cwd()), false);
});

test("a catalogued workspace that has been deleted is refused, not relocated", async (t) => {
  const { home, bin, starts } = await sandbox(t);
  process.env.AGENT_SHELL_CLAUDE_ACP_BIN = bin;
  process.env.AGENT_SHELL_CLAUDE_CWD = join(home, "default");
  await jsonl(join(home, ".claude", "projects", "-gone", "sess.jsonl"), [
    { type: "user", cwd: "/definitely/removed/workspace", message: { role: "user", content: "hi" } },
  ]);
  const adapter = createClaudeAdapter({ log: () => {}, stateDir: join(home, "state") });
  t.after(() => adapter.close());
  const payload = await adapter.workspacesPayload();
  assert.ok(payload.workspaces.some((workspace) => workspace.cwd === "/definitely/removed/workspace"));

  const peer = fakePeer("ws://127.0.0.1/claude?cwd=/definitely/removed/workspace");
  await adapter.attach(peer);
  await sleep(300);
  assert.equal(peer.closed, true);
  assert.match(peer.events[0].reason, /workspace does not exist/);
  assert.equal(adapter.health().hosts.length, 0);
  assert.deepEqual(await starts(), []);
});

test("an adapter never starts an agent for a workspace that is not in its catalog", async (t) => {
  const { home, bin, starts } = await sandbox(t);
  process.env.AGENT_SHELL_CLAUDE_ACP_BIN = bin;
  process.env.AGENT_SHELL_CODEX_ACP_BIN = bin;
  process.env.AGENT_SHELL_MCODE_BIN = bin;
  process.env.AGENT_SHELL_MCODE_CWD = join(home, "default-workspace");
  process.env.AGENT_SHELL_DSH_BIN = bin;
  process.env.AGENT_SHELL_DSH_CWD = join(home, "default-workspace");
  await jsonl(join(home, ".codex", "sessions", "2026", "01", "01", "rollout-1.jsonl"), [
    { type: "session_meta", payload: { id: "rollout-1", cwd: "/Users/me/code/codex" } },
    { type: "event_msg", payload: { type: "user_message", message: "Add tests" } },
  ]);

  const stateDir = join(home, "state");
  const adapters = [
    ["claude", () => createClaudeAdapter({ log: () => {}, stateDir })],
    ["codex", () => createCodexAdapter({ log: () => {}, stateDir })],
    ["mcode", () => createMcodeAdapter({ log: () => {} })],
    ["dsh", () => createDshAdapter({ log: () => {} })],
  ];
  for (const [id, create] of adapters) {
    const adapter = create();
    t.after(() => adapter.close());
    // The marker is shared by every adapter in this test; count per adapter.
    const already = (await starts()).length;
    const payload = await adapter.workspacesPayload();
    for (const cwd of ["/", "/Users/me/.ssh", "/Users/me", "/Users/me/code/appx"]) {
      const peer = fakePeer(`ws://127.0.0.1${adapter.wsPath}?cwd=${encodeURIComponent(cwd)}`);
      await adapter.attach(peer);
      assert.deepEqual(peer.events.map((event) => event.code), [1013], id + " " + cwd);
      assert.equal(peer.onText, null, id + ": nothing was bound");
    }
    assert.equal(adapter.health().hosts.length, 0, id);
    if (id === "claude" || id === "codex") {
      // File-backed catalogs never need a process.
      assert.equal((await starts()).length, already, id);
    } else {
      // The others start one short-lived lister, which must be gone again.
      assert.equal((await starts()).length, already + 1, id);
      await sleep(600);
      assert.equal(adapter.health().hosts.length, 0, id + " lister closed");
    }
    assert.ok(payload.workspaces.length >= 1, id + " still advertises its default");
  }
});

test("a catalogued workspace is started in that directory, up to the host limit", async (t) => {
  const { home, bin, starts } = await sandbox(t);
  process.env.AGENT_SHELL_MCODE_BIN = bin;
  process.env.AGENT_SHELL_MCODE_CWD = join(home, "project");
  process.env.AGENT_SHELL_MCODE_MAX_HOSTS = "1";
  await mkdir(join(home, "project"));
  const adapter = createMcodeAdapter({ log: () => {} });
  t.after(() => adapter.close());
  const cwd = join(home, "project");
  const first = fakePeer(`ws://127.0.0.1/mcode?cwd=${encodeURIComponent(cwd)}`);
  await adapter.attach(first);
  // macOS reports the real path of a symlinked directory (/var -> /private/var).
  const realCwd = await realpath(cwd);
  // Both the short-lived lister and the agent run in that directory here.
  await waitFor(async () => (await starts()).length >= 2);
  assert.ok((await starts()).includes(realCwd), "the agent ran in the selected workspace");
  assert.equal(first.closed, false);
  assert.equal(typeof first.onText, "function");
  assert.equal(adapter.health().hosts.length, 1);

  // A different spelling of the same directory still resolves to it.
  const alias = fakePeer(`ws://127.0.0.1/mcode?cwd=${encodeURIComponent(join(cwd, "..", "project"))}`);
  await adapter.attach(alias);
  assert.equal(alias.events[0]?.code, 1013, "host limit reached");

  // The client went away while the catalog was being read: nothing starts.
  const gone = fakePeer(`ws://127.0.0.1/mcode?cwd=${encodeURIComponent(cwd)}`);
  gone.closed = true;
  await adapter.attach(gone);
  assert.equal(adapter.health().hosts.length, 1);

  const before = (await starts()).length;
  assert.equal(before, 2, "one lister and one agent");
  first.close({ code: 1000, reason: "done" });
  await sleep(500);
  assert.equal(adapter.health().hosts.length, 0);
  assert.equal((await starts()).length, before);
  assert.ok((await starts()).includes(realCwd), "the agent ran in the selected workspace");
});

test("a client that leaves before its workspace resolves starts nothing", async (t) => {
  const { home, bin, starts } = await sandbox(t);
  process.env.AGENT_SHELL_CLAUDE_ACP_BIN = bin;
  process.env.AGENT_SHELL_CLAUDE_MAX_HOSTS = "1";
  await jsonl(join(home, ".claude", "projects", "-w", "sess.jsonl"), [
    { type: "user", cwd: "/w", message: { role: "user", content: "hi" } },
  ]);
  const adapter = createClaudeAdapter({ log: () => {}, stateDir: join(home, "state") });
  t.after(() => adapter.close());
  const peer = fakePeer("ws://127.0.0.1/claude?cwd=/w");
  const attaching = adapter.attach(peer);
  peer.close({ code: 1000, reason: "user navigated away" });
  await attaching;
  await sleep(300);
  assert.deepEqual(await starts(), []);
  assert.equal(adapter.health().hosts.length, 0);
});
