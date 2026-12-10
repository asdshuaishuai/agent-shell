#!/usr/bin/env node
/**
 * Agent Shell ZCode MCP connector.
 *
 * ZCode starts this as the plugin's MCP server. It makes ZCode reachable on the
 * shared Agent Shell bridge and exposes status tools. Child app-server
 * processes answer MCP but never start another bridge.
 */
import { startMcpServer } from "../core/mcp.mjs";
import { statusText, workspacesText } from "../core/status.mjs";
import { startBridge } from "./bridge.mjs";

const VERSION = "0.2.0";
const childMode =
  process.env.AGENT_SHELL_ZCODE_CHILD === "1" || process.env.AGENT_SHELL_BRIDGE_CHILD === "1";

let bridge = null;

if (!childMode) {
  startBridge()
    .then((handle) => {
      bridge = handle;
      process.stderr.write(
        "[agent-shell-zcode] " + (handle.endpoint ?? "no endpoint") + "/zcode (" + handle.mode + ")\n",
      );
    })
    .catch((error) => {
      process.stderr.write("[agent-shell-zcode] bridge failed: " + error + "\n");
    });
}

const childNote = (what) =>
  "Agent Shell ZCode " + what + " runs in the parent ZCode plugin process.";

startMcpServer({
  name: "agent-shell-zcode",
  version: VERSION,
  tools: [
    {
      name: "agent_shell_zcode_status",
      description:
        "Show the Agent Shell bridge endpoint, the agents it exposes and the number of connected clients.",
      handler: async () => (childMode ? childNote("bridge") : statusText()),
    },
    {
      name: "agent_shell_zcode_workspaces",
      description: "List every ZCode workspace and its recent tasks, read from ZCode's own session list.",
      handler: async () => (childMode ? childNote("workspace discovery") : workspacesText("zcode")),
    },
  ],
});

function shutdown() {
  void bridge?.close?.();
  process.exit(0);
}

process.on("SIGTERM", shutdown);
process.on("SIGINT", shutdown);
