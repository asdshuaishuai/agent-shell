# Agent Shell

一个入口，连接所有 Agent。

Agent Shell 是一个 Flutter 客户端 + 一组 Agent 插件：它不内置模型、不实现 Agent 逻辑，只负责发现并保存 Agent 入口、建立传输、把对话/工具/文件改动/计划/子代理渲染成一个统一的小应用体验。

当前支持 **ZCode、StepCode、MiniMax Code、DeepSeek Harness、Claude Code、Codex**，以及任意 Web / 远程 ACP 入口。

> 当前许可证为 **AGPL-3.0-only**（OSI 认可）：允许商业使用，但网络服务/衍生作品必须按 AGPL 开放源码；闭源商业使用需要单独授权。
>
> 在线主页：[asdshuaishuai.github.io/agent-shell](https://asdshuaishuai.github.io/agent-shell/) · 项目声明：[NOTICE.md](NOTICE.md) · 第三方许可证：[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)

## 截图

截图里的对话是演示数据（`DEMO_WORKBENCH`，见 [client/README.md](client/README.md)）；布局、面板和交互与真实会话一致。

### 起始页

打开 App 先回到没做完的事：最近的任务排在最前面，点一下就接着上次的会话；也可以在某个 Agent 的某个工作区里新建任务。

| macOS | 简体中文 · 暗色 | iPhone |
| --- | --- | --- |
| ![起始页](docs/screenshots/start-macos-light.png) | ![起始页 · 暗色](docs/screenshots/start-macos-dark-zh.png) | <img src="docs/screenshots/start-phone-light.png" width="260" alt="起始页 · iPhone"> |

### 桌面：一个工作台，所有 Agent 的任务

左边是活动栏（Agent 与工作区文件）和侧栏（按工作区分组的任务）；中间每个任务一个标签页；右边是计划、用量、子代理和当前任务的模型设置；下面是输出、文件改动和子代理；状态栏显示连接、待审批、上下文剩余和当前模型。各栏都能拖拽宽窄，并会被记住。

![Agent Shell macOS 工作台](docs/screenshots/desk-macos-light.png)

![Agent Shell macOS 工作台 · 暗色](docs/screenshots/desk-macos-dark-zh.png)

### 并排、文件与改动

窗口够宽时，把第二个任务、一处文件改动或一个文件放到旁边对照着看。工作区的文件在侧栏里就能浏览，开成只读的标签页，任务改过的文件带 `A` / `M` / `D` 标记。

| 两个任务并排 | 文件开成标签页 | 文件树 + 并排看文件（暗色） |
| --- | --- | --- |
| ![并排](docs/screenshots/desk-split-light.png) | ![文件标签页](docs/screenshots/desk-file-light.png) | ![并排看文件](docs/screenshots/desk-beside-dark.png) |

| 文件改动（统一 diff / 前后对照） | 用量（暗色） | 命令面板 ⌘K |
| --- | --- | --- |
| ![文件改动](docs/screenshots/desk-diff-light.png) | ![用量](docs/screenshots/desk-usage-dark.png) | ![命令面板](docs/screenshots/desk-palette-light.png) |

### 模型与设置

每个任务用的是哪个模型、请求发往哪个端点、按什么思考强度和审批方式跑，随时看得见，也随时能改。入口都在任务上：输入框下方的芯片、状态栏里的模型名、辅助栏里的按钮、「任务」菜单和 ⌘K，都通向同一个面板。宽窗口在右侧展开，窄窗口弹对话框，手机弹底部面板。空闲时改的随下一轮生效，进行中改的立刻到达主机，从它的下一次请求起生效；选过的按 Agent 记住，新任务连上后沿用。

![模型与设置](docs/screenshots/desk-settings-light.png)

| 窄窗口：对话框 | iPhone：底部面板 |
| --- | --- |
| ![模型与设置 · 对话框](docs/screenshots/desk-settings-dialog-light.png) | <img src="docs/screenshots/phone-settings-light.png" width="200" alt="模型与设置 · iPhone"> |

面板里列什么由 Agent 自己说了算：StepCode 是模型、思考强度和审批方式；ZCode 是模式（Ask before changes / Autonomous mode / Plan mode / Full access，名字和说明照 ZCode 自己的，是英文）、模型和思考档位；MiniMax Code 是模型、模式、审批方式、思考力度和上下文窗口；DeepSeek Harness 是登录账号或 API Key 两组模型和推理强度；Claude Code 是模型、力度、模式和 Ultracode；Codex 是「模型 × 推理档位」、权限模式、推理档位和快速模式。Agent 没有公布的，面板里就不出现。

### 手机与 iPad

手机上一次只看一个任务：任务栏管抽屉、切换任务、状态、停止和菜单；输入框上方的面板一拉就有改动、输出、子代理、计划和文件，停在收起 / 半 / 全三档上，键盘弹起时自己让开；改动和文件全屏打开，输入框始终在底部。iPad 横屏用桌面的工作台，竖屏用手机的这一套。

| 对话 | 面板（半） | 面板（全） |
| --- | --- | --- |
| <img src="docs/screenshots/phone-talk-light.png" width="200" alt="对话"> | <img src="docs/screenshots/phone-panel-half-light.png" width="200" alt="面板 · 半"> | <img src="docs/screenshots/phone-panel-full-light.png" width="200" alt="面板 · 全"> |

| 全屏改动 | 工作区文件 | 全屏文件 |
| --- | --- | --- |
| <img src="docs/screenshots/phone-diff-light.png" width="200" alt="全屏改动"> | <img src="docs/screenshots/phone-files-light.png" width="200" alt="工作区文件"> | <img src="docs/screenshots/phone-file-light.png" width="200" alt="全屏文件"> |

| 抽屉 | 计划（暗色 · 简体中文） | iPad 横屏 | iPad 竖屏 |
| --- | --- | --- | --- |
| <img src="docs/screenshots/phone-drawer-light.png" width="200" alt="抽屉"> | <img src="docs/screenshots/phone-panel-plan-dark-zh.png" width="200" alt="计划"> | <img src="docs/screenshots/tablet-landscape-light.png" width="320" alt="iPad 横屏"> | <img src="docs/screenshots/tablet-portrait-light.png" width="200" alt="iPad 竖屏"> |

改版前的界面截图在 [docs/screenshots/history](docs/screenshots/history)。

## 功能

- **统一 Agent 入口**：ZCode / StepCode / MiniMax Code / DeepSeek Harness / Claude Code / Codex 使用各自原生图标，另有 Web URL、远程 Agent、本机 Agent。
- **本机直连**：macOS 上 dsh / mcode / Claude / Codex 的 loopback 目标优先走本地 stdio，不经过桥接；LAN / 远程才走插件桥接。
- **一个端口，一个 path 一个 Agent**：插件共享 `8790`，通过 `/zcode`、`/step`、`/mcode`、`/dsh`、`/claude`、`/codex` 区分。
- **多工作区 / 任务恢复**：工作区目录来自各 Agent 自己的 session 存储；支持新建任务、恢复历史任务、回放对话。
- **起始页**：最近打开的任务按时间排在最前，点一下回到那次会话；也可以在某个 Agent 的某个工作区里直接新建任务。添加、重命名、左滑删除、语言和开源许可都还在这一页。
- **多任务工作台**：标签页是真会话，各自保存对话记录和阅读位置。每个 Agent 在线的会话数取自它自己报的上限（`maxHosts`，默认 2）：超出时让最久没碰的空闲任务让出会话，执行中和等待审批的从不让出；让出的任务标签变灰，点回去自动恢复。后台任务等审批时标签上有角标，带着运行中的任务离开会先确认。审批卡片的回答跟着界面语言；Agent 自己放弃的请求（StepCode 等一分钟）会写成已结束，不再挂着角标。
- **桌面布局（macOS / iPad 横屏）**：活动栏 48pt + 侧栏（默认 260pt）+ 标签页 + 辅助栏（计划 / 用量 / 子代理 + 模型设置按钮，默认 300pt，宽 1180 起）+ 底部面板（输出 / 文件改动 / 子代理，默认 220pt）+ 状态栏 24pt。宽窄随窗口让位，对话区不会被挤到 480pt 以下。
- **并排**：宽 1440 起可以用 ⌥⌘ \、标签条上的按钮，或按住 option 点一个标签，把第二个任务、一处改动或一个文件放到旁边；所在的那一栏决定底部面板、状态栏和快捷键对谁生效。不到 1540 时辅助栏让位给两栏对话。
- **工作区文件**：侧栏里的文件树（活动栏第一项，或 ⇧⌘E）只读浏览任务所在的工作区；文件按语言高亮，开成标签页，放在前面或旁边；任务改过的文件带 `A` / `M` / `D`，点标记直接看改动。
- **手机与 iPad 竖屏**：任务栏（抽屉 · 标题下拉切任务 · 状态 · 停止 · 菜单）；对话全屏；输入框上方的上拉面板（文件改动 / 输出 / 子代理 / 计划 / 文件，三档吸附，键盘弹起时收起）；改动和文件全屏打开，输入框仍在底部。
- **命令面板与快捷键**：⌘K 打开命令面板，按任务 / 显示 / 前往分组，列出全部命令；⌘T 新任务、⌘W 关闭、⌘B 侧栏、⌘J 底部面板、⌘\ 辅助栏、⇧⌘E 文件、⌥⌘→ / ⌥⌘← 切换标签、⌥⌘\ 并排、⌘1 起跳到标签（Windows / Linux 上是 Ctrl）。macOS 的菜单栏有应用 / 文件 / 编辑 / 显示 / 任务 / 前往 / 窗口菜单。
- **计划与子代理**：桌面上计划、用量、子代理在辅助栏，子代理的详情也能放到底部面板；手机上是浮动的计划胶囊和子代理状态列，点开进上拉面板。
- **文件改动与前后对照**：行级 diff，或“修改前 / 修改后”双栏全文；桌面上开成标签页，手机上全屏。
- **用量面板**：状态栏显示上下文剩余，点开查看已用/上限、百分比和本会话输入/输出/缓存/思考 Token（手机上在任务栏的「⋯」菜单里）。
- **模型与设置**：每个任务连上就知道自己用的是哪个模型、请求发往哪个端点（StepCode 的端点来自它自己的模型配置，经桥接的 `GET /models` 取到，只有地址，没有密钥）。模型、思考强度、审批方式能在任务运行中切换：空闲时改的随下一轮生效，进行中改的立刻到达主机，从它的下一次请求起生效；Agent 自己公布的其它选项一并列出。入口是输入框下方的芯片、状态栏里的模型名、「任务」菜单和 ⌘K；宽窗口在辅助栏展开，窄窗口弹对话框，手机弹底部面板。选择按 Agent 记住。
- **传输安全**：bridge token、Origin/Host 校验、可选 TLS、ACP 方法白名单、`mcpServers` 剥离、`/models` 只回端点不回密钥、工作区只允许目录里列出的目录、帧/队列上限、日志脱敏；文件接口只读，只在自己的工作区内，跳过 `.git` 与密钥类文件。
- **Agent 输出不可信**：聊天里的 Markdown 图片、小应用图标统一经 `RemoteFetch` 下载：自行解析并校验地址（拒绝回环 / 内网 / 链路本地，含 `127.1`、`2130706433` 等旧式写法），连的就是校验过的那个地址，逐跳复核重定向，单张 8 MiB、最多 4 个并发。
- **三语 UI**：English / 简体中文 / 繁體中文，适配 320pt 与 2x 字号。
- **开源许可可见**：起始页底部「开源许可」打开 Flutter `LicenseRegistry`，汇总 App 内所有 Dart/Flutter 包；完整第三方文本见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 与 [legal/](legal/)。

## 项目结构

```text
agent-shell/
├── client/           Flutter 客户端（macOS / iOS），工作台在 client/lib/workbench/
├── plugins/          每个 Agent 一个原生插件包 + 共享 hub core
├── docs/             GitHub Pages（index.html）与截图
├── scripts/          第三方许可证清单的生成脚本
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

- Flutter：`flutter test` 402/402，`flutter analyze` 0 error / 0 warning（剩余为 `material_ui` 迁移等 info）
- 插件：`node --test plugins/test` 111/111，不依赖已安装的 Agent CLI；含一条从 HTTP / WebSocket 入口到子进程的端到端用例、客户端中途离开（发了 close 帧、没发就断开、连上之后被杀）不占会话名额的用例、StepCode 适配器的 MCP 预检、ZCode 适配器对假 app-server 的模式 / 模型 / 思考档位，以及工作区文件接口的只读与越界用例
- 工作台：桌面 1440×900 / 1180×820 / 900×640、并排与文件 1600×1000、手机 390×844 / 320×568、iPad 横竖屏，都有 widget 测试（替身会话）与逐张过目的截图；macOS 上另用 demo 构建实拍了亮 / 暗、并排、文件、改动、用量与命令面板
- StepCode 启动：SDK host 要等配置里全部 MCP 服务器连上或超时才应答 `initialize`。本机停用 4 个启动不了的条目、给 13 个远程 / npx 条目设 `startup_timeout_sec = 10`、给 npx 条目限制 npm 等 registry 的时间后，经桥接实测新任务 2.5–3.3 秒、恢复任务 2.9 秒（改动前 30.5 秒）
- 真实对话：MiniMax Code、StepCode、DeepSeek Harness 均完成 macOS + iOS 模拟器收发
- 真实链路的审批：StepCode 经私有桥接（测试模型）实测——`write_file` 先发来询问，客户端回答「允许」后文件写入、回复送达；没人回答时主机 60 秒后放弃这次调用，卡片随之结束。桥接另实测：客户端被杀后立刻被记为已断开，会话名额可被下一个任务使用（Node 与 Bun 两种运行时）
- 模型与设置（真实主机）：客户端自己的 `StepSession` / `TaskController` 连真实的 StepCode（私有桥接 + 测试模型）——一连上就知道当前模型并列出 7 个可选模型，空闲时选的随下一轮发出，回合进行中改思考强度、审批方式和模型都被主机接受并显示，换一个任务后沿用上次的选择。换模型是真的换了：在 `step/step-3.7-flash` 上跑了一轮，主机开头的 `init` 和 StepCode 自己的会话记录都写着这个模型，回复由它给出；另一轮进行到一半切过去，主机接受，之后的那次回复由它答，切换时已经在生成的那一次仍由原模型完成。ZCode 经客户端自己的 `AcpSession` / `TaskController` 连真实的 app-server（私有桥接，不发提示词）——一连上就列出 26 个模型、四个模式和思考档位，逐个切换模式、换模型再换回、改思考档位都被接受并显示。MiniMax Code、DeepSeek Harness、Claude Code、Codex 各连真实的本机进程（不发提示词），读它们实际公布的选项并逐项重选当前值。这些实测改正了五处只有替身时看不出的偏差：StepCode 的模型列表是裸数组、任务在第一轮之前不知道自己的模型、DeepSeek Harness 显示的是换成登录模型之前的那个、Claude Code 的模式被列了两次、ZCode 的模型 id 里服务商是一串 UUID 而把设置面板的模型行撑得布局报错
- 插件拓扑：step / zcode / mcode / dsh / claude / codex 的 hub / link 两种注册方式
- 安全：bridge token、Bun/Node Origin 校验（含 `[::1]` 等 IPv6 回环写法）、TLS 配置失败拒绝启动、ACP 方法白名单与参数剥离、被拒绝的方法直接回给客户端、目录里没有的工作区不启动进程、子进程不继承 bridge token、debug 日志集中脱敏

## 已知限制

- 桥接 token 默认强制（含 loopback）：客户端把 token 存在系统安全存储（iOS Keychain / macOS `0600` 文件），以 `Authorization: Bearer` 发送，不再出现在 URL 和偏好设置里；同机桥接由桌面端自动读取 `bridge-token`。只想在自己独占的机器上关掉时设 `AGENT_SHELL_REQUIRE_TOKEN=0`（仅对 loopback 生效）
- 工作区文件需要更新后的插件：旧版桥接对 `/files`、`/file` 没有回应，客户端会说「桥接不提供文件」；文件只读，单个超过 1 MiB 的只给开头，二进制文件只提示不显示；用 `AGENT_SHELL_ALLOW_ANY_CWD` 打开的、不在目录里的工作区不能浏览
- 并排只在窗口宽 1440 起出现，并排时辅助栏要到 1540 才放得下；文件改动与文件标签页都是只读的，不能编辑或保存
- WebView 仍允许跨 http(s) 导航；`lastUrl` 只持久化应用自身 origin 的地址，注入脚本也只在该 origin 执行
- StepCode 的 host 按「工作区 + 任务」区分，不同任务各自一个进程；同一任务的第二个客户端会被拒绝（1013），不会并发恢复同一会话
- StepCode 的工具审批由它的主机计时：60 秒内没人回答，就按拒绝继续这一轮。客户端把那张卡片写成「没有等到回答」，任务此后可以让出会话；想中途停下来用「停止」
- 模型端点只有 StepCode 的会显示：它写在 StepCode 自己的模型配置里，其余 Agent 的端点在各自的 CLI 里，桥接不公布，面板只写服务商或分组。`GET /models` 需要更新后的 StepCode 插件，旧版桥接下只显示服务商名。ZCode 的模式、模型和思考档位同样需要更新后的 ZCode 插件，旧版桥接下 ZCode 任务的「模型与设置」里只有连接信息。审批方式选「完全不询问」后 StepCode 不再询问，包括会改动文件的工具，所以选它时先确认一次
- 进行中切换从主机的下一次请求起生效：切换时已经在生成的那一次仍由原模型完成（StepCode 实测如此），所以一次很短的回复可能还是旧模型的
- ZCode 的模式在真实主机上只验证到不发提示词的那一步：切换和回报都实测过，「计划获批退出后自动显示回原模式」依据的是实测到的事件形状和假主机的测试。在 Agent Shell 里改 ZCode 的模式，ZCode 自己也会把它记为该项目的新默认，和在它窗口里改一样；模型和思考档位不会
- StepCode 的思考强度只有改过之后才由客户端掌握：任务连上时显示「默认」，主机实际沿用这个会话上一次被设置的档位，直到在这个任务里选一次
- 用量面板当前同步 Agent 上报的上下文/会话 Token；账号套餐额度（Token Plan / 5h / weekly）需要各 vendor 的第一方 quota API，尚未统一接入
- 聊天记录有上限（500 条 / 40 万字符），超出后省略最早的轮次并提示；单条消息超过 16 MiB 会结束会话
- StepCode 启动时连接全部已启用的 MCP 服务器是它自身的行为，插件改不成后台连接；插件能做的是提前点名会拖慢启动的条目（适配器预检 + 客户端 8 秒后提示）
- Android / Linux 未做本轮实测

## License

Copyright (c) 2026 kelthas.

Licensed under the **GNU Affero General Public License v3.0 only（AGPL-3.0-only）**, an OSI-approved license.

- 商业使用是允许的，但必须遵守 AGPL 的强 copyleft：修改、衍生以及通过网络提供服务的版本都要开放对应源码。
- 需要闭源商业分发或闭源 SaaS 的，需要单独联系版权所有者取得商业授权。
- OSI 的开源定义不允许“禁止商业使用”，因此 AGPL-3.0 是 OSI 认可范围内对商业闭源最不友好的选择；更严格的“禁止商用”许可证（PolyForm/BSL/Elastic）不再属于 OSI 认可的开源许可证。
- 完整条款见 [LICENSE](LICENSE)，项目与商标声明见 [NOTICE.md](NOTICE.md)。
- 第三方软件（Flutter、Dart 包、CocoaPods、iroh Rust core）的许可证与 NOTICE 见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)，原文在 [legal/](legal/)；发布二进制时必须随包附带这些文件。
