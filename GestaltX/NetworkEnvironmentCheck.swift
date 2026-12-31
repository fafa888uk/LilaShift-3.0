// SPDX-License-Identifier: GPL-3.0-only
// Network environment check (LilaShift 5.8.0): a ping0-style,
// plain-language read of the current egress — IP type
// (residential / mobile / datacenter), native vs broadcast IP,
// a 0–100 risk score with every factor spelled out, plus leak
// checks (DNS resolver egress, STUN reflexive address as the
// WebRTC surface, IPv4/IPv6 egress, timezone/language match,
// system proxy / VPN interface).
//
// Honesty rules:
//   • The score is LilaShift's own local assessment using
//     ping0's published bands. It is NOT a ping0 or cleanip
//     official score, and the UI says so.
//   • Every input is measured live: egress IP + ASN holder from
//     RIPEstat (existing W5 client), geolocation/ISP/timezone
//     from ipwho.is, registration country from RDAP, reverse DNS
//     via getnameinfo, abuse listings via DNSBL over DoH, DNS
//     resolver egress via a TXT query to the system resolver,
//     STUN binding to a public STUN server, IPv4/IPv6 egress via
//     ipify. A failed lookup is shown as "could not check",
//     never filled in with a guess, and contributes no points.
//   • Classification is heuristic (ASN/org keywords, known
//     hosting ASNs, reverse-DNS shape) and labelled as such.
import CFNetwork
#if canImport(dnssd)
import dnssd
#endif
import Foundation
import Network
import SwiftUI

// MARK: - Model

enum NetEnvIPType: Sendable {
    case residential
    case mobile
    case datacenter
    case unknown

    var label: String {
        switch self {
        case .residential: return LilaCopy.localized("家庭宽带 IP", "Residential IP")
        case .mobile: return LilaCopy.localized("移动网络 IP", "Mobile IP")
        case .datacenter: return LilaCopy.localized("IDC 机房 IP", "Datacenter IP")
        case .unknown: return LilaCopy.localized("类型未知", "Unknown type")
        }
    }
}

struct NetEnvFactor: Identifiable, Sendable {
    let id = UUID()
    let label: String
    let points: Int
}

enum NetEnvLeakStatus: Sendable {
    case ok
    case warning
    case unknown
}

struct NetEnvLeakRow: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let detail: String
    let status: NetEnvLeakStatus
}

/// Raw result of one getnameinfo attempt, before the deadline
/// and cancellation are taken into account.
enum NetEnvReverseDNSLookup: Sendable, Equatable {
    case name(String)
    case noRecord
    case temporaryFailure
    case failed
}

/// What the reverse-DNS probe actually established. Only
/// `.resolved` and `.noRecord` are measurements; every other
/// case means "could not check" and must not move the score in
/// either direction (LS-AUDIT-0005: a timeout used to be scored
/// as "no record").
enum NetEnvReverseDNSOutcome: Sendable, Equatable {
    case resolved(String)
    case noRecord
    case timedOut
    case networkError
    case serviceUnavailable
    case cancelled
    case unknown

    /// The resolved host name, when the probe produced one.
    var name: String? {
        if case .resolved(let name) = self { return name }
        return nil
    }

    /// True only when the probe produced a definite answer
    /// (a name, or a definite "no PTR record").
    var isConclusive: Bool {
        switch self {
        case .resolved, .noRecord: return true
        case .timedOut, .networkError, .serviceUnavailable,
             .cancelled, .unknown: return false
        }
    }
}

/// One blocklist zone's own result. Each source is tracked
/// separately so a partial answer can never be presented as a
/// full "not listed" verdict (LS-AUDIT-0006).
enum NetEnvBlocklistSourceState: Sendable, Equatable {
    case listed
    case notListed
    case noAnswer
    case timedOut
    case cancelled

    var answered: Bool { self == .listed || self == .notListed }
}

struct NetEnvBlocklistSourceResult: Sendable, Equatable {
    let zone: String
    let state: NetEnvBlocklistSourceState
    let duration: TimeInterval
}

enum NetEnvBlocklistCompleteness: Sendable, Equatable {
    case complete
    case partial(answered: Int, total: Int)
    case unavailable
    case cancelled
}

struct NetEnvBlocklistSummary: Sendable, Equatable {
    let sources: [NetEnvBlocklistSourceResult]

    var listedZones: [String] {
        sources.filter { $0.state == .listed }.map { $0.zone }
    }

    var answeredCount: Int {
        sources.filter { $0.state.answered }.count
    }

    var completeness: NetEnvBlocklistCompleteness {
        let total = sources.count
        let answered = answeredCount
        if total > 0, answered == total { return .complete }
        if answered > 0 { return .partial(answered: answered, total: total) }
        if total > 0, sources.allSatisfy({ $0.state == .cancelled }) {
            return .cancelled
        }
        return .unavailable
    }
}

struct NetEnvReport: Sendable {
    let ip: String
    let country: String?
    let countryCode: String?
    let region: String?
    let city: String?
    let isp: String?
    let org: String?
    let asn: UInt32?
    let asnHolder: String?
    let reverseDNS: String?
    let reverseDNSOutcome: NetEnvReverseDNSOutcome
    let ipType: NetEnvIPType
    /// true = registration country matches geolocation (native),
    /// false = mismatch (broadcast), nil = could not check.
    let isNative: Bool?
    let riskScore: Int
    let factors: [NetEnvFactor]
    let leaks: [NetEnvLeakRow]
    /// Scored checks that produced no definite answer this run.
    /// Non-empty means the verdict is based on partial data and
    /// the UI must say so; the unknown items contributed no
    /// points either way.
    let incompleteChecks: [String]
    let checkedAt: Date

    var isComplete: Bool { incompleteChecks.isEmpty }
    var displayedScore: Int? { isComplete ? riskScore : nil }


    /// Describe observed signals only; this is not an assurance of safety.
    var gradeLabel: String {
        guard isComplete else { return LilaCopy.localized("部分结果", "Partial result") }
        switch riskScore {
        case ...15: return LilaCopy.localized("异常信号很少", "Very few signals")
        case ...25: return LilaCopy.localized("异常信号较少", "Few signals")
        case ...40: return LilaCopy.localized("中性", "Neutral")
        case ...50: return LilaCopy.localized("轻微风险", "Slight risk")
        case ...70: return LilaCopy.localized("稍高风险", "Elevated risk")
        default: return LilaCopy.localized("极度风险", "Extreme risk")
        }
    }

    var verdict: String {
        guard isComplete else {
            return LilaCopy.localized("部分检测未返回结果。请稍后重试，暂不评定等级。", "Some checks did not return a result. Retry before interpreting a grade.")
        }
        return LilaCopy.localized("分值越高，观察到的异常特征越多。", "Higher scores indicate more observed risk signals.")
    }
}

extension NetEnvReport {
    /// Same measurement, with the leak rows replaced once the
    /// slower leak probes have answered (or timed out).
    func withLeaks(_ newLeaks: [NetEnvLeakRow]) -> NetEnvReport {
        NetEnvReport(
            ip: ip, country: country, countryCode: countryCode,
            region: region, city: city, isp: isp, org: org,
            asn: asn, asnHolder: asnHolder, reverseDNS: reverseDNS,
            reverseDNSOutcome: reverseDNSOutcome,
            ipType: ipType, isNative: isNative, riskScore: riskScore,
            factors: factors, leaks: newLeaks,
            incompleteChecks: incompleteChecks, checkedAt: checkedAt)
    }
}

// MARK: - Engine

enum NetworkEnvironmentCheck {
    private static let hostingASNs: Set<UInt32> = [
        16509, 14618, 15169, 8075, 13335, 14061, 16276, 24940,
        45102, 132203, 31898, 20473, 63949, 20940, 54113, 9009,
        212238, 60068, 12876, 51167, 16247, 46606, 53667, 36352,
        40676, 19551, 55286, 3223, 26347, 21859, 36492, 39351,
    ]
    private static let hostingKeywords = [
        "hosting", "datacenter", "data center", "data-center", "vps",
        "cloud", "server", "amazon", "google", "microsoft", "azure",
        "alibaba", "oracle", "digitalocean", "linode", "vultr",
        "hetzner", "ovh", "cloudflare", "akamai", "fastly", "leaseweb",
        "choopa", "m247", "datacamp", "colocrossing", "quadranet",
        "hostinger", "contabo", "serverius", "aeza", "colocation",
        "dedicated", "vpn", "proxy",
    ]
    private static let mobileKeywords = [
        "mobile", "cellular", "wireless", "lte", "5g ", "t-mobile",
        "mobility", "cmcc", "china mobile", "gprs", "umts",
    ]
    private static let residentialKeywords = [
        "telecom", "communications", "broadband", "cable", "fiber",
        "fibre", "internet service", "dsl", "ftth", "residential",
        "telefonica", "vodafone", "orange", "kddi", "ntt", "softbank",
        "biglobe", "optage", "j:com", "spectrum", "comcast", "cox",
        "charter", "at&t", "verizon", "china unicom", "chinanet",
        "china telecom", "ctcc", "cucc",
    ]
    private static let dynamicRDNSKeywords = [
        "dsl", "dhcp", "dynamic", "pool", "fiber", "fibre", "broadband",
        "cable", "cust", "home", "pppoe", "adsl", "vdsl", "ftth",
        "res", "dial", "client", "user",
    ]

    /// What the leak phase still needs once the core report is
    /// already on screen.
    struct PendingLeaks: Sendable {
        let ip: String
        let countryCode: String?
        let timezoneID: String?
        let deviceTimezone: String
        let proxyOn: Bool
        let vpnOn: Bool
    }

    struct CoreResult: Sendable {
        let report: NetEnvReport
        let pending: PendingLeaks
    }

    /// Short-lived session for the plain-HTTPS lookups below;
    /// URLSession.shared's 60-second defaults let one slow source
    /// stall the whole check on a bad link.
    private static let httpSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    /// Races an operation against a deadline; past the deadline the
    /// result is nil ("could not check"). Needed because some
    /// lookups cannot be cancelled at all: reverseDNS parks a thread
    /// in getnameinfo, which ignores Task cancellation — on timeout
    /// the worker is abandoned and left to finish on its own, and
    /// nothing awaits it any more.
    private static func withTimeout<T: Sendable>(_ seconds: Double,
                                                 _ operation: @escaping @Sendable () async -> T?) async -> T? {
        try? await AsyncWorkDeadline.run(seconds: seconds, operation)
    }

    static func runCore(onEgress: @MainActor @Sendable () -> Void = {}) async throws -> CoreResult {
        let egress = try await W5DiagnosticEgress.read()
        try Task.checkCancellation()
        await onEgress()
        let ip = egress.publicIP
        let origin = egress.origins.first

        async let geoTask = withTimeout(8) { await fetchGeo(ip: ip) }
        async let rdnsTask = reverseDNSOutcome { await reverseDNSLookup(ip: ip) }
        async let registrationTask = withTimeout(8) { await registrationCountry(ip: ip) }
        async let dnsblTask = dnsblSummary(ip: ip)

        let geo = await geoTask
        let rdnsOutcome = await rdnsTask
        let rdns = rdnsOutcome.name
        let registration = await registrationTask
        let blocklist = await dnsblTask
        try Task.checkCancellation()

        let orgText = [geo?.org, geo?.isp, origin?.holder]
            .compactMap { $0 }.joined(separator: " ").lowercased()
        let type = classify(orgText: orgText, asn: origin?.asn, rdns: rdns)

        var factors: [NetEnvFactor] = []
        var risk: Int
        switch type {
        case .residential:
            risk = 8
            factors.append(NetEnvFactor(
                label: LilaCopy.localized("出口特征类似家庭宽带", "Signals suggest a residential network"),
                points: 8))
        case .mobile:
            risk = 18
            factors.append(NetEnvFactor(
                label: LilaCopy.localized("出口特征类似移动网络", "Signals suggest a mobile network"),
                points: 18))
        case .unknown:
            risk = 0
        case .datacenter:
            risk = 45
            factors.append(NetEnvFactor(
                label: LilaCopy.localized("出口特征类似机房，并不等于异常", "Datacenter-like network; not necessarily abnormal"),
                points: 45))
        }

        var isNative: Bool?
        if let matches = compareRegions(registration, geo?.countryCode) {
            isNative = matches
            if isNative == false {
                risk += 15
                factors.append(NetEnvFactor(
                    label: LilaCopy.localized("注册地址与估算地区不同", "Registration and estimated location differ"),
                    points: 15))
            } else {
                factors.append(NetEnvFactor(
                    label: LilaCopy.localized("注册地址与估算地区一致", "Registration matches estimated location"),
                    points: 0))
            }
        }

        // Only checks with a definite answer may move the score.
        // Anything inconclusive is listed in incompleteChecks and
        // contributes no points either way.
        var incompleteChecks: [String] = []
        if origin == nil { incompleteChecks.append(LilaCopy.localized("出口 ASN", "Egress ASN")) }
        if type == .unknown { incompleteChecks.append(LilaCopy.localized("出口类型", "Egress type")) }
        if isNative == nil { incompleteChecks.append(LilaCopy.localized("注册地比对", "Registration comparison")) }

        let blocklistScore = blocklistFactor(blocklist)
        if let factor = blocklistScore.factor {
            risk += blocklistScore.points
            factors.append(factor)
        }
        if blocklistScore.incomplete {
            incompleteChecks.append(LilaCopy.localized("滥用黑名单", "Abuse blocklists"))
        }

        let rdnsScore = reverseDNSFactor(rdnsOutcome)
        if let factor = rdnsScore.factor {
            risk += rdnsScore.points
            factors.append(factor)
        }
        if rdnsScore.incomplete {
            incompleteChecks.append(LilaCopy.localized("反向域名", "Reverse DNS"))
        }

        let proxyOn = systemProxyEnabled()
        let vpnOn = vpnInterfacePresent()
        // A tunnel interface may be local-only; it proves neither the
        // route of this request nor a problem with the public IP.
        if vpnOn || proxyOn {
            factors.append(NetEnvFactor(
                label: LilaCopy.localized("检测到隧道接口或代理设置，不代表当前出口经过代理",
                                          "A tunnel or proxy setting does not prove this route is proxied"),
                points: 0))
        }

        let deviceTZ = TimeZone.current.identifier
        let timezoneMatch = compareOffsets(geo?.timezoneID, deviceTZ)
        if timezoneMatch == false {
            risk += 8
            factors.append(NetEnvFactor(
                label: LilaCopy.localized("设备与出口地区的当前时差不同", "Current UTC offsets differ"),
                points: 8))
        }

        if timezoneMatch == nil { incompleteChecks.append(LilaCopy.localized("时区比对", "Time zone comparison")) }
        risk = max(0, min(100, risk))

        let pending = PendingLeaks(
            ip: ip, countryCode: geo?.countryCode, timezoneID: geo?.timezoneID,
            deviceTimezone: deviceTZ, proxyOn: proxyOn, vpnOn: vpnOn)
        let leaks = pendingLeakRows() + localLeakRows(
            countryCode: geo?.countryCode, timezoneID: geo?.timezoneID,
            deviceTimezone: deviceTZ, proxyOn: proxyOn, vpnOn: vpnOn)

        let report = NetEnvReport(
            ip: ip,
            country: geo?.country,
            countryCode: geo?.countryCode,
            region: geo?.region,
            city: geo?.city,
            isp: geo?.isp,
            org: geo?.org,
            asn: origin?.asn ?? geo?.asn,
            asnHolder: origin?.holder,
            reverseDNS: rdns,
            reverseDNSOutcome: rdnsOutcome,
            ipType: type,
            isNative: isNative,
            riskScore: risk,
            factors: factors,
            leaks: leaks,
            incompleteChecks: incompleteChecks,
            checkedAt: Date())
        return CoreResult(report: report, pending: pending)
    }

    static func compareRegions(_ a: String?, _ b: String?) -> Bool? {
        func code(_ raw: String?) -> String? {
            guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                  value.utf8.count == 2, value.utf8.allSatisfy({ (65...90).contains($0) }),
                  !["ZZ", "XX"].contains(value) else { return nil }
            return value
        }
        guard let left = code(a), let right = code(b) else { return nil }
        return left == right
    }

    static func compareOffsets(_ a: String?, _ b: String?, at now: Date = Date()) -> Bool? {
        guard let a, let b, let lhs = TimeZone(identifier: a), let rhs = TimeZone(identifier: b) else { return nil }
        return lhs.secondsFromGMT(for: now) == rhs.secondsFromGMT(for: now)
    }

    /// Phase two: the network consistency checks (system-resolver egress,
    /// STUN reflexive address, IPv4/IPv6 egress), run concurrently.
    /// Every probe is bounded; one that does not answer resolves to
    /// its "could not check" row instead of blocking the report.
    static func runLeaks(_ pending: PendingLeaks) async -> [NetEnvLeakRow] {
        let ip = pending.ip
        async let dnsTask = dnsResolverEgress()
        async let stunTask = stunReflexiveAddress()
        async let v4Task = withTimeout(5) { await fetchTextIP("https://api.ipify.org?format=json") }
        async let v6Task = fetchIPv6()

        let dnsResolverIP = await dnsTask
        let stunIP = await stunTask
        let v4Candidate = await v4Task
        let v4 = v4Candidate.flatMap { W5IPAddress($0)?.family == .v4 ? $0 : nil }
        let v6 = await v6Task
        guard !Task.isCancelled else { return [] }

        var leaks: [NetEnvLeakRow] = []

        if let dnsResolverIP {
            let dnsGeo = await withTimeout(4) { await fetchGeo(ip: dnsResolverIP) }
            let sameCountry = compareRegions(dnsGeo?.countryCode, pending.countryCode)
            let message = sameCountry.map {
                $0 ? LilaCopy.localized("，与出口同地区", ", same region as egress")
                   : LilaCopy.localized("，与出口不同地区", ", different region from egress")
            } ?? LilaCopy.localized("，地区资料不足", ", insufficient region data")
            leaks.append(NetEnvLeakRow(
                title: LilaCopy.localized("DNS 泄露检查", "DNS egress comparison"),
                detail: LilaCopy.localized("解析器出口 ", "Resolver egress ") + dnsResolverIP
                    + (dnsGeo?.country.map { " · " + $0 } ?? "") + message,
                status: sameCountry.map { $0 ? .ok : .warning } ?? .unknown))
        } else {
            leaks.append(NetEnvLeakRow(
                title: LilaCopy.localized("DNS 泄露", "DNS leak"),
                detail: LilaCopy.localized("无法检测（系统解析器未响应）", "Could not check (system resolver did not answer)"),
                status: .unknown))
        }

        if let stunIP {
            let comparable = [Optional(ip), v4].compactMap { $0 }.filter { W5IPAddress($0)?.family == .v4 }
            let same = comparable.contains(stunIP)
            leaks.append(NetEnvLeakRow(
                title: LilaCopy.localized("WebRTC / STUN 泄露", "WebRTC / STUN leak"),
                detail: LilaCopy.localized("STUN 反射地址 ", "STUN reflexive address ") + stunIP
                    + (comparable.isEmpty
                        ? LilaCopy.localized("，缺少 IPv4 对照", ", no IPv4 reference")
                        : (same ? LilaCopy.localized("，与出口 IP 一致", ", matches egress IP")
                                : LilaCopy.localized("，与出口 IP 不一致", ", differs from egress IP"))),
                status: comparable.isEmpty ? .unknown : (same ? .ok : .warning)))
        } else {
            leaks.append(NetEnvLeakRow(
                title: LilaCopy.localized("WebRTC / STUN 泄露", "WebRTC / STUN leak"),
                detail: LilaCopy.localized("无法检测（STUN 服务器未响应）", "Could not check (STUN server did not answer)"),
                status: .unknown))
        }

        let v6Detail: String
        let v6Status: NetEnvLeakStatus
        if let v6 {
            v6Detail = "IPv6 " + v6 + (v4.map { " · IPv4 " + $0 } ?? "")
            v6Status = W5IPAddress(ip)?.family == .v6 ? (W5IPAddress(ip) == W5IPAddress(v6) ? .ok : .warning) : .unknown
        } else if v4 != nil {
            v6Detail = LilaCopy.localized("已观察到 IPv4；本次 IPv6 未返回结果。", "IPv4 observed. No IPv6 result this run.")
            v6Status = .unknown
        } else {
            v6Detail = LilaCopy.localized("无法检测", "Could not check")
            v6Status = .unknown
        }
        leaks.append(NetEnvLeakRow(
            title: LilaCopy.localized("IPv6 泄露", "IPv6 leak"),
            detail: v6Detail, status: v6Status))

        leaks += localLeakRows(
            countryCode: pending.countryCode, timezoneID: pending.timezoneID,
            deviceTimezone: pending.deviceTimezone,
            proxyOn: pending.proxyOn, vpnOn: pending.vpnOn)
        return leaks
    }

    /// The three network leak rows as they appear while phase two
    /// is still running.
    private static func pendingLeakRows() -> [NetEnvLeakRow] {
        let checking = LilaCopy.localized("检测中…", "Checking…")
        return [
            NetEnvLeakRow(title: LilaCopy.localized("DNS 泄露", "DNS leak"),
                          detail: checking, status: .unknown),
            NetEnvLeakRow(title: LilaCopy.localized("WebRTC / STUN 泄露", "WebRTC / STUN leak"),
                          detail: checking, status: .unknown),
            NetEnvLeakRow(title: LilaCopy.localized("IPv6 泄露", "IPv6 leak"),
                          detail: checking, status: .unknown),
        ]
    }

    /// Leak rows that need no network: timezone and language-region
    /// consistency against the geo result, and the local
    /// proxy/VPN signal read.
    private static func localLeakRows(countryCode: String?, timezoneID: String?,
                                      deviceTimezone: String,
                                      proxyOn: Bool, vpnOn: Bool) -> [NetEnvLeakRow] {
        var rows: [NetEnvLeakRow] = []
        if let timezoneID {
            rows.append(NetEnvLeakRow(
                title: LilaCopy.localized("时区一致性", "Timezone consistency"),
                detail: LilaCopy.localized("设备 ", "Device ") + deviceTimezone
                    + " · IP " + timezoneID,
                status: compareOffsets(timezoneID, deviceTimezone).map { $0 ? .ok : .warning } ?? .unknown))
        }
        let languageRegion = Locale.current.region?.identifier
        if let languageRegion, let countryCode {
            rows.append(NetEnvLeakRow(
                title: LilaCopy.localized("语言地区一致性", "Language region consistency"),
                detail: LilaCopy.localized("设备地区 ", "Device region ") + languageRegion
                    + " · IP " + countryCode,
                status: compareRegions(languageRegion, countryCode).map { $0 ? .ok : .warning } ?? .unknown))
        }
        rows.append(NetEnvLeakRow(
            title: LilaCopy.localized("代理 / VPN 状态", "Proxy / VPN state"),
            detail: vpnOn
                ? LilaCopy.localized("检测到隧道接口（utun/ipsec）", "Tunnel interface detected (utun/ipsec)")
                : (proxyOn
                    ? LilaCopy.localized("系统代理已开启", "System proxy is on")
                    : LilaCopy.localized("未检测到代理或隧道接口", "No proxy or tunnel interface detected")),
            status: .ok))
        return rows
    }

    static func classify(orgText: String, asn: UInt32?, rdns: String?) -> NetEnvIPType {
        if let asn, hostingASNs.contains(asn) { return .datacenter }
        if hostingKeywords.contains(where: { orgText.contains($0) }) { return .datacenter }
        if mobileKeywords.contains(where: { orgText.contains($0) }) { return .mobile }
        if residentialKeywords.contains(where: { orgText.contains($0) }) { return .residential }
        if let rdns {
            let lower = rdns.lowercased()
            if dynamicRDNSKeywords.contains(where: { lower.contains($0) }) { return .residential }
            if hostingKeywords.contains(where: { lower.contains($0) }) { return .datacenter }
        }
        return .unknown
    }

    // MARK: - Score decisions (pure, unit-tested)

    /// Score contribution of the reverse-DNS probe. Only a
    /// definite answer moves the score: a resolved dynamic name
    /// earns −5, a definite "no record" costs +5. A timeout, a
    /// resolver failure or a cancellation is not evidence and
    /// contributes nothing (LS-AUDIT-0005).
    static func reverseDNSFactor(
        _ outcome: NetEnvReverseDNSOutcome
    ) -> (points: Int, factor: NetEnvFactor?, incomplete: Bool) {
        switch outcome {
        case .resolved(let name):
            let lower = name.lowercased()
            if dynamicRDNSKeywords.contains(where: { lower.contains($0) }) {
                return (-5, NetEnvFactor(
                    label: LilaCopy.localized("反向域名像家庭宽带动态地址", "Reverse DNS looks like a dynamic home line"),
                    points: -5), false)
            }
            return (0, nil, false)
        case .noRecord:
            return (5, NetEnvFactor(
                label: LilaCopy.localized("没有反向域名记录", "No reverse DNS record"),
                points: 5), false)
        case .timedOut:
            return (0, NetEnvFactor(
                label: LilaCopy.localized("反向域名查询超时，未计入评分", "Reverse DNS timed out; not scored"),
                points: 0), true)
        case .networkError, .serviceUnavailable, .unknown:
            return (0, NetEnvFactor(
                label: LilaCopy.localized("反向域名无法检测，未计入评分", "Reverse DNS could not be checked; not scored"),
                points: 0), true)
        case .cancelled:
            return (0, nil, true)
        }
    }

    /// Score contribution of the blocklist probes. Points come
    /// only from zones that actually answered "listed". The
    /// all-clear label is used only when every zone answered;
    /// a partial answer is labelled partial and flagged
    /// incomplete, and a run with no answers at all earns no
    /// factor (LS-AUDIT-0006).
    static func blocklistFactor(
        _ summary: NetEnvBlocklistSummary
    ) -> (points: Int, factor: NetEnvFactor?, incomplete: Bool) {
        let listed = summary.listedZones
        switch summary.completeness {
        case .complete:
            if listed.isEmpty {
                return (0, NetEnvFactor(
                    label: LilaCopy.localized("邮件滥用名单未命中（本次查询范围）", "No hits on the queried mail abuse list"),
                    points: 0), false)
            }
            let points = min(40, listed.count * 25)
            return (points, NetEnvFactor(
                label: LilaCopy.localized("命中滥用黑名单：", "On abuse blocklists: ")
                    + listed.joined(separator: ", "),
                points: points), false)
        case .partial(let answered, let total):
            if listed.isEmpty {
                return (0, NetEnvFactor(
                    label: LilaCopy.localized("滥用黑名单检测不完整：", "Blocklist check incomplete: ")
                        + "\(answered)/\(total)"
                        + LilaCopy.localized(" 个源有响应，未命中", " sources answered, no hits"),
                    points: 0), true)
            }
            let points = min(40, listed.count * 25)
            return (points, NetEnvFactor(
                label: LilaCopy.localized("命中滥用黑名单：", "On abuse blocklists: ")
                    + listed.joined(separator: ", ")
                    + LilaCopy.localized("（仅 ", " (only ")
                    + "\(answered)/\(total)"
                    + LilaCopy.localized(" 个源有响应）", " sources answered)"),
                points: points), true)
        case .unavailable, .cancelled:
            return (0, nil, true)
        }
    }

    /// Runs one reverse-DNS lookup under a deadline and reports
    /// exactly what happened: a name, a definite no-record, a
    /// timeout, a failure, or a cancellation. The lookup is
    /// injected so tests can drive every branch offline.
    static func reverseDNSOutcome(
        timeout: Double = 5,
        lookup: @escaping @Sendable () async -> NetEnvReverseDNSLookup
    ) async -> NetEnvReverseDNSOutcome {
        if Task.isCancelled { return .cancelled }
        guard let raw = await withTimeout(timeout, { await lookup() }) else {
            return Task.isCancelled ? .cancelled : .timedOut
        }
        if Task.isCancelled { return .cancelled }
        switch raw {
        case .name(let name): return .resolved(name)
        case .noRecord: return .noRecord
        case .temporaryFailure: return .serviceUnavailable
        case .failed: return .networkError
        }
    }

    // MARK: - Data sources

    private struct Geo: Sendable {
        let country: String?
        let countryCode: String?
        let region: String?
        let city: String?
        let isp: String?
        let org: String?
        let asn: UInt32?
        let timezoneID: String?
    }

    private struct IPWhoPayload: Decodable {
        struct Connection: Decodable {
            let asn: UInt32?
            let org: String?
            let isp: String?
        }
        struct TZ: Decodable { let id: String? }
        let success: Bool?
        let country: String?
        let countryCode: String?
        let region: String?
        let city: String?
        let connection: Connection?
        let timezone: TZ?

        enum CodingKeys: String, CodingKey {
            case success, country, region, city, connection, timezone
            case countryCode = "country_code"
        }
    }

    private static func fetchGeo(ip: String) async -> Geo? {
        guard W5IPAddress(ip) != nil, !ip.contains("%"),
              let url = URL(string: "https://ipwho.is/" + ip),
              let (data, response) = try? await httpSession.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let payload = try? JSONDecoder().decode(IPWhoPayload.self, from: data),
              payload.success != false else { return nil }
        return Geo(country: payload.country, countryCode: payload.countryCode,
                   region: payload.region, city: payload.city,
                   isp: payload.connection?.isp, org: payload.connection?.org,
                   asn: payload.connection?.asn, timezoneID: payload.timezone?.id)
    }

    private struct RDAPPayload: Decodable { let country: String? }

    private static func registrationCountry(ip: String) async -> String? {
        guard let url = URL(string: "https://rdap.org/ip/" + ip),
              let (data, response) = try? await httpSession.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let payload = try? JSONDecoder().decode(RDAPPayload.self, from: data)
        else { return nil }
        return payload.country
    }

    /// One getnameinfo attempt, classified while the raw result
    /// is still available: EAI_NONAME (and a name that comes back
    /// as the bare address) is a definite "no PTR record",
    /// EAI_AGAIN is a temporary resolver failure, anything else
    /// is a lookup failure. The deadline and cancellation are
    /// layered on by reverseDNSOutcome(timeout:lookup:).
    private static func reverseDNSLookup(ip: String) async -> NetEnvReverseDNSLookup {
        await Task.detached(priority: .utility) {
            guard let address = W5IPAddress(ip) else { return .failed }
            var host = [CChar](repeating: 0, count: 1025)
            let result: Int32 = address.withSockaddr { pointer, length in
                getnameinfo(pointer, length, &host, socklen_t(host.count),
                            nil, 0, NI_NAMEREQD)
            }
            if result == 0 {
                let name = String(cString: host)
                return name == ip ? .noRecord : .name(name)
            }
            if result == EAI_NONAME { return .noRecord }
            if result == EAI_AGAIN { return .temporaryFailure }
            return .failed
        }.value
    }

    // SCBL documents 127.0.0.2. Arbitrary A records, resolver errors,
    // anti-abuse sentinel responses, policy-only listings and truncated
    // answers are not positive evidence. Never use zen.spamhaus.org via
    // public DoH or count a retired DNS zone's NXDOMAIN as a clean result.
    static let blocklistZones = ["bl.spamcop.net"]

    static func blocklistResponse(_ data: Data, query: String) -> NetEnvBlocklistSourceState {
        struct DNSItem: Decodable {
            let name: String
            let type: Int
            let data: String?
        }
        struct Reply: Decodable {
            let Status: Int
            let TC: Bool
            let Question: [DNSItem]
            let Answer: [DNSItem]?
        }
        let normalize: (String) -> String = { value in
            value.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
              !reply.TC, reply.Question.count == 1, let question = reply.Question.first,
              question.type == 1, normalize(question.name) == normalize(query) else { return .noAnswer }
        let answers = reply.Answer ?? []
        if reply.Status == 3, answers.isEmpty { return .notListed }
        guard reply.Status == 0, !answers.isEmpty,
              answers.allSatisfy({ $0.type == 1 && normalize($0.name) == normalize(query) &&
                $0.data == "127.0.0.2" }) else { return .noAnswer }
        return .listed
    }

    private static func dnsblZoneState(reversed: String, zone: String) async -> NetEnvBlocklistSourceState {
        let name = reversed + "." + zone
        guard let url = URL(string: "https://cloudflare-dns.com/dns-query?name="
                                + name + "&type=A") else {
            return .noAnswer
        }
        var request = URLRequest(url: url)
        request.setValue("application/dns-json", forHTTPHeaderField: "accept")
        guard let (data, response) = try? await httpSession.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              data.count <= 32_768 else { return .noAnswer }
        return blocklistResponse(data, query: name)
    }

    /// One zone under its deadline, with its own duration and
    /// timeout/cancellation state.
    private static func dnsblZoneResult(reversed: String, zone: String) async -> NetEnvBlocklistSourceResult {
        let start = Date()
        let state: NetEnvBlocklistSourceState
        if let raw = await withTimeout(5, { await dnsblZoneState(reversed: reversed, zone: zone) }) {
            state = raw
        } else {
            state = Task.isCancelled ? .cancelled : .timedOut
        }
        return NetEnvBlocklistSourceResult(
            zone: zone, state: state,
            duration: Date().timeIntervalSince(start))
    }

    /// DNSBL probes via DNS-over-HTTPS, all zones concurrently,
    /// each time-boxed and tracked separately: the summary keeps
    /// every source's state, so a partial answer stays visibly
    /// partial instead of collapsing into "not listed"
    /// (LS-AUDIT-0006). An IPv6 egress cannot be probed this way
    /// and yields no evidence for a listing.
    private static func dnsblSummary(ip: String) async -> NetEnvBlocklistSummary {
        let zones = blocklistZones
        let parts = ip.split(separator: ".")
        guard parts.count == 4 else {
            return NetEnvBlocklistSummary(sources: zones.map {
                NetEnvBlocklistSourceResult(zone: $0, state: .noAnswer, duration: 0)
            })
        }
        let reversed = parts.reversed().joined(separator: ".")
        let results: [NetEnvBlocklistSourceResult] = await withTaskGroup(
            of: NetEnvBlocklistSourceResult.self
        ) { group in
            for zone in zones {
                group.addTask { await dnsblZoneResult(reversed: reversed, zone: zone) }
            }
            var collected: [NetEnvBlocklistSourceResult] = []
            for await result in group { collected.append(result) }
            return collected
        }
        // Restore the declared zone order; task-group completion
        // order is nondeterministic.
        return NetEnvBlocklistSummary(sources: zones.compactMap { zone in
            results.first(where: { $0.zone == zone })
        })
    }

    private struct IPifyPayload: Decodable { let ip: String }

    private static func fetchTextIP(_ string: String) async -> String? {
        guard let url = URL(string: string),
              let (data, response) = try? await httpSession.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        if let payload = try? JSONDecoder().decode(IPifyPayload.self, from: data) {
            return W5IPAddress(payload.ip)?.description
        }
        let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.flatMap { W5IPAddress($0)?.description }
    }

    private static func fetchIPv6() async -> String? {
        // All three sources concurrently, each time-boxed; the
        // first IPv6-shaped answer wins.
        await withTaskGroup(of: String?.self) { group in
            for url in ["https://api6.ipify.org?format=json",
                        "https://ipv6.icanhazip.com",
                        "https://api64.ipify.org?format=json"] {
                group.addTask { await withTimeout(5) { await fetchTextIP(url) } }
            }
            for await result in group {
                if let ip = result, ip.contains(":") {
                    group.cancelAll()
                    return ip
                }
            }
            return nil
        }
    }

    // MARK: - Local signals

    private static func systemProxyEnabled() -> Bool {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue()
                as? [String: Any] else { return false }
        for key in ["HTTPEnable", "HTTPSEnable", "SOCKSEnable"] {
            if (settings[key] as? NSNumber)?.boolValue == true { return true }
        }
        return false
    }

    private static func vpnInterfacePresent() -> Bool {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return false }
        defer { freeifaddrs(interfaces) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let name = String(cString: current.pointee.ifa_name)
            let flags = Int32(current.pointee.ifa_flags)
            if (name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp")),
               flags & IFF_UP != 0, flags & IFF_RUNNING != 0,
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == sa_family_t(AF_INET) {
                return true
            }
            cursor = current.pointee.ifa_next
        }
        return false
    }

    // MARK: - DNS resolver egress (leak check)

    /// A direct query to a hard-coded DNS server measures that server,
    /// not the resolver selected for this device/network/VPN.
    private static func dnsResolverEgress() async -> String? {
        #if canImport(dnssd)
        return await ResolverTXTObservation().lookup()
        #else
        return nil
        #endif
    }

    static func resolverAddress(in record: Data) -> String? {
        var bytes = record[...]
        var result: String?
        while let count = bytes.popFirst() {
            guard bytes.count >= Int(count) else { return nil }
            let text = String(decoding: bytes.prefix(Int(count)), as: UTF8.self)
            bytes = bytes.dropFirst(Int(count))
            guard !text.contains("%"), !text.utf8.contains(0), let address = W5IPAddress(text) else { continue }
            if let result, result != address.description { return nil }
            result = address.description
        }
        return result
    }

    #if canImport(dnssd)
    private final class ResolverTXTObservation: @unchecked Sendable {
        // Dispatch and dispose on the same serial queue. The timeout closure
        // retains the callback context until the service has been disposed.
        private let queue = DispatchQueue(label: "com.lilashift.observation.dns")
        private var service: DNSServiceRef?
        private var continuation: CheckedContinuation<String?, Never>?
        private var ended = false

        func lookup() async -> String? {
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    queue.async { [self] in
                        guard !ended else { continuation.resume(returning: nil); return }
                        self.continuation = continuation
                        let context = Unmanaged.passUnretained(self).toOpaque()
                        var ref: DNSServiceRef?
                        let result = DNSServiceQueryRecord(&ref, 0, 0, "o-o.myaddr.l.google.com.",
                                                           16, 1, { _, _, _, status, _, type, _, size, data, _, context in
                            guard let context else { return }
                            let observer = Unmanaged<ResolverTXTObservation>.fromOpaque(context).takeUnretainedValue()
                            let value: String?
                            if status == 0, type == 16, let data, size > 0 {
                                value = NetworkEnvironmentCheck.resolverAddress(in: Data(bytes: data, count: Int(size)))
                            } else { value = nil }
                            observer.queue.async { observer.finish(value) }
                        }, context)
                        guard result == 0, let ref else { finish(nil); return }
                        service = ref
                        guard DNSServiceSetDispatchQueue(ref, queue) == 0 else { finish(nil); return }
                        queue.asyncAfter(deadline: .now() + 5) { [self] in finish(nil) }
                    }
                }
            } onCancel: {
                self.queue.async { self.finish(nil) }
            }
        }

        private func finish(_ value: String?) {
            guard !ended else { return }
            ended = true
            if let service { DNSServiceRefDeallocate(service); self.service = nil }
            continuation?.resume(returning: value)
            continuation = nil
        }
    }
    #endif

    // MARK: - STUN reflexive address (WebRTC surface)

    private static func stunReflexiveAddress() async -> String? {
        var request: [UInt8] = [0x00, 0x01, 0x00, 0x00, 0x21, 0x12, 0xa4, 0x42]
        request.append(contentsOf: (0..<12).map { _ in UInt8.random(in: 0...255) })
        let endpoints: [(String, UInt16)] = [("stun.l.google.com", 19302), ("stun.cloudflare.com", 3478)]
        for (host, port) in endpoints {
            guard !Task.isCancelled else { return nil }
            if let response = await udpExchange(
                host: host, port: port, payload: Data(request)),
               let ip = parseSTUN(response, transactionID: Array(request[8..<20])) {
                return ip
            }
        }
        return nil
    }

    static func parseSTUN(_ data: Data, transactionID: [UInt8]) -> String? {
        let bytes = [UInt8](data)
        guard bytes.count >= 20, bytes[0] == 0x01, bytes[1] == 0x01,
              Array(bytes[4..<8]) == [0x21, 0x12, 0xa4, 0x42],
              Array(bytes[8..<20]) == transactionID else { return nil }
        let length = Int(bytes[2]) << 8 | Int(bytes[3])
        guard bytes.count == 20 + length, length % 4 == 0 else { return nil }
        var offset = 20
        let end = min(bytes.count, 20 + length)
        while offset + 4 <= end {
            let type = Int(bytes[offset]) << 8 | Int(bytes[offset + 1])
            let valueLength = Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
            let valueStart = offset + 4
            guard valueStart + valueLength <= end else { return nil }
            // XOR-MAPPED-ADDRESS (0x0020) or MAPPED-ADDRESS (0x0001), IPv4.
            if (type == 0x0020 || type == 0x0001), valueLength >= 8,
               bytes[valueStart + 1] == 0x01 {
                var octets = Array(bytes[(valueStart + 4)..<(valueStart + 8)])
                if type == 0x0020 {
                    let cookie: [UInt8] = [0x21, 0x12, 0xa4, 0x42]
                    for index in 0..<4 { octets[index] ^= cookie[index] }
                }
                return octets.map(String.init).joined(separator: ".")
            }
            offset = valueStart + valueLength + ((4 - valueLength % 4) % 4)
        }
        return nil
    }

    // MARK: - UDP helper

    private final class OnceResume: @unchecked Sendable {
        private let lock = NSLock()
        private var resumed = false
        private var continuation: CheckedContinuation<Data?, Never>?

        func install(_ continuation: CheckedContinuation<Data?, Never>) {
            lock.withLock { self.continuation = continuation }
        }

        func resume(_ value: Data?) {
            let target: CheckedContinuation<Data?, Never>? = lock.withLock {
                guard !resumed else { return nil }
                resumed = true
                return continuation
            }
            target?.resume(returning: value)
        }
    }

    private static func udpExchange(host: String, port: UInt16, payload: Data) async -> Data? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .udp)
        let once = OnceResume()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.install(continuation)
                guard !Task.isCancelled else { once.resume(nil); return }
                let queue = DispatchQueue(label: "com.lilashift.netenv-udp")
                connection.stateUpdateHandler = { [weak connection] state in
                    guard let connection else { once.resume(nil); return }
                    switch state {
                    case .ready:
                        connection.send(content: payload, completion: .contentProcessed { error in
                            if error != nil { connection.cancel(); once.resume(nil) }
                        })
                        connection.receiveMessage { data, _, _, error in
                            connection.cancel()
                            once.resume(error == nil ? data : nil)
                        }
                    case .failed, .cancelled:
                        once.resume(nil)
                    default: break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 3) {
                    connection.cancel()
                    once.resume(nil)
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }
}

// MARK: - Run lifecycle

/// Generation guard for one screen's check lifecycle
/// (LS-AUDIT-0007). Every run gets a generation number; only
/// the latest generation may publish results or errors, a stale
/// run finishing late can neither overwrite a newer report nor
/// clear the newer run's state, and leaving the screen
/// invalidates the in-flight run so a preserved view state can
/// never come back with `running` stuck on.
final class NetEnvRunGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var latest = 0
    private var coreInFlight: Int?

    /// Starts a run and returns its generation, or nil when a
    /// core run is already in flight (double-tap protection).
    func begin() -> Int? {
        lock.withLock {
            guard coreInFlight == nil else { return nil }
            latest += 1
            coreInFlight = latest
            return latest
        }
    }

    /// True only for the most recently started (and not since
    /// invalidated) generation.
    func isLatest(_ generation: Int) -> Bool {
        lock.withLock { generation == latest && generation > 0 }
    }

    /// Marks a run's core phase finished. Only the owning
    /// generation can clear its own in-flight slot; a stale
    /// generation calling this is a no-op.
    func coreFinished(_ generation: Int) {
        lock.withLock {
            if coreInFlight == generation { coreInFlight = nil }
        }
    }

    /// Drops any in-flight run (the view disappeared): its late
    /// completion will find itself stale and publish nothing.
    func invalidate() {
        lock.withLock {
            latest += 1
            coreInFlight = nil
        }
    }
}

// MARK: - View

extension EnvironmentValues {
    @Entry var lilaProbePathRevision: UInt = 0
    @Entry var lilaProbeOffline: Bool = false
}

/// Keep stale, failed and measured states mutually exclusive. A failed
/// retry must never put the previous IP or grade under the current header.
enum NetEnvPresentation {
    case idle, checking, pathChanged, interrupted
    case measured(NetEnvReport)
    case failed(String)

    var isChecking: Bool {
        if case .checking = self { return true }
        return false
    }

    var result: NetEnvReport? {
        if case .measured(let value) = self { return value }
        return nil
    }

    mutating func publishLeaks(_ leaks: [NetEnvLeakRow], measuredAt: Date) {
        guard let report = result, report.checkedAt == measuredAt else { return }
        self = .measured(report.withLeaks(leaks))
    }
}

struct NetworkEnvironmentSection: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.lilaProbePathRevision) private var pathRevision
    @Environment(\.lilaProbeOffline) private var offline
    @State private var display = NetEnvPresentation.idle
    @State private var hasEgress = false
    @State private var expandedLeaks = false
    private var running: Bool { display.isChecking || leaksTask != nil }
    private var actionTitle: String {
        if running { return LilaCopy.localized("取消", "Cancel") }
        if case .idle = display { return LilaCopy.localized("检测", "Check") }
        return LilaCopy.localized("重新检测", "Re-check")
    }
    @State private var runTask: Task<Void, Never>?
    @State private var leaksTask: Task<Void, Never>?
    @State private var runGuard = NetEnvRunGuard()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let heading = typeSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(spacing: 8))
            heading {
                Text(LilaCopy.localized("出口环境", "Egress profile"))
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    if running { invalidate(.interrupted) } else { start() }
                } label: {
                    Label(actionTitle, systemImage: running ? "xmark" : "arrow.clockwise")
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: LilaSpacing.minTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(offline && !running)
                .accessibilityIdentifier("environment-refresh")
            }
            switch display {
            case .measured(let report):
                scoreHeader(report)
                if !report.isComplete {
                    Text(LilaCopy.localized("检测不完整：", "Check incomplete: ")
                        + report.incompleteChecks.joined(
                            separator: LilaCopy.localized("、", ", "))
                        + LilaCopy.localized("未完成，相关项未计入评分", " did not finish; those items are not scored"))
                        .font(.footnote)
                        .foregroundStyle(riskColor(50))
                }
                chips(report)
                if let place = report.country, !place.isEmpty {
                    Label(place, systemImage: "globe.asia.australia").font(.subheadline.weight(.medium))
                }
                if let network = report.isp ?? report.asnHolder {
                    Text(network).font(.footnote).foregroundStyle(.secondary)
                }
                Divider()
                DisclosureGroup(LilaCopy.localized("出口详情 · 含公网 IP", "Details · includes public IP")) {
                    detailRows(report).padding(.top, 8).privacySensitive()
                }
                DisclosureGroup(LilaCopy.localized("查看评分依据", "Score breakdown")) {
                    factorRows(report).padding(.top, 8)
                }
                DisclosureGroup(isExpanded: $expandedLeaks) {
                    leakRows(report).padding(.top, 8).privacySensitive()
                } label: {
                    HStack {
                        Text(leaksTask == nil ? LilaCopy.localized("DNS 与出口对照", "DNS and egress")
                                              : LilaCopy.localized("3/3 核对 DNS 和出口…", "3/3 Comparing DNS and egress…"))
                        if leaksTask != nil { ProgressView().controlSize(.small) }
                        else {
                            let differences = report.leaks.filter { $0.status == .warning }.count
                            let unknown = report.leaks.filter { $0.status == .unknown }.count
                            Text(LilaCopy.localized("\(differences) 项差异 · \(unknown) 项待核对",
                                                    "\(differences) different · \(unknown) unknown"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Text(LilaCopy.localized("出口是本地特征估算，不代表安全等级。DNS、STUN 和双栈差异未计分；分流也可能导致差异，不等于泄露。",
                                        "This is a local estimate, not a security rating. DNS, STUN and dual-stack differences are unscored. Split routing can cause differences without a leak."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .checking:
                HStack {
                    ProgressView()
                    Text(hasEgress ? LilaCopy.localized("2/3 核对地区、反查与邮件名单…", "2/3 Comparing region, DNS and mail list…")
                                     : LilaCopy.localized("1/3 获取出口与运营网络…", "1/3 Looking up egress and network…"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(LilaColors.error)
            case .pathChanged:
                Label(LilaCopy.localized("网络已切换，旧出口信息已清除。点上方「重新检测」获取新结果。", "Network switched. Previous egress information cleared. Tap Re-check for new results."),
                      systemImage: "arrow.triangle.2.circlepath")
                    .font(.subheadline).foregroundStyle(.secondary)
            case .interrupted:
                Text(LilaCopy.localized("上次检测已结束。点「重新检测」获取当前结果。", "Check again to get a fresh result."))
                    .font(.subheadline).foregroundStyle(.secondary)
            case .idle:
                Text(LilaCopy.localized("查看出口地区、网络类型、风险信号及 DNS 差异。检测会访问外部服务，对方可看到出口 IP，部分查询会发送 IP 地址。",
                                        "Check egress region, network type, risk signals and DNS differences. External services will see your public IP and some queries include IP addresses."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .onChange(of: pathRevision) { _, _ in invalidate(.pathChanged) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { invalidate(.interrupted) }
        }
        .onDisappear { invalidate(.idle) }
    }

    private func invalidate(_ next: NetEnvPresentation) {
        // A route event is not a failed user check. Do not create an error
        // for an untouched card or resurrect an explicitly stopped operation.
        if case .pathChanged = next, !running, display.result == nil {
            if case .failed = display { display = .idle }
            return
        }
        if case .interrupted = next, case .idle = display { return }
        runGuard.invalidate()
        runTask?.cancel()
        leaksTask?.cancel()
        runTask = nil
        leaksTask = nil
        hasEgress = false
        expandedLeaks = false
        display = next
    }

    private func start() {
        // One core run at a time; a second tap while a run is in
        // flight is ignored instead of racing the first.
        guard let generation = runGuard.begin() else { return }
        runTask?.cancel()
        leaksTask?.cancel()
        leaksTask = nil
        hasEgress = false
        expandedLeaks = false
        display = .checking
        runTask = Task {
            do {
                // Phase one renders as soon as the core lands; the
                // leak probes keep running and backfill their rows.
                let core = try await NetworkEnvironmentCheck.runCore {
                    if runGuard.isLatest(generation) { hasEgress = true }
                }
                runGuard.coreFinished(generation)
                // A stale run (superseded or the view left) must
                // not publish its report or touch the new state.
                guard runGuard.isLatest(generation) else { return }
                display = .measured(core.report)
                leaksTask = Task {
                    let leaks = await NetworkEnvironmentCheck.runLeaks(core.pending)
                    guard runGuard.isLatest(generation) else { return }
                    display.publishLeaks(leaks, measuredAt: core.report.checkedAt)
                    leaksTask = nil
                }
            } catch {
                runGuard.coreFinished(generation)
                guard runGuard.isLatest(generation) else { return }
                display = .failed(LilaCopy.localized("检测失败：", "Check failed: ") + error.localizedDescription)
            }
        }
    }

    private func riskColor(_ score: Int) -> Color {
        // The same band color is used for small text, not just the arc.
        switch score {
        case ...25: return NativeDesign.adaptive(light: 0x116446, dark: 0x8ADFB7)
        case ...40: return LilaColors.selectedInk
        case ...70: return NativeDesign.adaptive(light: 0x8D4507, dark: 0xFFC47B)
        default: return NativeDesign.adaptive(light: 0xA42838, dark: 0xFF9CA8)
        }
    }

    private func scoreHeader(_ report: NetEnvReport) -> some View {
        let tint = report.displayedScore.map(riskColor) ?? LilaColors.muted
        let score = report.isComplete ? "\(report.riskScore)" : "—"
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            if typeSize >= .xxLarge {
                Text(LilaCopy.localized("风险指数", "Risk index") + " · " + score)
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(tint)
            } else {
                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.16), lineWidth: 7)
                    if let value = report.displayedScore, value > 0 {
                        Circle()
                            .trim(from: 0, to: CGFloat(value) / 100)
                            .stroke(tint, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    VStack(spacing: 1) {
                        Text(score).font(.title2.bold().monospacedDigit()).foregroundStyle(tint)
                        Text(LilaCopy.localized("风险指数", "Risk"))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 88, height: 88)
                .padding(4)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(report.gradeLabel).font(.headline).foregroundStyle(tint)
                Text(report.verdict).font(.footnote).foregroundStyle(.secondary)
                Text(LilaCopy.localized("风险指数 0–100 · 非概率", "Risk index 0–100 · Not a probability"))
                    .font(.caption).foregroundStyle(.secondary)
                Text(report.checkedAt, style: .time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(LilaSpacing.medium)
        .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: LilaSpacing.tileRadius))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func chipLabels(_ report: NetEnvReport) -> some View {
        chip(report.ipType.label, color: LilaColors.selectedInk)
        if let isNative = report.isNative {
            chip(isNative
                 ? LilaCopy.localized("注册地一致", "Region matches")
                 : LilaCopy.localized("注册地不同", "Regions differ"),
                 color: LilaColors.selectedInk)
        }
        chip(report.ip.contains(":") ? "IPv6" : "IPv4", color: LilaColors.muted)
    }

    private func chips(_ report: NetEnvReport) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { chipLabels(report) }.fixedSize()
            VStack(alignment: .leading, spacing: 6) { chipLabels(report) }
        }
    }

    private func chip(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }

    private func detailRows(_ report: NetEnvReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            row(LilaCopy.localized("出口 IP", "Egress IP"), report.ip, mono: true)
            let place = [report.country, report.region, report.city]
                .compactMap { $0 }.joined(separator: " · ")
            if !place.isEmpty {
                row(LilaCopy.localized("归属地", "Location"), place)
            }
            if let isp = report.isp ?? report.org {
                row(LilaCopy.localized("运营商", "ISP"), isp)
            }
            if let asn = report.asn {
                row("ASN", "AS\(asn)" + (report.asnHolder.map { " · " + $0 } ?? ""))
            }
            if let rdns = report.reverseDNS {
                row(LilaCopy.localized("反向域名", "Reverse DNS"), rdns, mono: true)
            } else {
                row(LilaCopy.localized("反向域名", "Reverse DNS"),
                    reverseDNSStatusText(report.reverseDNSOutcome))
            }
        }
    }

    private func reverseDNSStatusText(_ outcome: NetEnvReverseDNSOutcome) -> String {
        switch outcome {
        case .resolved:
            return LilaCopy.localized("已解析", "Resolved")
        case .noRecord:
            return LilaCopy.localized("无 PTR 记录", "No PTR record")
        case .timedOut:
            return LilaCopy.localized("查询超时", "Timed out")
        case .networkError, .serviceUnavailable, .cancelled, .unknown:
            return LilaCopy.localized("无法检测", "Could not check")
        }
    }

    private func row(_ label: String, _ value: String, mono: Bool = false) -> some View {
        let large = typeSize >= .xLarge
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return layout {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: large ? nil : 76, alignment: .leading)
            Text(value)
                .font(mono ? .subheadline.monospaced() : .subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private func factorRows(_ report: NetEnvReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(LilaCopy.localized("分数怎么来的", "How the score is built"))
                .font(.subheadline.weight(.semibold))
            ForEach(report.factors) { factor in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: factor.points > 0
                          ? "plus.circle.fill"
                          : (factor.points < 0 ? "minus.circle.fill" : "info.circle"))
                        .foregroundStyle(factor.points > 0 ? Color.orange : Color.secondary)
                        .font(.caption)
                    Text(factor.label)
                        .font(.caption)
                    Spacer()
                    Text(factor.points == 0 ? "±0"
                         : (factor.points > 0 ? "+\(factor.points)" : "\(factor.points)"))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func leakRows(_ report: NetEnvReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(LilaCopy.localized("泄露检测", "Leak checks"))
                .font(.subheadline.weight(.semibold))
            ForEach(report.leaks) { leak in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: leak.status == .ok
                          ? "checkmark.shield.fill"
                          : (leak.status == .warning
                             ? "exclamationmark.shield.fill" : "shield.fill"))
                        .foregroundStyle(leak.status == .ok
                                         ? .green
                                         : (leak.status == .warning ? .orange : .secondary))
                        .font(.caption)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(leak.title)
                            .font(.caption.weight(.semibold))
                        Text(leak.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
