# LilaShift Network Hub 5.2.0 beta

## Basic compatibility

The Network tab works with local app storage and valid iOS/iPadOS 26+ installation. Use the [existing self-signing procedure](INSTALL_ZH-CN.md) and preserve the app and Share extension’s common App Group to keep their existing document handoff. The beta IPA embeds an ad-hoc signature for re-signing. Full proxy operation is pending implementation and physical-device verification. No packet-tunnel extension or Network Extension entitlement is included in the beta build.

1. Open **Network → Import nodes or subscription**. Use **HTTPS / sub://** for a remote URL. Importing contacts the server. Use **Nodes and configuration** for a node URI, newline-separated URI list, Base64 list, Clash/Mihomo YAML `proxies` or sing-box JSON `outbounds`. Choose Files or Photos, or scan a QR code on a supported iPhone and tap it to review. Pasting requires a button press. Plain HTTP subscription downloads, cross-origin redirects, YAML aliases and explicit YAML tags are rejected.
2. In **Subscriptions**, select a row to change its name, HTTPS source, User-Agent, enabled state or refresh interval. On a failed refresh the previous node list and quota remain available. Automatic refresh is opportunistic when entering the hub or returning to the foreground. Remaining data and expiry are shown when the server supplies `Subscription-Userinfo`. Refresh can restore remote nodes edited or deleted locally.
3. In **Nodes**, search or filter by group, favorites and recent TCP reachability. Use **Measure server TCP** for the visible or selected nodes. Detail pages show measured history, median, successful connection percentage and mean change between consecutive successful samples. TCP includes time spent selecting and establishing a route to the server. A server connection alone cannot establish proxy health, authentication or protocol compatibility. Some UDP-oriented nodes may have no TCP listener.
4. Open a node to edit its local name, group, favorite state or configuration, and export it. The export preserves node-level parameters in the original format. Clash policy groups and sing-box routing, DNS and linked outbounds from the source document are outside the node export. Use a compatible client and supply any required linked configuration there. The export and QR code contain credentials.
5. **AI and service checks** issues unauthenticated HTTPS HEAD requests from the current device path. A 401, 403 or 405 is a real HTTP response and can indicate endpoint-specific authentication or method restrictions. Only available transaction timings are displayed. Apple Intelligence uses its public product page as an endpoint. Results provide no evidence about accounts, regional eligibility or Apple Intelligence inference access.
6. **Public IP and network** sends requests to ipify.org and ipinfo.io after pressing the check button. They can see the request’s public address. The IPv4 network organization and ASN only apply when the IPinfo result agrees with the independent IPv4 check. The tab reports changes to the current path observed by iOS and leaves missing values unknown.
7. **DNS resolver checks** sends a single DNS-over-HTTPS A or AAAA query to the selected preset or custom server. It shows the reply code, returned addresses and request time. The resolver receives the requested name. System DNS settings and leak detection require verification of an actual tunnel route.
8. **Network activity** keeps up to 200 event codes, timestamps and counts. It can search, filter, export or clear them. Exports exclude node and subscription credentials, URLs and browsing history. **Backup and privacy** creates an authenticated encrypted backup and a separate randomly generated recovery key. Store them separately. Restoring replaces the library. The local library uses AES-GCM and a device-only Keychain key.

Verify a downloaded IPA alongside its checksum with `shasum -a 256 -c LilaShift_5.2.0.ipa.sha256`. Compare the compiled source SHA with the release commit in the build manifest. Source is GPL-3.0-only and dependency notices ship with the app.

## 中文

**基础兼容模式**适用于已有效自签安装的 iOS/iPadOS 26 及更新版本。请参照[原有自签教程](INSTALL_ZH-CN.md)，保留主程序及原有分享扩展共同获授权的 App Group。测试版带 ad-hoc 签名，供重新签名。完整代理模式待实现及真机验证。测试版没有打包 Packet Tunnel 扩展，界面显示基础兼容模式。

1. 打开「网络 → 导入节点或订阅」。远程订阅选择 HTTPS / sub://，本地节点、Base64 列表、Clash/Mihomo YAML 或 sing-box JSON 选择节点与配置文本。可使用文件选择器、相册二维码、支持设备的相机二维码和主动粘贴。相机识别后点按二维码，确认内容后再导入。
2. 在「我的订阅」点开条目可修改名称、HTTPS 来源、User-Agent、启用状态和前台自动更新间隔。更新失败保留上次数据。剩余流量和有效期使用服务端响应头，缺失显示未知。远程更新可能恢复先前本地编辑或删除的节点。
3. 「节点」可搜索、收藏、分组和批量测速。测量的是服务器 TCP 建连，中位延迟和成功率基于保留样本。使用支持该协议的客户端才可进一步验证实际代理连通性。详情中可导出节点或分享短节点链接二维码，务必保护其中的凭据。节点级导出不包含分流、DNS 和外部依赖。
4. 「AI 与服务检测」对公开端点发送无账号的 HTTPS HEAD 请求。HTTP 响应和可用的 DNS、TCP、TLS 耗时只描述当前路径。Apple Intelligence 使用公开产品网页。服务检测不验证账号、资格或端到端推理。
5. 「公网 IP 与网络」按需请求 ipify.org 和 ipinfo.io，服务方可看到请求的出口地址。IPinfo 所见 IPv4 与独立检测一致时才展示地区与 ASN，缺失显示未知。网络变化记录限本次会话。
6. 「DNS 解析检测」可向预设或自定义 HTTPS DNS 发送单次 A 或 AAAA 查询。页面显示响应码、地址和实测请求耗时。查询域名会发送给所选解析器。此检测与系统 DNS 设置、泄漏验证相互独立。
7. 「网络日志」可搜索、筛选、导出和清理事件。日志字段为事件类型、时间和计数。「备份与隐私」可创建加密备份、恢复和清除网络中心数据。恢复密钥与备份分开保管，恢复会替换网络资料。
8. 在下载目录运行 `shasum -a 256 -c LilaShift_5.2.0.ipa.sha256`，并使用构建清单核对源码提交。原有功能和正式版入口见[项目首页](../README_ZH-CN.md)。

## Evidence

The [dependency review](NETWORK_HUB_DEPENDENCIES.md) records candidate versions, license conditions and security checks. The Swift 6.2.4 Linux release test measured 100, 500, 1,000 and 5,000 URI nodes at approximately 3.4, 9.7, 22 and 85 ms, and 5,000 YAML nodes at 461 ms. Peak RSS was 37,128 KiB for the XCTest process that ran this fixture. These runs measure host parsing. iOS scroll performance and extension memory require separate measurement.

## Full proxy feasibility

The current app and share IDs are `com.huami.gestultx` and `com.huami.gestultx.ShareExtension`. Personal Team provisioning must be evaluated against the actual signed entitlements. A provider build would need a distinct extension ID, matching app and extension provisioning, the packet-tunnel capability, a usable common App Group, and an on-device traffic bridge using the public Network Extension API. The reviewed upstream bridge asks for a private packet-flow socket descriptor and falls back to discovering a tunnel descriptor. This beta uses neither mechanism. Device acceptance still needs real signed builds, a controlled proxy server and network transitions. [Apple capability guidance](https://developer.apple.com/support/compare-memberships/) · [NEPacketTunnelProvider](https://developer.apple.com/documentation/networkextension/nepackettunnelprovider) · [Reviewed upstream bridge](https://github.com/SagerNet/sing-box-for-apple/blob/cbfaa0c62e765d9102a9c2baf76ecf9e1ef4c03a/Library/Network/ExtensionPlatformInterface.swift)

Pending work includes the full tunnel, proxy-path probing and traffic counters, routing, DNS configuration and leak verification, advertisement filtering, system shortcuts and widgets, quality scoring with actual proxy-path samples, bandwidth tests, and real-device and endurance testing.
