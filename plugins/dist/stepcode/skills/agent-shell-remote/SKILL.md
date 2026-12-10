---
name: agent-shell-remote
description: Connect Agent Shell (iPhone/iPad/desktop) to this StepCode instance over the shared Agent Shell bridge.
---

# Agent Shell Remote

This plugin serves StepCode on the shared Agent Shell bridge: one port, one path per agent.

- Endpoint: `ws://<this computer>:8790/step`
- Catalog: `GET http://<this computer>:8790/workspaces?agent=step` — read from persisted sessions, starts no SDK host
- Select a workspace with `?cwd=<absolute path>`; resume a task with `?session=<session id>` (the host is spawned with `--resume`).
- In Agent Shell use `+ → StepCode`; the workspace picker lists every workspace and its recent tasks.
- At most `AGENT_SHELL_STEP_MAX_HOSTS` (default 2) `step --sdk-stdio` hosts run at once; idle hosts stay warm for `AGENT_SHELL_STEP_IDLE_MS` (default 10m).
- The bridge binds `127.0.0.1` by default; for a phone on the LAN start the host with `AGENT_SHELL_BRIDGE_HOST=0.0.0.0`.
- Ask the agent to call `agent_shell_status` or `agent_shell_workspaces`.

The bridge is unauthenticated; only expose it on a trusted LAN.
