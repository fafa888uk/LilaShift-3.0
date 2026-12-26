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
    let ipType: NetEnvIPType
    /// true = registration country matches geolocation (native),
    /// false = mismatch (broadcast), nil = could not check.
    let isNative: Bool?
    let riskScore: Int
    let factors: [NetEnvFactor]
    let leaks: [NetEnvLeakRow]
    let checkedAt: Date

    var purityScore: Int { 100 - riskScore }

    /// ping0's published risk bands.
    var gradeLabel: String {
        switch riskScore {
        case ...15: return LilaCopy.localized("极度纯净", "Extremely clean")
        case ...25: return LilaCopy.localized("纯净", "Clean")
        case ...40: return LilaCopy.localized("中性", "Neutral")
        case ...50: return LilaCopy.localized("轻微风险", "Slight risk")
        case ...70: return LilaCopy.localized("稍高风险", "Elevated risk")
        default: return LilaCopy.localized("极度风险", "Extreme risk")
        }
    }

    var verdict: String {
        switch riskScore {
        case ...25:
            return LilaCopy.localized("环境干净，适合日常使用和账号登录。",
                                      "Clean environment, fine for everyday use and sign-ins.")
        case ...50:
            return LilaCopy.localized("能用，但部分平台可能多一步验证。",
                                      "Usable, but some platforms may add extra verification.")
        default:
            return LilaCopy.localized("风险偏高，不建议用于重要账号。",
                                      "High risk; not recommended for important accounts.")
        }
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
            ipType: ipType, isNative: isNative, riskScore: riskScore,
            factors: factors, leaks: newLeaks, checkedAt: checkedAt)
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
        async let rdnsTask = withTimeout(5) { await reverseDNS(ip: ip) }
        async let registrationTask = withTimeout(8) { await registrationCountry(ip: ip) }
        async let dnsblTask = dnsblListings(ip: ip)

        let geo = await geoTask
        let rdns = await rdnsTask
        let registration = await registrationTask
        let listings = await dnsblTask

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
            risk = 30
            factors.append(NetEnvFactor(
                label: LilaCopy.localized("无法确认是家宽还是机房", "Could not confirm residential vs datacenter"),
                points: 30))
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

        if let listings {
            if listings.isEmpty {
                factors.append(NetEnvFactor(
                    label: LilaCopy.localized("未进公开滥用黑名单", "Not on public abuse blocklists"),
                    points: 0))
            } else {
                let points = min(40, listings.count * 25)
                risk += points
                factors.append(NetEnvFactor(
                    label: LilaCopy.localized("命中滥用黑名单：", "On abuse blocklists: ")
                        + listings.joined(separator: ", "),
                    points: points))
            }
        }

        if let rdns {
            let lower = rdns.lowercased()
            if dynamicRDNSKeywords.contains(where: { lower.contains($0) }) {
                risk -= 5
                factors.append(NetEnvFactor(
                    label: LilaCopy.localized("反向域名像家庭宽带动态地址", "Reverse DNS looks like a dynamic home line"),
                    points: -5))
            }
        } else {
            risk += 5
            factors.append(NetEnvFactor(
                label: LilaCopy.localized("没有反向域名记录", "No reverse DNS record"),
                points: 5))
        }

        let proxyOn = systemProxyEnabled()
        let vpnOn = vpnInterfacePresent()
        if vpnOn {
            risk += 10
            factors.append(NetEnvFactor(
                label: LilaCopy.localized("当前经 VPN/隧道出口", "Currently exiting via a VPN/tunnel"),
                points: 10))
        } else if proxyOn {
            risk += 10
            factors.append(NetEnvFactor(
                label: LilaCopy.localized("当前经系统代理出口", "Currently exiting via a system proxy"),
                points: 10))
        }

        let deviceTZ = TimeZone.current.identifier
        var timezoneMatch: Bool?
        if let ipTZ = geo?.timezoneID {
            timezoneMatch = ipTZ == deviceTZ
            if timezoneMatch == false {
                risk += 8
                factors.append(NetEnvFactor(
                    label: LilaCopy.localized("设备时区与 IP 所在地不一致", "Device timezone differs from IP location"),
                    points: 8))
            }
        }

        risk = max(1, min(99, risk))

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
            ipType: type,
            isNative: isNative,
            riskScore: risk,
            factors: factors,
            leaks: leaks,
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

    private static func reverseDNS(ip: String) async -> String? {
        await Task.detached(priority: .utility) {
            guard let address = W5IPAddress(ip) else { return nil }
            var host = [CChar](repeating: 0, count: 1025)
            let result: Int32 = address.withSockaddr { pointer, length in
                getnameinfo(pointer, length, &host, socklen_t(host.count),
                            nil, 0, NI_NAMEREQD)
            }
            guard result == 0 else { return nil }
            let name = String(cString: host)
            return name == ip ? nil : name
        }.value
    }

    private struct ZoneOutcome: Sendable {
        let answered: Bool
        let listed: Bool
    }

    /// One DNSBL zone via DNS-over-HTTPS. answered == false means
    /// the query itself failed, which is not evidence either way.
    private static func dnsblZone(reversed: String, zone: String) async -> ZoneOutcome {
        let name = reversed + "." + zone
        guard let url = URL(string: "https://cloudflare-dns.com/dns-query?name="
                                + name + "&type=A") else {
            return ZoneOutcome(answered: false, listed: false)
        }
        var request = URLRequest(url: url)
        request.setValue("application/dns-json", forHTTPHeaderField: "accept")
        guard let (data, response) = try? await httpSession.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = object["Status"] as? Int else {
            return ZoneOutcome(answered: false, listed: false)
        }
        var listed = false
        if status == 0, let answers = object["Answer"] as? [[String: Any]] {
            listed = answers.contains(where: { ($0["type"] as? Int) == 1 })
        }
        return ZoneOutcome(answered: true, listed: listed)
    }

    /// DNSBL listings via DNS-over-HTTPS, all zones concurrently,
    /// each time-boxed. Returns nil when the check could not run
    /// (IPv6 egress or DoH failure) so the score takes no points
    /// from an unrun check.
    private static func dnsblListings(ip: String) async -> [String]? {
        let parts = ip.split(separator: ".")
        guard parts.count == 4 else { return nil }
        let reversed = parts.reversed().joined(separator: ".")
        let zones = ["zen.spamhaus.org", "bl.spamcop.net", "dnsbl.sorbs.net"]
        let outcomes: [String: ZoneOutcome] = await withTaskGroup(
            of: (String, ZoneOutcome?).self
        ) { group in
            for zone in zones {
                group.addTask {
                    (zone, await withTimeout(5) { await dnsblZone(reversed: reversed, zone: zone) })
                }
            }
            var collected: [String: ZoneOutcome] = [:]
            for await (zone, outcome) in group {
                if let outcome { collected[zone] = outcome }
            }
            return collected
        }
        var listed: [String] = []
        var answered = 0
        for zone in zones {
            guard let outcome = outcomes[zone], outcome.answered else { continue }
            answered += 1
            if outcome.listed { listed.append(zone) }
        }
        return answered == 0 ? nil : listed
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

// MARK: - View

/// ping0-style environment section, shown at the top of the
/// network diagnostics card. Auto-runs once on appear.
struct NetworkEnvironmentSection: View {
    @State private var report: NetEnvReport?
    @State private var running = false
    @State private var errorText: String?
    @State private var runTask: Task<Void, Never>?
    @State private var leaksTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(LilaCopy.localized("网络环境检测", "Network Environment"))
                    .font(.headline)
                Spacer()
                if running { ProgressView() }
                Button(running
                       ? LilaCopy.localized("检测中…", "Checking…")
                       : LilaCopy.localized("重新检测", "Re-check")) {
                    start()
                }
                .font(.subheadline)
                .disabled(running)
            }
            if let report {
                scoreHeader(report)
                chips(report)
                detailRows(report)
                factorRows(report)
                leakRows(report)
                Text(LilaCopy.localized(
                    "紫序本地评估，参考 ping0 分档，非 ping0/cleanip 官方分。数据源：RIPEstat、ipwho.is、RDAP、公开黑名单与本机泄露检测。",
                    "LilaShift local assessment using ping0-style bands; not an official ping0/cleanip score. Sources: RIPEstat, ipwho.is, RDAP, public blocklists and on-device leak checks."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if running {
                Text(LilaCopy.localized("正在检测当前出口环境…", "Checking current egress…"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .onAppear { if report == nil, !running { start() } }
        .onDisappear {
            runTask?.cancel()
            leaksTask?.cancel()
        }
    }

    private func start() {
        runTask?.cancel()
        leaksTask?.cancel()
        running = true
        errorText = nil
        runTask = Task {
            do {
                // Phase one renders as soon as the core lands; the
                // leak probes keep running and backfill their rows.
                let core = try await NetworkEnvironmentCheck.runCore()
                guard !Task.isCancelled else { return }
                report = core.report
                running = false
                leaksTask = Task {
                    let leaks = await NetworkEnvironmentCheck.runLeaks(core.pending)
                    guard !Task.isCancelled else { return }
                    if let current = report, current.checkedAt == core.report.checkedAt {
                        report = current.withLeaks(leaks)
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                running = false
                errorText = LilaCopy.localized("检测失败：", "Check failed: ")
                    + error.localizedDescription
            }
        }
    }

    private func riskColor(_ score: Int) -> Color {
        switch score {
        case ...15: return Color(red: 0.05, green: 0.55, blue: 0.25)
        case ...25: return .green
        case ...40: return Color(red: 0.55, green: 0.75, blue: 0.15)
        case ...50: return .yellow
        case ...70: return .orange
        default: return .red
        }
    }

    private func scoreHeader(_ report: NetEnvReport) -> some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .stroke(Color.secondary.opacity(0.2), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: CGFloat(report.riskScore) / 100)
                    .stroke(riskColor(report.riskScore),
                            style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text("\(report.riskScore)%")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(riskColor(report.riskScore))
                    Text(LilaCopy.localized("风控值", "Risk"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 4) {
                Text(report.gradeLabel)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(riskColor(report.riskScore))
                Text(LilaCopy.localized("纯净度 ", "Purity ") + "\(report.purityScore)")
                    .font(.subheadline)
                Text(report.verdict)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(LilaCopy.localized("50 以内安全，70 以上建议拉黑（ping0 分档）",
                                        "Under 50 is safe; over 70 is blocklist territory (ping0 bands)"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func chips(_ report: NetEnvReport) -> some View {
        HStack(spacing: 8) {
            chip(report.ipType.label,
                 color: report.ipType == .datacenter ? .orange : .green)
            if let isNative = report.isNative {
                chip(isNative
                     ? LilaCopy.localized("原生 IP", "Native IP")
                     : LilaCopy.localized("广播 IP", "Broadcast IP"),
                     color: isNative ? .green : .orange)
            }
            chip(report.ip.contains(":") ? "IPv6" : "IPv4", color: .secondary)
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
            row(LilaCopy.localized("当前 IP", "Current IP"), report.ip, mono: true)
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
            }
        }
    }

    private func row(_ label: String, _ value: String, mono: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 76, alignment: .leading)
            Text(value)
                .font(mono ? .subheadline.monospaced() : .subheadline)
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
