# 默认规则转换报告（自用分流规则 v4）

生成器：`scripts/generate-default-rules.py`（镜像 `HubRuleConfigImporter` 对本文件所用构造的转换语义）。
源文件：`Shadowrocket-自用分流规则-v4.conf`（仅取 [Rule] 段；[General] 等段不进包）。

## 安全检查

源文件全文已扫描：无个人订阅链接、无令牌、无 UUID、无节点凭据（命中的 URL host 均为公共 DNS 地址；`token.safebrowsing.apple` 只是域名）。`[General]` 的 DNS 等设置不属于规则，未进包。

## 条数核对

- [Rule] 段候选规则：1680 条
- 成功转换并内置：1667 条（含末尾 FINAL）
- 跳过：15 条（全部为 IP-ASN，逐条列于下）
- `no-resolve` 标记：51 处（sing-box 的 ip_cidr 匹配不解析域名，该标记无对应语义，转换时丢弃，行为等价）

## 2026-12-24 补充：Siri / Apple 智能共存规则（+14 条）

源文件 [General] 段的 `skip-proxy` / `always-real-ip` 对 guzzoni 的保护不进包（见上），在 Shadowrocket 里由通用设置兜底；紫序自带隧道没有对应兜底，guzzoni.apple.com 此前落到 `DOMAIN-SUFFIX, apple.com, PROXY` 兜底被代理，国行 Siri 语音网关随之失败（客户真机实证：紫序 VPN 已连接、普通应用正常、Siri 报「发生了问题」）。已按 `ProxyRuleGenerator` 的共存规则集在源文件 04 段补齐规则形式等价物：Siri 网关组（guzzoni / siri.apple.com / dejavu / sequoia / smoot）DIRECT，专用云计算组（gspe1 / issuer / ropes / mask*.icloud / app.apple.com / apple-relay.apple.com / apple-relay.akamaized.net）PROXY，全部排在 apple.com / icloud.com 兜底之前。
- 策略映射：0 条（具名策略组映射为 PROXY 的条数；本文件策略均为 DIRECT/PROXY/REJECT 直通时为 0）

## 跳过明细（IP-ASN）

内置 sing-box 核心没有 ASN 数据库，无法按自治系统号匹配，逐条跳过：

- `IP-ASN,45090,DIRECT,no-resolve` — IP-ASN 45090：内置核心没有 ASN 数据库，无法按自治系统号匹配
- `IP-ASN,132203,DIRECT,no-resolve` — IP-ASN 132203：内置核心没有 ASN 数据库，无法按自治系统号匹配
- `IP-ASN,45102,DIRECT,no-resolve` — IP-ASN 45102：内置核心没有 ASN 数据库，无法按自治系统号匹配
- `IP-ASN,37963,DIRECT,no-resolve` — IP-ASN 37963：内置核心没有 ASN 数据库，无法按自治系统号匹配
- `IP-ASN,38365,DIRECT,no-resolve` — IP-ASN 38365：内置核心没有 ASN 数据库，无法按自治系统号匹配
- `IP-ASN,55967,DIRECT,no-resolve` — IP-ASN 55967：内置核心没有 ASN 数据库，无法按自治系统号匹配
- `IP-ASN,138699,DIRECT,no-resolve` — IP-ASN 138699：内置核心没有 ASN 数据库，无法按自治系统号匹配
- `IP-ASN,9808,DIRECT,no-resolve` — IP-ASN 9808：内置核心没有 ASN 数据库，无法按自治系统号匹配
- `IP-ASN,4134,DIRECT,no-resolve` — IP-ASN 4134：内置核心没有 ASN 数据库，无法按自治系统号匹配
- `IP-ASN,4837,DIRECT,no-resolve` — IP-ASN 4837：内置核心没有 ASN 数据库，无法按自治系统号匹配
- `IP-ASN,59930,PROXY,no-resolve` — IP-ASN 59930：内置核心没有 ASN 数据库，无法按自治系统号匹配
- `IP-ASN,44907,PROXY,no-resolve` — IP-ASN 44907：内置核心没有 ASN 数据库，无法按自治系统号匹配
- `IP-ASN,211157,PROXY,no-resolve` — IP-ASN 211157：内置核心没有 ASN 数据库，无法按自治系统号匹配
- `IP-ASN,62041,PROXY,no-resolve` — IP-ASN 62041：内置核心没有 ASN 数据库，无法按自治系统号匹配
- `IP-ASN,62014,PROXY,no-resolve` — IP-ASN 62014：内置核心没有 ASN 数据库，无法按自治系统号匹配

## GEOIP,CN 的取数方式

默认规则含 `GEOIP, cn, DIRECT` 一条。`cn` 地址集以快照形式随包内置（`HubBundledCNFeed`，聚合 CIDR 5718 条，IPv4+IPv6，来源 chnroutes2 聚合与 ispip 中国 IPv6 列表，快照日期 2026-12-23）：

- 无网首启即可用，完全离线判定；
- 用户在规则集来源里配置了同名 `cn` 来源时，以用户的来源为准（连接时拉取）；
- 快照随 App 版本更新刷新，不单独联网更新。
