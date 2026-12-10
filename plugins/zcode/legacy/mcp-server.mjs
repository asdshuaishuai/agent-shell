#!/usr/bin/env node
/**
 * Agent Shell ZCode MCP connector.
 *
 * ZCode starts this as the plugin's MCP server. It starts the ACP WebSocket
 * bridge (bridge.mjs) and exposes a status tool. Child app-server processes
 * (`AGENT_SHELL_ZCODE_CHILD=1`) answer MCP but never start another bridge,
 * which prevents recursion when ZCode loads this plugin in a session.
 */
import { startBridge } from "./bridge.mjs";

const VERSION = "0.1.0";
const childMode = process.env.AGENT_SHELL_ZCODE_CHILD === "1";
const host = process.env.AGENT_SHELL_ZCODE_HOST || "127.0.0.1";
const port = Number.parseInt(process.env.AGENT_SHELL_ZCODE_PORT || "8797", 10);

let bridge = null;
let starting = false;
let retryTimer = null;

function scheduleRetry() {
  if (childMode || retryTimer) return;
  retryTimer = setTimeout(async () => {
    retryTimer = null;
    const probeHost = host === "0.0.0.0" ? "127.0.0.1" : host;
    try {
      const response = await fetch(`http://${probeHost}:${port}/health`);
      if (response.ok) {
        scheduleRetry();
        return;
      }
    } catch {
      // The owner is gone; try to take over the port.
    }
    void ensureBridge();
  }, 15000);
  retryTimer.unref?.();
}

async function ensureBridge() {
  if (childMode || starting) return;
  starting = true;
  try {
    const handle = await startBridge({
      cwd: process.env.AGENT_SHELL_ZCODE_CWD || process.cwd(),
    });
    bridge = handle;
    if (handle.error) {
      process.stderr.write(`[agent-shell-zcode] bridge failed: ${handle.error}\n`);
      scheduleRetry();
    } else if (handle.alreadyRunning) {
      process.stderr.write(
        `[agent-shell-zcode] bridge already listening on ws://${host}:${port}/acp\n`,
      );
      scheduleRetry();
    } else {
      process.stderr.write(
        `[agent-shell-zcode] bridge listening on ws://${host}:${port}/acp\n`,
      );
      handle.server?.once("close", () => {
        bridge = null;
        scheduleRetry();
      });
    }
  } catch (error) {
    process.stderr.write(`[agent-shell-zcode] bridge failed: ${error}\n`);
    scheduleRetry();
  } finally {
    starting = false;
  }
}

if (!childMode) {
  void ensureBridge();
}

function send(message) {
  process.stdout.write(`${JSON.stringify(message)}\n`);
}

function reply(id, result) {
  send({ jsonrpc: "2.0", id, result });
}

function replyError(id, code, message) {
  send({ jsonrpc: "2.0", id, error: { code, message } });
}

async function statusText() {
  if (childMode) {
    return "Agent Shell ZCode bridge runs in the parent ZCode plugin process.";
  }
  const probeHost = host === "0.0.0.0" ? "127.0.0.1" : host;
  try {
    const response = await fetch(`http://${probeHost}:${port}/health`);
    return await response.text();
  } catch (error) {
    return `Agent Shell ZCode bridge is not reachable on ${probeHost}:${port} (${error})`;
  }
}

const statusTool = {
  name: "agent_shell_zcode_status",
  description:
    "Show the Agent Shell ZCode ACP WebSocket endpoint, workspace and running app-server count.",
  inputSchema: { type: "object", properties: {} },
};

let input = "";
process.stdin.setEncoding("utf8");
process.stdin.on("data", (chunk) => {
  input += chunk;
  let newline;
  while ((newline = input.indexOf("\n")) >= 0) {
    const line = input.slice(0, newline).trim();
    input = input.slice(newline + 1);
    if (!line) continue;
    let message;
    try {
      message = JSON.parse(line);
    } catch {
      continue;
    }
    handle(message);
  }
});

async function handle(message) {
  const id = message?.id;
  const method = message?.method;
  if (method === "initialize") {
    reply(id, {
      protocolVersion: message?.params?.protocolVersion ?? "2025-11-25",
      capabilities: { tools: {} },
      serverInfo: { name: "agent-shell-zcode", version: VERSION },
    });
    return;
  }
  if (method === "notifications/initialized") return;
  if (method === "ping") {
    reply(id, {});
    return;
  }
  if (method === "tools/list") {
    reply(id, { tools: [statusTool] });
    return;
  }
  if (method === "tools/call") {
    const name = message?.params?.name;
    if (name !== statusTool.name) {
      replyError(id, -32602, `Unknown tool: ${name}`);
      return;
    }
    reply(id, {
      content: [{ type: "text", text: await statusText() }],
    });
    return;
  }
  if (id !== undefined) {
    replyError(id, -32601, `Unknown method: ${method}`);
  }
}

function shutdown() {
  try {
    bridge?.close?.();
  } catch {
    // best effort
  }
  process.exit(0);
}

process.on("SIGTERM", shutdown);
process.on("SIGINT", shutdown);
