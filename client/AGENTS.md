# AGENTS.md

Agent Shell 客户端（Flutter）：把各个编码 Agent 的任务放进一个工作台。起始页（`lib/pages/home_page.dart`）列出最近的任务和各 Agent 的小应用；工作台（`lib/workbench/`）里每个任务是一个标签页，桌面上像 IDE 一样排开，手机上收进输入框上方的上拉面板。Agent 的接入最终都是一条 `MiniApp` 数据（Web / ACP / Tether），客户端不内置模型、不实现 Agent 逻辑。

## Setup commands

- 安装依赖：`flutter pub get`
- 启动开发：`flutter run -d macos`（iOS 用 `flutter run -d ios`）
- 演示数据的工作台：`flutter run -d macos --dart-define=DEMO_WORKBENCH=true`（主题、语言、窗口、各面板由 `DEMO_*` 环境变量决定，见 `lib/workbench/demo/demo_workbench.dart`）
- 构建 macOS：`flutter build macos --debug`
- 构建 iOS 模拟器：`flutter build ios --simulator --debug`
- 测试：`flutter test`
- 静态分析：`flutter analyze`（0 error / 0 warning）
- 格式化：`dart format lib test tool`

环境：Flutter 3.50 stable / Dart SDK `^3.14.0`；桥接插件需要 Node（dsh ACP 要求 Node >= 24）。不跑 Android，不做 Linux。

## Project layout

- `lib/main.dart` — 入口；`INITIAL_*` 调试入口直接打开工作台里的一个任务
- `lib/models/` — `MiniApp` 等数据模型（`kind = web | acp`，各自 transport）、`WorkspaceSelection`
- `lib/services/` — 存储、安全存储、桥接凭证、ACP / Step 会话、工作区目录（`agent_workspaces.dart`）、工作区文件（`workspace_files.dart`）、模型端点（`agent_models.dart`，取桥接的 `GET /models`）、按 Agent 记住的设置（`agent_settings_store.dart`）、Tether、图标解析、Live Activity 通道、扫码 payload、传输安全
- `lib/pages/` — 起始页、连接面板与各添加对话框、Web 页、扫码页、工作区选择
- `lib/workbench/` — 工作台
  - `workbench_page.dart` / `workbench_controller.dart` / `workbench_actions.dart` — 页面、标签页与并排、对一个任务的统一操作
  - `task_registry.dart` / `task_controller.dart` — 打开的任务、会话容量与让出、单个任务的事件处理与对话记录
  - `layout_store.dart` — 桌面布局的持久化（`workbench_layout_v1`）
  - `shell/` — `wide_workbench_shell.dart`（桌面与 iPad 横屏）、`compact_workbench_shell.dart`（手机与 iPad 竖屏）、`task_view.dart`（任务的对话视图和各对话共用的资源：高亮、没发出去的草稿、阅读位置 `TranscriptPlace`）
  - `chrome/` — 活动栏、侧栏、标签条、状态栏、分隔条、命令面板与全部命令（`commands.dart`）、macOS 菜单栏（`menu_bar.dart`）、标签状态
  - `panes/` — 辅助栏、底部面板和手机面板共用的面板：计划、用量、子代理、模型与设置、输出、文件改动、文件树
  - `views/` — 对话、消息卡、输入框、模型与设置（`task_settings_view.dart`）、文件改动、文件、代码高亮
  - `demo/demo_workbench.dart` — `DEMO_WORKBENCH`：固定数据的演示工作台，用来截图与看布局
- `lib/widgets/` — 工作台之外的通用组件：连接面板、diff 与前后对照、文件树、终端视图、计划浮层、子代理状态列与详情
- `lib/ui/` — 主题、背景、通用组件、自适应布局与输入、触觉
- `lib/a2ui/` — 自定义 A2UI catalog（`Diff` / `Terminal` / `FileTree`）
- `lib/l10n/` — 中 / 英 / 繁三语文案与语言切换
- `test/` — widget / unit 测试（56 个文件）；`test/support/` 是替身会话和工作台测试的夹具
- `tool/` — Dart 辅助脚本（ACP WebSocket 桥、探针、mock ACP server、图标生成）；`tool/demo_shots/` 是截图工具
- `../plugins/` — 同一仓库里的插件集，每个 agent 一个包（`stepcode/` `zcode/` `mcode/` `dsh/` `claude/` `codex/`），用各自插件格式；`core/` 是共享底层（WS 帧、HTTP、host pool、ACP stdio host、目录结构、工作区文件、hub/link 注册协议）；单端口 8790，按 path 区分 `/step`、`/zcode`、`/mcode`、`/dsh`、`/claude`、`/codex`
- `ios/` `macos/` `android/` `linux/` — 平台工程；`ios/AgentShellLiveActivity/` 是灵动岛 Widget Extension

## Code style

- Lint：`analysis_options.yaml` 引入 `package:flutter_lints/flutter.yaml`；`build/`、各平台目录已被 analyzer 排除
- 改动后跑 `dart format` 与 `flutter analyze`；不要为了让分析通过而新增 `// ignore:`
- **不要运行 `dart fix --apply`**：它会把 `import 'package:flutter/material.dart'` 改成 `material_ui`，控件从此脱离应用的 `MaterialApp`
- `flutter analyze` 允许的 info 只有两类：`deprecated_member_use`（`package:flutter/material.dart` 的弃用提示，每个引入它的文件一条）和 `tool/` 里的 `avoid_print`；出现别的 info 要修掉
- UI 统一走 `lib/ui/` 的主题与通用组件，不在页面里散写颜色/圆角；工作台的面板之间用 `hairlineColor` 画细线，对话区用 `editorColor` 作底
- 触觉统一走 `lib/ui/haptics.dart`；宽屏分栏判据只用 `useWorkspaceSplit()`（`lib/ui/adaptive_layout.dart`），其余断点也在这个文件里：`auxiliaryBarMinWidth`（1180）、`sideBySideMinWidth`（1440）、`sideBySideAuxMinWidth`（1540）、`conversationMinWidth`（480）
- 新增文案必须同时补齐三语（`lib/l10n/app_strings.dart`），一致性由测试守住；Agent 页面内不出现「ACP」「启动会话协议」这类说法（只说「会话」「正在连接」），不用「壳」，Agent 一律全名（`StepCode`，不是 `step`）
- Agent 输出不可信：聊天里的图片和图标只经 `RemoteFetch` 下载，不直接用 Agent 给的地址连网

## 工作台的关键约定

- **标签页**：`WorkbenchTab` 只有两种——`TaskEntry`（一个任务）和 `TaskTab`（`DiffTab` 或 `FileTab`，属于某个任务）。同一个文件改动和同一个文件是两个标签页，按「类型 + 任务 + 路径」去重
- **「在前」与「所在」**：`activeTab` 是前面那一栏，`currentTab(size)` 是用户所在的那一栏（并排时可能是旁边那一栏）；底部面板、状态栏、命令面板和快捷键都跟「所在」，不跟「在前」
- **会话容量**：每个 Agent 的在线会话数取 `/workspaces` 回答的 `maxHosts`（默认 2）。超出时 `TaskRegistry.makeRoomFor` 让最久没碰的空闲任务让出会话：先让不在视线里的，再让视线里的；执行中（`busy`）或等待审批的从不让出；让出后再被点到会自动恢复
- **视图由控制器驱动**：`shell/` 只读控制器的状态，不自己存业务状态；只挂载看得见的任务的对话视图，各任务的阅读位置（`TranscriptPlace`）按任务保存
- **工作区文件是只读的**：`WorkspaceFilesStore` 按文件夹缓存目录与文本，经插件的 `GET /files`、`GET /file` 取数；插件的每种拒绝在 `WorkspaceFilesProblem` 里各有一项和一句三语文案。插件端跳过 `.git` 与凭证类文件，客户端不要再做一套自己的过滤
- **模型的设置**：`AgentSession.settings` 是 Agent 对设置的完整回答（`AcpSettings`），每次整份替换；`setSetting(id, value)` 是唯一的改法，失败抛 `AcpException`，由 `TaskController` 写成对话里的一条提示。固定的 id 是 `model` / `thinking` / `permission` / `mode`，其余用 Agent 自己的选项 id；`AcpSettingIds.wellKnown` 的顺序就是面板的顺序。端点不在会话里：它来自桥接的 `GET /models?agent=`，只经 `AgentModelClient` 取和缓存，回答里永远没有密钥
- **面板只列 Agent 公布的**：StepCode 的思考强度和审批方式是客户端替它定义的；其余 Agent 给什么列什么（`models`、`modes`、`configOptions`），同一个设置 Agent 讲了两遍（Claude Code 的模式）只列一遍。没有设置的 Agent，输入框芯片、状态栏模型、命令和菜单项都不出现。模型 id 里服务商是一串 UUID 时（ZCode 给自己加的服务商就是这样），模型行不显示它，改显示 Agent 给的说明；模型行右侧那一列最多占行宽的四成，`ListTile` 的 trailing 撑满整行会布局报错。`thinking` 的取值由 app 命名，ZCode 的 `enabled` / `disabled` / `max` 也在内
- **快捷键**只定义在 `chrome/commands.dart`（`commandKey` 在 Apple 平台是 ⌘、其余是 Ctrl）；菜单栏（`menu_bar.dart`）和命令面板都从同一份命令列表生成，新增命令不要在别处再绑一次键

## Testing instructions

- 全量：`flutter test`（当前基线 402/402 通过）；单个文件：`flutter test test/workbench_files_test.dart`
- 工作台测试用 `test/support/workbench_harness.dart`：`prepareWorkbenchTest()` / `endWorkbenchTest()` 放进 `setUp` / `tearDown`；`WorkbenchPage.debugSessionFactory` 给每个任务一个 `FakeAgentSession`（`test/support/fake_agent_session.dart`），用它的 `emit` 推事件；`openWorkbench(tester, app: stepApp(), size: …)` 以给定的窗口大小打开
- 给任务一个工作区用 `WorkbenchPage.debugSeed`（`endWorkbenchTest()` 不会重置它，测试自己要在 `tearDown` 里置回 null）；工作区文件用 `WorkspaceFilesClient.debugList` / `debugRead`；桥接的目录回答用 `AgentWorkspaceClient.debugFetch`
- 替身的回答要和真实主机一个形状：StepCode 的 `test/support/fake_step_socket.dart` 回 `runtime.supported_models` 时回裸数组、对不带提示词的 `query.start` 回开头消息和结果（可用 `holdAnnouncement` 留给测试自己答）；改了协议上读什么，先用私有桥接对真实主机跑一遍，替身是自己写的话，写错的地方测试也测不出来
- 截图工具里 `ChoiceChip` 内的中文会画成方框，是测试字体的关系，不是界面的毛病；要中文的公开截图用真机或模拟器的 demo 构建
- 测试默认平台是 Android：快捷键断言用 Ctrl，不是 ⌘；`Splitter.thicknessOf` 在测试里是触控的 20pt，不是桌面的 6pt
- `MaterialApp` 会给主题切换做动画：读亮度之前先 `pumpAndSettle()`
- 主题一变控件会重建：断言用 `find.byType` / `find.text` 之后再取 `tester.element(...)`，不要留着早先的 `Element`
- 新行为要加测试，命名沿用 `test/<主题>_test.dart`；工作台的测试按「桌面上怎样、手机上怎样」各写一条，窗口大小写成 `Size(1440, 900)`、`Size(390, 844)` 这样的常量
- 提交前要求 `flutter analyze` 0 error / 0 warning 且 `flutter test` 全绿；UI 改动另跑 `flutter build macos --debug` 与 `flutter build ios --simulator --debug`
- 截图：`flutter test tool/demo_shots/demo_shots_test.dart` 把固定数据的各个场景画到 `/tmp/agent-shell-shots/tests/`（它不断言任何东西，也不在 `flutter test` 的范围内）；要看真实渲染时另建带 `DEMO_WORKBENCH=true` 的 macOS / iOS 构建

## 桥接与联调

- 插件在 `../plugins/`；开发时一个进程挂全部 agent：`node ../plugins/scripts/hub.mjs`（单端口 `127.0.0.1:8790`，按 path 区分各 agent；局域网设 `AGENT_SHELL_BRIDGE_HOST=0.0.0.0`）
- 联调不要占用别人正在用的 8790：用私有端口和临时状态目录（`AGENT_SHELL_BRIDGE_PORT=8799 AGENT_SHELL_BRIDGE_STATE_DIR=<临时目录>`）
- 改了 `core/` 或某个适配器后要重新生成随仓库提交的副本：`node ../plugins/scripts/pack.mjs` → `dist/<包>/`，`node ../plugins/scripts/sync_marketplace.mjs` → `marketplace/plugins/`
- dsh 插件：`node ../plugins/dsh/install.mjs --profile acp`（需要可用的 pnpm；pnpm 不可用时加 `--manual`，只做符号链接 + 写 `dsh.profile.bundles`）
- 桥接端点：`GET /health`、`GET /workspaces?agent=<id>`、`GET /models?agent=<id>`（只有端点，没有密钥）、`GET /files?agent=&cwd=&path=`、`GET /file?agent=&cwd=&path=`；会话用 `WS /<agent>?cwd=<绝对路径>&session=<id>` 选择工作区 / 任务；都要带 bridge token
- 远程 ACP 桥（独立 Dart 工具）：`dart run tool/acp_ws_bridge.dart --dsh`（默认绑 `127.0.0.1:8788/acp`；局域网用 `--host 0.0.0.0 --port 8788`）
- 探针：`dart run tool/acp_ws_probe.dart ws://127.0.0.1:8788/acp`（另有 `tool/acp_probe.dart`、`tool/tether_probe.dart`、`tool/iroh_smoke.dart`）
- mock ACP：`dart run tool/mock_acp_server.dart`，再用 `flutter run -d macos --dart-define=INITIAL_ACP=ws://127.0.0.1:8787/acp`
- 插件是纯 Node ESM：StepCode / ZCode / MiniMax Code / Claude Code / Codex 由各自插件的 MCP connector 加载，dsh 由 cordis 插件在 dsh 进程内加载；改完要重新打包并装回各 Agent，再重启对应客户端
- ZCode 4.2 的 CLI 没有 ACP 入口，zcode 插件仍走 `zcode app-server` 翻译；4.2 挪动了内置 provider 配置，适配器会在 CLI 自己找不到时用 `ZCODE_BUILTIN_PROVIDER_CONFIG_FILE` 注入（见 `../plugins/zcode/README.md`）
- ZCode 的会话设置：app-server 每次回答会话都带 `settings`（模式、registry 里的模型、当前模型的思考档位），适配器把它翻成 ACP 的 `modes` / `models` / `configOptions`（思考档位用 `thinking` 这个 id），`session/set_mode` / `set_model` / `set_config_option` 转成它自己的 `session/setMode` / `setModel`（必须带该模型有的思考档位，否则被拒）/ `setThoughtLevel`，都带 `persistAsWorkspaceLastUsed: false`。计划不是一种模式而是模式旁的开关：主机保持原模式，只在 `session.updated` 事件（`payload.planEnabled`）里说，适配器自己记，恢复任务时从 `session/events` 的末尾读
- 对真实 ZCode 探测会留下东西：`session/setMode` 让 ZCode 给那个工作区在 `~/.zcode/cli/db/db.sqlite` 的 `local_setting`（`scope=project`、`namespace=permission`、`key=mode`）记一行，收尾时按临时工作区的 `scope_id` 删掉；不发提示词的会话不会被持久化
- 桥接只给目录里有的工作区起 Agent（`?cwd=` 不在目录里时直接断开，close 1013）；开发时用 `AGENT_SHELL_ALLOW_ANY_CWD=1` 放开。dsh 适配器找 `dsh` 时先看自己进程的 Node 目录旁边，用哪版 Node 起桥接就决定了它用哪个 `dsh`
- 桥接 spawn 各 agent 时会把自己进程的 Node 目录前置到 `PATH`：agent CLI 多是 `#!/usr/bin/env node` 垫片，GUI 启动的宿主 PATH 里常是旧 Node，dsh 会在旧 Node 上静默退出

## 平台注意事项

- iOS 最低版本 16.1（Podfile、Runner、RunnerTests、Extension 需保持一致）
- `iroh_flutter` 链接需要在 Podfile 的 `iroh_flutter` target 补 `-lresolv`（`netdev` 用到 `res_9_ninit`）
- macOS entitlements 已关闭 App Sandbox 并开启 network client/server；正式分发前必须重新评估沙箱策略
- macOS 的应用显示名是「Agent Shell」（`CFBundleDisplayName`），产物名仍是 `agent_shell_mvp`，bundle id 仍是 `com.example.agentShellMvp`
- Live Activity 走 `agent_shell/live_activity` 通道，Dart 侧 `lib/services/live_activity_service.dart` ↔ `ios/Runner/LiveActivityPlugin.swift`；macOS 有一个空的通道实现，调用不会抛 `MissingPluginException`。灵动岛与 Live Activity 显示的是所有任务合计的待审批数

## Security

- 桥接（`tool/acp_ws_bridge.dart`、`../plugins`）带 token / Origin / Host 校验，TLS 可选；默认只绑 loopback，绑 `0.0.0.0` 前先配置 token
- bridge token 只放系统安全存储（`services/secure_store.dart`：iOS Keychain、macOS 应用支持目录下的 `0600` 文件、测试用内存实现），以 `Authorization: Bearer` 发送；不要写进 URL、SharedPreferences 或日志
- 不要提交密钥或配对串；`.gitignore` 已忽略 `build/`、`.dart_tool/`、`*.iml`、`.idea/`
- Tether 配对成功后只保存 endpoint，丢弃 6 位配对码
- 文件浏览器只读，不要给它加写入、保存或执行；能读什么由插件端决定（见 `../plugins/README.md` 的「工作区文件只读」）

## PR & commit conventions

- 仓库根目录在上一级（`agent-shell/`），默认分支 `main`；分支从 `main` 切出，提交信息用 conventional commits（`feat:` / `fix:` / `docs:` / `refactor:`），一行说清「做了什么」
- 一次改动只做一件事，全绿后再提交；是否推送由维护者决定
- 平台工程改动（Podfile、entitlements、Extension 版本号）请在 PR 描述里写明影响到的构建目标
