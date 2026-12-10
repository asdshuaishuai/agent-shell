# AGENTS.md

Agent Shell MVP — 一个通用的 Agent 小应用容器（Flutter）：把 Web Agent、ACP Agent、Tether 远程接入统一收敛成一条 `MiniApp` 数据，首页只展示已持久化的小应用。

## Setup commands

- 安装依赖：`flutter pub get`
- 启动开发：`flutter run -d macos`（iOS 用 `flutter run -d ios`）
- 构建 macOS：`flutter build macos --debug`
- 构建 iOS 模拟器：`flutter build ios --simulator --debug`
- 测试：`flutter test`
- 静态分析：`flutter analyze`（目标：0 error）
- 格式化：`dart format lib test tool`

环境：Flutter 3.50 stable / Dart SDK `^3.14.0`；桥接插件需要 Node（dsh ACP 要求 Node >= 24）。

## Project layout

- `lib/main.dart` — 入口
- `lib/models/` — `MiniApp` 等数据模型（`kind = web | acp`，各自 transport）
- `lib/services/` — 存储、ACP/Step 会话、Tether、图标解析、Live Activity 通道、扫码 payload
- `lib/pages/` — 首页、添加面板、ACP 页、Web 页、扫码页、工作区选择
- `lib/widgets/` — 工作区面板、diff、文件树、终端视图
- `lib/ui/` — 主题、背景、通用组件、自适应布局与输入、触觉
- `lib/a2ui/` — 自定义 A2UI catalog（`Diff` / `Terminal` / `FileTree`）
- `lib/l10n/` — 中 / 英 / 繁三语文案与语言切换
- `test/` — widget / unit 测试（15 个文件）
- `tool/` — Dart 辅助脚本（ACP WebSocket 桥、探针、mock ACP server、图标生成）
- `../plugins/` — 与本仓库平级的插件仓库（不在本仓库内）：Agent Shell 对各 agent 的适配插件，每个 agent 一个包（`stepcode/` `zcode/` `mcode/` `dsh/`），用各自插件格式；`core/` 是共享底层（WS 帧、HTTP、host pool、ACP stdio host、目录结构、hub/link 注册协议）；单端口 8790，按 path 区分 `/step`、`/zcode`、`/mcode`、`/dsh`
- `ios/` `macos/` `android/` `linux/` — 平台工程；`ios/AgentShellLiveActivity/` 是灵动岛 Widget Extension

## Code style

- Lint：`analysis_options.yaml` 引入 `package:flutter_lints/flutter.yaml`；`build/`、各平台目录已被 analyzer 排除
- 改动后跑 `dart format` 与 `flutter analyze`；不要为了让分析通过而新增 `// ignore:`
- UI 统一走 `lib/ui/` 的主题与通用组件，不在页面里散写颜色/圆角
- 触觉统一走 `lib/ui/haptics.dart`；宽屏分栏判据只用 `useWorkspaceSplit()`（`lib/ui/adaptive_layout.dart`）
- 新增文案必须同时补齐三语（`lib/l10n/app_strings.dart`），一致性由测试守住

## Testing instructions

- 全量：`flutter test`（当前基线 57/57 通过）
- 单个文件：`flutter test test/scan_payload_test.dart`
- 新行为要加测试，命名沿用 `test/<主题>_test.dart`；三语文案、扫码 payload、宽屏分栏、图标解析等都有既有覆盖可参考
- 提交前要求 `flutter analyze` 0 error 且 `flutter test` 全绿

## 桥接与联调

- 插件仓库：`../plugins/`；开发时一个进程挂全部 agent：`node ../plugins/scripts/hub.mjs`（单端口 `127.0.0.1:8790`，按 path 区分 `/step`、`/zcode`、`/mcode`、`/dsh`；局域网设 `AGENT_SHELL_BRIDGE_HOST=0.0.0.0`）
- 打包（把 `core/` 打进每个插件）：`node ../plugins/scripts/pack.mjs` → `dist/<包>/`
- dsh 插件：`node ../plugins/dsh/install.mjs --profile acp`（需要可用的 pnpm；pnpm 不可用时加 `--manual`，只做符号链接 + 写 `dsh.profile.bundles`）
- 桥接端点：`GET /health`、`GET /workspaces?agent=<id>`；工作区/任务用 `?cwd=<绝对路径>&session=<id>` 选择
- 远程 ACP 桥（独立 Dart 工具）：`dart run tool/acp_ws_bridge.dart --dsh`（默认绑 `127.0.0.1:8788/acp`；局域网用 `--host 0.0.0.0 --port 8788`）
- 探针：`dart run tool/acp_ws_probe.dart ws://127.0.0.1:8788/acp`
- mock ACP：`dart run tool/mock_acp_server.dart`，再用 `flutter run -d macos --dart-define=INITIAL_ACP=ws://127.0.0.1:8787/acp`
- 插件是纯 Node ESM：StepCode / ZCode / MiniMax Code 由各自插件的 MCP connector 加载，dsh 由 cordis 插件在 dsh 进程内加载；改完需重启对应客户端
- ZCode 4.2 的 CLI 没有 ACP 入口，zcode 插件仍走 `zcode app-server` 翻译；4.2 挪动了内置 provider 配置，适配器会在 CLI 自己找不到时用 `ZCODE_BUILTIN_PROVIDER_CONFIG_FILE` 注入（见插件仓库 `zcode/README.md`）
- 桥接 spawn 各 agent 时会把自己进程的 Node 目录前置到 `PATH`：agent CLI 多是 `#!/usr/bin/env node` 垫片，GUI 启动的宿主 PATH 里常是旧 Node，dsh 会在旧 Node 上静默退出

## 平台注意事项

- iOS 最低版本 16.1（Podfile、Runner、RunnerTests、Extension 需保持一致）
- `iroh_flutter` 链接需要在 Podfile 的 `iroh_flutter` target 补 `-lresolv`（`netdev` 用到 `res_9_ninit`）
- macOS entitlements 已关闭 App Sandbox 并开启 network client/server；正式分发前必须重新评估沙箱策略
- Live Activity 走 `agent_shell/live_activity` 通道，Dart 侧 `lib/services/live_activity_service.dart` ↔ `ios/Runner/LiveActivityPlugin.swift`

## Security

- 桥接（`tool/acp_ws_bridge.dart`、`../plugins`）带 token / Origin / Host 校验，TLS 可选；默认只绑 loopback，绑 `0.0.0.0` 前先配置 token
- 不要提交密钥或配对串；`.gitignore` 已忽略 `build/`、`.dart_tool/`、`*.iml`、`.idea/`
- Tether 配对成功后只保存 endpoint，丢弃 6 位配对码

## PR & commit conventions

- 当前目录尚未初始化 git（无 `.git`、无历史），因此没有既成约定
- 初始化后建议：默认分支 `main`，分支从 `main` 切出，提交信息用 conventional commits（`feat:` / `fix:` / `docs:` / `refactor:`）
- 平台工程改动（Podfile、entitlements、Extension 版本号）请在 PR 描述里写明影响到的构建目标
