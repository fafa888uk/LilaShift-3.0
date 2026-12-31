# 默认规则转换报告（自用分流规则 v9）

生成器：`scripts/generate-default-rules.py`（镜像 `HubRuleConfigImporter` 对本文件所用构造的转换语义）。
源文件：`Shadowrocket-自用分流规则-v9.conf`（仅取 [Rule] 段；[General], [Host] 等段不进包，[General] 逐项去向见文末）。

## 安全检查

源文件全文已扫描：无个人订阅链接、无令牌、无 UUID、无节点凭据（命中的 URL host 均为公共 DNS 地址；`token.safebrowsing.apple` 只是域名）。

## 条数核对（与源文件独立计数对账）

- [Rule] 段候选规则：7985 条
- 成功转换并内置：7985 条（含末尾 FINAL），另按 [General] 等价映射补入 Siri 共存规则 ['DOMAIN-SUFFIX, guzzoni.apple.com, DIRECT', 'DOMAIN-SUFFIX, siri.apple.com, DIRECT', 'DOMAIN, dejavu.apple.com, DIRECT', 'DOMAIN, sequoia.apple.com, DIRECT', 'DOMAIN-SUFFIX, smoot.apple.com, DIRECT', 'DOMAIN, gspe1-ssl.ls.apple.com, PROXY', 'DOMAIN-SUFFIX, issuer.apple.com, PROXY', 'DOMAIN-SUFFIX, ropes.apple.com, PROXY', 'DOMAIN, mask-api.icloud.com, PROXY', 'DOMAIN, mask.icloud.com, PROXY', 'DOMAIN, mask-h2.icloud.com, PROXY', 'DOMAIN-SUFFIX, app.apple.com, PROXY', 'DOMAIN-SUFFIX, apple-relay.apple.com, PROXY', 'DOMAIN-SUFFIX, apple-relay.akamaized.net, PROXY'] 条（见下节），内置总计 7999 条
- 跳过：0 条（其中 IP-ASN 跳过 0 条：v9 源文件不含 IP-ASN 规则）
- 转换后策略分布：DIRECT 4893 条、PROXY 2970 条（含 FINAL）、REJECT 136 条
- 源文件策略分布（独立计数）：DIRECT 4888 条、PROXY 2961 条（含 FINAL）、REJECT 136 条——与转换后逐项一致，无抽样、无删减
- `no-resolve` 标记：95 处（sing-box 的 ip_cidr 匹配不解析域名，该标记无对应语义，转换时丢弃，行为等价）
- 策略映射：0 条（具名策略组映射为 PROXY 的条数；本文件策略均为 DIRECT/PROXY/REJECT 直通时为 0）

## 跳过明细

（无）

## Siri 共存等价补入（[General] 映射）

v9 源文件的 Siri / Apple Intelligence 保护位于 [General]（skip-proxy 与真实 IP 应答），不随规则转换。规则形态的等价行（文本取自 v4 源文件的规则段，均为用户自有配置原文）已补入并置于 `DOMAIN-SUFFIX, apple.com, PROXY` 兜底之前：DIRECT 5 条（guzzoni / siri / dejavu / sequoia / smoot）与 PROXY 9 条（gspe1-ssl / issuer / ropes / mask 三件 / app.apple.com / apple-relay 三件）；另有 `DOMAIN, apple-relay.cloudflare.com, PROXY` 1 条为 v9 源文件自带。缺了这组行，中国区 Siri 网关会被兜底规则送进代理，真机表现为 Siri 失效而其他应用正常（2026-12-24 客户报告定案）。

## GEOIP,CN 的取数方式

默认规则含 `GEOIP, cn, DIRECT` 一条。`cn` 地址集以快照形式随包内置（`HubBundledCNFeed`，聚合 CIDR 5718 条，IPv4+IPv6，来源 chnroutes2 聚合与 ispip 中国 IPv6 列表，快照日期 2026-12-23；本次升级未刷新该快照）：

- 无网首启即可用，完全离线判定；
- 用户在规则集来源里配置了同名 `cn` 来源时，以用户的来源为准（连接时拉取）；
- 快照随 App 版本更新刷新，不单独联网更新。

## [General] 与 [Host] 逐项去向

规则之外的设置不进规则包，逐项交代如下（等价项＝App 已有同等机制；未采纳项写明原因）：

| 源键 | 去向 |
|---|---|
| bypass-system = false | 无对应开关：紫序隧道由系统 NETunnelProvider 接管，行为恒为接管，不进包 |
| skip-proxy = localhost, *.local, captive.apple.com | 已由规则等价覆盖：`DOMAIN, localhost, DIRECT`、`DOMAIN-SUFFIX, local, DIRECT`、`DOMAIN, captive.apple.com, DIRECT` 均在转换后规则内 |
| tun-excluded-routes（私有网段） | 机制不同、结果等价：紫序不设系统级排除路由，私有网段由 [Rule] 段顶部的 IP-CIDR DIRECT（no-resolve）规则在隧道内直连 |
| ipv6 = false / prefer-ipv6 = false | 部分采纳：紫序不整体禁用 IPv6（保留经代理的 IPv6 可用性），拨号策略为 IPv4 优先（prefer_ipv4），对应 prefer-ipv6 = false 的防黑洞意图；ipv6 = false 的整体禁用未采纳 |
| private-ip-answer = true | 行为一致：紫序 DNS 层不伪造私有地址应答，解析结果原样返回 |
| dns-server（阿里 DoH 223.5.5.5 / 223.6.6.6） | 已映射：直连 DNS 默认即阿里（AliDNS），引导解析固定 223.5.5.5，默认加密 DNS（DoH） |
| fallback-dns-server（doh.pub） | 角色已覆盖：备用解析由内置备用引导与直连回退阿里承担；doh.pub 本身（DNSPod）是可选直连 DNS 提供方之一，用户可在 DNS 页改选 |
| direct-dns-server（阿里 DoH） | 已映射：同 dns-server，直连 DNS 默认阿里 |
| proxy-dns-server（阿里 DoH） | 未按源值采纳：紫序代理 DNS 默认走海外提供方（经节点出境可用），用户可在 DNS 页改选阿里；源文件把代理 DNS 也设为境内地址，与紫序的解析分工不同，属有意差异 |
| dns-direct-system / dns-fallback-system / dns-direct-fallback-proxy = false | 行为一致：紫序从不回落系统 DNS，全部解析在隧道配置内完成 |
| always-ip-address = false | 行为一致：无强制 IP 直拨 |
| hijack-dns（公共 DNS 53 端口清单） | 已映射且更强：紫序路由规则对全部 53 端口流量执行 hijack-dns 接管，不限清单内地址；规则段首条 `DST-PORT, 53, REJECT` 亦已转换内置，残余明文 53 同样被拒 |
| udp-policy-not-supported-behaviour = REJECT | 行为一致：节点不支持 UDP 时不回落直连（核心拒绝该流量） |
| [Host] doh.pub = 1.12.12.12 | 未采纳该固定条目：紫序以引导解析器（223.5.5.5）解析 DoH 主机名，不固定 Host 映射；`DOMAIN, doh.pub, DIRECT` 规则已转换内置，doh.pub 流量直连 |
