// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum HubTunnelMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case rules, proxy, direct
    public var id: Self { self }
}

public enum HubTunnelConfigurationError: Error, LocalizedError {
    case unsupportedNode, unsafeTLS, missingNode, invalidRule(Int), invalidDomain(Int), invalidCandidates, invalidRuleFeed
    /// A single named parameter/field the converter cannot map. Carries
    /// the offending key so the message can name it instead of failing
    /// with a generic sentence.
    case unsupportedParameter(String)
    /// A transport the sing-box core has no implementation for
    /// (XHTTP/splitHTTP). Importing the node as sing-box JSON does not
    /// help here, and the message must not pretend it does.
    case unsupportedTransport(String)
    /// VLESS post-quantum encryption (mlkem768x25519plus). Only
    /// downstream sing-box forks implement it; the bundled upstream
    /// core does not, so the field cannot be passed through either.
    case unsupportedEncryption
    /// A protocol the bundled core does not implement at all.
    case unsupportedProtocol(String)
    /// The node chains through another proxy (detour/dialer-proxy).
    /// The tunnel refuses chained exits so routing and DNS stay
    /// consistent; this is a policy rejection, not a parse failure.
    case chainedProxy

    public var errorDescription: String? {
        switch self {
        case .unsupportedNode: "该节点的协议或格式当前隧道无法连接。"
        case .unsupportedParameter(let name): "节点带有无法转换的参数「\(name)」。可以把这个节点的 sing-box JSON outbound 单独导入（该路径会原样使用节点参数），或向服务商索取不带此参数的版本。"
        case .unsupportedTransport(let name): "节点使用了 \(name) 传输，当前隧道核心（sing-box）不支持，导入 sing-box JSON 也无法使用。请向服务商索取同一节点的 WebSocket、gRPC 或 TCP 版本。"
        case .unsupportedEncryption: "节点启用了 VLESS 新版加密（mlkem768x25519plus），当前隧道核心尚不支持。请向服务商索取 encryption 为 none 的普通版本节点。"
        case .unsupportedProtocol(let name): "\(name) 协议当前隧道核心不支持，请改用其他协议的节点。"
        case .chainedProxy: "节点配置了链式代理（前置代理），本隧道不启用链式出口，以保证路由与 DNS 一致。请使用该节点的直连版本。"
        case .unsafeTLS: "节点试图关闭证书校验或覆盖隧道的信任与路由设置，已拒绝。"
        case .missingNode: "请先为当前模式选择一个节点。"
        case .invalidRule(let index): "第 \(index) 条自定义规则无效。"
        case .invalidDomain(let index): "第 \(index) 条 DNS 过滤域名无效。"
        case .invalidCandidates: "自动优选需要选择 2 到 8 个不同的节点。"
        case .invalidRuleFeed: "规则来源缺失、类型不符或带有不支持的字段。"
        }
    }
}

public enum HubTunnelConfiguration {
    public static let ip4Address = "172.19.0.1"
    public static let ip6Address = "fdfe:dcba:9876::1"
    public static let dns4Address = "172.19.0.2"
    public static let dns6Address = "fdfe:dcba:9876::2"
    public static let mtu = 1280

    private static let criticalDomains = [
        "apple.com", "icloud.com", "icloud-content.com", "mzstatic.com", "wechat.com", "weixin.qq.com",
        "alipay.com", "tenpay.com", "unionpay.com", "icbc.com.cn", "boc.cn", "ccb.com", "abchina.com", "cmbchina.com"
    ]

    public static func make(
        mode: HubTunnelMode, node: HubNode?, dns: HubTunnelDNS = .https, customRules: String = "",
        filter: HubDNSFilter = HubDNSFilter(), automaticNodes: [HubNode] = [],
        directResolver: HubTunnelDNSProvider = .ali, proxyResolver: HubTunnelDNSProvider = .cloudflare,
        ruleFeeds: [HubTunnelRuleFeed] = [], presetFreeSubscriptionNodeIDs: Set<UUID> = []
    ) throws -> Data {
        var outbounds: [[String: Any]] = [["type": "direct", "tag": "direct",
            "domain_resolver": Self.bootstrapResolver]]
        // WireGuard converts to a sing-box endpoint, not an outbound;
        // it still carries the node tag and is referenced by routes and
        // urltest exactly like an outbound.
        var endpoints: [[String: Any]] = []
        func appendConverted(_ configured: [String: Any]) {
            if configured["type"] as? String == "wireguard" {
                endpoints.append(configured)
            } else {
                outbounds.append(configured)
            }
        }
        func origin(of candidate: HubNode) -> HubNodeOrigin {
            presetFreeSubscriptionNodeIDs.contains(candidate.id) ? .presetFreeSubscription : .userProvided
        }
        if mode != .direct {
            if automaticNodes.isEmpty {
                guard let node else { throw HubTunnelConfigurationError.missingNode }
                // A single node gets the same health checking the
                // automatic set gets: wrapped in a one-member
                // urltest with identical probe parameters. Without
                // it the core had no liveness signal for the only
                // outbound it had — a node (or the NAT state in
                // front of it) could die silently while the tunnel
                // kept reporting connected, and nothing in the core
                // ever probed it back to life. The node keeps its
                // own node-<id> tag (exactly like an automatic
                // candidate); "proxy" names the urltest wrapper, so
                // routes and the proxy DNS detour are unchanged.
                var configured = try outbound(node, origin: origin(of: node))
                let tag = "node-" + node.id.uuidString.lowercased()
                configured["tag"] = tag
                appendConverted(configured)
                outbounds.append([
                    "type": "urltest", "tag": "proxy", "outbounds": [tag],
                    "url": "https://www.gstatic.com/generate_204", "interval": "5m",
                    "idle_timeout": "30m", "tolerance": 100, "interrupt_exist_connections": false
                ])
            } else {
                let candidates = Set(automaticNodes.map(\.id))
                guard (2...8).contains(automaticNodes.count), candidates.count == automaticNodes.count else {
                    throw HubTunnelConfigurationError.invalidCandidates
                }
                let tags = automaticNodes.map { "node-" + $0.id.uuidString.lowercased() }
                for (candidate, tag) in zip(automaticNodes, tags) {
                    var configured = try outbound(candidate, origin: origin(of: candidate))
                    configured["tag"] = tag
                    appendConverted(configured)
                }
                outbounds.append([
                    "type": "urltest", "tag": "proxy", "outbounds": tags,
                    "url": "https://www.gstatic.com/generate_204", "interval": "5m",
                    "idle_timeout": "30m", "tolerance": 100, "interrupt_exist_connections": false
                ])
            }
        }
        let throughProxy = mode != .direct
        // Bootstrap resolves node domains and encrypted-DNS hostnames before
        // any proxy exists, so it must be reachable from a mainland network
        // with no tunnel: plain UDP to domestic anycast resolvers. The old
        // Cloudflare DoH bootstrap (1.1.1.1) is unreachable there, which left
        // the tunnel "connected" with every lookup dead.
        let bootstrap = udpResolver("bootstrap", server: "223.5.5.5")
        let bootstrapBackup = udpResolver("bootstrap-backup", server: "119.29.29.29")
        // Direct DNS also leaves without the proxy, so overseas providers
        // (blocked or reset on mainland networks) fall back to AliDNS here;
        // they remain available for proxy-dns, which travels via the node.
        let domesticDirect: HubTunnelDNSProvider = [.ali, .dnsPod].contains(directResolver) ? directResolver : .ali
        let directDNS = resolver("direct-dns", protocol: dns, provider: domesticDirect, detour: nil)
        let resolverName = throughProxy ? "proxy-dns" : "direct-dns"
        var servers = [bootstrap, bootstrapBackup, directDNS]
        if throughProxy {
            servers.append(resolver("proxy-dns", protocol: dns, provider: proxyResolver, detour: "proxy"))
        }
        var rules: [[String: Any]] = [
            ["action": "sniff"],
            ["protocol": "dns", "action": "hijack-dns"],
            ["ip_cidr": [dns4Address + "/32", dns6Address + "/128"], "port": 53, "action": "hijack-dns"]
        ]
        var finalOutbound = throughProxy ? "proxy" : "direct"
        var inlineRules: [[String: Any]] = []
        if mode == .rules {
            guard ruleFeeds.count <= 4, Set(ruleFeeds.map(\.name)).count == ruleFeeds.count else {
                throw HubTunnelConfigurationError.invalidRuleFeed
            }
            let custom = try HubTunnelCustomRule.parse(customRules)
            for rule in custom {
                for reference in rule.references
                where !ruleFeeds.contains(where: { $0.name == reference.name && $0.supports(reference.type) }) {
                    throw HubTunnelConfigurationError.invalidRuleFeed
                }
            }
            inlineRules = ruleFeeds.map(\.coreConfiguration)
            var grouped: [[String: Any]] = []
            for rule in custom where !rule.isFinal {
                if var last = grouped.last,
                   last["outbound"] as? String == (rule.policy == "reject" ? nil : rule.policy),
                   last["action"] as? String == (rule.policy == "reject" ? "reject" : nil),
                   var values = last[rule.kind] as? [String] {
                    values.append(rule.value)
                    last[rule.kind] = values
                    grouped[grouped.count - 1] = last
                } else {
                    grouped.append(rule.route)
                }
            }
            rules += grouped
            rules += [
                ["ip_is_private": true, "outbound": "direct"],
                [
                    "domain_suffix": criticalDomains + ["taobao.com", "tmall.com", "jd.com", "pinduoduo.com"],
                    "outbound": "direct"
                ]
            ]
            if let final = custom.last, final.isFinal {
                if final.policy == "reject" {
                    rules.append(["inbound": ["packet-flow"], "action": "reject"])
                } else {
                    finalOutbound = final.policy
                }
            }
        }
        var dnsRules = try filter.rules(resolver: resolverName, protected: criticalDomains)
        if mode == .rules {
            let directRule: [String: Any] = ["domain_suffix": criticalDomains, "action": "route", "server": "direct-dns"]
            dnsRules.insert(directRule, at: 0)
        }
        // Fallback chain for everything not matched above: evaluate the
        // primary and a domestic backup in parallel, prefer the primary's
        // successful answer, and use the backup when the primary fails or
        // times out (dead node, blocked DoH) instead of failing the lookup.
        // The backup query does leave directly; that is the price of DNS
        // that keeps working when the proxy path is broken.
        let fallbackServer = throughProxy ? "direct-dns" : "bootstrap-backup"
        dnsRules += [
            ["action": "evaluate", "server": resolverName, "tag": "primary", "timeout": "5s"],
            ["action": "evaluate", "server": fallbackServer, "tag": "fallback"],
            ["match_response": "primary", "response_rcode": 0, "action": "respond"],
            ["match_response": "fallback", "action": "respond"]
        ]
        var root: [String: Any] = [
            "inbounds": [[
                "type": "tun", "tag": "packet-flow", "mtu": mtu, "stack": "gvisor",
                "address": [ip4Address + "/30", ip6Address + "/126"],
                "auto_route": true, "dns_mode": "hijack",
                "dns_address": [dns4Address, dns6Address]
            ]],
            "outbounds": outbounds,
            // prefer_ipv4: on networks without IPv6 uplink, AAAA answers and
            // IPv6-first dials black-hole inside the tunnel; IPv4-first
            // keeps IPv6 available through the proxy without stalling.
            "dns": ["servers": servers, "final": resolverName, "rules": dnsRules,
                    "strategy": "prefer_ipv4", "cache_capacity": 256],
            "route": ["rules": rules, "final": finalOutbound, "rule_set": inlineRules,
                      "default_domain_resolver": Self.bootstrapResolver]
        ]
        if !endpoints.isEmpty { root["endpoints"] = endpoints }
        let data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
        // The 262,144-byte ceiling used to live here, but that is the
        // start-options inline limit, not a configuration limit: a
        // full 20,000-rule import legitimately generates ~389 KB.
        // Larger configurations reach the extension through the App
        // Group container (see HubTunnelTransport); only the
        // generated-size ceiling is enforced here.
        guard data.count <= HubTunnelTransport.generatedByteLimit else { throw HubError.tooLarge }
        return data
    }

    /// Measure the real generated configuration for a rule set before
    /// an import replaces the previous rules. Uses the caller's node
    /// and settings when available so the byte count is the actual
    /// connect-time size; rule-set feeds that still have to be
    /// downloaded are covered by a worst-case reserve (each feed is
    /// capped at `HubTunnelRuleFeed.byteLimit`, at most four feeds).
    /// Throws the same errors `make` would throw at connect time, so
    /// a rule set that cannot connect is rejected at import time.
    public static func capacityReport(
        customRules: String, filter: HubDNSFilter = HubDNSFilter(),
        node: HubNode?, automaticNodes: [HubNode] = [],
        dns: HubTunnelDNS = .https,
        directResolver: HubTunnelDNSProvider = .ali,
        proxyResolver: HubTunnelDNSProvider = .cloudflare,
        referenceFeedCount: Int = 0,
        sharedContainerAvailable: Bool,
        presetFreeSubscriptionNodeIDs: Set<UUID> = []
    ) throws -> HubRuleCapacityReport {
        let parsed = try HubTunnelCustomRule.parse(customRules)
        // Feeds are validated for presence at connect time; here each
        // referenced feed contributes its maximum inline size so the
        // report never under-states the final configuration.
        let feedReserve = min(max(0, referenceFeedCount), 4) * HubTunnelRuleFeed.byteLimit
        let isEstimate = node == nil && automaticNodes.isEmpty
        let effectiveNode = node ?? (automaticNodes.isEmpty ? placeholderNode : nil)
        // Reference rules would fail make() without their feeds; strip
        // only the reference check by generating with the reference
        // rules present but feeds represented by the reserve. To do
        // that without weakening make(), regenerate the rule text
        // without reference lines for sizing and add a per-rule
        // allowance plus the feed reserve back on top.
        let hasReferences = parsed.contains { !$0.references.isEmpty }
        let sizingRules = hasReferences
            ? customRules.split(whereSeparator: \.isNewline)
                .filter { line in
                    let type = line.split(separator: ",").first?
                        .trimmingCharacters(in: .whitespaces).uppercased() ?? ""
                    if ["RULE-SET", "GEOIP", "GEOSITE"].contains(type) { return false }
                    // Logical rules can embed references as
                    // TYPE=value sub-rules; they leave the sizing text
                    // for the same reason.
                    if ["AND", "OR", "NOT"].contains(type) {
                        return !line.contains("GEOIP=") && !line.contains("GEOSITE=")
                            && !line.contains("RULE-SET=")
                    }
                    return true
                }
                .joined(separator: "\n")
            : customRules
        let data = try make(
            mode: .rules, node: effectiveNode, dns: dns, customRules: sizingRules,
            filter: filter, automaticNodes: automaticNodes,
            directResolver: directResolver, proxyResolver: proxyResolver,
            presetFreeSubscriptionNodeIDs: presetFreeSubscriptionNodeIDs
        )
        // Each stripped reference rule re-enters the real config as a
        // grouped {"rule_set":[name],...} object; 96 bytes covers the
        // name (<=40) plus JSON scaffolding with room to spare.
        let referenceRuleBytes = parsed.filter { !$0.references.isEmpty }.count * 96
        let generated = data.count + feedReserve + referenceRuleBytes
        return HubRuleCapacityReport(
            ruleCount: parsed.count,
            rulesTextBytes: customRules.utf8.count,
            generatedBytes: generated,
            feedReserveBytes: feedReserve,
            isEstimate: isEstimate || hasReferences,
            delivery: HubTunnelTransport.delivery(
                configurationBytes: generated,
                sharedContainerAvailable: sharedContainerAvailable
            )
        )
    }

    /// Minimal valid node used only to size a configuration when the
    /// user has not selected one yet. Never connected to.
    private static var placeholderNode: HubNode {
        HubNode(
            name: "capacity-check", scheme: "trojan", host: "example.test",
            port: 443, format: .uri,
            configuration: "trojan://capacity-check@example.test:443"
        )
    }

    /// Domain resolution for outbound server names: domestic UDP bootstrap,
    /// IPv4-first, bounded so a dead resolver fails fast instead of hanging
    /// every connection attempt.
    static let bootstrapResolver: [String: Any] = [
        "server": "bootstrap", "strategy": "prefer_ipv4", "timeout": "5s"
    ]

    private static func udpResolver(_ tag: String, server: String) -> [String: Any] {
        ["type": "udp", "tag": tag, "server": server, "server_port": 53]
    }

    private static func resolver(
        _ tag: String, protocol proto: HubTunnelDNS, provider: HubTunnelDNSProvider, detour: String?
    ) -> [String: Any] {
        let host = provider.hostname(for: proto)
        // Well-known anycast addresses avoid a bootstrap lookup (and its
        // possible pollution) for the encrypted endpoint itself; TLS still
        // verifies against the provider hostname via server_name.
        let address: String? = switch provider {
        case .cloudflare: "1.1.1.1"
        case .google: "8.8.8.8"
        case .quad9: "9.9.9.9"
        case .adGuard: "94.140.14.14"
        case .ali, .dnsPod: nil
        }
        var result: [String: Any] = [
            "type": proto.rawValue, "tag": tag, "server": address ?? host,
            "server_port": proto == .https ? 443 : 853, "tls": ["server_name": host]
        ]
        if proto == .https { result["path"] = "/dns-query" }
        if address == nil { result["domain_resolver"] = "bootstrap" }
        result["detour"] = detour
        return result
    }

    /// Feed names referenced by GEOIP/GEOSITE/RULE-SET rules in a
    /// rule text, including references embedded in logical rules.
    /// Used at connect time to attach bundled feeds (e.g. the
    /// built-in China GEOIP set) the user has not configured a
    /// source for.
    public static func referencedFeedNames(in customRules: String) -> [String] {
        guard let parsed = try? HubTunnelCustomRule.parse(customRules) else { return [] }
        var names: [String] = []
        for rule in parsed {
            for reference in rule.references where !names.contains(reference.name) {
                names.append(reference.name)
            }
        }
        return names
    }

    /// Import-time conversion check for one node: nil when the node can
    /// be converted into a tunnel configuration, otherwise the Chinese
    /// explanation (naming the offending parameter where known) that the
    /// connect path would surface later. Import flows run this over the
    /// parsed nodes so an unusable node is flagged on arrival instead of
    /// when the user first taps Connect. `origin` carries the one scoped
    /// policy exception (see `HubNodeOrigin`); it defaults to the strict
    /// user-provided treatment.
    public static func conversionIssue(for node: HubNode, origin: HubNodeOrigin = .userProvided) -> String? {
        do {
            _ = try outbound(node, origin: origin)
            return nil
        } catch let error as HubTunnelConfigurationError {
            return error.errorDescription
        } catch {
            return HubTunnelConfigurationError.unsupportedNode.errorDescription
        }
    }

    private static func outbound(_ node: HubNode, origin: HubNodeOrigin) throws -> [String: Any] {
        let allowed = ["vless", "vmess", "trojan", "shadowsocks", "hysteria2", "tuic", "socks", "http",
                       "anytls", "wireguard", "ssh"]
        var result: [String: Any]
        switch node.format {
        case .singBox:
            guard let raw = try JSONSerialization.jsonObject(with: Data(node.configuration.utf8)) as? [String: Any],
                  let type = raw["type"] as? String else {
                throw HubTunnelConfigurationError.unsupportedNode
            }
            // Hysteria v1 gets the same named refusal the URI
            // path gives, instead of the generic unsupportedNode
            // every other unknown type receives.
            if type == "hysteria" {
                throw HubTunnelConfigurationError.unsupportedProtocol("Hysteria v1")
            }
            // The bundled core is built without the sing-naive
            // module, so a NaiveProxy outbound would fail inside
            // the core; refuse it by name at conversion time.
            if type == "naive" {
                throw HubTunnelConfigurationError.unsupportedProtocol("NaiveProxy")
            }
            guard allowed.contains(type) else {
                throw HubTunnelConfigurationError.unsupportedProtocol(type)
            }
            if type == "wireguard" {
                // Endpoints carry the server in the first peer, not in
                // top-level server/server_port fields.
                let peer = (raw["peers"] as? [[String: Any]])?.first
                guard peer?["address"] as? String == node.host,
                      HubSubscriptionParser.port(peer?["port"]) == Int(node.port) else {
                    throw HubTunnelConfigurationError.unsupportedNode
                }
            } else {
                guard raw["server"] as? String == node.host,
                      HubSubscriptionParser.port(raw["server_port"]) == Int(node.port) else {
                    throw HubTunnelConfigurationError.unsupportedNode
                }
                // The raw outbound is passed through untouched below, so
                // reject here the two shapes the core would otherwise
                // fail on at start with an opaque error: XHTTP transports
                // (not implemented by sing-box at all) and VLESS
                // post-quantum encryption (downstream forks only).
                if let transport = raw["transport"] as? [String: Any],
                   let kind = (transport["type"] as? String)?.lowercased(),
                   ["xhttp", "splithttp"].contains(kind) {
                    throw HubTunnelConfigurationError.unsupportedTransport("XHTTP")
                }
                if type == "vless", let encryption = raw["encryption"] as? String,
                   !encryption.isEmpty, encryption.lowercased() != "none" {
                    throw HubTunnelConfigurationError.unsupportedEncryption
                }
            }
            result = raw
        case .uri:
            result = try uriOutbound(node, origin: origin)
        case .clash:
            result = try clashOutbound(node, origin: origin)
        }
        if result["detour"] != nil { throw HubTunnelConfigurationError.chainedProxy }
        let isWireGuard = result["type"] as? String == "wireguard"
        if isWireGuard {
            guard result["system"] as? Bool != true,
                  (result["listen_port"] as? Int ?? 0) == 0 else {
                throw HubTunnelConfigurationError.unsupportedParameter("system/listen_port")
            }
            let addresses = (result["address"] as? [String]) ?? (result["address"] as? String).map { [$0] } ?? []
            guard !addresses.isEmpty else { throw HubTunnelConfigurationError.unsupportedParameter("address") }
            result["address"] = try addresses.map { raw -> String in
                let address = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                let v6 = address.contains(":")
                let prefix = address.contains("/") ? address : address + (v6 ? "/128" : "/32")
                guard HubTunnelCustomRule.validCIDR(prefix, ipv6: v6) else {
                    throw HubTunnelConfigurationError.unsupportedParameter("address")
                }
                return prefix
            }
        }
        let blocked = ["domain_resolver", "bind_interface", "inet4_bind_address", "inet6_bind_address",
                       "routing_mark", "network_namespace", "netns"]
        if blocked.contains(where: { result[$0] != nil }) {
            // Peer resolution for a WireGuard endpoint is governed by
            // the route's default resolver; a stored domain_resolver on
            // the endpoint is dropped, not treated as an override.
            if isWireGuard, blocked.allSatisfy({ $0 == "domain_resolver" || result[$0] == nil }) {
                result.removeValue(forKey: "domain_resolver")
            } else {
                throw HubTunnelConfigurationError.unsafeTLS
            }
        }
        if let options = result["tls"] {
            guard let tls = options as? [String: Any] else {
                throw HubTunnelConfigurationError.unsupportedParameter("tls")
            }
            let untrusted = ["certificate", "certificate_path", "certificate_provider", "certificate_public_key_sha256",
                             "client_certificate", "client_certificate_path", "client_key", "client_key_path",
                             "spoof", "spoof_method", "kernel_rx", "kernel_tx"]
            // The single scoped exception to the insecure refusal: a
            // Hysteria2 node owned by the built-in free subscription
            // may keep tls.insecure (its servers use self-signed
            // certificates; see HubNodeOrigin). The certificate
            // override keys below stay refused for every source.
            let presetHy2Insecure = origin == .presetFreeSubscription
                && result["type"] as? String == "hysteria2"
                && tls["insecure"] as? Bool == true
            guard (tls["insecure"] as? Bool != true || presetHy2Insecure),
                  !untrusted.contains(where: { tls[$0] != nil }),
                  (tls["ech"] as? [String: Any])?["config_path"] == nil else {
                throw HubTunnelConfigurationError.unsafeTLS
            }
        }
        // Reality requires uTLS in sing-box, while Xray generators treat
        // the fingerprint as optional (Xray defaults to chrome). Fill
        // the industry default instead of rejecting the node.
        if var tls = result["tls"] as? [String: Any],
           let reality = tls["reality"] as? [String: Any], reality["enabled"] as? Bool == true {
            var utls = tls["utls"] as? [String: Any] ?? [:]
            if utls["enabled"] as? Bool != true {
                utls["enabled"] = true
                if (utls["fingerprint"] as? String)?.isEmpty != false { utls["fingerprint"] = "chrome" }
                tls["utls"] = utls
                result["tls"] = tls
            }
        }
        result["tag"] = "proxy"
        if !isWireGuard { result["domain_resolver"] = bootstrapResolver }
        return result
    }

    private static func uriOutbound(_ node: HubNode, origin: HubNodeOrigin) throws -> [String: Any] {
        _ = try HubSubscriptionParser.parseURI(node.configuration)
        if node.scheme == "vmess", let payload = node.configuration.components(separatedBy: "://").last,
           !payload.contains("@"), let data = HubSubscriptionParser.base64(payload) {
            return try vmessJSONOutbound(node, data: data)
        }
        guard let url = URLComponents(string: node.configuration) else { throw HubTunnelConfigurationError.unsupportedNode }
        var options: [String: String] = [:]
        for option in url.queryItems ?? [] { options[option.name.lowercased()] = option.value ?? "" }
        // Set when the scoped preset allowance below consumed an
        // insecure flag for a Hysteria2 node; the hy2 branch then
        // writes it into the TLS block as sing-box's `insecure`.
        var presetInsecure = false
        for insecureKey in ["allowinsecure", "allow_insecure", "insecure"] {
            if options.removeValue(forKey: insecureKey).map({ $0 != "0" && $0.lowercased() != "false" }) == true {
                // Scoped allowance (see HubNodeOrigin): only the
                // built-in free subscription's Hysteria2 nodes may
                // keep the flag. Every other scheme and every other
                // source keeps the refusal, exactly as before.
                guard origin == .presetFreeSubscription, ["hysteria2", "hy2"].contains(node.scheme) else {
                    throw HubTunnelConfigurationError.unsafeTLS
                }
                presetInsecure = true
            }
        }
        var result: [String: Any] = ["server": node.host, "server_port": Int(node.port)]
        switch node.scheme {
        case "vless":
            guard let user = url.user, UUID(uuidString: user) != nil else {
                throw HubTunnelConfigurationError.unsupportedParameter("uuid")
            }
            // Xray's post-quantum VLESS encryption is not implemented
            // by the bundled upstream sing-box core (only downstream
            // forks carry it), so it gets its own explanation instead
            // of the generic leftover-parameter failure.
            let encryption = options.removeValue(forKey: "encryption") ?? ""
            if !encryption.isEmpty, encryption.lowercased() != "none" {
                if encryption.lowercased().hasPrefix("mlkem768x25519plus") {
                    throw HubTunnelConfigurationError.unsupportedEncryption
                }
                throw HubTunnelConfigurationError.unsupportedParameter("encryption")
            }
            result["type"] = "vless"
            result["uuid"] = user
            result["flow"] = options.removeValue(forKey: "flow")
            result["packet_encoding"] = try packetEncoding(&options)
            result["tls"] = try tls(&options, defaultEnabled: false)
            result["transport"] = try transport(&options)
        case "vmess":
            // Xray-style vmess://uuid@host:port?encryption=auto&security=tls&
            // type=ws&host=...&path=... (the base64 JSON form is handled
            // before this switch). This form previously had no conversion
            // at all and always failed as unsupported.
            guard let user = url.user, UUID(uuidString: user) != nil, url.password == nil else {
                throw HubTunnelConfigurationError.unsupportedParameter("uuid")
            }
            let cipher = options.removeValue(forKey: "encryption") ?? "auto"
            guard ["auto", "none", "zero", "aes-128-cfb", "aes-128-gcm", "chacha20-poly1305"].contains(cipher) else {
                throw HubTunnelConfigurationError.unsupportedParameter("encryption")
            }
            result["type"] = "vmess"
            result["uuid"] = user
            result["security"] = cipher
            // `aid` is the v2rayN / standard share-link name
            // for the same field (and the name HubShareLink
            // itself exports); leaving it unconsumed made the
            // leftover check reject every alterId>0 VMess
            // link — including LilaShift's own exports. Both
            // spellings are always consumed; `alterid` wins
            // when both are present.
            let alterRaw = options.removeValue(forKey: "alterid")
                ?? options.removeValue(forKey: "aid")
            if alterRaw != nil { options.removeValue(forKey: "aid") }
            if let alter = alterRaw {
                // A malformed alterId falls back to the protocol
                // default (0) instead of sinking the whole node.
                if let value = Int(alter), (0...65_535).contains(value) {
                    result["alter_id"] = value
                }
            }
            result["packet_encoding"] = try packetEncoding(&options)
            result["tls"] = try tls(&options, defaultEnabled: false)
            result["transport"] = try transport(&options)
        case "trojan":
            guard let password = url.user, !password.isEmpty, url.password == nil else {
                throw HubTunnelConfigurationError.unsupportedParameter("password")
            }
            result["type"] = "trojan"
            result["password"] = password
            if options["sni"] == nil { options["sni"] = options.removeValue(forKey: "peer") }
            else { options.removeValue(forKey: "peer") }
            result["tls"] = try tls(&options, defaultEnabled: true)
            result["transport"] = try transport(&options)
        case "hysteria2", "hy2":
            guard let password = url.user, !password.isEmpty, url.password == nil else {
                throw HubTunnelConfigurationError.unsupportedParameter("password")
            }
            result["type"] = "hysteria2"
            result["password"] = password
            result["tls"] = try tls(&options, defaultEnabled: true)
            if presetInsecure, var tls = result["tls"] as? [String: Any] {
                // sing-box spells the allowance `insecure` on the TLS
                // block (allowInsecure in client terms). The scoped
                // post-check in outbound() lets it through for this
                // source and protocol only.
                tls["insecure"] = true
                result["tls"] = tls
            }
            if let obfs = options.removeValue(forKey: "obfs"), obfs == "salamander",
               let password = options.removeValue(forKey: "obfs-password"), !password.isEmpty {
                result["obfs"] = ["type": obfs, "password": password]
            } else if url.queryItems?.contains(where: { $0.name.lowercased() == "obfs" }) == true {
                // An obfs type other than salamander (or a missing
                // obfs password) cannot be honoured by the core;
                // connecting without it would fail at the server,
                // so refuse by name instead of silently dropping it.
                throw HubTunnelConfigurationError.unsupportedParameter("obfs")
            }
            // Port hopping (v2rayN "mports", sing-box style "ports"):
            // "443,8443,20000-30000" -> server_ports + hop interval.
            if let ports = options.removeValue(forKey: "mports") ?? options.removeValue(forKey: "ports") {
                let ranges = ports.split(separator: ",").map { part -> String in
                    let trimmed = part.trimmingCharacters(in: .whitespaces)
                    return trimmed.replacingOccurrences(of: "-", with: ":")
                }.filter { !$0.isEmpty }
                if !ranges.isEmpty { result["server_ports"] = ranges }
                if let hop = options.removeValue(forKey: "hop-interval") ?? options.removeValue(forKey: "hopinterval"),
                   let duration = singBoxDuration(hop) {
                    result["hop_interval"] = duration
                }
            }
            // Bandwidth caps arrive as plain Mbps numbers.
            if let up = options.removeValue(forKey: "up"), let value = Int(up), value > 0 {
                result["up_mbps"] = value
            }
            if let down = options.removeValue(forKey: "down"), let value = Int(down), value > 0 {
                result["down_mbps"] = value
            }
        case "tuic":
            guard let user = url.user, UUID(uuidString: user) != nil else {
                throw HubTunnelConfigurationError.unsupportedParameter("uuid")
            }
            guard let password = url.password, !password.isEmpty else {
                throw HubTunnelConfigurationError.unsupportedParameter("password")
            }
            result["type"] = "tuic"
            result["uuid"] = user
            result["password"] = password
            result["tls"] = try tls(&options, defaultEnabled: true)
            result["congestion_control"] = options.removeValue(forKey: "congestion_control")
            result["udp_relay_mode"] = options.removeValue(forKey: "udp_relay_mode")
        case "socks", "socks5", "socks4", "http", "https":
            result["type"] = node.scheme.hasPrefix("socks") ? "socks" : "http"
            if node.scheme == "socks4" {
                // sing-box's socks outbound speaks version 4;
                // the scheme was importable but had no conversion
                // branch, so SOCKS4 nodes imported fine and then
                // failed at connect time with a generic error.
                result["version"] = "4"
            } else if node.scheme.hasPrefix("socks") {
                result["version"] = "5"
            }
            result["username"] = url.user
            result["password"] = url.password
            if node.scheme == "https" { result["tls"] = try tls(&options, defaultEnabled: true) }
        case "ss", "shadowsocks":
            result["type"] = "shadowsocks"
            let credentials = try shadowsocksCredentials(node.configuration)
            result["method"] = credentials.0
            result["password"] = credentials.1
            if let plugin = options.removeValue(forKey: "plugin") {
                let converted = try shadowsocksPlugin(plugin)
                result["plugin"] = converted.0
                result["plugin_opts"] = converted.1
            }
        case "anytls":
            guard let password = url.user, !password.isEmpty, url.password == nil else {
                throw HubTunnelConfigurationError.unsupportedParameter("password")
            }
            result["type"] = "anytls"
            result["password"] = password
            result["tls"] = try tls(&options, defaultEnabled: true)
            // Idle-session tuning arrives either hyphenated or
            // underscored, with Go-style duration values ("30s") or
            // bare second counts; normalize to sing-box durations.
            // A malformed value drops the tuning (the core default
            // applies) instead of sinking the whole node.
            for key in ["idle_session_check_interval", "idle_session_timeout"] {
                let hyphenated = key.replacingOccurrences(of: "_", with: "-")
                if let raw = options.removeValue(forKey: key) ?? options.removeValue(forKey: hyphenated),
                   let duration = singBoxDuration(raw) {
                    result[key] = duration
                }
            }
            if let raw = options.removeValue(forKey: "min_idle_session")
                ?? options.removeValue(forKey: "min-idle-session"),
               let value = Int(raw), value >= 0 {
                result["min_idle_session"] = value
            }
        case "ssh":
            guard let user = url.user, !user.isEmpty else {
                throw HubTunnelConfigurationError.unsupportedParameter("user")
            }
            result["type"] = "ssh"
            result["user"] = user
            result["password"] = url.password
            if let privateKey = options.removeValue(forKey: "privatekey"), !privateKey.isEmpty {
                result["private_key"] = privateKey
            }
            if let passphrase = options.removeValue(forKey: "passphrase"), !passphrase.isEmpty {
                result["private_key_passphrase"] = passphrase
            }
        case "naive", "naive+https", "naive+quic":
            // The bundled core is built without the sing-naive
            // module (it is not in the tunnel core's module graph),
            // so the node can be imported and labelled but not run.
            throw HubTunnelConfigurationError.unsupportedProtocol("NaiveProxy")
        case "wireguard", "wg":
            result = try wireguardEndpoint(node, url: url, options: &options)
        case "ssr":
            throw HubTunnelConfigurationError.unsupportedProtocol("SSR（ShadowsocksR）")
        case "hysteria":
            throw HubTunnelConfigurationError.unsupportedProtocol("Hysteria v1")
        default:
            throw HubTunnelConfigurationError.unsupportedNode
        }
        // Tolerance-first: query parameters the converter does not
        // consume are client-local hints or fields with no sing-box
        // equivalent. They no longer sink the node; the ignored names
        // are surfaced separately by conversionWarnings(for:).
        return result
    }

    /// wireguard://privatekey@host:port?publickey=…&address=10.0.0.2/32
    /// (the Xray/wg share-link form) -> sing-box WireGuard endpoint.
    /// The endpoint dictionary is routed into the configuration's
    /// "endpoints" array by make(), not "outbounds".
    private static func wireguardEndpoint(
        _ node: HubNode, url: URLComponents, options: inout [String: String]
    ) throws -> [String: Any] {
        guard let privateKey = url.user, !privateKey.isEmpty, url.password == nil,
              let keyData = HubSubscriptionParser.base64(privateKey), keyData.count == 32 else {
            throw HubTunnelConfigurationError.unsupportedParameter("privatekey")
        }
        guard let publicKey = options.removeValue(forKey: "publickey"), !publicKey.isEmpty,
              HubSubscriptionParser.base64(publicKey)?.count == 32 else {
            throw HubTunnelConfigurationError.unsupportedParameter("publickey")
        }
        guard let address = options.removeValue(forKey: "address"), !address.isEmpty else {
            throw HubTunnelConfigurationError.unsupportedParameter("address")
        }
        // A "dns" hint in the link names the resolver the generator
        // used inside the WG interface; the tunnel's own DNS policy
        // governs resolution, so the hint is consumed and dropped.
        options.removeValue(forKey: "dns")
        var peer: [String: Any] = [
            "address": node.host, "port": Int(node.port), "public_key": publicKey,
            "allowed_ips": ["0.0.0.0/0", "::/0"]
        ]
        if let preshared = options.removeValue(forKey: "presharedkey"), !preshared.isEmpty {
            guard HubSubscriptionParser.base64(preshared)?.count == 32 else {
                throw HubTunnelConfigurationError.unsupportedParameter("presharedkey")
            }
            peer["pre_shared_key"] = preshared
        }
        if let reserved = options.removeValue(forKey: "reserved"), !reserved.isEmpty {
            let bytes = reserved.split(separator: ",").map { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard bytes.count == 3, bytes.allSatisfy({ $0 != nil && (0...255).contains($0!) }) else {
                throw HubTunnelConfigurationError.unsupportedParameter("reserved")
            }
            peer["reserved"] = bytes.map { $0! }
        }
        if let keepalive = options.removeValue(forKey: "keepalive"), !keepalive.isEmpty {
            guard let value = Int(keepalive), (0...65535).contains(value) else {
                throw HubTunnelConfigurationError.unsupportedParameter("keepalive")
            }
            peer["persistent_keepalive_interval"] = value
        }
        var result: [String: Any] = [
            "type": "wireguard",
            "address": address.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) },
            "private_key": privateKey,
            "peers": [peer]
        ]
        if let mtu = options.removeValue(forKey: "mtu"), !mtu.isEmpty {
            guard let value = Int(mtu), (576...9000).contains(value) else {
                throw HubTunnelConfigurationError.unsupportedParameter("mtu")
            }
            result["mtu"] = value
        }
        return result
    }

    /// Bare second counts become "Ns"; values already carrying a Go
    /// duration unit pass through. Anything else returns nil.
    static func singBoxDuration(_ raw: String) -> String? {
        if let value = Int(raw), value >= 0 { return "\(value)s" }
        let units = ["ns", "us", "µs", "ms", "s", "m", "h"]
        guard let unit = units.first(where: { raw.hasSuffix($0) }),
              Double(String(raw.dropLast(unit.count))) != nil else { return nil }
        return raw
    }

    static func tls(_ options: inout [String: String], defaultEnabled: Bool) throws -> [String: Any]? {
        // spiderX is an Xray-client-only Reality crawling hint with no
        // sing-box equivalent; it does not change the handshake, so it
        // is consumed and dropped instead of failing the conversion.
        options.removeValue(forKey: "spx")
        let security = options.removeValue(forKey: "security")?.lowercased() ?? (defaultEnabled ? "tls" : "none")
        if security == "none", !defaultEnabled { return nil }
        guard ["tls", "reality"].contains(security) else {
            throw HubTunnelConfigurationError.unsupportedParameter("security")
        }
        var value: [String: Any] = ["enabled": true]
        value["server_name"] = options.removeValue(forKey: "sni")
        if let fingerprint = options.removeValue(forKey: "fp") {
            value["utls"] = ["enabled": true, "fingerprint": fingerprint]
        }
        if let alpn = options.removeValue(forKey: "alpn") { value["alpn"] = alpn.split(separator: ",").map(String.init) }
        if security == "reality", let publicKey = options.removeValue(forKey: "pbk"),
           let keyBytes = HubSubscriptionParser.base64(publicKey), keyBytes.count == 32 {
            let key = keyBytes.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .trimmingCharacters(in: CharacterSet(charactersIn: "="))
            value["reality"] = ["enabled": true, "public_key": key, "short_id": options.removeValue(forKey: "sid") ?? ""]
        } else if security == "reality" { throw HubTunnelConfigurationError.unsupportedParameter("pbk") }
        return value
    }

    static func transport(_ options: inout [String: String]) throws -> [String: Any]? {
        let kind = options.removeValue(forKey: "type")?.lowercased() ?? "tcp"
        switch kind {
        case "tcp", "raw":
            // An Xray TCP "http" camouflage header has no sing-box
            // equivalent; refuse it by name rather than connecting
            // with a handshake the server does not expect.
            guard ["none", ""].contains(options.removeValue(forKey: "headertype") ?? "") else {
                throw HubTunnelConfigurationError.unsupportedParameter("headerType")
            }
            return nil
        case "ws":
            var value: [String: Any] = ["type": "ws", "path": options.removeValue(forKey: "path") ?? "/"]
            if let host = options.removeValue(forKey: "host") { value["headers"] = ["Host": host] }
            if let early = options.removeValue(forKey: "maxearlydata") {
                if let count = Int(early), (0...65_535).contains(count) {
                    value["max_early_data"] = count
                    value["early_data_header_name"] = options.removeValue(forKey: "earlydataheadername")
                        ?? "Sec-WebSocket-Protocol"
                } else {
                    options.removeValue(forKey: "earlydataheadername")
                }
            } else {
                options.removeValue(forKey: "earlydataheadername")
            }
            return value
        case "grpc":
            // Xray marks its gRPC mode explicitly; "gun" is the only
            // mode sing-box implements, "multi" has no equivalent.
            if let mode = options.removeValue(forKey: "mode"), !mode.isEmpty, mode.lowercased() != "gun" {
                throw HubTunnelConfigurationError.unsupportedParameter("mode=\(mode)")
            }
            return ["type": "grpc", "service_name": options.removeValue(forKey: "servicename") ?? ""]
        case "httpupgrade":
            var value: [String: Any] = ["type": "httpupgrade", "path": options.removeValue(forKey: "path") ?? "/"]
            if let host = options.removeValue(forKey: "host") { value["host"] = host }
            return value
        case "http", "h2":
            var value: [String: Any] = ["type": "http", "path": options.removeValue(forKey: "path") ?? "/"]
            if let host = options.removeValue(forKey: "host") { value["host"] = host.split(separator: ",").map(String.init) }
            return value
        case "xhttp", "splithttp":
            throw HubTunnelConfigurationError.unsupportedTransport("XHTTP")
        default: throw HubTunnelConfigurationError.unsupportedParameter("type=\(kind)")
        }
    }

    static func packetEncoding(_ options: inout [String: String]) throws -> String? {
        guard let value = options.removeValue(forKey: "packetencoding")?.lowercased() else { return nil }
        // An unrecognized encoding hint falls back to the core
        // default instead of sinking the node.
        guard ["xudp", "packetaddr"].contains(value) else { return nil }
        return value
    }

    /// SIP003 plugin string from an ss URI ("obfs-local;obfs=http;obfs-host=x"
    /// or "v2ray-plugin;mode=websocket;host=x;path=/ws;tls"). sing-box ships
    /// both plugins; anything else stays rejected instead of silently
    /// connecting without the obfuscation the server expects.
    static func shadowsocksPlugin(_ raw: String) throws -> (String, String?) {
        let parts = raw.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        guard let name = parts.first?.lowercased(), ["obfs-local", "v2ray-plugin"].contains(name) else {
            // An unknown plugin changes the wire format; connecting
            // without it would fail at the server, so refuse by name.
            throw HubTunnelConfigurationError.unsupportedParameter("plugin")
        }
        let opts = parts.dropFirst().joined(separator: ";")
        return (name, opts.isEmpty ? nil : opts)
    }

    private static func shadowsocksCredentials(_ raw: String) throws -> (String, String) {
        let payload = String(raw[(raw.range(of: "://")?.upperBound ?? raw.endIndex)...])
        let base = String(payload.prefix(while: { $0 != "#" }))
        let credentials: String?
        if base.contains("@"), let parts = URLComponents(string: raw), let user = parts.user {
            if let password = parts.password { credentials = user + ":" + password }
            else { credentials = HubSubscriptionParser.base64(user).flatMap { String(data: $0, encoding: .utf8) } }
        } else {
            let decoded = HubSubscriptionParser.base64(base).flatMap { String(data: $0, encoding: .utf8) }
            credentials = decoded?.lastIndex(of: "@").flatMap { at in decoded.map { String($0[..<at]) } }
        }
        guard let credentials, let colon = credentials.firstIndex(of: ":"), colon != credentials.startIndex,
              colon < credentials.index(before: credentials.endIndex) else {
            throw HubTunnelConfigurationError.unsupportedNode
        }
        return (String(credentials[..<colon]), String(credentials[credentials.index(after: colon)...]))
    }
}
