import assert from "node:assert/strict";
import test from "node:test";

import { Host, HostPool } from "../core/pool.mjs";

function host(options = {}) {
  const exits = [];
  const instance = new Host({ onExit: (_host, reason) => exits.push(reason), ...options });
  return { instance, exits };
}

test("one of several clients leaving a busy host keeps it alive", () => {
  const { instance, exits } = host();
  const a = {};
  const b = {};
  instance.attach(a);
  instance.attach(b);
  instance.busy = true;
  instance.detach(a);
  assert.equal(instance.closed, false);
  assert.deepEqual(exits, []);
  assert.equal(instance.peers.has(b), true);
});

test("the last client leaving a busy host tears it down", () => {
  const { instance, exits } = host();
  const only = {};
  instance.attach(only);
  instance.busy = true;
  instance.detach(only);
  assert.equal(instance.closed, true);
  assert.deepEqual(exits, ["client gone"]);
});

test("an idle host is closed at once when no keep-warm is configured", () => {
  const { instance, exits } = host({ idleMs: 0 });
  const peer = {};
  instance.attach(peer);
  instance.detach(peer);
  assert.equal(instance.closed, true);
  assert.deepEqual(exits, ["idle"]);
});

test("a warm host survives an idle period and is reused", () => {
  const { instance, exits } = host({ idleMs: 60_000 });
  const first = {};
  instance.attach(first);
  instance.detach(first);
  assert.equal(instance.closed, false);
  instance.touch();
  instance.attach({});
  assert.equal(instance.peers.size, 1);
  assert.deepEqual(exits, []);
  instance.close("test done");
  assert.deepEqual(exits, ["test done"]);
});

test("close notifies the remaining clients only when asked to", () => {
  const notified = { closes: [] };
  const silent = { closes: [] };
  notified.close = (detail) => notified.closes.push(detail);
  silent.close = (detail) => silent.closes.push(detail);
  const loud = host().instance;
  loud.attach(notified);
  loud.close("host exited", { notifyPeers: true });
  const quiet = host().instance;
  quiet.attach(silent);
  quiet.close("host exited");
  assert.equal(notified.closes.length, 1);
  assert.equal(notified.closes[0].code, 1011);
  assert.deepEqual(silent.closes, []);
});

function pool(maxHosts, { failKeys = [] } = {}) {
  const created = [];
  const instance = new HostPool({
    maxHosts,
    log: () => {},
    createHost: (selection, { onExit }) => {
      if (failKeys.includes(selection.key)) throw new Error("cannot start");
      const made = new Host({ key: selection.key, idleMs: 60_000, onExit });
      created.push(made);
      return made;
    },
  });
  return { instance, created };
}

test("the pool keys hosts by cwd and task, not by cwd alone", () => {
  const { instance, created } = pool(4);
  instance.acquire({}, { cwd: "/work", key: "/work\u0000" });
  instance.acquire({}, { cwd: "/work", key: "/work\u0000" });
  instance.acquire({}, { cwd: "/work", key: "/work\u0000task-2" });
  assert.equal(created.length, 2);
  assert.equal(created[0].peers.size, 2);
  assert.equal(created[1].peers.size, 1);
});

test("a full pool evicts the least recently used idle host", () => {
  const { instance, created } = pool(2);
  const a = instance.acquire({}, { key: "a" });
  const b = instance.acquire({}, { key: "b" });
  a.detach([...a.peers][0]);
  b.detach([...b.peers][0]);
  a.lastUsed = 1000;
  b.lastUsed = 2000;
  const c = instance.acquire({}, { key: "c" });
  assert.ok(c);
  assert.equal(a.closed, true);
  assert.equal(b.closed, false);
  assert.equal(instance.size, 2);
  assert.deepEqual(created.map((made) => made.key), ["a", "b", "c"]);
});

test("a full pool of busy hosts refuses the new client", () => {
  const { instance } = pool(1);
  instance.acquire({}, { key: "a" });
  assert.equal(instance.acquire({}, { key: "b" }), null);
  assert.equal(instance.size, 1);
});

test("a host that fails to start is not kept in the pool", () => {
  const { instance } = pool(2, { failKeys: ["bad"] });
  assert.equal(instance.acquire({}, { key: "bad" }), null);
  assert.equal(instance.size, 0);
  assert.ok(instance.acquire({}, { key: "good" }));
});
