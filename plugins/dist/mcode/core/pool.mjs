/**
 * Shared backend pool.
 *
 * Every agent adapter keeps one child process per workspace (and optionally
 * per task). `Host` owns the parts that are identical for all of them:
 * attached peers, idle keep-warm, busy tracking and teardown. Adapters only
 * implement how a host talks to its agent.
 */
export class Host {
  constructor({ key, idleMs = 0, onExit, log }) {
    this.key = key;
    this.idleMs = idleMs;
    this.onExit = onExit || (() => {});
    this.log = log || (() => {});
    this.peers = new Set();
    this.busy = false;
    this.closed = false;
    this.lastUsed = Date.now();
    this.idleTimer = null;
  }

  get pid() {
    return null;
  }

  /** Whether a new peer may join this host as-is. */
  canAttach() {
    return !this.closed;
  }

  /** Whether this host may be evicted / closed after an idle timeout. */
  isIdle() {
    return this.peers.size === 0 && !this.busy;
  }

  start() {}

  attach(peer) {
    this.#clearIdle();
    this.peers.add(peer);
    this.lastUsed = Date.now();
    peer.host = this;
  }

  detach(peer) {
    if (!this.peers.delete(peer)) return;
    this.lastUsed = Date.now();
    if (this.busy) {
      // Only tear the host down when nobody is left to receive the turn. A
      // shared workspace can have several clients; one disconnect must not
      // kill the session for the others.
      if (this.peers.size === 0) this.close("client gone");
      return;
    }
    this.#scheduleIdle();
  }

  touch() {
    this.lastUsed = Date.now();
    this.#clearIdle();
  }

  stats() {
    return {
      key: this.key,
      pid: this.pid,
      peers: this.peers.size,
      busy: this.busy,
      idleMs: Date.now() - this.lastUsed,
    };
  }

  close(reason, { notifyPeers = false } = {}) {
    if (this.closed) return;
    this.closed = true;
    this.#clearIdle();
    const peers = [...this.peers];
    this.peers.clear();
    if (notifyPeers) {
      for (const peer of peers) peer.close({ code: 1011, reason });
    }
    this.onExit(this, reason);
  }

  #clearIdle() {
    if (this.idleTimer) {
      clearTimeout(this.idleTimer);
      this.idleTimer = null;
    }
  }

  #scheduleIdle() {
    if (!this.isIdle()) return;
    if (this.idleMs <= 0) {
      this.close("idle");
      return;
    }
    this.idleTimer = setTimeout(() => {
      if (this.isIdle()) this.close("idle");
    }, this.idleMs);
    this.idleTimer.unref?.();
  }
}

export class HostPool {
  constructor({ maxHosts, createHost, log }) {
    this.maxHosts = maxHosts;
    this.createHost = createHost;
    this.log = log || (() => {});
    this.hosts = [];
  }

  get size() {
    return this.hosts.length;
  }

  list() {
    return this.hosts.map((host) => host.stats());
  }

  /**
   * Attaches `peer` to a warm host for `selection`, or starts a new one.
   * Returns null when every host is busy and the pool is full.
   */
  acquire(peer, selection) {
    const key = this.keyOf(selection);
    const reusable = this.hosts.find((host) => host.key === key && host.canAttach(selection));
    if (reusable) {
      reusable.attach(peer);
      return reusable;
    }

    if (this.hosts.length >= this.maxHosts) {
      const idle = this.hosts
        .filter((host) => host.isIdle())
        .sort((a, b) => a.lastUsed - b.lastUsed)[0];
      if (!idle) return null;
      idle.close("evicted");
    }

    let host;
    try {
      host = this.createHost(selection, {
        onExit: (gone) => {
          const index = this.hosts.indexOf(gone);
          if (index >= 0) this.hosts.splice(index, 1);
        },
      });
    } catch (error) {
      this.log(`host create failed: ${error}`);
      return null;
    }
    this.hosts.push(host);
    host.start();
    if (host.closed) {
      this.hosts.splice(this.hosts.indexOf(host), 1);
      return null;
    }
    host.attach(peer);
    return host;
  }

  keyOf(selection) {
    return selection.key ?? selection.cwd;
  }

  closeAll(reason = "bridge stopped") {
    for (const host of [...this.hosts]) host.close(reason);
    this.hosts.length = 0;
  }
}
