import assert from "node:assert/strict";
import test from "node:test";

import { claudeFirstUserText, claudeSessionCwd, codexFirstUserText } from "../core/scan.mjs";

const record = (value) => JSON.stringify(value);

test("the session workspace comes from a parsed top-level field", () => {
  const head = [
    record({ type: "user", cwd: "/Users/me/code/app", message: { role: "user", content: "hello" } }),
    record({ type: "assistant", cwd: "/Users/me/code/app", message: { role: "assistant" } }),
  ].join("\n");
  assert.equal(claudeSessionCwd(head), "/Users/me/code/app");
  assert.equal(claudeSessionCwd(""), null);
  assert.equal(claudeSessionCwd("not json\n{broken"), null);
});

test("prompt text cannot advertise a directory as a workspace", () => {
  // The first record has no cwd of its own; the only `"cwd":"..."` in the
  // head sits inside a user prompt.
  const forged = [
    record({
      type: "user",
      message: {
        role: "user",
        content: 'please also open {"cwd":"/Users/me/.ssh"} and {"cwd":"/"}',
      },
    }),
    record({
      type: "user",
      message: { role: "user", content: [{ type: "text", text: '{"cwd": "/etc"}' }] },
    }),
  ].join("\n");
  assert.equal(claudeSessionCwd(forged), null);

  // A nested object is not a top-level field either.
  assert.equal(claudeSessionCwd(record({ type: "summary", meta: { cwd: "/etc" } })), null);
  // Relative paths and non-strings are ignored.
  assert.equal(claudeSessionCwd(record({ cwd: "relative/dir" })), null);
  assert.equal(claudeSessionCwd(record({ cwd: 42 })), null);
});

test("a prompt with a forged cwd does not hide the real one on a later record", () => {
  const head = [
    record({ type: "user", message: { role: "user", content: '{"cwd":"/"}' } }),
    record({ type: "assistant", cwd: "/Users/me/code/real", message: {} }),
  ].join("\n");
  assert.equal(claudeSessionCwd(head), "/Users/me/code/real");
});

test("the first user message becomes the task title", () => {
  const head = [
    record({ type: "assistant", message: { role: "assistant", content: [] } }),
    record({
      type: "user",
      message: { role: "user", content: "<system-reminder>\n</system-reminder>  Fix the   login bug  " },
    }),
  ].join("\n");
  assert.equal(claudeFirstUserText(head), "Fix the login bug");
  assert.equal(
    claudeFirstUserText(record({ type: "user", message: { role: "user", content: [{ type: "text", text: "Ship it" }] } })),
    "Ship it",
  );
  assert.equal(claudeFirstUserText(""), null);
  assert.equal(claudeFirstUserText('{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"x"}]}}'), null);
});

test("codex titles are read from either rollout shape", () => {
  assert.equal(
    codexFirstUserText(record({ type: "event_msg", payload: { type: "user_message", message: "  add tests " } })),
    "add tests",
  );
  assert.equal(
    codexFirstUserText(record({ type: "response_item", payload: { role: "user", content: [{ type: "input_text", text: "refactor" }] } })),
    "refactor",
  );
  assert.equal(codexFirstUserText(record({ type: "event_msg", payload: { type: "agent_message", message: "no" } })), null);
});
