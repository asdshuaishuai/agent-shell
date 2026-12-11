import { redactText } from "./redact.mjs";

/** Debug logger writing to stderr; stdout is reserved for MCP/ACP traffic. */
export function createLogger(tag, debug) {
  return (message) => {
    if (!debug) return;
    process.stderr.write(`[${tag}] ${redactText(message)}\n`);
  };
}
