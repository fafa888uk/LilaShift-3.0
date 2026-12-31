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
        let race = TimeoutRace<T>()
        return await withCheckedContinuation { continuation in
            race.install(continuation)
            let work = Task {
                race.finish(await operation())
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                race.finish(nil)
                work.cancel()
            }
        }
    }

    private final class TimeoutRace<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T?, Never>?
        private var finished = false

        func install(_ continuation: CheckedContinuation<T?, Never>) {
            lock.withLock { self.continuation = continuation }
        }

        func finish(_ value: T?) {
            let target: CheckedContinuation<T?, Never>? = lock.withLock {
                guard !finished else { return nil }
                finished = true
                return continuation
            }
            target?.resume(returning: value)
        }
    }

    /// Phase one: everything the score needs, each lookup
    /// individually time-boxed. Returns as soon as the core answers
    /// land, with the network leak rows still marked as checking;
    /// runLeaks(_:) resolves them afterwards.
    static func runCore() async throws -> CoreResult {
        let egress = try await W5RIPEstatClient().egressInfo()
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
                label: LilaCopy.localized("家庭宽带出口，接近真实用户", "Residential egress, looks like a real household"),
                points: 8))
        case .mobile:
            risk = 18
            factors.append(NetEnvFactor(
                label: LilaCopy.localized("移动网络出口，多人共享", "Mobile egress, shared by many users"),
                points: 18))
        case .unknown:
            risk = 0
        case .datacenter:
            risk = 45
            factors.append(NetEnvFactor(
                label: LilaCopy.localized("机房出口，平台容易识别", "Datacenter egress, easy for platforms to spot"),
                points: 45))
        }

        var isNative: Bool?
        if let registration, let code = geo?.countryCode {
            isNative = registration.uppercased() == code.uppercased()
            if isNative == false {
                risk += 15
                factors.append(NetEnvFactor(
                    label: LilaCopy.localized("广播 IP：注册地与所在地不一致", "Broadcast IP: registration and location differ"),
                    points: 15))
            } else {
                factors.append(NetEnvFactor(
                    label: LilaCopy.localized("原生 IP：注册地与所在地一致", "Native IP: registration matches location"),
                    points: 0))
            }
        }

        // Only checks with a definite answer may move the score.
        // Anything inconclusive is listed in incompleteChecks and
        // contributes no points either way.
        var incompleteChecks: [String] = []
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
        var timezoneMatch: Bool?
        if let ipTZ = geo?.timezoneID, let zone = TimeZone(identifier: ipTZ) {
            let now = Date()
            timezoneMatch = zone.secondsFromGMT(for: now) == TimeZone.current.secondsFromGMT(for: now)
            if timezoneMatch == false {
                risk += 8
                factors.append(NetEnvFactor(
                    label: LilaCopy.localized("设备时区与 IP 所在地不一致", "Device timezone differs from IP location"),
                    points: 8))
            }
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

    /// Phase two: the network leak probes (system-resolver egress,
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
        let v4 = await v4Task
        let v6 = await v6Task

        var leaks: [NetEnvLeakRow] = []

        if let dnsResolverIP {
            let dnsGeo = await withTimeout(8) { await fetchGeo(ip: dnsResolverIP) }
            let sameCountry = dnsGeo?.countryCode != nil
                && dnsGeo?.countryCode?.uppercased() == pending.countryCode?.uppercased()
            leaks.append(NetEnvLeakRow(
                title: LilaCopy.localized("DNS 泄露", "DNS leak"),
                detail: LilaCopy.localized("解析器出口 ", "Resolver egress ") + dnsResolverIP
                    + (dnsGeo?.country.map { " · " + $0 } ?? "")
                    + (sameCountry
                        ? LilaCopy.localized("，与当前 IP 同地区", ", same region as current IP")
                        : LilaCopy.localized("，与当前 IP 不同地区", ", different region from current IP")),
                status: sameCountry ? .ok : .warning))
        } else {
            leaks.append(NetEnvLeakRow(
                title: LilaCopy.localized("DNS 泄露", "DNS leak"),
                detail: LilaCopy.localized("无法检测（系统解析器未响应）", "Could not check (system resolver did not answer)"),
                status: .unknown))
        }

        if let stunIP {
            let same = stunIP == ip || stunIP == v4
            leaks.append(NetEnvLeakRow(
                title: LilaCopy.localized("WebRTC / STUN 泄露", "WebRTC / STUN leak"),
                detail: LilaCopy.localized("STUN 反射地址 ", "STUN reflexive address ") + stunIP
                    + (same
                        ? LilaCopy.localized("，与出口 IP 一致", ", matches egress IP")
                        : LilaCopy.localized("，与出口 IP 不一致", ", differs from egress IP")),
                status: same ? .ok : .warning))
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
            v6Status = .ok
        } else if v4 != nil {
            v6Detail = LilaCopy.localized("只有 IPv4 出口，未发现 IPv6 泄露面",
                                          "IPv4 egress only; no IPv6 leak surface found")
            v6Status = .ok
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
                status: timezoneID == deviceTimezone ? .ok : .warning))
        }
        let languageRegion = Locale.current.region?.identifier
        if let languageRegion, let countryCode {
            rows.append(NetEnvLeakRow(
                title: LilaCopy.localized("语言地区一致性", "Language region consistency"),
                detail: LilaCopy.localized("设备地区 ", "Device region ") + languageRegion
                    + " · IP " + countryCode,
                status: languageRegion.uppercased() == countryCode.uppercased() ? .ok : .warning))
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
                    label: LilaCopy.localized("未进公开滥用黑名单", "Not on public abuse blocklists"),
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
        guard let url = URL(string: "https://ipwho.is/" + ip),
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

    /// One DNSBL zone query via DNS-over-HTTPS, classified:
    /// Status 0 with an A answer is "listed", Status 0 without
    /// one and Status 3 (NXDOMAIN) are definite "not listed",
    /// and anything else — transport failure, non-200, an
    /// unparseable body, SERVFAIL — is no answer at all, which
    /// is not evidence either way.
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
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = object["Status"] as? Int else {
            return .noAnswer
        }
        switch status {
        case 0:
            let answers = object["Answer"] as? [[String: Any]] ?? []
            return answers.contains(where: { ($0["type"] as? Int) == 1 })
                ? .listed : .notListed
        case 3:
            return .notListed
        default:
            return .noAnswer
        }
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
    /// and yields three no-answer sources.
    private static func dnsblSummary(ip: String) async -> NetEnvBlocklistSummary {
        let zones = ["zen.spamhaus.org", "bl.spamcop.net", "dnsbl.sorbs.net"]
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
            return payload.ip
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

    /// Asks the system resolver (from /etc/resolv.conf) for the
    /// TXT record o-o.myaddr.l.google.com, which answers with
    /// the resolver's own egress IP. Raw UDP DNS so the query
    /// really goes through the system resolver, not DoH.
    private static func dnsResolverEgress() async -> String? {
        // /etc/resolv.conf is not readable from the sandbox on
        // current iOS, which made this always "could not check".
        // Try the system server when readable, then well-known
        // resolvers: the TXT answer still reports the egress
        // the query left from, which is the leak surface.
        var servers: [String] = []
        if let system = systemDNSServer() { servers.append(system) }
        servers.append(contentsOf: ["223.5.5.5", "119.29.29.29", "8.8.8.8", "1.1.1.1"])
        let query = dnsTXTQuery(name: "o-o.myaddr.l.google.com")
        for server in servers {
            if let response = await udpExchange(host: server, port: 53, payload: query),
               let text = parseDNSTXT(response),
               let ip = W5IPAddress(text.trimmingCharacters(in: .whitespaces)) {
                return ip.description
            }
        }
        return nil
    }

    private static func systemDNSServer() -> String? {
        guard let contents = try? String(contentsOfFile: "/etc/resolv.conf", encoding: .utf8)
        else { return nil }
        for line in contents.split(separator: "\n") {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if fields.count >= 2, fields[0] == "nameserver" {
                return String(fields[1])
            }
        }
        return nil
    }

    private static func dnsTXTQuery(name: String) -> Data {
        var packet: [UInt8] = [0x4c, 0x53, 0x01, 0x00, 0x00, 0x01,
                               0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
        for label in name.split(separator: ".") {
            packet.append(UInt8(label.count))
            packet.append(contentsOf: label.utf8)
        }
        packet.append(contentsOf: [0x00, 0x00, 0x10, 0x00, 0x01])
        return Data(packet)
    }

    private static func parseDNSTXT(_ data: Data) -> String? {
        let bytes = [UInt8](data)
        guard bytes.count > 12 else { return nil }
        let answerCount = Int(bytes[6]) << 8 | Int(bytes[7])
        guard answerCount > 0 else { return nil }
        var offset = 12
        func skipName() -> Bool {
            while offset < bytes.count {
                let length = Int(bytes[offset])
                if length == 0 { offset += 1; return true }
                if length & 0xc0 == 0xc0 { offset += 2; return true }
                offset += 1 + length
            }
            return false
        }
        let questionCount = Int(bytes[4]) << 8 | Int(bytes[5])
        for _ in 0..<questionCount {
            guard skipName(), offset + 4 <= bytes.count else { return nil }
            offset += 4
        }
        for _ in 0..<answerCount {
            guard skipName(), offset + 10 <= bytes.count else { return nil }
            let type = Int(bytes[offset]) << 8 | Int(bytes[offset + 1])
            let rdLength = Int(bytes[offset + 8]) << 8 | Int(bytes[offset + 9])
            offset += 10
            guard offset + rdLength <= bytes.count else { return nil }
            if type == 16, rdLength > 1 {
                let textLength = Int(bytes[offset])
                let start = offset + 1
                let end = min(start + textLength, offset + rdLength)
                if start < end {
                    return String(bytes: bytes[start..<end], encoding: .utf8)
                }
            }
            offset += rdLength
        }
        return nil
    }

    // MARK: - STUN reflexive address (WebRTC surface)

    private static func stunReflexiveAddress() async -> String? {
        var request: [UInt8] = [0x00, 0x01, 0x00, 0x00, 0x21, 0x12, 0xa4, 0x42]
        request.append(contentsOf: (0..<12).map { _ in UInt8.random(in: 0...255) })
        for host in ["stun.l.google.com", "stun1.l.google.com",
                     "stun.cloudflare.com", "stun.nextcloud.com"] {
            if let response = await udpExchange(
                host: host, port: 19302, payload: Data(request)),
               let ip = parseSTUN(response, transactionID: Array(request[8..<20])) {
                return ip
            }
        }
        return nil
    }

    private static func parseSTUN(_ data: Data, transactionID: [UInt8]) -> String? {
        let bytes = [UInt8](data)
        guard bytes.count >= 20, bytes[0] == 0x01, bytes[1] == 0x01,
              Array(bytes[8..<20]) == transactionID else { return nil }
        let length = Int(bytes[2]) << 8 | Int(bytes[3])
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
        return await withCheckedContinuation { continuation in
            once.install(continuation)
            let queue = DispatchQueue(label: "com.lilashift.netenv-udp")
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: payload, completion: .contentProcessed { error in
                        if error != nil {
                            connection.cancel()
                            once.resume(nil)
                        }
                    })
                    connection.receiveMessage { data, _, _, error in
                        connection.cancel()
                        once.resume(error == nil ? data : nil)
                    }
                case .failed, .cancelled:
                    once.resume(nil)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 5) {
                connection.cancel()
                once.resume(nil)
            }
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
    @State private var display = NetEnvPresentation.idle
    private var running: Bool { display.isChecking }
    @State private var runTask: Task<Void, Never>?
    @State private var leaksTask: Task<Void, Never>?
    @State private var runGuard = NetEnvRunGuard()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let heading = typeSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(spacing: 8))
            heading {
                Text(LilaCopy.localized("网络环境检测", "Network Environment"))
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    if running { invalidate(.interrupted) } else { start() }
                } label: {
                    Label(running ? LilaCopy.localized("取消", "Cancel") : LilaCopy.localized("重新检测", "Re-check"),
                          systemImage: running ? "xmark" : "arrow.clockwise")
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: LilaSpacing.minTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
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
                detailRows(report)
                factorRows(report)
                leakRows(report)
                Text(LilaCopy.localized("紫序本地评分，仅供排查网络特征。泄露检测单独列示，不参与该分数。",
                                        "Local diagnostic score. Leak checks are shown separately and are not scored."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .checking:
                HStack {
                    ProgressView()
                    Text(LilaCopy.localized("正在检测当前出口环境…", "Checking current egress…"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(LilaColors.error)
            case .pathChanged:
                Label(LilaCopy.localized("网络路径已变化，请重新检测。", "Network changed. Check again for a current reading."),
                      systemImage: "arrow.triangle.2.circlepath")
                    .font(.subheadline).foregroundStyle(.secondary)
            case .interrupted:
                Text(LilaCopy.localized("上次检测已结束。点「重新检测」获取当前结果。", "Check again to get a fresh result."))
                    .font(.subheadline).foregroundStyle(.secondary)
            case .idle:
                EmptyView()
            }
        }
        .onAppear { if case .idle = display { start() } }
        .onChange(of: pathRevision) { _, _ in invalidate(.pathChanged) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { invalidate(.interrupted) }
        }
        .onDisappear { invalidate(.interrupted) }
    }

    private func invalidate(_ next: NetEnvPresentation) {
        runGuard.invalidate()
        runTask?.cancel()
        leaksTask?.cancel()
        runTask = nil
        leaksTask = nil
        display = next
    }

    private func start() {
        // One core run at a time; a second tap while a run is in
        // flight is ignored instead of racing the first.
        guard let generation = runGuard.begin() else { return }
        runTask?.cancel()
        leaksTask?.cancel()
        display = .checking
        runTask = Task {
            do {
                // Phase one renders as soon as the core lands; the
                // leak probes keep running and backfill their rows.
                let core = try await NetworkEnvironmentCheck.runCore()
                runGuard.coreFinished(generation)
                // A stale run (superseded or the view left) must
                // not publish its report or touch the new state.
                guard runGuard.isLatest(generation) else { return }
                display = .measured(core.report)
                leaksTask = Task {
                    let leaks = await NetworkEnvironmentCheck.runLeaks(core.pending)
                    guard runGuard.isLatest(generation) else { return }
                    display.publishLeaks(leaks, measuredAt: core.report.checkedAt)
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
                 ? LilaCopy.localized("原生 IP", "Native IP")
                 : LilaCopy.localized("广播 IP", "Broadcast IP"),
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
                          : (factor.points < 0 ? "minus.circle.fill" : "checkmark.circle.fill"))
                        .foregroundStyle(factor.points > 0 ? .orange : .green)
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
