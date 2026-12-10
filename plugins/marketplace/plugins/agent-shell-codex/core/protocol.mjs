/** Shared constants for the hub <-> plugin link. */

/** WebSocket path a plugin uses to register its agent with a running hub. */
export const REGISTER_PATH = "/register";

/** Hub -> plugin: a client connected to this agent's path. */
export const OPEN = "open";
/** Both directions: one JSON-RPC text frame for one client. */
export const TEXT = "text";
/** Both directions: close one client. */
export const CLOSE = "close";
/** Hub -> plugin: send the workspace catalog; plugin answers with the same tag. */
export const WORKSPACES = "workspaces";
/** Hub -> plugin: send the health fragment; plugin answers with the same tag. */
export const HEALTH = "health";
/** Plugin -> hub: I serve this agent. */
export const HELLO = "hello";
/** Hub -> plugin: registration accepted. */
export const WELCOME = "welcome";
/** Plugin -> hub: unregister. */
export const BYE = "bye";
