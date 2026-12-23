// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct HubTunnelRuleFeed: Sendable {
    public static let byteLimit = 128 * 1024
    /// Bundled (shipped-in-the-app) feeds are audited content, not
    /// downloads, so they get larger caps: the built-in China GEOIP
    /// set carries ~5,700 CIDRs (~105 KB of JSON).
    public static let bundledByteLimit = 512 * 1024
    public static let bundledValueLimit = 16_384
    public let name: String
    private let rules: [[String: [String]]]

    public init(name: String, data: Data) throws {
        try self.init(name: name, data: data, byteLimit: Self.byteLimit, valueLimit: 4_096)
    }

    /// Builds a feed from data bundled with the app (see
    /// HubBundledRuleFeeds). Same structural validation as the
    /// remote path; only the size caps differ.
    public init(bundledName name: String, data: Data) throws {
        try self.init(name: name, payload: data,
                      byteLimit: Self.bundledByteLimit, valueLimit: Self.bundledValueLimit)
    }

    private init(name: String, data: Data, byteLimit: Int, valueLimit: Int) throws {
        guard Self.validName(name) else { throw HubTunnelConfigurationError.invalidRuleFeed }
        guard data.count <= byteLimit else { throw HubError.tooLarge }
        try HubSubscriptionParser.validateJSONDepth(data)
        try HubSubscriptionParser.validateJSONKeys(data)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(root.keys) == ["version", "rules"],
              let version = HubSubscriptionParser.port(root["version"]), (1...5).contains(version),
              let encodedRules = root["rules"] as? [[String: Any]], (1...256).contains(encodedRules.count) else {
            throw HubTunnelConfigurationError.invalidRuleFeed
        }

        var total = 0
        self.rules = try encodedRules.map { fields in
            guard !fields.isEmpty else { throw HubTunnelConfigurationError.invalidRuleFeed }
            var rule: [String: [String]] = [:]
            for (key, value) in fields {
                let list = (value as? [String]) ?? (value as? String).map { [$0] }
                guard let list, !list.isEmpty, list.allSatisfy({ Self.valid(key, value: $0) }) else {
                    throw HubTunnelConfigurationError.invalidRuleFeed
                }
                total += list.count
                guard total <= valueLimit else { throw HubError.tooLarge }
                rule[key] = list
            }
            return rule
        }
        self.name = name
    }

    /// Builds a feed from a downloaded rule-set payload in whatever
    /// shape the source actually serves: the strict sing-box rule-set
    /// JSON when it is one, otherwise a Surge/Clash-style payload list
    /// (classical `TYPE,value` lines, bare domain lists, bare CIDR
    /// lists, or the YAML `payload:` form of any of those). Invalid
    /// payload lines are skipped; a payload with no usable entry at
    /// all is rejected like any other malformed feed.
    public init(name: String, payload data: Data) throws {
        try self.init(name: name, payload: data, byteLimit: Self.byteLimit, valueLimit: 4_096)
    }

    private init(name: String, payload data: Data, byteLimit: Int, valueLimit: Int) throws {
        if let strict = try? HubTunnelRuleFeed(name: name, data: data, byteLimit: byteLimit, valueLimit: valueLimit) {
            self = strict
            return
        }
        guard data.count <= byteLimit,
              let text = String(data: data, encoding: .utf8) else {
            throw HubTunnelConfigurationError.invalidRuleFeed
        }
        var grouped: [String: [String]] = [:]
        var total = 0
        for rawLine in text.split(whereSeparator: \.isNewline) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("\u{FEFF}") { line.removeFirst() }
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") || line.hasPrefix(";") { continue }
            if line == "payload:" { continue }
            if line.hasPrefix("- ") { line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
            if line.count >= 2, let first = line.first, first == "'" || first == "\"", line.last == first {
                line = String(line.dropFirst().dropLast())
            }
            let field: String
            let value: String
            if line.contains(",") {
                let parts = line.split(separator: ",", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count >= 2 else { continue }
                switch parts[0].uppercased().replacingOccurrences(of: "_", with: "-") {
                case "DOMAIN": field = "domain"
                case "DOMAIN-SUFFIX": field = "domain_suffix"
                case "DOMAIN-KEYWORD": field = "domain_keyword"
                case "IP-CIDR", "IP-CIDR6": field = "ip_cidr"
                default: continue
                }
                value = parts[1].lowercased()
            } else {
                let lowered = line.lowercased()
                if HubTunnelCustomRule.validCIDR(lowered, ipv6: lowered.contains(":")) {
                    field = "ip_cidr"
                    value = lowered
                } else if let bare = Self.bareIP(lowered) {
                    field = "ip_cidr"
                    value = bare
                } else {
                    field = "domain_suffix"
                    value = lowered
                }
            }
            guard Self.valid(field, value: value) else { continue }
            total += 1
            guard total <= valueLimit else { throw HubError.tooLarge }
            grouped[field, default: []].append(value)
        }
        guard !grouped.isEmpty else { throw HubTunnelConfigurationError.invalidRuleFeed }
        let objects: [[String: Any]] = grouped.keys.sorted().map { [$0: grouped[$0] ?? []] }
        let json = try JSONSerialization.data(withJSONObject: ["version": 1, "rules": objects])
        try self.init(name: name, data: json, byteLimit: byteLimit, valueLimit: valueLimit)
    }

    private static func bareIP(_ value: String) -> String? {
        if HubTunnelCustomRule.validCIDR(value + "/32", ipv6: false) { return value + "/32" }
        if HubTunnelCustomRule.validCIDR(value + "/128", ipv6: true) { return value + "/128" }
        return nil
    }

    public static func sources(_ text: String) throws -> [Source] {
        guard text.utf8.count <= 8_192 else { throw HubError.tooLarge }
        var names = Set<String>()
        let sources = try text.split(whereSeparator: \.isNewline).compactMap { line -> Source? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { return nil }
            let fields = trimmed.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count == 2, validName(fields[0]), names.insert(fields[0]).inserted else {
                throw HubTunnelConfigurationError.invalidRuleFeed
            }
            return try Source(name: fields[0], url: HubSubscriptionParser.subscriptionURL(fields[1]))
        }
        guard sources.count <= 4 else { throw HubError.tooLarge }
        return sources
    }

    public struct Source: Sendable {
        public let name: String
        public let url: URL
    }

    var coreConfiguration: [String: Any] { ["type": "inline", "tag": name, "rules": rules] }

    func supports(_ reference: String) -> Bool {
        switch reference {
        case "GEOIP": rules.allSatisfy { Set($0.keys) == ["ip_cidr"] }
        case "GEOSITE": rules.allSatisfy { $0["ip_cidr"] == nil }
        default: true
        }
    }

    static func validName(_ name: String) -> Bool {
        (1...40).contains(name.utf8.count) && name.utf8.allSatisfy {
            (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    }

    private static func valid(_ key: String, value: String) -> Bool {
        switch key {
        case "domain", "domain_suffix":
            (try? HubDNSQuestion(domain: value, type: .a).domain) == value
        case "domain_keyword":
            HubTunnelCustomRule.validKeyword(value)
        case "ip_cidr":
            HubTunnelCustomRule.validCIDR(value, ipv6: value.contains(":"))
        default:
            false
        }
    }
}
