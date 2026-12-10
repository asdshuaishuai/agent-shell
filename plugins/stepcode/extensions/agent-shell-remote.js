/**
 * Agent Shell Remote — StepCode extension.
 *
 * Exposes the Step Agent SDK over the shared Agent Shell bridge, so Agent
 * Shell can pick a StepCode workspace or task and drive it remotely. The
 * transport, host pool and workspace catalog live in ../core; everything
 * StepCode-specific is in ../adapter.mjs.
 *
 * Commands:
 *   /agent-shell            Show status and URL
 *   /agent-shell start      Start (or register with) the bridge
 *   /agent-shell stop       Stop serving StepCode
 *   /agent-shell restart    Stop, then start again
 */
import { createStepAdapter } from "../adapter.mjs";
import { serveAgent } from "../../core/serve.mjs";

export default function agentShellRemote(pi) {
  let handle = null;
  let starting = null;

  function notify(ctx, message, type) {
    ctx?.ui?.notify?.(message, type);
  }

  function url() {
    return handle?.endpoint ? handle.endpoint + "/step" : null;
  }

  async function startBridge(ctx) {
    if (handle) return handle;
    if (!starting) {
      starting = serveAgent({ createAdapter: createStepAdapter })
        .then((served) => {
          handle = served;
          starting = null;
          return served;
        })
        .catch((error) => {
          starting = null;
          throw error;
        });
    }
    const served = await starting;
    notify(ctx, "Agent Shell remote: " + url() + " (" + served.mode + ")", "info");
    if (process.env.AGENT_SHELL_BRIDGE_HOST && process.env.AGENT_SHELL_BRIDGE_HOST !== "127.0.0.1") {
      notify(ctx, "Agent Shell bridge has no auth; use it on a trusted LAN only.", "warning");
    }
    return served;
  }

  async function stopBridge() {
    const owned = handle;
    handle = null;
    await owned?.close();
  }

  pi.on("session_start", async (_event, ctx) => {
    // The SDK host is itself a step process with this extension installed, and
    // bridge children must never start a second bridge.
    if (process.argv.includes("--sdk-stdio")) return;
    if (process.env.STEP_AGENT_SHELL_CHILD === "1") return;
    if (process.env.AGENT_SHELL_BRIDGE_CHILD === "1") return;
    if (process.env.STEP_AGENT_SHELL_AUTOSTART === "0") return;
    try {
      await startBridge(ctx);
    } catch (error) {
      notify(ctx, "Agent Shell bridge failed: " + error, "error");
    }
  });

  pi.on("session_shutdown", async () => {
    await stopBridge();
  });

  pi.registerCommand("agent-shell", {
    description: "Show or control the Agent Shell remote bridge",
    handler: async (args, ctx) => {
      const action = (args || "").trim().toLowerCase();
      if (action === "stop") {
        await stopBridge();
        ctx.ui.notify("Agent Shell bridge stopped.", "info");
        return;
      }
      if (action === "restart") {
        await stopBridge();
        try {
          await startBridge(ctx);
        } catch (error) {
          ctx.ui.notify("Agent Shell bridge failed: " + error, "error");
        }
        return;
      }
      if (action === "start") {
        try {
          await startBridge(ctx);
        } catch (error) {
          ctx.ui.notify("Agent Shell bridge failed: " + error, "error");
        }
        return;
      }
      if (!handle) {
        ctx.ui.notify("Agent Shell bridge is stopped. Use /agent-shell start.", "info");
        return;
      }
      ctx.ui.notify("Agent Shell remote: " + url() + " (" + handle.mode + ")", "info");
    },
  });
}
