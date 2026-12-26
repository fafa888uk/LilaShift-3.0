// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Network
import NetworkHubCore
import os

/// A request accepts redirects only within the original HTTPS origin.
private final class HubRequestDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    struct Timing: Sendable {
        var dns: Double?
        var tcp: Double?
        var tls: Double?
        var requestBody: Double?
        var responseBody: Double?
        var uploadedBytes: Int64 = 0
    }

    private let lock = NSLock()
    private let allowsRedirect: Bool
    private var timing = Timing()
    private let metricStream = AsyncStream<Timing>.makeStream(bufferingPolicy: .bufferingNewest(1))

    init(allowsRedirect: Bool = true) { self.allowsRedirect = allowsRedirect }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard allowsRedirect, let original = task.originalRequest?.url, let next = request.url,
              let checked = try? HubSubscriptionParser.subscriptionURL(next.absoluteString),
              original.host?.lowercased() == checked.host?.lowercased(),
              (original.port ?? 443) == (checked.port ?? 443) else {
            completionHandler(nil)
            return
        }
        var redirected = request
        redirected.setValue(nil, forHTTPHeaderField: "If-None-Match")
        redirected.setValue(nil, forHTTPHeaderField: "If-Modified-Since")
        completionHandler(redirected)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let metric = metrics.transactionMetrics.last, metric.resourceFetchType == .networkLoad else { return }
        let measured = Timing(
            dns: Self.elapsed(metric.domainLookupStartDate, metric.domainLookupEndDate),
            tcp: metric.networkProtocolName?.hasPrefix("h3") == true ? nil : Self.elapsed(metric.connectStartDate, metric.secureConnectionStartDate ?? metric.connectEndDate),
            tls: Self.elapsed(metric.secureConnectionStartDate, metric.secureConnectionEndDate),
            requestBody: Self.elapsed(metric.requestStartDate, metric.requestEndDate),
            responseBody: Self.elapsed(metric.responseStartDate, metric.responseEndDate),
            uploadedBytes: metric.countOfRequestBodyBytesSent
        )
        lock.withLock { timing = measured }
        metricStream.continuation.yield(measured)
        metricStream.continuation.finish()
    }

    func completedTiming() async -> Timing {
        await withTaskGroup(of: Timing.self) { group in
            group.addTask {
                for await value in self.metricStream.stream { return value }
                return self.snapshot()
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(1))
                return self.snapshot()
            }
            let result = await group.next() ?? snapshot()
            group.cancelAll()
            return result
        }
    }

    func snapshot() -> Timing { lock.withLock { timing } }

    private static func elapsed(_ start: Date?, _ end: Date?) -> Double? {
        guard let start, let end else { return nil }
        let value = end.timeIntervalSince(start) * 1000
        return value >= 0 ? value : nil
    }
}

struct HubHTTPResult: Sendable {
    var code: Int?
    var milliseconds: Double?
    var dns: Double?
    var tcp: Double?
    var tls: Double?
    var failure: HubProbeFailure?
    var date = Date()
}

struct HubPublicIP: Sendable {
    let address: String
    let region: String?
    let asn: String?
    let network: String?
}

enum NetworkHubRequests {
    typealias SubscriptionResponse = HubSubscriptionResponse
    static let defaultUserAgent = LilaResources.marketingVersion.map { "LilaShift-NetworkHub/" + $0 }
        ?? "LilaShift-NetworkHub"

    static func subscription(
        _ url: URL, userAgent: String?, validators: HubHTTPValidators? = nil
    ) async throws -> SubscriptionResponse {
        let trace = CorePerformanceTrace.signposter
        let interval = trace.beginInterval("LoadSubscription", id: trace.makeSignpostID())
        defer { trace.endInterval("LoadSubscription", interval) }
        let url = try HubSubscriptionParser.subscriptionURL(url.absoluteString)
        let session = session(delegate: HubRequestDelegate())
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue(userAgent ?? defaultUserAgent, forHTTPHeaderField: "User-Agent")
        let validated = validators?.validated
        request.setValue(validated?.etag, forHTTPHeaderField: "If-None-Match")
        request.setValue(validated?.lastModified, forHTTPHeaderField: "If-Modified-Since")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw HubError.httpFailure }
        let quota = http.value(forHTTPHeaderField: "Subscription-Userinfo").map { HubQuota(header: $0) }
        // Validators survive a redirect to the same endpoint
        // (the delegate only allows same-host/same-port hops):
        // the pre-60000009 exact-URL comparison meant any
        // subscription reached through one redirect never
        // stored its ETag/Last-Modified and never got a 304,
        // re-downloading the full body on every refresh.
        let sameEndpoint = response.url.map { final in
            final.scheme?.lowercased() == url.scheme?.lowercased()
                && final.host?.lowercased() == url.host?.lowercased()
                && final.port == url.port
        } ?? false
        let received = sameEndpoint ? HubHTTPValidators(
            etag: http.value(forHTTPHeaderField: "ETag"),
            lastModified: http.value(forHTTPHeaderField: "Last-Modified")
        ) : nil
        if http.statusCode == 304, sameEndpoint, let validated {
            return SubscriptionResponse(parsed: nil, quota: quota, validators: received ?? validated)
        }
        guard (200...299).contains(http.statusCode) else { throw HubError.httpFailure }
        let data = try await collect(bytes, response: response, limit: HubSubscriptionParser.byteLimit)
        // Panels that skip the Subscription-Userinfo header sometimes
        // answer with a JSON usage document instead; only fall back
        // when the header carried nothing, and only when the body
        // really contains a total or an expiry (HubQuota(jsonData:)
        // rejects ordinary node-list JSON), so no number is invented.
        let resolvedQuota = quota?.hasAnyData == true ? quota : (quota ?? HubQuota(jsonData: data))
        return SubscriptionResponse(parsed: try HubSubscriptionParser.parse(data), quota: resolvedQuota, validators: received)
    }

    static func ruleFeeds(_ sourceText: String) async throws -> [HubTunnelRuleFeed] {
        let sources = try HubTunnelRuleFeed.sources(sourceText)
        guard !sources.isEmpty else { return [] }
        let session = session(delegate: HubRequestDelegate())
        defer { session.invalidateAndCancel() }
        var feeds: [HubTunnelRuleFeed] = []
        for source in sources {
            let (bytes, response) = try await session.bytes(from: source.url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw HubError.httpFailure
            }
            let data = try await collect(bytes, response: response, limit: HubTunnelRuleFeed.byteLimit)
            let name = source.name
            let feed = try await Task.detached(priority: .userInitiated) {
                try HubTunnelRuleFeed(name: name, payload: data)
            }.value
            try Task.checkCancellation()
            feeds.append(feed)
        }
        return feeds
    }

    static func check(_ url: URL) async throws -> HubHTTPResult {
        let delegate = HubRequestDelegate()
        let session = session(delegate: delegate)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        let start = ContinuousClock.now
        do {
            let (_, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw HubError.httpFailure }
            let time = delegate.snapshot()
            return HubHTTPResult(code: response.statusCode, milliseconds: milliseconds(since: start),
                                 dns: time.dns, tcp: time.tcp, tls: time.tls, failure: nil)
        } catch {
            try Task.checkCancellation()
            let time = delegate.snapshot()
            let failure: HubProbeFailure = switch (error as? URLError)?.code {
            case .timedOut: .timeout
            case .cannotFindHost, .dnsLookupFailed: .dns
            case .cannotConnectToHost, .notConnectedToInternet, .networkConnectionLost: .unreachable
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid: .tls
            default: .other
            }
            return HubHTTPResult(code: nil, milliseconds: nil, dns: time.dns, tcp: time.tcp,
                                 tls: time.tls, failure: failure)
        }
    }

    static func publicIP(_ url: URL, version: Int) async throws -> HubPublicIP {
        let session = session(delegate: HubRequestDelegate())
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw HubError.httpFailure }
        let data = try await collect(bytes, response: response, limit: 16_384)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ip = json["ip"] as? String,
              (version == 4 ? IPv4Address(ip) != nil : IPv6Address(ip) != nil) else { throw HubError.invalidFormat }
        let organization = json["org"] as? String
        let inferredASN = organization?.split(separator: " ", maxSplits: 1).first.map(String.init)
        let asn = (json["asn"] as? String) ?? inferredASN.flatMap { value in
            value.hasPrefix("AS") && UInt32(value.dropFirst(2)) != nil ? value : nil
        }
        return HubPublicIP(address: ip, region: (json["country_code"] ?? json["country"]) as? String,
                           asn: asn, network: organization)
    }

    static func torExitStatus(_ address: String) async throws -> Bool {
        guard let ip = IPv4Address(address),
              let url = URL(string: "https://check.torproject.org/torbulkexitlist") else { throw HubError.unavailable }
        let session = session(delegate: HubRequestDelegate(allowsRedirect: false))
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw HubError.httpFailure }
        let data = try await collect(bytes, response: response, limit: 262_144)
        return try torExitStatus(ip, list: data)
    }

    static func torExitStatus(_ address: IPv4Address, list: Data) throws -> Bool {
        guard let text = String(data: list, encoding: .utf8) else { throw HubError.invalidFormat }
        var valid = false
        var matches = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if IPv6Address(line) != nil { continue }
            guard let entry = IPv4Address(line) else { throw HubError.invalidFormat }
            valid = true
            if entry == address { matches = true }
        }
        guard valid else { throw HubError.invalidFormat }
        return matches
    }

    struct Bandwidth: Sendable {
        let bytes: Int
        let milliseconds: Double

        var megabitsPerSecond: Double { Double(bytes) * 8 / milliseconds / 1000 }
    }

    static let bandwidthBytes = 1_000_000

    static func bandwidth(upload: Bool) async throws -> Bandwidth {
        let endpoint = upload ? "__up" : "__down?bytes=" + String(bandwidthBytes)
        guard let url = URL(string: "https://speed.cloudflare.com/" + endpoint) else { throw HubError.unavailable }
        let delegate = HubRequestDelegate(allowsRedirect: false)
        let session = session(delegate: delegate)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if upload {
            request.httpMethod = "POST"
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(repeating: 0, count: bandwidthBytes)
        }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url, (200...299).contains(http.statusCode) else {
            throw HubError.httpFailure
        }
        let received = try await collect(bytes, response: response, limit: upload ? 16_384 : bandwidthBytes)
        let timing = await delegate.completedTiming()
        try Task.checkCancellation()
        let elapsed = upload ? timing.requestBody : timing.responseBody
        let count = upload ? timing.uploadedBytes : Int64(received.count)
        guard count == Int64(bandwidthBytes), let elapsed, elapsed > 0, elapsed.isFinite else {
            throw HubError.unavailable
        }
        return Bandwidth(bytes: bandwidthBytes, milliseconds: elapsed)
    }

    static func dnsOverHTTPS(
        _ endpoint: URL, question: HubDNSQuestion
    ) async throws -> (reply: HubDNSReply, milliseconds: Double) {
        let endpoint = try HubSubscriptionParser.subscriptionURL(endpoint.absoluteString)
        let session = session(delegate: HubRequestDelegate())
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/dns-message", forHTTPHeaderField: "Content-Type")
        request.setValue("application/dns-message", forHTTPHeaderField: "Accept")
        request.httpBody = question.wire
        let start = ContinuousClock.now
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.mimeType?.lowercased() == "application/dns-message" else { throw HubError.httpFailure }
        let data = try await collect(bytes, response: response, limit: 65_535)
        return (try question.response(data), milliseconds(since: start))
    }

    private static func session(delegate: HubRequestDelegate) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 24
        return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    private static func collect(_ bytes: URLSession.AsyncBytes, response: URLResponse, limit: Int) async throws -> Data {
        guard response.expectedContentLength <= limit else { throw HubError.tooLarge }
        var data = Data()
        data.reserveCapacity(Int(max(0, response.expectedContentLength)))
        for try await byte in bytes {
            guard data.count < limit else { throw HubError.tooLarge }
            data.append(byte)
        }
        return data
    }

    static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let duration = start.duration(to: .now).components
        return Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1e15
    }
}

enum HubTCPProbe {
    // State handlers only map the result and resume a continuation.
    // Share one queue instead of allocating one for each measured node.
    private static let callbackQueue = DispatchQueue(label: "LilaShift.NetworkHub.TCP")

    static func run(host: String, port: UInt16) async throws -> HubProbeSample {
        guard let port = NWEndpoint.Port(rawValue: port) else { throw HubError.invalidNode }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        let start = ContinuousClock.now
        return try await withThrowingTaskGroup(of: HubProbeSample.self) { group in
            group.addTask {
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { continuation in
                        let completed = OSAllocatedUnfairLock(initialState: false)
                        connection.stateUpdateHandler = { state in
                            let result: Result<HubProbeSample, Error>
                            switch state {
                            case .ready:
                                result = .success(HubProbeSample(
                                    milliseconds: NetworkHubRequests.milliseconds(since: start), failure: nil
                                ))
                            case let .failed(error), let .waiting(error):
                                result = .success(HubProbeSample(milliseconds: nil, failure: failure(error)))
                            case .cancelled:
                                result = .failure(CancellationError())
                            default: return
                            }
                            let first = completed.withLock { delivered in
                                defer { delivered = true }
                                return !delivered
                            }
                            if first { continuation.resume(with: result) }
                        }
                        connection.start(queue: Self.callbackQueue)
                        if Task.isCancelled { connection.cancel() }
                    }
                } onCancel: { connection.cancel() }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(6))
                return HubProbeSample(milliseconds: nil, failure: .timeout)
            }
            defer {
                group.cancelAll()
                connection.cancel()
            }
            guard let sample = try await group.next() else { throw CancellationError() }
            try Task.checkCancellation()
            return sample
        }
    }

    private static func failure(_ error: NWError) -> HubProbeFailure {
        switch error {
        case .dns: .dns
        case .tls: .tls
        case .posix(.ECONNREFUSED): .refused
        case .posix(.ETIMEDOUT): .timeout
        case .posix(.ENETDOWN), .posix(.ENETUNREACH), .posix(.EHOSTUNREACH): .unreachable
        default: .other
        }
    }
}
