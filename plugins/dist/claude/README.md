# Agent Shell Claude Code plugin

Claude Code plugin that puts Claude Code on the shared Agent Shell bridge.

```
.claude-plugin/plugin.json   Claude Code plugin manifest
.mcp.json                    ${CLAUDE_PLUGIN_ROOT}/mcp-server.mjs
mcp-server.mjs               bridge bootstrap + MCP status tools
adapter.mjs                  claude-agent-acp ACP passthrough + ~/.claude/projects catalog
skills/agent-shell-claude/   usage notes
```

Endpoint: `ws://<host>:8790/claude?cwd=<abs>&session=<id>`

Install: add this directory as a local Claude Code plugin (`claude --plugin-dir`,
or a local marketplace), then restart Claude Code. The ACP shim is launched with
`npx @agentclientprotocol/claude-agent-acp@0.115.1`; override with
`AGENT_SHELL_CLAUDE_ACP_BIN`.

Environment: `AGENT_SHELL_CLAUDE_CWD`, `AGENT_SHELL_CLAUDE_MAX_HOSTS`,
`AGENT_SHELL_CLAUDE_ACP_BIN`, plus the shared `AGENT_SHELL_BRIDGE_*`.
