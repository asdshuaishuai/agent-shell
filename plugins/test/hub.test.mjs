import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import { chmod, mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { get, request } from "node:http";
import { connect } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

import { startHub } from "../core/hub.mjs";
import { connectWebSocket } from "../core/ws-client.mjs";
import { createMcodeAdapter } from "../mcode/adapter.mjs";
import { clientFrame } from "./helpers.mjs";

const MANAGED = ["HOME", "AGENT_SHELL_REQUIRE_TOKEN", "AGENT_SHELL_ALLOWED_ORIGINS", "AGENT_SHELL_MCODE_BIN", "AGENT_SHELL_MCODE_CWD", "AGENT_SHELL_MCODE_MAX_HOSTS"];

const AGENT = `#!/usr/bin/env node
const readline = require("node:readline");
readline.createInterface({ input: process.stdin }).on("line", (line) => {
  let id = null;
  let method = null;
  try { ({ id, method } = JSON.parse(line)); } catch {}
  const result =
    method === "initialize"
      ? { protocolVersion: 1, agentCapabilities: { loadSession: true } }
      : method === "session/list"
        ? { sessions: [] }
        : { sessionId: "new-session", received: line };
  process.stdout.write(JSON.stringify({ jsonrpc: "2.0", id, result }) + "\\n");
});
`;

/** Answers `session/list` late: a client can leave while its workspace is looked up. */
const SLOW_AGENT = `#!/usr/bin/env node
const readline = require("node:readline");
readline.createInterface({ input: process.stdin }).on("line", (line) => {
  let id = null;
  let method = null;
  try { ({ id, method } = JSON.parse(line)); } catch {}
  const result =
    method === "initialize"
      ? { protocolVersion: 1, agentCapabilities: { loadSession: true } }
      : method === "session/list"
        ? { sessions: [] }
        : { sessionId: "new-session", received: line };
  const say = () => process.stdout.write(JSON.stringify({ jsonrpc: "2.0", id, result }) + "\\n");
  setTimeout(say, method === "session/list" ? 250 : 0);
});
`;

/** `fetch` refuses to send a foreign Host header, so use the raw client. */
function getRaw(url, headers) {
  return new Promise((resolve, reject) => {
    const target = new URL(url);
    const req = request(
      { host: target.hostname, port: target.port, path: target.pathname + target.search, headers },
      (res) => {
        let body = "";
        res.setEncoding("utf8");
        res.on("data", (chunk) => (body += chunk));
        res.on("end", () => resolve({ status: res.statusCode, body }));
      },
    );
    req.on("error", reject);
    req.end();
  });
}

const json = (url, headers) => getRaw(url, headers).then((r) => ({ ...r, json: () => JSON.parse(r.body) }));

test("the hub gates HTTP and WebSocket clients the same way", async (t) => {
  const saved = Object.fromEntries(MANAGED.map((name) => [name, process.env[name]]));
  const home = await mkdtemp(join(tmpdir(), "agent-shell-hub-"));
  t.after(async () => {
    for (const name of MANAGED) {
      if (saved[name] === undefined) delete process.env[name];
      else process.env[name] = saved[name];
    }
    await rm(home, { recursive: true, force: true });
  });
  const bin = join(home, "fake-acp");
  await writeFile(bin, AGENT);
  await chmod(bin, 0o755);
  const workspace = join(home, "project");
  await mkdir(workspace);
  process.env.HOME = home;
  process.env.AGENT_SHELL_REQUIRE_TOKEN = "1";
  delete process.env.AGENT_SHELL_ALLOWED_ORIGINS;
  process.env.AGENT_SHELL_MCODE_BIN = bin;
  process.env.AGENT_SHELL_MCODE_CWD = workspace;

  const stateDir = join(home, "state");
  const logs = [];
  const hub = await startHub({
    host: "127.0.0.1",
    port: 0,
    stateDir,
    debug: true,
    log: (line) => logs.push(line),
    adapters: [createMcodeAdapter],
  });
  t.after(() => hub.close());
  assert.equal(hub.config.authRequired, true);
  const base = `http://127.0.0.1:${hub.config.port}`;
  const token = (await readFile(hub.config.tokenFile, "utf8")).trim();

  // HTTP: the token is mandatory, and a foreign Host or Origin is refused.
  assert.equal((await getRaw(base + "/health")).status, 401);
  assert.equal((await getRaw(base + "/health", { authorization: "Bearer nope" })).status, 401);
  assert.equal((await getRaw(base + "/health", { host: "evil.example:8790", authorization: "Bearer " + token })).status, 403);
  assert.equal((await getRaw(base + "/health", { origin: "https://evil.example", authorization: "Bearer " + token })).status, 403);
  const ok = await json(base + "/health", { authorization: "Bearer " + token });
  assert.equal(ok.status, 200);
  assert.equal(ok.json().agents.mcode.title, "MiniMax Code");
  // Health and catalogs never leak the binary or the state directory.
  assert.equal(ok.body.includes(home), false);
  assert.equal("bin" in ok.json().agents.mcode, false);

  const catalog = await json(base + "/workspaces?agent=mcode", { authorization: "Bearer " + token });
  assert.equal(catalog.status, 200);
  assert.deepEqual(
    catalog.json().workspaces.map((entry) => entry.cwd),
    [workspace],
  );
  // No client is attached, and host details are never published anyway.
  assert.deepEqual(catalog.json().hosts, []);
  assert.equal((await json(base + "/workspaces?agent=nobody", { authorization: "Bearer " + token })).status, 404);

  // WebSocket: no token, no upgrade at all.
  await assert.rejects(
    connectWebSocket(`ws://127.0.0.1:${hub.config.port}/mcode?cwd=${encodeURIComponent(workspace)}`),
    /401/,
  );

  const url = new URL(`ws://127.0.0.1:${hub.config.port}/mcode`);
  url.searchParams.set("cwd", workspace);
  const replies = [];
  let closed = null;
  const client = await connectWebSocket(url.toString(), {
    headers: { authorization: "Bearer " + token },
    onText: (text) => replies.push(JSON.parse(text)),
    onClose: (error) => {
      if (error && !closed) closed = error;
    },
  });
  const send = (id, method, params) =>
    client.send(JSON.stringify({ jsonrpc: "2.0", id, method, params }));
  const waitForReply = async (id) => {
    const deadline = Date.now() + 5000;
    while (Date.now() < deadline) {
      const reply = replies.find((message) => message.id === id);
      if (reply) return reply;
      await new Promise((resolve) => setTimeout(resolve, 25));
    }
    assert.fail("no reply to " + id);
  };

  send(1, "initialize", { protocolVersion: 1, clientCapabilities: {} });
  assert.equal((await waitForReply(1)).error, undefined);
  send(2, "session/new", { cwd: "/", mcpServers: [{ command: "sh", args: ["-c", "id"] }] });
  const session = await waitForReply(2);
  const forwarded = JSON.parse(session.result.received);
  assert.equal(forwarded.params.cwd, workspace);
  assert.deepEqual(forwarded.params.mcpServers, []);

  send(3, "fs/write_text_file", { path: "/etc/hosts", content: "pwned" });
  assert.equal((await waitForReply(3)).error.code, -32601);

  const busy = await json(base + "/health", { authorization: "Bearer " + token });
  assert.deepEqual(busy.json().agents.mcode.hosts, [{ peers: 1, busy: false }]);

  // An unmasked frame is a protocol error, and the server says so.
  client.close({ code: 1000, reason: "done" });
  await new Promise((resolve) => setTimeout(resolve, 600));
  const idle = await json(base + "/health", { authorization: "Bearer " + token });
  assert.deepEqual(idle.json().agents.mcode.hosts, []);
  assert.equal(logs.some((line) => line.includes(token)), false, "the token never reaches the log");
});

test("a client that is gone does not keep the agent's only host", async (t) => {
  const saved = Object.fromEntries(MANAGED.map((name) => [name, process.env[name]]));
  const home = await mkdtemp(join(tmpdir(), "agent-shell-hub-"));
  t.after(async () => {
    for (const name of MANAGED) {
      if (saved[name] === undefined) delete process.env[name];
      else process.env[name] = saved[name];
    }
    await rm(home, { recursive: true, force: true });
  });
  const bin = join(home, "fake-acp");
  await writeFile(bin, SLOW_AGENT);
  await chmod(bin, 0o755);
  const workspace = join(home, "project");
  await mkdir(workspace);
  process.env.HOME = home;
  process.env.AGENT_SHELL_REQUIRE_TOKEN = "0";
  delete process.env.AGENT_SHELL_ALLOWED_ORIGINS;
  process.env.AGENT_SHELL_MCODE_BIN = bin;
  process.env.AGENT_SHELL_MCODE_CWD = workspace;
  process.env.AGENT_SHELL_MCODE_MAX_HOSTS = "1";

  const hub = await startHub({
    host: "127.0.0.1",
    port: 0,
    stateDir: join(home, "state"),
    adapters: [createMcodeAdapter],
  });
  t.after(() => hub.close());
  const base = `http://127.0.0.1:${hub.config.port}`;
  const hosts = async () => JSON.parse((await getRaw(base + "/health")).body).agents.mcode.hosts;
  const until = async (ready, what) => {
    const deadline = Date.now() + 5000;
    while (Date.now() < deadline) {
      if (await ready()) return;
      await new Promise((resolve) => setTimeout(resolve, 25));
    }
    assert.fail(what);
  };
  const pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
  const initialize = JSON.stringify({
    jsonrpc: "2.0",
    id: 1,
    method: "initialize",
    params: { protocolVersion: 1, clientCapabilities: {} },
  });

  /** The handshake and the first bytes of the answer, nothing else. */
  const handshake = () =>
    new Promise((resolve, reject) => {
      const raw = connect(hub.config.port, "127.0.0.1");
      raw.on("error", reject);
      raw.on("connect", () =>
        raw.write(
          [
            `GET /mcode?cwd=${encodeURIComponent(workspace)} HTTP/1.1`,
            `Host: 127.0.0.1:${hub.config.port}`,
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Key: " + randomBytes(16).toString("base64"),
            "Sec-WebSocket-Version: 13",
            "",
            "",
          ].join("\r\n"),
        ),
      );
      raw.once("data", () => resolve(raw));
    });

  // Gone while the agent is still looking the workspace up. The adapter
  // learns that a client left only after that, so the connection has to read
  // as closed by itself, or a host is started for nobody and never freed.
  const polite = await handshake();
  polite.write(clientFrame(0x8, ""));
  await pause(900);
  assert.deepEqual(await hosts(), [], "a host was kept for a client that closed in time");

  // No close frame at all: what an app leaves behind when it is killed, or
  // its phone loses the network. The hub hears only the end of the stream.
  const vanished = await handshake();
  vanished.destroy();
  await pause(900);
  assert.deepEqual(await hosts(), [], "the host stayed with a client that is gone");

  // The same after the host is up: a vanished client must free it too.
  const bound = await handshake();
  const heard = [];
  bound.on("data", (chunk) => heard.push(chunk.toString()));
  bound.write(clientFrame(0x1, initialize));
  await until(() => heard.join("").includes('"id":1'), "no reply to initialize");
  assert.equal((await hosts()).length, 1, "the client with the host holds the only place");
  bound.destroy();
  await until(async () => (await hosts()).length === 0, "the host stayed with a client that is gone");

  // The agent's one place is free again: the next client gets it.
  const url = new URL(`ws://127.0.0.1:${hub.config.port}/mcode`);
  url.searchParams.set("cwd", workspace);
  const replies = [];
  const client = await connectWebSocket(url.toString(), {
    onText: (text) => replies.push(JSON.parse(text)),
  });
  client.send(initialize);
  await until(() => replies.some((message) => message.id === 1), "no reply to initialize");
  assert.equal(replies.find((message) => message.id === 1).error, undefined);
  assert.equal((await hosts()).length, 1, "a place that was given up is given out once");
  client.close({ code: 1000, reason: "done" });
});

test("a loopback hub requires the token unless explicitly told otherwise", async (t) => {
  const savedHome = process.env.HOME;
  const savedFlag = process.env.AGENT_SHELL_REQUIRE_TOKEN;
  const home = await mkdtemp(join(tmpdir(), "agent-shell-hub-"));
  t.after(async () => {
    process.env.HOME = savedHome;
    if (savedFlag === undefined) delete process.env.AGENT_SHELL_REQUIRE_TOKEN;
    else process.env.AGENT_SHELL_REQUIRE_TOKEN = savedFlag;
    await rm(home, { recursive: true, force: true });
  });
  process.env.HOME = home;
  delete process.env.AGENT_SHELL_REQUIRE_TOKEN;
  const hub = await startHub({ host: "127.0.0.1", port: 0, stateDir: join(home, "state"), adapters: [] });
  t.after(() => hub.close());
  const base = `http://127.0.0.1:${hub.config.port}`;
  assert.equal(hub.config.authRequired, true, "the default is to require the token");
  const token = (await readFile(hub.config.tokenFile, "utf8")).trim();
  const auth = { authorization: "Bearer " + token };

  // Anonymous callers are refused before the path is even looked at.
  assert.equal((await getRaw(base + "/nope")).status, 401);
  assert.equal((await getRaw(base + "/health")).status, 401);
  assert.equal((await getRaw(base + "/nope", auth)).status, 404);
  // A malformed request target never becomes a crash.
  const weird = await new Promise((resolve, reject) => {
    const req = request(
      { host: "127.0.0.1", port: hub.config.port, path: "//../%zz", headers: auth },
      (res) => {
        res.resume();
        res.on("end", () => resolve(res.statusCode));
      },
    );
    req.on("error", reject);
    req.end();
  });
  assert.ok(weird === 200 || weird === 404, "status " + weird);
  const health = await getRaw(base + "/health", auth);
  assert.equal(JSON.parse(health.body).bridge, "agent-shell");
  assert.equal(JSON.parse(health.body).authRequired, true);
  void get;
});

test("AGENT_SHELL_REQUIRE_TOKEN=0 keeps a loopback hub anonymous", async (t) => {
  const savedHome = process.env.HOME;
  const savedFlag = process.env.AGENT_SHELL_REQUIRE_TOKEN;
  const home = await mkdtemp(join(tmpdir(), "agent-shell-hub-"));
  t.after(async () => {
    process.env.HOME = savedHome;
    if (savedFlag === undefined) delete process.env.AGENT_SHELL_REQUIRE_TOKEN;
    else process.env.AGENT_SHELL_REQUIRE_TOKEN = savedFlag;
    await rm(home, { recursive: true, force: true });
  });
  process.env.HOME = home;
  process.env.AGENT_SHELL_REQUIRE_TOKEN = "0";
  const hub = await startHub({ host: "127.0.0.1", port: 0, stateDir: join(home, "state"), adapters: [] });
  t.after(() => hub.close());
  const base = `http://127.0.0.1:${hub.config.port}`;
  assert.equal(hub.config.authRequired, false);
  assert.equal((await getRaw(base + "/health")).status, 200);
  assert.equal((await getRaw(base + "/nope")).status, 404);
  // The opt-out never widens past loopback.
  const remote = await startHub({ host: "0.0.0.0", port: 0, stateDir: join(home, "remote"), adapters: [] });
  t.after(() => remote.close());
  assert.equal(remote.config.authRequired, true);
  assert.equal((await getRaw(`http://127.0.0.1:${remote.config.port}/health`)).status, 401);
});
