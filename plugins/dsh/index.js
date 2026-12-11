/**
 * Agent Shell bridge, as a DeepSeek Harness plugin.
 *
 * dsh has no MCP connector to hang a bridge off, so this plugin serves dsh
 * through the shared Agent Shell bridge from inside the dsh process: same port,
 * same paths as the StepCode / ZCode / MiniMax Code plugins. Whichever plugin
 * starts first owns the port; the others register their agent with it.
 *
 * dsh processes the bridge spawns itself carry AGENT_SHELL_BRIDGE_CHILD=1 and
 * skip this plugin, so a resumed session never starts a second bridge.
 */
import { serveAgent } from "../core/serve.mjs";
import { createDshAdapter } from "./adapter.mjs";

const CHILD_ENV = "AGENT_SHELL_BRIDGE_CHILD";

export const name = "agent-shell-bridge";

export const apply = (ctx, config = {}) => {
  const log = (message) => {
    const line = "[agent-shell-bridge] " + message;
    if (ctx?.logger?.info) ctx.logger.info(line);
    else process.stderr.write(line + "\n");
  };

  if (process.env[CHILD_ENV] === "1") return;

  let handle = null;
  let disposed = false;

  void serveAgent({
    createAdapter: createDshAdapter,
    host: config.host,
    port: config.port,
    stateDir: config.stateDir,
    log: {
      info: log,
      error: log,
      warn: log,
      debug: () => {},
    },
  })
    .then((served) => {
      if (disposed) {
        void served.close().catch((error) => log("bridge close failed: " + error));
        return;
      }
      handle = served;
    })
    .catch((error) => {
      log("bridge failed: " + error);
    });

  ctx.effect(
    () => () => {
      disposed = true;
      const owned = handle;
      handle = null;
      if (!owned) return;
      Promise.resolve(owned.close?.()).catch((error) => {
        log("bridge close failed: " + error);
      });
    },
    "agent-shell-bridge",
  );
};
