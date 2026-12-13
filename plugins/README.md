# Agent Shell 插件集

把本机各个编码 Agent 接到 Agent Shell（手机 / 平板 / 桌面）上的插件集，和客户端在同一个仓库（`plugins/`）。**每个 agent 一个独立插件包，用它自己的插件格式**；底层通信只有一份共享核心 `core/`。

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
- `GET /files?agent=<id>&cwd=<绝对路径>&path=<相对路径>` — 工作区里一个文件夹的条目（只读，给客户端的文件浏览器用）
- `GET /file?agent=<id>&cwd=<绝对路径>&path=<相对路径>` — 工作区里一个文件的文本（只读）
- `GET /models?agent=<id>` — 该 agent 的模型由哪些服务商提供、各自的端点（目前只有 StepCode 能回答，别的 agent 回空列表）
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
core/             共享核心：WS 帧、HTTP server、host pool、ACP stdio host、目录结构、工作区文件、hub/link 注册协议
stepcode/         StepCode 插件（step.plugin.json + MCP connector + extension）
zcode/            ZCode 插件（.claude-plugin + .mcp.json + marketplace）
mcode/            MiniMax Code 插件（.minimax-plugin + agent-shell.mcp.json）
dsh/              dsh 插件（cordis 包；dsh 没有 MCP 连接器，所以在 dsh 进程内 serve）
claude/           Claude Code 插件（.claude-plugin + .mcp.json）
codex/            Codex Agent Plugin（agent-plugins.org 清单 + mcp.json）
marketplace/      本地 marketplace：zcode / claude / codex 一次安装（内容由 scripts/sync_marketplace.mjs 从各包镜像而来）
dist/              打包产物（由 scripts/pack.mjs 生成，随仓库提交）
test/             node --test 的用例：帧解析、连接池、目录约束、脱敏、文件接口、StepCode 预检
scripts/hub.mjs   开发用：一个进程把全部 agent 都挂上
scripts/pack.mjs  打包：把 core 复制进每个包并重写 import，输出 dist/<包>/
scripts/sync_marketplace.mjs  把各包的运行脚本与 core 镜像进 marketplace/
<包>/legacy/      重构前的原文件，只作参考，不参与打包
```

## 打包

仓库里各包按相对路径引用 `../core`；分发时每个包必须自带 core：

```sh
node scripts/pack.mjs            # → dist/stepcode, dist/zcode, dist/mcode, dist/dsh, dist/claude, dist/codex
node scripts/sync_marketplace.mjs  # → marketplace/plugins/agent-shell-{zcode,claude,codex}
```

`pack.mjs` 会把 `core/` 复制进每个包、把 `../core/...` 重写成包内路径，并对产物逐个做 `node --check`。`dist/` 与 `marketplace/` 里的副本都随仓库提交，所以**改了 `core/` 或某个适配器之后要把两个脚本都跑一遍并一起提交**，否则装到各 Agent 里的插件还是旧的（例如旧插件的桥接对 `/files`、`/file` 没有回应）。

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
| `AGENT_SHELL_REQUIRE_TOKEN` | 开（含 loopback） | 所有 HTTP + WS 请求都要带 token；只有 loopback 绑定可以设 `0` 关闭 |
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

- **token**：首次启动生成 256-bit token 到 `~/.agent-shell/bridge-token`（0600）。校验默认强制，loopback 也不例外：同一台机器上的其他系统用户或进程不能直接驱动 Agent。优先用 `Authorization: Bearer`（HTTP 和 WebSocket 都支持，另有 `agent-shell.token.<token>` 子协议）；`?token=` 仍然接受，但会留在日志和书签里，不建议再用。确认这台机器只有自己使用时，可以设 `AGENT_SHELL_REQUIRE_TOKEN=0` 关闭 loopback 的校验；非 loopback 绑定始终强制。
- **Origin / Host**：所有带浏览器 `Origin` 的请求默认拒绝，避免任意网页通过 `ws://127.0.0.1:8790` 驱动本机 agent；需要网页接入时用 `AGENT_SHELL_ALLOWED_ORIGINS` 显式放行。loopback 绑定还会拒绝非本地 Host（防 DNS rebinding），`[::1]:8790`、`[0:0:0:0:0:0:0:1]:8790` 这类同一地址的不同写法会先归一化再比较。
- **TLS**：提供 `AGENT_SHELL_TLS_CERT` / `AGENT_SHELL_TLS_KEY` 后直接监听 `https`/`wss`；否则请把 hub 放在 TLS 隧道后面，公网不要直接用 `ws://`。
- **ACP 最小权限**：客户端只能调用 `initialize` / `session/*` / `prompt` / `cancel` 等白名单方法，白名单之外的方法由桥接直接以 `-32601` 回给客户端，不会转发给 Agent；`session/new` / `session/load` / `session/resume` 里的 `mcpServers`、`additionalDirectories`、`systemPrompt`、`env` 会被剥掉，防止通过桥接启动任意命令。
- **子进程隔离**：Agent 进程的环境变量里不带 bridge token 与 TLS 私钥（`agentEnv`），被 `npx` 下载下来的 shim 拿不到能冒充插件的凭证。
- **工作区约束**：`?cwd=` 只接受 `/workspaces` 已经列出的目录，没列出的一律拒绝（关闭码 1013），不会再悄悄回退到别的目录；目录已被删除时同样拒绝启动。开发调试需要任意目录时设 `AGENT_SHELL_ALLOW_ANY_CWD=1`。
- **工作区文件只读**（`core/files.mjs`）：`/files` 与 `/file` 只回答该 agent 目录里有登记的工作区，也就是它 `/workspaces` 回答里的 `defaultCwd` 和各个 `cwd`（3 秒内的回答会被记住，不为此再问一遍 agent）。`cwd` 不是其中之一时回 403；`path` 里的 `..` 和绝对路径，以及指到工作区外面的符号链接，都按不存在处理（404）：每一段路径都先解析成磁盘上的真实路径，再判断是否仍在工作区里。不进入 `.git`、`.svn`、`.hg`、`node_modules`、`Pods`、`.dart_tool` 这类工具自己的目录；不显示 `.env`、`.npmrc`、`.netrc`、`id_rsa`、`*.pem` / `*.key`、`credentials*`、`service-account*.json` 这类用来放凭证的文件（`.env.example` / `.sample` / `.template` 这类模板可以读）。单个文件最多给前 1 MiB，二进制文件只说明是二进制，不给内容；一个文件夹最多列 2000 项；agent 插件没应答时回 504。这两个接口同样要带 token，同样受 Origin / Host 校验。
- **模型端点不带凭证**（`core/models.mjs`）：`/models` 只回答每个服务商的 `id`、`baseUrl`、`api` 和模型 id。StepCode 适配器为此读它的 `models.json`（依次找 `AGENT_SHELL_STEP_AGENT_DIR`、`~/.stepcode/agent/models.json`、`~/.stepcode/models.json`），那个文件里的 `apiKey`、`headers` 一概不出适配器，无论是字面量、`$环境变量` 还是 `!命令`；端点的查询串里若夹着 `api_key=` 这类参数，也会被替换成 `***`。文件读不到或不是合法 JSON 时回空列表，不回错误。这个接口同样要带 token。
- **响应最小化**：`/health` 不再返回 pid、bin、agentDir、cwd；HTTP 500 只返回 `internal error`；debug 日志不记录帧内容。
- **日志脱敏**：所有经 `createLogger` 的输出、MCP 工具的错误文本、`status` 命令的错误文本都先过 `core/redact.mjs`：`Authorization: Bearer/Basic …`、`token=` / `api_key=` / JSON 里的同名键、`sk-…` / `ghp_…` / `AKIA…` / `AIza…` / JWT 都会被替换成 `***`。
- **内存上限**：单帧 16 MiB、分片合计 16 MiB、未 attach 的 pending 队列 64 帧 / 4 MiB、MCP 与 ACP stdio 单行 4 MiB（超限的行被丢弃，其后的正常消息不受影响）、写往 Agent 的 stdin 积压 4 MiB；超限直接关闭连接。
- **进程收尾**：Agent 自己退出、启动失败或堵住 stdin 时，host 只上报一次并回收进程；延迟 SIGKILL 只在该进程确实还活着时才发（pid 已被别的进程复用时不会误杀）；客户端在解析工作区期间断开时不会留下孤儿进程；客户端没发 close 帧就消失（被强制结束、断网）时，桥接一听到连接结束就把它记为已断开并收回它的会话名额，不会一直占着 Agent 的进程上限。

客户端会在保存非 loopback 的 `ws://` / `http://` 目标前弹出未加密确认。token 保存在客户端的系统安全存储里（iOS Keychain，macOS 为应用支持目录下的 `0600` 文件），按「主机:端口」区分，以 `Authorization: Bearer` 发送：桌面端连接本机 loopback 桥接时自动读取 `bridge-token`，手机端在添加对话框的 Token 栏粘贴一次即可。桥接拒绝 token（401 / 403）时，会话页直接给出「更新 token」入口。

## 测试

```sh
node --test plugins/test
```

不依赖本机装了哪些 Agent CLI：用临时 HOME、假的 ACP 脚本和随机端口覆盖 WebSocket 解析、连接池、目录约束、请求闸关、脱敏、stdio 分帧，一条从 HTTP / WebSocket 入口一路到子进程的端到端用例，以及客户端中途离开后不占 Agent 会话名额的用例（共 111 个）。StepCode 适配器另有一组预检用例：读取 `~/.stepcode/config.toml` 的 `[mcp_servers.*]`，点名启动不了的服务器、大小写重复的条目和没有超时的远程 / npx 条目，并作为 `user_notification` 送到刚连上的客户端。工作区文件接口有用例守住：只回答目录里的工作区、符号链接出不去、凭证类文件不显示、超限与二进制的回答。模型端点接口有用例守住：服务商的三种凭证写法都不出现在回答里，带 token 才能问，不能当 WebSocket 升级。ZCode 适配器对一个假的 app-server 有一组用例：新会话公布模式、模型和思考档位；不在名单上的模式、模型和档位到不了主机；换模型时带上该模型有的档位；计划在主机关掉它之前一直是显示的模式。

## 已验证（本机实测）

- 两种拓扑都跑通：**本进程起 hub** 与 **经 `/register` 注册进已有 hub**，step / zcode / mcode / dsh / claude / codex 的「选工作区」「选任务」全部生效
- 本机同时注册 5 个 agent：`/health` 返回 step / zcode / mcode / claude / codex；`/workspaces?agent=` 分别返回各自工作区
- StepCode 用自定义测试模型 `teleai/xing4.1-preview` 走通 `initialize` → `query.start` → `ASSISTANT_FINAL "STEP_OK"`
- StepCode 启动耗时（本仓库适配器 + 私有端口 + 测试模型）：改动前 `initialize` 30.5 秒；停用 4 个启动不了的 MCP 条目、给 13 个条目设 `startup_timeout_sec = 10` 后 2.4–3.3 秒；再给 9 个 npx 条目限制 npm 等 registry 的时间后，把 registry 人为拖慢到 8 秒也只是 5.7 秒，9 个服务器全部从本地缓存启动
- mcode：CLI `mcode exec` 返回 `MCODE_CLI_OK`，适配器 `MCODE_OK`，统一 hub `/mcode` 返回 `MCODE_HUB_OK`。Claude Code `CLAUDE_OK`；Codex ACP 全链路通，当前自定义网关返回 402 余额不足（适配层正常）
- ZCode 多工作区：`/workspaces?agent=zcode` 返回全部 workspace；`?cwd=&session=` 恢复任务并回放历史（4 条 user / 11 thought / 7 assistant / 11 tool）
- ZCode 会话设置（真实 app-server）：`session/create` 的 `settings` 里有 26 个模型、模式和思考档位；`session/setMode` 的 `plan` 让主机把计划打开而保持原模式，只在 `session.updated` 事件里带 `planEnabled: true`，订阅的客户端（`deliveryKind: desktop-continuous`）能收到；`session/setModel` 不带该模型有的思考档位时被拒（`Reasoning level is required`），不存在的模型是 `Provider Registry 中不存在 Model`；不认识的档位是 `Unsupported reasoning effort`
- 打包产物脱离仓库可运行：`dist/zcode` 自己起 hub、`dist/dsh` 注册进去，`/health` 两个 agent 齐全，目录正常返回
- 版本：ZCode 4.2.0（CLI 0.18.4）、MiniMax Code 0.8.5、dsh 0.2.2-rc.1、StepCode（`~/.stepcode/bin/step`）
- ZCode 4.2 的 CLI 没有 ACP 入口，所以 zcode 仍走 app-server 翻译；4.2 挪动了内置 provider 配置的位置，适配器会替它找到（见 `zcode/README.md`）
