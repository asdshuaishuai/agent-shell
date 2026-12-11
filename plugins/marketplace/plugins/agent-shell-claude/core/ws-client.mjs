import { randomBytes } from "node:crypto";
import { readFileSync } from "node:fs";
import { connect } from "node:net";
import { connect as connectTls } from "node:tls";

import { envFlag, envStr } from "./env.mjs";
import { acceptKey, closePayload } from "./ws.mjs";

const MAX_FRAME = 16 * 1024 * 1024;

/**
 * Minimal RFC 6455 client, text frames only.
 *
 * A plugin has to dial the hub that already owns the port, so the bridge needs
 * an outbound WebSocket as well. Client frames must be masked, which is the
 * only real difference from the server peer in ./ws.mjs.
 */
function encodeClientFrame(opcode, payload) {
  const mask = randomBytes(4);
  const length = payload.length;
  let header;
  if (length < 126) {
    header = Buffer.from([0x80 | opcode, 0x80 | length]);
  } else if (length < 65536) {
    header = Buffer.alloc(4);
    header[0] = 0x80 | opcode;
    header[1] = 0x80 | 126;
    header.writeUInt16BE(length, 2);
  } else {
    header = Buffer.alloc(10);
    header[0] = 0x80 | opcode;
    header[1] = 0x80 | 127;
    header.writeBigUInt64BE(BigInt(length), 2);
  }
  const masked = Buffer.allocUnsafe(length);
  for (let i = 0; i < length; i += 1) masked[i] = payload[i] ^ mask[i % 4];
  return Buffer.concat([header, mask, masked]);
}

/**
 * Opens ws:// or wss://<host>:<port><path> and resolves once the handshake is
 * done. Plugins normally link over loopback; wss is used when the hub sets
 * `AGENT_SHELL_TLS_CERT`/`AGENT_SHELL_TLS_KEY` and the plugin shares the trust
 * anchor through `AGENT_SHELL_TLS_CA`.
 */
export function connectWebSocket(
  url,
  { onText, onClose, timeoutMs = 10000, headers = {} } = {},
) {
  const target = new URL(url);
  if (target.protocol !== "ws:" && target.protocol !== "wss:") {
    throw new Error("only ws:// or wss:// is supported");
  }
  const extraHeaders = Object.entries(headers).map(([name, value]) => {
    // A header is one line of the handshake; a newline in it would inject
    // a second request, and a colon in the name changes what the line means.
    if (/[\r\n:]/.test(name) || /[\r\n]/.test(String(value))) {
      throw new Error("invalid websocket handshake header");
    }
    return name + ": " + value;
  });
  const secure = target.protocol === "wss:";
  const port = Number(target.port || (secure ? 443 : 80));
  const key = randomBytes(16).toString("base64");
  const ca = envStr("AGENT_SHELL_TLS_CA");
  const connectOptions = { host: target.hostname, port };
  if (ca) connectOptions.ca = readFileSync(ca);
  if (secure) {
    connectOptions.servername = target.hostname;
    connectOptions.rejectUnauthorized = !envFlag("AGENT_SHELL_INSECURE_TLS");
  }

  const socket = secure ? connectTls(connectOptions) : connect(connectOptions);
  let buffer = Buffer.alloc(0);
  let fragments = [];
  let upgraded = false;
  let closed = false;
  let settle;
  const ready = new Promise((resolve, reject) => {
    settle = { resolve, reject };
  });

  function send(text) {
    if (closed) return;
    try {
      socket.write(encodeClientFrame(0x1, Buffer.from(text, "utf8")));
    } catch {
      // gone
    }
  }

  function close({ code, reason } = {}) {
    if (closed) return;
    closed = true;
    try {
      socket.write(encodeClientFrame(0x8, closePayload(code, reason)));
    } catch {
      // gone
    }
    try {
      socket.end();
    } catch {
      // gone
    }
    onClose?.();
  }

  function fail(error) {
    if (closed) return;
    closed = true;
    try {
      socket.destroy();
    } catch {
      // gone
    }
    if (!upgraded) settle.reject(error);
    onClose?.(error);
  }

  function frame(fin, opcode, payload) {
    if (opcode === 0x8) {
      close();
      return;
    }
    if (opcode === 0x9) {
      try {
        socket.write(encodeClientFrame(0xa, payload));
      } catch {
        // gone
      }
      return;
    }
    if (opcode === 0xa) return;
    if (opcode !== 0x1 && opcode !== 0x0) return;
    if (opcode === 0x1) fragments = [payload];
    else fragments.push(payload);
    const total = fragments.reduce((size, part) => size + part.length, 0);
    if (total > MAX_FRAME) {
      fail(new Error("websocket message exceeds 16 MiB"));
      return;
    }
    if (!fin) return;
    const text = Buffer.concat(fragments).toString("utf8");
    fragments = [];
    onText?.(text);
  }

  socket.on("data", (chunk) => {
    buffer = Buffer.concat([buffer, chunk]);
    if (!upgraded && buffer.length > 64 * 1024) {
      fail(new Error("websocket handshake response too large"));
      return;
    }
    if (upgraded && buffer.length > MAX_FRAME * 2) {
      fail(new Error("websocket buffer overflow"));
      return;
    }
    if (!upgraded) {
      const end = buffer.indexOf("\r\n\r\n");
      if (end < 0) return;
      const head = buffer.subarray(0, end).toString("utf8");
      buffer = buffer.subarray(end + 4);
      const status = head.split("\r\n")[0] ?? "";
      if (!/^HTTP\/1\.1 101/.test(status)) {
        fail(new Error("upgrade failed: " + status));
        return;
      }
      const accept = /sec-websocket-accept:\s*(.+)/i.exec(head)?.[1]?.trim();
      if (accept !== acceptKey(key)) {
        fail(new Error("bad Sec-WebSocket-Accept"));
        return;
      }
      upgraded = true;
      settle.resolve({ send, close });
    }
    while (buffer.length >= 2) {
      const first = buffer[0];
      const second = buffer[1];
      const fin = (first & 0x80) !== 0;
      const opcode = first & 0x0f;
      const masked = (second & 0x80) !== 0;
      let length = second & 0x7f;
      let offset = 2;
      if (length === 126) {
        if (buffer.length < 4) return;
        length = buffer.readUInt16BE(2);
        offset = 4;
      } else if (length === 127) {
        if (buffer.length < 10) return;
        const big = buffer.readBigUInt64BE(2);
        if (big > BigInt(MAX_FRAME)) {
          fail(new Error("websocket frame exceeds 16 MiB"));
          return;
        }
        length = Number(big);
        offset = 10;
      }
      if (length > MAX_FRAME) {
        fail(new Error("websocket frame exceeds 16 MiB"));
        return;
      }
      let mask = null;
      if (masked) {
        if (buffer.length < offset + 4) return;
        mask = buffer.subarray(offset, offset + 4);
        offset += 4;
      }
      if (buffer.length < offset + length) return;
      let payload = buffer.subarray(offset, offset + length);
      buffer = buffer.subarray(offset + length);
      if (mask) {
        const unmasked = Buffer.allocUnsafe(length);
        for (let i = 0; i < length; i += 1) unmasked[i] = payload[i] ^ mask[i % 4];
        payload = unmasked;
      }
      frame(fin, opcode, payload);
    }
  });
  socket.on("error", (error) => fail(error));
  socket.on("close", () => fail(new Error("socket closed")));

  const timer = setTimeout(() => fail(new Error("websocket handshake timeout")), timeoutMs);
  timer.unref?.();
  ready.finally(() => clearTimeout(timer)).catch(() => {});

  socket.write(
    [
      "GET " + target.pathname + target.search + " HTTP/1.1",
      "Host: " + target.hostname + ":" + port,
      ...extraHeaders,
      "Upgrade: websocket",
      "Connection: Upgrade",
      "Sec-WebSocket-Key: " + key,
      "Sec-WebSocket-Version: 13",
      "",
      "",
    ].join("\r\n"),
  );

  return ready;
}
