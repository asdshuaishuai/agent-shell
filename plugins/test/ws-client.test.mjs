import assert from "node:assert/strict";
import { createServer } from "node:net";
import test from "node:test";

import { connectWebSocket } from "../core/ws-client.mjs";
import { acceptKey } from "../core/ws.mjs";

/** One-shot server that records the handshake and completes the upgrade. */
async function handshakeServer(t) {
  const seen = { request: null };
  const sockets = new Set();
  const server = createServer((socket) => {
    sockets.add(socket);
    socket.on("close", () => sockets.delete(socket));
    let buffer = "";
    socket.on("data", (chunk) => {
      buffer += chunk.toString("utf8");
      if (seen.request || !buffer.includes("\r\n\r\n")) return;
      seen.request = buffer;
      const key = /sec-websocket-key:\s*(.+)/i.exec(buffer)?.[1]?.trim();
      socket.write(
        [
          "HTTP/1.1 101 Switching Protocols",
          "Upgrade: websocket",
          "Connection: Upgrade",
          `Sec-WebSocket-Accept: ${acceptKey(key)}`,
          "",
          "",
        ].join("\r\n"),
      );
    });
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  t.after(() => {
    for (const socket of sockets) socket.destroy();
    return new Promise((resolve) => server.close(resolve));
  });
  return { seen, port: server.address().port };
}

test("a plugin links to the hub with the token in a header, not in the URL", async (t) => {
  const { seen, port } = await handshakeServer(t);
  const socket = await connectWebSocket(`ws://127.0.0.1:${port}/register`, {
    headers: { authorization: "Bearer shared-secret-token" },
  });
  t.after(() => socket.close());
  assert.match(seen.request, /^authorization: Bearer shared-secret-token\r$/im);
  assert.match(seen.request, /^GET \/register HTTP\/1\.1\r$/m);
  assert.equal(seen.request.includes("token="), false);
});

test("a header that could forge another handshake line is refused before dialing", async () => {
  // The check runs before any socket is opened, so it throws synchronously.
  assert.throws(
    () =>
      connectWebSocket("ws://127.0.0.1:1/register", {
        headers: { authorization: "x\r\nHost: evil.example" },
      }),
    /invalid websocket handshake header/,
  );
  assert.throws(
    () => connectWebSocket("ws://127.0.0.1:1/register", { headers: { "bad:name": "x" } }),
    /invalid websocket handshake header/,
  );
});
