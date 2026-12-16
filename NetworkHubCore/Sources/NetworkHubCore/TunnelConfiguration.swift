// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum HubTunnelMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case rules, proxy, direct
    public var id: Self { self }
}

public enum HubTunnelConfigurationError: Error, LocalizedError {
    case unsupportedNode, unrecognizedParameter, unsafeTLS, missingNode, invalidRule(Int), invalidDomain(Int), invalidCandidates, invalidRuleFeed

    public var errorDescription: String? {
        switch self {
        case .unsupportedNode: "This node format cannot be connected by the current tunnel build."
        case .unrecognizedParameter: "The node uses connection options that cannot be safely converted. Import its sing-box JSON outbound."
        case .unsafeTLS: "The node attempts to disable verification or override the tunnel’s trust and routing settings."
        case .missingNode: "Select a node for this proxy mode."
        case .invalidRule(let index): "Invalid custom rule at entry \(index)."
        case .invalidDomain(let index): "Invalid DNS filtering domain at entry \(index)."
        case .invalidCandidates: "Select two to eight distinct nodes for automatic routing."
        case .invalidRuleFeed: "A rule feed is missing, has the wrong rule type, or uses unsupported source fields."
        }
    }
}

public enum HubTunnelConfiguration {
    public static let ip4Address = "172.19.0.1"
    public static let ip6Address = "fdfe:dcba:9876::1"
    public static let dns4Address = "172.19.0.2"
    public static let dns6Address = "fdfe:dcba:9876::2"
    public static let mtu = 1500

    private static let criticalDomains = [
        "apple.com", "icloud.com", "icloud-content.com", "mzstatic.com", "wechat.com", "weixin.qq.com",
        "alipay.com", "tenpay.com", "unionpay.com", "icbc.com.cn", "boc.cn", "ccb.com", "abchina.com", "cmbchina.com"
    ]

    public static func make(
        mode: HubTunnelMode, node: HubNode?, dns: HubTunnelDNS = .https, customRules: String = "",
        filter: HubDNSFilter = HubDNSFilter(), automaticNodes: [HubNode] = [],
        directResolver: HubTunnelDNSProvider = .cloudflare, proxyResolver: HubTunnelDNSProvider = .cloudflare,
        ruleFeeds: [HubTunnelRuleFeed] = []
    ) throws -> Data {
        var outbounds: [[String: Any]] = [["type": "direct", "tag": "direct"]]
        if mode != .direct {
            if automaticNodes.isEmpty {
                guard let node else { throw HubTunnelConfigurationError.missingNode }
                outbounds.append(try outbound(node))
            } else {
                let candidates = Set(automaticNodes.map(\.id))
                guard (2...8).contains(automaticNodes.count), candidates.count == automaticNodes.count else {
                    throw HubTunnelConfigurationError.invalidCandidates
                }
                let tags = automaticNodes.map { "node-" + $0.id.uuidString.lowercased() }
                for (candidate, tag) in zip(automaticNodes, tags) {
                    var configured = try outbound(candidate)
                    configured["tag"] = tag
                    outbounds.append(configured)
                }
                outbounds.append([
                    "type": "urltest", "tag": "proxy", "outbounds": tags,
                    "url": "https://www.gstatic.com/generate_204", "interval": "5m",
                    "idle_timeout": "30m", "tolerance": 100, "interrupt_exist_connections": false
                ])
            }
        }
        let throughProxy = mode != .direct
        let bootstrap = resolver("bootstrap", protocol: .https, provider: .cloudflare, detour: nil)
        let directDNS = resolver("direct-dns", protocol: dns, provider: directResolver, detour: nil)
        let resolverName = throughProxy ? "proxy-dns" : "direct-dns"
        var servers = [bootstrap, directDNS]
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
                if let type = rule.referenceType,
                   !ruleFeeds.contains(where: { $0.name == rule.value && $0.supports(type) }) {
                    throw HubTunnelConfigurationError.invalidRuleFeed
                }
            }
            inlineRules = ruleFeeds.map(\.coreConfiguration)
            rules += custom.filter { !$0.isFinal }.map(\.route)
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
        let root: [String: Any] = [
            "inbounds": [[
                "type": "tun", "tag": "packet-flow", "mtu": mtu, "stack": "gvisor",
                "address": [ip4Address + "/30", ip6Address + "/126"],
                "auto_route": true, "dns_mode": "hijack",
                "dns_address": [dns4Address, dns6Address]
            ]],
            "outbounds": outbounds,
            "dns": ["servers": servers, "final": resolverName, "rules": dnsRules, "cache_capacity": 1024],
            "route": ["rules": rules, "final": finalOutbound, "rule_set": inlineRules,
                      "default_domain_resolver": "bootstrap"]
        ]
        let data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
        guard data.count <= 262_144 else { throw HubError.tooLarge }
        return data
    }

    private static func resolver(
        _ tag: String, protocol proto: HubTunnelDNS, provider: HubTunnelDNSProvider, detour: String?
    ) -> [String: Any] {
        let host = provider.hostname(for: proto)
        let directAddress = tag == "bootstrap" || (provider == .cloudflare && detour == nil) ? "1.1.1.1" : nil
        var result: [String: Any] = [
            "type": proto.rawValue, "tag": tag, "server": directAddress ?? host,
            "server_port": proto == .https ? 443 : 853, "tls": ["server_name": host]
        ]
        if proto == .https { result["path"] = "/dns-query" }
        if directAddress == nil { result["domain_resolver"] = "bootstrap" }
        result["detour"] = detour
        return result
    }

    private static func outbound(_ node: HubNode) throws -> [String: Any] {
        let allowed = ["vless", "vmess", "trojan", "shadowsocks", "hysteria2", "tuic", "socks", "http"]
        var result: [String: Any]
        switch node.format {
        case .singBox:
            guard let raw = try JSONSerialization.jsonObject(with: Data(node.configuration.utf8)) as? [String: Any],
                  let type = raw["type"] as? String, allowed.contains(type),
                  raw["server"] as? String == node.host,
                  HubSubscriptionParser.port(raw["server_port"]) == Int(node.port) else {
                throw HubTunnelConfigurationError.unsupportedNode
            }
            result = raw
        case .uri:
            result = try uriOutbound(node)
        case .clash:
            result = try clashOutbound(node)
        }
        let blocked = ["detour", "domain_resolver", "bind_interface", "inet4_bind_address", "inet6_bind_address",
                       "routing_mark", "network_namespace", "netns"]
        if blocked.contains(where: { result[$0] != nil }) { throw HubTunnelConfigurationError.unsafeTLS }
        if let options = result["tls"] {
            guard let tls = options as? [String: Any] else { throw HubTunnelConfigurationError.unrecognizedParameter }
            let untrusted = ["certificate", "certificate_path", "certificate_provider", "certificate_public_key_sha256",
                             "client_certificate", "client_certificate_path", "client_key", "client_key_path",
                             "spoof", "spoof_method", "kernel_rx", "kernel_tx"]
            guard tls["insecure"] as? Bool != true, !untrusted.contains(where: { tls[$0] != nil }),
                  (tls["ech"] as? [String: Any])?["config_path"] == nil else {
                throw HubTunnelConfigurationError.unsafeTLS
            }
        }
        result["tag"] = "proxy"
        return result
    }

    private static func uriOutbound(_ node: HubNode) throws -> [String: Any] {
        _ = try HubSubscriptionParser.parseURI(node.configuration)
        if node.scheme == "vmess", let payload = node.configuration.components(separatedBy: "://").last,
           !payload.contains("@"), let data = HubSubscriptionParser.base64(payload) {
            return try vmessJSONOutbound(node, data: data)
        }
        guard let url = URLComponents(string: node.configuration) else { throw HubTunnelConfigurationError.unsupportedNode }
        var options: [String: String] = [:]
        for option in url.queryItems ?? [] { options[option.name.lowercased()] = option.value ?? "" }
        if options.removeValue(forKey: "allowinsecure").map({ $0 != "0" && $0.lowercased() != "false" }) == true {
            throw HubTunnelConfigurationError.unsafeTLS
        }
        var result: [String: Any] = ["server": node.host, "server_port": Int(node.port)]
        switch node.scheme {
        case "vless":
            guard let user = url.user, UUID(uuidString: user) != nil,
                  ["none", ""].contains(options.removeValue(forKey: "encryption") ?? "") else {
                throw HubTunnelConfigurationError.unrecognizedParameter
            }
            result["type"] = "vless"
            result["uuid"] = user
            result["flow"] = options.removeValue(forKey: "flow")
            result["tls"] = try tls(&options, defaultEnabled: false)
            result["transport"] = try transport(&options)
        case "trojan":
            guard let password = url.user, !password.isEmpty, url.password == nil else {
                throw HubTunnelConfigurationError.unrecognizedParameter
            }
            result["type"] = "trojan"
            result["password"] = password
            result["tls"] = try tls(&options, defaultEnabled: true)
            result["transport"] = try transport(&options)
        case "hysteria2", "hy2":
            guard let password = url.user, !password.isEmpty, url.password == nil else {
                throw HubTunnelConfigurationError.unrecognizedParameter
            }
            result["type"] = "hysteria2"
            result["password"] = password
            result["tls"] = try tls(&options, defaultEnabled: true)
            if let obfs = options.removeValue(forKey: "obfs"), obfs == "salamander",
               let password = options.removeValue(forKey: "obfs-password"), !password.isEmpty {
                result["obfs"] = ["type": obfs, "password": password]
            } else if url.queryItems?.contains(where: { $0.name.lowercased() == "obfs" }) == true {
                throw HubTunnelConfigurationError.unrecognizedParameter
            }
        case "tuic":
            guard let user = url.user, UUID(uuidString: user) != nil, let password = url.password, !password.isEmpty else {
                throw HubTunnelConfigurationError.unrecognizedParameter
            }
            result["type"] = "tuic"
            result["uuid"] = user
            result["password"] = password
            result["tls"] = try tls(&options, defaultEnabled: true)
            result["congestion_control"] = options.removeValue(forKey: "congestion_control")
            result["udp_relay_mode"] = options.removeValue(forKey: "udp_relay_mode")
        case "socks", "socks5", "http", "https":
            result["type"] = node.scheme.hasPrefix("socks") ? "socks" : "http"
            if node.scheme.hasPrefix("socks") { result["version"] = "5" }
            result["username"] = url.user
            result["password"] = url.password
            if node.scheme == "https" { result["tls"] = try tls(&options, defaultEnabled: true) }
        case "ss", "shadowsocks":
            result["type"] = "shadowsocks"
            let credentials = try shadowsocksCredentials(node.configuration)
            result["method"] = credentials.0
            result["password"] = credentials.1
        default:
            throw HubTunnelConfigurationError.unsupportedNode
        }
        guard options.isEmpty,
              ["", "/"].contains(url.path) else { throw HubTunnelConfigurationError.unrecognizedParameter }
        return result
    }

    static func tls(_ options: inout [String: String], defaultEnabled: Bool) throws -> [String: Any]? {
        let security = options.removeValue(forKey: "security")?.lowercased() ?? (defaultEnabled ? "tls" : "none")
        if security == "none", !defaultEnabled { return nil }
        guard ["tls", "reality"].contains(security) else { throw HubTunnelConfigurationError.unsafeTLS }
        var value: [String: Any] = ["enabled": true]
        value["server_name"] = options.removeValue(forKey: "sni")
        if let fingerprint = options.removeValue(forKey: "fp") {
            value["utls"] = ["enabled": true, "fingerprint": fingerprint]
        }
        if let alpn = options.removeValue(forKey: "alpn") { value["alpn"] = alpn.split(separator: ",").map(String.init) }
        if security == "reality", let publicKey = options.removeValue(forKey: "pbk"),
           let keyBytes = HubSubscriptionParser.base64(publicKey), keyBytes.count == 32, value["utls"] != nil {
            let key = keyBytes.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .trimmingCharacters(in: CharacterSet(charactersIn: "="))
            value["reality"] = ["enabled": true, "public_key": key, "short_id": options.removeValue(forKey: "sid") ?? ""]
        } else if security == "reality" { throw HubTunnelConfigurationError.unsafeTLS }
        return value
    }

    static func transport(_ options: inout [String: String]) throws -> [String: Any]? {
        let kind = options.removeValue(forKey: "type")?.lowercased() ?? "tcp"
        switch kind {
        case "tcp", "raw":
            guard ["none", ""].contains(options.removeValue(forKey: "headertype") ?? "") else {
                throw HubTunnelConfigurationError.unrecognizedParameter
            }
            return nil
        case "ws":
            var value: [String: Any] = ["type": "ws", "path": options.removeValue(forKey: "path") ?? "/"]
            if let host = options.removeValue(forKey: "host") { value["headers"] = ["Host": host] }
            return value
        case "grpc":
            return ["type": "grpc", "service_name": options.removeValue(forKey: "servicename") ?? ""]
        case "http", "h2":
            var value: [String: Any] = ["type": "http", "path": options.removeValue(forKey: "path") ?? "/"]
            if let host = options.removeValue(forKey: "host") { value["host"] = host.split(separator: ",").map(String.init) }
            return value
        default: throw HubTunnelConfigurationError.unrecognizedParameter
        }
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
            throw HubTunnelConfigurationError.unrecognizedParameter
        }
        return (String(credentials[..<colon]), String(credentials[credentials.index(after: colon)...]))
    }
}
