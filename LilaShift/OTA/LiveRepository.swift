// SPDX-License-Identifier: GPL-3.0-only
import Foundation

private final class LiveRedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

protocol LiveFetching: Sendable {
    func get(_ url: URL, limit: Int, cached: LiveTransport.Response?, wifiOnly: Bool,
             progress: @Sendable (Int) async -> Void) async throws -> LiveTransport.Response
}

struct LiveTransport: LiveFetching {
    func get(_ url: URL, limit: Int, cached: Response?, wifiOnly: Bool,
             progress: @Sendable (Int) async -> Void) async throws -> Response {
        try await Self.fetch(url, limit: limit, cached: cached, wifiOnly: wifiOnly, progress: progress)
    }

    struct Response {
        let data: Data
        let etag: String?
    }

    static func fetch(_ url: URL, limit: Int, cached: Response?, wifiOnly: Bool,
                      progress: @Sendable (Int) async -> Void) async throws -> Response {
        guard url.scheme == "https", url.host == "fafa888uk.github.io",
              (url.absoluteString.hasPrefix(OTAConfig.baseURL.absoluteString + "live/") ||
               url.absoluteString.hasPrefix(OTAConfig.baseURL.absoluteString + "resources/")),
              url.user == nil, url.password == nil, url.port == nil, url.query == nil,
              url.fragment == nil else { throw LiveFailure.invalid }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.allowsCellularAccess = !wifiOnly
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 75
        let session = URLSession(configuration: config, delegate: LiveRedirectGuard(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        for attempt in 0..<3 {
            try Task.checkCancellation()
            if attempt != 0 { try await Task.sleep(for: .seconds(attempt)) }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            if let etag = cached?.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
            do {
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse, http.url == url else { throw LiveFailure.invalid }
                if http.statusCode == 304, let cached { return cached }
                if http.statusCode == 404 { throw LiveFailure.unavailable }
                if http.statusCode >= 500 { continue }
                guard http.statusCode == 200, http.expectedContentLength <= Int64(limit),
                      (http.value(forHTTPHeaderField: "Content-Encoding") ?? "identity").lowercased() == "identity"
                else { throw LiveFailure.invalid }
                var body = Data()
                body.reserveCapacity(limit)
                await progress(0)
                for try await byte in bytes {
                    guard body.count < limit else { throw LiveFailure.invalid }
                    body.append(byte)
                    if body.count.isMultiple(of: 65536) {
                        try Task.checkCancellation()
                        await progress(body.count)
                    }
                }
                try Task.checkCancellation()
                await progress(body.count)
                return Response(data: body, etag: http.value(forHTTPHeaderField: "ETag"))
            } catch let error as URLError {
                if error.code == .cancelled { throw CancellationError() }
                if attempt == 2 { throw LiveFailure.transport }
            }
        }
        throw LiveFailure.transport
    }
}

struct LiveJournal: Codable {
    struct Event: Codable {
        let date: Date
        let sequence: Int
        let action: String
    }
    var head: LiveEnvelope?
    var current: LiveEnvelope?
    var previous: LiveEnvelope?
    var pending: LiveEnvelope?
    var etag: String?
    var history: [Event] = []
    var consumedThrough = 0
    var withdrawnThrough = 0

    /// History is always appended. The consumed watermark only
    /// moves when `consumes` is set (apply / withdraw): reset,
    /// rollback and recovery discard sequences instead of
    /// consuming them, and the repository re-derives the
    /// watermark from the surviving pointers afterwards, so a
    /// discarded sequence can be staged and applied again.
    mutating func record(_ action: String, _ sequence: Int, consumes: Bool = true) {
        if consumes { consumedThrough = max(consumedThrough, sequence) }
        history.insert(Event(date: Date(), sequence: sequence, action: action), at: 0)
        history = Array(history.prefix(24))
    }
}

struct LiveSnapshot {
    let latest: LiveManifest?
    let active: LiveManifest?
    let document: LiveDocument?
    let staged: Bool
    let canRollback: Bool
    let history: [LiveJournal.Event]
    /// Stored state (journal or head envelope) was unreadable
    /// or failed verification and was discarded during this
    /// run; the UI surfaces it instead of failing silently.
    var recoveredFromCorruption = false
}

// One writer shared by the app, all windows and BGAppRefresh. The journal is the
// only mutable pointer. No remote name, ID, URL or extension is a filesystem path.
actor LiveRepository {
    private let root: URL
    private let fm = FileManager.default
    private let keys: [OTAPublicKey]
    private let transport: any LiveFetching
    private var busy = false

    init(root: URL = URL.applicationSupportDirectory.appending(path: "LilaShiftOTA/LiveV1"),
         keys: [OTAPublicKey] = OTAConfig.signingKeys, transport: any LiveFetching = LiveTransport()) {
        self.transport = transport
        self.root = root
        self.keys = keys
    }

    enum Operation { case load, check, apply, rollback, reset }

    private func journal(_ dir: URL) throws -> LiveJournal {
        let path = dir.appending(path: "journal.json")
        guard fm.fileExists(atPath: path.path) else { return LiveJournal() }
        guard let data = try? Data(contentsOf: path), data.count <= 131072,
              let value = try? JSONDecoder().decode(LiveJournal.self, from: data)
        else { throw LiveFailure.corruptState }
        return value
    }

    /// Anti-replay watermark, re-derived after reset / rollback
    /// / recovery: the highest sequence still in effect (held
    /// as current or as the rollback target). Sequences those
    /// operations discarded stop counting as consumed, so the
    /// same release can be staged and applied again afterwards.
    /// Replay of anything older stays impossible through the
    /// other two guards: staging only ever reads the current
    /// signed head (whose sequence never moves backward and
    /// whose manifest must match at equal sequence), and
    /// withdrawn sequences stay blocked by withdrawnThrough.
    private func deriveConsumed(_ state: inout LiveJournal, _ channel: OTAChannel) {
        let held = [state.current, state.previous].compactMap {
            try? $0?.verified(channel: channel, keys: keys).sequence
        }
        state.consumedThrough = held.max() ?? 0
    }

    private func save(_ state: LiveJournal, _ dir: URL) throws {
        try JSONEncoder().encode(state).write(to: dir.appending(path: "journal.json"), options: .atomic)
    }

    private func object(_ doc: LiveManifest, _ dir: URL) -> URL {
        dir.appending(path: doc.sha256 + ".json")
    }

    private func open(_ envelope: LiveEnvelope, _ target: LiveTarget, _ dir: URL,
                      after withdrawn: Int) throws -> (LiveManifest, LiveDocument) {
        let doc = try envelope.verified(channel: target.channel, keys: keys)
        guard doc.sequence > withdrawn, doc.action == .publish || doc.action == .rollback
        else { throw LiveFailure.stale }
        try doc.eligible(target)
        let bytes = try Data(contentsOf: object(doc, dir), options: .mappedIfSafe)
        return (doc, try LiveDocument.checked(bytes, manifest: doc))
    }

    private func prune(_ state: LiveJournal, _ dir: URL, _ channel: OTAChannel) {
        let keep = [state.current, state.previous, state.pending].compactMap {
            try? $0?.verified(channel: channel, keys: keys).sha256
        }
        for path in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
            let key = path.deletingPathExtension().lastPathComponent
            if path.pathExtension == "json", LiveContract.hex(key), !keep.contains(key) {
                try? fm.removeItem(at: path)
            }
        }
    }

    func run(_ operation: Operation, target: LiveTarget, revoked: Set<String>,
             progress: @Sendable (Int,Int) async -> Void) async throws -> LiveSnapshot {
        guard !busy else { throw LiveFailure.unavailable }
        busy = true
        defer { busy = false }
        let dir = root.appending(path: target.channel.rawValue, directoryHint: .isDirectory)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if revoked.contains(OTAConfig.currentKeyID) {
            try Data().write(to: root.appending(path: "revoked-"+OTAConfig.currentKeyID), options: .atomic)
        }
        guard !fm.fileExists(atPath: root.appending(path: "revoked-"+OTAConfig.currentKeyID).path)
        else { throw LiveFailure.signature }
        // Corrupt-state self-healing: an unreadable journal or a
        // stored head that no longer verifies must not kill every
        // operation (load and reset included). The damaged state
        // is discarded — the journal is quarantined for evidence —
        // and the run continues from built-in resources; the
        // snapshot reports the recovery so the UI can say so.
        var recovered = false
        var state: LiveJournal
        do {
            state = try journal(dir)
        } catch LiveFailure.corruptState {
            let damaged = dir.appending(path: "journal.json")
            let quarantine = dir.appending(path: "journal-corrupt.json")
            try? fm.removeItem(at: quarantine)
            try? fm.moveItem(at: damaged, to: quarantine)
            state = LiveJournal()
            recovered = true
        }
        let channel = target.channel
        var oldHead: LiveManifest?
        do {
            oldHead = try state.head?.verified(channel: channel, keys: keys)
        } catch {
            state.head = nil
            state.etag = nil
            oldHead = nil
            recovered = true
        }
        var latest = oldHead
        if operation == .check || operation == .apply {
            let base = OTAConfig.baseURL.appending(path: "live", directoryHint: .isDirectory)
            let cached = try state.head.map {
                LiveTransport.Response(data: try JSONEncoder().encode($0), etag: state.etag)
            }
            let reply = try await transport.get(base.appending(path: channel.rawValue+".json"),
                limit: 16384, cached: cached, wifiOnly: target.wifiOnly) { _ in }
            try Task.checkCancellation()
            let envelope = try LiveContract.decode(LiveEnvelope.self, reply.data)
            let doc = try envelope.verified(channel: channel, keys: keys)
            let watermark = oldHead?.sequence ?? 0
            guard doc.sequence > watermark ||
                    (doc.sequence == watermark && state.head?.manifest == envelope.manifest)
            else { throw LiveFailure.stale }
            let changed = doc.sequence > watermark
            if changed {
                state.pending = nil
                state.head = envelope
                state.etag = reply.etag
                if doc.action == .withdraw {
                    state.current = nil
                    state.previous = nil
                    state.withdrawnThrough = doc.sequence
                    state.record("withdraw", doc.sequence)
                }
                try save(state, dir)
                prune(state, dir, channel)
            }
            latest = doc
            if doc.action == .publish || doc.action == .rollback {
                try doc.eligible(target)
                let consumed = doc.sequence <= state.consumedThrough
                if operation == .apply {
                    // Refresh the signed head at confirmation. Never substitute a newer release.
                    guard !changed, !consumed, let pending = state.pending,
                          pending.manifest == envelope.manifest else { throw LiveFailure.stale }
                    _ = try open(pending, target, dir, after: state.withdrawnThrough)
                    try Task.checkCancellation()
                    state.previous = state.current
                    state.current = pending
                    state.pending = nil
                    state.record("apply", doc.sequence)
                } else if !consumed {
                    if (try? open(envelope, target, dir, after: state.withdrawnThrough)) == nil {
                        let url = base.appending(path: "objects/"+doc.sha256+".json")
                        let data = try await transport.get(url, limit: doc.bytes, cached: nil,
                            wifiOnly: target.wifiOnly) { count in await progress(count, doc.bytes) }
                        _ = try LiveDocument.checked(data.data, manifest: doc)
                        try Task.checkCancellation()
                        try data.data.write(to: object(doc, dir), options: .atomic)
                        _ = try open(envelope, target, dir, after: state.withdrawnThrough)
                    }
                    state.pending = envelope
                }
            }
        } else if operation == .reset {
            state.current = nil
            state.previous = nil
            state.pending = nil
            state.record("reset", latest?.sequence ?? 0, consumes: false)
            deriveConsumed(&state, channel)
        } else if operation == .rollback {
            guard let previous = state.previous else { throw LiveFailure.unavailable }
            _ = try open(previous, target, dir, after: state.withdrawnThrough)
            state.current = previous
            state.previous = nil
            state.pending = nil
            state.record("rollback", latest?.sequence ?? 0, consumes: false)
            deriveConsumed(&state, channel)
        }
        try Task.checkCancellation()
        if operation != .load { try save(state, dir) } // Commit new pointers together.
        // Post-commit readback and cold-start recovery. Interrupted stages are unreferenced.
        state = try journal(dir)
        var active: (LiveManifest, LiveDocument)?
        if let current = state.current {
            do { active = try open(current, target, dir, after: state.withdrawnThrough) }
            catch {
                try Task.checkCancellation()
                if let previous = state.previous {
                    active = try? open(previous, target, dir, after: state.withdrawnThrough)
                }
                try Task.checkCancellation()
                state.current = active == nil ? nil : state.previous
                state.previous = nil
                state.record("recovery", latest?.sequence ?? 0, consumes: false)
                deriveConsumed(&state, channel)
                try save(state, dir)
            }
        }
        if let staged = state.pending, (try? open(staged, target, dir, after: state.withdrawnThrough)) == nil {
            try Task.checkCancellation()
            state.pending = nil
            try save(state, dir)
        }
        prune(state, dir, channel)
        return LiveSnapshot(latest: latest, active: active?.0, document: active?.1,
                            staged: state.pending != nil, canRollback: state.previous != nil,
                            history: state.history, recoveredFromCorruption: recovered)
    }
}
