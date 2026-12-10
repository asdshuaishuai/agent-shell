#!/usr/bin/env bun
/**
 * Agent Shell Remote MCP connector.
 *
 * StepCode starts this as the plugin's MCP server. It loads the same extension
 * the CLI uses, so the bridge starts once per machine, and exposes status tools
 * over MCP. Child sessions answer MCP but never start another bridge.
 */
import { startMcpServer } from "../core/mcp.mjs";
import { statusText, workspacesText } from "../core/status.mjs";
import agentShellRemote from "./extensions/agent-shell-remote.js";

const VERSION = "0.4.0";
const childMode =
  process.env.STEP_AGENT_SHELL_CHILD === "1" || process.env.AGENT_SHELL_BRIDGE_CHILD === "1";

const handlers = {};
agentShellRemote({
  on: (name, handler) => {
    handlers[name] = handler;
  },
  registerCommand: () => {},
});

const ctx = {
  cwd: process.env.AGENT_SHELL_STEP_CWD || process.cwd(),
  ui: {
    notify: (message, type) => process.stderr.write("[agent-shell] " + (type || "info") + ": " + message + "\n"),
  },
};

if (!childMode) {
  Promise.resolve(handlers.session_start?.({}, ctx)).catch((error) => {
    process.stderr.write("[agent-shell] bridge failed: " + error + "\n");
  });
}

const childNote = (what) =>
  "Agent Shell " + what + " runs in the parent StepCode plugin; this is an SDK child session.";

startMcpServer({
  name: "agent-shell-remote",
  version: VERSION,
  tools: [
    {
      name: "agent_shell_status",
      description:
        "Show the Agent Shell bridge endpoint, the agents it exposes and the number of connected clients.",
      handler: async () => (childMode ? childNote("bridge") : statusText()),
    },
    {
      name: "agent_shell_workspaces",
      description:
        "List every StepCode workspace and its recent tasks. Read from persisted sessions; no SDK host is started.",
      inputSchema: {
        type: "object",
        properties: { agent: { type: "string", description: "Agent id; defaults to step" } },
      },
      handler: async (args) =>
        childMode ? childNote("workspace discovery") : workspacesText(args?.agent ?? "step"),
    },
  ],
});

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
