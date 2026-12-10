#!/usr/bin/env bun
/**
 * Agent Shell Remote MCP connector.
 *
 * StepCode starts this as the plugin's MCP server. It reuses the bridge
 * implementation from ./extensions/agent-shell-remote.js, starts the
 * WebSocket endpoint, and exposes a status tool over MCP.
 *
 * Child sessions (`STEP_AGENT_SHELL_CHILD=1`) still answer MCP but do not
 * start another bridge, which prevents recursion when the SDK host loads the
 * same plugin.
 */
import agentShellRemote from "./extensions/agent-shell-remote.js";

const VERSION = "0.3.0";
const childMode = process.env.STEP_AGENT_SHELL_CHILD === "1";
const bridgeHost = process.env.STEP_AGENT_SHELL_HOST || "127.0.0.1";
const bridgePort = Number.parseInt(
  process.env.STEP_AGENT_SHELL_PORT || "8798",
  10,
);

const handlers = {};
agentShellRemote({
  on: (name, handler) => {
    handlers[name] = handler;
  },
  registerCommand: () => {},
});

const ctx = {
  cwd: process.env.STEP_AGENT_SHELL_CWD || process.cwd(),
  ui: {
    notify: (message, type) =>
      process.stderr.write(`[agent-shell] ${type || "info"}: ${message}\n`),
  },
};

if (!childMode) {
  Promise.resolve(handlers.session_start?.({}, ctx)).catch((error) => {
    process.stderr.write(`[agent-shell] bridge failed: ${error}\n`);
  });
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
    return "Agent Shell bridge runs in the parent StepCode plugin; this is an SDK child session.";
  }
  const host = bridgeHost === "0.0.0.0" ? "127.0.0.1" : bridgeHost;
  try {
    const response = await fetch(`http://${host}:${bridgePort}/health`);
    return await response.text();
  } catch (error) {
    return `Agent Shell bridge is not reachable on ${host}:${bridgePort} (${error})`;
  }
}

async function workspacesText() {
  if (childMode) {
    return "Workspace discovery runs in the parent StepCode plugin.";
  }
  const host = bridgeHost === "0.0.0.0" ? "127.0.0.1" : bridgeHost;
  try {
    const response = await fetch(`http://${host}:${bridgePort}/workspaces`);
    const body = await response.json();
    const workspaces = Array.isArray(body.workspaces) ? body.workspaces : [];
    if (workspaces.length === 0) return "No StepCode workspaces found.";
    const lines = workspaces.map((workspace) => {
      const updated = workspace.updatedAt ? ` · ${workspace.updatedAt}` : "";
      return `- ${workspace.name} (${workspace.sessionCount} sessions${updated})\n  ${workspace.cwd}`;
    });
    return [
      `${workspaces.length} workspace(s); ${body.maxHosts ?? 2} SDK hosts max.`,
      ...lines,
    ].join("\n");
  } catch (error) {
    return `Agent Shell bridge is not reachable on ${host}:${bridgePort} (${error})`;
  }
}

const statusTool = {
  name: "agent_shell_status",
  description:
    "Show the Agent Shell remote WebSocket endpoint and the number of connected clients.",
  inputSchema: { type: "object", properties: {} },
};

const workspacesTool = {
  name: "agent_shell_workspaces",
  description:
    "List every StepCode workspace and its recent tasks. Read from persisted sessions; no SDK host is started.",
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
      serverInfo: { name: "agent-shell-remote", version: VERSION },
    });
    return;
  }
  if (method === "notifications/initialized") return;
  if (method === "ping") {
    reply(id, {});
    return;
  }
  if (method === "tools/list") {
    reply(id, { tools: [statusTool, workspacesTool] });
    return;
  }
  if (method === "tools/call") {
    const name = message?.params?.name;
    if (name === workspacesTool.name) {
      reply(id, {
        content: [{ type: "text", text: await workspacesText() }],
      });
      return;
    }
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

async function shutdown() {
  try {
    await handlers.session_shutdown?.({}, ctx);
  } catch {
    // Best effort.
  }
  process.exit(0);
}

process.on("SIGTERM", () => {
  void shutdown();
});
process.on("SIGINT", () => {
  void shutdown();
});
