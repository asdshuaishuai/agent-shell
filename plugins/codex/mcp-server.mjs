#!/usr/bin/env node
/**
 * Agent Shell Codex MCP connector.
 *
 * Codex loads this plugin; the connector starts (or registers with) the shared
 * Agent Shell bridge so `codex-acp` is reachable on `/codex`.
 */
import { startMcpServer } from "../core/mcp.mjs";
import { serveAgent } from "../core/serve.mjs";
import { statusText, workspacesText } from "../core/status.mjs";
import { createCodexAdapter } from "./adapter.mjs";

const VERSION = "1.0.0";
const childMode = process.env.AGENT_SHELL_BRIDGE_CHILD === "1";
let bridge = null;

if (!childMode) {
  serveAgent({ createAdapter: createCodexAdapter })
    .then((handle) => {
      bridge = handle;
      console.error(
        "[agent-shell-codex] " + (handle.endpoint ?? "no endpoint") + "/codex (" + handle.mode + ")",
      );
    })
    .catch((error) => {
      console.error("[agent-shell-codex] bridge failed: " + error);
    });
}

const childNote = () =>
  "Agent Shell bridge runs in the parent Codex plugin process.";

startMcpServer({
  name: "agent-shell-codex",
  version: VERSION,
  tools: [
    {
      name: "agent_shell_status",
      description:
        "Show the Agent Shell bridge endpoint, agents and connected client count.",
      handler: async () => (childMode ? childNote() : statusText()),
    },
    {
      name: "agent_shell_workspaces",
      description:
        "List Codex workspaces and their recent tasks. Reads persisted rollouts; starts no agent host.",
      inputSchema: { type: "object", properties: {} },
      handler: async () => (childMode ? childNote() : workspacesText("codex")),
    },
  ],
});

function shutdown() {
  void bridge?.close?.();
  process.exit(0);
}

process.on("SIGTERM", shutdown);
process.on("SIGINT", shutdown);
