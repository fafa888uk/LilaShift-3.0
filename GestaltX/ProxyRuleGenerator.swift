// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Surge (`.sgmodule`) and Stash (`.stoverride` / YAML) routing-rule
/// generator for coexisting China-model Siri and overseas Apple
/// Intelligence (A9). The rule content is Erosion-CN's
/// `AppGroupHubView` generator (Kianuni, GPL-3.0), reimplemented for
/// LilaShift: the China Siri voice gateway and Mandarin call
/// screening must reach Apple with a real IP (`DIRECT`, never a
/// proxy or fake IP), while Apple Intelligence region checks, PCC
/// privacy-compute relay, anonymous token issuance, Siri ChatGPT
/// extensions and visual intelligence are routed to the user's
/// overseas policy group. Generating the text is pure and safe — it
/// writes nothing. Exporting shares the file, copying puts it on the
/// clipboard, and injecting writes it into a proxy client's shared
/// AppGroup only when the user explicitly confirms it (see
/// `ProxyRuleInjector`). The policy group name is user-supplied and
/// sanitized: an empty name falls back to `PROXY`.
enum ProxyRuleFormat: String, CaseIterable, Identifiable {
    case surgeModule = "surge"
    case stashOverride = "stash"
    /// Line I1 / T-09: Quantumult X rule snippet (HOST-SUFFIX
    /// syntax), injected as a .conf file the client imports from
    /// its profile directory.
    case quantumultX = "quantumultx"
    /// Line I1 / T-09: Loon plugin (.plugin, Surge-like sections),
    /// injected into the client's plugin directory.
    case loonPlugin = "loon"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .surgeModule: return L("Surge / Loon / Shadowrocket (.sgmodule)")
        case .stashOverride: return L("Stash override rules (.stoverride / YAML)")
        case .quantumultX: return L("Quantumult X rules (.conf)")
        case .loonPlugin: return L("Loon plugin (.plugin)")
        }
    }

    var fileName: String {
        switch self {
        case .surgeModule: return "LilaShift-AppleIntelligence-CN.sgmodule"
        case .stashOverride: return "LilaShift-AppleIntelligence-CN.stoverride"
        case .quantumultX: return "LilaShift-AppleIntelligence-CN.conf"
        case .loonPlugin: return "LilaShift-AppleIntelligence-CN.plugin"
        }
    }
}

enum ProxyRuleGenerator {
    static func sanitizedPolicy(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "PROXY" : trimmed
    }

    static func content(for format: ProxyRuleFormat, policy: String) -> String {
        switch format {
        case .surgeModule: return buildSGModuleContent(policy: sanitizedPolicy(policy))
        case .stashOverride: return buildStashOverrideContent(policy: sanitizedPolicy(policy))
        case .quantumultX: return buildQuantumultXContent(policy: sanitizedPolicy(policy))
        case .loonPlugin: return buildLoonPluginContent(policy: sanitizedPolicy(policy))
        }
    }

    /// The shared domain split every format renders: Siri voice
    /// stays on a real-IP direct connection; AI region checks,
    /// PCC relay and extensions go to the policy group.
    static let directDomains: [(kind: String, value: String)] = [
        ("DOMAIN-SUFFIX", "guzzoni.apple.com"),
        ("DOMAIN-SUFFIX", "siri.apple.com"),
        ("DOMAIN", "dejavu.apple.com"),
        ("DOMAIN", "sequoia.apple.com"),
        ("DOMAIN-SUFFIX", "smoot.apple.com"),
    ]
    static let policyDomains: [(kind: String, value: String)] = [
        ("DOMAIN", "gspe1-ssl.ls.apple.com"),
        ("DOMAIN-SUFFIX", "issuer.apple.com"),
        ("DOMAIN-SUFFIX", "ropes.apple.com"),
        ("DOMAIN", "mask-api.icloud.com"),
        ("DOMAIN", "mask.icloud.com"),
        ("DOMAIN", "mask-h2.icloud.com"),
        ("DOMAIN-SUFFIX", "app.apple.com"),
        ("DOMAIN-SUFFIX", "apple-relay.apple.com"),
        ("DOMAIN-SUFFIX", "apple-relay.cloudflare.com"),
        ("DOMAIN-SUFFIX", "apple-relay.fastly-edge.com"),
        ("DOMAIN-SUFFIX", "apple-relay.akamaized.net"),
        ("DOMAIN-SUFFIX", "cp4.cloudflare.com"),
        ("DOMAIN-SUFFIX", "openai.com"),
        ("DOMAIN-SUFFIX", "chatgpt.com"),
        ("DOMAIN-SUFFIX", "sora.com"),
        ("DOMAIN-SUFFIX", "oaistatic.com"),
        ("DOMAIN-SUFFIX", "oaiusercontent.com"),
        ("DOMAIN-SUFFIX", "chatgpt.livekit.cloud"),
        ("DOMAIN", "lens.google.com"),
        ("DOMAIN-SUFFIX", "gemini.google.com"),
        ("DOMAIN", "gemini.gstatic.com"),
        ("DOMAIN", "generativelanguage.googleapis.com"),
        ("DOMAIN-SUFFIX", "anthropic.com"),
        ("DOMAIN-SUFFIX", "claude.ai"),
        ("DOMAIN-SUFFIX", "claudeusercontent.com"),
    ]

    /// Quantumult X filter snippet: HOST / HOST-SUFFIX rules in
    /// the client's own syntax, for its [filter_local] section.
    static func buildQuantumultXContent(policy: String) -> String {
        var lines = ["# LilaShift: China Siri direct, Apple Intelligence via \(policy)"]
        for domain in directDomains {
            let kind = domain.kind == "DOMAIN" ? "HOST" : "HOST-SUFFIX"
            lines.append("\(kind),\(domain.value),DIRECT")
        }
        for domain in policyDomains {
            let kind = domain.kind == "DOMAIN" ? "HOST" : "HOST-SUFFIX"
            lines.append("\(kind),\(domain.value),\(policy)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Loon plugin: same section shape as a Surge module, which
    /// is the format Loon imports for rule plugins.
    static func buildLoonPluginContent(policy: String) -> String {
        var lines = [
            "#!name=LilaShift Apple Intelligence Routing",
            "#!desc=China Siri direct; Apple Intelligence via \(policy)",
            "",
            "[Rule]",
        ]
        for domain in directDomains {
            lines.append("\(domain.kind),\(domain.value),DIRECT")
        }
        for domain in policyDomains {
            lines.append("\(domain.kind),\(domain.value),\(policy)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func buildSGModuleContent(policy: String) -> String {
        let modName = L("LilaShift China Apple Intelligence & Call Screening Routing")
        let modDesc = String(format: L("Generated by LilaShift: keeps China Siri and Mandarin call screening on a real-IP direct connection, while routing Apple Intelligence private cloud compute, region checks and visual intelligence to %@."), policy)
        let c1 = L("# 1. China Siri voice gateway and Mandarin call screening must use a real IP direct connection (never a proxy)")
        let c2 = L("# 2. Apple Intelligence region checks, PCC privacy compute relay and anonymous token issuance (use a low-concurrency clean US node that supports UDP/QUIC)")
        let c3 = L("# 3. Siri ChatGPT extension and visual intelligence (questions + Google image search)")
        return """
        #!name=\(modName)
        #!desc=\(modDesc)
        #!category=LilaShift

        [General]
        skip-proxy = %APPEND% guzzoni.apple.com
        always-real-ip = %APPEND% guzzoni.apple.com, *.guzzoni.apple.com, *.siri.apple.com

        [Rule]
        \(c1)
        DOMAIN-SUFFIX,guzzoni.apple.com,DIRECT
        DOMAIN-SUFFIX,siri.apple.com,DIRECT
        DOMAIN,dejavu.apple.com,DIRECT
        DOMAIN,sequoia.apple.com,DIRECT
        DOMAIN-SUFFIX,smoot.apple.com,DIRECT

        \(c2)
        DOMAIN,gspe1-ssl.ls.apple.com,\(policy)
        DOMAIN-SUFFIX,issuer.apple.com,\(policy)
        DOMAIN-SUFFIX,ropes.apple.com,\(policy)
        DOMAIN,mask-api.icloud.com,\(policy)
        DOMAIN,mask.icloud.com,\(policy)
        DOMAIN,mask-h2.icloud.com,\(policy)
        DOMAIN-SUFFIX,app.apple.com,\(policy)
        DOMAIN-SUFFIX,apple-relay.apple.com,\(policy)
        DOMAIN-SUFFIX,apple-relay.cloudflare.com,\(policy)
        DOMAIN-SUFFIX,apple-relay.fastly-edge.com,\(policy)
        DOMAIN-SUFFIX,apple-relay.akamaized.net,\(policy)
        DOMAIN-SUFFIX,cp4.cloudflare.com,\(policy)

        \(c3)
        DOMAIN-SUFFIX,openai.com,\(policy)
        DOMAIN-SUFFIX,chatgpt.com,\(policy)
        DOMAIN-SUFFIX,sora.com,\(policy)
        DOMAIN-SUFFIX,oaistatic.com,\(policy)
        DOMAIN-SUFFIX,oaiusercontent.com,\(policy)
        DOMAIN-SUFFIX,chatgpt.livekit.cloud,\(policy)
        DOMAIN,lens.google.com,\(policy)
        DOMAIN-SUFFIX,gemini.google.com,\(policy)
        DOMAIN,gemini.gstatic.com,\(policy)
        DOMAIN,generativelanguage.googleapis.com,\(policy)
        DOMAIN-SUFFIX,anthropic.com,\(policy)
        DOMAIN-SUFFIX,claude.ai,\(policy)
        DOMAIN-SUFFIX,claudeusercontent.com,\(policy)
        """
    }

    static func buildStashOverrideContent(policy: String) -> String {
        let ovrName = L("LilaShift China Apple Intelligence & Call Screening Routing")
        let ovrDesc = String(format: L("Keeps China Siri and Mandarin call screening on a real-IP direct connection, while routing Apple Intelligence private cloud compute, region checks and visual intelligence to %@ (make sure the selected US node has udp: true)."), policy)
        let sc1 = L("# 1. China Siri voice gateway and Mandarin call screening must use a real IP direct connection (never a proxy)")
        let sc2 = L("# 2. Apple Intelligence region checks, PCC privacy compute relay and anonymous token issuance (pinned above GEOSITE,apple,DIRECT)")
        let sc3 = L("# 3. Siri ChatGPT extension and visual intelligence (questions + Google image search)")
        return """
        name: "\(ovrName)"
        desc: "\(ovrDesc)"

        dns:
          fake-ip-filter:
            - "guzzoni.apple.com"
            - "+.guzzoni.apple.com"
            - "+.siri.apple.com"
            - "dejavu.apple.com"
            - "sequoia.apple.com"
            - "+.smoot.apple.com"
            - "+.push.apple.com"
            - "gspe1-ssl.ls.apple.com"
            - "mask-api.icloud.com"
            - "mask.icloud.com"
            - "mask-h2.icloud.com"
            - "+.app.apple.com"
            - "+.apple-relay.apple.com"
            - "+.apple-relay.cloudflare.com"
            - "+.apple-relay.fastly-edge.com"
            - "+.apple-relay.akamaized.net"

        rules:
          \(sc1)
          - DOMAIN-SUFFIX,guzzoni.apple.com,DIRECT
          - DOMAIN-SUFFIX,siri.apple.com,DIRECT
          - DOMAIN,dejavu.apple.com,DIRECT
          - DOMAIN,sequoia.apple.com,DIRECT
          - DOMAIN-SUFFIX,smoot.apple.com,DIRECT

          \(sc2)
          - DOMAIN,gspe1-ssl.ls.apple.com,\(policy)
          - DOMAIN-SUFFIX,issuer.apple.com,\(policy)
          - DOMAIN-SUFFIX,ropes.apple.com,\(policy)
          - DOMAIN,mask-api.icloud.com,\(policy)
          - DOMAIN,mask.icloud.com,\(policy)
          - DOMAIN,mask-h2.icloud.com,\(policy)
          - DOMAIN-SUFFIX,app.apple.com,\(policy)
          - DOMAIN-SUFFIX,apple-relay.apple.com,\(policy)
          - DOMAIN-SUFFIX,apple-relay.cloudflare.com,\(policy)
          - DOMAIN-SUFFIX,apple-relay.fastly-edge.com,\(policy)
          - DOMAIN-SUFFIX,apple-relay.akamaized.net,\(policy)
          - DOMAIN-SUFFIX,cp4.cloudflare.com,\(policy)

          \(sc3)
          - DOMAIN-SUFFIX,openai.com,\(policy)
          - DOMAIN-SUFFIX,chatgpt.com,\(policy)
          - DOMAIN-SUFFIX,sora.com,\(policy)
          - DOMAIN-SUFFIX,oaistatic.com,\(policy)
          - DOMAIN-SUFFIX,oaiusercontent.com,\(policy)
          - DOMAIN-SUFFIX,chatgpt.livekit.cloud,\(policy)
          - DOMAIN,lens.google.com,\(policy)
          - DOMAIN-SUFFIX,gemini.google.com,\(policy)
          - DOMAIN,gemini.gstatic.com,\(policy)
          - DOMAIN,generativelanguage.googleapis.com,\(policy)
          - DOMAIN-SUFFIX,anthropic.com,\(policy)
          - DOMAIN-SUFFIX,claude.ai,\(policy)
          - DOMAIN-SUFFIX,claudeusercontent.com,\(policy)
        """
    }
}
