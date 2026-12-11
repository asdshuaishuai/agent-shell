import assert from "node:assert/strict";
import { chmod, mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

import { createStepAdapter } from "../stepcode/adapter.mjs";
import { createPreflight, inspectMcpServers, onPath, readMcpServers } from "../stepcode/preflight.mjs";

import { fakePeer } from "./helpers.mjs";

/** A PATH that holds nothing. */
const NOWHERE = join(tmpdir(), "agent-shell-nowhere", "empty");

async function withTemp(t, run) {
  const dir = await mkdtemp(join(tmpdir(), "agent-shell-preflight-"));
  t.after(() => rm(dir, { recursive: true, force: true }));
  return run(dir);
}

/** A folder holding one runnable command, so tests need nothing installed. */
async function localTool(dir, name = "local-tool") {
  const bin = join(dir, "bin");
  await mkdir(bin, { recursive: true });
  await writeFile(join(bin, name), "#!/bin/sh\nexit 0\n");
  await chmod(join(bin, name), 0o755);
  return bin;
}

/** A config with nothing to warn about: every server is present and bounded. */
async function writeCleanConfig(dir) {
  const path = await localTool(dir);
  await writeFile(
    join(dir, "config.toml"),
    [
      "[mcp_servers.local]",
      'command = "local-tool"',
      "",
      "[mcp_servers.zread]",
      'url = "https://mcp.example/mcp"',
      "startup_timeout_sec = 10",
      "",
    ].join("\n"),
  );
  return path;
}

test("the reader understands the server tables and nothing else", () => {
  const servers = readMcpServers(`
[mcp_import]
reviewed = [ ".claude", ".codex" ]

[mcp_servers.pencil]
enabled = false
command = "/Applications/Pencil.app/out/mcp-server"
args = [ "--app", "desktop", "--agent", "claudeCodeCLI" ]

[mcp_servers."zai-mcp-server"]
command = "npx"
args = [
  "-y",
  "@z_ai/mcp-server",
]
startup_timeout_sec = 15

[mcp_servers."zai-mcp-server".env]
Z_AI_API_KEY = "sk-should-never-be-read"

[mcp_servers.zread]
url = "https://mcp.example/mcp" # trailing comment
`);
  const rows = servers.map((server) => [
    server.name,
    server.command ?? null,
    server.args ?? null,
    server.url ?? null,
    server.enabled ?? null,
    server.startupTimeoutSec ?? null,
  ]);
  assert.deepEqual(rows, [
    ["pencil", "/Applications/Pencil.app/out/mcp-server", ["--app", "desktop", "--agent", "claudeCodeCLI"], null, false, null],
    ["zai-mcp-server", "npx", ["-y", "@z_ai/mcp-server"], null, null, 15],
    ["zread", null, null, "https://mcp.example/mcp", null, null],
  ]);
  // A nested table holds secrets; none of them reach the server record.
  assert.equal(JSON.stringify(servers).includes("sk-should-never-be-read"), false);
});

test("a missing command is named with the way to stop waiting for it", async (t) =>
  withTemp(t, async (dir) => {
    const missing = join(dir, "nowhere", "mcp-server");
    const servers = [
      { name: "pencil", command: missing, args: ["--app"] },
      { name: "bounded", command: "npx", args: ["-y", "x"], startupTimeoutSec: 10 },
    ];
    const [warning] = inspectMcpServers(servers, { path: NOWHERE });
    assert.match(warning, /MCP server 'pencil' cannot start: .*nowhere\/mcp-server does not exist/);
    assert.match(warning, /StepCode's start waits for it/);
    assert.match(warning, /enabled = false/);
    assert.match(warning, /\[mcp_servers\.pencil\]/);
  }));

test("a command that is not on PATH is named too, and one that is stays quiet", async (t) =>
  withTemp(t, async (dir) => {
    const path = await localTool(dir, "devtools-mcp");
    assert.equal(onPath("devtools-mcp", path), true);
    assert.equal(onPath("other-mcp", path), false);

    const servers = [
      { name: "devtools", command: "devtools-mcp" },
      { name: "gone", command: "removed-mcp" },
    ];
    const warnings = inspectMcpServers(servers, { path });
    assert.equal(warnings.length, 1);
    assert.match(warnings[0], /MCP server 'gone' cannot start: removed-mcp was not found on PATH/);
  }));

test("the same server listed twice under names that differ in case is reported once", () => {
  const servers = [
    { name: "open-docs-docs", command: "npx", args: ["mcp-remote", "https://gitmcp.io/x"] },
    { name: "Open-Docs-Docs", command: "npx", args: ["mcp-remote", "https://gitmcp.io/x"] },
  ];
  const warnings = inspectMcpServers(servers, { path: NOWHERE });
  const duplicates = warnings.filter((warning) => warning.includes("the same server twice"));
  assert.equal(duplicates.length, 1);
  assert.match(duplicates[0], /'open-docs-docs' and 'Open-Docs-Docs'/);
  assert.match(duplicates[0], /enabled = false/);
});

test("servers with the same name but different commands are left alone", () => {
  const servers = [
    { name: "fetch", command: "uvx", args: ["mcp-server-fetch"], startupTimeoutSec: 10 },
    { name: "Fetch", command: "uvx", args: ["other-server"], startupTimeoutSec: 10 },
  ];
  const warnings = inspectMcpServers(servers, { path: NOWHERE });
  assert.equal(warnings.some((warning) => warning.includes("the same server twice")), false);
});

test("a disabled server is never reported", () => {
  const servers = [
    { name: "pencil", enabled: false, command: "/Applications/Gone.app/mcp" },
    { name: "docs", enabled: false, command: "npx", args: ["mcp-remote", "https://x"] },
    { name: "Docs", enabled: false, command: "npx", args: ["mcp-remote", "https://x"] },
  ];
  assert.deepEqual(inspectMcpServers(servers, { path: NOWHERE }), []);
});

test("servers that start through a runner or the network are asked for a timeout", async (t) =>
  withTemp(t, async (dir) => {
    const path = await localTool(dir);
    const servers = [
      { name: "context7", command: "npx", args: ["-y", "@upstash/context7-mcp"] },
      { name: "fetch", command: "uvx", args: ["mcp-server-fetch"] },
      { name: "zread", url: "https://mcp.example/mcp" },
      { name: "bounded", url: "https://mcp.example/bounded", startupTimeoutSec: 10 },
      { name: "local", command: "local-tool" },
    ];
    const warnings = inspectMcpServers(servers, { path });
    const timeout = warnings.find((warning) => warning.includes("startup_timeout_sec"));
    assert.match(timeout, /'context7', 'fetch', 'zread'/);
    assert.doesNotMatch(timeout, /bounded|local/);
    assert.match(timeout, /30 s/);
    assert.match(timeout, /startup_timeout_sec = 10/);
    // npx and uvx are missing on this test PATH; each is a separate warning.
    assert.equal(warnings.length, 3);
  }));

test("a config where everything can start has nothing to say", async (t) =>
  withTemp(t, async (dir) => {
    const path = await writeCleanConfig(dir);
    const text = await readFile(join(dir, "config.toml"), "utf8");
    assert.deepEqual(inspectMcpServers(readMcpServers(text), { path }), []);
  }));

test("unreadable text is skipped instead of reported", () => {
  const servers = readMcpServers("[mcp_servers.broken]\ncommand = \nargs = [[[\nnot a pair\n");
  assert.deepEqual(servers, [{ name: "broken" }]);
  assert.deepEqual(inspectMcpServers(servers, { path: NOWHERE }), []);
});

test("the preflight reads the file once and again only after it changes", async (t) =>
  withTemp(t, async (dir) => {
    const configPath = join(dir, "config.toml");
    const logs = [];
    const path = await writeCleanConfig(dir);
    await rm(configPath);
    const preflight = createPreflight({ configPath, path, log: (line) => logs.push(line) });

    // Missing file: nothing to warn about and nothing thrown.
    assert.deepEqual(preflight(), []);
    assert.deepEqual(preflight(), []);

    await writeFile(configPath, '[mcp_servers.pencil]\ncommand = "/gone/mcp"\n');
    assert.equal(preflight().length, 1);
    assert.equal(preflight().length, 1, "an unchanged file is not read again");
    assert.equal(logs.filter((line) => line.includes("mcp preflight: ")).length, 1);

    await writeCleanConfig(dir);
    assert.deepEqual(preflight(), []);
    assert.equal(logs.filter((line) => line.includes("mcp preflight: ")).length, 1);
  }));

test("the adapter tells a connecting client what will hold the start up", async (t) =>
  withTemp(t, async (dir) => {
    const managed = {
      AGENT_SHELL_STEP_BIN: join(dir, "fake-step.mjs"),
      AGENT_SHELL_STEP_AGENT_DIR: join(dir, "agent"),
      AGENT_SHELL_STEP_CONFIG: join(dir, "config.toml"),
    };
    // The preflight looks commands up on PATH: keep it to this test's folder,
    // with a stand-in npx so only the three problems below are reported.
    managed.PATH = await localTool(dir);
    await localTool(dir, "npx");
    const before = Object.fromEntries(Object.keys(managed).map((key) => [key, process.env[key]]));
    Object.assign(process.env, managed);
    t.after(() => {
      for (const [key, value] of Object.entries(before)) {
        if (value === undefined) delete process.env[key];
        else process.env[key] = value;
      }
    });

    // A stand-in SDK host that stays up and says nothing.
    await writeFile(
      managed.AGENT_SHELL_STEP_BIN,
      "#!/usr/bin/env node\nprocess.stdin.on('data', () => {});\nprocess.stdin.resume();\n",
    );
    await chmod(managed.AGENT_SHELL_STEP_BIN, 0o755);

    await writeFile(
      managed.AGENT_SHELL_STEP_CONFIG,
      [
        "[mcp_servers.pencil]",
        'command = "/gone/mcp-server"',
        "",
        "[mcp_servers.docs]",
        'command = "npx"',
        'args = [ "mcp-remote", "https://gitmcp.io/x" ]',
        "",
        "[mcp_servers.Docs]",
        'command = "npx"',
        'args = [ "mcp-remote", "https://gitmcp.io/x" ]',
        "",
      ].join("\n"),
    );

    const adapter = createStepAdapter({ log: () => {} });
    t.after(() => adapter.close());
    const peer = fakePeer("ws://127.0.0.1/step");
    await adapter.attach(peer);

    const notices = peer.sent.map((text) => JSON.parse(text)).filter((frame) => frame.method === "user_notification");
    // pencil, the duplicate pair, and the missing timeout for the pair.
    assert.equal(notices.length, 3, "one notice per problem");
    for (const notice of notices) {
      assert.equal(notice.kind, "event");
      assert.equal(notice.protocol, "step-agent-sdk");
      assert.equal(notice.version, 1);
      assert.equal(notice.payload.type, "warning");
    }
    assert.match(notices[0].payload.message, /'pencil' cannot start/);
    assert.match(notices[1].payload.message, /'docs' and 'Docs' are the same server twice/);
    assert.match(notices[2].payload.message, /startup_timeout_sec/);
    assert.equal(new Set(notices.map((notice) => notice.id)).size, 3, "ids stay unique");
    assert.equal(JSON.stringify(notices).includes("https://gitmcp.io/x"), false, "arguments stay out of the message");

    // With nothing to report the client is not written to at all.
    await writeCleanConfig(dir);
    const quiet = fakePeer("ws://127.0.0.1/step");
    const second = createStepAdapter({ log: () => {} });
    t.after(() => second.close());
    await second.attach(quiet);
    assert.deepEqual(quiet.sent, []);
  }));
