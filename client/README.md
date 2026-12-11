# Agent Shell MVP

一个通用的 Agent 小应用容器。首页只保留已经持久化的小应用；右上角 `+` 打开统一连接面板：

- **ZCode**：Web 小应用（zcode.z.ai），或 Agent Shell ZCode 插件（ACP 桥接）
- **StepCode**：Agent Shell Remote 插件，一次发现全部工作区/任务，按需恢复
- **MiniMax Code**：Agent Shell 桥接（`mcode acp` 透传），或本机 `mcode acp`
- **DeepSeek Harness**：Agent Shell 桥接（`dsh --profile acp` 透传，可选工作区与任务）、本机 ACP、Tether 或远程 ACP 桥
- **Web / 扫码**：任意 Agent Web UI；Web 对话框内直接扫码
- **远程 ACP / 本机 ACP**：任意 `ws(s)://` 或本机 stdio ACP Agent

接入最终仍落在一个 `MiniApp` 数据上；命名 Agent 只是预先填好 transport 的快捷入口。新增通用 Agent = 用户添加一条数据，不需要改代码、不需要发版。

## 桥接插件（Agent Shell Plugins）

插件已经移出本仓库，放在平级目录 `../plugins/`：**每个 agent 一个独立插件包，用它自己的插件格式**（StepCode `step.plugin.json`、ZCode `.claude-plugin` + `.mcp.json` + marketplace、MiniMax Code `.minimax-plugin`、dsh cordis 包），对外仍是**一个端口 `8790`，按 path 区分 agent**。

- `ws://<host>:8790/step` — StepCode（Step Agent SDK 帧透传）
- `ws://<host>:8790/zcode` — ZCode（`zcode app-server` → ACP）
- `ws://<host>:8790/mcode` — MiniMax Code（`mcode acp` ACP 透传）
- `ws://<host>:8790/dsh` — DeepSeek Harness（`dsh --profile acp` ACP 透传）
- `GET /health`、`GET /workspaces?agent=<id>`；工作区与任务用 `?cwd=<绝对路径>`、`?session=<id>` 选择
- 底层通信（WS 帧、HTTP、host pool、工作区目录结构、hub/link 注册协议）在插件仓库的 `core/` 共享；各 agent 的协议翻译与目录来源在各自包的 `adapter.mjs` 单独实现，新增 agent 不动核心
- 一个端口两种接入：先启动的插件拥有端口；后启动的插件经 `WS /register` 把自己的 agent 注册进已运行的桥接（adapter 与 agent 进程留在插件进程内，桥接只转发流量）；桥接消失后插件接管端口
- 打包：`node scripts/pack.mjs` 把 `core/` 复制进每个包并重写 import，产物在 `dist/<包>/`
- ZCode 多工作区：目录来自 ZCode 自己的 `session/list`（不带 workspace 时返回全部会话及其 `workspacePath`），不读它的本地存储
- 本机装了插件时，App 的添加面板会探测 `127.0.0.1:8790/health` 并直接预填本机地址
- mcode 多工作区：目录来自 `mcode acp` 的 `session/list`（每条会话带 `cwd` / `title` / `updatedAt`）；`?session=` 时把客户端的 `session/new` 改写成 `session/load`，并把 `sessionId` 回填进响应
- dsh 多工作区：目录来自 `dsh --profile acp` 的 `session/list`（只有 `sessionId` 与 `cwd`，无标题/时间）；`?session=` 时改写成 `session/resume` 并回填 `sessionId`，且会话 cwd 以会话自身为准（dsh 会拒绝跨目录恢复）
- dsh 没有 MCP 连接器，所以它用独立插件 `../plugins/dsh/`：一个 cordis 插件，在 dsh 进程内启动同一个桥接（同一端口、同一批 path）

## 运行

```sh
flutter pub get
flutter run -d macos
```

## UI/UX

- 自定义 Material 3 亮/暗双主题：`lib/ui/app_theme.dart`
- `AppBackground`：顶部紫/青光晕 + 点阵网格
- 统一组件：`ShellMark` 品牌标记、`AppAvatar`、`StatusPill`、`SurfaceCard`、`QuickActionTile`、`GradientButton`
- 首页：Hero 标题 + 小应用列表；没有数据时只显示「添加 Agent」
- ACP：渐变用户气泡、Agent surface、工具/计划/A2UI/权限卡片、渐变发送按钮
- 扫码：相机全屏 + 四角扫描框 + 动态扫描线 + 玻璃面板
- 语言：中文 / English / 繁體中文，跟随系统或手动切换（`lib/l10n/`）


## 代码结构

```text
lib/
  pages/      页面：首页、ACP 对话、Web 小应用、扫码
  widgets/    可复用组件：connect_sheet / connect_tile / mini_app_card / acp_chat_cards
  services/   数据与传输：bridge_agents（Agent 目录）、ACP/Step 会话、存储、工作区
  ui/         theme、design_tokens、背景、通用组件、触觉
  models/     MiniApp / AcpSpec / WebSpec
  l10n/       三语文案
```

- **Agent 目录单一来源**：`services/bridge_agents.dart` 定义每个 Agent 的 id、path、显示名、图标、accent、transport 和文案 key；连接面板、添加表单、卡片副标题都从它生成
- **设计 token**：`ui/design_tokens.dart` 收敛圆角/间距/时长；`ui/app_theme.dart` 统一 Material 3 组件主题（AppBar / BottomSheet / Card / Dialog / SnackBar / PopupMenu）
- **页面拆分**：ACP 对话卡片移到 `pages/acp_chat_cards.dart`（同库 extension），首页只保留状态与业务流程

## 基础交互（移动端优先）

- **左滑删除 + 撤销**：小应用卡片左滑移除，SnackBar 可原位恢复（保留索引，不会跑到列表末尾）
- **长按 = 操作菜单**：打开 / 重命名 / 移除；卡片右下角「⋯」保留同一组操作
- **表单自适应**：手机上是跟随键盘上移的底部弹层，平板/桌面仍是对话框；键盘 Done 直接提交
- **ACP 阅读保护**：上滑看历史时，新消息不会把视口拽回底部，而是浮出「回到最新」胶囊（有新内容时带圆点）
- **键盘**：聊天时间线滚动即收起键盘，点空白处也会收起；发送按钮随输入内容启用
- **Web**：左上角返回键退出小应用回到首页；「更多 → 返回网页上一页」或 iOS 侧滑才走网页历史；主文档加载失败显示重试卡片
- **Web 首屏/顶栏**：加载时显示品牌化首屏（解析到的图标或 ShellMark + 渐变进度条），页面在背后加载；顶栏显示小应用图标，站点自身布局不做改写
- **Web 常驻**：最多保留 3 个 WebView（IndexedStack），左上角返回/Android 返回只是隐藏到首页，再次打开同一个 App 不会重建页面，登录态与页面内连接都保留
- **Web 持久化**：登录态走 WKWebView 默认持久数据存储（Cookie / localStorage / IndexedDB），下次打开恢复 `lastUrl`；页面注入只做 `text-size-adjust`，且仅当页面自己没有 viewport 时才补一个，不覆盖站点自带布局
- **扫码**：顶部玻璃条固定「关闭 / 标题 / 切换摄像头 / 手电筒」，下拉可关闭；相机权限被拒时直接给「打开设置」和「重试」
- **图标**：`tool/generate_icon.py` 生成 iOS / Android / macOS 全套尺寸（渐变底 + 三层白色圆角环）
- **触觉**：统一走 `lib/ui/haptics.dart`，平台没有实现时静默降级

## 小应用图标

`lib/services/icon_resolver.dart` 会为每个接入解析真实图标并缓存在本地：

- Web：`apple-touch-icon` → PWA `manifest.icons` → `rel=icon` → `/favicon.ico`
- 远程 ACP：把 `ws(s)://` / `http(s)://` 改成对应的 http(s) 源，取站点图标
- Tether：页面加载后经本地代理抓 HTML 与图标，绝对地址会重写到代理源
- 只接受 PNG / JPEG / WebP / GIF（ICO 跳过），成功后存到 `Application Support/icons/`，首页直接读文件
- 失败或本地 ACP（没有站点）继续用首字母渐变头像；已有小应用会在下次启动时自动补齐图标

## 命名 Agent 接入（ZCode / StepCode / MiniMax Code / DSH / Claude / Codex）

右上角 `+` 的固定顺序是 **ZCode / StepCode / MiniMax Code / DeepSeek Harness / Claude Code / Codex / Web URL / 远程 ACP / 本机 ACP**，每一项用该 Agent 自己的图标（`assets/agents/`，取自各自 App 或官方 favicon）：

- **StepCode**：Agent Shell Remote 插件，填 `ws://<host>:8790/step`
  - `GET /workspaces` 直接读 `~/.stepcode/agent/sessions`，返回**全部工作区与任务**，不启动 SDK host
  - App 打开 StepCode 时先显示工作区选择：工作区 → 新任务或最近任务；选历史任务时 bridge 用 `step --sdk-stdio --resume <id>` 恢复，并回放历史消息
  - 一个 host 仍只服务一个 cwd；但 bridge 用 **LRU host pool（默认最多 2 个）**，空闲 host 保活 10 分钟，重连同工作区直接复用，第三个活跃工作区会被拒绝（1013）
- **ZCode**：点开后选择两种方式
  - **ZCode Web**：以 Web 小应用打开 `https://zcode.z.ai/`（默认名 ZCode、解析站点图标）
  - **ZCode 插件（ACP）**：连接 ZCode 里安装的 Agent Shell ZCode 插件 `ws://<host>:8790/zcode`；bridge 把 `zcode app-server --stdio` 的 JSON-RPC 翻译成 ACP，App 复用原生聊天/工具卡/权限按钮
  - ZCode 本身是开源项目 `zai-org/ZCode`；协议是 line-delimited JSON `session/create|send|subscribe|stop` + `session/event`，不是 ACP
- **MiniMax Code**：`/mcode`，`mcode acp` 本身就说 ACP，插件只做透传 + `session/list` 目录
- **DeepSeek Harness**：`/dsh` 或本机 ACP（`dsh --profile acp`）；手机端也可走 Tether
  - dsh 桌面端自带 `dsh web`，监听 127.0.0.1 且带 token 鉴权；其 profile 未装 tether 插件，手机不能直接连，需要装 `dsh-plugin-tether` 后用配对串/二维码
- **Claude Code**：`/claude`，通过官方 `claude-agent-acp` 把 Claude Code 包成 ACP；工作区目录读 `~/.claude/projects`
- **Codex**：`/codex`，通过 `codex-acp` 把 Codex 包成 ACP；工作区目录读 `~/.codex/sessions` 的 `session_meta`
- 以上 ACP 类 Agent 共用同一个桥接端口和选择器：`?cwd=` 选工作区，`?session=` 恢复任务；host 进程数各自有上限，超限返回 1013

## 宽屏工作区（iPad / 折叠屏）

`lib/ui/adaptive_layout.dart` 的 `useWorkspaceSplit()` 是唯一判据：

```text
shortestSide >= 600 && width > height && width >= 700
```

- 手机竖屏 / 横屏保持单列，和现状完全一致
- 平板 / 桌面宽屏为三列：**左侧任务栏 + 中间 Agent 流 + 右侧工作区**
- 左侧 `AgentSidebar` 显示 Agent 身份、新建任务、工作区选择，以及按工作区分组的任务列表
  - 宽度 ≥ 1180 自动展开为 264pt；700–1180 自动收成 64pt 图标栏；≥ 1040 可手动展开/收起
  - 图标栏保留返回、新建任务、工作区切换、工作区快捷入口和首页
- 工作区 `WorkspacePanel` 聚焦两件事：文件改动（按路径聚合 diff、+/- 行数）和操作日志（工具调用、状态、类型）
  - 文件条目可在「统一 diff」和「修改前 / 修改后」双栏之间切换，双栏显示带行号的完整旧/新文本
- 计划不再占用工作区 tab，改为挂在 chat 区域右上角的浮动列表 `PlanFloatingList`；点开是带进度和勾选状态的浮层，点空白处收起
- 手机和宽屏使用同一个计划入口；分栏只把文件改动和操作日志移到右侧，计划始终留在对话区域

### Subagent 展示

ACP 没有标准的 subagent 事件，所以由独立的 `SubagentTracker` 从 `Task` / `Agent` / `delegate` 类工具调用中推导：标题、类型、模型、prompt、状态和结果都从 `rawInput` / `rawOutput` 读取，页面和组件不写启发式逻辑。

- **宽屏**：chat 右上角是带标题的浮动状态列；右侧「操作日志」顶部列出子代理卡片，点开可看 task、type、model、prompt、result。点浮动列里的子代理会切换到日志 tab 并聚焦对应卡片。
- **竖屏**：chat 右侧是紧凑的圆形状态列（运行/失败/完成），点开后从右侧拉出二级窗口展示完整内容；不使用弹窗盖住整个对话。
- 子代理工具调用会从普通操作日志中剔除，避免同一行为出现两次。
- 计划仍走原来的 `PlanFloatingList`，与 subagent 列分开；两者同时在时纵向排布，不共享状态。

## 灵动岛 / Live Activity（iOS 16.1+）

ACP 权限请求会同步到锁屏 Live Activity 与灵动岛：

- Dart 侧：`lib/services/live_activity_service.dart`（`agent_shell/live_activity` 通道，show/clear 串行化）
- Swift 侧：`ios/Runner/LiveActivityPlugin.swift` + `ios/AgentShellLiveActivity/` Widget Extension
- 灵动岛展开态显示工具名、待审批数量与提示；审批完成或页面关闭即结束
- iOS 最低版本已统一为 16.1（Podfile、Runner、RunnerTests、Extension）

macOS entitlements 已关闭 App Sandbox，并开了 network client/server，方便本地 ACP 子进程和 iroh 同时工作。正式分发前需要重新评估沙箱策略。

## 已验证

- `flutter analyze`：0 error（仅剩 material.dart 迁移提示等 info）
- `flutter test`：175/175 通过（含桥接 token 迁移与 401 更新、Step 帧超限、StepCode 启动期警告与慢启动提示、对话记录配额、扫码 payload、A2UI、三语文案一致性与协议中性文案、宽屏三栏、任务侧栏展开/收起、工作区面板与前后对照 diff、subagent 检测/合并/浮动列/二级窗口、Live Activity 通道、长按菜单/左滑撤销/底部表单、扫码页顶部退出键、图标解析与缓存、命名 Agent 面板与 ZCode Web/插件选择、StepCode 工作区 URL 构造、Agent 图标资源、Diff 行级渲染、传输安全判定/脱敏、计划浮层、320pt + 2x 字号首页/操作面板/连接面板/工作区选择器）
- 安全链路实测：桥接 `bridge-token` 0600 自动生成；严格模式无 token 401、错 token 401、正确 token 200；带浏览器 `Origin` 的 WS 升级 403、原生 Dart `WebSocket` 101；`AGENT_SHELL_TLS_CERT/KEY` 下 `https` 200 + `wss` 101；MiniMax Code 经新桥 `initialize` → `session/new` 成功，macOS 客户端显示「已连接」
- `flutter build macos --debug`：✓ Built `agent_shell_mvp.app`
- `flutter build ios --simulator --debug`：✓ Built `Runner.app`，iPhone 18 Pro 安装启动成功
- `flutter build ios --debug --no-codesign`：✓ Built 真机 `Runner.app`（仅编译验证；物理机已断开，未安装）
- macOS 宽屏：1440×900 自动进入三栏（264pt 任务侧栏 + Agent 流 + 工作区面板）；侧栏按工作区分组列出任务，右侧显示 文件改动 / 操作日志；计划入口浮在 chat 右上角。截图：`/tmp/agent_shell_wide_sidebar_full.png`
- 本机 ACP 直连：macOS 上用不可达的 `ws://127.0.0.1:9999/mcode` 作为目标，App 仍直接拉起 `mcode acp`，`initialize` + `session/new` 成功并显示「已连接」，证明 loopback 不再经过桥接；本地 CLI 失败时会自动回退本机桥接
- iPhone 13 真机（Personal Team + 无线 localNetwork）：✓ 安装启动，扫码页相机预览正常
- 远程 ACP：dsh 0.2.2-rc.1 + Node 24，经 `acp_ws_bridge` 走 `ws://127.0.0.1:8788/acp`，`initialize` 与 `session/new` 成功
- Step SDK：声明式插件已安装到 `~/.stepcode/plugins`；StepCode TUI 与桌面端都启动了插件的 MCP connector 和桥接；模拟器 App 对两端均显示「已连接」，`initialize` / `query.start` 走通；当前账号无额度，回复为空并显示系统提示
- Step 多工作区：`GET /workspaces` 实测返回 27 个 workspace（含各 5-6 个任务，读取 `~/.stepcode/agent/sessions`，0 个 host 启动）；`?cwd=` + `session.list` 返回该工作区 6 个任务；同一 cwd 二次连接复用同一 host pid；并发两个 workspace 正常，第三个连接收到 1013；`?session=` + `--resume` 成功，`session.messages` 返回历史
- ZCode 插件（ZCode 4.2.0 / CLI 0.18.4）：`/workspaces?agent=zcode` 返回 31 个工作区、125 个会话（来自 ZCode 自己的 `session/list`）；`?cwd=` 新建会话与 `?session=` 恢复任务在「本进程起桥接」和「注册进已有桥接」两条路径都通过。4.2 的 CLI 没有 ACP 入口，仍走 app-server 翻译；它挪动了内置 provider 配置，适配器会在 CLI 自己找不到时用 `ZCODE_BUILTIN_PROVIDER_CONFIG_FILE` 注入
- 插件双拓扑矩阵：step / zcode / mcode / dsh / claude / codex 的「选工作区」「选任务」在 hub 与 link 两条路径全部通过；本机同时注册 5 个 agent 时 `/health` 返回 step / zcode / mcode / claude / codex
- StepCode 自定义测试模型：`AGENT_SHELL_STEP_MODEL=teleai/xing4.1-preview` 下 `initialize` → `query.start` → `ASSISTANT_FINAL "STEP_OK"`（不再依赖 Step 账号额度）
- StepCode 启动：停用配置里 4 个启动不了的 MCP 条目、给 13 个条目设 10 秒超时后，macOS 客户端经私有端口连接，新任务 2.5–3.3 秒出对话，恢复任务 2.9 秒（改动前 30.5 秒）；适配器预检的警告在对话顶部显示为琥珀色卡片
- mcode：`mcode exec` 返回 `MCODE_CLI_OK`，适配器返回 `MCODE_OK`，统一 hub `/mcode` 返回 `MCODE_HUB_OK`；Claude Code `CLAUDE_OK`；Codex ACP 全链路通，当前自定义网关返回 402 余额不足（适配层正常把错误透出）
- ZCode 多工作区 + 恢复：App 打开 `/zcode` 先显示工作区列表（deepcodeUI 36 个任务等）；选历史任务后 `session/resume` + 历史回放（user / thought / assistant / tool 卡片）并在顶部显示工作区·任务
- 已安装插件：ZCode marketplace `agent-shell-plugins`、Claude `agent-shell-claude@agent-shell-plugins`、Codex `agent-shell-codex@agent-shell-plugins`、StepCode `~/.stepcode/plugins/agent-shell-remote`
- DeepSeek Harness：以 dsh 官方 cordis 插件方式安装（profile bundles 含 `dsh-agent-shell-bridge`），实际 `dsh --profile acp` 启动后服务 `/dsh`；`initialize` / `session/new` / `session/resume` 通过，`session/set_config_option` 可切模型。App 在 dsh 返回的 `deepseek-account` 模型组存在时自动选中第一方登录模型（`DeepSeek-V4.1-Flash`），无需 `DEEPSEEK_API_KEY`；macOS 本地 stdio 返回 `DSH_LOGIN_APP_OK`，iOS 经桥接返回 `DSH_LOGIN_MOBILE_OK`。`/workspaces` 的任务标题从 `~/.dsh/sessions/*/session.v4.jsonl.zstd` 的首条 user message 提取（空会话显示 `#短id`）。截图：`../docs/screenshots/dsh-macos-chat.png`、`dsh-ios-chat.png`
- 真实 `tether-host 0.2.2` 端到端：`pairing-done` → `peer-connected` → `proxy-opened` → direct 路径，HTTP 200
- 本地 dsh ACP：`initialize` + `session/new` 成功，返回 session id

iOS 链接 `iroh_flutter` 时需要在 Podfile 的 `iroh_flutter` target 补 `-lresolv`（`netdev` 使用 `res_9_ninit`）。Podfile 已处理。

## 传输安全

客户端把连接分成三类处理：

- **本机 loopback**：`ws://127.0.0.1` / `http://127.0.0.1` 直接连接，不弹窗。
- **远程明文**：非 loopback 的 `ws://` / `http://` 在保存前弹出「连接未加密」，展示脱敏后的目标；确认后才写入。对话、路径和工具输出都可能被网络读取或篡改。
- **TLS**：`wss://` / `https://` 正常连接。桥接插件可用 `AGENT_SHELL_TLS_CERT/KEY` 直接提供 TLS，或放在 Cloudflare Tunnel / Tailscale 后面。

配套防护：

- **本机直连**：macOS 上 `mcode` / `dsh` / `claude` / `codex` 的 loopback 目标优先用本地 stdio 启动（`mcode acp`、`dsh --profile acp`、npx ACP 适配器），不经过 8790；启动失败自动回退本机桥接。LAN 和公网才走桥接 + token/TLS。
- 桥接 token 默认强制（含 loopback）。客户端把 token 存在系统安全存储（iOS Keychain；macOS 为应用支持目录下的 `0600` 文件，测试用内存实现），按「主机:端口」区分，以 `Authorization: Bearer` 发送：桌面端连接本机 loopback 桥接时自动读取 `~/.agent-shell/bridge-token`，手机端在添加对话框的 Token 栏粘贴一次。旧版本存进 URL 的 `?token=` 会在加载时迁入安全存储并从 URL 删除；桥接拒绝 token 时，会话页给出「更新 token」入口。
- ACP 单条消息上限 16 MiB（`acp_dart` 的 `maxMessageBytes`）；Step 帧超过 16 MiB 时会话报错结束，而不是静默丢弃。
- ACP stderr 诊断和图标下载日志会脱敏 `token/key/secret/code/password` 及 URL userinfo。
- WebView 在 release 关闭 Inspector，Cookies 不再跨小应用共享；非 http(s) 外链只允许 `mailto/tel/sms` 且需确认，其他 scheme 直接拦截。
- Tether 的 iroh 隧道本身是加密 QUIC；本地 HTTP 代理改为随机端口 + 每次启动的新 token，首个请求用路径 token 换 HttpOnly Cookie，其他本机进程无法直接复用注入的登录态。
- 应用列表仍是 SharedPreferences；桥接 token 已迁到系统安全存储。Tether 配对串仍在应用列表里。
- 对话记录有上限：500 条或约 40 万字符，超出后从最早的完整轮次开始省略，并在顶部提示省略了多少条；待审批的请求不会被省略。工具详情里的超大 JSON 在格式化前截断并标注。

## 小应用模型

```text
MiniApp
  kind = web | acp
  web.transport  = direct | tether
  acp.transport  = local  | websocket | http
```

- **Web direct**：`url` + Cookie/localStorage 持久化 + `lastUrl` 恢复
- **Web tether**：`endpointId[#code]`；App 起本地回环代理，WebView 加载 `127.0.0.1`
- **ACP local**：本机可执行文件 + args，经 stdio 说 ACP
- **ACP remote**：`ws://` / `wss://` / `http(s)://`

## 扫码

连接面板 → Web URL，输入框下方「扫码添加」：

- `http(s)://...`：直接固化为 Web 小应用，名称默认取域名
- `endpointId#123456` 或 64 位 hex：固化为 Tether 小应用
- JSON manifest：`{"type":"web"|"tether"|"acp", ...}`

首次 Tether 配对成功后，App 会把配对串里的 6 位码去掉，只保存 endpoint；后续用已配对身份 `Hello` 直连，避免拿过期码重复配对。

当前扫码支持 Android / iOS / macOS；Linux/Windows 会提示暂不支持（后续可接二维码图片识别）。

## Tether 接入（dsh 移动插件是参考实现）

连接面板 → DeepSeek Harness → Web (Tether) 使用配对串。核心流程：

1. 电脑侧安装 `dsh-plugin-tether`，启动 `dsh web`。插件会启动 `tether-host` sidecar，`--proxy-target` 指向 dsh web。
2. dsh「设置 → 手机远程」给出配对串 `endpointId#123456` 和二维码。
3. App 扫码或粘贴配对串，创建一个 Tether 小应用。
4. App 用 iroh 连接电脑，ALPN `dsh-tether/0`；首行发 `Pair`（已配对则 `Hello`）。
5. 配对成功后只保存 endpoint，丢弃 6 位码。
6. 每条本地代理连接开一条 iroh 流：先写 `{"type":"proxy"}`，之后透传原始 HTTP 字节；电脑侧转发到 dsh web。
7. WebView 加载 `http://127.0.0.1:<port>/`，看到的是 dsh 自己的完整 Web UI。

这套协议是通用的：`--proxy-target` 可以指向任意本地 web，dsh 只是第一个实现。App 不做 DOM 解析，也没有 dsh 专属 UI；审批仍在 dsh 页面里完成，App 只提示“等待批准”。

## ACP 内容渲染

非 Web 接入不再只是纯文本气泡：

- **Markdown**：Agent 文本用 `flutter_markdown_plus` 原生渲染，代码块带语法高亮
- **思考过程**：可折叠的 Markdown
- **工具调用**：状态卡片、输入/输出 JSON、正文、diff、图片、资源链接
- **Diff**：`diff_match_patch` 行级红绿 diff
- **计划**：checklist + 进度条 + 优先级
- **权限**：原生允许/拒绝按钮，不再自动 `allow_once`
- **图片**：Base64 图片直接 `Image.memory` 渲染
- **资源链接**：文件/URL 卡片，可点开外部链接
- **Usage**：header 显示 `12.4k / 128.0k` context 用量
- **A2UI**：`a2ui_flutter` 的 `MessageProcessor` + `A2uiSurface` 原生渲染
  - 基础 catalog + 自定义 Agent catalog（`lib/a2ui/agent_catalog.dart`）
  - 自定义组件：`Diff`、`Terminal`、`FileTree`
  - 支持 `_meta.a2ui` 或 Agent 文本里的 A2UI envelope
  - 普通 JSON 不会被误当成 A2UI
  - initialize 时通过 `_meta.a2ui` 广告支持的 catalog 和协议版本

演示 mock ACP：

```sh
dart run tool/mock_acp_server.dart
# 另开终端
flutter run -d macos --dart-define=INITIAL_ACP=ws://127.0.0.1:8787/acp
```

## 远程 ACP（WebSocket 桥）

`tool/acp_ws_bridge.dart` 把任意 stdio ACP agent 暴露为 WebSocket，手机用「+ → 远程 ACP」填 `ws://<电脑 IP>:8788/acp` 即可：

```sh
# 本机自测（127）
dart run tool/acp_ws_bridge.dart --dsh
dart run tool/acp_ws_probe.dart ws://127.0.0.1:8788/acp

# 手机/局域网
dart run tool/acp_ws_bridge.dart --host 0.0.0.0 --port 8788 --dsh
```

- `--dsh` 自动挑选 Node >= 24 和 dsh 的 `bin.js`（dsh ACP 要求 Node 24+），也可用 `-- <任意 ACP 命令>` 自己指定
- 每个 WebSocket 连接起一个独立 agent 进程，连接断开即回收
- `session/new` 的 `cwd` 会被改写成 host 端工作目录（`--cwd` 可指定，默认桥接启动目录），手机上的路径不会带到 host
- 没有鉴权，默认只绑 `127.0.0.1`；绑 `0.0.0.0` 时只在可信局域网使用
- 已用 dsh 实测：`initialize` 返回 ACP v1，`session/new` 返回真实 session id；Flutter 客户端经桥接显示「已连接」

StepCode 与 ZCode 原生都不说 ACP，本项目各自提供插件桥：

- ZCode 的 `app-server` 是自有 ZCode Protocol（line-delimited JSON），4.2 的 CLI 也没有 ACP 入口；Agent Shell ZCode 插件用 ACP 桥（`../plugins/zcode/`）接入，Web UI 仍作为 Web 小应用保留，不做 DOM 解码/原生重写
- StepCode 的 `step --sdk-stdio` 是 `step-agent-sdk` v1 的自定义 length-prefixed 协议（不是 ACP，也不是 MCP）；它只监听 stdio
- 远程入口是声明式 StepCode 插件 `../plugins/stepcode/`（`step.plugin.json` + MCP connector）：插件里启动桥接，App 的 `step` transport 直接消费；不再使用独立 Dart 服务
- ACP 桥自身也验证过 `--host 0.0.0.0` + `ws://192.168.31.193:8791/acp`，`initialize` / `session/new` 正常

## Step SDK（StepCode 插件）

StepCode 的 `step --sdk-stdio` 使用 `step-agent-sdk` v1：4 字节大端长度前缀 + JSON frame，frame 分 `request / response / event`，不是 ACP。因此 Agent 页面不再出现 ACP 字样：StepCode 卡片标识是 `STEP SDK`，连接状态显示「正在连接会话…」和「StepCode 会话已连接：…」；其他 Agent 同样只显示「会话」。

远程入口是一个**声明式 StepCode 插件**（`step.plugin.json` + MCP connector），不是独立启动服务，也不是 CLI `step install` 包。插件源码在 `../plugins/stepcode/`，已安装到：

```text
~/.stepcode/plugins/agent-shell-remote/
  step.plugin.json
  mcp-server.mjs                    # MCP connector，加载 extension 启动桥接
  extensions/agent-shell-remote.js  # /agent-shell 命令
  adapter.mjs / core/               # StepCode 适配 + 共享核心（打包时打进包内）
  skills/agent-shell-remote/SKILL.md
```

桌面端 `Plugins → Installed` 会列出 **Agent Shell Remote**；用 `Plugins → New → Import plugin` 导入同目录打出的 ZIP 也可以。StepCode CLI/TUI 与桌面端都会加载插件的 MCP server，MCP server 启动时拉起桥接（默认 `ws://127.0.0.1:8790/step`；端口已被别的插件占用时改为注册进去）。

桌面端是 Electron，插件会自动用已安装的 `~/.stepcode/bin/step` 作为 SDK host。SDK host 启动时会先连完 `~/.stepcode/config.toml` 里的全部 MCP 服务器才应答 `initialize`，这是 StepCode 自身的行为：某个服务器启动不了时，默认要等它 30 秒。停用启动不了的条目并给远程 / npx 条目设 `startup_timeout_sec = 10` 后，实测 2.4–3.3 秒。插件在客户端连上时先做一次只读预检，把会拖慢启动的条目（命令路径不存在、仅大小写不同的重复条目、没有超时的远程 / npx 条目）作为警告送进对话；`initialize` 超过 8 秒时对话区提示「StepCode 仍在启动」，75 秒上限不变。

App 里 `+ → StepCode`，填 `ws://<电脑 IP>:8790/step`，并在 Token 栏粘贴那台电脑上的 `~/.agent-shell/bridge-token`（本机桥接在 macOS 上会自动读取）。局域网：启动 StepCode 时设 `AGENT_SHELL_BRIDGE_HOST=0.0.0.0`（默认只绑 loopback）。

### 多工作区（不按工作区堆 host）

- `GET /workspaces?agent=step` 扫描 `~/.stepcode/agent/sessions` 的 JSONL header，返回全部 workspace、任务数、最近任务（名称/首条 prompt/更新时间）；这条路径**不启动任何 SDK host**
- App 打开 StepCode 时先显示工作区选择（工作区 → 新建任务 / 最近任务）；也可以把 `?cwd=<绝对路径>` 预先写进小应用 URL 跳过选择
- WebSocket：`/step?cwd=<绝对路径>&session=<session id>`；带 session 时 bridge 启动 `step --sdk-stdio --resume <id>`，App 连接后用 `session.messages` 回放历史
- Host pool：最多 `AGENT_SHELL_STEP_MAX_HOSTS`（默认 2，兼容旧名 `STEP_AGENT_SHELL_MAX_HOSTS`）个 `step --sdk-stdio`；同 `(cwd, session)` 的空闲 host 直接复用，超出上限先淘汰最久未用的空闲 host；第三个**活跃**工作区返回 close 1013
- 空闲 host 保活 `AGENT_SHELL_STEP_IDLE_MS`（默认 10 分钟，兼容旧名 `STEP_AGENT_SHELL_IDLE_MS`），断开连接时若正在跑 query 则立即回收
- 模型：`AGENT_SHELL_STEP_MODEL` 会传给 `step --model`；测试用 `teleai/xing4.1-preview`
- `session.list` 仍然只列当前 host 的 cwd（源码 `listStepSessions(manager.getCwd())`），但工作区/任务目录不再依赖它

客户端映射：

- `initialize` → `query.start` / `query.interrupt`
- `query.message` 里 `system init`、`assistant`（text / tool_use）、`user`（tool_result）、`result` 映射到现有聊天时间线
- `permission.request` 映射为原生权限卡；`sdk_tool.invoke` / `hook.invoke` 未启用
- `user_notification` 作为警告卡片显示（例如额度、MCP 警告）；StepCode 在 `initialize` 之前发出的那些先留在会话里，页面订阅后补上

没有 Step 账号额度时用自定义模型：`AGENT_SHELL_STEP_MODEL=teleai/xing4.1-preview` 下 `initialize` → `query.start` 正常返回。


## ZCode（插件 / ACP 桥）

ZCode 默认是 Web 小应用（`https://zcode.z.ai/`）；保留 Web 的同时新增本地插件，把 ZCode 的 app-server 翻译成 ACP，手机/平板可以复用原生聊天、工具卡、权限按钮和 usage。

插件源码在 `../plugins/zcode/`：

```text
.claude-plugin/plugin.json      # ZCode / Claude 兼容插件清单
.mcp.json                       # ${CLAUDE_PLUGIN_ROOT}/mcp-server.mjs
marketplace.json                # 本地 marketplace
mcp-server.mjs                  # MCP connector + status/workspaces 工具，启动桥接
bridge.mjs                      # 入口：serveAgent(createZcodeAdapter)
adapter.mjs                     # ZCode JSON-RPC ↔ ACP 翻译 + session/list 工作区目录
core/                           # 共享底层通信（打包时打进包内）
skills/agent-shell-zcode/       # 插件说明
legacy/                         # 重构前的原文件
```

安装（本机已装，已覆盖旧版）：

```sh
# 直接装目录，或用包内 marketplace.json 作为本地 marketplace
zcode plugins install /path/to/plugins/dist/zcode
```

ZCode 桌面端/CLI 加载插件后会启动：

- `ws://127.0.0.1:8790/zcode` — ACP（line-delimited JSON-RPC 2.0）
- `http://127.0.0.1:8790/health` — workspace / backend 状态

App 里 `+ → ZCode → ZCode 插件（ACP）`，填 `ws://<电脑 IP>:8790/zcode`。局域网：`AGENT_SHELL_BRIDGE_HOST=0.0.0.0`。

协议映射：

- ACP `initialize` / `session/new` / `session/prompt` / `session/cancel` → ZCode `session/create` / `session/send` / `session/stop`
- `session/event` 的 `model.streaming`（text / reasoning / tool_call）、`tool.updated`、`turn.completed` / `turn.failed`、`session.updated` → ACP `agent_message_chunk` / `agent_thought_chunk` / `tool_call(_update)` / `usage_update` / prompt stop reason
- `interaction/requestPermission` → ACP `session/request_permission`；plan approval / AskUserQuestion 也映射到权限卡
- `session/requestRuntimePreferences`、`interaction/requestOfficialMcpAuthHeaders`、`session/readReplyLanguage` 由 bridge 自动应答，不需要用户操作
- 一个 bridge 进程内按 workspace 复用 `zcode app-server`（默认最多 2 个）；`?cwd=` 选择 workspace，`?session=` 恢复任务
- ZCode 4.2：CLI 找不到内置 provider 配置时会直接退出，适配器在这种情况下用 `ZCODE_BUILTIN_PROVIDER_CONFIG_FILE` 把 `<app>/Contents/Resources/config/provider/zcode-builtin.json` 交给它

注意：新会话沿用 ZCode 该 workspace 上一次使用的模型。当前 `agent_shell_mvp` workspace 默认是 `LongCat-2.5`，额度已用尽时会返回 `ZCode error: Usage limit reached`；在 ZCode 桌面端切到可用模型后，新会话即使用该模型。


## Claude Code / Codex / MiniMax Code（同一套插件桥）

三者都是 CLI 形态，插件只负责把各自的 ACP 入口挂到同一个桥接端口：

| Agent | 包 | 底层 | path |
| --- | --- | --- | --- |
| Claude Code | `plugins/claude/` | `@agentclientprotocol/claude-agent-acp` | `/claude` |
| Codex | `plugins/codex/` | `@agentclientprotocol/codex-acp` | `/codex` |
| MiniMax Code | `plugins/mcode/` | `mcode acp` | `/mcode` |

- 插件格式各自原生：Claude 是 `.claude-plugin/plugin.json` + `.mcp.json`；Codex 是 Agent Plugins `plugin.json` + `mcp.json`；MiniMax Code 是 `.minimax-plugin/plugin.json` + `agent-shell.mcp.json`
- 三个插件都通过 `core/serve.mjs` 接到共享 hub：先启动的插件拥有 `8790`，其余经 `WS /register` 注册进来；hub 消失后插件会自己接管端口
- 工作区目录分别读 `~/.claude/projects`、`~/.codex/sessions`、`mcode acp session/list`；`?session=` 恢复任务
- 本机已安装并验证：
  ```sh
  claude plugin install agent-shell-claude@agent-shell-plugins
  codex plugin add agent-shell-codex@agent-shell-plugins
  # MiniMax Code：导入 dist/agent-shell-bridge-mcode.zip
  ```
- 实测：Claude `CLAUDE_OK`、mcode `MCODE_OK`；Codex ACP 全链路通，当前自定义网关返回 402（余额问题，不是适配层）

## 本地 ACP

`LocalAgents.detect()` 只负责发现可用的本机 ACP 入口：

- Node `>= 24.9`（nvm / Homebrew / PATH）
- `@deepseek-ai/dsh` 的 `bin.js`（`--profile acp`）
- `kimi` CLI（`kimi acp`）

首页 `+ → 本机 ACP` 选择检测到的 Agent，生成的仍然是一个标准 ACP 小应用。远程 ACP 用 `+ → 远程 ACP`。

## 移动端适配

- iOS：`NSCameraUsageDescription`、`NSLocalNetworkUsageDescription`、`NSAllowsLocalNetworking`
- Android：`CAMERA` 权限、`usesCleartextTraffic=true`（本地 tether 代理）、`minSdk 24`
- 首页右上角 `+` 打开统一连接面板（不再有 FAB/快捷入口）；WebView 页和 ACP 输入区都做了 SafeArea
- Xcode 27 起 Simulator 被 **DeviceHub** 取代；验证时用 DeviceHub 管理 iPhone 18 Pro，构建走 xcodebuild
- 桌面和移动统一用 `iroh_flutter`；iOS 用 CocoaPods/cargokit 编译 Rust，Android 用 NDK 28

## 我们做什么、不做什么

App 只做三件事：**发现并保存 Agent 入口**、**建立 transport**、**把 Agent 的状态渲染好**。

- 不内置模型，不代理模型请求，不保存 API key
- 不实现 Agent 逻辑（规划、工具循环、上下文管理都在 host 侧）
- 不 reimplement dsh：Tether 只实现 `dsh-tether/0` 的客户端一侧

关于 Flutter AI Toolkit：它是“聊天 UI + 可插拔 LLM provider”的组件库，`LlmChatView` 之外还带 Firebase 等 provider。聊天 UI 的思路可以借鉴，但它的 LLM provider 会把模型调用放进 App，和上面的边界冲突，因此**没有接入**，ACP / Web / Tether 三种 transport 仍是唯一的数据来源。

## MVP 边界

- ACP 权限请求现在是原生按钮；会话断开或页面关闭时会以 `CancelledOutcome` 结束挂起请求。
- WebView 只做通用移动注入（viewport / 安全区 / 44px 触摸目标），不做任何 vendor 专属 DOM 适配。
- Web 小应用页顶栏已统一为双行标题 + 域名 + 加载进度，和 ACP/首页同一套视觉。
- Tether 代理流是明文 HTTP，dsh web 暂不能开 TLS。
- Tether 审批只做 App 内提示；真正的批准仍在 dsh 自己的 Web UI 里完成。
- Live Activity 目前只覆盖 ACP 权限请求；Web / Tether 的审批仍走 App 内提示。
- Linux 使用 `flutter_inappwebview_linux`（WPE WebKit，beta）；`webview_cef` 作为备选，尚未接入。
- 身份密钥保存在应用支持目录的 `tether_identity.key`，首次连接自动生成。
