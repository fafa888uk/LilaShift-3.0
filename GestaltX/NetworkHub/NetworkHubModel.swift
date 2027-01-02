// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Network
import NetworkExtension
import NetworkHubCore
import Observation
import os

struct HubService: Identifiable, Sendable {
    let name: String
    let endpoint: URL
    var id: String { name }

    static let catalog = [
        ("ChatGPT", "https://chatgpt.com/"), ("OpenAI API", "https://api.openai.com/v1/models"),
        ("Claude", "https://claude.ai/"), ("Anthropic API", "https://api.anthropic.com/v1/models"),
        ("Gemini", "https://gemini.google.com/"), ("Google AI Studio", "https://aistudio.google.com/"),
        ("Microsoft Copilot", "https://copilot.microsoft.com/"), ("Perplexity", "https://www.perplexity.ai/"),
        ("GitHub", "https://github.com/"), ("GitHub Copilot", "https://api.githubcopilot.com/"),
        ("Hugging Face", "https://huggingface.co/"), ("Apple Intelligence", "https://www.apple.com/apple-intelligence/"),
        ("Telegram", "https://telegram.org/"), ("WhatsApp", "https://www.whatsapp.com/"),
        ("YouTube", "https://www.youtube.com/"), ("X", "https://x.com/"),
        ("Discord", "https://discord.com/"), ("Netflix", "https://www.netflix.com/")
    ].compactMap { name, value in URL(string: value).map { HubService(name: name, endpoint: $0) } }
}

enum HubNodeListSettings {
    static let sortKey = "LilaShift.NetworkHub.NodeSort"
}

/// Only encrypted backups and a strictly enumerated activity log may go to
/// the system share sheet. Explicit node exports go to the Files picker.
struct HubPreparedExport {
    enum Kind { case encryptedBackup, diagnostics, nodeConfiguration }

    let fileURL: URL
    let kind: Kind

    var shareableURL: URL? {
        switch kind {
        case .encryptedBackup, .diagnostics: fileURL
        case .nodeConfiguration: nil
        }
    }
}

/// Build the home totals from subscription metadata. Avoid materializing all
/// enabled nodes just to show a count, and never count disabled nodes as usable.
struct HubLibraryOverview: Equatable, Sendable {
    let subscriptions: Int
    let enabledSources: Int
    let enabledNodes: Int
    let lastSuccessfulRefresh: Date?

    init(_ items: [HubSubscription]) {
        subscriptions = items.count
        enabledSources = items.lazy.filter { $0.enabled && $0.source != nil }.count
        enabledNodes = items.lazy.filter(\.enabled).reduce(0) { $0 + $1.nodes.count }
        lastSuccessfulRefresh = items.lazy.filter { $0.source != nil }.compactMap(\.updated).max()
    }
}

/// Counts are published only after the corresponding vault transaction finishes.
/// Neither a URL, a subscription name nor a transport error belongs in this value.
struct HubRefreshSummary: Equatable, Sendable {
    enum Outcome: Equatable, Sendable { case empty, success, partial, failed, cancelled }

    let total: Int
    var updated = 0
    var unchanged = 0
    var failed = 0
    var skippedEntries = 0
    var cancelled = false
    var finishedAt = Date()

    var succeeded: Int { updated + unchanged }
    var remaining: Int { max(0, total - succeeded - failed) }
    var outcome: Outcome {
        if cancelled { return .cancelled }
        if total == 0 { return .empty }
        if succeeded == 0 { return .failed }
        return failed == 0 && remaining == 0 && skippedEntries == 0 ? .success : .partial
    }

    @MainActor var title: String {
        switch outcome {
        case .empty: LilaCopy.localized("没有可更新的订阅", "No subscriptions to refresh")
        case .success: LilaCopy.localized("订阅更新完成", "Refresh complete")
        case .partial:
            failed == 0 ? LilaCopy.localized("部分条目已跳过", "Some entries were skipped")
                : LilaCopy.localized("部分订阅更新失败", "Some subscriptions failed to refresh")
        case .failed: LilaCopy.localized("订阅更新失败", "Refresh failed")
        case .cancelled: LilaCopy.localized("已取消更新", "Refresh canceled")
        }
    }

    @MainActor var details: String {
        var parts = [LilaCopy.localized("已更新", "Updated") + " \(updated)", LilaCopy.localized("未变化", "Unchanged") + " \(unchanged)"]
        if failed > 0 { parts.append(LilaCopy.localized("失败", "Failed") + " \(failed)") }
        if remaining > 0 { parts.append(LilaCopy.localized("未完成", "Unfinished") + " \(remaining)") }
        if skippedEntries > 0 { parts.append(LilaCopy.localized("跳过无效记录", "Entries skipped") + " \(skippedEntries)") }
        return parts.joined(separator: " · ")
    }
}

@MainActor @Observable
final class NetworkHubModel {
    typealias SubscriptionLoader = @Sendable (URL, String?, HubHTTPValidators?) async throws -> HubSubscriptionResponse
    private let vault: NetworkHubVault
    private let subscriptionLoader: SubscriptionLoader
    private let syncReminders: @MainActor ([HubSubscription]) async -> Void
    private(set) var isRefreshingSubscriptions = false
    private(set) var refreshSummary: HubRefreshSummary?
    private var refreshFailures: [UUID: String] = [:]
    private let monitor = NWPathMonitor()
    private var task: Task<Void, Never>?
    @ObservationIgnored private var inboxScan: Task<Void, Never>?
    @ObservationIgnored private var rescanInbox = false
    @ObservationIgnored private var changingInbox = false
    @ObservationIgnored private var ipContext = UUID()
    @ObservationIgnored private var currentIPRun: UUID?
    private enum OperationKind { case other, environment }
    @ObservationIgnored private var currentOperationKind: OperationKind = .other
    @ObservationIgnored private var didReceivePath = false
    @ObservationIgnored private var vpnObserver: NSObjectProtocol?
    @ObservationIgnored private var enabledNodeProjection: [HubNode]?
    var sharedConfiguration: SharedNetworkInbox.Entry?
    private(set) var sharingUnavailable = false
    /// A network file opened directly in the app (Files "open in")
    /// has no sealed share envelope; it waits in the routed inbox
    /// and is offered through the same import prompt.
    var sharedRoutedConfiguration: SharedRoutedInbox.Entry?
    private(set) var nodeLibraryRevision: UInt64 = 0
    private(set) var library = HubLibrary() {
        didSet {
            enabledNodeProjection = nil
            nodeLibraryRevision &+= 1
        }
    }
    var loaded = false
    var activity: String?
    var progress: String?
    private(set) var canCancelOperation = true
    var error: String?
    var notice: String?
    var serviceResults: [String: HubHTTPResult] = [:]
    /// Progress / last-success / staleness for service checks. A
    /// network change marks shown results historical and rejects
    /// late results from the superseded run.
    private(set) var serviceTracker = HubCheckTracker()
    var publicIPv4: HubPublicIP?
    var publicIPv6: HubPublicIP?
    var ipCheckedAt: Date?
    private(set) var ipTracker = HubCheckTracker()
    var measuredFamilies: String? {
        // A stale (historical) measurement is never presented as the
        // current egress on the overview.
        guard ipCheckedAt != nil, !ipTracker.isStale else { return nil }
        switch (publicIPv4 != nil, publicIPv6 != nil) {
        case (true, true): return "IPv4 · IPv6"
        case (true, false): return "IPv4"
        case (false, true): return "IPv6"
        case (false, false): return LilaCopy.localized("未获取到地址", "No address returned")
        }
    }

    func addressText(for result: HubPublicIP?) -> String {
        guard ipCheckedAt != nil else { return hubText("未测", "Untested") }
        return result?.address ?? LilaCopy.localized("本次未获取", "Not returned by this check")
    }

    var path = "—"
    var pathChanges: [String] = []
    var lastServicesRun: Date?
    var lastIPRun: Date?
    var backupKey: String?
    private(set) var pendingRestore: NetworkHubVault.PreparedRestore?
    private var restorePreviewTicket: UUID?
    private(set) var protectedExport: HubPreparedExport?
    var changeToken = 0
    // Form submission is scoped to its own transaction. A later background
    // refresh must never dismiss an editor whose save failed or was canceled.
    private(set) var lastSuccessfulOperationID: UUID?

    func waitForCurrentOperation() async {
        let operation = task
        await operation?.value
    }

    init(
        vault: NetworkHubVault = NetworkHubVault(),
        subscriptionLoader: @escaping SubscriptionLoader = {
            try await NetworkHubRequests.subscription($0, userAgent: $1, validators: $2)
        },
        syncReminders: @escaping @MainActor ([HubSubscription]) async -> Void = {
            await NetworkHubQuotaReminders.sync($0)
        }
    ) {
        self.vault = vault
        self.subscriptionLoader = subscriptionLoader
        self.syncReminders = syncReminders
    }

    var overview: HubLibraryOverview? { loaded ? HubLibraryOverview(library.subscriptions) : nil }

    var nodes: [HubNode] {
        let subscriptions = library.subscriptions // Observation must track the stored library even on a hit.
        if let enabledNodeProjection { return enabledNodeProjection }
        let projection = subscriptions.lazy.filter(\.enabled).flatMap(\.nodes)
        let result = Array(projection)
        enabledNodeProjection = result
        return result
    }
    var busy: Bool { activity != nil }

    /// The node list keys its task on both query and nodeLibraryRevision.
    /// The old result cannot commit if the source library changed meanwhile.
    func projectNodes(_ query: HubNodeQuery) async throws -> HubNodeListProjection {
        let revision = nodeLibraryRevision
        let subscriptions = library.subscriptions
        let worker = Task.detached(priority: .userInitiated) {
            let trace = CorePerformanceTrace.signposter
            let interval = trace.beginInterval("ProjectHubNodeList", id: trace.makeSignpostID())
            defer { trace.endInterval("ProjectHubNodeList", interval) }
            return try HubNodeListProjection.build(subscriptions: subscriptions, query: query)
        }
        let result = try await withTaskCancellationHandler(operation: { try await worker.value },
                                                          onCancel: { worker.cancel() })
        try Task.checkCancellation()
        guard revision == nodeLibraryRevision else { throw CancellationError() }
        return result
    }

    private func startMonitor() {
        vpnObserver = NotificationCenter.default.addObserver(forName: .NEVPNStatusDidChange, object: nil, queue: .main) { [weak self] _ in
            // The observer is always delivered on the main queue.
            MainActor.assumeIsolated { self?.invalidateIP() }
        }
        monitor.pathUpdateHandler = { [weak self] path in
            let label: String
            if path.status != .satisfied { label = hubText("离线", "Offline") }
            else if path.usesInterfaceType(.wifi) { label = "Wi-Fi" }
            else if path.usesInterfaceType(.cellular) { label = hubText("蜂窝网络", "Cellular") }
            else if path.usesInterfaceType(.wiredEthernet) { label = hubText("以太网", "Ethernet") }
            else { label = hubText("其他网络", "Other network") }
            Task { @MainActor [weak self] in
                guard let self else { return }
                // A new path can still have exactly the same visible label.
                if self.didReceivePath { self.invalidateIP() }
                self.didReceivePath = true
                guard self.path != label else { return }
                self.path = label
                self.pathChanges = Array(([Date().formatted(date: .omitted, time: .standard) + "  " + label] + self.pathChanges).prefix(12))
            }
        }
        monitor.start(queue: DispatchQueue(label: "LilaShift.NetworkHub.Path"))
    }

    deinit {
        inboxScan?.cancel()
        monitor.cancel()
        if let vpnObserver { NotificationCenter.default.removeObserver(vpnObserver) }
    }

    /// Read only the app's own library. Starting observers and checking the
    /// shared inbox belong to opening the screen, not to loading a snapshot.
    func loadLocalLibrary() async throws {
        let snapshot = try await vault.snapshot()
        try Task.checkCancellation()
        library = snapshot
        loaded = true
        // One-time provenance migration for the preset TLS
        // exception (R2-04): libraries written before the stamp
        // existed get it for the record the old app seeded.
        if library.subscriptions.contains(where: {
            $0.source == HubPresetSubscription.source && $0.presetProvenance == nil
        }) {
            library = try await vault.update { library in
                _ = library.stampLegacyPresetProvenance()
            }
        }
    }

    func open() {
        guard !loaded else { return }
        perform(hubText("读取本地资料", "Loading local data")) {
            try await self.loadLocalLibrary()
            try await self.ensurePresetFreeSubscription()
            self.cleanTemporaryExports()
            self.startMonitor()
            await self.prepareSharedInbox()
            self.findSharedConfiguration()
            try await self.refreshSubscriptions(dueOnly: true)
        }
    }

    /// Seed the built-in free subscription into the stored library.
    /// A freshly seeded entry has never been fetched, so the due-only
    /// refresh that follows in `open()` picks it up immediately; an
    /// existing library only gains the new entry and nothing else —
    /// the user's subscriptions and current node stay as they were.
    private func ensurePresetFreeSubscription() async throws {
        guard !library.subscriptions.contains(where: { $0.source == HubPresetSubscription.source }) else { return }
        library = try await vault.update { library in
            _ = library.ensurePresetFreeSubscription()
        }
    }

    private func prepareSharedInbox() async {
        do {
            try await vault.prepareShare()
            sharingUnavailable = false
        } catch {
            // Local imports and subscription updates remain independent.
            sharingUnavailable = true
        }
    }

    func findSharedConfiguration() {
        guard sharedConfiguration == nil, sharedRoutedConfiguration == nil, !changingInbox else { return }
        guard inboxScan == nil else { rescanInbox = true; return }
        let scan = Task.detached(priority: .utility) {
            (SharedNetworkInbox.oldest(), SharedRoutedInbox.pending(kinds: [.network]).first)
        }
        inboxScan = Task { [weak self] in
            let found = await withTaskCancellationHandler(operation: { await scan.value },
                                                          onCancel: { scan.cancel() })
            guard !Task.isCancelled, let self else { return }
            self.inboxScan = nil
            if self.sharedConfiguration == nil { self.sharedConfiguration = found.0 }
            if self.sharedConfiguration == nil, self.sharedRoutedConfiguration == nil {
                self.sharedRoutedConfiguration = found.1
            }
            if self.rescanInbox {
                self.rescanInbox = false
                self.findSharedConfiguration()
            }
        }
    }

    private var sharedCleanupMessage: String {
        LilaCopy.localized("配置已导入，但共享副本未删除。请丢弃副本，无需重复导入。",
                           "Configuration imported. Discard the remaining shared copy instead of importing it again.")
    }

    func discardSharedConfiguration() {
        if let entry = sharedConfiguration {
            do { try entry.remove() }
            catch { self.error = HubError.storageFailure.userFacingMessage; return }
        }
        if let entry = sharedRoutedConfiguration, !SharedRoutedInbox.discard(entry) {
            error = HubError.storageFailure.userFacingMessage
            return
        }
        sharedConfiguration = nil
        sharedRoutedConfiguration = nil
        findSharedConfiguration()
    }

    func acceptSharedConfiguration() {
        if sharedConfiguration == nil, let routed = sharedRoutedConfiguration {
            acceptRoutedConfiguration(routed)
            return
        }
        guard let entry = sharedConfiguration else { return }
        perform(hubText("导入共享配置", "Importing shared configuration")) {
            if !self.library.subscriptions.contains(where: { $0.id == entry.id }) {
                let data = try await self.vault.readSharedConfiguration(entry)
                try await self.importSharedPayload(data, entryID: entry.id)
            }
            do { try entry.remove() }
            catch {
                self.error = self.sharedCleanupMessage
                return
            }
            self.sharedConfiguration = nil
            self.findSharedConfiguration()
        }
    }

    /// A shared payload that is just a subscription link (sub:// or a
    /// one-click link, e.g. shared out of Shadowrocket) must go through
    /// the remote subscription flow; feeding it to the local parser only
    /// produced the generic "no supported nodes" failure. Everything
    /// else parses locally as before.
    private func importSharedPayload(_ data: Data, entryID: UUID) async throws {
        if let text = String(data: data, encoding: .utf8),
           HubImportClassifier.classify(text) == .remoteSubscription {
            let url = try HubSubscriptionParser.subscriptionURL(text)
            guard !library.subscriptions.contains(where: { $0.source == url }) else { throw HubError.duplicateSource }
            let response = try await subscriptionLoader(url, nil, nil)
            guard let parsed = response.parsed else { throw HubError.httpFailure }
            try Task.checkCancellation()
            var subscription = HubSubscription(name: hubText("共享节点", "Shared nodes"), source: url, nodes: [])
            subscription.id = entryID
            subscription.apply(parsed, quota: response.quota ?? HubQuota(header: nil), at: Date())
            subscription.validators = response.validators
            try await add(subscription, parsed: parsed, allowDuplicateLocal: true)
            return
        }
        let parsed = try await Self.parseSubscription { data }
        try Task.checkCancellation()
        var subscription = HubSubscription(name: hubText("共享节点", "Shared nodes"), source: nil, nodes: parsed.nodes)
        subscription.id = entryID
        // Shared entries already de-duplicate on their entry id.
        try await add(subscription, parsed: parsed, allowDuplicateLocal: true)
    }

    private func acceptRoutedConfiguration(_ entry: SharedRoutedInbox.Entry) {
        perform(hubText("导入共享配置", "Importing shared configuration")) {
            if !self.library.subscriptions.contains(where: { $0.id == entry.id }) {
                // Never remove the head of a different queue while confirming
                // this preview. Parsing, subscription fetch and vault writes
                // can all fail; retry needs the same source and id.
                let data = try await Task.detached(priority: .userInitiated) {
                    let file = try SharedRoutedInbox.payload(for: entry)
                    let bytes = try Data(contentsOf: file)
                    guard bytes.count == entry.byteCount else { throw HubError.storageFailure }
                    return bytes
                }.value
                try Task.checkCancellation()
                try await self.importSharedPayload(data, entryID: entry.id)
            }
            guard SharedRoutedInbox.discard(entry) else {
                self.error = self.sharedCleanupMessage
                return
            }
            self.sharedRoutedConfiguration = nil
            self.findSharedConfiguration()
        }
    }

    func runDueRefresh() {
        if library.subscriptions.contains(where: { $0.isDue(at: Date()) }) { updateAll(dueOnly: true) }
    }

    func cancel() {
        if canCancelOperation { task?.cancel() }
        stopInboxScan()
    }

    private func stopInboxScan() {
        inboxScan?.cancel()
        inboxScan = nil
        rescanInbox = false
    }

    @discardableResult
    func importText(_ text: String, remote: Bool, name: String) -> UUID? {
        perform(hubText("导入订阅", "Importing subscription")) {
            let displayName = Self.name(name, fallback: hubText("已导入节点", "Imported nodes"))
            if remote {
                let url = try HubSubscriptionParser.subscriptionURL(text)
                guard !self.library.subscriptions.contains(where: { $0.source == url }) else { throw HubError.duplicateSource }
                let response = try await self.subscriptionLoader(url, nil, nil)
                guard let parsed = response.parsed else { throw HubError.httpFailure }
                try Task.checkCancellation()
                var subscription = HubSubscription(name: displayName, source: url, nodes: [])
                subscription.apply(parsed, quota: response.quota ?? HubQuota(header: nil), at: Date())
                subscription.validators = response.validators
                try await self.add(subscription, parsed: parsed)
            } else {
                let parsed = try await Self.parseSubscription { Data(text.utf8) }
                try Task.checkCancellation()
                try await self.add(HubSubscription(name: displayName, source: nil, nodes: parsed.nodes), parsed: parsed)
            }
        }
    }

    @discardableResult
    func importFile(_ url: URL, inspected: Data) -> UUID? {
        perform(hubText("读取节点文件", "Reading node file")) {
            // Keep classification and import bound to the same snapshot.
            let parsed = try await Self.parseSubscription { inspected }
            try Task.checkCancellation()
            let title = url.deletingPathExtension().lastPathComponent
            try await self.add(HubSubscription(name: Self.name(title, fallback: hubText("文件导入", "File import")),
                                               source: nil, nodes: parsed.nodes), parsed: parsed)
        }
    }

    private nonisolated static func parseSubscription(
        _ read: @escaping @Sendable () throws -> Data
    ) async throws -> HubParsedSubscription {
        try Task.checkCancellation()
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try HubSubscriptionParser.parse(read())
        }
        return try await withTaskCancellationHandler(operation: {
            let parsed = try await worker.value
            try Task.checkCancellation()
            return parsed
        }, onCancel: { worker.cancel() })
    }

    private func add(
        _ subscription: HubSubscription, parsed: HubParsedSubscription, allowDuplicateLocal: Bool = false
    ) async throws {
        library = try await vault.update { library in
            // Re-importing the same file, QR code or pasted text must not
            // pile up identical local collections. The check runs inside
            // the vault transaction so a concurrent import cannot slip a
            // second copy past a stale in-memory snapshot.
            if !allowDuplicateLocal, subscription.source == nil,
               library.containsEquivalentLocalImport(parsed.nodes) {
                throw HubError.duplicateSource
            }
            library.subscriptions.append(subscription)
            Self.recordImport(in: &library, parsed: parsed, kind: .imported)
        }
        announce(parsed, origin: subscription.isPresetFreeSubscription ? .presetFreeSubscription : .userProvided)
    }

    /// A second pull joins a refresh through its final commit. Do not cancel a
    /// shared operation just because a view observing it left the navigation stack.
    func refreshAndWait() async {
        guard !Task.isCancelled else { return }
        if let task {
            if isRefreshingSubscriptions { await task.value }
            return
        }
        guard loaded else {
            open()
            await waitForCurrentOperation()
            return
        }
        if sharingUnavailable {
            await prepareSharedInbox()
            guard !Task.isCancelled, task == nil else { return }
        }
        findSharedConfiguration()
        updateAll()
        guard let operation = task else { return }
        await withTaskCancellationHandler(operation: { await operation.value }, onCancel: { operation.cancel() })
    }

    func updateAll(dueOnly: Bool = false) {
        startRefresh(dueOnly: dueOnly, ids: nil)
    }

    func updateSubscription(_ id: UUID) {
        startRefresh(dueOnly: false, ids: [id])
    }

    /// Persisted attempt dates survive relaunch. A storage error, on the other
    /// hand, may have prevented the date from being saved at all.
    func failureMessage(for source: HubSubscription) -> String? {
        guard source.source != nil else { return nil }
        if let reason = refreshFailures[source.id] { return reason }
        guard let attempt = source.lastAttempt, source.updated.map({ $0 < attempt }) ?? true else { return nil }
        return LilaCopy.localized("上次更新失败，已保留原有数据。", "The last refresh failed. Previous data was kept.")
    }

    var failedSubscriptionIDs: Set<UUID> {
        Set(library.subscriptions.compactMap { source in
            source.enabled && failureMessage(for: source) != nil ? source.id : nil
        })
    }

    func retryFailedSubscriptions() {
        let ids = failedSubscriptionIDs
        guard !ids.isEmpty else { return }
        startRefresh(dueOnly: false, ids: ids)
    }

    private func startRefresh(dueOnly: Bool, ids: Set<UUID>?) {
        perform(hubText("更新订阅", "Refreshing subscriptions"), refreshing: true) {
            try await self.refreshSubscriptions(dueOnly: dueOnly, ids: ids)
        }
    }

    private struct RefreshAttempt: Sendable {
        let input: HubRefreshInput
        let started: Date
        let result: Result<HubSubscriptionResponse, Error>
    }

    private nonisolated static func fetchSubscription(
        _ input: HubRefreshInput, using load: SubscriptionLoader
    ) async -> RefreshAttempt {
        let started = Date()
        do {
            try Task.checkCancellation()
            let response = try await load(input.url, input.userAgent, input.validators)
            return RefreshAttempt(input: input, started: started, result: .success(response))
        } catch {
            return RefreshAttempt(input: input, started: started, result: .failure(error))
        }
    }

    private func refreshSubscriptions(dueOnly: Bool, ids: Set<UUID>? = nil) async throws {
        let trace = CorePerformanceTrace.signposter
        let interval = trace.beginInterval("RefreshSubscriptions", id: trace.makeSignpostID())
        defer { trace.endInterval("RefreshSubscriptions", interval) }
        let now = Date()
        let sources: [HubRefreshInput] = library.subscriptions.compactMap { source in
            if let ids, !ids.contains(source.id) { return nil }
            return dueOnly && !source.isDue(at: now) ? nil : HubRefreshInput(source)
        }
        guard !dueOnly || !sources.isEmpty else { return }
        isRefreshingSubscriptions = true
        activity = hubText("更新订阅", "Refreshing subscriptions")
        var summary = HubRefreshSummary(total: sources.count)
        let load = subscriptionLoader
        // Bound retained payloads as well as connections. Count each successful
        // group only after it is on disk, including each individual size fallback.
        let limit = 3
        do {
            try Task.checkCancellation()
            for start in stride(from: 0, to: sources.count, by: limit) {
                try Task.checkCancellation()
                let end = min(start + limit, sources.count)
                let group = sources[start..<end]
                progress = "\(start) / \(sources.count)"
                let fetched = await HubWorkWindow.collect(group, limit: limit) {
                    await Self.fetchSubscription($0, using: load)
                }
                try Task.checkCancellation()
                let byID = Dictionary(uniqueKeysWithValues: fetched.map { ($0.input.id, $0) })
                let ordered = group.compactMap { byID[$0.id] }
                guard ordered.count == group.count else { throw CancellationError() }
                do {
                    let skipped = try await commitRefreshes(ordered)
                    for attempt in ordered { recordCommitted(attempt, skipped: skipped, in: &summary) }
                } catch HubError.tooLarge {
                    // Retry storage only, never repeat the network request.
                    for attempt in ordered {
                        let (committed, skipped) = try await commitOne(attempt)
                        recordCommitted(committed, skipped: skipped, in: &summary)
                    }
                }
                progress = "\(end) / \(sources.count)"
            }
        } catch is CancellationError {
            summary.cancelled = true
        } catch {
            // A transaction error leaves this batch and later sources untouched.
            // Retry the unsuccessful batch only. Never label unstarted work failed.
            let completed = summary.succeeded + summary.failed
            let end = min((completed / limit + 1) * limit, sources.count)
            for source in sources[completed..<end] {
                refreshFailures[source.id] = Self.userMessage(error)
                summary.failed += 1
            }
            self.error = Self.userMessage(error)
        }
        summary.finishedAt = Date()
        refreshSummary = summary
        if summary.cancelled { throw CancellationError() }
        if summary.outcome == .failed {
            error = error ?? summary.title + " · " + summary.details
        } else if error == nil && (!dueOnly || summary.failed > 0 || summary.skippedEntries > 0) {
            notice = summary.total == 0 ? summary.title : summary.title + " · " + summary.details
        }
    }

    private func recordCommitted(
        _ attempt: RefreshAttempt, skipped: Set<UUID>, in summary: inout HubRefreshSummary
    ) {
        // Edited, disabled or deleted mid-refresh: the stale result was
        // dropped on purpose. Count it as not applied, never as updated.
        if skipped.contains(attempt.input.id) {
            refreshFailures[attempt.input.id] = hubText(
                "订阅在更新期间已被修改，本次结果未覆盖新设置。已保留原有数据。",
                "This subscription changed during the refresh, so the result did not overwrite the newer settings. Previous data was kept.")
            summary.failed += 1
            return
        }
        switch attempt.result {
        case let .success(response):
            refreshFailures[attempt.input.id] = nil
            if let parsed = response.parsed {
                summary.updated += 1
                summary.skippedEntries += parsed.rejected + parsed.invalidReality
            } else {
                summary.unchanged += 1
            }
        case let .failure(error):
            refreshFailures[attempt.input.id] = error is HubError || error is URLError
                ? Self.userMessage(error) : HubError.unavailable.userFacingMessage
            summary.failed += 1
        }
    }

    private func commitOne(_ attempt: RefreshAttempt) async throws -> (RefreshAttempt, Set<UUID>) {
        do {
            return (attempt, try await commitRefreshes([attempt]))
        } catch HubError.tooLarge {
            let failure = RefreshAttempt(input: attempt.input, started: attempt.started, result: .failure(HubError.tooLarge))
            return (failure, try await commitRefreshes([failure]))
        }
    }

    /// Returns the ids whose results were stale on arrival and dropped.
    private func commitRefreshes(_ attempts: [RefreshAttempt]) async throws -> Set<UUID> {
        try Task.checkCancellation()
        guard !attempts.isEmpty else { return [] }
        // The vault transaction runs synchronously; the box only carries
        // the skipped ids back out of its @Sendable closure.
        final class SkippedBox: @unchecked Sendable { var ids: Set<UUID> = [] }
        let skipped = SkippedBox()
        library = try await vault.update { library in
            try Task.checkCancellation()
            for attempt in attempts {
                let applied: Bool
                switch attempt.result {
                case let .success(response):
                    applied = library.applyRefresh(attempt.input, at: attempt.started, response: response)
                case let .failure(error):
                    if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                    applied = library.applyRefresh(attempt.input, at: attempt.started, response: nil)
                }
                if !applied { skipped.ids.insert(attempt.input.id) }
            }
            try Task.checkCancellation()
        }
        return skipped.ids
    }

    @discardableResult
    func saveSubscription(
        id: UUID, name: String, source: String, userAgent: String, enabled: Bool,
        interval: Int?, confirmsSourceRemoval: Bool = false
    ) -> UUID? {
        perform(hubText("保存订阅", "Saving subscription")) {
            let url = source.isEmpty ? nil : try HubSubscriptionParser.subscriptionURL(source)
            let agent = userAgent.isEmpty ? nil : userAgent
            guard agent.map(HubLibrary.validUserAgent) ?? true else { throw HubError.invalidFormat }
            let label = Self.name(name, fallback: hubText("订阅", "Subscription"))
            guard let previous = self.library.subscriptions.first(where: { $0.id == id }) else { throw HubError.missingSource }
            let old = previous.source
            guard url != nil || old == nil || confirmsSourceRemoval else { throw HubError.invalidURL }
            let fetched: NetworkHubRequests.SubscriptionResponse?
            if let url, old != url || previous.userAgent != agent {
                guard !self.library.subscriptions.contains(where: { $0.source == url && $0.id != id }) else {
                    throw HubError.duplicateSource
                }
                fetched = try await self.subscriptionLoader(url, agent, nil)
                guard fetched?.parsed != nil else { throw HubError.httpFailure }
            } else { fetched = nil }
            try Task.checkCancellation()
            self.library = try await self.vault.update { library in
                guard let index = library.subscriptions.firstIndex(where: { $0.id == id }) else { throw HubError.missingSource }
                library.subscriptions[index].name = label
                library.subscriptions[index].source = url
                library.subscriptions[index].userAgent = url == nil && old != nil ? nil : agent
                library.subscriptions[index].enabled = enabled
                library.subscriptions[index].autoRefreshHours = url == nil ? nil : interval
                if let fetched, let parsed = fetched.parsed {
                    library.subscriptions[index].apply(parsed, quota: fetched.quota ?? HubQuota(header: nil), at: Date())
                    library.subscriptions[index].validators = fetched.validators
                    Self.recordImport(in: &library, parsed: parsed, kind: .refreshed)
                } else if url == nil, old != nil {
                    library.subscriptions[index].quota = HubQuota(header: nil)
                    library.subscriptions[index].validators = nil
                    library.subscriptions[index].updated = nil
                    library.subscriptions[index].lastAttempt = nil
                }
            }
            if (url == nil && old != nil) || fetched != nil {
                self.refreshFailures[id] = nil
                self.refreshSummary = nil
            }
            if let parsed = fetched?.parsed {
                // Origin follows the record's provenance stamp, not
                // the address just typed: an edited subscription is
                // user-provided even when it now points at the
                // built-in source (audit R2-04).
                self.announce(parsed, origin: (previous.hasPresetProvenance && HubPresetSubscription.isPresetSource(url)) ? .presetFreeSubscription : .userProvided)
            }
        }
    }

    func removeSubscription(_ id: UUID) {
        // The built-in free subscription is part of the app, not user
        // data: it cannot be deleted (and would be re-seeded on the
        // next open even if the stored entry went missing).
        if let target = library.subscriptions.first(where: { $0.id == id }),
           target.isPresetFreeSubscription {
            notice = hubText("紫序免费订阅是内置订阅，不能删除。",
                             "The built-in LilaShift free subscription cannot be deleted.")
            return
        }
        perform(hubText("保存变更", "Saving changes")) {
            self.library = try await self.vault.update { $0.subscriptions.removeAll { $0.id == id } }
            self.refreshFailures[id] = nil
            self.refreshSummary = nil
        }
    }

    func removeNodes(_ ids: Set<UUID>) {
        change { library in
            for index in library.subscriptions.indices { library.subscriptions[index].nodes.removeAll { ids.contains($0.id) } }
        }
    }

    @discardableResult
    func saveNode(
        id: UUID, name: String, group: String, favorite: Bool, configuration: String?, original: HubNode
    ) -> UUID? {
        perform(hubText("保存节点", "Saving node")) {
            var node = original
            if let configuration {
                let parsed = try await Self.parseSubscription { Data(configuration.utf8) }
                guard parsed.nodes.count == 1, parsed.rejected == 0, parsed.invalidReality == 0,
                      let replacement = parsed.nodes.first else { throw HubError.invalidNode }
                node = replacement
                node.id = id
            }
            node.customName = name.isEmpty ? nil : Self.name(name, fallback: original.name)
            node.group = group.isEmpty ? nil : Self.name(group, fallback: "")
            node.favorite = favorite
            let updated = node
            self.library = try await self.vault.update { library in
                for index in library.subscriptions.indices {
                    if let row = library.subscriptions[index].nodes.firstIndex(where: { $0.id == id }) {
                        var current = library.subscriptions[index].nodes[row]
                        guard current.configuration == original.configuration else { throw HubError.missingSource }
                        if configuration != nil {
                            current = updated
                        } else {
                            // Keep newer samples and source metadata received while editing.
                            current.customName = updated.customName
                            current.group = updated.group
                            current.favorite = updated.favorite
                        }
                        library.subscriptions[index].nodes[row] = current
                        return
                    }
                }
                throw HubError.missingSource
            }
        }
    }

    func probe(_ nodes: [HubNode]) {
        guard !nodes.isEmpty else { return }
        perform(hubText("测试服务器 TCP", "Measuring server TCP")) {
            let trace = CorePerformanceTrace.signposter
            let interval = trace.beginInterval("MeasureNodes", id: trace.makeSignpostID())
            defer { trace.endInterval("MeasureNodes", interval) }
            let targets = await Task.detached(priority: .userInitiated) { HubProbeTarget.group(nodes) }.value
            try Task.checkCancellation()
            let totalNodes = targets.reduce(0) { $0 + $1.nodeIDs.count }
            var measured = 0
            for start in stride(from: 0, to: targets.count, by: 128) {
                try Task.checkCancellation()
                let end = min(start + 128, targets.count)
                self.progress = "\(measured) / \(totalNodes)"
                let results = await HubWorkWindow.collect(targets[start..<end], limit: 8) { target in
                    let sample = try? await HubTCPProbe.run(host: target.host, port: target.port)
                    return (target, sample)
                }
                try Task.checkCancellation()
                var completed: [UUID: HubProbeSample] = [:]
                for (target, sample) in results {
                    guard let sample else { continue }
                    for id in target.nodeIDs {
                        var copy = sample
                        copy.id = UUID()
                        completed[id] = copy
                    }
                }
                measured += completed.count
                let total = !Task.isCancelled && end == targets.count && measured == totalNodes ? totalNodes : nil
                try await self.saveProbes(completed, total: total)
                try Task.checkCancellation()
                self.progress = "\(measured) / \(totalNodes)"
            }
        }
    }

    private func saveProbes(_ batch: [UUID: HubProbeSample], total: Int?) async throws {
        guard !batch.isEmpty else { return }
        library = try await vault.update { library in
            try Task.checkCancellation()
            for index in library.subscriptions.indices {
                for row in library.subscriptions[index].nodes.indices {
                    let id = library.subscriptions[index].nodes[row].id
                    guard let sample = batch[id] else { continue }
                    var samples = library.subscriptions[index].nodes[row].samples
                    samples.append(sample)
                    library.subscriptions[index].nodes[row].samples = Array(samples.suffix(24))
                }
            }
            if let total { library.record(.probeFinished, count: total) }
        }
    }

    func checkServices(_ services: [HubService], retry: Bool = false) {
        let throttled = lastServicesRun.map { Date().timeIntervalSince($0) < 10 } ?? false
        // An explicit retry after a failure, cancellation or network
        // change is not spam; it bypasses the anti-repeat throttle.
        let retryAllowed = retry && (serviceTracker.lastOutcomeFailed || serviceTracker.isStale)
        guard !throttled || retryAllowed else {
            notice = hubText("请间隔至少 10 秒再检测", "Wait at least 10 seconds between checks.")
            return
        }
        perform(hubText("检测公开服务", "Checking public services"), kind: .environment) {
            self.lastServicesRun = Date()
            let token = self.serviceTracker.begin(total: services.count)
            var anySuccess = false
            do {
                for service in services {
                    try Task.checkCancellation()
                    self.progress = self.serviceTracker.progressText
                    let result = try await NetworkHubRequests.check(service.endpoint)
                    // A network change superseded this run while the
                    // request was in flight: its result describes a
                    // network that no longer exists.
                    guard self.serviceTracker.isCurrent(token) else { throw CancellationError() }
                    self.serviceResults[service.id] = result
                    if result.code != nil { anySuccess = true }
                    self.serviceTracker.advance(token)
                    self.progress = self.serviceTracker.progressText
                    if self.serviceTracker.completedCount < services.count {
                        try await Task.sleep(for: .milliseconds(350))
                    }
                }
                self.serviceTracker.finish(token, succeeded: anySuccess)
                if !anySuccess {
                    self.notice = hubText("全部服务检测失败，已保留历史结果（如有）。可立即重试。",
                                          "All service checks failed; historical results are kept. You can retry now.")
                }
            } catch is CancellationError {
                if self.serviceTracker.isCurrent(token) { self.serviceTracker.cancel() }
                throw CancellationError()
            } catch {
                self.serviceTracker.finish(token, succeeded: anySuccess)
                throw error
            }
        }
    }

    func checkIP(retry: Bool = false) {
        let throttled = lastIPRun.map { Date().timeIntervalSince($0) < 10 } ?? false
        let retryAllowed = retry && (ipTracker.lastOutcomeFailed || ipTracker.isStale)
        guard !throttled || retryAllowed else {
            notice = hubText("请间隔至少 10 秒再检测", "Wait at least 10 seconds between checks.")
            return
        }
        perform(hubText("查询公网地址", "Checking public IP addresses"), kind: .environment) {
            let context = self.ipContext
            self.currentIPRun = context
            defer { self.currentIPRun = nil }
            self.lastIPRun = Date()
            let token = self.ipTracker.begin(total: 1)
            guard let v4 = URL(string: "https://api.ipify.org?format=json"),
                  let v6 = URL(string: "https://api6.ipify.org?format=json"),
                  let info = URL(string: "https://ipinfo.io/json") else {
                self.ipTracker.finish(token, succeeded: false)
                throw HubError.invalidURL
            }
            async let ipv4 = try? NetworkHubRequests.publicIP(v4, version: 4)
            async let ipv6 = try? NetworkHubRequests.publicIP(v6, version: 6)
            async let routing = try? NetworkHubRequests.publicIP(info, version: 4)
            do {
                try await self.showIP(ipv4: ipv4, ipv6: ipv6, routing: routing,
                                      context: context, token: token)
            } catch is CancellationError {
                if self.ipTracker.isCurrent(token) { self.ipTracker.cancel() }
                throw CancellationError()
            }
        }
    }

    /// Network path or VPN state changed. In-flight environment
    /// checks are cancelled and their late results rejected; shown
    /// results stay visible but are marked historical, and the
    /// anti-repeat throttle resets so the user can re-check the new
    /// network immediately.
    private func invalidateIP() {
        ipContext = UUID()
        serviceTracker.invalidateForNetworkChange()
        ipTracker.invalidateForNetworkChange()
        if currentOperationKind == .environment { task?.cancel() }
        lastIPRun = nil
        lastServicesRun = nil
    }

    private func showIP(
        ipv4: HubPublicIP?, ipv6: HubPublicIP?, routing: HubPublicIP?,
        context: UUID, token: Int
    ) throws {
        try Task.checkCancellation()
        guard ipContext == context, ipTracker.isCurrent(token) else {
            throw CancellationError()
        }
        guard ipv4 != nil || ipv6 != nil else {
            // Failure keeps the previous result as history; it does
            // not clear it or move the last-success time.
            ipTracker.finish(token, succeeded: false)
            throw HubError.unavailable
        }
        publicIPv4 = ipv4.flatMap { routing?.address == $0.address ? routing : $0 }
        publicIPv6 = ipv6
        ipTracker.advance(token)
        ipTracker.finish(token, succeeded: true)
        ipCheckedAt = ipTracker.lastSuccessAt
    }

    func clearEvents() { change { $0.events.removeAll() } }

    func clearLibrary() {
        perform(hubText("清除网络资料", "Erasing Network Hub data")) {
            self.discardBackupPreview()
            self.changingInbox = true
            self.stopInboxScan()
            defer {
                self.changingInbox = false
                self.findSharedConfiguration()
            }
            self.sharedConfiguration = nil
            self.sharedRoutedConfiguration = nil
            do { self.library = try await self.vault.clear() }
            catch {
                self.sharingUnavailable = true
                throw error
            }
            self.refreshFailures.removeAll()
            self.refreshSummary = nil
            NetworkHubLocalSettings.eraseRoutingSettings()
            UserDefaults.standard.removeObject(forKey: HubNodeListSettings.sortKey)
            await self.prepareSharedInbox()
            self.serviceResults = [:]
            self.serviceTracker.reset()
            self.ipTracker.reset()
            self.publicIPv4 = nil
            self.publicIPv6 = nil
            self.ipCheckedAt = nil
            self.pathChanges = []
            self.backupKey = nil
            self.cleanTemporaryExports()
            self.loaded = true
        }
    }

    func exportBackup() {
        perform(hubText("生成加密备份", "Creating encrypted backup")) {
            let backup = try await self.vault.backup()
            try self.writeExport(backup.data, filename: "LilaShift.lilanetbackup", kind: .encryptedBackup)
            self.backupKey = backup.recoveryKey
        }
    }

    func safetyCopies() async throws -> [NetworkHubVault.SafetyCopy] {
        try await vault.safetyCopies()
    }

    func removeSafetyCopy(_ copy: NetworkHubVault.SafetyCopy) {
        guard !busy else { return }
        if pendingRestore?.safetyCopy == copy { discardBackupPreview() }
        perform(LilaCopy.localized("删除本机安全副本", "Deleting local safety copy"), canCancel: false) {
            try await self.vault.deleteSafetyCopy(copy)
            self.notice = LilaCopy.localized("已删除所选安全副本。", "The selected safety copy was deleted.")
        }
    }

    func previewSafetyCopy(_ copy: NetworkHubVault.SafetyCopy) {
        beginPreview { vault in try await vault.prepareRestore(copy) }
    }

    func previewBackup(_ url: URL, recoveryKey: String) {
        beginPreview { vault in
            guard url.isFileURL else { throw HubError.invalidFormat }
            let reader = Task.detached(priority: .userInitiated) {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                return try NetworkHubVault.read(url, limit: NetworkHubVault.maxBackupBytes, cancellable: true)
            }
            let data = try await withTaskCancellationHandler(operation: { try await reader.value },
                                                            onCancel: { reader.cancel() })
            try Task.checkCancellation()
            return try await vault.prepareRestore(data, recoveryKey: recoveryKey)
        }
    }

    private func beginPreview(_ prepare: @escaping @MainActor (NetworkHubVault) async throws -> NetworkHubVault.PreparedRestore) {
        guard !busy else { return }
        pendingRestore = nil
        let ticket = UUID()
        restorePreviewTicket = ticket
        perform(hubText("检查加密备份", "Checking encrypted backup")) {
            defer { if self.restorePreviewTicket == ticket { self.restorePreviewTicket = nil } }
            let prepared = try await prepare(self.vault)
            try Task.checkCancellation()
            guard self.restorePreviewTicket == ticket else { return }
            self.pendingRestore = prepared
        }
    }

    func discardBackupPreview() {
        if restorePreviewTicket != nil { cancel() }
        restorePreviewTicket = nil
        pendingRestore = nil
    }

    func restorePreparedBackup() {
        guard !busy, let prepared = pendingRestore else { return }
        discardBackupPreview()
        perform(hubText("恢复加密备份", "Restoring encrypted backup"), canCancel: false) {
            do {
                self.library = try await self.vault.restore(prepared)
            } catch {
                // A failed restore may have observed a newer library or a
                // deletion. Discard derived counts until disk can be read.
                self.refreshFailures.removeAll()
                self.refreshSummary = nil
                self.loaded = false
                self.library = HubLibrary()
                try? await self.loadLocalLibrary()
                throw error
            }
            self.refreshFailures.removeAll()
            self.refreshSummary = nil
            self.loaded = true
            self.notice = hubText("网络资料已读取验证。未更改系统 VPN、DNS 或设备钥匙串设置。", "Network library read back. System VPN, DNS and device Keychain settings were not restored.")
        }
    }

    func exportNode(_ node: HubNode) {
        // The single-node export goes through the same
        // parser the import path uses, and the parsed result
        // must describe the same endpoint, before any file is
        // written: an export that cannot be re-imported, or
        // that points somewhere else, is a failed export, not
        // a file the user discovers is broken in another app.
        let text = node.export
        guard let parsed = try? HubSubscriptionParser.parse(Data(text.utf8)),
              parsed.nodes.contains(where: {
                  $0.host.lowercased() == node.host.lowercased() && $0.port == node.port
              }) else {
            self.error = hubText("导出校验失败：生成的文件无法重新导入或端点不一致，已取消导出。",
                                 "Export check failed: the generated file cannot be re-imported or its endpoint differs. Export cancelled.")
            return
        }
        do {
            try writeExport(Data(text.utf8), filename: "LilaShift-node." + node.format.fileExtension,
                            kind: .nodeConfiguration)
        } catch { self.error = HubError.storageFailure.userFacingMessage }
    }

    func exportDiagnostics() {
        // Do not serialize HubLibrary or arbitrary error text. Only dates,
        // known event identifiers and numeric counts leave the app.
        let events = library.events.reversed().map {
            "\($0.date.ISO8601Format())  \($0.kind.rawValue)" + ($0.count.map { "  \($0)" } ?? "")
        }
        do {
            try writeExport(Data(events.joined(separator: "\n").utf8), filename: "LilaShift-network-diagnostics.txt",
                            kind: .diagnostics)
        } catch { self.error = HubError.storageFailure.userFacingMessage }
    }

    func cleanExport() {
        if let url = protectedExport?.fileURL { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        protectedExport = nil
    }

    private var exportRoot: URL {
        URL.temporaryDirectory.appending(path: "LilaShiftNetworkHubExports", directoryHint: .isDirectory)
    }

    private func cleanTemporaryExports() {
        cleanExport()
        try? FileManager.default.removeItem(at: exportRoot)
    }

    private func writeExport(_ data: Data, filename: String, kind: HubPreparedExport.Kind) throws {
        cleanExport()
        let folder = exportRoot.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: filename)
        do { try data.write(to: file, options: [.atomic, .completeFileProtection]) }
        catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        protectedExport = HubPreparedExport(fileURL: file, kind: kind)
    }

    private func change(_ transaction: @escaping @Sendable (inout HubLibrary) throws -> Void) {
        perform(hubText("保存变更", "Saving changes")) { self.library = try await self.vault.update(transaction) }
    }

    @discardableResult
    private func perform(
        _ title: String, canCancel: Bool = true, refreshing: Bool = false,
        kind: OperationKind = .other,
        _ body: @escaping @MainActor () async throws -> Void
    ) -> UUID? {
        guard task == nil else { return nil }
        let operationID = UUID()
        currentOperationKind = kind
        isRefreshingSubscriptions = refreshing
        canCancelOperation = canCancel
        activity = title
        error = nil
        notice = nil
        task = Task {
            defer {
                self.task = nil
                self.currentOperationKind = .other
                self.activity = nil
                self.progress = nil
                self.canCancelOperation = true
                self.isRefreshingSubscriptions = false
            }
            do {
                // A canceled refresh must still publish its unfinished count,
                // even when canceled before the task's first scheduled turn.
                if !refreshing { try Task.checkCancellation() }
                try await body()
                self.canCancelOperation = false
                if self.isRefreshingSubscriptions {
                    guard self.refreshSummary?.outcome != .failed else { return }
                } else {
                    try Task.checkCancellation()
                }
                self.changeToken += 1
                self.lastSuccessfulOperationID = operationID
                await self.syncReminders(self.library.subscriptions)
            } catch is CancellationError {
                self.canCancelOperation = false
                if self.isRefreshingSubscriptions, let summary = self.refreshSummary, summary.cancelled {
                    self.notice = summary.title + " · " + summary.details
                    if summary.succeeded > 0 { await self.syncReminders(self.library.subscriptions) }
                } else {
                    self.notice = hubText("已取消", "Canceled")
                }
            } catch let error as URLError where error.code == .cancelled {
                self.notice = hubText("已取消", "Canceled")
            } catch {
                // Raw system errors may contain subscription URLs and tokens.
                self.error = NetworkHubModel.userMessage(error)
            }
        }
        return operationID
    }

    private func announce(_ parsed: HubParsedSubscription, origin: HubNodeOrigin = .userProvided) {
        var parts: [String] = []
        if parsed.rejected + parsed.invalidReality > 0 {
            parts.append(hubText("跳过不支持或无效的记录", "Unsupported or invalid entries skipped")
                + " · \(parsed.rejected) · Reality \(parsed.invalidReality)")
        }
        // A node can parse cleanly yet fail tunnel conversion; without
        // this check the user only finds out at connect time, on the
        // VPN page, with no hint which parameter is at fault. Run the
        // same conversion here and surface the first reason. The check
        // is a pure in-memory conversion per node, so cap the work for
        // very large subscriptions and say so when capped.
        let cap = 1_000
        let issues = parsed.nodes.prefix(cap).compactMap { HubTunnelConfiguration.conversionIssue(for: $0, origin: origin) }
        if !issues.isEmpty {
            let text = hubText("其中 \(issues.count) 个节点参数不受支持、暂时无法连接：\(issues[0])",
                               "\(issues.count) of the imported nodes cannot be connected yet: \(issues[0])")
            parts.append(text)
        }
        if parsed.nodes.count > cap {
            parts.append(hubText("共 \(parsed.nodes.count) 个节点，转换预检只查了前 \(cap) 个，其余节点的参数问题会在连接时才暴露。",
                                 "\(parsed.nodes.count) nodes in total; the conversion pre-check covered only the first \(cap), so parameter problems in the rest surface at connect time."))
        }
        let warned = parsed.nodes.prefix(cap).filter {
            !HubTunnelConfiguration.conversionWarnings(for: $0).isEmpty
        }.count
        if warned > 0 {
            parts.append(hubText("另有 \(warned) 个节点带有已忽略的不兼容字段（不影响连接，可在节点详情查看）",
                                 "\(warned) nodes carry ignored incompatible fields (connection unaffected; see node details)"))
        }
        // The scoped preset allowance is never silent either: nodes
        // let through with an unverified certificate are counted and
        // named here, and carry the full notice in node details.
        let noticed = parsed.nodes.prefix(cap).filter {
            !HubTunnelConfiguration.conversionNotices(for: $0, origin: origin).isEmpty
        }.count
        if noticed > 0 {
            parts.append(hubText("另有 \(noticed) 个节点使用自签证书，已按内置免费订阅策略放行，连接时不校验证书（可在节点详情查看）",
                                 "\(noticed) nodes use self-signed certificates and were allowed under the built-in free subscription policy without certificate verification (see node details)"))
        }
        if !parts.isEmpty { notice = parts.joined(separator: " ") }
    }

    nonisolated private static func recordImport(
        in library: inout HubLibrary, parsed: HubParsedSubscription, kind: HubEvent.Kind
    ) {
        library.record(kind, count: parsed.nodes.count)
        if parsed.rejected > 0 { library.record(.importsRejected, count: parsed.rejected) }
        if parsed.invalidReality > 0 { library.record(.invalidReality, count: parsed.invalidReality) }
    }

    private static func userMessage(_ error: Error) -> String {
        if let error = error as? NetworkHubVault.RestoreFailure {
            switch error {
            case .stalePreview:
                return LilaCopy.localized("预览后网络资料已变化。请重新选择备份并核对，原有修改已保留。",
                                          "The library changed after the preview. Your edits were kept. Choose the backup and review it again.")
            case .externalResultPreserved:
                return LilaCopy.localized("恢复期间网络资料被其他操作修改或删除。已保留该结果和恢复前的安全副本。",
                                          "Another operation changed or removed the library during restore. That result and the safety copy were kept.")
            case .previousLibraryVerified:
                return hubText("恢复未完成；已回滚并验证原网络资料。", "Restore did not complete. The previous library was restored and verified.")
            case .rollbackNotVerified:
                return hubText("未能验证回滚。恢复前的加密安全副本已保留。", "Rollback could not be verified. The encrypted pre-restore copy was retained.")
            }
        }
        if let error = error as? NetworkHubVault.RecoveryError {
            switch error {
            case .missingLibraryKey:
                return hubText("当前签名身份下找不到原网络资料密钥，现有资料未改动。", "The original library key is missing under this signing identity. The existing library was left intact.")
            case .invalidRecoveryKey:
                return hubText("请输入导出时提供的完整恢复密钥。", "Enter the complete recovery key supplied when the backup was exported.")
            case .truncatedBackup:
                return hubText("备份文件不完整，请重新选取原始导出文件。", "The backup file is incomplete. Select the original export again.")
            }
        }
        if let error = error as? HubError {
            if error == .invalidBackup {
                return hubText("备份无法验证：文件可能损坏，或恢复密钥与此备份不匹配。", "Backup verification failed. The file may be corrupt or the recovery key may not match.")
            }
            return error.userFacingMessage
        }
        if let error = error as? CocoaError, [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
            return LilaCopy.localized("所选文件已不存在，请重新选择。", "The selected file no longer exists. Choose it again.")
        }
        if let error = error as? URLError, error.code == .timedOut { return hubText("网络请求超时。", "The network request timed out.") }
        return error is URLError ? HubError.unavailable.userFacingMessage : HubError.storageFailure.userFacingMessage
    }

    private static func name(_ value: String, fallback: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : String(trimmed.prefix(100))
    }
}

/// Network Hub copy. Follows the in-app language selection (manual
/// choice included), not the bundle's preferred localizations:
/// reading `preferredLocalizations` meant a manual switch never
/// reached the Network tab. Traditional resolves through the
/// NetworkHub table; Simplified uses the inline Chinese source.
nonisolated func hubText(_ chinese: String, _ english: String, localizationKey: String? = nil) -> String {
    let language = LilaLanguage.selected
    if language.hasPrefix("zh-Hant") { return hubLocalized(localizationKey ?? english) }
    return language.hasPrefix("zh") ? chinese : english
}

private nonisolated func hubLocalized(_ english: String) -> String {
    LilaLanguage.localized(english, table: "NetworkHub")
}

extension HubError {
    nonisolated var userFacingMessage: String {
        hubLocalized(localizedDescription)
    }
}
