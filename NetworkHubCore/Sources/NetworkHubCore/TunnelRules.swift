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
            let value = parts[1].lowercased()
            let policy = parts[2].lowercased()
            guard ["direct", "proxy", "reject"].contains(policy) else {
                throw HubTunnelConfigurationError.invalidRule(index + 1)
            }
            let kind: String
            var referenceType: String?
            switch type {
            case "DOMAIN", "DOMAIN-SUFFIX":
                guard let query = try? HubDNSQuestion(domain: value, type: .a), query.domain == value else {
                    throw HubTunnelConfigurationError.invalidRule(index + 1)
                }
                kind = type == "DOMAIN" ? "domain" : "domain_suffix"
            case "DOMAIN-KEYWORD":
                guard validKeyword(value) else {
                    throw HubTunnelConfigurationError.invalidRule(index + 1)
                }
                kind = "domain_keyword"
            case "IP-CIDR", "IP-CIDR6":
                guard validCIDR(value, ipv6: type == "IP-CIDR6") else {
                    throw HubTunnelConfigurationError.invalidRule(index + 1)
                }
                kind = "ip_cidr"
            case "RULE-SET", "GEOIP", "GEOSITE":
                guard HubTunnelRuleFeed.validName(value) else { throw HubTunnelConfigurationError.invalidRule(index + 1) }
                kind = "rule_set"
                referenceType = type
            default:
                throw HubTunnelConfigurationError.invalidRule(index + 1)
            }
            return Self(kind: kind, value: value, policy: policy, referenceType: referenceType)
        }
    }

    var isFinal: Bool { kind.isEmpty }

    var route: [String: Any] {
        var route: [String: Any] = policy == "reject" ? ["action": "reject"] : ["outbound": policy]
        if !kind.isEmpty { route[kind] = [value] }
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
