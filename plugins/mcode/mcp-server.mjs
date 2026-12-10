#!/usr/bin/env node
/**
 * Agent Shell MiniMax Code MCP connector.
 *
 * MiniMax Code starts this as the plugin's MCP server. It makes "mcode acp"
 * reachable on the shared Agent Shell bridge, so Agent Shell can pick a
 * workspace or task, and exposes status tools.
 */
import { startMcpServer } from "../core/mcp.mjs";
import { serveAgent } from "../core/serve.mjs";
import { statusText, workspacesText } from "../core/status.mjs";
import { createMcodeAdapter } from "./adapter.mjs";

const VERSION = "1.0.0";
const childMode = process.env.AGENT_SHELL_BRIDGE_CHILD === "1";

let bridge = null;

if (!childMode) {
  serveAgent({ createAdapter: createMcodeAdapter })
    .then((handle) => {
      bridge = handle;
      console.error(
        "[agent-shell-mcode] " + (handle.endpoint ?? "no endpoint") + "/mcode (" + handle.mode + ")",
      );
    })
    .catch((error) => {
      console.error("[agent-shell-mcode] bridge failed: " + error);
    });
}

const childNote = (what) =>
  "Agent Shell " + what + " runs in the parent MiniMax Code plugin process.";

startMcpServer({
  name: "agent-shell-bridge",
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
        "List every workspace and its recent tasks for one agent exposed by the bridge. Reads persisted sessions; starts no agent host.",
      inputSchema: {
        type: "object",
        properties: { agent: { type: "string", description: "Agent id, e.g. step, zcode, mcode or dsh" } },
      },
      handler: async (args) =>
        childMode ? childNote("workspace discovery") : workspacesText(args?.agent ?? "mcode"),
    },
  ],
});

function shutdown() {
  void bridge?.close?.();
  process.exit(0);
}

process.on("SIGTERM", shutdown);
process.on("SIGINT", shutdown);
