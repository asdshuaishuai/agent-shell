/** Debug logger writing to stderr; stdout is reserved for MCP/ACP traffic. */
export function createLogger(tag, debug) {
  return (message) => {
    if (!debug) return;
    process.stderr.write(`[${tag}] ${message}\n`);
  };
}
