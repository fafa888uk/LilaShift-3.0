# 紫序内置 VPN（Network Hub 隧道）：使用条件与完整包出包路径

> 审计基线：`codex/5.7.0-aurora@53a080b`（5.7.0 / 57000008）。本文只写代码与构建配置可核实的事实；真机连接结果以实测为准。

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
| 连接 / 断开 / 状态 | `NetworkHubTunnelView` 的 `NetworkHubTunnelController` | `NETunnelProviderManager.loadAllFromPreferences` 按扩展包名匹配；`saveToPreferences` 后 `NETunnelProviderSession.startTunnel`，凭据只走启动消息不落系统偏好；`stopVPNTunnel` 断开；已连接时可选新节点一键切换（先停旧隧道、等 iOS 报告断开后再以新配置启动）；节点选择器显示最近 TCP 建连延迟样本（节点页可批量测速）；`NEVPNStatusDidChange` 同步状态；连接后读隧道流量与代理出口测量 |
| 分流规则 | `NetworkHubCore/TunnelRules.swift`、`TunnelRuleFeed.swift`、`TunnelConfiguration.swift` | 智能分流 / 全局代理 / 全局直连；自定义规则（DOMAIN-SUFFIX、IP-CIDR、RULE-SET、GEOIP/GEOSITE、FINAL）、HTTPS 规则集来源、DNS 域名过滤、加密 DNS、自动优选与故障切换（候选 ≤8） |
| 隧道扩展 | `NetworkHubPacketTunnel/PacketTunnelProvider.swift` + Go 核心 `NetworkHubTunnelCore`（sing-box） | 扩展包名 `com.fafa.lilashift.aurora.PacketTunnel`，已嵌入主应用 PlugIns |

## 2. 签名与 entitlement 限制（决定 VPN 能不能启动）

- 主应用与隧道扩展的 entitlements 都声明 `com.apple.developer.networking.networkextension = [packet-tunnel-provider]`，并共用 App Group `group.com.fafa.lilashift.aurora`。
- iOS 只让**描述文件实际授权了该权限**的签名启动隧道：签名证书与描述文件必须带 `packet-tunnel-provider`，且主应用、分享扩展、隧道扩展三者的包名与各自描述文件一致（重签名工具改包名时三者须一起改，App Group 须保留）。
- **免费 Apple ID（Personal Team）没有 Network Extension 权限**，用它签名/续签的紫序无法启动内置 VPN（界面会明确报错，不假装成功）；免费账号可签名其他应用。
- 随机包名证书同理：描述文件没有 `packet-tunnel-provider` 或包名对不上扩展，隧道起不来，与节点本身无关。

## 3. 两种包的区别（为什么测试包没有 VPN）

| 包 | 流程 | 隧道扩展 | 用途 |
| --- | --- | --- | --- |
| 降级包（ad-hoc resign） | GitHub Actions `Build LilaShift IPA`（`.github/workflows/build.yml` → `.github/scripts/build-ipa.sh`） | **主动剔除**：脚本删除 `LilaShiftPacketTunnel.appex` 并从主应用 entitlements 删掉 networkextension，manifest 记 `packet_tunnel_included: false`，校验断言其不存在 | 供 AltStore/SideStore 类重签名注册 App Group；ad-hoc 签名的隧道永远无法激活，所以不带。装此包时「VPN 连接」入口（副标题「导入订阅，一键连接，随时切换」）会明示「此包未包含隧道扩展」，节点/订阅可导入管理，但不能建 VPN |
| 完整包（unsigned） | Codemagic `lilashift-unsigned`，或 GitHub Actions `Build unsigned LilaShift Aurora IPA` | **包含**：`verify-aurora-unsigned.py` 断言 PlugIns 恰为分享扩展 + `LilaShiftPacketTunnel.appex`，且扩展点为 `com.apple.networkextension.packet-tunnel` | 交给带 packet-tunnel 权限的证书/描述文件签名后使用 |

## 4. 完整包出包路径（可执行）

### 路径 A：Codemagic `lilashift-unsigned`（推荐，不依赖 GitHub runner）

1. 在 Codemagic 对目标分支手动触发 workflow `lilashift-unsigned`（`codemagic.yaml`，`mac_mini_m2`，Xcode 27.2）。
2. 该流程依次：冻结包锁 → 构建 IDevice → 安装钉版 Go 1.26.11 并构建隧道核心 `HubPacketFlow.xcframework`（失败即停，不再 `|| true` 掩盖）→ `prepare-ios-product.sh` → 无签名编译主应用（嵌入分享+隧道扩展）→ 断言 `LilaShiftPacketTunnel.appex` 存在 → 打包并跑 `verify-aurora-unsigned.py`。
3. 产物在 `unsigned-output/`：`LilaShift_Aurora_5.7.0_<build>_unsigned.ipa`、`SHA256SUMS`、`build-manifest.json`。触发前确认 `codemagic.yaml` 里 `AURORA_BUILD` 与工程 `CURRENT_PROJECT_VERSION`、`Configuration/AuroraCandidate.json` 三处一致（当前均为 57000009），否则身份校验失败。
4. 拿到 IPA 后用带 `packet-tunnel-provider` 的证书与描述文件签名安装（见第 2 节）；免费 Apple ID 签名装得上也起不了隧道。

历史故障说明：此前该流程用镜像自带 Go 1.25.1 直接跑断言 go1.26.11 的隧道核心脚本，且以 `|| true` 掩盖失败，随后在 `prepare-ios-product.sh` 再次构建隧道核心时失败，表现为「打包步静默失败、无 IPA」。本分支已修复。

### 路径 B：GitHub Actions `Build unsigned LilaShift Aurora IPA`（需先在网页 UI 改 workflow）

该 workflow（`.github/workflows/unsigned-aurora-ipa.yml`）当前产不出包的原因，逐项核对如下；**改 `.github/workflows/*` 须经 GitHub 网页 UI**（现有令牌无 Workflows 权限），不要硬改：

1. **构建号过期**：`unsigned-ipa` job 的环境变量 `AURORA_BUILD: '57000006'` 与工程/AuroraCandidate 的 `57000009` 不一致，身份校验（`Candidate identity mismatch`）必然失败。网页 UI 改为 `'57000009'`，或改为从 `Configuration/AuroraCandidate.json` 读取，避免每次升构建号都要改 workflow。注意：以后每次升构建号，`codemagic.yaml` 的 `AURORA_BUILD` 也要同步。
2. **runner 标签**：`unsigned-ipa` job 用 `runs-on: xcode-27`（非 GitHub 托管的标准标签），无可用自托管 runner 时 job 会长期排队直至被取消——这与「多轮 runner 取消、零步骤」的现象一致。若无该自托管 runner，网页 UI 改为 GitHub 托管的 macOS 标签并相应调整 `DEVELOPER_DIR`（当前写死 `/Applications/Xcode_27.2.app`，托管镜像未必有此版本，须以镜像实际 Xcode 为准）。
3. **出包门禁**：仅当 `workflow_dispatch` 手动触发、或本次推送改了 `Configuration/AuroraCandidate.json` 时才打包（`request` job 的 `package` 输出），且须 `test`、`interface`、`signing` 三个 job 全部成功、分支为 `codex/5.7.0-aurora`。普通推送只做校验不出包，不要误判为构建失败。
4. 改完后在 Actions 页手动 `Run workflow`（分支选 `codex/5.7.0-aurora`），产物 artifact 名 `LilaShift-Aurora-<build>-UNSIGNED`，内含与路径 A 相同的 IPA 与校验文件。

### 不要走的路

- `Build LilaShift IPA`（降级包）无论跑多少次都不会带隧道，这是设计如此（见第 3 节），不能用它验 VPN。
- 不要为了让完整包「能装」而删隧道扩展或 networkextension entitlement；那会退化成降级包。

## 5. 剩余限制

- 完整包是未签名包，必须经带权限的证书签名；签名工具若剥掉 App Group 或 networkextension，隧道与共享导入都会失效。
- 扫码依赖设备相机与授权：拒绝相机权限或设备不支持时，导入页会明示并给出相册/剪贴板替代路径。
- 隧道真机行为（权限弹窗、流量转发、网络切换、内存）只能在带权限签名的真机上验收，CI 与静态测试不能替代。
