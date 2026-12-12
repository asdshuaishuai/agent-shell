import assert from "node:assert/strict";
import test from "node:test";

import { DEFAULT_MAX_FRAME, WsPeer, acceptKey, encodeFrame } from "../core/ws.mjs";

import { FakeSocket, clientFrame, closeCode } from "./helpers.mjs";

function peerWith(options = {}) {
  const socket = new FakeSocket();
  const texts = [];
  let closes = 0;
  const peer = new WsPeer(socket, {
    onText: (text) => texts.push(text),
    onClose: () => {
      closes += 1;
    },
    ...options,
  });
  return { socket, peer, texts, closes: () => closes };
}

test("a masked text frame is delivered once", () => {
  const { socket, peer, texts } = peerWith();
  socket.emit("data", clientFrame(0x1, "hello bridge"));
  assert.deepEqual(texts, ["hello bridge"]);
  assert.equal(peer.closed, false);
});

test("a frame split across many reads is reassembled without leftovers", () => {
  const { socket, texts, peer } = peerWith();
  feed(socket, clientFrame(0x1, "x".repeat(70000)), 4096);
  assert.equal(texts.length, 1);
  assert.equal(texts[0].length, 70000);
  assert.equal(peer.buffered, 0);
  assert.equal(peer.chunks.length, 0);
});

test("a small frame split at every byte is reassembled", () => {
  const { socket, texts } = peerWith();
  const frame = clientFrame(0x1, "one byte at a time");
  for (const byte of frame) socket.emit("data", Buffer.from([byte]));
  assert.deepEqual(texts, ["one byte at a time"]);
});

test("several frames in one read keep their order", () => {
  const { socket, texts } = peerWith();
  socket.emit(
    "data",
    Buffer.concat([clientFrame(0x1, "one"), clientFrame(0x1, "two"), clientFrame(0x1, "three")]),
  );
  assert.deepEqual(texts, ["one", "two", "three"]);
});

test("a fragmented message is delivered as one text", () => {
  const { socket, texts } = peerWith();
  socket.emit("data", clientFrame(0x1, "al", { fin: false }));
  socket.emit("data", clientFrame(0x0, "pha ", { fin: false }));
  socket.emit("data", clientFrame(0x0, "beta", { fin: true }));
  assert.deepEqual(texts, ["alpha beta"]);
});

/** Feeds `bytes` to the socket in reads of `size` bytes. */
function feed(socket, bytes, size) {
  for (let offset = 0; offset < bytes.length; offset += size) {
    socket.emit("data", bytes.subarray(offset, Math.min(bytes.length, offset + size)));
  }
}

test("a full-size message arriving in small reads is accepted", () => {
  const { socket, texts } = peerWith();
  const piece = 64 * 1024;
  for (let sent = 0; sent < DEFAULT_MAX_FRAME; sent += piece) {
    const last = sent + piece >= DEFAULT_MAX_FRAME;
    feed(socket, clientFrame(sent === 0 ? 0x1 : 0x0, "y".repeat(piece), { fin: last }), 4096);
  }
  assert.equal(texts.length, 1);
  assert.equal(texts[0].length, DEFAULT_MAX_FRAME);
});

test("a client dribbling one byte per read is cut off instead of buffered", () => {
  const { socket, texts, closes } = peerWith();
  const frame = clientFrame(0x1, "z".repeat(16 * 1024));
  for (const byte of frame) {
    socket.emit("data", Buffer.from([byte]));
    if (socket.ended) break;
  }
  assert.deepEqual(texts, []);
  assert.equal(closeCode(socket), 1009);
  assert.equal(closes(), 1);
  assert.equal(socket.written.length, 1);
});

test("an unmasked client frame is a protocol error", () => {
  const { socket, peer, texts, closes } = peerWith();
  socket.emit("data", encodeFrame(0x1, Buffer.from("hello")));
  assert.deepEqual(texts, []);
  assert.equal(closeCode(socket), 1002);
  assert.equal(peer.closed, true);
  assert.equal(closes(), 1);
});

test("an oversized frame is refused before its body arrives", () => {
  const { socket, texts, closes } = peerWith({ maxFrame: 1024 });
  const header = Buffer.alloc(10);
  header[0] = 0x81;
  header[1] = 0x80 | 127;
  header.writeBigUInt64BE(BigInt(4096), 2);
  socket.emit("data", Buffer.concat([header, Buffer.from([1, 2, 3, 4])]));
  assert.deepEqual(texts, []);
  assert.equal(closeCode(socket), 1009);
  assert.equal(closes(), 1);
});

test("a fragment stream cannot exceed the frame limit in total", () => {
  const { socket, texts, closes } = peerWith({ maxFrame: 1024 });
  socket.emit("data", clientFrame(0x1, "a".repeat(800), { fin: false }));
  socket.emit("data", clientFrame(0x0, "b".repeat(800), { fin: false }));
  assert.deepEqual(texts, []);
  assert.equal(closeCode(socket), 1009);
  assert.equal(closes(), 1);
});

test("malformed frames are protocol errors", () => {
  const cases = {
    "oversized control frame": clientFrame(0x9, "p".repeat(126)),
    "fragmented control frame": clientFrame(0x9, "ping", { fin: false }),
    "continuation without a start": clientFrame(0x0, "orphan"),
    "interleaved text message": Buffer.concat([
      clientFrame(0x1, "start", { fin: false }),
      clientFrame(0x1, "other"),
    ]),
    "unsupported opcode": clientFrame(0x2, "binary"),
    "reserved bits": Buffer.from([0xc1, 0x80 | 1, 1, 2, 3, 4, 0x20]),
  };
  for (const [name, bytes] of Object.entries(cases)) {
    const { socket, texts, closes } = peerWith();
    socket.emit("data", bytes);
    assert.deepEqual(texts, [], name);
    assert.equal(closeCode(socket), 1002, name);
    assert.equal(closes(), 1, name);
  }
});

test("invalid UTF-8 closes the connection", () => {
  const { socket, texts, closes } = peerWith();
  const body = Buffer.from([0x66, 0x6f, 0x6f, 0xff]);
  socket.emit("data", clientFrame(0x1, body));
  assert.deepEqual(texts, []);
  assert.equal(closeCode(socket), 1007);
  assert.equal(closes(), 1);
});

test("a ping is answered with the same payload and nothing is delivered", () => {
  const { socket, texts } = peerWith();
  socket.emit("data", clientFrame(0x9, "keepalive"));
  assert.deepEqual(texts, []);
  const pong = socket.written.at(-1);
  assert.equal(pong[0], 0x8a);
  assert.equal(pong.subarray(2).toString(), "keepalive");
});

test("a close frame is reported exactly once and later reads are ignored", () => {
  const { socket, texts, closes } = peerWith();
  socket.emit("data", clientFrame(0x8, ""));
  socket.emit("data", clientFrame(0x1, "late"));
  socket.emit("close");
  assert.deepEqual(texts, []);
  assert.equal(closes(), 1);
});

test("a client that only shuts its half down is gone, not held", () => {
  // An app that is killed, or loses its network, sends no close frame: the
  // hub hears only the end of what the client had to say, and no `close`
  // comes until it ends its own half.
  const { socket, closes } = peerWith();
  socket.emit("end");
  assert.equal(socket.ended, true, "the hub ends its own half in answer");
  assert.equal(closes(), 1, "and lets go of the peer, once");
  socket.emit("close");
  assert.equal(closes(), 1);
});

test("send writes an unmasked server frame", () => {
  const { socket, peer } = peerWith();
  peer.send("hello client");
  assert.equal(socket.written[0][0], 0x81);
  assert.equal(socket.written[0][1] & 0x80, 0);
  assert.equal(socket.written[0].subarray(2).toString(), "hello client");
});

test("the handshake accept key follows RFC 6455", () => {
  assert.equal(acceptKey("dGhlIHNhbXBsZSBub25jZQ=="), "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=");
});
