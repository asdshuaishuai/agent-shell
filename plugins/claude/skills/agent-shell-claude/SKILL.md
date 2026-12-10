---
name: agent-shell-claude
description: Connect Agent Shell (iPhone/iPad) to this Claude Code workspace over the shared Agent Shell bridge.
---

# Agent Shell Claude Code bridge

The plugin starts or joins the shared Agent Shell bridge:

- ACP: `ws://127.0.0.1:8790/claude`
- Workspaces: `GET http://127.0.0.1:8790/workspaces?agent=claude`
- In Agent Shell: `+ → Claude Code`, then pick a workspace and task.
- LAN: `AGENT_SHELL_BRIDGE_HOST=0.0.0.0`.
- `agent_shell_status` and `agent_shell_workspaces` report the bridge state.
