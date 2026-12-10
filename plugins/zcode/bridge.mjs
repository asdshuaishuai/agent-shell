/**
 * Agent Shell ZCode bridge.
 *
 * Drives ZCode's headless app-server underneath and exposes it as ACP on the
 * shared Agent Shell bridge, so Agent Shell can pick a ZCode workspace or task
 * and resume it. The transport and pool live in ../core; everything ZCode
 * specific is in ./adapter.mjs.
 */
import { serveAgent } from "../core/serve.mjs";
import { createZcodeAdapter } from "./adapter.mjs";

export { AcpConnection, ZcodeBackend } from "./adapter.mjs";

/**
 * Makes ZCode reachable on the shared port: starts the hub when this process
 * owns it, otherwise registers ZCode with the hub that is already running.
 */
export async function startBridge(options = {}) {
  return serveAgent({ createAdapter: createZcodeAdapter, ...options });
}
