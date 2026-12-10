# Agent Shell Codex plugin

Codex Agent Plugin that puts Codex on the shared Agent Shell bridge.

```
plugin.json                 Agent Plugins manifest ($schema agent-plugins.org)
mcp.json                    MCP launcher
mcp-server.mjs              bridge bootstrap + MCP status tools
adapter.mjs                 codex-acp passthrough + ~/.codex/sessions catalog
skills/agent-shell-codex/   usage notes
```

Endpoint: `ws://<host>:8790/codex?cwd=<abs>&session=<id>`

Install with a Codex marketplace pointing at this directory, then
`codex plugin add agent-shell-codex@<marketplace>`. The ACP shim is launched
with `npx @agentclientprotocol/codex-acp@2.13.0`; override with
`AGENT_SHELL_CODEX_ACP_BIN`.

Environment: `AGENT_SHELL_CODEX_CWD`, `AGENT_SHELL_CODEX_MAX_HOSTS`,
`AGENT_SHELL_CODEX_ACP_BIN`, plus the shared `AGENT_SHELL_BRIDGE_*`.
