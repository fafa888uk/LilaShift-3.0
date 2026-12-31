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
        for line in text.components(separatedBy: .newlines) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "ip":
                if W5IPAddress(parts[1]) != nil { ip = parts[1] }
            case "loc":
                if !parts[1].isEmpty { country = parts[1] }
            default:
                break
            }
        }
        return (ip, country)
    }

    /// Fetches one trace lane. The session is injected so tests
    /// can substitute a stub; production uses `.shared`.
    static func traceLane(
        host: String, session: URLSession = .shared
    ) async -> W7TraceLaneResult {
        guard let url = URL(string: "https://\(host)/cdn-cgi/trace") else {
            return W7TraceLaneResult(host: host, ip: nil, country: nil, error: "Invalid trace URL")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = requestTimeout
        do {
            let (data, _) = try await session.data(for: request)
            let parsed = parseTrace(String(decoding: data, as: UTF8.self))
            return W7TraceLaneResult(host: host, ip: parsed.ip, country: parsed.country, error: nil)
        } catch {
            return W7TraceLaneResult(host: host, ip: nil, country: nil, error: error.localizedDescription)
        }
    }

    /// Fetches both trace lanes, in order.
    static func traceLanes(session: URLSession = .shared) async -> [W7TraceLaneResult] {
        var results: [W7TraceLaneResult] = []
        for host in traceHosts {
            results.append(await traceLane(host: host, session: session))
        }
        return results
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

    /// Probes all QUIC hosts concurrently.
    static func probeAllQUIC(timeout: TimeInterval = quicTimeout) async -> [W7QUICResult] {
        await withTaskGroup(of: W7QUICResult.self) { group in
            for host in quicHosts {
                group.addTask { await probeQUIC(host: host, timeout: timeout) }
            }
            var results: [W7QUICResult] = []
            for await result in group { results.append(result) }
            return results.sorted { left, right in left.host < right.host }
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
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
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
        guard let trust = delegate.trust else {
            return W7TLSResult(
                host: host, statusCode: statusCode, trusted: nil, certificates: [],
                possibleMitM: false, error: requestError, elapsed: elapsed)
        }
        var trustError: CFError?
        let trusted = SecTrustEvaluateWithError(trust, &trustError)
        let count = SecTrustGetCertificateCount(trust)
        var subjects: [String] = []
        for index in 0..<count {
            if let certificate = SecTrustGetCertificateAtIndex(trust, index),
               let summary = SecCertificateCopySubjectSummary(certificate) as String? {
                subjects.append(summary)
            }
        }
        let certificates = subjects.enumerated().map { index, subject in
            W7TLSCertificate(subject: subject, issuer: subjects[safe: index + 1])
        }
        let flagged = !trusted || possibleMitM(subjects: subjects)
        return W7TLSResult(
            host: host, statusCode: statusCode, trusted: trusted,
            certificates: certificates, possibleMitM: flagged,
            error: requestError, elapsed: elapsed)
    }

    /// Probes all TLS endpoints, in order (one session per host,
    /// so each chain is captured separately).
    static func probeAllTLS() async -> [W7TLSResult] {
        var results: [W7TLSResult] = []
        for host in tlsHosts {
            results.append(await probeTLS(host: host))
        }
        return results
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
            connection.stateUpdateHandler = { state in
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
        let elapsed: TimeInterval? = status == .cancelled ? nil : w7Seconds(of: ContinuousClock.now - startedAt)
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
private final class W7TLSDelegate: NSObject, URLSessionDelegate {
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
