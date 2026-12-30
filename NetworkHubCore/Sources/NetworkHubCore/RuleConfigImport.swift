// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Result of importing an external rule configuration (Shadowrocket/Surge
/// `.conf`/`.sgmodule`, Clash YAML, Quantumult X filter lines, Loon
/// `[Rule]`, sing-box rule JSON, or plain rule text) into the custom
/// rule text understood by `HubTunnelCustomRule.parse`.
///
/// Nothing is dropped silently: every candidate rule line that does not
/// make it into `rulesText` is counted in exactly one of
/// `unsupportedTypeCount`, `invalidCount`, `duplicateCount`, or
/// `truncatedCount`, with a human-readable reason in `skippedDetails`,
/// and every policy that had to be mapped onto DIRECT/PROXY/REJECT is
/// counted in `mappedPolicyCount` with the original names listed in
/// `mappedPolicies`. Sections of a configuration file that are not
/// rule sections ([Proxy], [General], ...) never become rules; their
/// names are reported in `ignoredSections`.
public struct HubRuleConfigImportResult: Equatable, Sendable {
    public enum SourceFormat: String, Equatable, Sendable {
        /// A `[Rule]` section from a Shadowrocket/Surge/Loon config or module.
        case shadowrocketSurge
        /// The `rules:` list from a Clash (mihomo) YAML config.
        case clashYAML
        /// Bare rule lines with no surrounding configuration structure.
        case plainText
        /// A Quantumult X `[filter_local]` section (or bare QX lines).
        case quantumultX
        /// A sing-box route-rule / rule-set JSON document.
        case singBoxJSON
    }

    /// Rule text that can be stored as the custom rules verbatim. It
    /// always satisfies the engine limits (at most 20,000 lines, at most
    /// 4 MB, FINAL last when present).
    public let rulesText: String
    public let sourceFormat: SourceFormat
    /// Number of rules in `rulesText`, including FINAL when present.
    public let importedCount: Int
    /// Imported rules whose policy was not literally DIRECT, PROXY, or
    /// REJECT: REJECT variants (REJECT-DROP, REJECT-TINY, ...) map to
    /// REJECT and every other policy name (node groups, GLOBAL, ...)
    /// maps to PROXY.
    public let mappedPolicyCount: Int
    /// Unique original policy names that were mapped, in first-seen order.
    public let mappedPolicies: [String]
    /// Candidate lines whose rule type the tunnel cannot express
    /// (IP-ASN, USER-AGENT, unexpandable URL-REGEX, ...).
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
    /// Imported GEOIP/GEOSITE/RULE-SET rules (including references
    /// embedded in logical rules). These reference a rule-set source
    /// of the same name, which must be configured separately before
    /// connecting (the built-in China GEOIP set is attached
    /// automatically).
    public let referenceCount: Int
    /// One human-readable reason per skipped candidate (rule type,
    /// value, and why it could not be imported), capped at 500
    /// entries; the counters above stay exact past the cap.
    public let skippedDetails: [String]
    /// Names of non-rule sections found in a configuration file
    /// ([General], [Proxy], [Proxy Group], ...), in first-seen order.
    /// They are structure, not rules, and are never imported.
    public let ignoredSections: [String]

    public var skippedCount: Int {
        unsupportedTypeCount + invalidCount + duplicateCount + truncatedCount
    }
}

/// Parses external rule configurations into LilaShift custom rule text.
///
/// Supported rule types: DOMAIN, DOMAIN-SUFFIX, DOMAIN-KEYWORD,
/// DOMAIN-WILDCARD, DOMAIN-REGEX, IP-CIDR, IP-CIDR6, SRC-IP-CIDR,
/// DEST-PORT (also spelled DST-PORT), SRC-PORT, PROTOCOL, PROCESS-NAME,
/// GEOIP, GEOSITE, RULE-SET, AND/OR/NOT logical combinations, FINAL,
/// and MATCH (normalized to FINAL). Trailing flags such as
/// `no-resolve`, `extended-matching`, or `dns-failed` are ignored.
/// Values are normalized (lowercased, leading `*.`/`.` stripped from
/// suffixes, bare IPs widened to /32 or /128) and validated with the
/// same checks the tunnel engine applies, so the output never fails
/// `HubTunnelCustomRule.parse`. Types the sing-box route engine
/// cannot express at all (IP-ASN, USER-AGENT, most URL-REGEX) are
/// skipped per rule with a reason, never a whole-file failure.
public enum HubRuleConfigImporter {
    /// Engine limits mirrored from `HubTunnelCustomRule.parse`.
    static let lineLimit = HubTunnelTransport.ruleLineLimit
    static let byteLimit = HubTunnelTransport.ruleTextByteLimit
    static let detailLimit = 500

    /// Accept UTF-16 only when byte order is explicit. Never try to
    /// salvage arbitrary binary input as a partially valid rule file.
    public static func decodeFile(_ data: Data) throws -> String {
        guard data.count <= byteLimit else { throw HubError.tooLarge }
        let utf16 = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff])
        guard (!utf16 || data.count.isMultiple(of: 2)),
              let text = String(data: data, encoding: utf16 ? .utf16 : .utf8),
              !text.contains("\u{0}") else { throw HubError.invalidFormat }
        guard text.utf8.count <= byteLimit else { throw HubError.tooLarge }
        return text
    }

    public static func parse(_ text: String) -> HubRuleConfigImportResult {
        let extraction = extractCandidates(from: text)
        let candidates = extraction.lines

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
        var skippedDetails: [String] = []

        func recordMapped(_ name: String?) {
            guard let name else { return }
            mappedPolicyCount += 1
            if !mappedPolicies.contains(name) { mappedPolicies.append(name) }
        }
        func recordDetail(_ detail: String) {
            if skippedDetails.count < detailLimit { skippedDetails.append(detail) }
        }
        for preSkip in extraction.preSkips {
            switch preSkip {
            case .unsupported(let detail):
                unsupportedTypeCount += 1
                recordDetail(detail)
            case .invalid(let detail):
                invalidCount += 1
                recordDetail(detail)
            case .lines:
                break
            }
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
            case .unsupported(let detail):
                unsupportedTypeCount += 1
                recordDetail(detail)
            case .invalid(let detail):
                invalidCount += 1
                recordDetail(detail)
            case .lines(let converted):
                for rule in converted {
                    if rule.isFinal {
                        finalLine = rule.line
                        finalMappedPolicy = rule.mappedPolicy
                        continue
                    }
                    if seen.contains(rule.line) {
                        duplicateCount += 1
                        continue
                    }
                    let addedBytes = rule.line.utf8.count + (lines.isEmpty ? 0 : 1)
                    guard lines.count < nonFinalLineLimit, byteCount + addedBytes <= nonFinalByteLimit else {
                        truncatedCount += 1
                        truncatedCapacityCount += 1
                        continue
                    }
                    lines.append(rule.line)
                    seen.insert(rule.line)
                    byteCount += addedBytes
                    recordMapped(rule.mappedPolicy)
                    for name in rule.referenceNames {
                        referenceCount += 1
                        if !referencedFeedNames.contains(name) {
                            referencedFeedNames.append(name)
                        }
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
            sourceFormat: extraction.format,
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
            referenceCount: referenceCount,
            skippedDetails: skippedDetails,
            ignoredSections: extraction.ignoredSections
        )
    }

    // MARK: - Candidate extraction

    private struct Extraction {
        let format: HubRuleConfigImportResult.SourceFormat
        let lines: [String]
        let ignoredSections: [String]
        let preSkips: [Conversion]
    }

    private static func extractCandidates(from text: String) -> Extraction {
        var normalized = text
        if normalized.hasPrefix("\u{FEFF}") { normalized.removeFirst() }
        normalized = normalized
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        if let json = singBoxJSONExtraction(from: normalized) {
            return json
        }
        let rawLines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if let section = ruleSectionLines(in: rawLines) {
            return Extraction(format: section.format, lines: section.lines,
                              ignoredSections: section.ignored, preSkips: [])
        }
        if let yamlLines = clashRuleLines(in: rawLines) {
            return Extraction(format: .clashYAML, lines: yamlLines, ignoredSections: [], preSkips: [])
        }
        return Extraction(format: .plainText, lines: plainRuleLines(in: rawLines),
                          ignoredSections: [], preSkips: [])
    }

    private static func isCommentOrEmpty(_ trimmed: String) -> Bool {
        trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("//") || trimmed.hasPrefix(";")
    }

    /// Lines inside `[Rule]`/`[Rules]` sections (Shadowrocket, Surge,
    /// Loon) or a Quantumult X `[filter_local]` section, or nil when
    /// the text has no such section at all. Other sections ([Proxy],
    /// [Host], [URL Rewrite], module metadata, ...) never contribute
    /// candidates; their names are reported as ignored.
    private static func ruleSectionLines(
        in rawLines: [String]
    ) -> (format: HubRuleConfigImportResult.SourceFormat, lines: [String], ignored: [String])? {
        var found = false
        var format: HubRuleConfigImportResult.SourceFormat = .shadowrocketSurge
        var inRuleSection = false
        var lines: [String] = []
        var ignored: [String] = []
        for raw in rawLines {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") {
                let name = trimmed[trimmed.index(after: trimmed.startIndex)..<close]
                    .trimmingCharacters(in: .whitespaces)
                let lowered = name.lowercased()
                inRuleSection = lowered == "rule" || lowered == "rules" || lowered == "filter_local"
                if inRuleSection {
                    found = true
                    if lowered == "filter_local" { format = .quantumultX }
                } else if !ignored.contains(name) {
                    ignored.append(name)
                }
                continue
            }
            guard inRuleSection, !isCommentOrEmpty(trimmed) else { continue }
            lines.append(trimmed)
        }
        return found ? (format, lines, ignored) : nil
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

    private struct ConvertedLine {
        let line: String
        let mappedPolicy: String?
        let referenceNames: [String]
        let isFinal: Bool
    }

    private enum Conversion {
        case lines([ConvertedLine])
        case unsupported(String)
        case invalid(String)
    }

    private static let supportedTypes: Set<String> = [
        "DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "DOMAIN-WILDCARD", "DOMAIN-REGEX",
        "IP-CIDR", "IP-CIDR6", "SRC-IP-CIDR", "DEST-PORT", "SRC-PORT",
        "PROTOCOL", "PROCESS-NAME", "IP-ASN", "USER-AGENT", "URL-REGEX",
        "GEOIP", "GEOSITE", "RULE-SET", "FINAL", "MATCH",
        "AND", "OR", "NOT", "IP-PRIVATE"
    ]

    /// Quantumult X filter type spellings -> canonical rule types.
    private static let quantumultXTypes: [String: String] = [
        "HOST": "DOMAIN", "HOST-SUFFIX": "DOMAIN-SUFFIX",
        "HOST-KEYWORD": "DOMAIN-KEYWORD", "HOST-WILDCARD": "DOMAIN-WILDCARD",
        "IP6-CIDR": "IP-CIDR6"
    ]

    private static func normalizeType(_ raw: String) -> String {
        let upper = raw.trimmingCharacters(in: .whitespaces).uppercased()
            .replacingOccurrences(of: "_", with: "-")
        if let mapped = quantumultXTypes[upper] { return mapped }
        if upper == "DST-PORT" { return "DEST-PORT" }
        return upper
    }

    private static func firstFinal(in candidates: [String]) -> (line: String, mappedPolicy: String?)? {
        for candidate in candidates {
            if case .lines(let converted) = convert(candidate),
               let final = converted.first(where: \.isFinal) {
                return (final.line, final.mappedPolicy)
            }
        }
        return nil
    }

    private static func convert(_ candidate: String) -> Conversion {
        let trimmed = candidate.trimmingCharacters(in: .whitespaces)
        guard let firstComma = trimmed.firstIndex(of: ",") else {
            let type = normalizeType(trimmed)
            if type == "FINAL" || type == "MATCH" {
                return .invalid("\(trimmed)：FINAL 缺少策略")
            }
            return .unsupported("\(trimmed)：无法识别的规则行")
        }
        let type = normalizeType(String(trimmed[..<firstComma]))
        guard supportedTypes.contains(type) else {
            return .unsupported("\(trimmed.prefix(80))：规则类型 \(type) 暂不支持")
        }
        if ["AND", "OR", "NOT"].contains(type) {
            return convertLogical(type: type, candidate: trimmed)
        }

        let parts = trimmed.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        if type == "FINAL" || type == "MATCH" {
            guard parts.count >= 2, let policy = mapPolicy(parts[1]) else {
                return .invalid("\(trimmed.prefix(80))：FINAL 策略无效")
            }
            return .lines([ConvertedLine(line: "FINAL, \(policy.name)", mappedPolicy: policy.mappedFrom,
                                         referenceNames: [], isFinal: true)])
        }

        if type == "DEST-PORT" || type == "SRC-PORT" {
            return convertPorts(type: type, parts: parts, original: trimmed)
        }

        guard parts.count >= 3, let policy = mapPolicy(parts[2]) else {
            return .invalid("\(trimmed.prefix(80))：缺少有效策略")
        }
        // Parts beyond the policy are flags (no-resolve, extended-matching,
        // pre-matching, ...) and do not change where traffic goes.
        let rawValue = parts[1]
        switch type {
        case "IP-ASN":
            return .unsupported("IP-ASN, \(rawValue)：sing-box 路由不支持按自治系统号（ASN）匹配")
        case "USER-AGENT":
            return .unsupported("USER-AGENT, \(rawValue)：sing-box 路由不按 User-Agent 匹配")
        case "URL-REGEX":
            guard let regex = urlRegexDomainPattern(rawValue) else {
                return .unsupported("URL-REGEX, \(rawValue.prefix(60))：只能按域名匹配，无法等价转换整条 URL 正则")
            }
            return .lines([ConvertedLine(line: "DOMAIN-REGEX, \(regex), \(policy.name)",
                                         mappedPolicy: policy.mappedFrom, referenceNames: [], isFinal: false)])
        case "DOMAIN-WILDCARD":
            guard let regex = wildcardPattern(rawValue) else {
                return .invalid("DOMAIN-WILDCARD, \(rawValue)：通配域名无效")
            }
            return .lines([ConvertedLine(line: "DOMAIN-REGEX, \(regex), \(policy.name)",
                                         mappedPolicy: policy.mappedFrom, referenceNames: [], isFinal: false)])
        case "DOMAIN-REGEX":
            guard HubTunnelCustomRule.validRegex(rawValue) else {
                return .invalid("DOMAIN-REGEX, \(rawValue.prefix(60))：正则无效或过长")
            }
            return .lines([ConvertedLine(line: "DOMAIN-REGEX, \(rawValue), \(policy.name)",
                                         mappedPolicy: policy.mappedFrom, referenceNames: [], isFinal: false)])
        case "PROCESS-NAME":
            guard !rawValue.isEmpty, rawValue.utf8.count <= 255 else {
                return .invalid("PROCESS-NAME：进程名无效")
            }
            return .lines([ConvertedLine(line: "PROCESS-NAME, \(rawValue), \(policy.name)",
                                         mappedPolicy: policy.mappedFrom, referenceNames: [], isFinal: false)])
        case "PROTOCOL":
            guard let mapped = protocolMapping(rawValue) else {
                return .unsupported("PROTOCOL, \(rawValue)：该协议标记无法映射到 sing-box 路由")
            }
            if let skip = mapped.skip {
                return .unsupported("PROTOCOL, \(rawValue)：\(skip)")
            }
            return .lines([ConvertedLine(line: "PROTOCOL, \(mapped.value), \(policy.name)",
                                         mappedPolicy: policy.mappedFrom, referenceNames: [], isFinal: false)])
        case "IP-PRIVATE":
            // Internal type produced by the sing-box JSON path for
            // ip_is_private rules: expands to the IANA special-purpose
            // ranges sing-box itself treats as private.
            let cidrs = privateCIDRs.map { "\($0.contains(":") ? "IP-CIDR6" : "IP-CIDR"), \($0), \(policy.name)" }
            return .lines(cidrs.map {
                ConvertedLine(line: $0, mappedPolicy: policy.mappedFrom, referenceNames: [], isFinal: false)
            })
        default:
            guard let value = normalizedValue(type: type, raw: rawValue) else {
                return .invalid("\(type), \(rawValue.prefix(60))：值无效")
            }
            return .lines([ConvertedLine(line: "\(value.type), \(value.value), \(policy.name)",
                                         mappedPolicy: policy.mappedFrom,
                                         referenceNames: value.isReference ? [value.value] : [],
                                         isFinal: false)])
        }
    }

    /// DEST-PORT / SRC-PORT accept one port, one range, or a comma
    /// list of ports; the policy is the first following token that
    /// names one, and anything after it is flags.
    private static func convertPorts(type: String, parts: [String], original: String) -> Conversion {
        guard parts.count >= 3 else {
            return .invalid("\(original.prefix(80))：缺少端口或策略")
        }
        var policyIndex: Int?
        for index in 2..<parts.count {
            let before = parts[1..<index]
            guard before.allSatisfy({ portToken($0) != nil }) else { break }
            // A policy token must contain a letter: a bare number in
            // this position is another port of the list, not a named
            // policy group (mapPolicy would otherwise map "853" to
            // PROXY and truncate the port list).
            if parts[index].contains(where: \.isLetter), mapPolicy(parts[index]) != nil {
                policyIndex = index
                break
            }
        }
        guard let index = policyIndex, let policy = mapPolicy(parts[index]) else {
            return .invalid("\(original.prefix(80))：端口或策略无效")
        }
        var converted: [ConvertedLine] = []
        for token in parts[1..<index] {
            guard let port = portToken(token) else {
                return .invalid("\(type), \(token)：端口无效")
            }
            converted.append(ConvertedLine(line: "\(type), \(port), \(policy.name)",
                                           mappedPolicy: policy.mappedFrom,
                                           referenceNames: [], isFinal: false))
        }
        return .lines(converted)
    }

    /// "853" stays a single port; "1000-2000" becomes the internal
    /// "1000:2000" range form; "1000:2000" passes through.
    private static func portToken(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespaces)
        if let port = HubTunnelCustomRule.validPort(value) { return port }
        if value.contains("-") {
            let bounds = value.split(separator: "-", omittingEmptySubsequences: false)
            guard bounds.count == 2 else { return nil }
            return HubTunnelCustomRule.validPortRange("\(bounds[0]):\(bounds[1])")
        }
        return HubTunnelCustomRule.validPortRange(value)
    }

    /// Surge/Clash PROTOCOL spellings -> the engine's canonical
    /// values. TCP/UDP become network matchers; DoH/DoT describe the
    /// DNS transport itself, which route rules cannot select on.
    private static func protocolMapping(_ raw: String) -> (value: String, skip: String?)? {
        let upper = raw.trimmingCharacters(in: .whitespaces).uppercased()
        switch upper {
        case "TCP": return ("tcp", nil)
        case "UDP": return ("udp", nil)
        case "HTTP": return ("http", nil)
        case "HTTPS", "TLS": return ("tls", nil)
        case "QUIC": return ("quic", nil)
        case "DNS": return ("dns", nil)
        case "STUN": return ("stun", nil)
        case "BITTORRENT": return ("bittorrent", nil)
        case "DTLS": return ("dtls", nil)
        case "SSH": return ("ssh", nil)
        case "NTP": return ("ntp", nil)
        case "DOH", "DOT":
            return ("", "PROTOCOL,\(upper) 描述的是 DNS 传输方式，路由规则无法按它匹配")
        default:
            let lowered = upper.lowercased()
            if ["tcp", "udp", "http", "tls", "quic", "dns", "stun", "bittorrent", "dtls", "ssh", "ntp"].contains(lowered) {
                return (lowered, nil)
            }
            return nil
        }
    }

    /// `*.example.com`, `www.*.example.com`, `*example*` -> an anchored
    /// domain regex. Only `*`/`?` wildcards and plain domain characters
    /// are convertible.
    private static func wildcardPattern(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespaces).lowercased()
        guard !value.isEmpty, value.utf8.count <= 253 else { return nil }
        var regex = "^"
        for character in value {
            switch character {
            case "*": regex += ".*"
            case "?": regex += "."
            case ".": regex += "\\."
            case "-": regex.append(character)
            case "a"..."z", "0"..."9": regex.append(character)
            default: return nil
            }
        }
        regex += "$"
        guard HubTunnelCustomRule.validRegex(regex) else { return nil }
        return regex
    }

    /// Extracts the host matcher from a URL regex when the pattern is
    /// scheme-anchored and its host part uses only literal characters,
    /// escaped dots and wildcards (`^https?://.*\.example\.com/...`).
    /// Anything richer (character classes, groups, alternation) has no
    /// domain-only equivalent and is skipped by the caller.
    private static func urlRegexDomainPattern(_ raw: String) -> String? {
        var rest = raw.trimmingCharacters(in: .whitespaces)
        for prefix in ["^https?://", "^http://", "^https://", "^http(s)?://"] {
            if rest.hasPrefix(prefix) { rest = String(rest.dropFirst(prefix.count)); break }
        }
        // Take the host part: everything up to the first unescaped '/'.
        var host = ""
        var index = rest.startIndex
        while index < rest.endIndex {
            let character = rest[index]
            if character == "\\" {
                let next = rest.index(after: index)
                guard next < rest.endIndex else { return nil }
                host.append(character)
                host.append(rest[next])
                index = rest.index(after: next)
                continue
            }
            if character == "/" { break }
            host.append(character)
            index = rest.index(after: index)
        }
        guard !host.isEmpty, host.count <= 253 else { return nil }
        var regex = "^"
        var hostIndex = host.startIndex
        while hostIndex < host.endIndex {
            let character = host[hostIndex]
            if character == "\\" {
                let next = host.index(after: hostIndex)
                guard next < host.endIndex, host[next] == "." else { return nil }
                regex += "\\."
                hostIndex = host.index(after: next)
                continue
            }
            switch character {
            case "*": regex += ".*"
            case ".": regex += "\\."
            case "a"..."z", "A"..."Z", "0"..."9", "-": regex.append(character)
            default: return nil
            }
            hostIndex = host.index(after: hostIndex)
        }
        regex += "($|/.*)"
        guard HubTunnelCustomRule.validRegex(regex) else { return nil }
        return regex
    }

    private static let privateCIDRs: [String] = [
        "0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8",
        "169.254.0.0/16", "172.16.0.0/12", "192.0.0.0/24", "192.0.2.0/24",
        "192.168.0.0/16", "198.18.0.0/15", "198.51.100.0/24",
        "203.0.113.0/24", "224.0.0.0/4", "240.0.0.0/4",
        "::/128", "::1/128", "64:ff9b::/96", "100::/64", "2001::/32",
        "2001:10::/28", "2001:db8::/32", "fc00::/7", "fe80::/10", "ff00::/8"
    ]

    // MARK: - Logical rules

    /// AND/OR/NOT candidates come in two shapes:
    /// - the parenthesized user-config form
    ///   `AND,((DOMAIN,example.com),(GEOIP,CN)),DIRECT`: a parenthesized
    ///   group of parenthesized sub-rules, then the policy;
    /// - the stored token form `AND, DOMAIN=example.com;GEOIP=cn,
    ///   DIRECT`, which the structured importers (the sing-box JSON
    ///   path) emit for conjunctive and logical objects.
    /// Both validate their sub-rules through the same path and are
    /// stored as `TYPE=value` pairs joined by `;`.
    private static func convertLogical(type: String, candidate: String) -> Conversion {
        if !candidate.contains("(") {
            return convertLogicalTokenForm(type: type, candidate: candidate)
        }
        guard let open = candidate.firstIndex(of: "(") else {
            return .invalid("\(candidate.prefix(80))：逻辑规则缺少子规则组")
        }
        // Find the close paren matching the first open paren.
        var depth = 0
        var groupEnd: String.Index?
        var index = open
        while index < candidate.endIndex {
            if candidate[index] == "(" { depth += 1 }
            if candidate[index] == ")" {
                depth -= 1
                if depth == 0 { groupEnd = index; break }
            }
            index = candidate.index(after: index)
        }
        guard let groupEnd else {
            return .invalid("\(candidate.prefix(80))：逻辑规则括号不配对")
        }
        let group = candidate[open...groupEnd]
        let tail = candidate[candidate.index(after: groupEnd)...]
        let tailParts = tail.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let policyRaw = tailParts.first, let policy = mapPolicy(policyRaw) else {
            return .invalid("\(candidate.prefix(80))：逻辑规则缺少有效策略")
        }
        // Sub-rules are the depth-1 parenthesized chunks of the group.
        var subrules: [String] = []
        var cursor = group.index(after: group.startIndex) // skip outer (
        let groupLimit = group.index(before: group.endIndex) // outer )
        while cursor < groupLimit {
            guard group[cursor] == "(" else {
                return .invalid("\(candidate.prefix(80))：逻辑子规则格式无效")
            }
            var subDepth = 0
            var subEnd: String.Index?
            var scan = cursor
            while scan <= groupLimit {
                if group[scan] == "(" { subDepth += 1 }
                if group[scan] == ")" {
                    subDepth -= 1
                    if subDepth == 0 { subEnd = scan; break }
                }
                scan = group.index(after: scan)
            }
            guard let subEnd else {
                return .invalid("\(candidate.prefix(80))：逻辑子规则括号不配对")
            }
            subrules.append(String(group[group.index(after: cursor)..<subEnd]))
            cursor = group.index(after: subEnd)
            if cursor < groupLimit, group[cursor] == "," {
                cursor = group.index(after: cursor)
            }
        }
        guard !subrules.isEmpty, subrules.count <= 16 else {
            return .invalid("\(candidate.prefix(80))：逻辑子规则数量无效")
        }
        var tokens: [String] = []
        var references: [String] = []
        for subrule in subrules {
            switch subruleToken(subrule) {
            case .token(let token, let reference):
                tokens.append(token)
                if let reference, !references.contains(reference) { references.append(reference) }
            case .skip(let detail):
                return .unsupported("\(type) 逻辑规则未导入：\(detail)")
            }
        }
        return .lines([ConvertedLine(line: "\(type), \(tokens.joined(separator: ";")), \(policy.name)",
                                     mappedPolicy: policy.mappedFrom,
                                     referenceNames: references, isFinal: false)])
    }

    /// The stored token form of a logical rule:
    /// `AND, DOMAIN=example.com;GEOIP=cn, DIRECT`. The policy is the
    /// final comma-separated segment; the tokens before it are
    /// `TYPE=value` pairs joined by `;`. Each token is re-validated
    /// through the parenthesized form's sub-rule path, so both shapes
    /// accept exactly the same sub-rules and record the same feed
    /// references.
    private static func convertLogicalTokenForm(type: String, candidate: String) -> Conversion {
        guard let firstComma = candidate.firstIndex(of: ",") else {
            return .invalid("\(candidate.prefix(80))：逻辑规则缺少子规则组")
        }
        let rest = candidate[candidate.index(after: firstComma)...]
            .trimmingCharacters(in: .whitespaces)
        guard let policyComma = rest.lastIndex(of: ",") else {
            return .invalid("\(candidate.prefix(80))：逻辑规则缺少有效策略")
        }
        let policyRaw = rest[rest.index(after: policyComma)...]
            .trimmingCharacters(in: .whitespaces)
        guard let policy = mapPolicy(policyRaw) else {
            return .invalid("\(candidate.prefix(80))：逻辑规则缺少有效策略")
        }
        let rawTokens = rest[..<policyComma]
            .split(separator: ";", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !rawTokens.isEmpty, rawTokens.count <= 16 else {
            return .invalid("\(candidate.prefix(80))：逻辑子规则数量无效")
        }
        var tokens: [String] = []
        var references: [String] = []
        for rawToken in rawTokens {
            guard let equals = rawToken.firstIndex(of: "=") else {
                return .invalid("\(candidate.prefix(80))：逻辑子规则「\(rawToken.prefix(40))」格式无效")
            }
            let tokenType = String(rawToken[..<equals])
            let tokenValue = String(rawToken[rawToken.index(after: equals)...])
            switch subruleToken("\(tokenType),\(tokenValue)") {
            case .token(let token, let reference):
                tokens.append(token)
                if let reference, !references.contains(reference) { references.append(reference) }
            case .skip(let detail):
                return .unsupported("\(type) 逻辑规则未导入：\(detail)")
            }
        }
        return .lines([ConvertedLine(line: "\(type), \(tokens.joined(separator: ";")), \(policy.name)",
                                     mappedPolicy: policy.mappedFrom,
                                     referenceNames: references, isFinal: false)])
    }

    private enum SubruleResult {
        case token(String, String?)
        case skip(String)
    }

    /// One logical sub-rule (`DOMAIN,example.com`) -> its stored
    /// `TYPE=value` token. Flags inside sub-rules are ignored.
    private static func subruleToken(_ subrule: String) -> SubruleResult {
        let parts = subrule.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2 else { return .skip("子规则「\(subrule.prefix(40))」格式无效") }
        let type = normalizeType(parts[0])
        let rawValue = parts[1]
        switch type {
        case "IP-ASN":
            return .skip("IP-ASN 子规则无法按 ASN 匹配")
        case "USER-AGENT":
            return .skip("USER-AGENT 子规则无法按 User-Agent 匹配")
        case "URL-REGEX":
            guard let regex = urlRegexDomainPattern(rawValue) else {
                return .skip("URL-REGEX 子规则无法等价转换")
            }
            return .token("DOMAIN-REGEX=\(regex)", nil)
        case "DOMAIN-WILDCARD":
            guard let regex = wildcardPattern(rawValue) else {
                return .skip("DOMAIN-WILDCARD 子规则「\(rawValue)」无效")
            }
            return .token("DOMAIN-REGEX=\(regex)", nil)
        case "DOMAIN-REGEX":
            guard HubTunnelCustomRule.validRegex(rawValue), !rawValue.contains(";") else {
                return .skip("DOMAIN-REGEX 子规则无效")
            }
            return .token("DOMAIN-REGEX=\(rawValue)", nil)
        case "PROCESS-NAME":
            guard !rawValue.isEmpty, rawValue.utf8.count <= 255, !rawValue.contains(";"), !rawValue.contains("=") else {
                return .skip("PROCESS-NAME 子规则无效")
            }
            return .token("PROCESS-NAME=\(rawValue)", nil)
        case "PROTOCOL":
            guard let mapped = protocolMapping(rawValue), mapped.skip == nil else {
                return .skip("PROTOCOL 子规则「\(rawValue)」无法映射")
            }
            return .token("PROTOCOL=\(mapped.value)", nil)
        case "DEST-PORT", "SRC-PORT":
            guard let port = portToken(rawValue) else {
                return .skip("\(type) 子规则「\(rawValue)」无效")
            }
            return .token("\(type)=\(port)", nil)
        case "DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD",
             "IP-CIDR", "IP-CIDR6", "SRC-IP-CIDR", "GEOIP", "GEOSITE", "RULE-SET":
            guard let value = normalizedValue(type: type, raw: rawValue) else {
                return .skip("\(type) 子规则「\(rawValue.prefix(40))」无效")
            }
            return .token("\(value.type)=\(value.value)", value.isReference ? value.value : nil)
        default:
            return .skip("子规则类型 \(type) 暂不支持")
        }
    }

    // MARK: - Policies and simple values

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
        case "IP-CIDR", "IP-CIDR6", "SRC-IP-CIDR":
            var cidr = lowered
            let isIPv6 = cidr.contains(":")
            if !cidr.contains("/") { cidr += isIPv6 ? "/128" : "/32" }
            guard HubTunnelCustomRule.validCIDR(cidr, ipv6: isIPv6) else { return nil }
            // Trust the address family over the declared type; configs in
            // the wild put IPv6 ranges under IP-CIDR and vice versa.
            if type == "SRC-IP-CIDR" { return (type, cidr, false) }
            return (isIPv6 ? "IP-CIDR6" : "IP-CIDR", cidr, false)
        case "GEOIP", "GEOSITE", "RULE-SET":
            // The engine references a locally configured rule-set source
            // by name (remote payloads in classical/domain/ipcidr/YAML
            // shapes are converted when the source is fetched). A
            // RULE-SET pointing at a remote list URL has no name here,
            // so it is reported as invalid instead of importing a
            // reference that would fail at connect time.
            guard !lowered.contains("://"), HubTunnelRuleFeed.validName(lowered) else { return nil }
            return (type, lowered, true)
        default:
            return nil
        }
    }
}

extension HubRuleConfigImporter {
    // MARK: - sing-box JSON extraction

    /// Detects a sing-box rule document: a JSON object with a `rules`
    /// array of objects (a route config's rule list or a rule-set
    /// file). Each object is flattened into canonical candidate lines
    /// for the normal pipeline:
    ///
    /// - one matcher field with any number of values -> one line per
    ///   value (values within a field are alternatives, like lines);
    /// - several matcher fields with exactly one value each -> one
    ///   AND line (fields within an object are conjunctive);
    /// - several fields with several values -> inexpressible without
    ///   nesting, skipped with a reason;
    /// - `{"type": "logical", ...}` objects -> AND/OR/NOT lines when
    ///   their sub-rules flatten the same way;
    /// - objects with no policy (bare rule-set entries) -> skipped
    ///   with a reason: a set has no routing decision of its own and
    ///   belongs behind a RULE-SET reference instead.
    private static func singBoxJSONExtraction(from text: String) -> Extraction? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let objects = root["rules"] as? [[String: Any]] else { return nil }

        var lines: [String] = []
        var preSkips: [Conversion] = []
        for object in objects {
            let (converted, skips) = jsonRuleLines(object)
            lines += converted
            preSkips += skips
        }
        return Extraction(format: .singBoxJSON, lines: lines, ignoredSections: [], preSkips: preSkips)
    }

    private static func jsonValues(_ value: Any?) -> [String] {
        if let list = value as? [Any] {
            return list.flatMap { jsonValues($0) }
        }
        if let text = value as? String { return [text] }
        if let number = value as? NSNumber, String(cString: number.objCType) != "c" {
            return [number.stringValue]
        }
        if let flag = value as? Bool { return [flag ? "true" : "false"] }
        return []
    }

    /// Field name -> canonical line type for sing-box rule objects.
    private static let jsonFieldTypes: [(field: String, type: String)] = [
        ("domain", "DOMAIN"), ("domain_suffix", "DOMAIN-SUFFIX"),
        ("domain_keyword", "DOMAIN-KEYWORD"), ("domain_regex", "DOMAIN-REGEX"),
        ("geosite", "GEOSITE"), ("geoip", "GEOIP"),
        ("ip_cidr", "IP-CIDR"), ("source_ip_cidr", "SRC-IP-CIDR"),
        ("port", "DEST-PORT"), ("port_range", "DEST-PORT"),
        ("source_port", "SRC-PORT"), ("source_port_range", "SRC-PORT"),
        ("protocol", "PROTOCOL"), ("process_name", "PROCESS-NAME"),
        ("rule_set", "RULE-SET")
    ]

    private static func jsonRuleLines(_ object: [String: Any]) -> (lines: [String], skips: [Conversion]) {
        var skips: [Conversion] = []
        // Logical rules carry their matchers in sub-objects.
        if (object["type"] as? String) == "logical" {
            return jsonLogicalLines(object)
        }
        let policy: String
        if (object["action"] as? String) == "reject" {
            policy = "REJECT"
        } else if let outbound = object["outbound"] as? String, !outbound.isEmpty {
            policy = outbound
        } else {
            return ([], [.invalid("sing-box 规则集条目没有策略（outbound）：它本身不做路由决定，请在规则集来源中配置后用 RULE-SET 引用")])
        }
        var fields: [(type: String, values: [String])] = []
        var unknownKeys: [String] = []
        let knownKeys = Set(jsonFieldTypes.map(\.field))
            .union(["outbound", "action", "invert", "type", "ip_is_private", "network"])
        for key in object.keys where !knownKeys.contains(key) {
            unknownKeys.append(key)
        }
        if !unknownKeys.isEmpty {
            skips.append(.unsupported("sing-box 规则字段 \(unknownKeys.sorted().joined(separator: "、")) 暂不支持，已跳过该条的部分字段"))
        }
        for (field, type) in jsonFieldTypes {
            let values = jsonValues(object[field])
            if !values.isEmpty { fields.append((type, values)) }
        }
        if let network = object["network"] as? String {
            fields.append(("PROTOCOL", [network]))
        } else if let networks = object["network"] as? [Any] {
            for value in jsonValues(networks) { fields.append(("PROTOCOL", [value])) }
        }
        let inverted = (object["invert"] as? Bool) == true
        if (object["ip_is_private"] as? Bool) == true {
            fields.append(("IP-PRIVATE", ["all"]))
        } else if (object["ip_is_private"] as? Bool) == false {
            skips.append(.unsupported("ip_is_private=false（非私有地址匹配）无法等价转换"))
        }
        guard !fields.isEmpty else {
            return ([], skips + [.invalid("sing-box 规则条目没有可转换的匹配字段")])
        }
        if fields.count == 1, !inverted {
            let (type, values) = fields[0]
            return (values.map { "\(type), \($0), \(policy)" }, skips)
        }
        // Conjunctive objects: every field must contribute exactly
        // one value, otherwise the combination needs nesting.
        guard fields.allSatisfy({ $0.values.count == 1 }) else {
            return ([], skips + [.unsupported("sing-box 多字段多值组合规则无法等价转换（需要嵌套逻辑）")])
        }
        let tokens = fields.map { "\($0.type)=\($0.values[0])" }
        let line = "\(inverted ? "NOT" : "AND"), \(tokens.joined(separator: ";")), \(policy)"
        return ([line], skips)
    }

    private static func jsonLogicalLines(_ object: [String: Any]) -> (lines: [String], skips: [Conversion]) {
        let mode = (object["mode"] as? String) ?? "and"
        let inverted = (object["invert"] as? Bool) == true
        let policy: String
        if (object["action"] as? String) == "reject" {
            policy = "REJECT"
        } else if let outbound = object["outbound"] as? String, !outbound.isEmpty {
            policy = outbound
        } else {
            return ([], [.invalid("sing-box 逻辑规则没有策略（outbound）")])
        }
        guard mode == "and" || mode == "or" else {
            return ([], [.unsupported("sing-box 逻辑规则 mode=\(mode) 暂不支持")])
        }
        if inverted, mode == "or" {
            return ([], [.unsupported("sing-box 逻辑规则的 invert + or 组合无法等价转换")])
        }
        guard let subObjects = object["rules"] as? [[String: Any]], !subObjects.isEmpty else {
            return ([], [.invalid("sing-box 逻辑规则缺少子规则")])
        }
        var tokens: [String] = []
        var skips: [Conversion] = []
        for sub in subObjects {
            let (subLines, subSkips) = jsonRuleLines(sub.withPolicy(policy))
            skips += subSkips
            // A sub-object flattening to more than one line is an OR
            // inside the combination, which the line format cannot
            // nest; a sub-object flattening to an AND line contributes
            // its tokens only under an AND parent.
            if subLines.count == 1, !subLines[0].hasPrefix("AND, "), !subLines[0].hasPrefix("NOT, ") {
                let parts = subLines[0].split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false)
                if parts.count == 3 {
                    tokens.append("\(parts[0])=\(parts[1])")
                    continue
                }
            }
            if subLines.count == 1, subLines[0].hasPrefix("AND, "), mode == "and", !inverted {
                let inner = subLines[0].dropFirst(5)
                if let split = inner.range(of: ", ", options: .backwards) {
                    tokens += inner[..<split.lowerBound].split(separator: ";").map(String.init)
                    continue
                }
            }
            return ([], skips + [.unsupported("sing-box 逻辑子规则无法等价展平（需要嵌套逻辑）")])
        }
        let type = inverted ? "NOT" : (mode == "or" ? "OR" : "AND")
        return (["\(type), \(tokens.joined(separator: ";")), \(policy)"], skips)
    }
}

private extension Dictionary where Key == String, Value == Any {
    /// A copy of a sing-box rule object with a policy attached, so a
    /// logical rule's sub-objects can reuse the plain flattener (their
    /// own outbound/action, if any, is overridden by the parent's).
    func withPolicy(_ policy: String) -> [String: Any] {
        var copy = self
        if policy == "REJECT" {
            copy["action"] = "reject"
            copy.removeValue(forKey: "outbound")
        } else {
            copy["outbound"] = policy
            copy.removeValue(forKey: "action")
        }
        return copy
    }
}
