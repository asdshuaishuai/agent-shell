import assert from "node:assert/strict";
import { mkdir, mkdtemp, readFile, realpath, rm, symlink, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

import {
  MAX_FILE_BYTES,
  fileRoutes,
  isSecretName,
  listDirectory,
  readFileUnder,
  rootFor,
} from "../core/files.mjs";
import { startHub } from "../core/hub.mjs";

/** A workspace with a little of everything the browser must tell apart. */
async function makeWorkspace() {
  const home = await mkdtemp(join(tmpdir(), "agent-shell-files-"));
  const root = join(home, "project");
  await mkdir(join(root, "lib", "deep"), { recursive: true });
  await mkdir(join(root, "node_modules", "left-behind"), { recursive: true });
  await mkdir(join(root, ".git"), { recursive: true });
  await mkdir(join(home, "elsewhere"));
  await writeFile(join(root, "lib", "main.dart"), "void main() {\n  print(1);\n}\n");
  await writeFile(join(root, "lib", "deep", "notes.md"), "# Notes\n");
  await writeFile(join(root, ".git", "config"), "[core]\n");
  await writeFile(join(root, ".env"), "TOKEN=nope\n");
  await writeFile(join(root, ".env.example"), "TOKEN=\n");
  await writeFile(join(root, "server.pem"), "-----BEGIN-----\n");
  await writeFile(join(root, "plain.txt"), "nothing to hide\n");
  await writeFile(join(home, "elsewhere", "secret.txt"), "out of reach\n");
  await writeFile(join(root, "image.bin"), Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x00, 0x00]));
  await symlink(join(home, "elsewhere"), join(root, "escape"));
  await symlink(join(root, "lib"), join(root, "alias"));
  await symlink(join(root, ".git"), join(root, "to-git"));
  return home;
}

test("a file made to hold credentials is told by its name, a template is not", () => {
  for (const name of [
    ".env",
    ".env.local",
    ".ENV.production",
    "id_ed25519",
    "id_rsa.pub",
    "server.pem",
    "cert.key",
    ".npmrc",
    "credentials.json",
    "service-account.prod.json",
    "secrets.yaml",
    "upload.secret",
  ]) {
    assert.equal(isSecretName(name), true, name);
  }
  for (const name of [
    ".env.example",
    ".env.sample",
    ".env.template",
    "config.toml",
    "environment.dart",
    "keyboard.dart",
    "secretary.md",
    "main.keybindings.json",
  ]) {
    assert.equal(isSecretName(name), false, name);
  }
});

test("only a folder the agent advertised is a root, and only one that is there", async (t) => {
  const home = await makeWorkspace();
  t.after(() => rm(home, { recursive: true, force: true }));
  const root = join(home, "project");
  const roots = [root, join(home, "gone")];
  assert.equal(await rootFor(roots, root), await realpath(root));
  // The same folder in another spelling.
  assert.equal(await rootFor(roots, join(root, "lib", "..")), await realpath(root));
  assert.equal(await rootFor(roots, home), null);
  assert.equal(await rootFor(roots, join(home, "gone")), null);
  assert.equal(await rootFor(roots, ""), null);
  assert.equal(await rootFor(roots, null), null);
  assert.equal(await rootFor(roots, "/et\u0000c"), null);
});

test("a folder is listed folders first, without what is not browsed", async (t) => {
  const home = await makeWorkspace();
  t.after(() => rm(home, { recursive: true, force: true }));
  const root = await realpath(join(home, "project"));

  const top = await listDirectory(root, "");
  assert.equal(top.body.ok, true);
  assert.deepEqual(
    top.body.entries.map((entry) => [entry.name, entry.kind]),
    [
      ["alias", "dir"],
      ["lib", "dir"],
      [".env.example", "file"],
      ["image.bin", "file"],
      ["plain.txt", "file"],
    ],
    "the repository's own folder, dependencies, credentials and a link out of the workspace are left out; a template is not a credential",

  );
  assert.equal(top.body.entries.find((entry) => entry.name === "plain.txt").size, 16);
  assert.equal(top.body.truncated, false);

  // A link to a folder inside the workspace is that folder.
  assert.deepEqual(
    (await listDirectory(root, "alias")).body.entries.map((entry) => entry.name),
    ["deep", "main.dart"],
  );
  assert.deepEqual(
    (await listDirectory(root, "lib/deep")).body.entries.map((entry) => [entry.name, entry.kind]),
    [["notes.md", "file"]],
  );

  // What is not browsed is not there, as far as the answer says.
  for (const path of [".git", ".git/config", "to-git/config", ".env", "escape", "escape/secret.txt", "nope"]) {
    const answer = await listDirectory(root, path);
    assert.equal(answer.status, 404, path);
    assert.deepEqual(answer.body, { ok: false, error: "not found" });
  }
  // Neither is a file asked for as a folder.
  assert.equal((await listDirectory(root, "plain.txt")).status, 404);
});

test("a file is read as text, within limits, and never out of the workspace", async (t) => {
  const home = await makeWorkspace();
  t.after(() => rm(home, { recursive: true, force: true }));
  const root = await realpath(join(home, "project"));

  const main = await readFileUnder(root, "lib/main.dart");
  assert.equal(main.body.content, "void main() {\n  print(1);\n}\n");
  assert.equal(main.body.size, 28);
  assert.equal(main.body.truncated, false);
  assert.equal(main.body.binary, false);
  assert.equal((await readFileUnder(root, "alias/main.dart")).body.content, main.body.content);

  const binary = await readFileUnder(root, "image.bin");
  assert.equal(binary.body.binary, true);
  assert.equal(binary.body.content, "");

  for (const path of [
    "",
    "lib",
    ".env",
    ".env.local",
    "escape/secret.txt",
    "alias/../../elsewhere/secret.txt",
    "../../elsewhere/secret.txt",
    join(home, "elsewhere", "secret.txt"),
    "nope.txt",
  ]) {
    const answer = await readFileUnder(root, path);
    assert.equal(answer.status, 404, path);
  }
  assert.equal((await readFileUnder(root, ".env.example")).body.content, "TOKEN=\n");

  // More than one answer carries: the first part is given, and said to be.
  await writeFile(join(root, "big.log"), "x".repeat(MAX_FILE_BYTES + 500));
  const big = await readFileUnder(root, "big.log");
  assert.equal(big.body.truncated, true);
  assert.equal(big.body.size, MAX_FILE_BYTES + 500);
  assert.equal(big.body.content.length, MAX_FILE_BYTES);
});

test("the routes answer for an agent's workspace only, and say why not", async () => {
  let roots = ["/not-here"];
  let asked = 0;
  const route = fileRoutes({
    rootsOf: async () => {
      asked += 1;
      return roots;
    },
  });
  const url = (path, query) => new URL(`http://x${path}?${new URLSearchParams(query)}`);

  assert.equal(await route(url("/workspaces", {}), {}), null, "some other route");
  // A workspace that is gone, and a folder of the client's own choosing, are
  // both not one the agent serves.
  assert.equal((await route(url("/files", { cwd: "/not-here" }), {})).status, 403);
  assert.equal(
    (await route(url("/files", { cwd: "/somewhere-else" }), {})).status,
    403,
  );
  assert.equal((await route(url("/file", { cwd: "/somewhere-else", path: "a" }), {})).status, 403);

  // An agent that did not answer is not an empty workspace.
  const silent = fileRoutes({ rootsOf: async () => null });
  assert.equal((await silent(url("/file", { cwd: "/" }), {})).status, 504);

  assert.equal(asked, 3, "each request asks what the agent advertises");
});

test("the hub serves a workspace's files over HTTP, behind the token and inside the catalog", async (t) => {
  const saved = { HOME: process.env.HOME, REQUIRE: process.env.AGENT_SHELL_REQUIRE_TOKEN };
  const home = await makeWorkspace();
  t.after(async () => {
    if (saved.HOME === undefined) delete process.env.HOME;
    else process.env.HOME = saved.HOME;
    if (saved.REQUIRE === undefined) delete process.env.AGENT_SHELL_REQUIRE_TOKEN;
    else process.env.AGENT_SHELL_REQUIRE_TOKEN = saved.REQUIRE;
    await rm(home, { recursive: true, force: true });
  });
  process.env.HOME = home;
  process.env.AGENT_SHELL_REQUIRE_TOKEN = "1";
  const workspace = join(home, "project");

  const adapter = {
    id: "fake",
    title: "Fake",
    protocol: "acp",
    wsPath: "/fake",
    available: true,
    health: () => ({ available: true, hosts: [] }),
    workspacesPayload: async () => ({
      agent: "fake",
      defaultCwd: workspace,
      maxHosts: 2,
      hosts: [],
      workspaces: [{ cwd: workspace, name: "project", sessionCount: 0, sessions: [] }],
    }),
    attach: () => {},
  };
  const hub = await startHub({
    host: "127.0.0.1",
    port: 0,
    stateDir: join(home, "state"),
    adapters: [() => adapter],
  });
  t.after(() => hub.close());
  const base = `http://127.0.0.1:${hub.config.port}`;
  const token = (await readFile(hub.config.tokenFile, "utf8")).trim();
  const get = (path, authorized = true) =>
    fetch(base + path, {
      headers: authorized ? { authorization: "Bearer " + token } : {},
    }).then(async (response) => ({ status: response.status, body: await response.json() }));

  const query = new URLSearchParams({ agent: "fake", cwd: workspace, path: "" });
  assert.equal((await get(`/files?${query}`, false)).status, 401, "the token is asked for");
  assert.equal((await get(`/files?agent=nobody&cwd=${encodeURIComponent(workspace)}`)).status, 404);
  assert.equal(
    (await get(`/files?agent=fake&cwd=${encodeURIComponent(join(home, "elsewhere"))}`)).status,
    403,
  );

  const listed = await get(`/files?${query}`);
  assert.equal(listed.status, 200);
  assert.deepEqual(
    listed.body.entries.map((entry) => entry.name),
    ["alias", "lib", ".env.example", "image.bin", "plain.txt"],
  );

  query.set("path", "lib/main.dart");
  const read = await get(`/file?${query}`);
  assert.equal(read.status, 200);
  assert.match(read.body.content, /void main/);

  // Out of the catalog's folder, or into what is not browsed, is simply not there.
  query.set("path", ".env");
  assert.equal((await get(`/file?${query}`)).status, 404);
  query.set("path", "escape/secret.txt");
  assert.equal((await get(`/file?${query}`)).status, 404);
  query.set("path", "");
  assert.equal((await get(`/file?${query}`)).status, 404, "the workspace folder is no file");
});
