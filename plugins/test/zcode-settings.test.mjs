import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

import { createZcodeAdapter } from "../zcode/adapter.mjs";

import { fakePeer } from "./helpers.mjs";

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** Polls until `check` is true; the spawned script needs a moment. */
async function waitFor(check, timeoutMs = 8000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (await check()) return;
    await sleep(20);
  }
  assert.fail("condition was not reached in time");
}

/**
 * A stand-in ZCode app-server: it answers with the settings the real one
 * sends, refuses what the real one refuses, and tells subscribers of every
 * change the way the real one does.
 */
const FAKE_ZCODE = `
const fs = require("node:fs");
const readline = require("node:readline");
const log = (method, params) => {
  if (process.env.FAKE_ZCODE_LOG) fs.appendFileSync(process.env.FAKE_ZCODE_LOG, JSON.stringify({ method, params }) + "\\n");
};
const send = (message) => process.stdout.write(JSON.stringify(message) + "\\n");
const reply = (id, result) => send({ id, result });
const fail = (id, code, message) => send({ id, error: { code, message } });
const MODELS = [
  {
    ref: { providerId: "p1", modelId: "one" },
    label: "One",
    providerLabel: "First",
    reasoning: { levels: [{ value: "off", label: "off" }, { value: "on", label: "on" }], defaultLevel: "on" },
  },
  {
    ref: { providerId: "p2", modelId: "two" },
    label: "Two",
    providerLabel: "Second",
    reasoning: { levels: [{ value: "low", label: "low" }, { value: "high", label: "high" }], defaultLevel: "high" },
  },
  { ref: { providerId: "p3", modelId: "bare" }, label: "Bare", providerLabel: "Third" },
];
const idOf = (model) => model.ref.providerId + "/" + model.ref.modelId;
const levelsOf = (model) => (model?.reasoning?.levels ?? []).map((level) => level.value);
const state = {
  sessionId: "sess_1",
  mode: "build",
  planEnabled: false,
  model: { providerId: "p1", modelId: "one", options: { reasoningLevel: "on" } },
  thought: "on",
};
const current = () => MODELS.find((entry) => idOf(entry) === state.model.providerId + "/" + state.model.modelId);
const settings = (currentOnly) => {
  const levels = levelsOf(current());
  return {
    mode: { current: state.mode },
    permission: { mode: state.mode },
    model: {
      available: currentOnly ? (current() ? [current()] : []) : MODELS,
      current: state.model,
      lastUsed: { providerId: state.model.providerId, modelId: state.model.modelId },
    },
    thoughtLevel: {
      available: levels.map((value) => ({ label: value, value })),
      current: state.thought,
      enabled: levels.length > 0,
    },
  };
};
let revision = 0;
let seq = 0;
let subscribed = false;
const snapshot = (currentOnly = false) => ({
  session: { sessionId: state.sessionId, mode: state.mode },
  projection: { contextUsed: 0, contextWindow: 200000, mode: state.mode },
  settings: settings(currentOnly),
  runtime: { stateRevision: revision },
});
const tell = (reason, modeEvent) => {
  revision += 1;
  if (modeEvent && subscribed) {
    seq += 1;
    send({ method: "session/event", params: { type: "session.updated", payload: modeEvent, seq, sessionId: state.sessionId } });
  }
  send({
    method: "state.updated",
    params: { type: "state.updated", scope: "session", sessionId: state.sessionId, revision, reason, patch: settings(true) },
  });
};
const changeMode = (mode, source) => {
  state.planEnabled = mode === "plan";
  if (!state.planEnabled) state.mode = mode;
  tell("mode_changed", { mode: state.mode, planEnabled: state.planEnabled, previousMode: "build", source });
};
readline.createInterface({ input: process.stdin }).on("line", (line) => {
  let message = {};
  try { message = JSON.parse(line); } catch {}
  const { id, method } = message;
  const params = message.params ?? {};
  log(method, params);
  switch (method) {
    case "session/create":
      state.sessionId = "sess_1";
      reply(id, process.env.FAKE_ZCODE_SILENT ? { session: { sessionId: "sess_1" } } : snapshot());
      return;
    case "session/resume": {
      state.sessionId = params.sessionId;
      state.mode = state.sessionId === "sess_plan" ? "guarded" : "yolo";
      reply(id, snapshot());
      return;
    }
    case "session/events": {
      const inPlan = state.sessionId === "sess_plan";
      reply(id, {
        events: inPlan
          ? [{ type: "session.updated", payload: { mode: "guarded", planEnabled: true }, seq: 1, sessionId: state.sessionId }]
          : [],
      });
      return;
    }
    case "session/subscribe":
      subscribed = true;
      reply(id, {
        eventSeq: seq,
        // What was not told live, the subscription replays.
        events: process.env.FAKE_ZCODE_REPLAY
          ? [{ type: "session.updated", payload: { mode: "guarded", planEnabled: true }, seq: 1, sessionId: state.sessionId }]
          : [],
        sessionId: state.sessionId,
      });
      return;
    case "session/setMode": {
      if (!["plan", "build", "edit", "yolo", "guarded", "auto"].includes(params.mode)) {
        fail(id, -32602, 'Invalid params — mode: Invalid option');
        return;
      }
      changeMode(params.mode, "command");
      reply(id, snapshot(true));
      return;
    }
    case "session/send": {
      reply(id, { accepted: true });
      setTimeout(() => {
        // The plan was approved and left inside the turn: said in the events.
        if (process.env.FAKE_ZCODE_LEAVES_PLAN && state.planEnabled) {
          state.planEnabled = false;
          tell("mode_changed", { mode: state.mode, planEnabled: false, previousPlanEnabled: true, source: "tool" });
        }
        seq += 1;
        send({ method: "session/event", params: { type: "turn.completed", payload: {}, seq, sessionId: state.sessionId } });
      }, 80);
      return;
    }
    case "session/setModel": {
      if (params.persistAsWorkspaceLastUsed !== false) {
        fail(id, -32603, "the workspace's own last-used model would change");
        return;
      }
      const asked = params.model ?? {};
      const model = MODELS.find((entry) => idOf(entry) === asked.providerId + "/" + asked.modelId);
      if (!model) {
        fail(id, -32603, "Provider Registry 中不存在 Model: " + asked.modelId);
        return;
      }
      const levels = levelsOf(model);
      const level = asked.options?.reasoningLevel;
      if (levels.length > 0 && !levels.includes(level)) {
        fail(id, -32603, "Reasoning level is required for " + idOf(model));
        return;
      }
      state.model = { providerId: model.ref.providerId, modelId: model.ref.modelId, ...(levels.length > 0 ? { options: { reasoningLevel: level } } : {}) };
      state.thought = levels.length > 0 ? level : undefined;
      tell("model_changed");
      reply(id, snapshot(true));
      return;
    }
    case "session/setThoughtLevel": {
      if (params.persistAsWorkspaceLastUsed !== false) {
        fail(id, -32603, "the workspace's own last-used thought level would change");
        return;
      }
      if (!levelsOf(current()).includes(params.thoughtLevel)) {
        fail(id, -32603, "Unsupported reasoning effort: " + params.thoughtLevel);
        return;
      }
      state.thought = params.thoughtLevel;
      state.model = { ...state.model, options: { reasoningLevel: params.thoughtLevel } };
      tell("thought_level_changed");
      reply(id, snapshot(true));
      // The same session, changed from ZCode's own window meanwhile.
      if (process.env.FAKE_ZCODE_ELSEWHERE) {
        setTimeout(() => {
          state.model = { providerId: "p2", modelId: "two", options: { reasoningLevel: "low" } };
          state.thought = "low";
          tell("model_changed");
        }, 80);
      }
      return;
    }
    case "session/messages":
      reply(id, { messages: [] });
      return;
    case "session/close":
      reply(id, { closed: true });
      return;
    default:
      reply(id, {});
  }
});
`;

const MANAGED = [
  "HOME",
  "AGENT_SHELL_ZCODE_BIN",
  "AGENT_SHELL_ZCODE_CWD",
  "AGENT_SHELL_ZCODE_IDLE_MS",
  "FAKE_ZCODE_ELSEWHERE",
  "FAKE_ZCODE_LEAVES_PLAN",
  "FAKE_ZCODE_LOG",
  "FAKE_ZCODE_REPLAY",
  "FAKE_ZCODE_SILENT",
];

/**
 * The adapter on the fake host, and one client attached to it. Every request
 * the host received is in `requests()`.
 */
async function open(t, { env = {}, query = "" } = {}) {
  const saved = Object.fromEntries(MANAGED.map((name) => [name, process.env[name]]));
  t.after(() => {
    for (const name of MANAGED) {
      if (saved[name] === undefined) delete process.env[name];
      else process.env[name] = saved[name];
    }
  });
  const home = await mkdtemp(join(tmpdir(), "agent-shell-zcode-"));
  t.after(() => rm(home, { recursive: true, force: true }));
  const requests = join(home, "requests.log");
  await writeFile(join(home, "fake-zcode.cjs"), FAKE_ZCODE);
  // A home of its own: no real Node under ~/.nvm, no real provider config.
  process.env.HOME = home;
  process.env.AGENT_SHELL_ZCODE_BIN = join(home, "fake-zcode.cjs");
  process.env.AGENT_SHELL_ZCODE_CWD = home;
  process.env.AGENT_SHELL_ZCODE_IDLE_MS = "60000";
  process.env.FAKE_ZCODE_LOG = requests;
  for (const [name, value] of Object.entries(env)) process.env[name] = value;

  const adapter = await createZcodeAdapter({ log: () => {}, stateDir: home });
  t.after(() => adapter.close());
  const peer = fakePeer(`ws://127.0.0.1/zcode${query}`);
  await adapter.attach(peer);
  assert.equal(peer.closed, false, "the client was attached");

  const frames = () => peer.sent.map((text) => JSON.parse(text));
  let nextId = 3;
  const say = (message) => peer.onText(JSON.stringify({ jsonrpc: "2.0", ...message }));
  const ask = async (method, params) => {
    const id = nextId++;
    say({ id, method, params });
    await waitFor(() => frames().some((frame) => frame.id === id && frame.method === undefined));
    return frames().find((frame) => frame.id === id && frame.method === undefined);
  };
  const updates = (name) =>
    frames()
      .filter((frame) => frame.method === "session/update" && frame.params.update.sessionUpdate === name)
      .map((frame) => frame.params.update);
  const received = async (method) =>
    (await readFile(requests, "utf8").catch(() => ""))
      .split("\n")
      .filter(Boolean)
      .map((line) => JSON.parse(line))
      .filter((entry) => entry.method === method);
  say({ id: 1, method: "initialize", params: {} });
  say({ id: 2, method: "session/new", params: { cwd: home, mcpServers: [] } });
  await waitFor(() => frames().some((frame) => frame.id === 2 && frame.method === undefined));
  const session = frames().find((frame) => frame.id === 2 && frame.method === undefined);
  return { ask, updates, received, session };
}

test("zcode: a new session says its modes, its models and its thought level", async (t) => {
  const { session } = await open(t);
  assert.equal(session.result.sessionId, "sess_1");
  assert.deepEqual(
    session.result.modes.availableModes.map((mode) => mode.id),
    ["build", "guarded", "plan", "yolo"],
  );
  assert.equal(session.result.modes.currentModeId, "build");
  assert.deepEqual(
    session.result.models.availableModels.map((model) => [model.modelId, model.name, model.description]),
    [
      ["p1/one", "One", "First"],
      ["p2/two", "Two", "Second"],
      ["p3/bare", "Bare", "Third"],
    ],
  );
  assert.equal(session.result.models.currentModelId, "p1/one");
  const [thought] = session.result.configOptions;
  assert.equal(thought.id, "thinking");
  assert.equal(thought.currentValue, "on");
  assert.deepEqual(thought.options, [
    { value: "off", name: "off" },
    { value: "on", name: "on" },
  ]);
});

test("zcode: a host that says nothing of its settings is answered as before", async (t) => {
  const { session } = await open(t, { env: { FAKE_ZCODE_SILENT: "1" } });
  assert.deepEqual(session.result, { sessionId: "sess_1" });
});

test("zcode: a mode asked for becomes the host's own request and is told back", async (t) => {
  const { ask, updates, received } = await open(t);
  assert.deepEqual((await ask("session/set_mode", { sessionId: "sess_1", modeId: "plan" })).result, {});
  await waitFor(() => updates("current_mode_update").length > 0);
  assert.deepEqual(
    updates("current_mode_update").map((update) => update.currentModeId),
    ["plan"],
  );
  assert.deepEqual(await received("session/setMode"), [
    { method: "session/setMode", params: { sessionId: "sess_1", mode: "plan" } },
  ]);
  await ask("session/set_mode", { sessionId: "sess_1", modeId: "yolo" });
  await waitFor(() => updates("current_mode_update").length > 1);
  assert.equal(updates("current_mode_update").at(-1).currentModeId, "yolo");
});

test("zcode: a mode that is not on offer does not reach the host", async (t) => {
  const { ask, updates, received } = await open(t);
  const answer = await ask("session/set_mode", { sessionId: "sess_1", modeId: "edit; rm -rf /" });
  assert.equal(answer.error.code, -32602);
  assert.deepEqual(await received("session/setMode"), []);
  assert.deepEqual(updates("current_mode_update"), []);
});

test("zcode: plan is the mode shown until the turn that leaves it is over", async (t) => {
  const { ask, updates } = await open(t, { env: { FAKE_ZCODE_LEAVES_PLAN: "1" } });
  await ask("session/set_mode", { sessionId: "sess_1", modeId: "plan" });
  const prompt = await ask("session/prompt", {
    sessionId: "sess_1",
    prompt: [{ type: "text", text: "plan this" }],
  });
  assert.deepEqual(prompt.result, { stopReason: "end_turn" });
  assert.deepEqual(
    updates("current_mode_update").map((update) => update.currentModeId),
    ["plan", "build"],
  );
});

test("zcode: a plan turned on in ZCode's window before the first prompt is caught up", async (t) => {
  const { ask, updates } = await open(t, { env: { FAKE_ZCODE_REPLAY: "1" } });
  await ask("session/prompt", {
    sessionId: "sess_1",
    prompt: [{ type: "text", text: "go on" }],
  });
  assert.deepEqual(
    updates("current_mode_update").map((update) => update.currentModeId),
    ["plan"],
  );
});

test("zcode: a model is chosen with a thought level that model has", async (t) => {
  const { ask, updates, received } = await open(t);
  // "on" is not one of Two's: its own default goes instead.
  assert.deepEqual((await ask("session/set_model", { sessionId: "sess_1", modelId: "p2/two" })).result, {});
  await waitFor(() => updates("config_option_update").length > 0);
  assert.equal(updates("current_model_update").at(-1).currentModelId, "p2/two");
  const thought = updates("config_option_update").at(-1).configOptions[0];
  assert.equal(thought.currentValue, "high");
  assert.deepEqual(thought.options.map((option) => option.value), ["low", "high"]);
  assert.deepEqual(await received("session/setModel"), [
    {
      method: "session/setModel",
      params: {
        sessionId: "sess_1",
        model: { providerId: "p2", modelId: "two", options: { reasoningLevel: "high" } },
        persistAsWorkspaceLastUsed: false,
      },
    },
  ]);
  // A model without levels is asked without one, and offers none to choose.
  const count = updates("config_option_update").length;
  await ask("session/set_model", { sessionId: "sess_1", modelId: "p3/bare" });
  await waitFor(() => updates("config_option_update").length > count);
  assert.deepEqual(updates("config_option_update").at(-1).configOptions, []);
  assert.deepEqual((await received("session/setModel")).at(-1).params.model, {
    providerId: "p3",
    modelId: "bare",
  });
  const none = await ask("session/set_config_option", {
    sessionId: "sess_1",
    configId: "thinking",
    value: "high",
  });
  assert.equal(none.error.code, -32602);
  // The level in use goes along when the model has it.
  await ask("session/set_model", { sessionId: "sess_1", modelId: "p1/one" });
  await ask("session/set_config_option", { sessionId: "sess_1", configId: "thinking", value: "off" });
  await ask("session/set_model", { sessionId: "sess_1", modelId: "p1/one" });
  const last = (await received("session/setModel")).at(-1).params.model;
  assert.deepEqual(last, { providerId: "p1", modelId: "one", options: { reasoningLevel: "off" } });
});

test("zcode: a model or a level that is not on offer does not reach the host", async (t) => {
  const { ask, received } = await open(t);
  const model = await ask("session/set_model", { sessionId: "sess_1", modelId: "p9/other" });
  assert.equal(model.error.code, -32602);
  const level = await ask("session/set_config_option", {
    sessionId: "sess_1",
    configId: "thinking",
    value: "xhigh",
  });
  assert.equal(level.error.code, -32602);
  const other = await ask("session/set_config_option", {
    sessionId: "sess_1",
    configId: "permissionMode",
    value: "bypassPermissions",
  });
  assert.equal(other.error.code, -32602);
  assert.deepEqual(await received("session/setModel"), []);
  assert.deepEqual(await received("session/setThoughtLevel"), []);
});

test("zcode: a thought level is asked in the host's terms, and its refusal is passed on", async (t) => {
  const { ask, updates, received } = await open(t);
  const answer = await ask("session/set_config_option", {
    sessionId: "sess_1",
    configId: "thinking",
    value: "off",
  });
  assert.equal(answer.result.configOptions[0].currentValue, "off");
  await waitFor(() => updates("config_option_update").length > 0);
  assert.deepEqual(await received("session/setThoughtLevel"), [
    {
      method: "session/setThoughtLevel",
      params: { sessionId: "sess_1", thoughtLevel: "off", persistAsWorkspaceLastUsed: false },
    },
  ]);
});

test("zcode: what ZCode's own window changed meanwhile is told too", async (t) => {
  const { ask, updates } = await open(t, { env: { FAKE_ZCODE_ELSEWHERE: "1" } });
  await ask("session/set_config_option", { sessionId: "sess_1", configId: "thinking", value: "on" });
  await waitFor(() => updates("current_model_update").length > 0, 4000);
  assert.equal(updates("current_model_update").at(-1).currentModelId, "p2/two");
  assert.equal(updates("config_option_update").at(-1).configOptions[0].currentValue, "low");
});

test("zcode: a session resumed from a task is answered with what it was left in", async (t) => {
  const { session } = await open(t, { query: "?session=sess_plan" });
  assert.equal(session.result.sessionId, "sess_plan");
  // Plan is not among the settings: it was read from the session's events.
  assert.equal(session.result.modes.currentModeId, "plan");
  assert.equal(session.result.models.currentModelId, "p1/one");
});
