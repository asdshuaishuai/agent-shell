# Agent Shell Remote（StepCode 插件）

把 StepCode 的 Step Agent SDK（`step --sdk-stdio`）接到共享 Agent Shell 桥接上，Agent Shell 可以选工作区、恢复历史任务。

## 包内容

```
step.plugin.json                  声明式插件清单（MCP connector + skills）
mcp-server.mjs                    MCP connector：加载 extension 启动桥接，暴露 agent_shell_status / agent_shell_workspaces
extensions/agent-shell-remote.js  StepCode extension：/agent-shell start|stop|restart 与状态
adapter.mjs                       StepCode 适配：目录来自 ~/.stepcode/agent/sessions，host pool + ?cwd= / ?session=
skills/agent-shell-remote/        插件 UI 里的使用说明
legacy/                           重构前的原文件
```

## 端点

- `ws://<host>:8790/step?cwd=<绝对路径>&session=<id>`
- `GET /health`、`GET /workspaces?agent=step`（与其它 agent 共用 8790）

## 工作区与任务

- `/workspaces?agent=step` 扫描 `~/.stepcode/agent/sessions` 的 JSONL header，返回**全部工作区与任务**，不启动任何 SDK host
- `?cwd=` 必须是目录里已知的工作区，否则 close `1013`
- `?session=` → host 以 `step --sdk-stdio --resume <id>` 启动
- host pool：最多 `AGENT_SHELL_STEP_MAX_HOSTS`（默认 2）个 `step --sdk-stdio`；同 `(cwd, session)` 的空闲 host 直接复用；超出上限先淘汰最久未用的空闲 host；第三个**活跃**工作区返回 `1013`
- 空闲 host 保活 `AGENT_SHELL_STEP_IDLE_MS`（默认 10 分钟），断开时若正在跑 query 则立即回收

## 安装

1. `node scripts/pack.mjs`（或直接用本目录）
2. 复制到 `~/.stepcode/plugins/agent-shell-remote/`
3. `step.plugin.json` 里 `mcpServers.agent-shell-remote.args[0]` 是绝对路径，换成你的实际路径；`command` 默认 `bun`（StepCode 自带 Bun，没有就改成 `node`）
4. 重启 StepCode（CLI / TUI 与桌面端都会加载插件的 MCP server）

也可以用 `Plugins → New → Import plugin` 导入同目录打出的 ZIP。

## 环境变量

| 变量 | 默认 | 含义 |
| --- | --- | --- |
| `AGENT_SHELL_STEP_BIN` | `~/.stepcode/bin/step` | SDK host 可执行文件 |
| `AGENT_SHELL_STEP_AGENT_DIR` | `~/.stepcode/agent` | 会话目录 |
| `AGENT_SHELL_STEP_CWD` | 进程 cwd | 默认工作区 |
| `AGENT_SHELL_STEP_MAX_HOSTS` | `2` | 同时存活的 SDK host 数 |
| `AGENT_SHELL_STEP_IDLE_MS` | `600000` | 空闲 host 保活时间 |
| `AGENT_SHELL_STEP_MODEL` | 空 | 传给 `step --model` 的模型，如 `teleai/xing4.1-preview` |

共享：`AGENT_SHELL_BRIDGE_HOST` / `AGENT_SHELL_BRIDGE_PORT`。

`STEP_AGENT_SHELL_CHILD` 与 `AGENT_SHELL_BRIDGE_CHILD` 由桥接内部设置，SDK 子进程不会二次起桥。
