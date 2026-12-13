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

## 模型、模式与思考档位

app-server 每次回答会话（`session/create`、`session/resume`）和每次改动时，都带上这个会话的 `settings`：用户 registry 里的模型、当前模式、当前模型的思考档位。适配器把它翻成 ACP 的说法，`session/new` 的回答里因此有：

- `modes`：ZCode 自己的选择器给出的四个，名字和说明照它的——`build`（Ask before changes）、`guarded`（Autonomous mode）、`plan`（Plan mode）、`yolo`（Full access）
- `models`：`providerId/modelId`，名字是模型名，说明是服务商名
- `configOptions` 里的 `thinking`：当前模型的思考档位；模型没有档位时这一项不出现

三类切换各自转成 ZCode 自己的请求，只有名单上的值会到达主机：

| ACP 请求 | ZCode 请求 |
| --- | --- |
| `session/set_mode` | `session/setMode` |
| `session/set_model` | `session/setModel`，带上该模型有的思考档位（在用的那个，没有就取它的默认） |
| `session/set_config_option`（`thinking`） | `session/setThoughtLevel` |

主机拒绝时，拒绝的原话回给客户端；主机接受时，除回答请求外再推一次 `current_mode_update` / `current_model_update` / `config_option_update`。在 ZCode 自己的窗口里改了同一个会话，也会这样推过来。

两处和 ZCode 窗口里的行为不同，是有意的：

- **计划不是一种停得住的模式**。主机记住原来的模式，另外把计划打开，并且只在事件里说。所以适配器把「计划」显示为当前模式，直到主机把它关掉（计划获批、退出计划），再显示回原来的那个。
- **模式和思考档位不改 ZCode 自己的默认值**。`session/setModel` 和 `session/setThoughtLevel` 都带 `persistAsWorkspaceLastUsed: false`：选过的模型和档位由 Agent Shell 按任务记住，ZCode 在这个工作区新开会话时仍用它自己的上一个。模式做不到这一点——ZCode 把它按项目记在自己那里，和在它窗口里改是一样的。

## ZCode 4.2 适配

4.2 把内置 provider 配置挪到了 `<app>/Contents/Resources/config/provider/zcode-builtin.json`，而 CLI 只会找 `<入口目录>/provider/zcode-builtin.json` 和「入口上溯 5 级」的 `config/provider/zcode-builtin.json`，于是 `zcode app-server` 一启动就退出（`无法定位 CLI ZCode Built-in Provider Config`）。

适配器在 CLI 自己找不到时，用 `ZCODE_BUILTIN_PROVIDER_CONFIG_FILE` 把文件交给它；CLI 会像桌面端一样，在 `~/.zcode/v2/runtime/provider/...` 生成自己那份按 endpoint 划分的副本。

- 环境里已经显式配置了该变量 → 不动它
- CLI 自己能找到 → 不注入
- 手动指定：`AGENT_SHELL_ZCODE_BUILTIN_CONFIG=<path>`

## 安装

```sh
node scripts/pack.mjs
zcode plugins marketplace add <repo>/marketplace
zcode plugins install agent-shell-zcode@agent-shell-plugins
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
