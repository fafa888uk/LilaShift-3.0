// SPDX-License-Identifier: GPL-3.0-only
// W7 egress / QUIC / TLS probe (LilaShift 5.0.0, Wave 2: AppleLens
// iOS subset) — the portable part of AppleLens's `Probe` module
// (Kianuni/AppleLens README §3, MIT, v1.2.0), reimplemented with
// iOS public APIs only.
//
// What is portable, and what is not (audit §3.4):
//   • Portable: egress measurement (see below), a native UDP 443 /
//     QUIC handshake test, and TLS certificate-chain checks.
//   • Not portable, and not attempted: the system proxy-exception
//     audit (an iOS app cannot read system proxy configuration)
//     and Fake-IP pollution verdicts (whether the user routes
//     through a proxy is not visible to the app). The probe view
//     states both limits on screen.
//   • Egress ASN / BGP itself is W5's job: the view reuses
//     `W5RIPEstatClient.egressInfo()` instead of duplicating it.
//     This file adds the `cdn-cgi/trace` lanes, which W5 does not
//     have: AppleLens's four lanes reduce on iOS to two trace
//     lanes (the default route and 1.1.1.1), because the other two
//     lanes are host-specific trace fetches that need the same
//     mechanism, not a different one.
//
// Honesty rules, enforced by the types:
//   • Every outcome is explicit: connected, timeout, failed (with
//     the system error text), or no result. A timeout is shown as
//     a timeout, never as a latency.
//   • TLS trust is the system's own verdict
//     (`SecTrustEvaluateWithError`). A chain that fails system
//     trust is flagged as a possible intercept; a chain that
//     passes is reported with its leaf subject and issuer, and a
//     leaf whose subject names a known local-proxy issuer
//     (Surge / Proxyman / Charles / mitmproxy / Clash, the list
//     AppleLens highlights) is flagged too. A custom root the
//     user installed and trusts cannot be distinguished from a
//     legitimate root by this check, and the view says so.
//   • A certificate's issuer is read from the next certificate in
//     the chain (its subject), never guessed from the leaf.
import Foundation
import Network
import Security

/// One `cdn-cgi/trace` lane result: the public IP and country
/// code the trace endpoint observed, or `nil` fields when the
/// fetch failed. `error` carries the failure text when set.
struct W7TraceLaneResult: Equatable, Sendable {
    let host: String
    let ip: String?
    let country: String?
    let error: String?
}

/// One QUIC handshake outcome.
enum W7QUICOutcome: Equatable, Sendable {
    case connected
    case timeout
    case cancelled
    case failed(String)
}

/// One QUIC probe result: the host, its outcome, and the elapsed
/// time in seconds (`nil` when the probe never completed).
struct W7QUICResult: Equatable, Sendable {
    let host: String
    let outcome: W7QUICOutcome
    let elapsed: TimeInterval?
}

/// One certificate in a TLS chain: its subject summary and the
/// subject of the certificate that issued it (`nil` for the root).
struct W7TLSCertificate: Equatable, Sendable {
    let subject: String
    let issuer: String?
}

/// One TLS endpoint probe result.
struct W7TLSResult: Equatable, Sendable {
    let host: String
    /// The HTTP status when a response arrived; `nil` when the
    /// request failed before responding (the TLS handshake may
    /// still have been observed — see `certificates`).
    let statusCode: Int?
    /// The system's trust verdict for the presented chain;
    /// `nil` when no chain was captured.
    let trusted: Bool?
    let certificates: [W7TLSCertificate]
    /// True when system trust failed, or when a certificate
    /// subject names a known local-proxy issuer.
    let possibleMitM: Bool
    let error: String?
    let elapsed: TimeInterval?
}

enum W7EgressProbe {
    /// The two trace lanes: the default route and 1.1.1.1
    /// (reached by its hostname, whose certificate validates).
    static let traceHosts = ["www.cloudflare.com", "one.one.one.one"]

    /// The QUIC handshake targets AppleLens probes: the PCC /
    /// Cloudflare relay edge and the Fastly Apple relay edge.
    static let quicHosts = ["cp4.cloudflare.com", "apple-relay.fastly-edge.com"]

    /// The nine TLS endpoints AppleLens checks.
    static let tlsHosts = [
        "guzzoni.apple.com",
        "gspe1-ssl.ls.apple.com",
        "api.smoot.apple.com",
        "inference.issuer.apple.com",
        "mask-api.icloud.com",
        "ropes.apple.com",
        "apple-relay.cloudflare.com",
        "apple-relay.fastly-edge.com",
        "lens.google.com",
    ]

    /// Issuer-name hints for a local intercepting proxy, the list
    /// AppleLens highlights on its TLS results.
    static let proxyIssuerHints = ["Surge", "Proxyman", "Charles", "mitmproxy", "Clash"]

    static let requestTimeout: TimeInterval = 8
    static let quicTimeout: TimeInterval = 10

    // MARK: - cdn-cgi/trace lanes

    /// Parses a `cdn-cgi/trace` response body (`key=value` lines)
    /// into the observed public IP and country code. The IP is
    /// accepted only when it parses as a real IP address; anything
    /// else yields `nil` instead of a displayed guess.
    static func parseTrace(_ text: String) -> (ip: String?, country: String?) {
        var ip: String?
        var country: String?
        var invalidIP = false
        var invalidCountry = false
        for line in text.components(separatedBy: .newlines) {
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "ip":
                guard !parts[1].contains("%"), !parts[1].utf8.contains(0),
                      let candidate = W5IPAddress(parts[1]), ip == nil || ip == candidate.description else {
                    invalidIP = true
                    continue
                }
                ip = candidate.description
            case "loc":
                let region = parts[1].uppercased()
                guard parts[1].utf8.count == 2, parts[1].utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }),
                      country == nil || country == region else {
                    invalidCountry = true
                    continue
                }
                country = region
            default:
                break
            }
        }
        // These are independent fields. A malformed or conflicting field
        // stays invalid even if a later line looks valid. The live probe
        // still requires a valid IP before publishing a successful reading.
        return (invalidIP ? nil : ip, invalidCountry ? nil : country)
    }

    static func traceLane(host: String) async -> W7TraceLaneResult {
        do {
            guard let url = URL(string: "https://\(host)/cdn-cgi/trace") else { throw URLError(.badURL) }
            let session = URLSession(configuration: probeConfiguration())
            defer { session.invalidateAndCancel() }
            let (bytes, response) = try await session.bytes(for: URLRequest(url: url), delegate: W7TLSDelegate())
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url?.host == host,
                  response.expectedContentLength <= 16_384 else { throw URLError(.badServerResponse) }
            var data = Data()
            for try await byte in bytes {
                try Task.checkCancellation()
                guard data.count < 16_384 else { throw URLError(.dataLengthExceedsMaximum) }
                data.append(byte)
            }
            let parsed = parseTrace(String(decoding: data, as: UTF8.self))
            guard let ip = parsed.ip else { throw URLError(.cannotParseResponse) }
            return W7TraceLaneResult(host: host, ip: ip, country: parsed.country, error: nil)
        } catch {
            return W7TraceLaneResult(host: host, ip: nil, country: nil, error: error.localizedDescription)
        }
    }

    private static func probeConfiguration() -> URLSessionConfiguration {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = requestTimeout
        settings.timeoutIntervalForResource = requestTimeout
        settings.httpShouldSetCookies = false
        settings.httpCookieStorage = nil
        settings.urlCache = nil
        settings.urlCredentialStorage = nil
        return settings
    }

    // MARK: - QUIC handshake

    /// Opens a QUIC (h3) connection to `host:443` and reports
    /// whether the handshake completed. `.ready` means the QUIC
    /// handshake succeeded; anything else is a failure or a
    /// timeout — never a silent success.
    static func probeQUIC(host: String, timeout: TimeInterval = quicTimeout) async -> W7QUICResult {
        let session = W7QUICProbeSession(host: host, timeout: timeout, start: ContinuousClock.now)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { session.start($0) }
        } onCancel: {
            session.cancel()
        }
    }

    // MARK: - TLS certificate checks

    /// Whether any certificate subject in the chain names a known
    /// local-proxy issuer. Pure, so the hint list is unit-testable
    /// without any network access.
    static func possibleMitM(subjects: [String]) -> Bool {
        subjects.contains { subject in
            proxyIssuerHints.contains { hint in
                subject.localizedCaseInsensitiveContains(hint)
            }
        }
    }

    /// Probes one TLS endpoint: performs a request, captures the
    /// presented certificate chain through the session delegate,
    /// and evaluates system trust. The HTTP status is recorded as
    /// observed; a 4xx/5xx status is not a TLS failure.
    static func probeTLS(host: String) async -> W7TLSResult {
        let start = ContinuousClock.now
        guard let url = URL(string: "https://\(host)/") else {
            return W7TLSResult(
                host: host, statusCode: nil, trusted: nil, certificates: [],
                possibleMitM: false, error: "Invalid endpoint URL", elapsed: nil)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = requestTimeout
        let delegate = W7TLSDelegate()
        request.httpMethod = "HEAD"
        let session = URLSession(configuration: probeConfiguration(), delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var statusCode: Int?
        var requestError: String?
        do {
            let (_, response) = try await session.data(for: request)
            statusCode = (response as? HTTPURLResponse)?.statusCode
        } catch {
            requestError = error.localizedDescription
        }
        let elapsed = w7Seconds(of: ContinuousClock.now - start)
        guard !Task.isCancelled, let trust = delegate.trust else {
            return W7TLSResult(
                host: host, statusCode: statusCode, trusted: nil, certificates: [],
                possibleMitM: false, error: requestError, elapsed: elapsed)
        }
        var trustError: CFError?
        let trusted = SecTrustEvaluateWithError(trust, &trustError)
        let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate] ?? []
        let subjects = chain.map { SecCertificateCopySubjectSummary($0) as String? ?? L("Unknown") }
        let certificates = subjects.enumerated().map { index, subject in
            W7TLSCertificate(subject: subject, issuer: subjects[safe: index + 1])
        }
        let flagged = !trusted || possibleMitM(subjects: subjects)
        return W7TLSResult(
            host: host, statusCode: statusCode, trusted: trusted,
            certificates: certificates, possibleMitM: flagged,
            error: requestError, elapsed: elapsed)
    }

}

enum W7Endpoint: Hashable, Sendable {
    case egress
    case trace(String)
    case quic(String)
    case tls(String)

    static var jobs: [W7Endpoint] {
        [.egress] + W7EgressProbe.traceHosts.map(Self.trace)
            + W7EgressProbe.quicHosts.map(Self.quic) + W7EgressProbe.tlsHosts.map(Self.tls)
    }

    var timeout: TimeInterval {
        switch self {
        case .egress: return 12
        case .quic: return W7EgressProbe.quicTimeout + 1
        default: return W7EgressProbe.requestTimeout + 1
        }
    }

    func measure() async -> W7Observation {
        do {
            return try await AsyncWorkDeadline.run(seconds: timeout) {
                switch self {
                case .egress: return .egress(try await W5RIPEstatClient().egressInfo())
                case .trace(let host): return .trace(await W7EgressProbe.traceLane(host: host))
                case .quic(let host): return .quic(await W7EgressProbe.probeQUIC(host: host))
                case .tls(let host): return .tls(await W7EgressProbe.probeTLS(host: host))
                }
            }
        } catch { return .issue(error.localizedDescription) }
    }
}

enum W7Observation: Sendable, Equatable {
    case egress(W5EgressInfo)
    case trace(W7TraceLaneResult)
    case quic(W7QUICResult)
    case tls(W7TLSResult)
    case issue(String)

    var confirmed: Bool {
        switch self {
        case .egress(let value): return W5IPAddress(value.publicIP) != nil
        case .trace(let result): return result.error == nil && result.ip.flatMap { W5IPAddress($0) } != nil
        case .quic(let result): return result.outcome == .connected
        case .tls(let result):
            // HTTP refusal (including HEAD 405) is a response, not a TLS failure.
            return result.trusted == true && !result.possibleMitM && result.error == nil && result.statusCode != nil
        case .issue: return false
        }
    }
}

struct W7ProbeSnapshot: Sendable {
    var observations: [W7Endpoint: W7Observation] = [:]

    var completed: Int { observations.count }
    var confirmed: Int { observations.values.filter(\.confirmed).count }
    var pendingOrUnconfirmed: [W7Endpoint] {
        W7Endpoint.jobs.filter { observations[$0]?.confirmed != true }
    }
    var distinctExits: Int {
        let addresses = observations.values.compactMap { result -> W5IPAddress? in
            guard result.confirmed else { return nil }
            switch result {
            case .egress(let info): return W5IPAddress(info.publicIP)
            case .trace(let row): return row.ip.flatMap { W5IPAddress($0) }
            default: return nil
            }
        }
        return Set(addresses).count
    }
}

enum W7ProbeBatch {
    /// Stable rows, at most four requests, publish each completion right
    /// away. Neither the first slow exit nor the last TLS host gates others.
    static func run(
        jobs: [W7Endpoint],
        probe: @escaping @Sendable (W7Endpoint) async -> W7Observation = { await $0.measure() },
        publish: @escaping @MainActor @Sendable (W7Endpoint, W7Observation) -> Void
    ) async {
        await withTaskGroup(of: (W7Endpoint, W7Observation).self) { group in
            var next = jobs.makeIterator()
            for _ in 0..<4 {
                guard !Task.isCancelled, let job = next.next() else { break }
                group.addTask { (job, await probe(job)) }
            }
            while let (job, result) = await group.next() {
                if Task.isCancelled { group.cancelAll(); return }
                await publish(job, result)
                if !Task.isCancelled, let other = next.next() {
                    group.addTask { (other, await probe(other)) }
                }
            }
        }
    }
}

/// One QUIC handshake attempt. A class (not a closure over
/// locals) so the connection, its state handler and the timeout
/// task can all refer to the same attempt without capturing a
/// non-Sendable `NWConnection` in a `@Sendable` closure — the
/// same `@unchecked Sendable` shape `W5ICMPSocket` uses.
/// `finish` resumes the continuation exactly once, guarded by
/// the lock; the timeout task keeps the session alive until the
/// handshake or the timeout ends it.
private final class W7QUICProbeSession: @unchecked Sendable {
    private let host: String
    private let timeout: TimeInterval
    private let startedAt: ContinuousClock.Instant
    private let lock = NSLock()
    private var continuation: CheckedContinuation<W7QUICResult, Never>?
    private var outcome: W7QUICResult?
    private var timeoutTask: Task<Void, Never>?
    private let connection: NWConnection

    init(host: String, timeout: TimeInterval, start: ContinuousClock.Instant) {
        self.host = host
        self.timeout = timeout
        self.startedAt = start
        self.connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(integerLiteral: 443),
            using: .quic(alpn: ["h3"]))
    }

    func start(_ continuation: CheckedContinuation<W7QUICResult, Never>) {
        let precompleted = lock.withLock { () -> W7QUICResult? in
            // Cancellation can win before the continuation is installed.
            if let outcome { return outcome }
            self.continuation = continuation
            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready: self.finish(.connected)
                case .failed(let error): self.finish(.failed(String(describing: error)))
                default: break
                }
            }
            timeoutTask = Task {
                try? await Task.sleep(for: .seconds(self.timeout))
                guard !Task.isCancelled else { return }
                self.finish(.timeout)
            }
            connection.start(queue: DispatchQueue(label: "com.lilashift.w7-quic"))
            return nil
        }
        if let precompleted { continuation.resume(returning: precompleted) }
    }

    func cancel() { finish(.cancelled) }

    private func finish(_ status: W7QUICOutcome) {
        let elapsed: TimeInterval? = status == .connected ? w7Seconds(of: ContinuousClock.now - startedAt) : nil
        let result = W7QUICResult(host: host, outcome: status, elapsed: elapsed)
        let completed = lock.withLock { () -> (CheckedContinuation<W7QUICResult, Never>?, Task<Void, Never>?) in
            guard outcome == nil else { return (nil, nil) }
            outcome = result
            let completion = (continuation, timeoutTask)
            continuation = nil
            timeoutTask = nil
            return completion
        }
        guard let continuation = completed.0 else { return }
        completed.1?.cancel()
        connection.cancel()
        continuation.resume(returning: result)
    }
}

/// Captures the server trust object presented during a TLS
/// handshake. One delegate per probe, so no cross-host sharing.
private final class W7TLSDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    // A different host's certificate is not evidence about this endpoint.
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    private let lock = NSLock()
    private var capturedTrust: SecTrust?

    var trust: SecTrust? {
        lock.withLock { capturedTrust }
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if let presented = challenge.protectionSpace.serverTrust {
            lock.withLock { capturedTrust = presented }
        }
        completionHandler(.performDefaultHandling, nil)
    }
}

/// `Duration` as seconds. A file-private helper instead of an
/// extension on `Duration`, so no other file can collide with it.
private func w7Seconds(of duration: Duration) -> Double {
    let parts = duration.components
    return Double(parts.seconds) + Double(parts.attoseconds) / 1_000_000_000_000_000_000
}

/// Safe index for the chain-issuer lookup: the issuer of the last
/// certificate is unknown, not the leaf.
private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
