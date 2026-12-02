// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct HubTunnelRuleFeed: Sendable {
    public static let byteLimit = 128 * 1024
    public let name: String
    private let rules: [[String: [String]]]

    public init(name: String, data: Data) throws {
        guard Self.validName(name) else { throw HubTunnelConfigurationError.invalidRuleFeed }
        guard data.count <= Self.byteLimit else { throw HubError.tooLarge }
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
                guard total <= 4_096 else { throw HubError.tooLarge }
                rule[key] = list
            }
            return rule
        }
        self.name = name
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
