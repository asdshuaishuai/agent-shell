import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import test from "node:test";
import { fileURLToPath } from "node:url";

const PLUGINS = fileURLToPath(new URL("..", import.meta.url));

const SERVER = `
  import { startMcpServer } from "./core/mcp.mjs";
  startMcpServer({
    name: "agent-shell-test",
    version: "0.0.0",
    tools: [
      {
        name: "echo",
        description: "Echoes its text",
        inputSchema: { type: "object", properties: { text: { type: "string" } } },
        handler: async (args) => "hi " + (args.text ?? ""),
      },
      {
        name: "boom",
        description: "Always fails",
        handler: async () => {
          throw new Error("agent is offline token=abcdefghijklmnop");
        },
      },
    ],
  });
`;

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** Runs the connector the way a host does: JSON lines over stdio. */
async function startServer(t) {
  const child = spawn(process.execPath, ["-e", SERVER], { cwd: PLUGINS, stdio: ["pipe", "pipe", "pipe"] });
  const lines = [];
  const waiters = [];
  let buffer = "";
  child.stdout.setEncoding("utf8");
  child.stdout.on("data", (chunk) => {
    buffer += chunk;
    let end;
    while ((end = buffer.indexOf("\n")) >= 0) {
      const line = buffer.slice(0, end);
      buffer = buffer.slice(end + 1);
      const waiter = waiters.shift();
      if (waiter) waiter(JSON.parse(line));
      else lines.push(JSON.parse(line));
    }
  });
  const exited = new Promise((resolve) => child.on("exit", (code, signal) => resolve({ code, signal })));
  t.after(async () => {
    if (child.exitCode !== null || child.signalCode !== null) return;
    child.stdin.end();
    const result = await Promise.race([exited, sleep(2000).then(() => null)]);
    if (result === null) child.kill("SIGKILL");
  });
  return {
    child,
    exited,
    send(raw) {
      child.stdin.write(raw);
    },
    async next() {
      if (lines.length) return lines.shift();
      return new Promise((resolve, reject) => {
        const timer = setTimeout(() => reject(new Error("no reply from MCP server")), 5000);
        waiters.push((value) => {
          clearTimeout(timer);
          resolve(value);
        });
      });
    },
  };
}

const line = (value) => JSON.stringify(value) + "\n";

test("the connector answers the MCP handshake and lists its tools", async (t) => {
  const server = await startServer(t);
  server.send(line({ jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2025-11-25" } }));
  const init = await server.next();
  assert.equal(init.id, 1);
  assert.equal(init.result.protocolVersion, "2025-11-25");
  assert.equal(init.result.serverInfo.name, "agent-shell-test");
  assert.deepEqual(init.result.capabilities, { tools: {} });

  server.send(line({ jsonrpc: "2.0", method: "notifications/initialized" }));
  server.send(line({ jsonrpc: "2.0", id: 2, method: "tools/list" }));
  const listed = await server.next();
  assert.equal(listed.id, 2);
  assert.deepEqual(
    listed.result.tools.map((tool) => tool.name),
    ["echo", "boom"],
  );
});

test("tool calls return text results and failures are reported in-band", async (t) => {
  const server = await startServer(t);
  server.send(line({ jsonrpc: "2.0", id: 3, method: "tools/call", params: { name: "echo", arguments: { text: "there" } } }));
  assert.deepEqual((await server.next()).result, { content: [{ type: "text", text: "hi there" }] });

  server.send(line({ jsonrpc: "2.0", id: 4, method: "tools/call", params: { name: "nope" } }));
  const unknown = await server.next();
  assert.equal(unknown.id, 4);
  assert.equal(unknown.error.code, -32602);

  server.send(line({ jsonrpc: "2.0", id: 5, method: "tools/call", params: { name: "boom" } }));
  const failed = await server.next();
  assert.equal(failed.id, 5);
  assert.equal(failed.result.isError, true);
  assert.match(failed.result.content[0].text, /agent is offline/);
});

test("malformed and oversized input never stops the server", async (t) => {
  const server = await startServer(t);
  server.send("not json at all\n");
  server.send(line({ jsonrpc: "2.0", method: "something/unknown" }));
  server.send(line({ jsonrpc: "2.0", id: 6, method: "unknown/method" }));
  const reply = await server.next();
  assert.equal(reply.id, 6);
  assert.equal(reply.error.code, -32601);

  // An unterminated line beyond the cap is dropped instead of buffered.
  server.send("x".repeat(5 * 1024 * 1024));
  // Bytes that share a line with the dropped ones go with them; the first
  // line after that is served normally.
  server.send("\n" + line({ jsonrpc: "2.0", id: 7, method: "ping" }));
  const ping = await server.next();
  assert.equal(ping.id, 7);
  assert.deepEqual(ping.result, {});

  // A complete line beyond the cap is skipped; the next one still works.
  server.send("y".repeat(5 * 1024 * 1024) + "\n" + line({ jsonrpc: "2.0", id: 8, method: "ping" }));
  assert.equal((await server.next()).id, 8);
});

test("the server exits cleanly when the host goes away mid-write", async (t) => {
  const server = await startServer(t);
  server.send(line({ jsonrpc: "2.0", id: 9, method: "ping" }));
  assert.equal((await server.next()).id, 9);
  // Drop the read end, then ask for one more reply: that write hits EPIPE.
  server.child.stdout.destroy();
  await sleep(100);
  server.send(line({ jsonrpc: "2.0", id: 10, method: "ping" }));
  const result = await Promise.race([server.exited, sleep(4000).then(() => null)]);
  assert.ok(result, "server did not exit");
  assert.equal(result.signal, null);
  assert.equal(result.code, 0);
});
