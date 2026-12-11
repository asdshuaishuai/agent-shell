import { startHub } from "./hub.mjs";
import { connectHub } from "./link.mjs";
import { createLogger } from "./log.mjs";
import { redactText } from "./redact.mjs";

/**
 * What every plugin entry calls: make this agent reachable on the shared port.
 *
 * If nothing owns the port, this process starts the hub and serves its agent
 * in-process. If a hub is already there, the agent is registered with it
 * instead, so the host keeps one port and one path per agent no matter which
 * plugin started first. When the hub goes away, the plugin takes the port over.
 */
export async function serveAgent({
  createAdapter,
  host,
  port,
  stateDir,
  debug,
  log,
  retryMs = 15000,
} = {}) {
  // Callers pass either a function or a cordis-style logger object.
  const source = log ?? createLogger("agent-shell", debug);
  const logger =
    typeof source === "function"
      ? source
      : (message) => {
          const line = redactText(message);
          if (typeof source.info === "function") source.info(line);
          else if (typeof source.error === "function") source.error(line);
        };
  let hub = null;
  let link = null;
  let timer = null;
  let stopped = false;

  async function attempt() {
    if (stopped) return false;
    let result;
    try {
      result = await startHub({ host, port, stateDir, debug, log: logger, adapters: [createAdapter] });
    } catch (error) {
      logger("bridge failed: " + error);
      return false;
    }
    if (result.error) {
      logger(String(result.error));
      return false;
    }
    if (result.alreadyRunning) {
      try {
        link = await connectHub({
          endpoint: result.endpoint,
          createAdapter,
          log: logger,
          debug,
          stateDir: stateDir ?? result.config?.stateDir,
        });
        link.onGone = () => {
          link = null;
          schedule();
        };
        logger("registered " + link.agent.id + " with the bridge already on " + result.endpoint);
        return true;
      } catch (error) {
        logger("could not register with " + result.endpoint + ": " + error);
        return false;
      }
    }
    hub = result;
    logger(result.endpoint + " (" + [...result.adapters.keys()].join(", ") + ")");
    return true;
  }

  function schedule() {
    if (stopped || timer) return;
    timer = setTimeout(async () => {
      timer = null;
      if (stopped || hub || link) return;
      const ok = await attempt();
      if (!ok) schedule();
    }, retryMs);
    timer.unref?.();
  }

  const ok = await attempt();
  if (!ok) schedule();

  return {
    get mode() {
      return hub ? "hub" : link ? "link" : "none";
    },
    get endpoint() {
      return hub?.endpoint ?? link?.endpoint ?? null;
    },
    async close() {
      stopped = true;
      if (timer) clearTimeout(timer);
      timer = null;
      const owned = hub;
      const linked = link;
      hub = null;
      link = null;
      await owned?.close();
      linked?.close();
    },
  };
}
