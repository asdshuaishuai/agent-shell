#!/usr/bin/env node
/**
 * Development helper: run the hub with every adapter in this repository.
 *
 * Installed plugins do the same thing one agent at a time; this is the quick
 * way to get all paths on one port while working on the bridge itself.
 */
import { startHub } from "../core/hub.mjs";
import { createDshAdapter } from "../dsh/adapter.mjs";
import { createClaudeAdapter } from "../claude/adapter.mjs";
import { createCodexAdapter } from "../codex/adapter.mjs";
import { createMcodeAdapter } from "../mcode/adapter.mjs";
import { createStepAdapter } from "../stepcode/adapter.mjs";
import { createZcodeAdapter } from "../zcode/adapter.mjs";

const result = await startHub({
  adapters: [createStepAdapter, createZcodeAdapter, createMcodeAdapter, createDshAdapter, createClaudeAdapter, createCodexAdapter],
});

if (result.error) {
  process.stderr.write("[agent-shell] " + result.error + "\n");
  process.exit(1);
}
if (result.alreadyRunning) {
  process.stderr.write("[agent-shell] port already owned by another bridge\n");
  process.exit(0);
}

process.stderr.write("[agent-shell] " + result.endpoint + " (" + [...result.adapters.keys()].join(", ") + ")\n");

const stop = async () => {
  await result.close();
  process.exit(0);
};
process.on("SIGINT", stop);
process.on("SIGTERM", stop);
