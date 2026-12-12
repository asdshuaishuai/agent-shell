import assert from "node:assert/strict";
import { mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

import { startHub } from "../core/hub.mjs";
import { modelRoutes, publicProvider } from "../core/models.mjs";
import { connectWebSocket } from "../core/ws-client.mjs";
import { createStepAdapter } from "../stepcode/adapter.mjs";

test("a provider is said by where it is served from, and by nothing else", () => {
  const said = publicProvider({
    id: "teleai",
    baseUrl: "https://api-maas.teleai.com.cn/v1",
    api: "openai-responses",
    apiKey: "sk-literal-0123456789",
    headers: { "x-secret": "op read op://vault/item" },
    authHeader: true,
    models: [{ id: "xing4.1-preview", name: "Xing" }, "plain-id", { note: "no id" }, 42],
  });
  assert.deepEqual(said, {
    id: "teleai",
    baseUrl: "https://api-maas.teleai.com.cn/v1",
    api: "openai-responses",
    models: ["xing4.1-preview", "plain-id"],
  });
  const text = JSON.stringify(said);
  for (const keptOut of ["sk-literal", "x-secret", "op read", "authHeader"]) {
    assert.equal(text.includes(keptOut), false, keptOut);
  }

  // An endpoint that carries a credential in its query loses it on the way.
  assert.equal(
    publicProvider({ id: "proxy", baseUrl: "https://proxy.example/v1?api_key=abc123" }).baseUrl,
    "https://proxy.example/v1?api_key=***",
  );
  assert.deepEqual(publicProvider({ id: "bare" }), {
    id: "bare",
    baseUrl: null,
    api: null,
    models: [],
  });
  assert.equal(publicProvider(null), null);
  assert.equal(publicProvider(["not", "a", "provider"]), null);
});

test("the route answers /models for an agent, and nothing for one that does not say", async () => {
  const entry = { adapter: { id: "step" } };
  const route = modelRoutes({
    providersOf: async () => [{ id: "a", baseUrl: "https://a.example", apiKey: "never-leaves" }],
  });
  assert.equal(await route(new URL("http://x/health"), entry), null);

  const answer = await route(new URL("http://x/models"), entry);
  assert.equal(answer.status, undefined);
  assert.deepEqual(answer.body, {
    ok: true,
    agent: "step",
    providers: [{ id: "a", baseUrl: "https://a.example", api: null, models: [] }],
  });

  // An agent served by a plugin that registered over /register says nothing.
  const silent = modelRoutes({ providersOf: async () => null });
  const zcode = await silent(new URL("http://x/models"), { link: { agent: { id: "zcode" } } });
  assert.deepEqual(zcode.body, { ok: true, agent: "zcode", providers: [] });

  const logs = [];
  const broken = modelRoutes({
    providersOf: async () => {
      throw Object.assign(new Error("EACCES: /Users/someone/.stepcode/models.json"), {
        code: "EACCES",
      });
    },
    log: (line) => logs.push(line),
  });
  const failed = await broken(new URL("http://x/models"), entry);
  assert.equal(failed.status, 500);
  assert.deepEqual(failed.body, { ok: false, error: "internal error" });
  assert.equal(JSON.stringify(failed).includes("someone"), false, "no path reaches the client");
  assert.deepEqual(logs, ["models: EACCES"]);
});

test("the StepCode adapter says where its models are served from, and nothing of how to reach them", async (t) => {
  const home = await mkdtemp(join(tmpdir(), "agent-shell-models-"));
  const managed = {
    HOME: home,
    AGENT_SHELL_STEP_BIN: join(home, "no-step-there"),
    AGENT_SHELL_STEP_AGENT_DIR: join(home, ".stepcode", "agent"),
    AGENT_SHELL_STEP_CONFIG: join(home, "config.toml"),
  };
  const before = Object.fromEntries(Object.keys(managed).map((key) => [key, process.env[key]]));
  Object.assign(process.env, managed);
  const adapter = createStepAdapter({ log: () => {} });
  t.after(async () => {
    adapter.close();
    for (const [key, value] of Object.entries(before)) {
      if (value === undefined) delete process.env[key];
      else process.env[key] = value;
    }
    await rm(home, { recursive: true, force: true });
  });

  assert.deepEqual(await adapter.modelProviders(), [], "no file, nothing said");

  // Where StepCode's documentation puts it: a provider with its credentials
  // as a literal, as an environment reference and as a command.
  await mkdir(join(home, ".stepcode"), { recursive: true });
  await writeFile(
    join(home, ".stepcode", "models.json"),
    JSON.stringify({
      providers: {
        teleai: {
          baseUrl: "https://api-maas.teleai.com.cn/v1",
          api: "openai-responses",
          apiKey: "sk-literal-0123456789",
          headers: { "x-secret": "!op read 'op://vault/item/secret'" },
          models: [{ id: "xing4.1-preview", name: "Xing 4.1" }],
        },
        local: {
          baseUrl: "http://localhost:11434/v1",
          api: "openai-completions",
          apiKey: "$MY_API_KEY",
          models: ["llama3.1:8b"],
        },
      },
    }),
  );
  const providers = await adapter.modelProviders();
  assert.deepEqual(providers, [
    { id: "teleai", baseUrl: "https://api-maas.teleai.com.cn/v1", api: "openai-responses", models: ["xing4.1-preview"] },
    { id: "local", baseUrl: "http://localhost:11434/v1", api: "openai-completions", models: ["llama3.1:8b"] },
  ]);
  const said = JSON.stringify(providers);
  for (const keptOut of ["sk-literal", "MY_API_KEY", "op read", "x-secret"]) {
    assert.equal(said.includes(keptOut), false, keptOut);
  }

  // Where StepCode keeps it stands over the other place.
  await mkdir(managed.AGENT_SHELL_STEP_AGENT_DIR, { recursive: true });
  await writeFile(
    join(managed.AGENT_SHELL_STEP_AGENT_DIR, "models.json"),
    JSON.stringify({ providers: { first: { baseUrl: "https://first.example/v1" } } }),
  );
  assert.deepEqual(await adapter.modelProviders(), [
    { id: "first", baseUrl: "https://first.example/v1", api: null, models: [] },
  ]);

  // One StepCode cannot load says nothing, and does not fall back.
  await writeFile(join(managed.AGENT_SHELL_STEP_AGENT_DIR, "models.json"), "{ not json");
  assert.deepEqual(await adapter.modelProviders(), []);
});

test("the hub serves an agent's model endpoints over HTTP, behind the token", async (t) => {
  const home = await mkdtemp(join(tmpdir(), "agent-shell-models-"));
  const saved = process.env.AGENT_SHELL_REQUIRE_TOKEN;
  t.after(async () => {
    if (saved === undefined) delete process.env.AGENT_SHELL_REQUIRE_TOKEN;
    else process.env.AGENT_SHELL_REQUIRE_TOKEN = saved;
    await rm(home, { recursive: true, force: true });
  });
  process.env.AGENT_SHELL_REQUIRE_TOKEN = "1";

  const talking = {
    id: "talking",
    title: "Talking",
    protocol: "acp",
    wsPath: "/talking",
    available: true,
    health: () => ({ available: true, hosts: [] }),
    workspacesPayload: async () => ({ agent: "talking", workspaces: [] }),
    attach: () => {},
    modelProviders: async () => [
      { id: "teleai", baseUrl: "https://api-maas.teleai.com.cn/v1", api: "openai-responses", apiKey: "never-leaves", models: [] },
    ],
  };
  const silent = {
    ...talking,
    id: "silent",
    wsPath: "/silent",
    modelProviders: undefined,
  };
  const hub = await startHub({
    host: "127.0.0.1",
    port: 0,
    stateDir: join(home, "state"),
    adapters: [() => talking, () => silent],
  });
  t.after(() => hub.close());
  const base = `http://127.0.0.1:${hub.config.port}`;
  const token = (await readFile(hub.config.tokenFile, "utf8")).trim();
  const get = (path, authorized = true) =>
    fetch(base + path, {
      headers: authorized ? { authorization: "Bearer " + token } : {},
    }).then(async (response) => ({ status: response.status, body: await response.json() }));

  assert.equal((await get("/models?agent=talking", false)).status, 401, "the token is asked for");
  assert.equal((await get("/models?agent=nobody")).status, 404);

  const listed = await get("/models?agent=talking");
  assert.equal(listed.status, 200);
  assert.deepEqual(listed.body, {
    ok: true,
    agent: "talking",
    providers: [{ id: "teleai", baseUrl: "https://api-maas.teleai.com.cn/v1", api: "openai-responses", models: [] }],
  });
  assert.deepEqual((await get("/models?agent=silent")).body.providers, [], "an agent that says nothing says nothing");

  // It is a catalog, not a socket.
  await assert.rejects(
    connectWebSocket(`ws://127.0.0.1:${hub.config.port}/models?agent=talking`, {
      headers: { authorization: "Bearer " + token },
    }),
  );
});
