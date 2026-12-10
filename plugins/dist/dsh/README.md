# Agent Shell dsh 插件

dsh 没有 MCP 连接器，所以这是一个 **cordis 插件**：在 dsh 进程内把 dsh 接到共享桥接的 `/dsh`（同一端口、同一批 path）。

## 包内容

```
package.json        包声明（dsh.bundle.patch 指向 cordis.patch.yml）
cordis.patch.yml    bundle patch：插入 agent-shell-bridge loader
index.js            cordis 插件入口：serveAgent(createDshAdapter)
adapter.mjs         dsh --profile acp 透传 + session/list 目录 + ?session= 改写
install.mjs         安装到 dsh profile（包 + dsh.profile.bundles）
```

## 端点

- `ws://<host>:8790/dsh?cwd=<绝对路径>&session=<id>`
- `GET /health`、`GET /workspaces?agent=dsh`

## 工作区与任务

- 目录来自 `dsh --profile acp` 的 `session/list`（只有 `sessionId` 与 `cwd`，没有标题和时间）
- 任务标题额外读 `~/.dsh/sessions/*/session.v4.jsonl.zstd` 的第一条 user message；dsh 每轮追加一个 zstd frame，Node 的 zstd 解码只读第一帧，所以优先调用 `zstd -dc`，没有 CLI 时回退到 `#短id`
- `?session=` → 客户端的 `session/new` 改写成 `session/resume` 并回填 `sessionId`；dsh **没有** `session/load`（返回 `-32601`），resume 只回 `configOptions`
- dsh 拒绝跨目录恢复，所以带 `?session=` 时以会话自己的 cwd 为准
- `session/set_config_option` 已加入桥接白名单，dsh 返回的 model / reasoning_effort configOptions 可以透传
- 每个连接一个 dsh 进程（`AGENT_SHELL_DSH_MAX_HOSTS`，默认 2）

## 安装

```sh
node install.mjs --profile acp             # 走 dsh plugin（需要可用的 pnpm）
node install.mjs --profile acp --manual    # pnpm 不可用时：只做符号链接 + 写 dsh.profile.bundles
node install.mjs --profile acp --uninstall
```

装完重启 dsh（或桌面端）。

## 环境变量

| 变量 | 默认 | 含义 |
| --- | --- | --- |
| `AGENT_SHELL_DSH_BIN` | 自动 | dsh 可执行文件 |
| `AGENT_SHELL_DSH_PROFILE` | `acp` | dsh profile |
| `AGENT_SHELL_DSH_ARGS` | 空 | 追加参数 |
| `AGENT_SHELL_DSH_CWD` | 进程 cwd | 默认工作区 |
| `AGENT_SHELL_DSH_MAX_HOSTS` | `2` | 同时存活的 dsh 进程数 |
| `AGENT_SHELL_DSH_TIMEOUT_MS` | `60000` | 桥接自身请求超时 |

共享：`AGENT_SHELL_BRIDGE_HOST` / `AGENT_SHELL_BRIDGE_PORT`。

dsh 的 bin 是 `#!/usr/bin/env node` 垫片且 ACP 要求 Node >= 24；桥接 spawn 时会把自己进程的 Node 目录前置到 `PATH`，避免 GUI 宿主用旧 Node 时静默退出。

模型方面：dsh 默认 `deepseek-official/deepseek-v4-flash` 需要 `DEEPSEEK_API_KEY`；登录账号后还会提供 `deepseek-account` 模型组。App 在 `configOptions` 里检测到 `deepseek-account` 时会自动选中第一个第一方模型（当前是 `DeepSeek-V4.1-Flash`），所以登录用户不需要额外 key；没有 account 组时保留默认模型，缺少 key 则显示“DeepSeek Harness 还没有配置 API Key”的友好提示。
