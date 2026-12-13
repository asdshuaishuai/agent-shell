# Agent Shell 客户端

把各个编码 Agent 的任务放进同一个工作台的 Flutter 客户端（macOS / iOS）。起始页列出最近打开的任务和各个小应用；右上角 `+` 打开统一连接面板：

- **ZCode**：Web 小应用（zcode.z.ai），或 Agent Shell ZCode 插件（ACP 桥接）
- **StepCode**：Agent Shell Remote 插件，一次发现全部工作区/任务，按需恢复
- **MiniMax Code**：Agent Shell 桥接（`mcode acp` 透传），或本机 `mcode acp`
- **DeepSeek Harness**：Agent Shell 桥接（`dsh --profile acp` 透传，可选工作区与任务）、本机 Agent、Tether 或远程 Agent 桥
- **Claude Code / Codex**：官方的 ACP 适配器，经 Agent Shell 插件桥接
- **Web / 扫码**：任意 Agent Web UI；Web 对话框内直接扫码
- **远程 Agent / 本机 Agent**：任意 `ws(s)://` 或本机 stdio 的 ACP Agent

接入最终仍落在一个 `MiniApp` 数据上；命名 Agent 只是预先填好 transport 的快捷入口。新增通用 Agent = 用户添加一条数据，不需要改代码、不需要发版。界面里只说「Agent」「会话」「正在连接」，协议名（ACP、Step SDK）只留在这份文档里。

## 运行

```sh
flutter pub get
flutter run -d macos
```

- **调试入口**：`--dart-define=INITIAL_ACP=…`、`INITIAL_STEP=…`、`INITIAL_PROMPT=…`、`INITIAL_BRIDGE=…`、`INITIAL_BRIDGE_AGENT=…` 直接打开工作台里的一个任务（见 `lib/main.dart`）
- **演示数据**：`--dart-define=DEMO_WORKBENCH=true` 打开一个装着固定数据的工作台，用来截图和看布局。主题、语言、窗口和各面板由环境变量决定：

  | 变量 | 取值 |
  | --- | --- |
  | `DEMO_WINDOW` | `1440x900`，macOS 上的窗口大小 |
  | `DEMO_THEME` | `dark`，不设是亮色 |
  | `DEMO_LOCALE` | `en`、`zh`、`zh_Hant`，不设跟随系统 |
  | `DEMO_AUX` | `plan`、`usage`、`model`、`subagents`、`closed` |
  | `DEMO_BOTTOM` | `output`、`changes`、`subagents`、`closed` |
  | `DEMO_DIFF` | `true`：一处文件改动在前面 |
  | `DEMO_SPLIT` | `task`：一个任务并排；`diff`：一处改动并排；不设没有 |
  | `DEMO_FILES` | `tree`：侧栏显示文件树；`tab`：一个文件在前面；`beside`：一个文件并排；不设没有 |
  | `DEMO_CAPTURE` | 一个路径：到点把窗口写成 PNG |
  | `DEMO_CAPTURE_DELAY` | 那之前等几秒，不设 7 秒 |

- **截图工具**：`flutter test tool/demo_shots/demo_shots_test.dart` 在测试里把手机、iPad、桌面和起始页的各个场景画到 `/tmp/agent-shell-shots/tests/`，不断言任何东西

## 工作台

### 两种形态，一套断点

断点都在 `lib/ui/adaptive_layout.dart`：

| 判据 | 含义 |
| --- | --- |
| `useWorkspaceSplit(size)`：`shortestSide >= 600 && width > height && width >= 700` | 桌面的工作台（macOS、iPad 横屏）；否则是手机的那一套（手机横竖屏、iPad 竖屏） |
| `auxiliaryBarMinWidth = 1180` | 从这个宽度起，辅助栏放得下 |
| `sideBySideMinWidth = 1440` | 从这个宽度起，两栏对话放得下 |
| `sideBySideAuxMinWidth = 1540` | 并排时，辅助栏要放到这个宽度才放得下 |
| `conversationMinWidth = 480` | 对话区最窄有多窄；各栏先收窄或让位，不把它挤得更窄 |

### 桌面

```text
┌──┬────────────┬──────────────────────────────┬──────────────┐
│活│            │ 标签页： 任务 · 改动 · 文件     │ 计划         │
│动│            │                              │ 用量         │
│栏│  侧栏      │  对话（在前） │  对话（并排）   │ 子代理       │
│  │ 任务或文件  │                              │              │
│  │            ├──────────────────────────────┤              │
│  │            │ 输出 · 文件改动 · 子代理       │              │
├──┴────────────┴──────────────────────────────┴──────────────┤
│ 状态栏：连接 · 待审批 · 上下文剩余 · 工作区 · 任务 · Agent     │
└─────────────────────────────────────────────────────────────┘
```

- **活动栏**（48pt）：最上面是「工作区文件」，下面是各个 Agent；点一个 Agent，侧栏换成它的任务。最底下是回起始页
- **侧栏**（默认 260pt，200–440）：「新建任务」、这个 Agent 打开的任务、按工作区分组的最近任务、换工作区；也可以换成任务所在工作区的文件树
- **标签页**（38pt）：每个任务一个，文件改动和文件也能开成标签页。后台任务在等审批时标签上有角标；让出了会话的任务标签变灰
- **辅助栏**（默认 300pt，240–480，默认打开）：计划 / 用量 / 子代理详情，宽 1180 起才出现；并排时要到 1540。页签旁的按钮打开当前任务的「模型与设置」，它不是第四个页签：四个页签会全变成只有图标
- **底部面板**（默认 220pt，120–520，默认收起）：输出 / 文件改动 / 子代理
- **状态栏**（24pt）：连接状态、合计的待审批数（点一下跳到第一个在等的任务）、上下文剩余（点开是用量）、工作区 · 任务、当前模型（任务有设置且放得下时，点开是模型与设置）、Agent
- **模型与设置**（`views/task_settings_view.dart`，辅助栏里是 `panes/settings_pane.dart`）：当前任务用的是哪个模型、请求发往哪个端点、它是怎么连上的（Agent、地址、工作区、会话 id），以及这个 Agent 允许改的其它设置。入口都在任务上：输入框下方的芯片（模型 / 思考 / 审批，放得下时逐个出现，键盘弹起时收起）、状态栏里的模型名、辅助栏页签旁的按钮、⌘K 和「任务」菜单里的「模型与设置」。宽窗口在辅助栏展开，窄窗口弹对话框，手机弹底部面板。空闲时改的随下一轮生效并标出来，进行中改的立刻到达主机、从它的下一次请求起生效；选过的按 Agent 记在 `agent_settings_v1`，新任务连上后沿用，Agent 不再提供的不再问。Agent 没有任何可选项时这些入口都不出现
- **计划与子代理**：辅助栏的「子代理」面板列出子代理并展开详情；对话右上角的浮动状态列点一个就跳到它的卡片。辅助栏关着、放着别的面板或放不下时，点状态列进底部面板的「子代理」，用量改为弹出面板，计划浮在对话右上角
- 每条边都能拖，位置存进 `workbench_layout_v1`（`lib/workbench/layout_store.dart`），下次打开还在原处
- 窗口不够宽时各栏依次让位：并排时辅助栏要到 1540；侧栏放不下就只剩活动栏；侧栏的最大宽度也随窗口收窄。对话区始终保住 480pt（并排时两栏各 480pt）

### 手机与 iPad 竖屏

- **任务栏**：抽屉（全部任务与工作区）、Agent 头像与标题（点一下换任务）、状态点（连接中是转圈）、停止（只在运行时出现）、「⋯」（新任务 / 用量 / 模型与设置 / 回起始页）
- **对话**占满屏幕；计划是右上角的浮动胶囊，点开原地展开，点空白处收起；子代理是它下面的圆形状态列（最多 4 个，多出来的收进 `+N`），点一个从右侧拉出它的详情。上拉面板里也有「计划」和「子代理」两个标签
- **上拉面板**：输入框上方一排标签（文件改动 / 输出 / 子代理 / 计划 / 文件，带数量），拖动或点标签拉起，停在收起 / 半 / 全三档，快速一甩会直接到顶或到底；键盘弹起时收起，键盘走了回到原来的档
- **模型与设置**：输入框下方是模型、思考强度和审批三个芯片（放不下或键盘弹起时收起），点哪个都从底部拉出同一个面板，列出连接、带端点的模型和这个 Agent 的其它设置；「⋯」菜单里也有同一项
- **全屏的改动与文件**：点一处改动或一个文件，它盖住对话但留着输入框，右上角关闭回到面板；改动的标题栏能切统一 diff / 前后对照
- iPad 横屏（宽 ≥ 700 且横着）就是上面的桌面工作台

### 多任务

- 标签页是真会话（`TaskRegistry` / `TaskController`）：各自的事件处理、对话记录（500 条 / 约 40 万字符上限）和阅读位置；只挂载看得见的对话视图
- 每个任务自己推导工作区：小应用 URL 里带的 `?cwd=` / `?session=`，或所选的工作区
- **会话容量**：每个 Agent 的在线会话数取 `/workspaces` 回答的 `maxHosts`（默认 2）。再开一个之前，`makeRoomFor` 让同一个 Agent 最久没碰的空闲任务让出会话：先让不在视线里的，再让视线里的；执行中、连接中或等待审批的从不让出。谁都不能让出时，桥接拒绝新任务，那个任务显示原因和「重试」
- 让出会话的任务保留对话记录，标签变灰；再被点到就恢复
- 关掉一个还在跑或等审批的任务会先确认；都关掉后工作台显示空状态
- **没人回答的审批不会一直挂着**：StepCode 的主机等 60 秒就按拒绝继续，并说一声；客户端把那一轮里还没回答的请求结束掉，卡片改成「没有等到回答，… 没有执行」。一轮结束、断开或出错时仍在等的请求一样结束——否则卡片上的按钮永远可点，任务也永远算作「在等你」而不能让出会话
- 等审批的请求在所有任务之间合计，给灵动岛 / Live Activity 用；带着运行中的任务回起始页会先确认
- 回起始页时，前面留着的任务就是起始页的「最近任务」

### 并排

- 宽 1440 起可用：⌥⌘ \、标签条右边的并排按钮，或按住 option 点侧栏里的任务、文件树里的文件、一个标签
- 并排的是：另一个任务、一处文件改动或一个文件；它有自己的标签头（换位、关闭）
- **「在前」不等于「所在」**：点哪一栏，那一栏就是所在；底部面板、状态栏、命令面板和快捷键都跟所在
- 两栏的分界能拖，比例会被记住；并排时辅助栏到 1540 才回来，不然计划浮在对话上，用量和子代理在底部面板

### 工作区文件

- 侧栏的活动栏第一项或 ⇧⌘E：任务所在工作区的文件树（`FilesPane`），文件夹点开才去读；标题栏能刷新
- 点一个文件开成只读标签页（`FileView`）：路径、行数与大小、任务有没有改过它、刷新、关闭；行号 + 按语言高亮，亮色是 GitHub 配色，暗色是 Atom One Dark（`views/code_highlighter.dart`，对话里的代码块用同一套）
- 文件标签页放在前面，或在旁边（并排时按住 option 点）
- 任务改过的文件在树里带 `A` / `M` / `D`，点标记直接开那处改动；文件自己的标题栏也写明任务有没有改过它
- 数据经 `services/workspace_files.dart` 的 `WorkspaceFilesClient` 问插件的 `GET /files`、`GET /file`，由 `WorkspaceFilesStore` 按文件夹缓存（留 12 份文本、8 个文件夹）。插件的每种拒绝各有一句三语提示：桥接不提供文件（旧插件）、token 不对、不是这个 Agent 的工作区、找不到、读不出来
- 手机上是上拉面板的第 5 个标签；点文件全屏打开，带自己的底色

### 命令面板、快捷键与菜单栏

命令只定义在 `lib/workbench/chrome/commands.dart`；命令面板、菜单栏和快捷键都从这一份来。Apple 平台用 ⌘，其余用 Ctrl；并排的 Option 在其余平台是 Alt。

| 键 | 命令 | 说明 |
| --- | --- | --- |
| ⌘K | 命令面板 | 分任务 / 显示 / 前往三组，↑↓ 选，⏎ 执行 |
| ⌘T | 新任务 | 在当前工作区 |
| ⌘W | 关闭标签页 / 关闭任务 | 所在的是改动或文件就关它，否则关任务 |
| ⌥⌘→ / ⌥⌘← | 下一个 / 上一个标签页 | |
| ⌘1 … ⌘9 | 前往对应的标签页 | |
| ⌘B | 侧栏 | 展开或收起（桌面） |
| ⇧⌘E | 工作区文件 | 侧栏换成文件树（桌面） |
| ⌘J | 底部面板 | 显示或隐藏（桌面） |
| ⌘\ | 辅助栏 | 显示或隐藏（桌面，放得下时） |
| ⌥⌘ \ | 并排 | 显示或收起（宽 1440 起） |

macOS 的菜单栏（`chrome/menu_bar.dart`，`PlatformMenuBar`）：应用菜单（关于、隐藏、退出）、文件（新任务、关闭、回起始页）、编辑（撤销 / 重做 / 剪切 / 拷贝 / 粘贴 / 全选）、显示（命令面板、侧栏与并排的开关、文件、辅助栏和底部面板的各个面板）、任务（停止、模型与设置、重试、更新 token、切换标签页）、前往（每个标签页）、窗口。

### 起始页

- 左边是「最近任务」：所有 Agent 里前面留着的任务，最近的在前，点一下回到那次会话
- 右边是各个小应用，点一个先选工作区（工作区 → 新任务或最近任务），再进工作台；Agent 没有登记的工作区时由工作台自己问
- 右上角：语言、`+`（连接面板）；小应用的「⋯」和长按：打开 / 重命名 / 移除，左滑移除可撤销
- 什么都没有时只留「添加 Agent」；底部「开源许可」打开 Flutter 的 `LicenseRegistry`

## 桥接插件（Agent Shell Plugins）

插件在同一仓库的 `../plugins/`：**每个 agent 一个独立插件包，用它自己的插件格式**（StepCode `step.plugin.json`、ZCode `.claude-plugin` + `.mcp.json` + marketplace、MiniMax Code `.minimax-plugin`、dsh cordis 包、Claude Code / Codex 的 Agent Plugins 清单），对外仍是**一个端口 `8790`，按 path 区分 agent**。

- `ws://<host>:8790/step` — StepCode（Step Agent SDK 帧透传）
- `ws://<host>:8790/zcode` — ZCode（`zcode app-server` → ACP）
- `ws://<host>:8790/mcode` — MiniMax Code（`mcode acp` ACP 透传）
- `ws://<host>:8790/dsh` — DeepSeek Harness（`dsh --profile acp` ACP 透传）
- `ws://<host>:8790/claude`、`/codex` — Claude Code、Codex（官方 ACP 适配器透传）
- `GET /health`、`GET /workspaces?agent=<id>`（工作区与任务目录）、`GET /files`、`GET /file`（工作区文件，只读）；会话用 `?cwd=<绝对路径>`、`?session=<id>` 选择
- 都要带 bridge token；一个端口两种接入（先启动的插件拥有端口，后来的经 `WS /register` 注册进去）、打包与各 agent 的细节见 [plugins/README.md](../plugins/README.md)

## 代码结构

```text
lib/
  pages/      起始页、连接面板与各添加对话框、Web 小应用、扫码、工作区选择
  workbench/  工作台：任务与标签页（控制器）、桌面与手机两种外壳（shell/）、
              活动栏 / 侧栏 / 标签条 / 状态栏 / 命令面板 / 菜单栏（chrome/）、
              各个面板（panes/）、对话 / 输入框 / 改动 / 文件（views/）、
              布局持久化、起始页的最近任务、固定数据的演示
  services/   数据与传输：bridge_agents（Agent 目录）、工作区目录、工作区文件、
              ACP/Step 会话、存储与安全存储、Tether、传输安全
  widgets/    工作台之外的通用组件：连接面板、diff 与前后对照、文件树、终端视图、
              计划浮层、子代理状态列与详情
  ui/         主题、设计 token、背景、通用组件、自适应布局、触觉
  models/     MiniApp / AcpSpec / WebSpec / WorkspaceSelection
  a2ui/       自定义 A2UI catalog（Diff / Terminal / FileTree）
  l10n/       三语文案
```

- **Agent 目录单一来源**：`services/bridge_agents.dart` 定义每个 Agent 的 id、path、显示名、图标、accent、transport 和文案 key；连接面板、添加表单、活动栏都从它生成
- **视图由控制器驱动**：`shell/` 里的两种外壳只读 `WorkbenchController` 和各任务的 `TaskController`，业务状态不落在视图里；只挂载看得见的任务的对话视图
- **设计 token**：`ui/design_tokens.dart` 收敛圆角/间距/时长；`ui/app_theme.dart` 统一 Material 3 组件主题（AppBar / BottomSheet / Card / Dialog / SnackBar / PopupMenu）
- 写代码前先看 [AGENTS.md](AGENTS.md)：断点、快捷键、会话容量、测试写法和联调约定都在那里

## 小应用图标

`lib/services/icon_resolver.dart` 会为每个接入解析真实图标并缓存在本地：

- Web：`apple-touch-icon` → PWA `manifest.icons` → `rel=icon` → `/favicon.ico`
- 远程 ACP：把 `ws(s)://` / `http(s)://` 改成对应的 http(s) 源，取站点图标
- Tether：页面加载后经本地代理抓 HTML 与图标，绝对地址会重写到代理源
- 只接受 PNG / JPEG / WebP / GIF（ICO 跳过），成功后存到 `Application Support/icons/`，起始页直接读文件
- 失败或本地 ACP（没有站点）继续用首字母渐变头像；已有小应用会在下次启动时自动补齐图标

## 命名 Agent 接入（ZCode / StepCode / MiniMax Code / DSH / Claude / Codex）

右上角 `+` 的固定顺序是 **ZCode / StepCode / MiniMax Code / DeepSeek Harness / Claude Code / Codex / Web URL / 远程 ACP / 本机 ACP**，每一项用该 Agent 自己的图标（`assets/agents/`，取自各自 App 或官方 favicon）：

- **StepCode**：Agent Shell Remote 插件，填 `ws://<host>:8790/step`
  - `GET /workspaces` 直接读 `~/.stepcode/agent/sessions`，返回**全部工作区与任务**，不启动 SDK host
  - 在工作台里给 StepCode 选工作区（工作区 → 新任务或最近任务）；选历史任务时 bridge 用 `step --sdk-stdio --resume <id>` 恢复，并回放历史消息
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

## 计划与子代理

- **计划**来自 Agent 上报的计划事件，是 checklist + 进度条 + 优先级。桌面上在辅助栏的「计划」面板；辅助栏关着、放着别的面板，或窗口放不下辅助栏时，计划是对话右上角的浮动列表 `PlanFloatingList`。手机上它始终是这个浮动列表，上拉面板里另有一个「计划」标签。
- **子代理**：ACP 没有标准的 subagent 事件，所以由独立的 `SubagentTracker` 从 `Task` / `Agent` / `delegate` 类工具调用中推导：标题、类型、模型、prompt、状态和结果都从 `rawInput` / `rawOutput` 读取，页面和组件不写启发式逻辑。子代理工具调用会从普通输出里剔除，避免同一行为出现两次。
- **在哪看**：对话右上角的 `SubagentRail` 是状态列（桌面是带标题的胶囊，手机是圆形图标），点一个就去看它的详情：桌面进辅助栏（放不下时进底部面板）的「子代理」面板并聚焦那一张卡片，手机从右侧拉出二级窗口 `showSubagentDetails`；列里放不下的收进「+N」，点开列出全部。底部面板的「子代理」标签对当前所在的任务列出同样的卡片。
- 计划和子代理是两列，各管各的状态。

## 灵动岛 / Live Activity（iOS 16.1+）

ACP 权限请求会同步到锁屏 Live Activity 与灵动岛：

- Dart 侧：`lib/services/live_activity_service.dart`（`agent_shell/live_activity` 通道，show/clear 串行化）
- Swift 侧：`ios/Runner/LiveActivityPlugin.swift` + `ios/AgentShellLiveActivity/` Widget Extension
- 灵动岛展开态显示工具名、待审批数量与提示（所有任务合计）；审批完成或页面关闭即结束
- iOS 最低版本已统一为 16.1（Podfile、Runner、RunnerTests、Extension）

macOS entitlements 已关闭 App Sandbox，并开了 network client/server，方便本地 ACP 子进程和 iroh 同时工作。正式分发前需要重新评估沙箱策略。

## 已验证

- `flutter analyze`：0 error / 0 warning（info 只剩 `package:flutter/material.dart` 的弃用提示，和 `tool/` 里的 `avoid_print`）
- `flutter test`：402/402 通过。工作台这一部分：桌面 1440×900 / 1180×820 / 900×640、并排 1600×1000、手机 390×844 / 320×568、iPad 横竖屏的布局与快捷键；两个任务之间的切换、会话容量与让出、恢复；后台任务的审批角标与合计的待审批数、离开确认；起始页的最近任务；工作区文件的目录、标签页、并排、改动标记，和手机上的全屏文件；代码高亮跟随主题。其余是桥接 token 迁移与 401 更新、Step 帧超限、StepCode 启动期警告与慢启动提示、对话记录配额、扫码 payload、A2UI、三语文案一致性与协议中性文案、320pt + 2x 字号、图标解析与缓存、Diff 行级渲染、传输安全判定/脱敏
- 模型与设置（真实主机）：客户端自己的 `StepSession` / `TaskController` 连真实的 StepCode（私有桥接 8799 + 测试模型）——连上就知道当前模型、列出 7 个可选模型；空闲时选的随下一次 `query.start` 发出并被开头的 `init` 证实；回合进行中改思考强度、审批方式和模型都被接受并显示；换一个任务后沿用上次的选择；选了主机没有的模型时对话里给出提示。换模型是真的换了：在 `step/step-3.7-flash` 上跑了一轮，开头的 `init` 和 StepCode 自己的会话记录都写着这个模型；另一轮进行到一半切过去，之后的那次回复由它答，切换时已经在生成的那一次仍由原模型完成。MiniMax Code、DeepSeek Harness、Claude Code、Codex 各连真实的本机进程（不发提示词），读它们实际公布的选项并逐项重选当前值。ZCode 经客户端自己的 `AcpSession` / `TaskController` 连真实的 app-server（私有桥接，不发提示词）：一连上就列出 26 个模型、四个模式和思考档位，逐个切换模式、换模型再换回、改思考档位都被接受并显示。实测改正的偏差见根目录 README 的「已验证」
- 安全链路实测：桥接 `bridge-token` 0600 自动生成；严格模式无 token 401、错 token 401、正确 token 200；带浏览器 `Origin` 的 WS 升级 403、原生 Dart `WebSocket` 101；`AGENT_SHELL_TLS_CERT/KEY` 下 `https` 200 + `wss` 101；MiniMax Code 经新桥 `initialize` → `session/new` 成功，macOS 客户端显示「已连接」
- `flutter build macos --debug`：✓ Built `agent_shell_mvp.app`（显示名 Agent Shell）
- `flutter build ios --simulator --debug`：✓ Built `Runner.app`，iPhone 18 Pro 安装启动成功
- 真实链路的审批（私有桥接 + 测试模型）：客户端自己的 `StepSession` / `TaskController` 连真实的 StepCode 主机，卡片给出「允许 / 拒绝」，回答后 `hello.md` 写入、回复带 `REALCHAIN_DONE`；不回答时 60 秒后主机放弃，请求自行结束，任务恢复为可让出
- `flutter build ios --debug --no-codesign`：✓ Built 真机 `Runner.app`（仅编译验证；物理机已断开，未安装）
- 工作台截图：macOS 上用 demo 构建实拍了亮 / 暗、并排、文件标签页、并排看文件、改动、用量和命令面板；手机与 iPad 的各个场景由截图工具画出。每一张都逐张过目，收在 `../docs/screenshots/`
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
- ZCode 多工作区 + 恢复：打开 `/zcode` 时先给出工作区列表（deepcodeUI 36 个任务等）；选历史任务后 `session/resume` + 历史回放（user / thought / assistant / tool 卡片），侧栏与状态栏显示这个任务
- 已安装插件：ZCode marketplace `agent-shell-plugins`、Claude `agent-shell-claude@agent-shell-plugins`、Codex `agent-shell-codex@agent-shell-plugins`、StepCode `~/.stepcode/plugins/agent-shell-remote`
- DeepSeek Harness：以 dsh 官方 cordis 插件方式安装（profile bundles 含 `dsh-agent-shell-bridge`），实际 `dsh --profile acp` 启动后服务 `/dsh`；`initialize` / `session/new` / `session/resume` 通过，`session/set_config_option` 可切模型。App 在 dsh 返回的 `deepseek-account` 模型组存在时自动选中第一方登录模型（`DeepSeek-V4.1-Flash`），无需 `DEEPSEEK_API_KEY`；macOS 本地 stdio 返回 `DSH_LOGIN_APP_OK`，iOS 经桥接返回 `DSH_LOGIN_MOBILE_OK`。`/workspaces` 的任务标题从 `~/.dsh/sessions/*/session.v4.jsonl.zstd` 的首条 user message 提取（空会话显示 `#短id`）。改版前界面的截图：`../docs/screenshots/history/dsh-macos-chat.png`、`history/dsh-ios-chat.png`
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
- `GET /models?agent=` 和其它 HTTP 接口一样要 bridge token；桥接只回服务商、端点地址、接口类型和模型 id，`models.json` 里的 `apiKey` / `headers` 从不进回答；客户端只拿它来显示，不拿它发请求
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
- **Usage**：状态栏显示上下文剩余（如 `remaining 149.8k`），点开是用量面板；手机上在任务栏的「⋯」菜单里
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

起始页 `+ → StepCode`，填 `ws://<电脑 IP>:8790/step`，并在 Token 栏粘贴那台电脑上的 `~/.agent-shell/bridge-token`（本机桥接在 macOS 上会自动读取）。局域网：启动 StepCode 时设 `AGENT_SHELL_BRIDGE_HOST=0.0.0.0`（默认只绑 loopback）。

### 多工作区（不按工作区堆 host）

- `GET /workspaces?agent=step` 扫描 `~/.stepcode/agent/sessions` 的 JSONL header，返回全部 workspace、任务数、最近任务（名称/首条 prompt/更新时间）；这条路径**不启动任何 SDK host**
- 在工作台里给 StepCode 选工作区（工作区 → 新建任务 / 最近任务）；也可以把 `?cwd=<绝对路径>` 预先写进小应用 URL 跳过选择
- WebSocket：`/step?cwd=<绝对路径>&session=<session id>`；带 session 时 bridge 启动 `step --sdk-stdio --resume <id>`，App 连接后用 `session.messages` 回放历史
- Host pool：最多 `AGENT_SHELL_STEP_MAX_HOSTS`（默认 2，兼容旧名 `STEP_AGENT_SHELL_MAX_HOSTS`）个 `step --sdk-stdio`；同 `(cwd, session)` 的空闲 host 直接复用，超出上限先淘汰最久未用的空闲 host；第三个**活跃**工作区返回 close 1013
- 空闲 host 保活 `AGENT_SHELL_STEP_IDLE_MS`（默认 10 分钟，兼容旧名 `STEP_AGENT_SHELL_IDLE_MS`），断开连接时若正在跑 query 则立即回收
- 模型：`AGENT_SHELL_STEP_MODEL` 会传给 `step --model`；测试用 `teleai/xing4.1-preview`
- `session.list` 仍然只列当前 host 的 cwd（源码 `listStepSessions(manager.getCwd())`），但工作区/任务目录不再依赖它

客户端映射：

- `initialize` → 之后紧接着两个问题：`runtime.supported_models`（回答是裸数组 `[{id, provider, model, displayName}]`，不是包在对象里的）和一个不带提示词的 `query.start`
- `query.start`（不带提示词）只让主机回一条开头消息和一条 `num_turns: 0` 的结果，不调用模型：客户端用它在一连上时知道当前模型，结果那条不会被当成一轮结束；真正的提示词会等它回来再发，因为主机一次只服务一个 query
- `query.start` 的 `options`：`permissionMode`、`hasPermissionCallback`、`model`、`maxThinkingTokens`；开头消息里的 `model` / `permissionMode` 是这一轮实际生效的
- `query.set_model` / `query.set_max_thinking_tokens` / `query.set_permission_mode` 只在有回合进行中时有效，帧上要带 `sessionId`（回合的 queryId 或 sessionId 都认）；没有回合时回 `SESSION_NOT_FOUND`，所以空闲时改的先记下，随下一次 `query.start` 发出；回合刚结束那一下撞上的也这样处理
- 回合中的 `query.set_model` 被接受后，从主机的下一次请求起才是新模型：切换时已经在生成的那一次仍由原模型完成。实测是一轮里切过去之后，紧接着的一次工具调用还是旧模型，再往后的回复是新模型
- 思考强度按 token 数换算：关闭 0、最低 1999、低 7999、中 19999、高 49999、超高 50000，主机的回答带换算后的 `level`；审批方式是 `default` / `acceptEdits` / `plan` / `bypassPermissions` / `dontAsk`
- 主机的拒绝：没有的模型是 `MODEL_UNAVAILABLE`（回合中）或 `CONFIG_INVALID`（开头的 `options`），不认识的审批方式是 `CONFIG_INVALID`，另一轮还在跑是 `SESSION_BUSY`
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
adapter.mjs                     # ZCode JSON-RPC ↔ ACP 翻译 + session/list 工作区目录 + 会话设置（模式 / 模型 / 思考档位）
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

起始页 `+ → ZCode → ZCode 插件（ACP）`，填 `ws://<电脑 IP>:8790/zcode`。局域网：`AGENT_SHELL_BRIDGE_HOST=0.0.0.0`。

协议映射：

- ACP `initialize` / `session/new` / `session/prompt` / `session/cancel` → ZCode `session/create` / `session/send` / `session/stop`
- `session/event` 的 `model.streaming`（text / reasoning / tool_call）、`tool.updated`、`turn.completed` / `turn.failed`、`session.updated` → ACP `agent_message_chunk` / `agent_thought_chunk` / `tool_call(_update)` / `usage_update` / prompt stop reason
- `interaction/requestPermission` → ACP `session/request_permission`；plan approval / AskUserQuestion 也映射到权限卡
- `session/requestRuntimePreferences`、`interaction/requestOfficialMcpAuthHeaders`、`session/readReplyLanguage` 由 bridge 自动应答，不需要用户操作
- 一个 bridge 进程内按 workspace 复用 `zcode app-server`（默认最多 2 个）；`?cwd=` 选择 workspace，`?session=` 恢复任务
- ZCode 4.2：CLI 找不到内置 provider 配置时会直接退出，适配器在这种情况下用 `ZCODE_BUILTIN_PROVIDER_CONFIG_FILE` 把 `<app>/Contents/Resources/config/provider/zcode-builtin.json` 交给它
- 会话设置（需要更新后的 ZCode 插件）：`session/new` 的回答里带 `modes`（ZCode 自己的四个：build / guarded / plan / yolo，名字和说明照它的）、`models`（`providerId/modelId`，说明是服务商名）和 `configOptions` 里的 `thinking`。ACP `session/set_mode` / `session/set_model` / `session/set_config_option`（`thinking`）分别转成 ZCode 的 `session/setMode` / `session/setModel`（带上该模型有的思考档位）/ `session/setThoughtLevel`；只有名单上的值会到达主机，主机的拒绝原样回给客户端。计划不是停得住的模式：主机另外把它打开、只在事件里说，适配器显示「计划」直到主机关掉它。详见 `../plugins/zcode/README.md`

注意：新会话沿用 ZCode 该 workspace 上一次使用的模型。当前 `agent_shell_mvp` workspace 默认是 `LongCat-2.5`，额度已用尽时会返回 `ZCode error: Usage limit reached`；在这个任务的「模型与设置」里换一个模型即可（新版插件），或在 ZCode 桌面端切到可用模型后新开会话。在 Agent Shell 里换模型和思考档位不改 ZCode 自己的上一次使用值，换模式会（ZCode 把它按项目记在自己那里）。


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

起始页 `+ → 本机 Agent` 选择检测到的 Agent，生成的仍然是一个标准 ACP 小应用。远程的用 `+ → 远程 Agent`。

## 移动端适配

- iOS：`NSCameraUsageDescription`、`NSLocalNetworkUsageDescription`、`NSAllowsLocalNetworking`
- Android：`CAMERA` 权限、`usesCleartextTraffic=true`（本地 tether 代理）、`minSdk 24`
- 起始页右上角 `+` 打开统一连接面板（没有 FAB / 快捷入口）；WebView 页和 ACP 输入区都做了 SafeArea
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
- Web 小应用页顶栏已统一为双行标题 + 域名 + 加载进度，和起始页、工作台同一套视觉。
- Tether 代理流是明文 HTTP，dsh web 暂不能开 TLS。
- Tether 审批只做 App 内提示；真正的批准仍在 dsh 自己的 Web UI 里完成。
- Live Activity 目前只覆盖 ACP 权限请求；Web / Tether 的审批仍走 App 内提示。
- Linux 使用 `flutter_inappwebview_linux`（WPE WebKit，beta）；`webview_cef` 作为备选，尚未接入。
- 身份密钥保存在应用支持目录的 `tether_identity.key`，首次连接自动生成。
