# Agent Shell MiniMax Code 插件

`mcode acp` 本身就是 ACP server，所以适配器是**透传 + `session/list` 目录**。

## 包内容

```
.minimax-plugin/plugin.json   MiniMax Code 插件清单
agent-shell.mcp.json          stdio MCP server（node ./mcp-server.mjs）
mcp-server.mjs                MCP connector：启动桥接，暴露 agent_shell_status / agent_shell_workspaces
adapter.mjs                   mcode acp 透传 + session/list 目录 + ?session= 改写
icon.png
skills/agent-shell-bridge/    使用说明
```

## 端点

- `ws://<host>:8790/mcode?cwd=<绝对路径>&session=<id>`
- `GET /health`、`GET /workspaces?agent=mcode`

## 工作区与任务

- 目录来自 `mcode acp` 的 `session/list`（每条会话带 `cwd` / `title` / `updatedAt`），用一个短命进程读取，不占连接配额
- 每个连接一个 `mcode acp` 进程（`AGENT_SHELL_MCODE_MAX_HOSTS`，默认 4）
- `?session=` → 客户端的 `session/new` 改写成 `session/load`，并把 `sessionId` 回填进响应（mcode 的 `session/load` 只回 modes / models / configOptions，不带 id）

## 安装

MiniMax Code 插件包要求 ZIP 根目录直接包含 `.minimax-plugin/plugin.json`：

```sh
node scripts/pack.mjs
cd dist && zip -r agent-shell-bridge-mcode.zip mcode
```

在 MiniMax Code 的插件入口导入该 ZIP。清单里的 `stdio.command` 必须是 PATH 中的解释器名（这里是 `node`），包内脚本用相对 `args` 引用。

## 环境变量

| 变量 | 默认 | 含义 |
| --- | --- | --- |
| `AGENT_SHELL_MCODE_BIN` | `~/.minimax-code/bin/mcode` | mcode 可执行文件 |
| `AGENT_SHELL_MCODE_PROFILE` | 空 | `mcode acp --profile <name>` |
| `AGENT_SHELL_MCODE_CWD` | 进程 cwd | 默认工作区 |
| `AGENT_SHELL_MCODE_MAX_HOSTS` | `4` | 同时存活的 mcode 进程数 |

共享：`AGENT_SHELL_BRIDGE_HOST` / `AGENT_SHELL_BRIDGE_PORT`。
