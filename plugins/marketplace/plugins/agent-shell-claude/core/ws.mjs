import { createHash } from "node:crypto";

export const WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
export const DEFAULT_MAX_FRAME = 16 * 1024 * 1024;

// A slow client can send a large frame one byte at a time. Keep the number of
// buffered chunks bounded so the parser cannot be turned into a memory sink.
// The byte bound below is the real limit; this only caps per-chunk overhead
// and sits high enough that a full 16 MiB frame in 2 KiB reads still passes.
const MAX_BUFFERED_CHUNKS = 8192;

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
 *
 * Incoming bytes are kept as a list of chunks until a complete frame is
 * available. Concatenating on every `data` event is quadratic for a large
 * frame delivered in small pieces, which a loopback client can exploit to
 * stall the whole hub.
 */
export class WsPeer {
  constructor(socket, { onText, onClose, debug = false, label = "", maxFrame = DEFAULT_MAX_FRAME } = {}) {
    this.socket = socket;
    this.onText = onText;
    this.onClose = onClose;
    this.debug = debug;
    this.label = label;
    this.maxFrame = maxFrame;
    this.chunks = [];
    this.buffered = 0;
    this.fragments = [];
    this.fragmentBytes = 0;
    this.closed = false;

    socket.on("data", (chunk) => this.#onData(chunk));
    socket.on("close", () => this.#closed());
    socket.on("error", () => this.#closed());
    // A client that goes without a close frame, because it was killed or lost
    // its network, only shuts its own half of the connection down. No `close`
    // follows until this side ends its half too, and until then the peer
    // stays attached: the task's host is never free again, and an agent that
    // keeps a few hosts soon refuses every new task.
    socket.on("end", () => this.#ended());
  }

  #ended() {
    if (this.closed) return;
    try {
      this.socket.end();
    } catch {
      // Already gone.
    }
    this.#closed();
  }

  #onData(chunk) {
    if (this.closed) return;
    this.chunks.push(chunk);
    this.buffered += chunk.length;
    if (this.buffered > this.maxFrame * 2 || this.chunks.length > MAX_BUFFERED_CHUNKS) {
      this.close({ code: 1009, reason: "frame buffer overflow" });
      return;
    }
    this.#drain();
  }

  /** Reads `count` bytes from the front without consuming them. */
  #peek(count) {
    const out = Buffer.allocUnsafe(count);
    let copied = 0;
    for (const chunk of this.chunks) {
      const need = count - copied;
      if (chunk.length <= need) {
        chunk.copy(out, copied);
        copied += chunk.length;
        if (copied === count) break;
      } else {
        chunk.copy(out, copied, 0, need);
        break;
      }
    }
    return out;
  }

  /** Consumes exactly `count` bytes. Caller checks `buffered >= count`. */
  #take(count) {
    const out = Buffer.allocUnsafe(count);
    let copied = 0;
    while (copied < count && this.chunks.length > 0) {
      const chunk = this.chunks[0];
      const need = count - copied;
      if (chunk.length <= need) {
        chunk.copy(out, copied);
        copied += chunk.length;
        this.chunks.shift();
      } else {
        chunk.copy(out, copied, 0, need);
        copied += need;
        this.chunks[0] = chunk.subarray(need);
      }
    }
    this.buffered -= copied;
    return out;
  }

  #drain() {
    while (!this.closed) {
      if (this.buffered < 2) return;
      let header = this.#peek(2);
      const first = header[0];
      const second = header[1];
      const fin = (first & 0x80) !== 0;
      const opcode = first & 0x0f;
      const masked = (second & 0x80) !== 0;
      let length = second & 0x7f;
      let offset = 2;

      if ((first & 0x70) !== 0) {
        this.close({ code: 1002, reason: "reserved bits set" });
        return;
      }
      if (length === 126) {
        if (this.buffered < 4) return;
        header = this.#peek(4);
        length = header.readUInt16BE(2);
        offset = 4;
      } else if (length === 127) {
        if (this.buffered < 10) return;
        header = this.#peek(10);
        const big = header.readBigUInt64BE(2);
        if (big > BigInt(this.maxFrame)) {
          this.close({ code: 1009, reason: "frame too large" });
          return;
        }
        length = Number(big);
        offset = 10;
      }
      if (length > this.maxFrame) {
        this.close({ code: 1009, reason: "frame too large" });
        return;
      }
      if (masked) offset += 4;
      const total = offset + length;
      if (this.buffered < total) return;

      const frame = this.#take(total);
      let payload = frame.subarray(offset, total);
      if (masked) {
        const mask = frame.subarray(offset - 4, offset);
        const unmasked = Buffer.allocUnsafe(length);
        for (let i = 0; i < length; i += 1) {
          unmasked[i] = payload[i] ^ mask[i & 3];
        }
        payload = unmasked;
      }
      this.#frame(fin, opcode, masked, payload);
    }
  }

  #frame(fin, opcode, masked, payload) {
    const control = (opcode & 0x08) !== 0;
    if (control && (!fin || payload.length > 125)) {
      this.close({ code: 1002, reason: "invalid control frame" });
      return;
    }
    if (!masked) {
      // RFC 6455: client-to-server frames must be masked.
      this.close({ code: 1002, reason: "client frames must be masked" });
      return;
    }
    if (opcode === 0x8) {
      this.close();
      return;
    }
    if (opcode === 0x9) {
      this.#write(0xa, payload);
      return;
    }
    if (opcode === 0xa) return;
    if (opcode !== 0x1 && opcode !== 0x0) {
      this.close({ code: 1002, reason: "unsupported opcode" });
      return;
    }
    if (opcode === 0x0 && this.fragments.length === 0) {
      this.close({ code: 1002, reason: "unexpected continuation frame" });
      return;
    }
    if (opcode === 0x1 && this.fragments.length > 0) {
      this.close({ code: 1002, reason: "interleaved text message" });
      return;
    }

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

    const bytes = Buffer.concat(this.fragments);
    this.fragments = [];
    this.fragmentBytes = 0;
    let text;
    try {
      text = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
    } catch {
      this.close({ code: 1007, reason: "invalid utf-8" });
      return;
    }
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
    this.chunks = [];
    this.buffered = 0;
    this.fragments = [];
    this.fragmentBytes = 0;
    this.onClose?.();
  }
}
