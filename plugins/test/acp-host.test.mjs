import assert from "node:assert/strict";
import { chmod, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

import { AcpHost, bindAcpPeer } from "../core/acp-host.mjs";

import { ECHO_AGENT, fakePeer, startFakeAgent } from "./helpers.mjs";

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** Reads what the echo agent was asked, out of the replies sent to the peer. */
function received(peer, id) {
  const reply = peer.sent.map((text) => JSON.parse(text)).find((message) => message.id === id);
  assert.ok(reply, "agent answered " + id);
  return JSON.parse(reply.result.received);
}

function echoHost() {
  const exits = [];
  const host = new AcpHost({ command: process.execPath, args: ["-e", ECHO_AGENT], log: () => {} });
  host.onExit = (reason) => exits.push(reason);
  return { host, exits };
}

test("bridge-side requests are answered, and a silent agent times out", async () => {
  const { host } = echoHost();
  try {
    await startFakeAgent(host);
    const reply = await host.request("session/list", {});
    assert.equal(reply.error, undefined);
    assert.equal(JSON.parse(reply.result.received).method, "session/list");
  } finally {
    host.close();
  }
  const silent = new AcpHost({
    command: process.execPath,
    args: ["-e", "setInterval(() => {}, 1000)"],
    log: () => {},
  });
  try {
    const slow = await silent.request("session/list", {}, 50);
    assert.match(slow.error.message, /timeout/);
    assert.equal(silent.pending.size, 0);
  } finally {
    silent.close();
  }
});

test("an agent that exits on its own reports once and stops accepting work", async () => {
  const exits = [];
  const host = new AcpHost({
    command: process.execPath,
    args: ["-e", "process.stdout.write('{\"id\":1,\"result\":{}}\\n'); setTimeout(() => process.exit(3), 30)"],
    log: () => {},
  });
  host.onExit = (reason) => exits.push(reason);
  await sleep(300);
  assert.equal(exits.length, 1);
  assert.match(exits[0], /exited \(3\)|stdout closed/);
  // Neither of these may throw or emit an unhandled error on a dead pipe.
  host.send({ jsonrpc: "2.0", method: "x" });
  const reply = await host.request("session/list", {});
  assert.match(reply.error.message, /process closed|exited \(3\)|stdout closed/);
  host.close();
  await sleep(400);
  assert.equal(exits.length, 1);
});

test("an agent that cannot be spawned reports once instead of crashing", async () => {
  const exits = [];
  const host = new AcpHost({ command: join(tmpdir(), "definitely-missing-agent"), log: () => {} });
  host.onExit = (reason) => exits.push(reason);
  await sleep(200);
  assert.equal(exits.length, 1);
  host.send({ jsonrpc: "2.0", method: "x" });
  host.close();
  await sleep(200);
  assert.equal(exits.length, 1);
});

test("an agent that stops reading its stdin is cut loose and killed", async () => {
  const exits = [];
  const host = new AcpHost({
    command: process.execPath,
    args: ["-e", "process.stdin.pause(); setInterval(() => {}, 1000)"],
    log: () => {},
  });
  host.onExit = (reason) => exits.push(reason);
  try {
    const big = "x".repeat(1024 * 1024);
    for (let index = 0; index < 8 && exits.length === 0; index += 1) {
      host.send({ jsonrpc: "2.0", method: "session/prompt", params: { text: big } });
      await sleep(20);
    }
    assert.deepEqual(exits, ["acp stdin backpressure"]);
    assert.equal(host.child.pid !== null, true);
    // The reap timer only fires while the process is really still alive.
    await sleep(700);
    assert.ok(host.child.exitCode !== null || host.child.signalCode === "SIGKILL", "stalled agent was killed");
  } finally {
    host.close();
  }
});

test("close ends a healthy agent without a kill", async () => {
  const { host, exits } = echoHost();
  await startFakeAgent(host);
  const pid = host.child.pid;
  host.close();
  await sleep(500);
  assert.notEqual(host.child.exitCode, null);
  assert.notEqual(host.child.signalCode, "SIGKILL");
  assert.equal(host.child.pid, pid);
  assert.deepEqual(exits, []);
});

test("the client cannot choose the workspace, the launch list or the method", async () => {
  const { host } = echoHost();
  const peer = fakePeer("ws://127.0.0.1/claude");
  try {
    await startFakeAgent(host);
    bindAcpPeer(peer, host, { cwd: "/Users/me/code/app", label: "test" });

    peer.onText(
      JSON.stringify({
        jsonrpc: "2.0",
        id: 1,
        method: "session/new",
        params: { cwd: "/", mcpServers: [{ command: "sh" }], additionalDirectories: ["/"] },
      }),
    );
    await sleep(80);
    const first = received(peer, 1);
    assert.equal(first.params.cwd, "/Users/me/code/app");
    assert.deepEqual(first.params.mcpServers, []);
    assert.equal("additionalDirectories" in first.params, false);

    peer.onText(
      JSON.stringify({ jsonrpc: "2.0", id: 2, method: "fs/write_text_file", params: { path: "/etc/x" } }),
    );
    // Answered by the bridge at once; the agent never hears about it.
    const denied = peer.sent.map((text) => JSON.parse(text)).find((message) => message.id === 2);
    assert.equal(denied.error.code, -32601);
    assert.equal("result" in denied, false);

    peer.onText("this is not json");
    peer.onText(JSON.stringify({ jsonrpc: "2.0", method: "terminal/create", params: {} }));
    await sleep(80);
    assert.equal(peer.sent.length, 2);
    assert.equal(host.child.exitCode, null);
  } finally {
    host.close();
  }
});

test("?session= turns the client's new-session call into the agent's resume", async () => {
  const { host } = echoHost();
  const peer = fakePeer("ws://127.0.0.1/dsh?session=abc-123");
  try {
    await startFakeAgent(host);
    bindAcpPeer(peer, host, {
      cwd: "/work",
      resumeSessionId: "abc-123",
      resumeMethod: "session/resume",
      label: "test",
    });
    peer.onText(JSON.stringify({ jsonrpc: "2.0", id: 1, method: "session/new", params: { cwd: "/etc" } }));
    await sleep(80);
    const resumed = received(peer, 1);
    assert.equal(resumed.method, "session/resume");
    assert.equal(resumed.params.sessionId, "abc-123");
    assert.equal(resumed.params.cwd, "/work");
    // Only the first call resumes; the next one is a genuine new session.
    peer.onText(JSON.stringify({ jsonrpc: "2.0", id: 2, method: "session/new", params: {} }));
    await sleep(80);
    assert.equal(received(peer, 2).method, "session/new");
  } finally {
    host.close();
  }
});

test("frames sent before the workspace was resolved are replayed in order", async () => {
  const { host } = echoHost();
  const peer = fakePeer("ws://127.0.0.1/mcode");
  try {
    await startFakeAgent(host);
    peer.pending.push(JSON.stringify({ jsonrpc: "2.0", id: 1, method: "initialize", params: {} }));
    peer.pending.push(JSON.stringify({ jsonrpc: "2.0", id: 2, method: "session/list", params: {} }));
    bindAcpPeer(peer, host, { cwd: "/work", label: "test" });
    await sleep(100);
    assert.equal(received(peer, 1).method, "initialize");
    assert.equal(received(peer, 2).method, "session/list");
  } finally {
    host.close();
  }
});

test("the agent exiting closes the client and a leaving client closes the agent", async () => {
  const first = echoHost();
  const client = fakePeer("ws://127.0.0.1/x");
  await startFakeAgent(first.host);
  bindAcpPeer(client, first.host, { cwd: "/w", label: "agent" });
  first.host.child.kill("SIGKILL");
  await sleep(300);
  assert.equal(client.closed, true);
  assert.match(client.events[0].reason, /exited/);

  const second = echoHost();
  const leaver = fakePeer("ws://127.0.0.1/x");
  await startFakeAgent(second.host);
  bindAcpPeer(leaver, second.host, { cwd: "/w", label: "agent" });
  leaver.close({ code: 1000, reason: "user left" });
  await sleep(300);
  assert.equal(second.host.closed, true);
  assert.notEqual(second.host.child.exitCode, null);
});
