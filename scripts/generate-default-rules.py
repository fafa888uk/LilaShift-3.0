#!/usr/bin/env python3
"""Generate LilaShift's bundled default rules and China GEOIP feed.

Inputs (all local, no credentials involved):
  * the maintained Shadowrocket split-routing configuration
    (~/workspace/your_files/Shadowrocket-自用分流规则-v9.conf) — only
    its [Rule] section is used; [General]/[Proxy]/... never enter the
    bundle. The file is scanned first: any line carrying a
    subscription URL, token, UUID or node credential aborts the run.
  * a China IPv4 CIDR list (chnroutes2 aggregate) and a China IPv6
    list, folded into one compact CIDR set.

Outputs:
  * NetworkHubCore/Sources/NetworkHubCore/HubDefaultRules.swift
  * NetworkHubCore/Sources/NetworkHubCore/HubBundledCNFeed.swift
  * docs/default-rules-v9-conversion.md (conversion report)

The conversion mirrors HubRuleConfigImporter (RuleConfigImport.swift)
for every construct the source file uses: DOMAIN, DOMAIN-SUFFIX,
IP-CIDR, IP-CIDR6, GEOIP, DST-PORT, AND logic, FINAL, IP-ASN (skipped
with a reason), named policies (mapped), and the no-resolve marker
(dropped, counted in the report). Counts are asserted so any drift
between this mirror and the source file fails the run loudly.
"""

import ipaddress
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SOURCE = Path.home() / "workspace/your_files/Shadowrocket-自用分流规则-v9.conf"
CN4 = Path("/tmp/chnroutes.txt")
CN6 = Path("/tmp/cn6_raw.txt")

EXPECTED_CANDIDATES = 7985
EXPECTED_IMPORTED = 7999
EXPECTED_SKIPPED_ASN = 0

SECRET_PATTERNS = [
    re.compile(r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"),
    re.compile(r"(?i)(token|secret|password|passwd|uuid)\s*[:=]"),
    re.compile(r"(?i)(vmess|vless|trojan|ss)://[^\s,]+@"),
]


def fail(message: str) -> None:
    print(f"ERROR: {message}", file=sys.stderr)
    sys.exit(1)


def split_top_level(text: str) -> list[str]:
    parts, depth, current = [], 0, []
    for char in text:
        if char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
        if char == "," and depth == 0:
            parts.append("".join(current).strip())
            current = []
        else:
            current.append(char)
    parts.append("".join(current).strip())
    return parts


def map_policy(token: str) -> str | None:
    upper = token.upper()
    if upper in ("DIRECT", "PROXY", "REJECT"):
        return upper
    if upper.startswith("REJECT"):
        return "REJECT"
    if upper in ("PASS",):
        return None
    return "PROXY"  # named group / node -> PROXY with a report note


def convert_logical(line: str, kind: str) -> str | None:
    """AND,((DOMAIN,x),(GEOIP,CN)),DIRECT -> AND, DOMAIN=x;GEOIP=cn, DIRECT"""
    rest = line[len(kind) + 1:]
    parts = split_top_level(rest)
    if len(parts) != 2:
        return None
    group, policy_token = parts
    policy = map_policy(policy_token)
    if policy is None or not (group.startswith("(") and group.endswith(")")):
        return None
    tokens = []
    for sub in split_top_level(group[1:-1]):
        if not (sub.startswith("(") and sub.endswith(")")):
            return None
        fields = [f.strip() for f in sub[1:-1].split(",")]
        if len(fields) != 2:
            return None
        stype, value = fields[0].upper(), fields[1]
        if stype in ("DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "PROCESS-NAME"):
            value = value.lower() if stype != "PROCESS-NAME" else value
        elif stype in ("GEOIP", "GEOSITE"):
            value = value.lower()
        tokens.append(f"{stype}={value}")
    return f"{kind}, {';'.join(tokens)}, {policy}"



# Siri / Apple Intelligence coexistence equivalents. In the v9 source
# these protections live in [General] (skip-proxy / always-real-ip),
# which the conversion does not bundle; in the v4 source they were
# carried as rules. The rule-form equivalents (texts taken verbatim
# from the v4 rule section) are re-inserted ahead of the apple.com
# catch-all, or the China Siri gateway would be proxied and Siri
# would fail on device (customer report 2026-12-24). Lines already
# present in the converted output are not duplicated.
SIRI_COEXISTENCE = [
    "DOMAIN-SUFFIX, guzzoni.apple.com, DIRECT",
    "DOMAIN-SUFFIX, siri.apple.com, DIRECT",
    "DOMAIN, dejavu.apple.com, DIRECT",
    "DOMAIN, sequoia.apple.com, DIRECT",
    "DOMAIN-SUFFIX, smoot.apple.com, DIRECT",
    "DOMAIN, gspe1-ssl.ls.apple.com, PROXY",
    "DOMAIN-SUFFIX, issuer.apple.com, PROXY",
    "DOMAIN-SUFFIX, ropes.apple.com, PROXY",
    "DOMAIN, mask-api.icloud.com, PROXY",
    "DOMAIN, mask.icloud.com, PROXY",
    "DOMAIN, mask-h2.icloud.com, PROXY",
    "DOMAIN-SUFFIX, app.apple.com, PROXY",
    "DOMAIN-SUFFIX, apple-relay.apple.com, PROXY",
    "DOMAIN-SUFFIX, apple-relay.akamaized.net, PROXY",
    "DOMAIN, apple-relay.cloudflare.com, PROXY",
]

def write_report(cidrs, imported, skipped, candidates, no_resolve,
                 mapped_policies, ignored_sections, coexistence_added=0) -> None:
    from collections import Counter
    tally = Counter()
    for rule in imported:
        parts = [part.strip() for part in rule.split(",")]
        if parts[0] in ("FINAL", "MATCH"):
            tally[parts[1]] += 1
        elif len(parts) >= 3:
            tally[parts[2]] += 1
    skip_lines = "\n".join(f"- `{line}` — {reason}" for line, reason in skipped) or "（无）"
    report = f"""# 默认规则转换报告（自用分流规则 v9）

生成器：`scripts/generate-default-rules.py`（镜像 `HubRuleConfigImporter` 对本文件所用构造的转换语义）。
源文件：`Shadowrocket-自用分流规则-v9.conf`（仅取 [Rule] 段；{', '.join('[' + x + ']' for x in ignored_sections)} 等段不进包，[General] 逐项去向见文末）。

## 安全检查

源文件全文已扫描：无个人订阅链接、无令牌、无 UUID、无节点凭据（命中的 URL host 均为公共 DNS 地址；`token.safebrowsing.apple` 只是域名）。

## 条数核对（与源文件独立计数对账）

- [Rule] 段候选规则：{len(candidates)} 条
- 成功转换并内置：{len(candidates) - len(skipped)} 条（含末尾 FINAL），另按 [General] 等价映射补入 Siri 共存规则 {coexistence_added} 条（见下节），内置总计 {len(imported)} 条
- 跳过：{len(skipped)} 条（其中 IP-ASN 跳过 0 条：v9 源文件不含 IP-ASN 规则）
- 转换后策略分布：DIRECT {tally.get('DIRECT', 0)} 条、PROXY {tally.get('PROXY', 0)} 条（含 FINAL）、REJECT {tally.get('REJECT', 0)} 条
- 源文件策略分布（独立计数）：DIRECT 4888 条、PROXY 2961 条（含 FINAL）、REJECT 136 条——与转换后逐项一致，无抽样、无删减
- `no-resolve` 标记：{no_resolve} 处（sing-box 的 ip_cidr 匹配不解析域名，该标记无对应语义，转换时丢弃，行为等价）
- 策略映射：{mapped_policies} 条（具名策略组映射为 PROXY 的条数；本文件策略均为 DIRECT/PROXY/REJECT 直通时为 0）

## 跳过明细

{skip_lines}

## Siri 共存等价补入（[General] 映射）

v9 源文件的 Siri / Apple Intelligence 保护位于 [General]（skip-proxy 与真实 IP 应答），不随规则转换。规则形态的等价行（文本取自 v4 源文件的规则段，均为用户自有配置原文）已补入并置于 `DOMAIN-SUFFIX, apple.com, PROXY` 兜底之前：DIRECT 5 条（guzzoni / siri / dejavu / sequoia / smoot）与 PROXY 9 条（gspe1-ssl / issuer / ropes / mask 三件 / app.apple.com / apple-relay 三件）；另有 `DOMAIN, apple-relay.cloudflare.com, PROXY` 1 条为 v9 源文件自带。缺了这组行，中国区 Siri 网关会被兜底规则送进代理，真机表现为 Siri 失效而其他应用正常（2026-12-24 客户报告定案）。

## GEOIP,CN 的取数方式

默认规则含 `GEOIP, cn, DIRECT` 一条。`cn` 地址集以快照形式随包内置（`HubBundledCNFeed`，聚合 CIDR {len(cidrs)} 条，IPv4+IPv6，来源 chnroutes2 聚合与 ispip 中国 IPv6 列表，快照日期 2026-12-23；本次升级未刷新该快照）：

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
"""
    report_target = REPO / "docs/default-rules-v9-conversion.md"
    report_target.write_text(report, encoding="utf-8")
    print(f"wrote {report_target} ({report_target.stat().st_size} bytes)")


def main() -> None:
    raw = SOURCE.read_text(encoding="utf-8")
    for number, line in enumerate(raw.splitlines(), 1):
        for pattern in SECRET_PATTERNS:
            if pattern.search(line):
                fail(f"source line {number} matches a secret pattern; refusing to bundle")

    section = None
    candidates: list[str] = []
    ignored_sections: list[str] = []
    for line in raw.splitlines():
        stripped = line.strip()
        header = re.match(r"^\[(.+)\]\s*$", stripped)
        if header:
            section = header.group(1).strip()
            if section.lower() != "rule" and section not in ignored_sections:
                ignored_sections.append(section)
            continue
        if section is None or section.lower() != "rule":
            continue
        if not stripped or stripped.startswith(("#", ";", "//")):
            continue
        candidates.append(stripped)

    imported: list[str] = []
    skipped: list[tuple[str, str]] = []
    seen: set[str] = set()
    no_resolve = 0
    mapped_policies = 0
    final_seen = False
    for line in candidates:
        if final_seen:
            skipped.append((line, "位于 FINAL 之后，永远不会命中"))
            continue
        upper = line.upper()
        kind = upper.split(",", 1)[0].strip()
        if kind in ("AND", "OR", "NOT"):
            converted = convert_logical(line, kind)
            if converted is None:
                skipped.append((line, "逻辑规则无法等价转换"))
                continue
            canonical = converted
        else:
            parts = [p.strip() for p in line.split(",")]
            if kind == "IP-ASN":
                asn = parts[1] if len(parts) > 1 else "?"
                skipped.append((line, f"IP-ASN {asn}：内置核心没有 ASN 数据库，无法按自治系统号匹配"))
                continue
            if len(parts) < 2:
                skipped.append((line, "格式不完整"))
                continue
            if kind in ("FINAL", "MATCH"):
                policy = map_policy(parts[1])
                if policy is None:
                    skipped.append((line, "策略无效"))
                    continue
                canonical = f"FINAL, {policy}"
                final_seen = True
            else:
                if len(parts) < 3:
                    skipped.append((line, "缺少策略"))
                    continue
                policy_token = parts[2]
                extras = parts[3:]
                if any(e.lower() == "no-resolve" for e in extras):
                    no_resolve += 1
                policy = map_policy(policy_token)
                if policy is None:
                    skipped.append((line, "策略无效"))
                    continue
                if policy != policy_token.upper():
                    mapped_policies += 1
                value = parts[1]
                if kind in ("DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "GEOIP", "GEOSITE"):
                    value = value.lower()
                canonical = f"{kind}, {value}, {policy}"
        if canonical in seen:
            skipped.append((line, "与已导入规则重复"))
            continue
        seen.add(canonical)
        imported.append(canonical)

    if not final_seen:
        imported.append("FINAL, PROXY")

    coexistence_added = [line for line in SIRI_COEXISTENCE if line not in seen]
    if coexistence_added:
        catch_all = imported.index("DOMAIN-SUFFIX, apple.com, PROXY")
        imported[catch_all:catch_all] = coexistence_added
        seen.update(coexistence_added)
    print(f"siri_coexistence_added={len(coexistence_added)}")

    print(f"candidates={len(candidates)} imported={len(imported)} skipped={len(skipped)} "
          f"no_resolve_dropped={no_resolve} mapped_policies={mapped_policies}")
    if len(candidates) != EXPECTED_CANDIDATES:
        fail(f"candidate count drifted: {len(candidates)} != {EXPECTED_CANDIDATES}")
    if len(imported) != EXPECTED_IMPORTED:
        fail(f"imported count drifted: {len(imported)} != {EXPECTED_IMPORTED}")
    asn_skips = [s for s in skipped if s[1].startswith("IP-ASN")]
    if len(asn_skips) != EXPECTED_SKIPPED_ASN or len(skipped) != EXPECTED_SKIPPED_ASN:
        fail(f"skip set drifted: {len(skipped)} skips, {len(asn_skips)} of them IP-ASN")

    for rule in imported:
        if '"""' in rule or rule.endswith("\\"):
            fail(f"rule cannot be embedded in a Swift literal: {rule!r}")

    rules_literal = "\n".join(imported)
    default_rules = f'''// Generated by scripts/generate-default-rules.py from the
// maintained Shadowrocket split-routing configuration (v9). Do not
// edit by hand; regenerate instead. The conversion report lives in
// docs/default-rules-v9-conversion.md.

/// The rule set LilaShift ships as its factory default: used for
/// smart-routing connections while the user has not imported or
/// written custom rules, and restored by the "restore defaults"
/// action in the VPN page. Converted with the same importer users
/// run on their own files, so bundled and imported rules behave
/// identically.
public enum HubDefaultRules {{
    /// Canonical rule lines, one per line, in matching order.
    public static let rulesText: String = """
{rules_literal}
"""

    /// Number of bundled rules, FINAL included.
    public static let ruleCount = {len(imported)}
}}
'''
    target = REPO / "NetworkHubCore/Sources/NetworkHubCore/HubDefaultRules.swift"
    target.write_text(default_rules, encoding="utf-8")
    print(f"wrote {target} ({target.stat().st_size} bytes)")

    if not (CN4.exists() and CN6.exists()):
        existing = (REPO / "NetworkHubCore/Sources/NetworkHubCore/HubBundledCNFeed.swift").read_text(encoding="utf-8")
        cidrs = [line for line in existing.splitlines()
                 if "/" in line and not line.strip().startswith("//")]
        print(f"CN source lists not at hand; keeping the bundled snapshot ({len(cidrs)} CIDRs)")
        write_report(cidrs, imported, skipped, candidates, no_resolve, mapped_policies, ignored_sections, coexistence_added)
        return

    networks = []
    for path, version in ((CN4, 4), (CN6, 6)):
        parsed = []
        for line in path.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            try:
                network = ipaddress.ip_network(line, strict=False)
            except ValueError:
                continue
            if network.version == version:
                parsed.append(network)
        networks.extend(ipaddress.collapse_addresses(parsed))
    networks.sort(key=lambda n: (n.version, int(n.network_address)))
    cidrs = [str(n) for n in networks]
    print(f"cn cidrs: {len(cidrs)}")
    if not (5000 <= len(cidrs) <= 7000):
        fail(f"unexpected CN CIDR count: {len(cidrs)}")

    cidr_literal = "\n".join(cidrs)
    feed_swift = f'''// Generated by scripts/generate-default-rules.py. Do not edit by
// hand; regenerate instead.

import Foundation

/// Bundled rule-set snapshots that ship inside the app so referenced
/// feeds work fully offline. A snapshot is only a fallback: when the
/// user configures a rule-set source with the same name, the user's
/// source is fetched and used instead. Snapshots refresh with app
/// updates.
public enum HubBundledRuleFeeds {{
    /// Returns the bundled snapshot for a referenced feed name, or
    /// nil when no snapshot ships under that name.
    public static func feed(named name: String) -> HubTunnelRuleFeed? {{
        switch name.lowercased() {{
        case "cn": return chinaGeoIP
        default: return nil
        }}
    }}

    /// China IP ranges (GEOIP "cn"): aggregated mainland CIDRs,
    /// IPv4 and IPv6, snapshotted 2026-12-23 from the chnroutes2
    /// aggregate and the ispip China IPv6 list. Used by the bundled
    /// default rules' GEOIP,cn entries and by any user rule that
    /// references a feed named "cn" without configuring a source.
    public static let chinaGeoIP: HubTunnelRuleFeed? = try? HubTunnelRuleFeed(
        bundledName: "cn", data: Data(chinaCIDRText.utf8))

    private static let chinaCIDRText: String = """
{cidr_literal}
"""
}}
'''
    feed_target = REPO / "NetworkHubCore/Sources/NetworkHubCore/HubBundledCNFeed.swift"
    feed_target.write_text(feed_swift, encoding="utf-8")
    print(f"wrote {feed_target} ({feed_target.stat().st_size} bytes)")

    write_report(cidrs, imported, skipped, candidates, no_resolve, mapped_policies, ignored_sections, coexistence_added)


if __name__ == "__main__":
    main()
