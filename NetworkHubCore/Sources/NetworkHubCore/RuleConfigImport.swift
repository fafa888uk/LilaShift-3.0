// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Result of importing an external rule configuration (Shadowrocket/Surge
/// `.conf`/`.sgmodule`, Clash YAML, or plain rule text) into the custom
/// rule text understood by `HubTunnelCustomRule.parse`.
///
/// Nothing is dropped silently: every candidate rule line that does not
/// make it into `rulesText` is counted in exactly one of
/// `unsupportedTypeCount`, `invalidCount`, `duplicateCount`, or
/// `truncatedCount`, and every policy that had to be mapped onto
/// DIRECT/PROXY/REJECT is counted in `mappedPolicyCount` with the
/// original names listed in `mappedPolicies`.
public struct HubRuleConfigImportResult: Equatable, Sendable {
    public enum SourceFormat: String, Equatable, Sendable {
        /// A `[Rule]` section from a Shadowrocket/Surge config or module.
        case shadowrocketSurge
        /// The `rules:` list from a Clash (mihomo) YAML config.
        case clashYAML
        /// Bare rule lines with no surrounding configuration structure.
        case plainText
    }

    /// Rule text that can be stored as the custom rules verbatim. It
    /// always satisfies the engine limits (at most 20,000 lines, at most
    /// 4 MB, FINAL last when present).
    public let rulesText: String
    public let sourceFormat: SourceFormat
    /// Number of rules in `rulesText`, including FINAL when present.
    public let importedCount: Int
    /// Imported rules whose policy was not literally DIRECT, PROXY, or
    /// REJECT: REJECT variants (REJECT-DROP, REJECT-TINYGIF, ...) map to
    /// REJECT and every other policy name (node groups, GLOBAL, ...)
    /// maps to PROXY.
    public let mappedPolicyCount: Int
    /// Unique original policy names that were mapped, in first-seen order.
    public let mappedPolicies: [String]
    /// Candidate lines whose rule type is not supported (PROCESS-NAME,
    /// USER-AGENT, AND/OR/NOT, DST-PORT, URL-REGEX, ...).
    public let unsupportedTypeCount: Int
    /// Supported rule types with an unusable value or policy (bad domain,
    /// bad CIDR, missing policy, PASS, a RULE-SET pointing at a URL, ...).
    public let invalidCount: Int
    /// Exact duplicates of an already imported rule.
    public let duplicateCount: Int
    /// Rules dropped because the 20,000-line / 4 MB engine limit was
    /// reached, or because they appeared after FINAL/MATCH and could
    /// never match.
    public let truncatedCount: Int
    /// Subset of `truncatedCount` dropped for capacity. These rules
    /// would have matched, so importing without them is a partial
    /// import the user must explicitly confirm; they are never
    /// dropped silently.
    public let truncatedCapacityCount: Int
    /// Subset of `truncatedCount` that appeared after FINAL/MATCH
    /// and could never match under any capacity.
    public let truncatedAfterFinalCount: Int
    /// Distinct rule-set names referenced by imported
    /// GEOIP/GEOSITE/RULE-SET rules, for feed sizing and reporting.
    public let referencedFeedNames: [String]
    /// Imported GEOIP/GEOSITE/RULE-SET rules. These reference a rule-set
    /// source of the same name, which must be configured separately
    /// before connecting.
    public let referenceCount: Int

    public var skippedCount: Int {
        unsupportedTypeCount + invalidCount + duplicateCount + truncatedCount
    }
}

/// Parses external rule configurations into LilaShift custom rule text.
///
/// Supported rule types: DOMAIN, DOMAIN-SUFFIX, DOMAIN-KEYWORD, IP-CIDR,
/// IP-CIDR6, GEOIP, GEOSITE, RULE-SET, FINAL, and MATCH (normalized to
/// FINAL). Trailing flags such as `no-resolve`, `extended-matching`, or
/// `dns-failed` are ignored. Values are normalized (lowercased, leading
/// `*.`/`.` stripped from suffixes, bare IPs widened to /32 or /128) and
/// validated with the same checks the tunnel engine applies, so the
/// output never fails `HubTunnelCustomRule.parse`.
public enum HubRuleConfigImporter {
    /// Engine limits mirrored from `HubTunnelCustomRule.parse`.
    static let lineLimit = HubTunnelTransport.ruleLineLimit
    static let byteLimit = HubTunnelTransport.ruleTextByteLimit

    public static func parse(_ text: String) -> HubRuleConfigImportResult {
        let (format, candidates) = extractCandidates(from: text)

        // Reserve room for FINAL up front: a config with more rules than
        // the engine accepts must not lose its FINAL policy (often the
        // difference between proxying and going direct) to truncation.
        let reservedFinal = firstFinal(in: candidates)
        let nonFinalLineLimit = reservedFinal == nil ? lineLimit : lineLimit - 1
        let nonFinalByteLimit = reservedFinal.map { byteLimit - $0.line.utf8.count - 1 } ?? byteLimit

        var lines: [String] = []
        var seen: Set<String> = []
        var byteCount = 0
        var finalLine: String?
        var finalMappedPolicy: String?
        var mappedPolicyCount = 0
        var mappedPolicies: [String] = []
        var unsupportedTypeCount = 0
        var invalidCount = 0
        var duplicateCount = 0
        var truncatedCount = 0
        var truncatedCapacityCount = 0
        var truncatedAfterFinalCount = 0
        var referencedFeedNames: [String] = []
        var referenceCount = 0

        func recordMapped(_ name: String?) {
            guard let name else { return }
            mappedPolicyCount += 1
            if !mappedPolicies.contains(name) { mappedPolicies.append(name) }
        }

        for candidate in candidates {
            // Rules after FINAL/MATCH can never match; count them as
            // truncated rather than importing dead rules.
            if finalLine != nil {
                truncatedCount += 1
                truncatedAfterFinalCount += 1
                continue
            }
            switch convert(candidate) {
            case .unsupported:
                unsupportedTypeCount += 1
            case .invalid:
                invalidCount += 1
            case let .rule(line, mappedPolicy, referenceName, isFinal):
                if isFinal {
                    finalLine = line
                    finalMappedPolicy = mappedPolicy
                    continue
                }
                if seen.contains(line) {
                    duplicateCount += 1
                    continue
                }
                let addedBytes = line.utf8.count + (lines.isEmpty ? 0 : 1)
                guard lines.count < nonFinalLineLimit, byteCount + addedBytes <= nonFinalByteLimit else {
                    truncatedCount += 1
                    truncatedCapacityCount += 1
                    continue
                }
                lines.append(line)
                seen.insert(line)
                byteCount += addedBytes
                recordMapped(mappedPolicy)
                if let referenceName {
                    referenceCount += 1
                    if !referencedFeedNames.contains(referenceName) {
                        referencedFeedNames.append(referenceName)
                    }
                }
            }
        }

        if let finalLine {
            if lines.count < lineLimit {
                lines.append(finalLine)
                recordMapped(finalMappedPolicy)
            } else {
                truncatedCount += 1
                truncatedCapacityCount += 1
            }
        }

        return HubRuleConfigImportResult(
            rulesText: lines.joined(separator: "\n"),
            sourceFormat: format,
            importedCount: lines.count,
            mappedPolicyCount: mappedPolicyCount,
            mappedPolicies: mappedPolicies,
            unsupportedTypeCount: unsupportedTypeCount,
            invalidCount: invalidCount,
            duplicateCount: duplicateCount,
            truncatedCount: truncatedCount,
            truncatedCapacityCount: truncatedCapacityCount,
            truncatedAfterFinalCount: truncatedAfterFinalCount,
            referencedFeedNames: referencedFeedNames,
            referenceCount: referenceCount
        )
    }

    // MARK: - Candidate extraction

    private static func extractCandidates(
        from text: String
    ) -> (format: HubRuleConfigImportResult.SourceFormat, lines: [String]) {
        var normalized = text
        if normalized.hasPrefix("\u{FEFF}") { normalized.removeFirst() }
        normalized = normalized
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        if let sectionLines = ruleSectionLines(in: rawLines) {
            return (.shadowrocketSurge, sectionLines)
        }
        if let yamlLines = clashRuleLines(in: rawLines) {
            return (.clashYAML, yamlLines)
        }
        return (.plainText, plainRuleLines(in: rawLines))
    }

    private static func isCommentOrEmpty(_ trimmed: String) -> Bool {
        trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("//") || trimmed.hasPrefix(";")
    }

    /// Lines inside `[Rule]` sections, or nil when the text has no such
    /// section at all. Other sections ([Proxy], [Host], [URL Rewrite],
    /// module metadata, ...) never contribute candidates.
    private static func ruleSectionLines(in rawLines: [String]) -> [String]? {
        var found = false
        var inRuleSection = false
        var lines: [String] = []
        for raw in rawLines {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") {
                let name = trimmed[trimmed.index(after: trimmed.startIndex)..<close]
                    .trimmingCharacters(in: .whitespaces).lowercased()
                inRuleSection = name == "rule" || name == "rules"
                if inRuleSection { found = true }
                continue
            }
            guard inRuleSection, !isCommentOrEmpty(trimmed) else { continue }
            lines.append(trimmed)
        }
        return found ? lines : nil
    }

    /// Items of the top-level `rules:` list in a Clash YAML config, or
    /// nil when there is no such key. The list ends at the next key at
    /// the same or a lower indentation; sequence items may sit at the
    /// same indentation as the key, as YAML allows.
    private static func clashRuleLines(in rawLines: [String]) -> [String]? {
        for (index, raw) in rawLines.enumerated() {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: " \t'\""))
            guard key == "rules" else { continue }
            let rest = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if rest == "[]" { return [] }
            if rest.hasPrefix("[") { return quotedStrings(in: rest) }
            guard rest.isEmpty || rest.hasPrefix("#") else { continue }

            let keyIndent = indent(of: raw)
            var lines: [String] = []
            for following in rawLines[(index + 1)...] {
                let item = following.trimmingCharacters(in: .whitespaces)
                if item.isEmpty || item.hasPrefix("#") { continue }
                if item == "-" || item.hasPrefix("- ") {
                    let value = yamlScalar(String(item.dropFirst()).trimmingCharacters(in: .whitespaces))
                    if !value.isEmpty { lines.append(value) }
                    continue
                }
                if indent(of: following) <= keyIndent { break }
                // Indented non-item lines are continuations of a list
                // entry, never rules of their own.
            }
            return lines
        }
        return nil
    }

    private static func plainRuleLines(in rawLines: [String]) -> [String] {
        var lines: [String] = []
        for raw in rawLines {
            var trimmed = raw.trimmingCharacters(in: .whitespaces)
            if isCommentOrEmpty(trimmed) { continue }
            // A stray section header in pasted text is structure, not a rule.
            if trimmed.hasPrefix("["), trimmed.contains("]") { continue }
            // Tolerate a pasted YAML list fragment without its `rules:` key.
            if trimmed == "-" { continue }
            if trimmed.hasPrefix("- ") {
                trimmed = yamlScalar(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
                if trimmed.isEmpty { continue }
            }
            lines.append(trimmed)
        }
        return lines
    }

    private static func indent(of line: String) -> Int {
        line.prefix { $0 == " " || $0 == "\t" }.count
    }

    /// A YAML scalar: strips surrounding quotes, or a trailing
    /// ` # comment` from an unquoted value.
    private static func yamlScalar(_ value: String) -> String {
        if value.count >= 2, let first = value.first, first == "'" || first == "\"", value.last == first {
            let inner = String(value.dropFirst().dropLast())
            return first == "'"
                ? inner.replacingOccurrences(of: "''", with: "'")
                : inner.replacingOccurrences(of: "\\\"", with: "\"")
        }
        if let comment = value.range(of: " #") {
            return String(value[..<comment.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        return value
    }

    /// Quoted strings inside a flow-style `rules: ['...', "..."]` value.
    /// Rule text itself contains commas, so items must be quoted there.
    private static func quotedStrings(in text: String) -> [String] {
        var results: [String] = []
        var current: String?
        var quote: Character = "'"
        for character in text {
            if let open = current {
                if character == quote {
                    results.append(open)
                    current = nil
                } else {
                    current = open + String(character)
                }
            } else if character == "'" || character == "\"" {
                quote = character
                current = ""
            }
        }
        return results
    }

    // MARK: - Rule conversion

    private enum Conversion {
        case rule(line: String, mappedPolicy: String?, referenceName: String?, isFinal: Bool)
        case unsupported
        case invalid
    }

    private static let supportedTypes: Set<String> = [
        "DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "IP-CIDR", "IP-CIDR6",
        "GEOIP", "GEOSITE", "RULE-SET", "FINAL", "MATCH"
    ]

    private static func firstFinal(in candidates: [String]) -> (line: String, mappedPolicy: String?)? {
        for candidate in candidates {
            if case let .rule(line, mappedPolicy, _, isFinal) = convert(candidate), isFinal {
                return (line, mappedPolicy)
            }
        }
        return nil
    }

    private static func convert(_ candidate: String) -> Conversion {
        let parts = candidate.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let rawType = parts.first, !rawType.isEmpty else { return .invalid }
        let type = rawType.uppercased().replacingOccurrences(of: "_", with: "-")
        guard supportedTypes.contains(type) else { return .unsupported }

        if type == "FINAL" || type == "MATCH" {
            guard parts.count >= 2, let policy = mapPolicy(parts[1]) else { return .invalid }
            return .rule(line: "FINAL, \(policy.name)", mappedPolicy: policy.mappedFrom,
                         referenceName: nil, isFinal: true)
        }

        guard parts.count >= 3, let policy = mapPolicy(parts[2]) else { return .invalid }
        // Parts beyond the policy are flags (no-resolve, extended-matching,
        // pre-matching, ...) and do not change where traffic goes.
        guard let value = normalizedValue(type: type, raw: parts[1]) else { return .invalid }
        return .rule(line: "\(value.type), \(value.value), \(policy.name)",
                     mappedPolicy: policy.mappedFrom,
                     referenceName: value.isReference ? value.value : nil, isFinal: false)
    }

    /// DIRECT/PROXY/REJECT pass through; REJECT variants collapse to
    /// REJECT; any other name (a node group, GLOBAL, a single node) maps
    /// to PROXY. PASS means "skip this rule" in Surge/Clash, so the rule
    /// itself is dropped as invalid instead of being rerouted.
    private static func mapPolicy(_ raw: String) -> (name: String, mappedFrom: String?)? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        switch trimmed.uppercased() {
        case "DIRECT", "PROXY", "REJECT":
            return (trimmed.uppercased(), nil)
        case "PASS":
            return nil
        default:
            if trimmed.uppercased().hasPrefix("REJECT") {
                return ("REJECT", trimmed)
            }
            return ("PROXY", trimmed)
        }
    }

    private static func normalizedValue(
        type: String, raw: String
    ) -> (type: String, value: String, isReference: Bool)? {
        let lowered = raw.trimmingCharacters(in: .whitespaces).lowercased()
        switch type {
        case "DOMAIN", "DOMAIN-SUFFIX":
            var domain = lowered
            var outputType = type
            if domain.hasSuffix(".") { domain.removeLast() }
            if domain.hasPrefix("*.") {
                domain = String(domain.dropFirst(2))
                // `*.example.com` matches subdomains, which is a suffix rule.
                outputType = "DOMAIN-SUFFIX"
            }
            while domain.hasPrefix(".") { domain.removeFirst() }
            guard let question = try? HubDNSQuestion(domain: domain, type: .a),
                  question.domain == domain else { return nil }
            return (outputType, domain, false)
        case "DOMAIN-KEYWORD":
            guard HubTunnelCustomRule.validKeyword(lowered) else { return nil }
            return (type, lowered, false)
        case "IP-CIDR", "IP-CIDR6":
            var cidr = lowered
            let isIPv6 = cidr.contains(":")
            if !cidr.contains("/") { cidr += isIPv6 ? "/128" : "/32" }
            guard HubTunnelCustomRule.validCIDR(cidr, ipv6: isIPv6) else { return nil }
            // Trust the address family over the declared type; configs in
            // the wild put IPv6 ranges under IP-CIDR and vice versa.
            return (isIPv6 ? "IP-CIDR6" : "IP-CIDR", cidr, false)
        case "GEOIP", "GEOSITE", "RULE-SET":
            // The engine references a locally configured rule-set source
            // by name. A RULE-SET pointing at a remote list URL (the
            // Surge/Shadowrocket form) has no such source here — the
            // remote format is a plain list, not a sing-box JSON rule
            // set — so it is reported as invalid instead of importing a
            // reference that would fail at connect time.
            guard !lowered.contains("://"), HubTunnelRuleFeed.validName(lowered) else { return nil }
            return (type, lowered, true)
        default:
            return nil
        }
    }
}
