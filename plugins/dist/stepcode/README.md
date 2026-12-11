# Agent Shell Remote（StepCode 插件）

把 StepCode 的 Step Agent SDK（`step --sdk-stdio`）接到共享 Agent Shell 桥接上，Agent Shell 可以选工作区、恢复历史任务。

## 包内容

```
step.plugin.json                  声明式插件清单（MCP connector + skills）
mcp-server.mjs                    MCP connector：加载 extension 启动桥接，暴露 agent_shell_status / agent_shell_workspaces
extensions/agent-shell-remote.js  StepCode extension：/agent-shell start|stop|restart 与状态
adapter.mjs                       StepCode 适配：目录来自 ~/.stepcode/agent/sessions，host pool + ?cwd= / ?session=
preflight.mjs                     启动预检：读 ~/.stepcode/config.toml 的 [mcp_servers.*]，点名会拖慢启动的条目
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

## 启动慢时

SDK host 启动时会连接配置里**全部已启用**的 MCP 服务器，等每一个连上或超时才应答 `initialize`，每个服务器默认超时 30 秒。所以一个启动不了的服务器表现出来的只是「StepCode 很久没反应」。CLI 没有跳过 MCP 的参数，只能改 `~/.stepcode/config.toml`：

- 启动不了的条目（命令路径已不存在、总是连接失败）：加 `enabled = false`，声明保留，随时可以恢复
- 远程 URL 和经 `npx` / `uvx` 启动的条目：加 `startup_timeout_sec = 10`，出问题时最多拖 10 秒
- `npx` 条目每次启动都会先向 npm registry 确认包有没有更新，registry 慢时所有 npx 服务器一起等。在该条目的环境里加 `npm_config_fetch_timeout = "3000"` 和 `npm_config_fetch_retries = "0"`：超过 3 秒 npm 就改用本地已缓存的包继续启动（registry 正常时行为不变）

客户端每次连上时，适配器都会对配置做一次只读预检（文件没变就不重读），把上面第一、二种情况和「仅大小写不同的重复条目」各写成一句话，作为 `user_notification` 事件发给客户端；客户端把它们显示为对话顶部的警告卡片。预检只读 `[mcp_servers.<名字>]` 表里的 `command` / `args` / `url` / `enabled` / `startup_timeout_sec`，不读嵌套表（那里放的是密钥），也不改任何文件。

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
| `AGENT_SHELL_STEP_CONFIG` | `~/.stepcode/config.toml` | 预检读取的 MCP 配置（只读，不会修改） |

共享：`AGENT_SHELL_BRIDGE_HOST` / `AGENT_SHELL_BRIDGE_PORT`。

`STEP_AGENT_SHELL_CHILD` 与 `AGENT_SHELL_BRIDGE_CHILD` 由桥接内部设置，SDK 子进程不会二次起桥。
