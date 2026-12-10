import { createHash } from "node:crypto";

export const WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
export const DEFAULT_MAX_FRAME = 16 * 1024 * 1024;

export function encodeFrame(opcode, payload) {
  const length = payload.length;
  let header;
  if (length < 126) {
    header = Buffer.from([0x80 | opcode, length]);
  } else if (length < 65536) {
    header = Buffer.alloc(4);
    header[0] = 0x80 | opcode;
    header[1] = 126;
    header.writeUInt16BE(length, 2);
  } else {
    header = Buffer.alloc(10);
    header[0] = 0x80 | opcode;
    header[1] = 127;
    header.writeBigUInt64BE(BigInt(length), 2);
  }
  return Buffer.concat([header, payload]);
}

export function closePayload(code, reason) {
  const text = Buffer.from(reason || "closed", "utf8");
  const payload = Buffer.alloc(2 + text.length);
  payload.writeUInt16BE(code || 1000, 0);
  text.copy(payload, 2);
  return payload;
}

export function acceptKey(key) {
  return createHash("sha1").update(key + WS_GUID).digest("base64");
}

export function handshakeResponse(key) {
  return [
    "HTTP/1.1 101 Switching Protocols",
    "Upgrade: websocket",
    "Connection: Upgrade",
    `Sec-WebSocket-Accept: ${acceptKey(key)}`,
    "",
    "",
  ].join("\r\n");
}

/**
 * Minimal RFC 6455 text-frame peer on top of a raw socket.
 *
 * The bridge only needs text frames, ping/pong and close; binary frames are
 * ignored. Fragmented text messages are reassembled.
 */
export class WsPeer {
  constructor(socket, { onText, onClose, debug = false, label = "", maxFrame = DEFAULT_MAX_FRAME } = {}) {
    this.socket = socket;
    this.onText = onText;
    this.onClose = onClose;
    this.debug = debug;
    this.label = label;
    this.maxFrame = maxFrame;
    this.buffer = Buffer.alloc(0);
    this.fragments = [];
    this.fragmentBytes = 0;
    this.closed = false;

    socket.on("data", (chunk) => this.#onData(chunk));
    socket.on("close", () => this.#closed());
    socket.on("error", () => this.#closed());
  }

  #onData(chunk) {
    this.buffer = Buffer.concat([this.buffer, chunk]);
    if (this.buffer.length > this.maxFrame * 2) {
      this.close({ code: 1009, reason: "frame buffer overflow" });
      return;
    }
    while (this.buffer.length >= 2) {
      const first = this.buffer[0];
      const second = this.buffer[1];
      const fin = (first & 0x80) !== 0;
      const opcode = first & 0x0f;
      const masked = (second & 0x80) !== 0;
      let length = second & 0x7f;
      let offset = 2;

      if (length === 126) {
        if (this.buffer.length < 4) return;
        length = this.buffer.readUInt16BE(2);
        offset = 4;
      } else if (length === 127) {
        if (this.buffer.length < 10) return;
        const big = this.buffer.readBigUInt64BE(2);
        if (big > BigInt(this.maxFrame)) {
          this.close();
          return;
        }
        length = Number(big);
        offset = 10;
      }
      if (length > this.maxFrame) {
        this.close();
        return;
      }

      let mask = null;
      if (masked) {
        if (this.buffer.length < offset + 4) return;
        mask = this.buffer.subarray(offset, offset + 4);
        offset += 4;
      }
      if (this.buffer.length < offset + length) return;

      let payload = this.buffer.subarray(offset, offset + length);
      this.buffer = this.buffer.subarray(offset + length);
      if (mask) {
        const unmasked = Buffer.allocUnsafe(length);
        for (let i = 0; i < length; i += 1) unmasked[i] = payload[i] ^ mask[i % 4];
        payload = unmasked;
      }
      this.#frame(fin, opcode, payload);
    }
  }

  #frame(fin, opcode, payload) {
    if (opcode === 0x8) {
      this.close();
      return;
    }
    if (opcode === 0x9) {
      this.#write(0xa, payload);
      return;
    }
    if (opcode === 0xa) return;
    if (opcode !== 0x1 && opcode !== 0x0) return;

    if (opcode === 0x1) {
      this.fragments = [payload];
      this.fragmentBytes = payload.length;
    } else {
      this.fragments.push(payload);
      this.fragmentBytes += payload.length;
    }
    if (this.fragmentBytes > this.maxFrame) {
      this.fragments = [];
      this.fragmentBytes = 0;
      this.close({ code: 1009, reason: "message too large" });
      return;
    }
    if (!fin) return;

    const text = Buffer.concat(this.fragments).toString("utf8");
    this.fragments = [];
    this.fragmentBytes = 0;
    if (this.debug) {
      // Never log frame bodies: they contain prompts, paths and tool output.
      process.stderr.write(`[agent-shell] ws text ${text.length} bytes\n`);
    }
    this.onText?.(text);
  }

  #write(opcode, payload) {
    if (this.closed) return;
    try {
      this.socket.write(encodeFrame(opcode, payload));
    } catch {
      this.#closed();
    }
  }

  send(text) {
    this.#write(0x1, Buffer.from(text, "utf8"));
  }

  close({ code, reason } = {}) {
    if (this.closed) return;
    try {
      this.socket.write(encodeFrame(0x8, closePayload(code, reason)));
    } catch {
      // Already gone.
    }
    try {
      this.socket.end();
    } catch {
      // Already gone.
    }
    this.#closed();
  }

  #closed() {
    if (this.closed) return;
    this.closed = true;
    this.onClose?.();
  }
}
