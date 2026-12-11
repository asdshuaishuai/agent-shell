import assert from "node:assert/strict";
import { PassThrough } from "node:stream";
import test from "node:test";

import { readLines } from "../core/lines.mjs";

function reader(maxLine) {
  const stream = new PassThrough();
  const lines = [];
  const state = readLines(stream, (line) => lines.push(line), { maxLine });
  return { stream, lines, state };
}

test("lines are split across chunk boundaries", () => {
  const { stream, lines } = reader(1024);
  stream.write('{"id":1}\n{"i');
  stream.write('d":2}\n\n   \n{"id":3}\n');
  assert.deepEqual(lines, ['{"id":1}', '{"id":2}', '{"id":3}']);
});

test("a line past the cap is dropped and its tail is discarded", () => {
  const { stream, lines, state } = reader(1024);
  const junk = "x".repeat(5000);
  for (let offset = 0; offset < junk.length; offset += 300) {
    stream.write(junk.slice(offset, offset + 300));
  }
  assert.ok(state.buffered <= 1024, "buffer stays bounded while no newline arrives");
  stream.write("x-tail\n{\"id\":1}\n");
  assert.deepEqual(lines, ['{"id":1}']);
});

test("several oversized lines in a row do not hide the next real one", () => {
  const { stream, lines } = reader(64);
  stream.write("a".repeat(200) + "\n" + "b".repeat(200) + "\n" + '{"id":9}\n');
  assert.deepEqual(lines, ['{"id":9}']);
});
