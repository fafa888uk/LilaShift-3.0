# 紫序内置 VPN（Network Hub 隧道）：使用条件与完整包出包路径

> 本地修复基线：6.4.3 / 60000040（dfb8a13）。本文只写代码与构建配置可核实的事实；真机连接结果以实测为准。

## 1. 功能现状（代码审计结论）

不依赖小火箭等第三方客户端，紫序内已具备：

| 环节 | 实现位置 | 说明 |
| --- | --- | --- |
| 节点链接导入 | `NetworkHubCore/Subscription.swift`、`SubscriptionFormats.swift` | vmess / vless / ss / shadowsocks / trojan / hysteria2 / hy2 / tuic / socks(5) / http(s) / anytls；含 base64 订阅体、Clash YAML、sing-box JSON |
| 订阅 URL 拉取 | `NetworkHubModel.importText(remote:)`、`refreshSubscriptions` | HTTPS / `sub://`，拉取后解析、配额与校验器保存、到期自动刷新、失败保留旧数据 |
| 手动填写节点 | `NetworkHubManualNodeView` + `ManualNode.swift` | vless/vmess/trojan/shadowsocks/hysteria2/tuic/socks/http |
| 扫码导入 | `NetworkHubImportView`（VisionKit `DataScannerViewController`） | 相机扫码自动识别（识别到即导入表单，无需点按高亮码）；另有相册二维码（Vision）、剪贴板、文件导入。扫到单行 HTTPS/`sub://` 订阅地址一律按远程订阅导入，扫到节点链接按节点文本导入 |
| 相机权限文案 | `Configuration/App-Info.plist` 的 `NSCameraUsageDescription` | 「扫描节点及订阅二维码。 Scan node and subscription QR codes.」 |
| 节点列表 | `NetworkHubNodesView` | 分组、收藏、测速、启停、二维码导出（带凭据警告） |
| 入口 | 网络中心「VPN 连接」，副标题「导入订阅，一键连接，随时切换」；诊断入口为「网络诊断」 |
| 连接 / 断开 / 状态 | `NetworkHubTunnelView` 的 `NetworkHubTunnelController` | `NETunnelProviderManager.loadAllFromPreferences` 按扩展包名匹配；`saveToPreferences` 后 `NETunnelProviderSession.startTunnel`，系统 VPN 配置保存含节点参数的内联数据或共享文件清单（供系统开关和按需启动），请勿上传原始配置；`stopVPNTunnel` 断开；已连接时可选新节点一键切换（先停旧隧道、等 iOS 报告断开后再以新配置启动）；节点选择器显示最近 TCP 建连延迟样本（节点页可批量测速）；`NEVPNStatusDidChange` 同步状态；连接后读隧道流量与代理出口测量 |
| 分流规则 | `NetworkHubCore/TunnelRules.swift`、`TunnelRuleFeed.swift`、`TunnelConfiguration.swift` | 智能分流 / 全局代理 / 全局直连；自定义规则（DOMAIN-SUFFIX、IP-CIDR、RULE-SET、GEOIP/GEOSITE、FINAL）、HTTPS 规则集来源、DNS 域名过滤、加密 DNS、自动优选与故障切换（候选 ≤8） |
| 隧道扩展 | `NetworkHubPacketTunnel/PacketTunnelProvider.swift` + Go 核心 `NetworkHubTunnelCore`（sing-box） | 扩展包名 `com.fafa.lilashift.aurora.PacketTunnel`，已嵌入主应用 PlugIns |

## 2. 签名与 entitlement 限制（决定 VPN 能不能启动）

- 主应用与隧道扩展的 entitlements 都声明 `com.apple.developer.networking.networkextension = [packet-tunnel-provider]`，并共用 App Group `group.com.fafa.lilashift.aurora`。
- iOS 只让**描述文件实际授权了该权限**的签名启动隧道：签名证书与描述文件必须带 `packet-tunnel-provider`，且每个实际组件（包括小组件）的包名均须与各自描述文件一致；大配置需要主程序与隧道共享可用的 App Group。
- **免费 Apple ID（Personal Team）没有 Network Extension 权限**，用它签名/续签的紫序无法启动内置 VPN（界面会明确报错，不假装成功）；免费账号可签名其他应用。
- 随机包名证书同理：描述文件没有 `packet-tunnel-provider` 或包名对不上扩展，隧道起不来，与节点本身无关。

## 3. 包型和交付

- 新 Full：主应用、分享、小组件、隧道；新 Free：主应用、分享、小组件。Free 保留订阅与导入，不提供系统隧道和内置回环。
- 已装旧包按真实组件续签。新版 OTA 校验保持严格；旧导入器/桥接版本各自处理，不能把旧版校验结果等同于新版。
- 以仓库同一提交的 codemagic.yaml 为准：M4、并发 1；先跑 lilashift-ios，再跑 lilashift-ios-package。后者导出 full 目录中的重签载体，非最终设备签名。核验和真机矩阵见 [可靠性审计](RELIABILITY_AUDIT_ZH-CN.md)。

## 4. 连接语义和限制

- 用户启动并确认连接后才保存按需连接；手动停止先解除按需。按需连接由系统按流量触发，并非永久在线保证。向导临时连接不参与自动恢复。
- 内联上限 256 KiB，总配置上限 4 MiB；大配置保存到共享文件。默认锁屏完整保护，锁屏时重新启动扩展可能读不到大配置。用户可在下一次分流连接前显式开启“锁屏时允许大配置重连”，这会让含凭据的共享配置在重启首次解锁后、再次锁屏时仍可读取。关闭后重新连接才会重写配置。
- 仅凭出口服务异常不重启核心；按需保活会经代理请求出口检测服务。队列拥塞丢弃与系统写入失败分开计数，并非端到端丢包率。网络切换仍可能中断既有连接。
- WireGuard 部分支持，原生 .conf 和 SIP008 未引入。规则文件与节点文件走不同解析入口，预览只替换规则。
- 权限弹窗、流量转发、网络切换、锁屏、内存和设备签名均未真机验收。
