# 项目声明 / Project Notice

## 项目定位

Agent Shell 是一个独立的 Agent 聚合客户端与插件桥接项目：它不内置模型、不代理模型请求、不实现 Agent 的规划/工具循环/上下文管理。所有推理与工具执行都由用户本机已安装的 Agent CLI 完成。

本项目与 ZCode、StepCode、MiniMax Code、DeepSeek Harness、Claude Code、Codex 的官方团队没有隶属、代理或背书关系。文中出现的产品名称、图标与商标归各自所有者所有，仅用于说明兼容性。

## 凭据与数据

- 仓库不包含任何模型 API Key、OAuth token、bridge token 或用户凭据。
- 客户端不保存模型 API Key；插件使用各 Agent 自己的登录态/凭据。
- 使用者需要自行遵守各 Agent 与模型提供方的服务条款、额度与数据使用政策。
- 远程访问（公网隧道、代理、DDNS）默认不内置；自行部署时请同时配置 TLS、token 与访问控制。

## 许可证声明

本项目采用 **GNU Affero General Public License v3.0 only（AGPL-3.0-only）**。

- AGPL-3.0 是 OSI（Open Source Initiative）认可的开源许可证。
- 允许商业使用，但必须遵守 AGPL 的强 copyleft：修改后的作品、衍生作品以及通过网络向用户提供服务的版本，都需要按 AGPL 提供对应源代码。
- 如果你的产品需要闭源分发、闭源 SaaS 或无法满足 AGPL 的源码开放义务，需要单独向版权所有者申请商业授权。
- 完整条款见 [LICENSE](LICENSE)。

> 说明：OSI 的开源定义不允许“禁止商业使用”，因此不存在同时满足“OSI 认可”和“完全禁止商业使用”的软件许可证。AGPL-3.0 是在 OSI 认可范围内对商业闭源最不友好的选择。

## 无担保

本软件按“现状”提供，不附带任何明示或默示担保。使用本软件连接、操作 Agent 所产生的文件修改、命令执行、费用与数据风险由使用者自行承担。
