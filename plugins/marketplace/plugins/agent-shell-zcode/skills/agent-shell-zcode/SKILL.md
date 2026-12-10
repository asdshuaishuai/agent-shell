---
name: agent-shell-zcode
description: Connect Agent Shell (iPhone/iPad/desktop) to ZCode over the shared Agent Shell bridge.
---

# Agent Shell ZCode bridge

The plugin serves ZCode on the shared Agent Shell bridge: one port, one path per agent.

```text
ws://<this computer>:8790/zcode
```

- In Agent Shell: `+ → ZCode → ZCode plugin (ACP)` and enter the URL; the workspace picker lists every workspace and its recent tasks.
- Select a workspace with `?cwd=<absolute path>`; resume a task with `?session=<session id>`.
- The catalog comes from ZCode's own `session/list`, not from its local storage.
- One ZCode app-server is shared per workspace (`AGENT_SHELL_ZCODE_MAX_HOSTS`, default 2).
- `AGENT_SHELL_ZCODE_MODE` selects the ZCode session mode (default `build`).
- LAN: start the host with `AGENT_SHELL_BRIDGE_HOST=0.0.0.0`.
- `agent_shell_zcode_status` and `agent_shell_zcode_workspaces` report the endpoint, the running backends and the catalog.

The bridge is unauthenticated; only expose it on a trusted LAN.
