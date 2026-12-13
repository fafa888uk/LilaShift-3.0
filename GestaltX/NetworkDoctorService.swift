// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network
import Security

/// Only checks the selected public service's HTTPS endpoint.
enum DoctorService: String, CaseIterable, Identifiable, Sendable {
    case project = "fafa888.uk"
    case github = "api.github.com"
    case apple = "www.apple.com"
    var id: String { rawValue }
}

private final class DoctorConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "uk.fafa.lilashift.https-check")
    private var pending: CheckedContinuation<ProbeOutcome, Never>?
    private var cancelled = false

    init(address: String, name: String?, encrypted: Bool) {
        let parameters: NWParameters
        if encrypted {
            let options = NWProtocolTLS.Options()
            if let name {
                sec_protocol_options_set_tls_server_name(options.securityProtocolOptions, name)
            }
            // Both handshakes keep the platform trust evaluation.
            parameters = NWParameters(tls: options, tcp: NWProtocolTCP.Options())
        } else {
            parameters = .tcp
        }
        connection = NWConnection(host: NWEndpoint.Host(address), port: .https, using: parameters)
    }

    private func finish(_ result: ProbeOutcome) {
        guard let pending else { return }
        self.pending = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
        pending.resume(returning: result)
    }

    func check() async -> ProbeOutcome {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async { [self] in
                    guard !cancelled else { continuation.resume(returning: .notRun); return }
                    pending = continuation
                    let start = ProcessInfo.processInfo.systemUptime
                    connection.stateUpdateHandler = { [weak self] state in
                        switch state {
                        case .ready:
                            self?.finish(.ok(milliseconds: 1000 * (ProcessInfo.processInfo.systemUptime - start)))
                        case .failed(let error), .waiting(let error):
                            self?.finish(.failed(reason: error.localizedDescription))
                        case .cancelled: self?.finish(.notRun)
                        default: break
                        }
                    }
                    connection.start(queue: queue)
                    queue.asyncAfter(deadline: .now() + 6) { [weak self] in
                        self?.finish(.failed(reason: URLError(.timedOut).localizedDescription))
                    }
                }
            }
        } onCancel: {
            self.queue.async { [self] in cancelled = true; finish(.notRun) }
        }
    }
}

struct DoctorReport: Sendable {
    var evidence = DoctorEvidence()
    var reference: [String] = []
    var status: Int?
    var verdict: DoctorVerdict { NetworkDoctor.diagnose(evidence) }
    var rows: [(String, ProbeOutcome)] {
        [("DNS", evidence.dns), ("DoH", evidence.dnsOverHTTPS), ("ICMP", evidence.icmp),
         ("TCP 443", evidence.tcp443), ("TLS · SNI", evidence.tlsSNI),
         ("TLS · IP", evidence.tlsNoSNI), ("HTTP" + (status.map { " \($0)" } ?? ""), evidence.http)]
    }
}

enum DoctorRunner {
    private struct AnswerSet: Decodable {
        struct Record: Decodable { let data: String }
        let Status: Int
        let Answer: [Record]?
    }
    private static func elapsed(_ start: TimeInterval) -> ProbeOutcome {
        .ok(milliseconds: (ProcessInfo.processInfo.systemUptime - start) * 1000)
    }
    static func run(_ service: DoctorService) async throws -> DoctorReport {
        let host = service.rawValue
        var report = DoctorReport()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 9
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let start = ProcessInfo.processInfo.systemUptime
        var addresses: [W5IPAddress] = []
        do {
            addresses = try await Task.detached(priority: .utility) {
                try W5TargetResolver.resolve(host: host)
            }.value
            guard !addresses.isEmpty else { throw URLError(.cannotFindHost) }
            report.evidence.resolvedIPs = addresses.map(\.description)
            report.evidence.dns = elapsed(start)
        } catch { report.evidence.dns = .failed(reason: error.localizedDescription) }
        try Task.checkCancellation()
        let referenceStart = ProcessInfo.processInfo.systemUptime
        do {
            let type = addresses.first?.family == .v6 ? "AAAA" : "A"
            guard let url = URL(string: "https://cloudflare-dns.com/dns-query?name=\(host)&type=\(type)") else {
                throw URLError(.badURL)
            }
            var request = URLRequest(url: url)
            request.setValue("application/dns-json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 65536 else {
                throw URLError(.badServerResponse)
            }
            let result = try JSONDecoder().decode(AnswerSet.self, from: data)
            report.reference = result.Answer?.compactMap { W5IPAddress($0.data)?.description } ?? []
            guard result.Status == 0, !report.reference.isEmpty else { throw URLError(.cannotFindHost) }
            report.evidence.dnsOverHTTPS = elapsed(referenceStart)
            // CDN address differences alone cannot establish DNS interference.
        } catch { report.evidence.dnsOverHTTPS = .failed(reason: error.localizedDescription) }
        guard let address = addresses.first else { return report }
        let target = W5ResolvedTarget(host: host, address: address)
        try Task.checkCancellation()
        do {
            let options = W5PingOptions(count: 1, interval: 1, timeout: 2, payloadSize: 32)
            for try await sample in W5Pinger().ping(target, options: options) {
                switch sample.outcome {
                case .reply(let time, _, _, _): report.evidence.icmp = .ok(milliseconds: time * 1000)
                case .timeout: report.evidence.icmp = .failed(reason: URLError(.timedOut).localizedDescription)
                case .unreachable(let code, _): report.evidence.icmp = .failed(reason: "ICMP \(code)")
                case .error: report.evidence.icmp = .notRun
                }
            }
        } catch { report.evidence.icmp = .notRun }
        try Task.checkCancellation()
        let ip = address.description
        report.evidence.tcp443 = await DoctorConnection(address: ip, name: nil, encrypted: false).check()
        if report.evidence.tcp443.succeeded {
            report.evidence.tlsSNI = await DoctorConnection(address: ip, name: host, encrypted: true).check()
            if case .failed = report.evidence.tlsSNI {
                report.evidence.tlsNoSNI = await DoctorConnection(address: ip, name: nil, encrypted: true).check()
            }
        }
        try Task.checkCancellation()
        let httpStart = ProcessInfo.processInfo.systemUptime
        do {
            guard let url = URL(string: "https://" + host + "/") else { throw URLError(.badURL) }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            request.httpMethod = "HEAD"
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.url?.scheme == "https",
                  http.url?.host == host else { throw URLError(.redirectToNonExistentLocation) }
            report.status = http.statusCode
            report.evidence.http = (200...399).contains(http.statusCode) ? elapsed(httpStart) :
                .failed(reason: "HTTP \(http.statusCode)")
        } catch { report.evidence.http = .failed(reason: error.localizedDescription) }
        try Task.checkCancellation()
        return report
    }
}
