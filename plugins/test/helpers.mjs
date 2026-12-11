import { EventEmitter } from "node:events";

/** A socket that records what the peer writes back. */
export class FakeSocket extends EventEmitter {
  constructor() {
    super();
    this.written = [];
    this.ended = false;
  }

  write(chunk) {
    this.written.push(Buffer.from(chunk));
    return true;
  }

  end() {
    this.ended = true;
  }
}

/** A masked client frame, the way RFC 6455 requires browsers to send. */
export function clientFrame(opcode, payload, { fin = true, mask = [0x37, 0xfa, 0x21, 0x3d] } = {}) {
  const body = Buffer.from(payload);
  let header;
  if (body.length < 126) {
    header = Buffer.from([(fin ? 0x80 : 0) | opcode, 0x80 | body.length]);
  } else if (body.length < 65536) {
    header = Buffer.from([(fin ? 0x80 : 0) | opcode, 0x80 | 126, body.length >> 8, body.length & 0xff]);
  } else {
    header = Buffer.alloc(10);
    header[0] = (fin ? 0x80 : 0) | opcode;
    header[1] = 0x80 | 127;
    header.writeBigUInt64BE(BigInt(body.length), 2);
  }
  const masked = Buffer.allocUnsafe(body.length);
  for (let i = 0; i < body.length; i += 1) masked[i] = body[i] ^ mask[i % 4];
  return Buffer.concat([header, Buffer.from(mask), masked]);
}

export function closeCode(socket) {
  const last = socket.written.at(-1);
  if (!last || (last[0] & 0x0f) !== 0x8) return null;
  return last.readUInt16BE(2);
}

/** The transport peer handed to adapters, without a socket behind it. */
export function fakePeer(url = "ws://127.0.0.1/x") {
  const events = [];
  const peer = {
    url: new URL(url),
    closed: false,
    host: null,
    pending: [],
    onText: null,
    onClose: null,
    events,
    sent: [],
    send: (text) => peer.sent.push(text),
    close: ({ code, reason } = {}) => {
      if (peer.closed) return;
      peer.closed = true;
      peer.events.push({ code, reason });
      peer.onClose?.();
    },
  };
  return peer;
}

/** An agent that answers every JSON-RPC line with the line it received. */
export const ECHO_AGENT = `
const readline = require("node:readline");
readline.createInterface({ input: process.stdin }).on("line", (line) => {
  let id = null;
  try { id = JSON.parse(line).id; } catch {}
  process.stdout.write(JSON.stringify({ jsonrpc: "2.0", id, result: { received: line } }) + "\\n");
});
`;

/** Starts a throwaway agent process and resolves once it is listening. */
export function startFakeAgent(host) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error("agent did not start")), 5000);
    host.onExit = (reason) => {
      clearTimeout(timer);
      reject(new Error("agent exited early: " + reason));
    };
    // Any stdin write is echoed back; use it as the readiness signal.
    host.onMessage = (message) => {
      if (message?.id === "ready") {
        clearTimeout(timer);
        resolve();
      }
    };
    host.send({ jsonrpc: "2.0", id: "ready", method: "ping" });
  });
}
