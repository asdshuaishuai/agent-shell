---
name: agent-shell-bridge
description: Connect Agent Shell (iPhone/iPad/desktop) to the coding agents on this machine over one shared bridge.
---

# Agent Shell Bridge

One port, one path per agent. Whichever plugin starts first owns the port; the others register with it.

```text
ws://<this computer>:8790/step     StepCode (Step Agent SDK frames)
ws://<this computer>:8790/zcode    ZCode (ZCode app-server translated to ACP)
ws://<this computer>:8790/mcode    MiniMax Code (ACP forwarded from `mcode acp`)
ws://<this computer>:8790/dsh      DeepSeek Harness (ACP forwarded from `dsh --profile acp`)
GET http://<this computer>:8790/health
GET http://<this computer>:8790/workspaces?agent=<id>
```

- In Agent Shell use `+ → StepCode`, `+ → ZCode → ZCode plugin`, `+ → MiniMax Code` or `+ → DeepSeek Harness`; the workspace picker lists every workspace and its recent tasks.
- Select a workspace with `?cwd=<absolute path>`; resume a task with `?session=<session id>`.
- Local installs can use `127.0.0.1`; for a phone on the LAN start the host with `AGENT_SHELL_BRIDGE_HOST=0.0.0.0`.
- At most `AGENT_SHELL_STEP_MAX_HOSTS` / `AGENT_SHELL_ZCODE_MAX_HOSTS` (default 2) or `AGENT_SHELL_MCODE_MAX_HOSTS` (default 4) agent hosts run at once.
- Ask the agent to call `agent_shell_status` or `agent_shell_workspaces`.

The bridge is unauthenticated; only expose it on a trusted LAN.
