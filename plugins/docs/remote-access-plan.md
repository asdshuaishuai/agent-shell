# Agent Shell 远程接入（公网 / VPN）方案

> 状态：**方案讨论，未实现**。插件侧目前没有写任何隧道/代理代码。
>
> 目标：插件启动本地 hub（127.0.0.1:8790）后，用户在插件里配置一个 provider，
> 拿到对外域名或私有 VPN 地址，Agent Shell 可以从公网/外网连接。

## 1. 结论

本地 8790 不能仅靠“内置反向代理”获得公网地址；绝大多数网络在 NAT/CGNAT 后面。
必须三选一：

1. **出站隧道到第三方中继**：Cloudflare Tunnel / ngrok
2. **自建中继**：frp / rathole + 自己的 VPS
3. **Mesh VPN**：Tailscale / Headscale / ZeroTier（最接近节点小宝、向日葵的虚拟局域网）

DDNS + 路由器端口映射只在“有独立公网 IPv4、能改路由器”时成立；遇到 CGNAT 直接失效，
不作为默认方案。

节点小宝/向日葵没有公开可嵌入的 SDK，插件无法直接复用；等价开源实现是
Tailscale/Headscale + WireGuard。

## 2. 方案对比

| 方案 | 对外地址 | 需要域名 | 需要公网 IP/VPS | NAT 穿透 | TLS | 手机端 | 可靠性 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| **Cloudflare Tunnel（命名）** | `wss://agent.example.com` | 是 | 否 | 出站连接 | 自动 | 直接用 URL | 高 |
| Cloudflare Quick Tunnel | `wss://xxx.trycloudflare.com` | 否 | 否 | 出站连接 | 自动 | 直接用 URL | 中（域名随机） |
| **Tailscale / Headscale** | `http://100.x.x.x:8790` | 否 | 否 | WireGuard 打洞 | 内网 | 装 Tailscale | 高 |
| frp / rathole | `wss://agent.example.com` | 是 | **是（VPS）** | 中继 | VPS 配 TLS | 直接用 URL | 高（需运维） |
| ngrok | `wss://xxx.ngrok.app` | 付费稳定域名 | 否 | 出站连接 | 自动 | 直接用 URL | 中（限流） |
| DDNS + 端口映射 | `wss://home.example.com` | 是 | **是（公网 IP）** | 无 | 手动 | 直接用 URL | 低 |
| ZeroTier | `http://10.x.x.x:8790` | 否 | 否 | L2 VPN | 内网 | 装 ZeroTier | 中 |
| 节点小宝 / 向日葵 | 厂商私有 | — | — | 厂商中继 | 厂商 | 厂商客户端 | 无法内置 |

## 3. 推荐路线

### 默认：Cloudflare Tunnel（命名隧道）

- 用户在插件里填 Cloudflare 域名 + tunnel token
- 插件自动拉起：
  ```sh
  cloudflared tunnel --no-autoupdate run --token <token>
  ```
- App 连接 `wss://agent.example.com/zcode`
- 可选 Quick Tunnel：不填域名，拿随机 `trycloudflare.com` 地址，适合临时测试

### 隐私优先：Tailscale / Headscale

- 插件里填 auth key + hostname
- 插件拉起：
  ```sh
  tailscale up --authkey <key> --hostname agent-shell
  ```
- 手机加入同一 tailnet，App 连 `http://100.x.x.x:8790/zcode` 或 MagicDNS
- 不暴露公网；后续若要在 App 内直接内置，需要 iOS NetworkExtension + WireGuard

### 高级：frp / rathole

- 用户填 VPS 地址、端口、token、域名
- 插件内置 `frpc` 配置模板并托管进程
- 适合已有服务器、要求完全自控的用户

### DDNS：仅实验选项

- 明确提示需要公网 IPv4、路由器端口映射、手动证书
- 遇到 CGNAT 直接报错，不做默认路径

## 4. 插件侧架构

```text
core/tunnel/
  provider.mjs       统一接口 + 注册表
  supervisor.mjs     单实例、健康检查、崩溃重启、退出清理
  config.mjs         配置校验、密钥引用
  cloudflared.mjs
  tailscale.mjs
  frp.mjs
  ngrok.mjs
  ddns.mjs
```

配置示例：

```json
{
  "tunnel": {
    "provider": "cloudflare",
    "enabled": true,
    "mode": "named",
    "hostname": "agent.example.com",
    "tokenSecretRef": "keychain:agent-shell/cloudflare"
  }
}
```

```json
{
  "tunnel": {
    "provider": "tailscale",
    "enabled": true,
    "hostname": "agent-shell",
    "authKeySecretRef": "keychain:agent-shell/tailscale"
  }
}
```

- 配置优先级：环境变量 > `~/.agent-shell/tunnel.json` > 默认值
- 密钥放 macOS Keychain 或 0600 文件；不写进插件 manifest、日志、README
- Hub 只监听 `127.0.0.1:8790`；隧道客户端出站连接，不直接 `0.0.0.0`
- 新增本地接口 `GET /tunnel/status` 和 MCP 工具：
  - `agent_shell_remote_status`
  - `agent_shell_remote_enable`
  - `agent_shell_remote_disable`
  - `agent_shell_pairing_code`
- 隧道启动后先验证公网 `/health`，通过再向 App 报“可连接”

## 5. 安全前提（必须先做）

当前 hub 没有鉴权，**绝不能直接公网暴露**，否则等于把本机 Agent 的工具执行能力开放给互联网。

1. Hub 增加 token 鉴权：
   - HTTP：`Authorization: Bearer <token>`
   - WS：`?token=<token>`（浏览器/WS 不能自定义 header）
2. App 配对：
   - 插件生成一次性配对码/二维码
   - App 换取每设备 token，可单独吊销
3. 只允许 WSS/HTTPS；拒绝明文公网
4. 限流、最大客户端数、Origin 检查、审计日志
5. 权限卡继续保留；增加“远程只读/需本地确认”策略
6. 永远只暴露 8790 一个端口，不暴露 Agent CLI 自己的端口

## 6. 分阶段计划

- **Phase 0（1-2 天）**：token 鉴权、Tunnel 抽象、配置/状态接口、单实例 supervisor；不做任何公网暴露
- **Phase 1（1-2 天）**：Cloudflare Tunnel 命名 + Quick 模式；App 显示 `wss://` 地址和二维码
- **Phase 2（2-3 天）**：Tailscale / Headscale；手机走系统 VPN，App 连内网地址
- **Phase 3（2-3 天）**：frp / rathole 自建中继配置模板
- **Phase 4**：ngrok、DDNS 实验选项；明确 CGNAT/端口映射警告
- **Phase 5**：App 端“远程接入”页面、token 轮换、断线重连、LAN/公网自动切换

## 7. 建议

先做 **Phase 0 + Cloudflare Tunnel**，这是“给域名就能用”的最短路径；随后做
**Tailscale** 覆盖“不想暴露公网、类似节点小宝/向日葵”的场景。DDNS 不作为默认实现，
放在高级/实验选项里。
