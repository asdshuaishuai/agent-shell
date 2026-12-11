# Agent Shell

一个入口，连接所有 Agent。

Agent Shell 是一个 Flutter 客户端 + 一组 Agent 插件：它不内置模型、不实现 Agent 逻辑，只负责发现并保存 Agent 入口、建立传输、把对话/工具/文件改动/计划/子代理渲染成一个统一的小应用体验。

当前支持 **ZCode、StepCode、MiniMax Code、DeepSeek Harness、Claude Code、Codex**，以及任意 Web / 远程 ACP 入口。

> 当前许可证为 **AGPL-3.0-only**（OSI 认可）：允许商业使用，但网络服务/衍生作品必须按 AGPL 开放源码；闭源商业使用需要单独授权。
>
> 在线主页：[asdshuaishuai.github.io/agent-shell](https://asdshuaishuai.github.io/agent-shell/) · 项目声明：[NOTICE.md](NOTICE.md) · 第三方许可证：[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)

## 截图

### 桌面：三栏工作区

左侧任务/工作区，中间 Agent 流，右侧文件改动/操作日志/子代理。

![Agent Shell macOS](docs/screenshots/subagents-macos.png)

### 手机：Agent 对话

| MiniMax Code | StepCode | DeepSeek Harness |
| --- | --- | --- |
| ![MiniMax Code iOS](docs/screenshots/mcode-ios-chat.png) | ![StepCode iOS](docs/screenshots/stepcode-ios-chat.png) | ![DeepSeek Harness iOS](docs/screenshots/dsh-ios-chat.png) |

### 用量与剩余

上下文窗口的剩余量直接显示在标题栏；点开后是本会话累计的输入/输出/缓存/思考 Token。数据来自各 Agent 的实时 usage 事件。

![Usage](docs/screenshots/usage-sheet.png)

### 子代理

宽屏在右侧操作日志展开；竖屏是 chat 右侧的浮动状态列，点开后从右侧拉出二级窗口。

| 宽屏 | 竖屏浮动列 | 竖屏详情 |
| --- | --- | --- |
| ![Subagents macOS](docs/screenshots/subagents-macos.png) | ![Subagents rail](docs/screenshots/subagents-ios-rail.png) | ![Subagents detail](docs/screenshots/subagents-ios-detail.png) |

更多历史截图在 [docs/screenshots/history](docs/screenshots/history)。

## 功能

- **统一 Agent 入口**：ZCode / StepCode / MiniMax Code / DeepSeek Harness / Claude Code / Codex 使用各自原生图标，另有 Web URL、远程 ACP、本机 ACP。
- **本机直连**：macOS 上 dsh / mcode / Claude / Codex 的 loopback 目标优先走本地 stdio，不经过桥接；LAN / 远程才走插件桥接。
- **一个端口，一个 path 一个 Agent**：插件共享 `8790`，通过 `/zcode`、`/step`、`/mcode`、`/dsh`、`/claude`、`/codex` 区分。
- **多工作区 / 任务恢复**：工作区目录来自各 Agent 自己的 session 存储；支持新建任务、恢复历史任务、回放对话。
- **三栏宽屏**：264pt 任务侧栏（窄屏自动收成 64pt 图标栏）+ Agent 流 + 工作区面板。
- **计划浮层**：计划固定在 chat 右上角，不占工作区 tab；手机和宽屏一致。
- **文件改动与前后对照**：行级 diff，或“修改前 / 修改后”双栏全文。
- **用量面板**：标题栏显示上下文剩余；点开查看已用/上限、百分比和本会话输入/输出/缓存/思考 Token。
- **操作日志 / 子代理**：工具调用与子代理状态；子代理支持 prompt、结果、类型、模型展开。
- **传输安全**：bridge token、Origin/Host 校验、可选 TLS、ACP 方法白名单、`mcpServers` 剥离、工作区只允许目录里列出的目录、帧/队列上限、日志脱敏。
- **Agent 输出不可信**：聊天里的 Markdown 图片、小应用图标统一经 `RemoteFetch` 下载：自行解析并校验地址（拒绝回环 / 内网 / 链路本地，含 `127.1`、`2130706433` 等旧式写法），连的就是校验过的那个地址，逐跳复核重定向，单张 8 MiB、最多 4 个并发。
- **三语 UI**：English / 简体中文 / 繁體中文，适配 320pt 与 2x 字号。
- **开源许可可见**：首页底部「开源许可」打开 Flutter `LicenseRegistry`，汇总 App 内所有 Dart/Flutter 包；完整第三方文本见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 与 [legal/](legal/)。

## 项目结构

```text
agent-shell/
├── client/           Flutter 客户端（iOS / macOS，当前以 iOS 为主）
├── plugins/          每个 Agent 一个原生插件包 + 共享 hub core
├── docs/screenshots/ README 与版本记录使用的截图
├── legal/            第三方许可证原文（Flutter/CocoaPods/Rust）
├── LICENSE           AGPL-3.0-only
├── NOTICE.md         项目定位、商标与许可证声明
├── THIRD_PARTY_NOTICES.md  第三方软件清单与许可证
└── README.md
```

插件细节、安装方式和各 Agent 的环境变量见 [plugins/README.md](plugins/README.md)；客户端实现细节见 [client/README.md](client/README.md)。

## 快速开始

### 客户端

```sh
cd client
flutter pub get
flutter run -d macos
```

iOS 用 Xcode 打开 `client/ios/Runner.xcworkspace`。当前不做 Android / Linux 的实测支持。

### 插件

各 Agent 的插件格式不同，按 [plugins/README.md](plugins/README.md) 安装。核心思路：

```text
Agent 宿主（ZCode / StepCode / MiniMax Code / dsh / Claude / Codex）
        │  加载各自原生插件
        ▼
Agent Shell Bridge（默认 127.0.0.1:8790）
        │  WS /step /zcode /mcode /dsh /claude /codex
        ▼
Agent Shell 客户端（macOS / iOS）
```

- **ZCode**：`.claude-plugin` + `.mcp.json` + marketplace
- **StepCode**：`step.plugin.json` + MCP connector（cordis/Step 插件）
- **MiniMax Code**：`.minimax-plugin` + `agent-shell.mcp.json`
- **DeepSeek Harness**：dsh cordis 插件（`dsh.bundle.patch` + `cordis.patch.yml`）
- **Claude Code / Codex**：Agent Plugins / Claude plugin + ACP stdio 适配器

> StepCode 的 `step.plugin.json` 里包含一个 MCP server 绝对路径占位符 `/ABSOLUTE/PATH/TO/agent-shell/plugins/stepcode/mcp-server.mjs`，安装到本机后需要替换成实际路径。

## 设计边界

Agent Shell 只做三件事：**发现并保存 Agent 入口**、**建立 transport**、**把 Agent 的状态渲染好**。

- 不内置模型，不代理模型请求，不保存 API key
- 不实现 Agent 的规划/工具循环/上下文管理
- 不 reimplement dsh：Tether 只实现 `dsh-tether/0` 的客户端一侧
- 远程访问（Cloudflare Tunnel / Tailscale / frp / DDNS）仍是方案文档，未内置代理服务

## 已验证

- Flutter：`flutter test` 105/105，`flutter analyze` 0 error / 0 warning（剩余为 `material_ui` 迁移等 info）
- 插件：`node --test plugins/test` 73/73，不依赖已安装的 Agent CLI；含一条从 HTTP / WebSocket 入口到子进程的端到端用例
- 真实对话：MiniMax Code、StepCode、DeepSeek Harness 均完成 macOS + iOS 模拟器收发
- 插件拓扑：step / zcode / mcode / dsh / claude / codex 的 hub / link 两种注册方式
- 安全：bridge token、Bun/Node Origin 校验（含 `[::1]` 等 IPv6 回环写法）、TLS 配置失败拒绝启动、ACP 方法白名单与参数剥离、被拒绝的方法直接回给客户端、目录里没有的工作区不启动进程、子进程不继承 bridge token、debug 日志集中脱敏

## 已知限制

- bridge token 仍保存在客户端本地偏好设置中，后续应迁移到 Keychain/Keystore 并用 `Authorization` / WS 子协议传递
- 桥接绑定 loopback 时默认不要求 token（同机零配置）。这意味着同一台机器上的其他系统用户也能直接驱动 Agent；多人共用的机器请设 `AGENT_SHELL_REQUIRE_TOKEN=1`（客户端与各插件都会自动读取本机 token）。默认值是否改为强制，留待 v0.2 决定
- 首页文案仍把「ACP」当作一种接入方式的名称（「连接 ACP」「远程 / 本机 ACP」）；Agent 页面内已不出现该词
- WebView 仍允许跨 http(s) 导航，`lastUrl` 的页面 JavaScript 持久化需要 origin 白名单
- StepCode 的 host 按「工作区 + 任务」区分，不同任务各自一个进程；同一任务的第二个客户端会被拒绝（1013），不会并发恢复同一会话
- 用量面板当前同步 Agent 上报的上下文/会话 Token；账号套餐额度（Token Plan / 5h / weekly）需要各 vendor 的第一方 quota API，尚未统一接入
- 大 JSON / 工具输出仍可能在渲染时格式化；聊天记录有数量上限，但没有完整字节级配额
- Android / Linux 未做本轮实测

## License

Copyright (c) 2026 kelthas.

Licensed under the **GNU Affero General Public License v3.0 only（AGPL-3.0-only）**, an OSI-approved license.

- 商业使用是允许的，但必须遵守 AGPL 的强 copyleft：修改、衍生以及通过网络提供服务的版本都要开放对应源码。
- 需要闭源商业分发或闭源 SaaS 的，需要单独联系版权所有者取得商业授权。
- OSI 的开源定义不允许“禁止商业使用”，因此 AGPL-3.0 是 OSI 认可范围内对商业闭源最不友好的选择；更严格的“禁止商用”许可证（PolyForm/BSL/Elastic）不再属于 OSI 认可的开源许可证。
- 完整条款见 [LICENSE](LICENSE)，项目与商标声明见 [NOTICE.md](NOTICE.md)。
- 第三方软件（Flutter、Dart 包、CocoaPods、iroh Rust core）的许可证与 NOTICE 见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)，原文在 [legal/](legal/)；发布二进制时必须随包附带这些文件。
