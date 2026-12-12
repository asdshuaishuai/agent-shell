import { readFileSync } from "node:fs";
import http from "node:http";
import https from "node:https";

import { envStr } from "./env.mjs";
import { DEFAULT_MAX_FRAME, WsPeer, handshakeResponse } from "./ws.mjs";

const MAX_PENDING_FRAMES = 64;
const MAX_PENDING_BYTES = 4 * 1024 * 1024;

/**
 * Transport peer handed to every adapter. Adapters set `onText` / `onClose`
 * once they attached a backend; until then inbound frames are buffered in
 * `pending` so nothing sent during workspace discovery is lost.
 */
export function createPeer({ url, send, close }) {
  return {
    url,
    closed: false,
    host: null,
    pending: [],
    onText: null,
    onClose: null,
    send,
    close,
  };
}

function dispatch(peer, text) {
  if (peer.onText) {
    peer.onText(text);
    return;
  }
  const pendingBytes =
    peer.pending.reduce((total, item) => total + Buffer.byteLength(item), 0) +
    Buffer.byteLength(text);
  if (peer.pending.length >= MAX_PENDING_FRAMES || pendingBytes > MAX_PENDING_BYTES) {
    peer.close({ code: 1009, reason: "pending frames overflow" });
    return;
  }
  peer.pending.push(text);
}

/** Loads an optional PEM pair so the bridge can terminate TLS itself. */
function tlsConfig() {
  const cert = envStr("AGENT_SHELL_TLS_CERT");
  const key = envStr("AGENT_SHELL_TLS_KEY");
  if (!cert || !key) return null;
  try {
    return {
      key: readFileSync(key),
      cert: readFileSync(cert),
      ca: envStr("AGENT_SHELL_TLS_CA") ? readFileSync(envStr("AGENT_SHELL_TLS_CA")) : undefined,
    };
  } catch (error) {
    // Silently falling back to plaintext would defeat the operator's intent.
    throw new Error(`TLS cert/key could not be loaded: ${String(error)}`);
  }
}

/**
 * Starts the shared HTTP + WebSocket surface.
 *
 * `handleHttp(url, request)` returns `{ status?, contentType?, body }` or
 * `null` for 404. `handleUpgrade(url)` returns `{ accept, attach(peer) }`
 * synchronously; `attach` may be async.
 *
 * Runs on Bun.serve when available (StepCode ships Bun) and on Node's http
 * server otherwise. Both paths produce the same peer contract.
 */
export async function startServer({
  host,
  port,
  debug = false,
  maxFrame = DEFAULT_MAX_FRAME,
  handleHttp,
  handleUpgrade,
  authorize,
}) {
  const tls = tlsConfig();
  if (typeof Bun !== "undefined") {
    return startBunServer({ host, port, tls, handleHttp, handleUpgrade, authorize });
  }
  return startNodeServer({
    host,
    port,
    debug,
    maxFrame,
    tls,
    handleHttp,
    handleUpgrade,
    authorize,
  });
}

function deny(socket, verdict) {
  const status = verdict?.status ?? 403;
  const message = verdict?.error ?? "forbidden";
  const body = JSON.stringify({ ok: false, error: message });
  socket.write(
    [
      `HTTP/1.1 ${status} ${status === 401 ? "Unauthorized" : "Forbidden"}`,
      "content-type: application/json",
      `content-length: ${Buffer.byteLength(body)}`,
      "connection: close",
      "",
      body,
    ].join("\r\n"),
  );
  socket.destroy();
}

function startNodeServer({
  host,
  port,
  debug,
  maxFrame,
  tls,
  handleHttp,
  handleUpgrade,
  authorize,
}) {
  const handler = async (request, response) => {
    let url;
    try {
      // Host is attacker-controlled; never feed it into URL's base.
      url = new URL(request.url || "/", "http://localhost");
    } catch {
      response.writeHead(400, { "content-type": "application/json" });
      response.end(JSON.stringify({ ok: false, error: "bad request" }));
      return;
    }
    const verdict = authorize?.(url, request);
    if (verdict && !verdict.ok) {
      const body = JSON.stringify({ ok: false, error: verdict.error });
      response.writeHead(verdict.status ?? 403, {
        "content-type": "application/json",
        "content-length": Buffer.byteLength(body),
      });
      response.end(body);
      return;
    }
    try {
      const result = await handleHttp(url, request);
      if (!result) {
        response.writeHead(404);
        response.end();
        return;
      }
      const body = typeof result.body === "string" ? result.body : JSON.stringify(result.body);
      response.writeHead(result.status ?? 200, {
        "content-type": result.contentType ?? "application/json",
      });
      response.end(body);
    } catch (error) {
      // Never echo internal paths or stack text to a transport client.
      process.stderr.write(`[agent-shell] http error: ${String(error)}\n`);
      response.writeHead(500, { "content-type": "application/json" });
      response.end(JSON.stringify({ ok: false, error: "internal error" }));
    }
  };
  const server = tls ? https.createServer(tls, handler) : http.createServer(handler);

  server.on("upgrade", (request, socket) => {
    try {
      const url = new URL(request.url || "/", "http://localhost");
      const verdict = authorize?.(url, request);
      if (verdict && !verdict.ok) {
        deny(socket, verdict);
        return;
      }
      const decision = handleUpgrade(url);
      if (!decision?.accept) {
        deny(socket, { status: decision?.status ?? 404, error: decision?.error ?? "not found" });
        return;
      }
      const key = request.headers["sec-websocket-key"];
      if (!key) {
        socket.destroy();
        return;
      }
      socket.write(handshakeResponse(key));

      let peer;
      const socketPeer = new WsPeer(socket, {
        debug,
        maxFrame,
        label: `:${socket.remotePort}`,
        onText: (text) => dispatch(peer, text),
        onClose: () => {
          if (!peer || peer.closed) return;
          // The adapter binds `onClose` only once it has resolved the client's
          // workspace, which takes a round trip. A client that is gone before
          // that must still read as closed, or a host is started for it and
          // never freed.
          peer.closed = true;
          peer.onClose?.();
        },
      });
      peer = createPeer({
        url,
        send: (text) => socketPeer.send(text),
        close: ({ code, reason } = {}) => {
          if (peer.closed) return;
          peer.closed = true;
          socketPeer.close({ code, reason });
          peer.onClose?.();
        },
      });
      decision.attach(peer);
    } catch (error) {
      process.stderr.write(`[agent-shell] upgrade error: ${String(error)}\n`);
      deny(socket, { status: 400, error: "bad upgrade" });
    }
  });

  return new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(port, host, () => {
      resolve({
        runtime: "node",
        secure: Boolean(tls),
        server,
        port: server.address()?.port ?? port,
        close: () => {
          try {
            server.close();
            server.closeAllConnections?.();
          } catch {
            // Already closed.
          }
        },
      });
    });
  });
}

function startBunServer({ host, port, tls, handleHttp, handleUpgrade, authorize }) {
  // Bun's Request.headers is a Headers instance; auth expects a plain object.
  const authRequest = (request) => ({
    headers: {
      origin: request.headers.get("origin") ?? "",
      host: request.headers.get("host") ?? "",
      authorization: request.headers.get("authorization") ?? "",
      "sec-websocket-protocol": request.headers.get("sec-websocket-protocol") ?? "",
    },
  });
  const bunServer = Bun.serve({
    hostname: host,
    port,
    tls: tls
      ? {
          key: tls.key.toString(),
          cert: tls.cert.toString(),
          ca: tls.ca?.toString(),
        }
      : undefined,
    maxPayloadLength: DEFAULT_MAX_FRAME,
    async fetch(request, bun) {
      const url = new URL(request.url);
      const verdict = authorize?.(url, authRequest(request));
      if (verdict && !verdict.ok) {
        return Response.json(
          { ok: false, error: verdict.error },
          { status: verdict.status ?? 403 },
        );
      }
      const decision = handleUpgrade(url);
      if (decision?.accept) {
        if (bun.upgrade(request, { data: { url, decision } })) return undefined;
        return new Response("WebSocket upgrade required", { status: 426 });
      }
      try {
        const result = await handleHttp(url, request);
        if (!result) return new Response("Not found", { status: 404 });
        const body = typeof result.body === "string" ? result.body : JSON.stringify(result.body);
        return new Response(body, {
          status: result.status ?? 200,
          headers: { "content-type": result.contentType ?? "application/json" },
        });
      } catch (error) {
        process.stderr.write(`[agent-shell] http error: ${String(error)}\n`);
        return Response.json({ ok: false, error: "internal error" }, { status: 500 });
      }
    },
    websocket: {
      open(ws) {
        const { url, decision } = ws.data;
        let peer;
        peer = createPeer({
          url,
          send: (text) => {
            try {
              ws.send(text);
            } catch {
              // Socket is closing.
            }
          },
          close: ({ code, reason } = {}) => {
            if (peer.closed) return;
            peer.closed = true;
            try {
              ws.close(code ?? 1000, reason ?? "closed");
            } catch {
              // Already closed.
            }
            peer.onClose?.();
          },
        });
        ws.data.peer = peer;
        decision.attach(peer);
      },
      message(ws, message) {
        const peer = ws.data?.peer;
        if (!peer) return;
        const text = typeof message === "string" ? message : new TextDecoder().decode(message);
        dispatch(peer, text);
      },
      close(ws) {
        ws.data?.peer?.close({ code: 1000, reason: "client closed" });
      },
    },
  });

  return {
    runtime: "bun",
    secure: Boolean(tls),
    server: bunServer,
    port: bunServer.port ?? port,
    close: () => {
      try {
        bunServer.stop(true);
      } catch {
        // Already closed.
      }
    },
  };
}
