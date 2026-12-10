---
name: agent-shell-codex
description: Connect Agent Shell (iPhone/iPad) to this Codex workspace over the shared Agent Shell bridge.
---

# Agent Shell Codex bridge

The plugin starts or joins the shared Agent Shell bridge:

- ACP: `ws://127.0.0.1:8790/codex`
- Workspaces: `GET http://127.0.0.1:8790/workspaces?agent=codex`
- In Agent Shell: `+ → Codex`, then pick a workspace and task.
- LAN: `AGENT_SHELL_BRIDGE_HOST=0.0.0.0`.
- `agent_shell_status` and `agent_shell_workspaces` report the bridge state.
