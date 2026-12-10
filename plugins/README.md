# Agent Shell 插件集

把本机各个编码 Agent 接到 Agent Shell（手机 / 平板 / 桌面）上的插件仓库。**每个 agent 一个独立插件包，用它自己的插件格式**；底层通信只有一份共享核心 `core/`。

对外只有**一个端口 `8790`，按 path 区分 agent**：

| path | agent | 协议 |
| --- | --- | --- |
| `/step` | StepCode | Step Agent SDK 帧透传（`step --sdk-stdio`） |
| `/zcode` | ZCode | `zcode app-server` → ACP 翻译 |
| `/mcode` | MiniMax Code | `mcode acp` ACP 透传 |
| `/dsh` | DeepSeek Harness | `dsh --profile acp` ACP 透传 |
| `/claude` | Claude Code | `claude-agent-acp` ACP 透传 |
| `/codex` | Codex | `codex-acp` ACP 透传 |

- `GET /health` — hub 与每个 agent 的状态
- `GET /workspaces?agent=<id>` — 该 agent 的工作区与任务目录
- `WS /<agent>?cwd=<绝对路径>&session=<id>` — 选工作区 / 恢复任务
- `WS /register` — 插件把自己的 agent 注册进已经在运行的 hub

## 一个端口，两种接入

每个插件入口都调用 `core/serve.mjs` 的 `serveAgent()`：

- 端口没人占 → 本进程起 hub（`core/hub.mjs`），把自己的 adapter 装进去；
- 端口已被占 → 经 `WS /register` 把 adapter 注册进那个 hub（`core/link.mjs`）：adapter 和 agent 进程仍留在插件进程内，hub 只转发流量；
- hub 消失 → 插件重试，这一次自己接管端口。

所以先启动的插件拥有端口，后启动的注册进来。同一台机器上不管装了哪几个插件，App 侧看到的都是 `8790` 上的一组 path。

## 目录

```
core/             共享核心：WS 帧、HTTP server、host pool、ACP stdio host、目录结构、hub/link 注册协议
stepcode/         StepCode 插件（step.plugin.json + MCP connector + extension）
zcode/            ZCode 插件（.claude-plugin + .mcp.json + marketplace）
mcode/            MiniMax Code 插件（.minimax-plugin + agent-shell.mcp.json）
dsh/              dsh 插件（cordis 包；dsh 没有 MCP 连接器，所以在 dsh 进程内 serve）
claude/           Claude Code 插件（.claude-plugin + .mcp.json）
codex/            Codex Agent Plugin（agent-plugins.org 清单 + mcp.json）
marketplace/      本地 marketplace：zcode / claude / codex 一次安装
scripts/hub.mjs   开发用：一个进程把四个 agent 都挂上
scripts/pack.mjs  打包：把 core 复制进每个包并重写 import，输出 dist/<包>/
<包>/legacy/      重构前的原文件，只作参考，不参与打包
```

## 打包

仓库里各包按相对路径引用 `../core`；分发时每个包必须自带 core：

```sh
node scripts/pack.mjs     # → dist/stepcode, dist/zcode, dist/mcode, dist/dsh
```

`pack.mjs` 会把 `core/` 复制进每个包、把 `../core/...` 重写成包内路径，并对产物逐个做 `node --check`。

## 安装

各包细节见包内 README：

- **stepcode** → 复制到 `~/.stepcode/plugins/agent-shell-remote/`（或 `Plugins → New → Import plugin` 导入 ZIP）
- **zcode** → `zcode plugins install <目录>`，或用包内 `marketplace.json` 作为本地 marketplace
- **mcode** → 打成 ZIP（根目录直接含 `.minimax-plugin/plugin.json`）在 MiniMax Code 插件入口导入
- **dsh** → `node install.mjs --profile acp`（pnpm 不可用时加 `--manual`）
- **claude / codex / zcode** → 用 `marketplace/`：
  ```sh
  zcode plugins marketplace add <repo>/marketplace
  zcode plugins install agent-shell-zcode@agent-shell-plugins
  claude plugin marketplace add <repo>/marketplace
  claude plugin install agent-shell-claude@agent-shell-plugins
  codex plugin marketplace add <repo>/marketplace
  codex plugin add agent-shell-codex@agent-shell-plugins
  ```

## 环境变量

共享（hub）：

| 变量 | 默认 | 含义 |
| --- | --- | --- |
| `AGENT_SHELL_BRIDGE_HOST` | `127.0.0.1` | 绑定地址；局域网用 `0.0.0.0` |
| `AGENT_SHELL_BRIDGE_PORT` | `8790` | 所有 agent 共用的端口 |
| `AGENT_SHELL_BRIDGE_STATE_DIR` | `~/.agent-shell` | 状态目录（含 `bridge-token`） |
| `AGENT_SHELL_BRIDGE_DEBUG` | 关 | `1` 打开传输日志（只记长度，不记帧内容） |
| `AGENT_SHELL_REQUIRE_TOKEN` | loopback 关 / 非 loopback 开 | 强制所有 HTTP + WS 请求携带 token |
| `AGENT_SHELL_TOKEN` | 自动生成 | 覆盖默认 token；留空则读写 `<stateDir>/bridge-token` |
| `AGENT_SHELL_ALLOWED_ORIGINS` | 空 | 允许的浏览器 Origin，逗号分隔；默认拒绝所有带 Origin 的请求 |
| `AGENT_SHELL_TLS_CERT` / `AGENT_SHELL_TLS_KEY` | 空 | 提供 PEM 后 hub 直接以 `https`/`wss` 监听 |
| `AGENT_SHELL_TLS_CA` | 空 | 插件 link 到 hub 时使用的 CA |
| `AGENT_SHELL_INSECURE_TLS` | 关 | 仅自签名调试：跳过 link 的证书校验 |
| `AGENT_SHELL_ALLOW_ANY_CWD` | 关 | 允许 `?cwd=` 指向目录列表之外（默认只接受 `/workspaces` 返回的目录） |
| `AGENT_SHELL_ALLOW_ANY_ACP_METHOD` | 关 | 放开 ACP 方法白名单（默认只允许 initialize/session/prompt/cancel 等） |

各 agent 自己的变量见对应包的 README。StepCode 可用 `AGENT_SHELL_STEP_MODEL=teleai/xing4.1-preview` 指定测试模型。

桥接 spawn agent 时会把自己进程的 Node 目录前置到 `PATH`（`core/env.mjs` 的 `agentEnv()`）：agent CLI 多是 `#!/usr/bin/env node` 垫片，GUI 启动的宿主 PATH 里常是旧 Node，dsh 会在旧 Node 上静默退出。

## 远程接入方案

公网/ VPN 接入的完整方案（未实现）见 [docs/remote-access-plan.md](docs/remote-access-plan.md)：Cloudflare Tunnel、Tailscale、frp/rathole、DDNS 对比与分阶段计划。

## 安全

桥接现在默认带一层传输防护：

- **token**：首次启动生成 256-bit token 到 `~/.agent-shell/bridge-token`（0600）。绑定非 loopback 时自动强制校验；loopback 想全开也强制时设 `AGENT_SHELL_REQUIRE_TOKEN=1`。HTTP 用 `?token=` / `Authorization: Bearer`，WebSocket 两种都支持。
- **Origin / Host**：所有带浏览器 `Origin` 的请求默认拒绝，避免任意网页通过 `ws://127.0.0.1:8790` 驱动本机 agent；需要网页接入时用 `AGENT_SHELL_ALLOWED_ORIGINS` 显式放行。loopback 绑定还会拒绝非本地 Host（防 DNS rebinding）。
- **TLS**：提供 `AGENT_SHELL_TLS_CERT` / `AGENT_SHELL_TLS_KEY` 后直接监听 `https`/`wss`；否则请把 hub 放在 TLS 隧道后面，公网不要直接用 `ws://`。
- **ACP 最小权限**：客户端只能调用 `initialize` / `session/*` / `prompt` / `cancel` 等白名单方法；`session/new` 与 `session/load` 里的 `mcpServers`、`additionalDirectories`、`systemPrompt` 会被剥掉，防止通过桥接启动任意命令。
- **工作区约束**：`?cwd=` 只接受 `/workspaces` 已经列出的目录，否则回退到该 agent 的默认工作区；开发调试需要任意目录时设 `AGENT_SHELL_ALLOW_ANY_CWD=1`。
- **响应最小化**：`/health` 不再返回 pid、bin、agentDir、cwd；HTTP 500 只返回 `internal error`；debug 日志不记录帧内容。
- **内存上限**：单帧 16 MiB、分片合计 16 MiB、未 attach 的 pending 队列 64 帧 / 4 MiB、MCP 单行 4 MiB；超限直接关闭连接。

客户端会在保存非 loopback 的 `ws://` / `http://` 目标前弹出未加密确认，桌面端会自动读取本机 token 填入连接 URL；手机端把 token 加在 URL 里配对一次即可。

## 已验证（本机实测）

- 两种拓扑都跑通：**本进程起 hub** 与 **经 `/register` 注册进已有 hub**，step / zcode / mcode / dsh / claude / codex 的「选工作区」「选任务」全部生效
- 本机同时注册 5 个 agent：`/health` 返回 step / zcode / mcode / claude / codex；`/workspaces?agent=` 分别返回各自工作区
- StepCode 用自定义测试模型 `teleai/xing4.1-preview` 走通 `initialize` → `query.start` → `ASSISTANT_FINAL "STEP_OK"`
- mcode：CLI `mcode exec` 返回 `MCODE_CLI_OK`，适配器 `MCODE_OK`，统一 hub `/mcode` 返回 `MCODE_HUB_OK`。Claude Code `CLAUDE_OK`；Codex ACP 全链路通，当前自定义网关返回 402 余额不足（适配层正常）
- ZCode 多工作区：`/workspaces?agent=zcode` 返回全部 workspace；`?cwd=&session=` 恢复任务并回放历史（4 条 user / 11 thought / 7 assistant / 11 tool）
- 打包产物脱离仓库可运行：`dist/zcode` 自己起 hub、`dist/dsh` 注册进去，`/health` 两个 agent 齐全，目录正常返回
- 版本：ZCode 4.2.0（CLI 0.18.4）、MiniMax Code 0.8.5、dsh 0.2.2-rc.1、StepCode（`~/.stepcode/bin/step`）
- ZCode 4.2 的 CLI 没有 ACP 入口，所以 zcode 仍走 app-server 翻译；4.2 挪动了内置 provider 配置的位置，适配器会替它找到（见 `zcode/README.md`）
