import { loadBridgeToken } from "./auth.mjs";
import { connectWebSocket } from "./ws-client.mjs";
import { BYE, CLOSE, HEALTH, HELLO, OPEN, REGISTER_PATH, TEXT, WORKSPACES } from "./protocol.mjs";

const MAX_PENDING_FRAMES = 64;
const MAX_PENDING_BYTES = 4 * 1024 * 1024;

/**
 * Serves one agent through a hub that already owns the port.
 *
 * The adapter and its agent processes stay in this process; the hub only
 * forwards client traffic. That is what keeps "one port, one path per agent"
 * true when every agent ships as its own plugin.
 */
export async function connectHub({ endpoint, createAdapter, log, debug = false, stateDir }) {
  const adapter = await createAdapter({ log, debug, stateDir });
  if (!adapter) throw new Error("adapter factory returned nothing");

  const peers = new Map();
  let gone = false;
  let onGone = null;

  // The token travels in a header, never in the URL: request lines end up in
  // proxy and debug logs far more often than headers do.
  const target = new URL(endpoint + REGISTER_PATH);
  const { token } = loadBridgeToken(stateDir);

  const socket = await connectWebSocket(target.toString(), {
    headers: token ? { authorization: "Bearer " + token } : {},
    onText: (text) => handleText(text),
    onClose: () => finish(),
  });

  function send(message) {
    socket.send(JSON.stringify(message));
  }

  function virtualPeer(id, url) {
    const peer = {
      url,
      closed: false,
      host: null,
      pending: [],
      onText: null,
      onClose: null,
      send: (text) => send({ t: TEXT, peer: id, text }),
      close: ({ code, reason } = {}) => {
        if (peer.closed) return;
        peer.closed = true;
        send({ t: CLOSE, peer: id, code: code ?? 1000, reason: reason ?? "closed" });
        peer.onClose?.();
      },
    };
    return peer;
  }

  function handleText(text) {
    let message;
    try {
      message = JSON.parse(text);
    } catch {
      return;
    }
    switch (message.t) {
      case OPEN: {
        const peer = virtualPeer(message.peer, new URL(message.url, "http://hub"));
        peers.set(message.peer, peer);
        Promise.resolve(adapter.attach(peer)).catch((error) => {
          log?.("attach failed: " + error);
          peer.close({ code: 1011, reason: String(error) });
        });
        return;
      }
      case TEXT: {
        const peer = peers.get(message.peer);
        if (!peer) return;
        if (peer.onText) {
          peer.onText(message.text);
          return;
        }
        const pendingBytes =
          peer.pending.reduce((total, item) => total + Buffer.byteLength(item), 0) +
          Buffer.byteLength(message.text);
        if (peer.pending.length >= MAX_PENDING_FRAMES || pendingBytes > MAX_PENDING_BYTES) {
          peer.close({ code: 1009, reason: "pending frames overflow" });
          return;
        }
        peer.pending.push(message.text);
        return;
      }
      case CLOSE: {
        const peer = peers.get(message.peer);
        if (!peer) return;
        peers.delete(message.peer);
        peer.closed = true;
        peer.onClose?.();
        return;
      }
      case WORKSPACES: {
        // The hub asks; this process owns the adapter, so it answers.
        Promise.resolve(adapter.workspacesPayload())
          .then((body) => send({ t: WORKSPACES, id: message.id, body }))
          .catch((error) => {
            log?.("workspace catalog failed: " + error);
            send({ t: WORKSPACES, id: message.id, body: { agent: adapter.id, workspaces: [] } });
          });
        return;
      }
      case HEALTH: {
        let info = {};
        try {
          info = adapter.health() ?? {};
        } catch (error) {
          log?.("health failed: " + error);
        }
        send({ t: HEALTH, id: message.id, info });
        return;
      }
      case "error":
        log?.("hub rejected registration: " + message.message);
        socket.close({ code: 1002, reason: "rejected" });
        return;
      default:
        return;
    }
  }

  function finish() {
    if (gone) return;
    gone = true;
    for (const [, peer] of peers) {
      peer.closed = true;
      peer.onClose?.();
    }
    peers.clear();
    void adapter.close?.();
    onGone?.();
  }

  send({
    t: HELLO,
    agent: {
      id: adapter.id,
      title: adapter.title,
      protocol: adapter.protocol,
      wsPath: adapter.wsPath,
      available: adapter.available,
    },
  });

  return {
    endpoint,
    agent: adapter,
    set onGone(handler) {
      onGone = handler;
    },
    get onGone() {
      return onGone;
    },
    close() {
      if (gone) return;
      send({ t: BYE });
      socket.close({ code: 1000, reason: "plugin stopped" });
    },
  };
}
