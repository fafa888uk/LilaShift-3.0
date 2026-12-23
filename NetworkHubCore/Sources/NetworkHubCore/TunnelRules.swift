// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum HubTunnelDNS: String, CaseIterable, Codable, Identifiable, Sendable {
    case https, tls
    public var id: Self { self }
    public var label: String { self == .https ? "DoH" : "DoT" }
}

public enum HubTunnelDNSProvider: String, CaseIterable, Codable, Identifiable, Sendable {
    case cloudflare = "Cloudflare"
    case google = "Google"
    case quad9 = "Quad9"
    case adGuard = "AdGuard"
    case ali = "AliDNS"
    case dnsPod = "DNSPod"

    public var id: Self { self }

    public var httpsURL: String { "https://" + hostname(for: .https) + "/dns-query" }

    func hostname(for proto: HubTunnelDNS) -> String {
        switch self {
        case .cloudflare: "cloudflare-dns.com"
        case .google: "dns.google"
        case .quad9: "dns.quad9.net"
        case .adGuard: "dns.adguard-dns.com"
        case .ali: "dns.alidns.com"
        case .dnsPod: proto == .https ? "doh.pub" : "dot.pub"
        }
    }
}

struct HubTunnelCustomRule {
    let kind: String
    let value: String
    let policy: String
    let referenceType: String?
    /// Logical-rule payload (kind == "logical"): the combination mode
    /// ("and"/"or"), whether the combination is negated (NOT), and the
    /// sub-rule matchers. Sub-rules carry the parent policy for
    /// uniformity; only their matcher fields are emitted.
    let logicalMode: String?
    let logicalInverted: Bool
    let subrules: [HubTunnelCustomRule]?

    init(kind: String, value: String, policy: String, referenceType: String?,
         logicalMode: String? = nil, logicalInverted: Bool = false,
         subrules: [HubTunnelCustomRule]? = nil) {
        self.kind = kind
        self.value = value
        self.policy = policy
        self.referenceType = referenceType
        self.logicalMode = logicalMode
        self.logicalInverted = logicalInverted
        self.subrules = subrules
    }

    /// Rule-set feeds this rule (or any of its logical sub-rules)
    /// references, as (feed name, reference type) pairs.
    var references: [(name: String, type: String)] {
        if kind == "rule_set", let referenceType {
            return [(value, referenceType)]
        }
        if kind == "logical", let subrules {
            return subrules.flatMap(\.references)
        }
        return []
    }

    static func parse(_ text: String) throws -> [Self] {
        guard text.utf8.count <= HubTunnelTransport.ruleTextByteLimit else { throw HubError.tooLarge }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        guard lines.count <= HubTunnelTransport.ruleLineLimit else { throw HubError.tooLarge }
        return try lines.enumerated().map { index, line in
            let parts = line.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            let type = parts[0].uppercased()
            if parts.count == 2, ["FINAL", "MATCH"].contains(type), index == lines.count - 1 {
                let policy = parts[1].lowercased()
                guard ["direct", "proxy", "reject"].contains(policy) else {
                    throw HubTunnelConfigurationError.invalidRule(index + 1)
                }
                return Self(kind: "", value: "", policy: policy, referenceType: nil)
            }
            guard parts.count == 3 else { throw HubTunnelConfigurationError.invalidRule(index + 1) }
            // Regex patterns and process names are case-sensitive;
            // every other value is matched case-insensitively.
            let value = ["DOMAIN-REGEX", "PROCESS-NAME"].contains(type) ? parts[1] : parts[1].lowercased()
            let policy = parts[2].lowercased()
            guard ["direct", "proxy", "reject"].contains(policy) else {
                throw HubTunnelConfigurationError.invalidRule(index + 1)
            }
            guard let rule = simpleRule(type: type, value: value, policy: policy) else {
                throw HubTunnelConfigurationError.invalidRule(index + 1)
            }
            return rule
        }
    }

    /// Builds one non-FINAL rule from its line type and value, or nil
    /// when the value is unusable. Shared by the top-level parser and
    /// the logical-rule sub-rule parser (which forbids nesting).
    private static func simpleRule(type: String, value: String, policy: String) -> Self? {
        switch type {
        case "DOMAIN", "DOMAIN-SUFFIX":
            guard let query = try? HubDNSQuestion(domain: value, type: .a), query.domain == value else {
                return nil
            }
            return Self(kind: type == "DOMAIN" ? "domain" : "domain_suffix",
                        value: value, policy: policy, referenceType: nil)
        case "DOMAIN-KEYWORD":
            guard validKeyword(value) else { return nil }
            return Self(kind: "domain_keyword", value: value, policy: policy, referenceType: nil)
        case "DOMAIN-REGEX":
            guard validRegex(value) else { return nil }
            return Self(kind: "domain_regex", value: value, policy: policy, referenceType: nil)
        case "IP-CIDR", "IP-CIDR6":
            guard validCIDR(value, ipv6: type == "IP-CIDR6") else { return nil }
            return Self(kind: "ip_cidr", value: value, policy: policy, referenceType: nil)
        case "SRC-IP-CIDR":
            guard validCIDR(value, ipv6: value.contains(":")) else { return nil }
            return Self(kind: "source_ip_cidr", value: value, policy: policy, referenceType: nil)
        case "DEST-PORT", "DST-PORT":
            if let port = validPort(value) {
                return Self(kind: "port", value: port, policy: policy, referenceType: nil)
            }
            if let range = validPortRange(value) {
                return Self(kind: "port_range", value: range, policy: policy, referenceType: nil)
            }
            return nil
        case "SRC-PORT":
            if let port = validPort(value) {
                return Self(kind: "source_port", value: port, policy: policy, referenceType: nil)
            }
            if let range = validPortRange(value) {
                return Self(kind: "source_port_range", value: range, policy: policy, referenceType: nil)
            }
            return nil
        case "PROTOCOL":
            if ["tcp", "udp"].contains(value) {
                return Self(kind: "network", value: value, policy: policy, referenceType: nil)
            }
            guard protocolValues.contains(value) else { return nil }
            return Self(kind: "protocol", value: value, policy: policy, referenceType: nil)
        case "PROCESS-NAME":
            guard !value.isEmpty, value.utf8.count <= 255 else { return nil }
            return Self(kind: "process_name", value: value, policy: policy, referenceType: nil)
        case "RULE-SET", "GEOIP", "GEOSITE":
            guard HubTunnelRuleFeed.validName(value) else { return nil }
            return Self(kind: "rule_set", value: value, policy: policy, referenceType: type)
        case "AND", "OR", "NOT":
            return logicalRule(type: type, value: value, policy: policy)
        default:
            return nil
        }
    }

    private static let protocolValues: Set<String> = [
        "http", "tls", "quic", "dns", "stun", "bittorrent", "dtls", "ssh", "ntp"
    ]

    /// Logical sub-rules are stored as `TYPE=value` pairs joined by
    /// `;` (values in this format never contain either character).
    private static func logicalRule(type: String, value: String, policy: String) -> Self? {
        let tokens = value.split(separator: ";", omittingEmptySubsequences: false)
        guard (1...16).contains(tokens.count) else { return nil }
        var subrules: [Self] = []
        for token in tokens {
            let pair = token.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { return nil }
            let subType = pair[0].trimmingCharacters(in: .whitespaces).uppercased()
            let rawValue = pair[1].trimmingCharacters(in: .whitespaces)
            let subValue = ["DOMAIN-REGEX", "PROCESS-NAME"].contains(subType) ? rawValue : rawValue.lowercased()
            guard !["AND", "OR", "NOT", "FINAL", "MATCH"].contains(subType),
                  let sub = simpleRule(type: subType, value: subValue, policy: policy) else { return nil }
            subrules.append(sub)
        }
        return Self(kind: "logical", value: value, policy: policy, referenceType: nil,
                    logicalMode: type == "OR" ? "or" : "and",
                    logicalInverted: type == "NOT", subrules: subrules)
    }

    static func validRegex(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 512, !value.contains(","),
              (try? NSRegularExpression(pattern: value)) != nil else { return false }
        return true
    }

    static func validPort(_ value: String) -> String? {
        guard let port = Int(value), (1...65_535).contains(port) else { return nil }
        return String(port)
    }

    static func validPortRange(_ value: String) -> String? {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let low = Int(parts[0]), let high = Int(parts[1]),
              (1...65_535).contains(low), (1...65_535).contains(high), low <= high else { return nil }
        return "\(low):\(high)"
    }

    var isFinal: Bool { kind.isEmpty }

    /// The matcher fields only (no outbound/action): what a logical
    /// rule embeds for each sub-rule.
    var matcher: [String: Any] {
        switch kind {
        case "":
            return [:]
        case "logical":
            var value: [String: Any] = [
                "type": "logical", "mode": logicalMode ?? "and",
                "rules": (subrules ?? []).map(\.matcher)
            ]
            if logicalInverted { value["invert"] = true }
            return value
        case "port":
            return ["port": [Int(value) ?? 0]]
        case "port_range":
            return ["port_range": [value]]
        case "source_port":
            return ["source_port": [Int(value) ?? 0]]
        case "source_port_range":
            return ["source_port_range": [value]]
        case "network":
            return ["network": value]
        default:
            return [kind: [value]]
        }
    }

    var route: [String: Any] {
        var route: [String: Any] = policy == "reject" ? ["action": "reject"] : ["outbound": policy]
        for (key, field) in matcher { route[key] = field }
        return route
    }

    static func validKeyword(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 64 && value.utf8.allSatisfy {
            (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46
        }
    }

    static func validCIDR(_ value: String, ipv6: Bool) -> Bool {
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let prefix = Int(parts[1]), (0...(ipv6 ? 128 : 32)).contains(prefix) else { return false }
        if ipv6 {
            var address = in6_addr()
            return String(parts[0]).withCString { inet_pton(AF_INET6, $0, &address) == 1 }
        }
        var address = in_addr()
        return String(parts[0]).withCString { inet_pton(AF_INET, $0, &address) == 1 }
    }
}

public struct HubDNSFilter: Sendable {
    public let enabled: Bool
    public let allowedDomains: String
    public let blockedDomains: String

    public init(enabled: Bool = false, allowedDomains: String = "", blockedDomains: String = "") {
        self.enabled = enabled
        self.allowedDomains = allowedDomains
        self.blockedDomains = blockedDomains
    }

    func rules(resolver: String, protected: [String]) throws -> [[String: Any]] {
        guard enabled else { return [] }
        let allow = try Self.domains(allowedDomains)
        let deny = try Self.domains(blockedDomains).filter { !allow.contains($0) }
        guard !deny.isEmpty else { return [] }
        return [
            ["domain_suffix": Array(Set(allow + protected)).sorted(), "action": "route", "server": resolver],
            ["domain_suffix": deny.sorted(), "action": "reject"]
        ]
    }

    private static func domains(_ text: String) throws -> [String] {
        guard text.utf8.count <= 64 * 1024 else { throw HubError.tooLarge }
        var entries = Set<String>()
        for (index, line) in text.split(whereSeparator: \.isNewline).enumerated() {
            let name = line.trimmingCharacters(in: .whitespaces).lowercased()
            if name.isEmpty || name.hasPrefix("#") { continue }
            guard let question = try? HubDNSQuestion(domain: name, type: .a) else {
                throw HubTunnelConfigurationError.invalidDomain(index + 1)
            }
            entries.insert(question.domain)
            guard entries.count <= 1024 else { throw HubError.tooLarge }
        }
        return Array(entries)
    }
}
