// SPDX-License-Identifier: GPL-3.0-only
// App source store centre: subscriptions, catalog fetching,
// one-tap download -> verify -> sign -> install, and the
// expiry auto-update loop wired into SigningCenter renewal
// and SideloadCenter update tracking. Original implementation;
// see AppSourceCore.swift for the licence note.
import Combine
import Foundation

enum AppSourceIssue: LocalizedError {
    case invalidURL, duplicate, unsafe, large, mismatch, encrypted
    case noDownload, busy, network, invalidSource, renameNeeded
    case parseTimeout, badDigest, selfUpdate
    /// The server answered with a non-200 status; the code is
    /// part of the message (a 403 from a source-side WAF must be
    /// distinguishable from a 404 or a 500).
    case httpStatus(Int)
    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return LilaCopy.localized("源地址无效：需要完整的 https:// 地址。",
                                      "Invalid source address: a full https:// URL is required.")
        case .duplicate:
            return LilaCopy.localized("这个源已经添加过了。", "This source is already added.")
        case .unsafe:
            return LilaCopy.localized("链接不安全（非 HTTPS 或带凭据），已拒绝。",
                                      "Unsafe link (not HTTPS or carrying credentials); refused.")
        case .large:
            return LilaCopy.localized("文件过大，已停止下载。", "The file is too large; download stopped.")
        case .mismatch:
            return LilaCopy.localized("下载的 IPA 与源里标注的应用或版本不一致，未安装。",
                                      "The downloaded IPA does not match the app or version in the source; not installed.")
        case .encrypted:
            return LilaCopy.localized("这个 IPA 带 FairPlay 加密，无法重签名安装。",
                                      "This IPA is FairPlay-encrypted and cannot be re-signed.")
        case .noDownload:
            return LilaCopy.localized("源里这个版本没有可用的 HTTPS 下载链接。",
                                      "This version has no usable HTTPS download link in the source.")
        case .busy:
            return LilaCopy.localized("已有签名或安装任务在进行，请等它完成。",
                                      "A signing or install task is already running; wait for it to finish.")
        case .network:
            return LilaCopy.localized("网络请求失败，请检查连接后重试。",
                                      "The network request failed; check the connection and retry.")
        case .invalidSource:
            return LilaCopy.localized("未读到应用目录。请确认链接指向包含 apps 列表的 JSON 文件，而不是网页。",
                                      "Expected a JSON catalog with an apps list, not a webpage.")
        case .badDigest:
            return LilaCopy.localized("文件的 SHA-256 与源声明不一致，已停止导入。", "File SHA-256 differs from the catalog. Import stopped.")
        case .selfUpdate:
            return LilaCopy.localized("紫序自身请通过软件更新或续签中心处理。", "Use Software Update or Renewal for LilaShift itself.")
        case .parseTimeout:
            return LilaCopy.localized("源文件解析超时：源内容过大或格式异常，已停止读取，请稍后重试或联系源作者。",
                                      "Timed out parsing the source: it is too large or malformed. Reading stopped; retry later or contact the source author.")
        case .httpStatus(let status):
            return LilaCopy.localized("源服务器返回 HTTP \(status)，没有给出源文件（可能是源方限流、拦截或临时故障），请稍后重试或联系源作者。",
                                      "The source server answered HTTP \(status) instead of the source file (possibly rate limiting, blocking, or a temporary fault). Retry later or contact the source author.")
        case .renameNeeded:
            return LilaCopy.localized("当前证书不能按原包名签名，需要确认改包名后才能安装。",
                                      "The saved certificate cannot sign the original bundle ID; confirm a rename to install.")
        }
    }

    static func message(for error: Error) -> String {
        switch error {
        case let issue as AppSourceIssue: return issue.errorDescription ?? ""
        case is CancellationError:
            return LilaCopy.localized("已取消。", "Cancelled.")
        case let urlError as URLError:
            return describe(urlError)
        case is DecodingError:
            return AppSourceIssue.invalidSource.errorDescription ?? ""
        default:
            return LilaCopy.localized("操作失败：\(error.localizedDescription)",
                                      "Failed: \(error.localizedDescription)")
        }
    }

    /// A transport failure must name its stage and carry the
    /// underlying URLError code. The old mapping collapsed every
    /// URLError into one generic "network request failed" line,
    /// which made a slow-source stall (URLError -1001), a DNS
    /// failure (-1003) and a TLS failure (-1200) indistinguishable
    /// on device — the 91Sign report (server verified fine from a
    /// datacenter, device on healthy 5G) was undebuggable because
    /// the code was thrown away here.
    static func describe(_ error: URLError) -> String {
        transportMessage(error, isPackage: false)
    }

    static func packageMessage(for error: Error) -> String {
        if let error = error as? URLError { return transportMessage(error, isPackage: true) }
        if let issue = error as? AppSourceIssue, case .httpStatus(let code) = issue {
            return LilaCopy.localized("IPA 下载失败：HTTP \(code)。请检查该版本的下载链接。", "IPA download failed (HTTP \(code)). Check the link for this version.")
        }
        return message(for: error)
    }

    private static func transportMessage(_ error: URLError, isPackage: Bool) -> String {
        if error.code == .cancelled {
            return LilaCopy.localized("已取消。", "Cancelled.")
        }
        let stage: String
        switch error.code {
        case .timedOut:
            stage = LilaCopy.localized("请求未在时限内完成（不代表地址已失效）",
                                       "request timed out; the address may still be valid")
        case .cannotFindHost, .dnsLookupFailed:
            stage = LilaCopy.localized("域名解析失败", "DNS lookup failed")
        case .cannotConnectToHost:
            stage = LilaCopy.localized("无法连接服务器", "could not connect to the server")
        case .networkConnectionLost:
            stage = LilaCopy.localized("连接中途断开", "the connection dropped mid-transfer")
        case .notConnectedToInternet:
            stage = LilaCopy.localized("设备当前无网络连接", "the device has no internet connection")
        case .secureConnectionFailed, .serverCertificateUntrusted,
             .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
             .serverCertificateNotYetValid, .clientCertificateRejected,
             .clientCertificateRequired:
            stage = LilaCopy.localized("TLS 安全连接失败", "TLS secure connection failed")
        default:
            stage = LilaCopy.localized("网络请求失败", "network request failed")
        }
        if isPackage {
            return LilaCopy.localized(
                "IPA 下载失败：\(stage)（URLError \(error.code.rawValue)）。可重试或选择其他版本。",
                "IPA download failed: \(stage) (URLError \(error.code.rawValue)). Retry or choose another version.")
        }
        return LilaCopy.localized(
            "读取源失败：\(stage)（URLError \(error.code.rawValue)）。请检查网络后重试。",
            "Source failed: \(stage) (URLError \(error.code.rawValue)). Check the connection and retry.")
    }
}

/// Resume-once bridge for `AppSourceReader.runWithDeadline`:
/// the work task, the deadline and caller cancellation can race
/// in any order (including finishing before the continuation is
/// installed); exactly one outcome is delivered, later ones are
/// dropped.
private final class DeadlineGate<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var workTask: Task<Void, Never>?
    private var pending: Result<T, Error>?
    private var timer: Task<Void, Never>?
    private var settled = false

    func install(_ continuation: CheckedContinuation<T, Error>, workTask: Task<Void, Never>) {
        lock.lock()
        if let pending {
            self.pending = nil
            lock.unlock()
            workTask.cancel()
            continuation.resume(with: pending)
            return
        }
        self.workTask = workTask
        self.continuation = continuation
        lock.unlock()
    }

    func installTimer(_ timer: Task<Void, Never>) {
        lock.lock()
        if settled { lock.unlock(); timer.cancel(); return }
        self.timer = timer
        lock.unlock()
    }

    func complete(with result: Result<T, Error>) {
        settle(result, cancelWorker: false)
    }

    func expire(with error: Error) {
        settle(.failure(error), cancelWorker: true)
    }

    // The worker may finish before install(). Cancellation must not consume
    // that pending result or leave the continuation suspended indefinitely.
    private func settle(_ result: Result<T, Error>, cancelWorker: Bool) {
        lock.lock()
        guard !settled else { lock.unlock(); return }
        settled = true
        let continuation = self.continuation
        self.continuation = nil
        let task = workTask
        workTask = nil
        let timer = self.timer
        self.timer = nil
        if continuation == nil { pending = result }
        lock.unlock()
        timer?.cancel()
        if cancelWorker { task?.cancel() }
        continuation?.resume(with: result)
    }
}

/// Bounded HTTPS downloads for catalogs and IPAs. Reuses the
/// sideload tracker's redirect/size guard; a source never
/// receives any local inventory or signing material.
actor AppSourceReader {
    /// One bounded download through the shared BoundedDownloader
    /// (P0-6): the transport, redirect/size guards, status check
    /// and temp-file handling live there now. This wrapper keeps
    /// the source-specific semantics: the catalog budget is
    /// passed explicitly by `fetchCatalog`, everything else uses
    /// the size-based budget, and the downloader's typed failures
    /// map onto the existing AppSourceIssue codes unchanged.
    private func download(_ url: URL, maximum: Int64,
                          requestTimeout: TimeInterval = 25,
                          resourceTimeout: TimeInterval? = nil,
                          elapsed: TimeInterval = 0) async throws -> URL {
        guard AppSourceFormat.isSafeHTTPS(url) else { throw AppSourceIssue.unsafe }
        let remaining = (resourceTimeout ?? (maximum > 10_000_000 ? 600 : 45)) - elapsed
        guard remaining >= 1 else { throw URLError(.timedOut) }
        let budget = BoundedDownloadBudget(requestTimeout: min(requestTimeout, remaining),
                                           resourceTimeout: remaining)
        do {
            return try await BoundedDownloader.shared.download(
                url, maximum: maximum, budget: budget,
                validateURL: { AppSourceFormat.isSafeHTTPS($0) })
        } catch let error as BoundedDownloadError {
            switch error {
            case .unsafeURL: throw AppSourceIssue.unsafe
            case .tooLarge: throw AppSourceIssue.large
            case .httpStatus(let http): throw AppSourceIssue.httpStatus(http.statusCode)
            }
        }
    }

    /// Parse deadline: the download is bounded (32MB cap) but
    /// parsing used to be unbounded, so a pathological source
    /// could leave the row spinning forever with no error. Parse
    /// on a task raced against a deadline; expiry surfaces as a
    /// concrete failure message in the source row instead of an
    /// endless spinner.
    static let parseDeadlineSeconds: UInt64 = 20
    /// Catalog downloads get their own, much shorter budget than
    /// IPA downloads. The old configuration reused the IPA branch
    /// (resource timeout 600 s for anything over 10 MB), so a
    /// source server that dripped bytes could hold the sources
    /// screen on "Loading source…" for up to ten minutes. Measured
    /// against the 91Sign origin (TTFB 2–7 s, ~200 KB/s, full
    /// 2.1 MB body ≈ 12 s from a datacenter, HTTP 200 for every
    /// User-Agent including this app's), 60 s total / 30 s stall is
    /// generous on 5G while still failing fast enough to surface
    /// an error with a retry.
    static let catalogRequestTimeout: TimeInterval = 30
    static let catalogResourceTimeout: TimeInterval = 60

    nonisolated static func retryURL(_ url: URL, after error: Error) -> URL? {
        let legacy = AppSourceFormat.sourceKey(url) == AppSourceFormat.officialCatalog
            && url.host?.lowercased() == "apps.altstore.io"
        let retry = legacy ? URL(string: AppSourceFormat.officialCatalog) : url
        if let error = error as? URLError {
            switch error.code {
            case .timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
                return retry
            default: return nil
            }
        }
        if let issue = error as? AppSourceIssue, case .httpStatus(let status) = issue {
            if [408, 502, 503, 504].contains(status) || (legacy && [404, 410].contains(status)) { return retry }
        }
        if legacy && error is DecodingError { return retry }
        return nil
    }

    func fetchCatalog(_ url: URL, retrying: @MainActor @Sendable () -> Void = {}) async throws -> AppSourceCatalog {
        let start = ProcessInfo.processInfo.systemUptime
        var target = url
        for attempt in 0..<2 {
            try Task.checkCancellation()
            do {
                let file = try await download(target, maximum: 32 << 20,
                    requestTimeout: Self.catalogRequestTimeout, resourceTimeout: Self.catalogResourceTimeout,
                    elapsed: ProcessInfo.processInfo.systemUptime - start)
                defer { try? FileManager.default.removeItem(at: file) }
                try Task.checkCancellation()
                let data = try Data(contentsOf: file)
                let parsed = try await Self.parseWithDeadline(data: data)
                guard AppSourceFormat.sourceKey(target) != AppSourceFormat.officialCatalog ||
                        parsed.identifier == "com.rileytestut.AltStore" else { throw AppSourceIssue.invalidSource }
                return parsed
            } catch {
                try Task.checkCancellation()
                guard attempt == 0,
                      ProcessInfo.processInfo.systemUptime - start < Self.catalogResourceTimeout - 2,
                      let next = Self.retryURL(target, after: error) else { throw error }
                await retrying()
                try await Task.sleep(for: .milliseconds(500))
                target = next
            }
        }
        throw AppSourceIssue.network
    }

    /// Races the synchronous parser against the deadline. The old
    /// task-group race could not actually preempt a CPU-bound
    /// parse: a task group may not exit its scope until every
    /// child finishes, and a synchronous parser never observes
    /// cancellation, so the "20 second deadline" only took effect
    /// after the parse completed on its own. This race resumes
    /// the caller at the deadline regardless; the abandoned parse
    /// task is cancelled and its eventual result discarded (it
    /// only walks in-memory bytes, so finishing in the background
    /// is harmless) and the sources screen always unsticks.
    private static func parseWithDeadline(data: Data) async throws -> AppSourceCatalog {
        try await runWithDeadline(seconds: parseDeadlineSeconds, timeoutIssue: .parseTimeout) {
            try AppSourceFormat.parse(data)
        }
    }

    /// Runs `work` on a detached task and resumes with its result,
    /// or throws `timeoutIssue` once `seconds` elapse — whichever
    /// comes first. Caller cancellation also resumes immediately
    /// with CancellationError. Exactly one outcome is delivered.
    static func runWithDeadline<T: Sendable>(seconds: UInt64,
                                             timeoutIssue: AppSourceIssue,
                                             _ work: @escaping @Sendable () throws -> T) async throws -> T {
        let gate = DeadlineGate<T>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
                let workTask = Task.detached(priority: .userInitiated) {
                    gate.complete(with: Result { try Task.checkCancellation(); return try work() })
                }
                gate.install(continuation, workTask: workTask)
                let timer = Task.detached {
                    do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                    gate.expire(with: timeoutIssue)
                }
                gate.installTimer(timer)
            }
        } onCancel: {
            gate.expire(with: CancellationError())
        }
    }

    /// Download one IPA and verify it really is the app and
    /// version the source advertised before it reaches signing.
    nonisolated static func verifyDigest(_ file: URL, expected: String?) throws {
        guard let expected else { return }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let actual = try BackupEngine.sha256Hex {
            try Task.checkCancellation()
            return try handle.read(upToCount: 1 << 20) ?? Data()
        }
        guard actual == expected.lowercased() else { throw AppSourceIssue.badDigest }
    }

    func fetchIPA(app: AppSourceApp, version: AppSourceVersion) async throws -> URL {
        guard let url = version.downloadURL, version.isInstallable else {
            throw AppSourceIssue.noDownload
        }
        let file = try await download(url, maximum: 1 << 30)
        do {
            let worker = Task.detached(priority: .userInitiated) {
                try Self.verifyDigest(file, expected: version.sha256)
                try Task.checkCancellation()
                return try DVTIPAPackageInspector.inspect(file)
            }
            let info = try await withTaskCancellationHandler(operation: { try await worker.value },
                                                             onCancel: { worker.cancel() })
            try Task.checkCancellation()
            guard info.bundleID != OTAConfig.releaseBundleIdentifier else { throw AppSourceIssue.selfUpdate }
            // ESign entries have no source-side bundle ID; the
            // IPA's own ID is authoritative there.
            guard app.hasSyntheticBundleID
                    || info.bundleID == app.bundleIdentifier else {
                throw AppSourceIssue.mismatch
            }
            if info.isFairPlayEncrypted { throw AppSourceIssue.encrypted }
            if let actual = info.version,
               VersionCompare.isValidVersion(actual),
               VersionCompare.isValidVersion(version.version),
               VersionCompare.compare(actual, version.version) != 0 {
                throw AppSourceIssue.mismatch
            }
            return file
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    func discard(_ url: URL) { try? FileManager.default.removeItem(at: url) }
}

@MainActor
final class AppSourceCenter: ObservableObject {
    static let shared = AppSourceCenter()

    private static let subscriptionsKey = "aurora.appSource.subscriptions.v1"
    private static let subscriptionsBackupKey = "aurora.appSource.subscriptions.corruptBackup.v1"
    private static let linksKey = "aurora.appSource.links.v1"
    private static let autoUpdateKey = "aurora.appSource.autoUpdate.v1"

    private let reader = AppSourceReader()
    private let defaults: UserDefaults

    @Published private(set) var subscriptions: [AppSourceSubscription] = []
    /// Stored subscription data existed but failed to decode;
    /// the raw bytes were backed up and defaults reseeded.
    /// The page shows this instead of opening silently empty.
    @Published private(set) var subscriptionsLoadFailed = false
    /// Set when default-source seeding wrote fewer sources
    /// than expected (a built-in URL stopped validating).
    @Published private(set) var seedingNote: String?
    @Published private(set) var catalogs: [String: AppSourceCatalog] = [:]
    /// When each source's catalog was last fetched successfully,
    /// and a per-source version counter bumped on every fetch.
    /// The page renders the in-memory catalog immediately
    /// (snapshot-first, P0-4) and only refetches stale sources;
    /// the version keys the page's filter-result cache.
    @Published private(set) var catalogFetchedAt: [String: Date] = [:]
    private var catalogVersions: [String: Int] = [:]
    private var catalogGeneration = 0
    /// A catalog older than this is stale: entering the page
    /// refetches it, a fresher one is shown as-is.
    static let catalogStaleInterval: TimeInterval = 900
    /// Upper bound on simultaneous source refreshes in a
    /// refresh-all pass (P0-4): sources are independent, but an
    /// unbounded fan-out lets slow sources crowd each other out.
    static let maxConcurrentSourceRefreshes = 3

    func catalogVersion(for sourceID: String) -> Int { catalogVersions[sourceID] ?? 0 }

    func catalogIsStale(_ subscription: AppSourceSubscription, now: Date = Date()) -> Bool {
        guard let fetchedAt = catalogFetchedAt[subscription.id] else { return true }
        return now.timeIntervalSince(fetchedAt) > Self.catalogStaleInterval
    }
    @Published private(set) var sourceErrors: [String: String] = [:]
    @Published private(set) var loadingSources: Set<String> = []
    @Published private(set) var retryingSources: Set<String> = []
    private var refreshIDs: [String: UUID] = [:]
    /// In-flight catalog fetch per source, so the row can offer
    /// a cancel action while it is loading.
    private var refreshTasks: [String: Task<AppSourceCatalog, Error>] = [:]
    @Published private(set) var links: [String: AppSourceInstalledLink] = [:]
    /// Bundle ID (source-side) of the app currently downloading /
    /// signing / installing, for per-row progress.
    @Published private(set) var busyAppID: String?
    @Published private(set) var message = ""
    @Published private(set) var messageFailed = false
    @Published private(set) var autoUpdateRequested: Bool
    @Published private(set) var changingAutoUpdate = false

    func autoUpdateActive(renewalEnabled: Bool) -> Bool {
        autoUpdateRequested && renewalEnabled
    }

    private var autoUpdateEnabled: Bool {
        autoUpdateActive(renewalEnabled: SigningCenter.shared.automatic)
    }
    /// Set when an install is staged but the saved certificate
    /// can only sign a renamed identifier; the view asks the
    /// user to confirm one candidate, nothing renames silently.
    @Published var pendingRename: PendingRename?

    struct PendingRename: Identifiable {
        var app: AppSourceApp
        var sourceURL: URL
        var version: AppSourceVersion
        var pending: PendingImport
        var candidates: [String]
        var id: String { app.bundleIdentifier + "@" + version.version }
    }

    private var autoUpdateRunning = false

    /// Sources seeded on first launch so the store does not open
    /// empty. Official project sources and one team-curated list
    /// only — no cracked-app libraries. Every entry was fetched
    /// and parsed successfully when this list was last revised
    /// (2026-12-28).
    static let defaultSourceURLs: [String] = [
        AppSourceFormat.officialCatalog,
        "https://apps.sidestore.io",
        "https://community-apps.sidestore.io/sidecommunity.json",
        "https://alt.getutm.app",
        "https://provenance-emu.com/apps.json",
        "https://altstore.oatmealdome.me",
        // Line I1 / T-19: community app-gallery catalog source
        // (AltGallery all-apps directory, fetched and parsed with
        // the same AltStore-format pipeline as the entries above).
        "https://raw.githubusercontent.com/bebound/AltGallery/refs/heads/master/all-apps.json",
    ]

    /// Seeds the built-in defaults, reporting how many of the
    /// expected URLs validated, so a default source that stops
    /// validating is counted and surfaced instead of being
    /// dropped by a bare compactMap.
    private static func seedDefaultSources()
        -> (sources: [AppSourceSubscription], expected: Int, actual: Int) {
        let seeded = defaultSourceURLs.compactMap { text in
            AppSourceFormat.validatedSourceURL(text).map { AppSourceSubscription(url: $0) }
        }
        return (seeded, defaultSourceURLs.count, seeded.count)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        autoUpdateRequested = defaults.bool(forKey: Self.autoUpdateKey)
        let savedSubscriptions = defaults.data(forKey: Self.subscriptionsKey)
        var needsPersist = savedSubscriptions == nil
        if let data = savedSubscriptions,
           let decoded = try? JSONDecoder().decode([AppSourceSubscription].self, from: data) {
            subscriptions = decoded.map { sub in
                var sub = sub
                if let fixed = AppSourceFormat.validatedSourceURL(sub.url.absoluteString) {
                    sub.url = fixed
                }
                return sub
            }
        } else {
            if let data = savedSubscriptions {
                // Stored data exists but no longer decodes
                // (corrupt or format drift). Keep the raw bytes
                // under a backup key for diagnosis, flag it for
                // the page, and reseed below so the store heals
                // instead of silently opening with an empty list.
                defaults.set(data, forKey: Self.subscriptionsBackupKey)
                subscriptionsLoadFailed = true
                needsPersist = true
            }
            // Nothing usable was saved: first launch, or the
            // decode failure above. Seed the built-in defaults
            // and persist them, so from here on the saved list
            // is authoritative — a default the user deletes is
            // never re-added.
            let seed = Self.seedDefaultSources()
            subscriptions = seed.sources
            if seed.actual != seed.expected {
                seedingNote = LilaCopy.localized(
                    "默认源播种不完整：应有 \(seed.expected) 个，实际写入 \(seed.actual) 个。",
                    "Default source seeding was incomplete: expected \(seed.expected), wrote \(seed.actual).")
            }
        }
        if let data = defaults.data(forKey: Self.linksKey),
           let decoded = try? JSONDecoder().decode(
               [String: AppSourceInstalledLink].self, from: data) {
            links = decoded
        }
        if needsPersist { persist() }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(subscriptions) {
            defaults.set(data, forKey: Self.subscriptionsKey)
        }
        if let data = try? JSONEncoder().encode(links) {
            defaults.set(data, forKey: Self.linksKey)
        }
    }

    private func record(_ text: String, failed: Bool = false) {
        message = text
        messageFailed = failed
    }

    // MARK: Subscriptions

    func addReviewedSources(_ candidates: [URL]) async {
        guard candidates.count <= 20 else { return }
        var known = Set(subscriptions.map { AppSourceFormat.sourceKey($0.url) })
        let additions = candidates.compactMap { candidate -> AppSourceSubscription? in
            guard AppSourceFormat.isSafeHTTPS(candidate),
                  known.insert(AppSourceFormat.sourceKey(candidate)).inserted else { return nil }
            return AppSourceSubscription(url: candidate)
        }
        guard !additions.isEmpty else { record(AppSourceIssue.duplicate.errorDescription ?? "", failed: true); return }
        subscriptions.insert(contentsOf: additions, at: 0)
        persist()
        record(LilaCopy.localized("已添加 \(additions.count) 个源，正在核对目录。", "Added \(additions.count) sources. Checking catalogs."))
        await refreshList(additions)
    }

    func addSource(_ text: String) async {
        guard let url = AppSourceFormat.validatedSourceURL(text) else {
            record(AppSourceIssue.invalidURL.errorDescription ?? "", failed: true)
            return
        }
        await addReviewedSources([url])
    }

    func removeSource(_ subscription: AppSourceSubscription) {
        cancelRefresh(subscription)
        refreshIDs[subscription.id] = nil
        refreshTasks[subscription.id] = nil
        retryingSources.remove(subscription.id)
        loadingSources.remove(subscription.id)
        subscriptions.removeAll { $0.id == subscription.id }
        catalogs[subscription.id] = nil
        catalogFetchedAt[subscription.id] = nil
        catalogVersions[subscription.id] = nil
        sourceErrors[subscription.id] = nil
        // Links into a removed source can no longer auto-update;
        // the signed apps themselves keep renewing from cache.
        links = links.filter { $0.value.sourceURL != subscription.url }
        persist()
        record(LilaCopy.localized(
            "已删除源「\(subscription.displayName)」。已装应用仍会按缓存自动续签，但不再自动更新到新版本。",
            "Removed source “\(subscription.displayName)”. Installed apps still renew from cache, but no longer auto-update."))
    }

    func refreshSource(_ subscription: AppSourceSubscription) async {
        guard !Task.isCancelled, !loadingSources.contains(subscription.id),
              subscriptions.contains(where: { $0.id == subscription.id && $0.addedAt == subscription.addedAt }) else { return }
        loadingSources.insert(subscription.id)
        let id = UUID()
        refreshIDs[subscription.id] = id
        let reader = self.reader
        let url = subscription.url
        let task = Task { [weak self] in
            try await reader.fetchCatalog(url) { [weak self] in
                guard let self, self.refreshIDs[subscription.id] == id else { return }
                self.retryingSources.insert(subscription.id)
            }
        }
        refreshTasks[subscription.id] = task
        defer {
            if refreshIDs[subscription.id] == id {
                loadingSources.remove(subscription.id)
                retryingSources.remove(subscription.id)
                refreshTasks[subscription.id] = nil
                refreshIDs[subscription.id] = nil
            }
        }
        do {
            let catalog = try await withTaskCancellationHandler(operation: { try await task.value },
                                                                onCancel: { task.cancel() })
            try Task.checkCancellation()
            guard !task.isCancelled, refreshIDs[subscription.id] == id else { return }
            catalogs[subscription.id] = catalog
            catalogFetchedAt[subscription.id] = Date()
            catalogGeneration &+= 1
            catalogVersions[subscription.id] = catalogGeneration
            sourceErrors[subscription.id] = nil
            if let name = catalog.name, !name.isEmpty,
               let index = subscriptions.firstIndex(where: { $0.id == subscription.id }),
               subscriptions[index].name != name {
                subscriptions[index].name = name
                persist()
            }
        } catch {
            guard refreshIDs[subscription.id] == id else { return }
            sourceErrors[subscription.id] = AppSourceIssue.message(for: error)
        }
    }

    /// User-facing cancel for an in-flight source read. The
    /// download is cancelled through the task; the parse race
    /// resumes immediately on cancellation; the row then shows
    /// "Cancelled." with the usual retry button.
    func cancelRefresh(_ subscription: AppSourceSubscription) {
        refreshTasks[subscription.id]?.cancel()
    }

    /// Refreshes every subscribed source with bounded
    /// concurrency (`maxConcurrentSourceRefreshes` in flight).
    /// With `onlyStale`, sources whose catalog is still fresh —
    /// or already on screen from a previous visit — are skipped:
    /// that is the page-entry path (P0-4), while the toolbar's
    /// manual refresh calls this with the default and always
    /// refetches everything.
    func refreshAllSources(onlyStale: Bool = false) async {
        let targets = subscriptions.filter {
            !onlyStale || catalogs[$0.id] == nil || catalogIsStale($0)
        }
        await refreshList(targets)
    }

    func retryFailed() async {
        await refreshList(subscriptions.filter { sourceErrors[$0.id] != nil })
    }

    private func refreshList(_ targets: [AppSourceSubscription]) async {
        // Refill whichever slot completes, not necessarily the first (slowest) URL.
        await withTaskGroup(of: Void.self) { group in
            var running = 0
            for subscription in targets {
                if running >= Self.maxConcurrentSourceRefreshes {
                    _ = await group.next()
                    running -= 1
                }
                guard !Task.isCancelled else { group.cancelAll(); break }
                group.addTask { [weak self] in await self?.refreshSource(subscription) }
                running += 1
            }
        }
    }

    // MARK: One-tap install (download -> verify -> sign -> install)

    /// Full closed loop for one source app version. Returns true
    /// only when the signed install completed; a rename
    /// confirmation or any failure returns false with `message`
    /// (and `pendingRename`) describing the real state.
    @discardableResult
    func install(app: AppSourceApp, version: AppSourceVersion,
                 from sourceURL: URL, automatic: Bool = false) async -> Bool {
        guard busyAppID == nil, !SigningCenter.shared.busy else {
            record(AppSourceIssue.busy.errorDescription ?? "", failed: true)
            return false
        }
        guard version.isInstallable else {
            record(AppSourceIssue.noDownload.errorDescription ?? "", failed: true)
            return false
        }
        busyAppID = app.bundleIdentifier
        defer { busyAppID = nil }
        record(LilaCopy.localized(
            "正在下载 \(app.name) \(version.version)…",
            "Downloading \(app.name) \(version.version)…"))
        do {
            let file = try await reader.fetchIPA(app: app, version: version)
            guard !Task.isCancelled, !SigningCenter.shared.busy else {
                await reader.discard(file)
                try Task.checkCancellation()
                throw AppSourceIssue.busy
            }
            let imported = await SigningCenter.shared.importIPA(file)
            await reader.discard(file)
            guard imported, let pending = SigningCenter.shared.overview.pendingImport,
                  app.hasSyntheticBundleID || pending.bundleID == app.bundleIdentifier else {
                record(SigningCenter.shared.message, failed: true)
                return false
            }
            let candidates = SigningCenter.shared.overview.pendingRenameCandidates
            if SigningCenter.shared.overview.pendingDiagnosis != nil, !candidates.isEmpty {
                if automatic {
                    // Never rename without the user: leave the
                    // staged import for manual confirmation and
                    // let cached renewal cover the expiry.
                    record(AppSourceIssue.renameNeeded.errorDescription ?? "", failed: true)
                    return false
                }
                pendingRename = PendingRename(
                    app: app, sourceURL: sourceURL, version: version,
                    pending: pending, candidates: candidates)
                record(AppSourceIssue.renameNeeded.errorDescription ?? "", failed: true)
                return false
            }
            return await finishInstall(
                app: app, version: version, sourceURL: sourceURL,
                pending: pending, renameTarget: nil)
        } catch {
            record(AppSourceIssue.packageMessage(for: error), failed: true)
            return false
        }
    }

    func confirmRename(_ rename: PendingRename, target: String) async {
        pendingRename = nil
        guard busyAppID == nil else { return }
        busyAppID = rename.app.bundleIdentifier
        defer { busyAppID = nil }
        _ = await finishInstall(
            app: rename.app, version: rename.version, sourceURL: rename.sourceURL,
            pending: rename.pending, renameTarget: target)
    }

    private func finishInstall(app: AppSourceApp, version: AppSourceVersion,
                               sourceURL: URL, pending: PendingImport,
                               renameTarget: String?) async -> Bool {
        record(LilaCopy.localized(
            "正在签名并安装 \(app.name) \(version.version)…",
            "Signing and installing \(app.name) \(version.version)…"))
        let ok = await SigningCenter.shared.installPending(
            pending, renameTarget: renameTarget)
        guard ok else {
            record(SigningCenter.shared.message, failed: true)
            return false
        }
        let installedID = renameTarget ?? (app.hasSyntheticBundleID ? pending.bundleID : app.bundleIdentifier)
        var link = links[installedID] ?? AppSourceInstalledLink(
            sourceBundleID: app.bundleIdentifier, installedBundleID: installedID,
            appName: app.name, sourceURL: sourceURL, installedVersion: version.version)
        link.sourceBundleID = app.bundleIdentifier
        link.appName = app.name
        link.sourceURL = sourceURL
        link.installedVersion = version.version
        link.lastAttemptAt = Date()
        link.lastError = nil
        link.lastUpdatedAt = Date()
        links[installedID] = link
        persist()
        // Wire into the existing sideload update tracking so new
        // versions notify even before the renewal window. The
        // tracker matches by installed bundle ID, so a renamed
        // install (or a source URL with a query) cannot register
        // there; its link above still drives expiry auto-update.
        var trackingNote = ""
        if renameTarget == nil && !app.hasSyntheticBundleID {
            do {
                try SideloadCenter.shared.add(
                    id: app.bundleIdentifier, source: sourceURL.absoluteString,
                    channel: .stable)
            } catch {
                trackingNote = LilaCopy.localized(
                    "（更新追踪未登记：源地址不符合追踪规则。）",
                    " (Update tracking not registered: the source URL does not meet its rules.)")
            }
        } else {
            trackingNote = LilaCopy.localized(
                "（已改包名安装，更新追踪按原包名匹配不到。）",
                " (Installed under a renamed ID, so update tracking cannot match it.)")
        }
        record(LilaCopy.localized(
            "\(app.name) \(version.version) 已签名安装。到期前的更新取决于自动更新和续签设置。\(trackingNote)",
            "\(app.name) \(version.version) signed and installed. Updates before expiry depend on your update and renewal settings.\(trackingNote)"))
        return true
    }

    // MARK: Auto-update

    func setAutoUpdateEnabled(_ enabled: Bool) async {
        let active = await commitAutoUpdate(enabled) {
            let signing = SigningCenter.shared
            if !signing.automatic { await signing.setAutomatic(true) }
            guard signing.automatic else {
                return signing.message.isEmpty
                    ? LilaCopy.localized("请先在签名页开启自动续签。", "Enable auto-renewal on the Signing page first.")
                    : signing.message
            }
            return nil
        }
        if active { await autoUpdateDue() }
    }

    /// Nil means renewal was confirmed. A failed request is never saved as
    /// enabled. The dependency is injected for isolated preference tests.
    func commitAutoUpdate(_ enabled: Bool, ensureRenewal: () async -> String?) async -> Bool {
        guard !changingAutoUpdate else { return false }
        changingAutoUpdate = true
        defer { changingAutoUpdate = false }
        let failure: String?
        if enabled {
            failure = await ensureRenewal()
        } else {
            failure = nil
        }
        let active = enabled && failure == nil
        autoUpdateRequested = active
        defaults.set(active, forKey: Self.autoUpdateKey)
        if let failure {
            record(failure, failed: true)
        } else if active {
            record(LilaCopy.localized("应用源自动更新已开启，到期前 2 天起检查新版本。",
                                      "App-source auto-update is on. Checks start two days before expiry."))
        } else {
            record(LilaCopy.localized("应用源自动更新已关闭，签名页的自动续签设置保持不变。",
                                      "App-source auto-update is off. Signing auto-renewal is unchanged."))
        }
        return active
    }

    func setLinkAutoUpdate(_ link: AppSourceInstalledLink, enabled: Bool) {
        guard var stored = links[link.installedBundleID] else { return }
        stored.autoUpdate = enabled
        links[link.installedBundleID] = stored
        persist()
    }

    func removeLink(_ link: AppSourceInstalledLink) {
        links[link.installedBundleID] = nil
        persist()
    }

    /// One auto-update pass. Runs before SigningCenter.checkDue
    /// on launch/foreground: a due app with a newer source
    /// version is updated first, so checkDue then sees the
    /// refreshed expiry; when the update fails or no newer
    /// version exists, checkDue renews the cached package as
    /// the fallback. Background wake-ups remain SigningCenter's
    /// BGTask (renewal) plus the tracker's refresh task.
    func autoUpdateDue(now: Date = Date()) async {
        guard autoUpdateEnabled, !links.isEmpty, !autoUpdateRunning,
              busyAppID == nil, !SigningCenter.shared.busy else { return }
        autoUpdateRunning = true
        defer { autoUpdateRunning = false }
        guard await SigningCenter.shared.readOverview() == nil, autoUpdateEnabled else { return }
        let records = Dictionary(
            uniqueKeysWithValues: SigningCenter.shared.overview.signedApps.map {
                ($0.bundleID, $0)
            })
        // Prune links whose signed-app record is gone (removed
        // on the Signing page); they can never renew or update.
        let pruned = links.filter { records[$0.key] != nil }
        if pruned.count != links.count {
            links = pruned
            persist()
        }
        for link in links.values.sorted(by: { $0.appName < $1.appName }) {
            guard autoUpdateEnabled else { return }
            guard let record = records[link.installedBundleID],
                  links[link.installedBundleID] == link else { continue }
            let firstPass = AppSourceUpdatePlanner.action(
                link: link, expiry: record.expiry,
                autoRenewActive: record.autoRenewActive,
                available: nil, sourceChecked: false, now: now)
            guard firstPass == .checkSource else { continue }
            var available: AppSourceVersion?
            var app: AppSourceApp?
            do {
                let catalog = try await reader.fetchCatalog(link.sourceURL)
                // The visible catalog has its own refresh generation. Do not replace it
                // (or revive a removed source) from an older background check.
                guard !Task.isCancelled, autoUpdateEnabled,
                      links[link.installedBundleID] == link else { return }
                app = catalog.apps.first { $0.bundleIdentifier == link.sourceBundleID }
                available = app?.installableVersion
            } catch {
                markLinkFailure(link, error: AppSourceIssue.message(for: error))
                continue
            }
            let action = AppSourceUpdatePlanner.action(
                link: link, expiry: record.expiry,
                autoRenewActive: record.autoRenewActive,
                available: available, sourceChecked: true, now: now)
            // The user may disable renewal, remove the link or pause this
            // app while the source lookup is suspended.
            guard autoUpdateEnabled else { return }
            guard links[link.installedBundleID] == link,
                  case .update(let version) = action, let app else { continue }
            let ok = await install(
                app: app, version: version, from: link.sourceURL, automatic: true)
            if !ok, var stored = links[link.installedBundleID] {
                stored.lastAttemptAt = Date()
                stored.lastError = message
                links[link.installedBundleID] = stored
                persist()
            }
            // One install per pass: signing is serial, and the
            // next foreground/background check takes the next app.
            break
        }
    }

    private func markLinkFailure(_ link: AppSourceInstalledLink, error: String) {
        guard var stored = links[link.installedBundleID] else { return }
        stored.lastAttemptAt = Date()
        stored.lastError = error
        links[link.installedBundleID] = stored
        persist()
    }
}
