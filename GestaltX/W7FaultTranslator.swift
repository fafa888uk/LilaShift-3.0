// SPDX-License-Identifier: GPL-3.0-only
// W7 structured fault translator (LilaShift 5.0.0, Wave 2:
// AppleLens iOS subset) — turns pasted system-log text into
// structured, readable explanations.
//
// The eight rules are AppleLens's `DiagnosticTranslator` table
// (Kianuni/AppleLens README §2, MIT, v1.2.0), reimplemented here
// as pure string matching over text the user pastes or imports.
// Six of the eight overlap LilaShift's existing FAQ and checks
// (PCC 32033 / 1009, guzzoni misrouting, #266, the 27.3 CH
// policy lock); this file is the structured, importable form of
// those rules — the gap the audit named — plus the genuinely new
// eighth rule, UAF model-asset progress parsing.
//
// Honesty rules, enforced by the types:
//   • A translation is only produced when its trigger is present
//     in the supplied text. No trigger, no translation: pasting
//     unrelated text yields an empty result, never a guessed
//     diagnosis.
//   • Evidence is quoted lines from the supplied text (at most
//     three per rule, truncated to 300 characters), never
//     synthesized.
//   • The UAF rule reports only what the log actually states: a
//     `progressFraction` number when one is present (clamped to
//     0...1), and the readiness components named in the text
//     (ASR / NLRouter / IntelligenceFlow). A missing fraction is
//     reported as missing, never as 0.
//   • Titles and details are localized through `L()`; the rule
//     codes are stable machine identifiers, not user text.
import Foundation

/// The eight AppleLens fault rules, in the README's order.
enum W7FaultCode: String, CaseIterable, Sendable {
    case pcc32033
    case pccQUICBlocked
    case pcc1009Cooldown
    case pcc1009Quota
    case ios273CHPolicyLock
    case siriGuzzoniMisroute
    case gestaltSlot266
    case uafModelAsset
}

/// The parsed UnifiedAssetFramework model-download status from
/// a log: the download fraction when the log states one, and
/// the readiness components the log names.
struct W7UAFProgress: Equatable, Sendable {
    /// The `progressFraction` from the log, clamped to 0...1, or
    /// `nil` when the log states no fraction.
    let progressFraction: Double?
    /// Readiness components named in the log, in fixed order.
    let components: [String]
    /// The log lines the progress was read from (at most three).
    let matchedLines: [String]

    static let componentNames = ["ASR", "NLRouter", "IntelligenceFlow"]
}

/// One structured translation of a fault found in the text.
struct W7FaultTranslation: Equatable, Sendable, Identifiable {
    var id: String { code.rawValue }
    let code: W7FaultCode
    let severity: FaultSeverity
    let title: String
    /// One sentence stating why it happened and what to try.
    let detail: String
    /// Quoted lines from the supplied text (at most three).
    let evidence: [String]
    /// Only set for the UAF rule.
    let uafProgress: W7UAFProgress?

    /// The localized title for a rule code.
    static func title(for code: W7FaultCode) -> String {
        switch code {
        case .pcc32033:
            return L("PCC blind-token leak (Code 32033)")
        case .pccQUICBlocked:
            return L("PCC QUIC blocked (UDP 443)")
        case .pcc1009Cooldown:
            return L("PCC cooling down (Code 1009)")
        case .pcc1009Quota:
            return L("PCC server quota (Code 1009)")
        case .ios273CHPolicyLock:
            return L("iOS 27.3 region policy lock")
        case .siriGuzzoniMisroute:
            return L("Siri gateway misrouted by proxy")
        case .gestaltSlot266:
            return L("Personal Translator slot aborted (#266)")
        case .uafModelAsset:
            return L("Model download in progress (UAF)")
        }
    }

    /// The localized detail (why + what to try) for a rule code.
    static func detail(for code: W7FaultCode) -> String {
        switch code {
        case .pcc32033:
            return L("The blind-token domain failed, so the request leaked to a direct connection. Route issuer.apple.com through a US node that supports UDP, then restart the device.")
        case .pccQUICBlocked:
            return L("The UDP 443 path to the PCC relay timed out, so the QUIC handshake never completed. Switch to a node that allows UDP 443 and try again.")
        case .pcc1009Cooldown:
            return L("The device cached a cooldown timer, so new requests wait. Fix the routing rules first, then power the device off and on once to clear the cache.")
        case .pcc1009Quota:
            return L("Apple's server is rate-limiting tokens for this route, usually because the node is shared. Stop retrying and wait a few hours.")
        case .ios273CHPolicyLock:
            return L("The system reads the region policy from hardware on this version, so the cached region cannot change it. Do not inject a slot -1 key; check compatibility instead.")
        case .siriGuzzoniMisroute:
            return L("The Siri gateway went through a proxy or a Fake-IP address instead of a direct connection. Add a skip-proxy and always-real-ip rule for guzzoni.apple.com, then use a direct route.")
        case .gestaltSlot266:
            return L("The #266 slot baseline is abnormal, so the model catalogue aborts. Re-run the one-tap unlock to repair the slot, then re-read the device.")
        case .uafModelAsset:
            return L("The on-device model is still downloading. Wait for the download to finish and check the readiness of ASR, NLRouter and IntelligenceFlow again.")
        }
    }
}

enum W7FaultTranslator {
    /// The maximum evidence lines kept per rule, and the maximum
    /// characters kept per quoted line.
    static let maximumEvidenceLines = 3
    static let maximumEvidenceLength = 300

    /// Translates log text into structured translations, one per
    /// matching rule, in rule order. Returns an empty array when
    /// no rule matches — never a guessed diagnosis.
    static func translate(_ text: String) -> [W7FaultTranslation] {
        let lower = text.lowercased()
        let lines = text.components(separatedBy: .newlines)
        var translations: [W7FaultTranslation] = []
        func add(_ code: W7FaultCode, severity: FaultSeverity, evidence: [String]) {
            translations.append(W7FaultTranslation(
                code: code, severity: severity,
                title: W7FaultTranslation.title(for: code),
                detail: W7FaultTranslation.detail(for: code),
                evidence: evidence,
                uafProgress: code == .uafModelAsset ? parseUAFProgress(text) : nil))
        }
        if lower.contains("32033") {
            add(.pcc32033, severity: .warning,
                evidence: matchingLines(lines, containing: ["32033", "issuer.apple.com"]))
        }
        if lower.contains("quic-block")
            || (lower.contains("apple-relay") && lower.contains("udp")
                && (lower.contains("timeout") || lower.contains("timed out")
                    || lower.contains("unreachable"))) {
            add(.pccQUICBlocked, severity: .warning,
                evidence: matchingLines(lines, containing: ["QUIC-BLOCK", "apple-relay"]))
        }
        if lower.contains("1009") {
            if lower.contains("retry-after") {
                add(.pcc1009Cooldown, severity: .info,
                    evidence: matchingLines(lines, containing: ["1009", "retry-after"]))
            } else {
                add(.pcc1009Quota, severity: .warning,
                    evidence: matchingLines(lines, containing: ["1009"]))
            }
        }
        if lower.contains("no cn region policy on a ch region code device") {
            add(.ios273CHPolicyLock, severity: .error,
                evidence: matchingLines(lines, containing: ["no CN region policy"]))
        }
        if (lower.contains("guzzoni.apple.com") || lower.contains("siri.apple.com"))
            && (lower.contains("198.18") || lower.contains("proxy")) {
            add(.siriGuzzoniMisroute, severity: .warning,
                evidence: matchingLines(lines, containing: ["guzzoni.apple.com", "siri.apple.com", "198.18"]))
        }
        if (lower.contains("#266") || lower.contains("personal translator"))
            && (lower.contains("modelcatalog") || lower.contains("abort")) {
            add(.gestaltSlot266, severity: .warning,
                evidence: matchingLines(lines, containing: ["#266", "Personal Translator", "ModelCatalog"]))
        }
        if lower.contains("unifiedassetframework")
            || lower.contains("progressfraction")
            || lower.contains("adassetmanager") {
            add(.uafModelAsset, severity: .info,
                evidence: matchingLines(lines, containing: ["UnifiedAssetFramework", "progressFraction", "ADAssetManager"]))
        }
        return translations
    }

    /// Parses UAF model-download progress from log text: the first
    /// `progressFraction` number (clamped to 0...1) and the
    /// readiness components named in the text. Returns `nil` when
    /// the text mentions no UAF progress signal at all.
    static func parseUAFProgress(_ text: String) -> W7UAFProgress? {
        let lower = text.lowercased()
        guard lower.contains("unifiedassetframework")
            || lower.contains("progressfraction")
            || lower.contains("adassetmanager") else { return nil }
        var fraction: Double?
        let pattern = #"progressFraction\s*[=:]\s*([0-9]*\.?[0-9]+)"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
           let match = regex.firstMatch(
            in: text, options: [],
            range: NSRange(text.startIndex..., in: text)),
           match.numberOfRanges > 1,
           let range = Range(match.range(at: 1), in: text),
           let value = Double(text[range]) {
            fraction = min(max(value, 0), 1)
        }
        let lines = text.components(separatedBy: .newlines)
        let matched = matchingLines(lines, containing: ["UnifiedAssetFramework", "progressFraction", "ADAssetManager"])
        let components = W7UAFProgress.componentNames.filter { name in
            lower.contains(name.lowercased())
        }
        return W7UAFProgress(progressFraction: fraction, components: components, matchedLines: matched)
    }

    /// The evidence lines for a rule: lines containing any of the
    /// given needles (case-insensitive), in file order, at most
    /// `maximumEvidenceLines`, each truncated to
    /// `maximumEvidenceLength` characters.
    static func matchingLines(_ lines: [String], containing needles: [String]) -> [String] {
        var found: [String] = []
        for line in lines where found.count < maximumEvidenceLines {
            let lowerLine = line.lowercased()
            guard needles.contains(where: { needle in lowerLine.contains(needle.lowercased()) }) else { continue }
            found.append(String(line.prefix(maximumEvidenceLength)))
        }
        return found
    }

    /// A built-in sample log for previewing the translator. It is
    /// synthetic text written for this feature, labelled as a
    /// sample wherever it is shown — never presented as a real
    /// device log. It triggers six of the eight rules (everything
    /// except the two Code 1009 variants, which are mutually
    /// exclusive by construction).
    static let sampleLog = """
        [sample] privatecloudcomputed: request failed Code=32033 issuer.apple.com 403
        [sample] QUIC-BLOCK: apple-relay UDP 443 timed out after 5000ms
        [sample] siri: guzzoni.apple.com resolved to 198.18.0.5 via proxy
        [sample] ModelCatalog: Personal Translator #266 abort, 0ms
        [sample] UnifiedAssetFramework: progressFraction=0.42 ASR ready, NLRouter pending
        [sample] no CN region policy on a CH region code device
        """
}
