#!/usr/bin/env node
/**
 * Agent Shell Claude Code MCP connector.
 *
 * Claude Code loads this plugin; the connector starts (or registers with) the
 * shared Agent Shell bridge so `claude-agent-acp` is reachable on `/claude`.
 */
import { startMcpServer } from "../core/mcp.mjs";
import { serveAgent } from "../core/serve.mjs";
import { statusText, workspacesText } from "../core/status.mjs";
import { createClaudeAdapter } from "./adapter.mjs";

const VERSION = "1.0.0";
const childMode = process.env.AGENT_SHELL_BRIDGE_CHILD === "1";
let bridge = null;

if (!childMode) {
  serveAgent({ createAdapter: createClaudeAdapter })
    .then((handle) => {
      bridge = handle;
      console.error(
        "[agent-shell-claude] " + (handle.endpoint ?? "no endpoint") + "/claude (" + handle.mode + ")",
      );
    })
    .catch((error) => {
      console.error("[agent-shell-claude] bridge failed: " + error);
    });
}

const childNote = () =>
  "Agent Shell bridge runs in the parent Claude Code plugin process.";

startMcpServer({
  name: "agent-shell-claude",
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
        "List Claude Code workspaces and their recent tasks. Reads persisted sessions; starts no agent host.",
      inputSchema: { type: "object", properties: {} },
      handler: async () => (childMode ? childNote() : workspacesText("claude")),
    },
  ],
});

function shutdown() {
  void bridge?.close?.();
  process.exit(0);
}

process.on("SIGTERM", shutdown);
process.on("SIGINT", shutdown);
