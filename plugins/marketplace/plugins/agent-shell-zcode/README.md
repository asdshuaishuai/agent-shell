# Agent Shell ZCode 插件

把 ZCode 的 headless app-server（`zcode app-server --stdio`）翻译成 ACP，接到共享桥接的 `/zcode`。

ZCode 4.2 的 CLI **没有 ACP 入口**（没有 `acp` 子命令或 flag，也没有 `agent-client-protocol` 依赖），所以只能走它自有的 ZCode Protocol：line-delimited JSON 的 `session/create|resume|send|subscribe|stop` + `session/event`。

## 包内容

```
.claude-plugin/plugin.json   ZCode / Claude 兼容插件清单
.mcp.json                    ${CLAUDE_PLUGIN_ROOT}/mcp-server.mjs
marketplace.json             本地 marketplace
mcp-server.mjs               MCP connector：启动桥接，暴露 agent_shell_zcode_status / agent_shell_zcode_workspaces
bridge.mjs                   入口：serveAgent(createZcodeAdapter)
adapter.mjs                  ZCode Protocol ↔ ACP 翻译 + session/list 工作区目录
skills/agent-shell-zcode/    使用说明
legacy/                      重构前的原文件
```

## 端点

- `ws://<host>:8790/zcode?cwd=<绝对路径>&session=<id>`
- `GET /health`、`GET /workspaces?agent=zcode`

## 工作区与任务

- 目录来自 ZCode 自己的 `session/list`（不带 workspace 时返回全部会话及其 `workspacePath`），**不读它的本地存储**；桥接自己的 registry 只补充首条 prompt 预览
- `?cwd=` → 该工作区一个共享 app-server（pool，默认最多 2 个）
- `?session=` → 客户端的 `session/new` 变成 `session/resume`，并把请求的 sessionId 回给客户端
- 交互去重：ZCode 每秒重发未答复的 interaction，桥接只把第一条转成 ACP 权限卡

## ZCode 4.2 适配

4.2 把内置 provider 配置挪到了 `<app>/Contents/Resources/config/provider/zcode-builtin.json`，而 CLI 只会找 `<入口目录>/provider/zcode-builtin.json` 和「入口上溯 5 级」的 `config/provider/zcode-builtin.json`，于是 `zcode app-server` 一启动就退出（`无法定位 CLI ZCode Built-in Provider Config`）。

适配器在 CLI 自己找不到时，用 `ZCODE_BUILTIN_PROVIDER_CONFIG_FILE` 把文件交给它；CLI 会像桌面端一样，在 `~/.zcode/v2/runtime/provider/...` 生成自己那份按 endpoint 划分的副本。

- 环境里已经显式配置了该变量 → 不动它
- CLI 自己能找到 → 不注入
- 手动指定：`AGENT_SHELL_ZCODE_BUILTIN_CONFIG=<path>`

## 安装

```sh
node scripts/pack.mjs
zcode plugins install /path/to/plugins/dist/zcode
# 或把带 marketplace.json 的目录作为本地 marketplace，安装 agent-shell-zcode
```

装完重启 ZCode 桌面端 / CLI。

## 环境变量

| 变量 | 默认 | 含义 |
| --- | --- | --- |
| `AGENT_SHELL_ZCODE_CWD` | MCP server cwd | 默认工作区 |
| `AGENT_SHELL_ZCODE_MODE` | `build` | ZCode 会话模式 |
| `AGENT_SHELL_ZCODE_MAX_HOSTS` | `2` | 同时存活的 app-server 数 |
| `AGENT_SHELL_ZCODE_IDLE_MS` | `600000` | 空闲 app-server 保活时间 |
| `AGENT_SHELL_ZCODE_NODE` | 自动 | 跑 `zcode.cjs` 的 Node（>= 22） |
| `AGENT_SHELL_ZCODE_BIN` | 自动 | `zcode.cjs` / `zcode` 路径 |
| `AGENT_SHELL_ZCODE_BUILTIN_CONFIG` | 自动 | 内置 provider 配置路径 |

共享：`AGENT_SHELL_BRIDGE_HOST` / `AGENT_SHELL_BRIDGE_PORT`。
