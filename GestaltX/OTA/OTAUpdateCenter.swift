// SPDX-License-Identifier: GPL-3.0-only
// OTA 更新中心：面向界面的状态中枢（主线程 ObservableObject），
// 组合存储、客户端、下载器与资源引擎，提供检查更新、下载、
// 公告、历史、撤销列表、功能开关与资源同步的统一入口，并注册后台刷新。

import Foundation
import Combine
import BackgroundTasks
import SigningEngine

enum OTATransferPhase: Equatable {
    case idle, checkingNetwork, waitingForWiFi, downloading, pausing, paused
    case verifying, completed, failed, cancelled, interrupted, reconnecting

    var canResume: Bool { self == .paused || self == .waitingForWiFi || self == .interrupted }
    var allowsStart: Bool { self == .idle || self == .cancelled || self == .failed }
}

/// History is an optional display index, independent of update eligibility.
enum OTAHistoryLoadState: Equatable {
    case idle, loading, loaded, unavailable, incompatible, partial
}

/// OTA 更新中心（单例，全部状态在主线程发布）。
@MainActor
final class OTAUpdateCenter: ObservableObject {
    /// 全局共享实例。
    static let shared = OTAUpdateCenter()

    /// 本地存储。
    let store: OTAStore
    private let client: OTAClient
    /// 安装包下载器。
    private var transfers: [OTAChannel: OTADownloader] = [:]
    private var checkpoints: [OTAChannel: Checkpoint] = [:]

    struct Checkpoint {
        let manifest: OTAReleaseManifest
        let phase: OTATransferPhase
        let file: URL?
        let paused: Bool

        func matches(_ release: OTAReleaseManifest) -> Bool {
            guard release == manifest, !release.revoked else { return false }
            if phase == .completed {
                guard let file else { return false }
                return FileManager.default.fileExists(atPath: file.path)
            }
            return phase.canResume || phase == .failed
        }
    }

    var downloader: OTADownloader {
        if let existing = transfers[channel] { return existing }
        let lane = channel
        let instance = OTADownloader(store: store, channel: lane,
                                     variant: installedVariant ?? .aurora)
        instance.onProgress = { [weak self] progress in
            Task { @MainActor [weak self] in
                guard let self, self.channel == lane, self.transferPhase == .downloading,
                      self.downloadManifest?.channel == lane else { return }
                self.downloadProgress = progress
            }
        }
        transfers[lane] = instance
        return instance
    }
    private let resourceEngine: OTAResourceEngine

    /// 公告全量列表（未过滤），供标记已读/关闭后重算可见列表。
    private var allAnnouncements: [OTAAnnouncement] = []
    private var downloadManifest: OTAReleaseManifest?
    private var checkingChannel: OTAChannel?
    private var checkTask: Task<Void, Never>?
    private var pendingChannel: OTAChannel?
    private var historyTask: Task<Void, Never>?
    private var historyCache: (date: Date, document: OTAReleaseHistory)?
    @Published private(set) var ignoredBuilds: [String] = []

    // MARK: - 发布状态

    /// 当前通道，修改时同步写入存储。
    @Published var channel: OTAChannel {
        didSet {
            store.channel = channel
            guard oldValue != channel else { return }
            if self === Self.shared { LiveCenter.shared.changeChannel() }
            latestManifest = nil
            updateStatus = nil
            lastError = nil
            if let cached = historyCache {
                displayHistory(cached.document)
                if historyTask != nil { historyState = .loading }
            } else {
                history = []
            }
            lastCheckDate = store.lastCheckDate
            ignoredBuilds = store.ignoredBuilds
            if isDownloading {
                transfers[oldValue]?.cancel()
            } else if let manifest = downloadManifest, manifest.channel == oldValue {
                checkpoints[oldValue] = Checkpoint(manifest: manifest, phase: transferPhase,
                                                   file: downloadedFileURL, paused: hasPausedTransfer)
            }
            resetTransfer(to: .idle)
        }
    }
    /// 最近一次检查得到的最新版本清单。
    @Published private(set) var latestManifest: OTAReleaseManifest?
    /// 最近一次检查的评估结论。
    @Published private(set) var updateStatus: OTAUpdateStatus?
    /// 是否正在检查更新。
    @Published private(set) var isChecking = false
    /// 最近一次错误的可读说明（简体中文）。
    @Published private(set) var lastError: String?
    /// 最近一次成功检查时间。
    @Published private(set) var lastCheckDate: Date?
    /// 当前下载进度。
    @Published private(set) var downloadProgress: OTADownloadProgress?
    /// 已下载并校验通过的安装包地址。
    @Published private(set) var downloadedFileURL: URL?
    /// 是否正在下载。
    @Published private(set) var isDownloading = false
    @Published private(set) var transferPhase: OTATransferPhase = .idle
    private var transferID = UUID()
    private var hasPausedTransfer = false
    /// 当前可见公告列表（已按规则过滤排序）。
    @Published private(set) var announcements: [OTAAnnouncement] = []
    /// 历史发布条目。
    @Published private(set) var history: [OTAHistoryEntry] = []
    @Published private(set) var historyState: OTAHistoryLoadState = .idle
    /// 撤销版本列表。
    @Published private(set) var revokedList: OTARevokedList?
    /// 功能开关评估结果（key → 是否启用）。
    @Published private(set) var featureFlags: [String: Bool] = [:]
    /// 最近一次资源索引。
    @Published private(set) var resourceIndex: OTAResourceIndex?
    /// 各资源当前同步记录（资源 id → 记录）。
    @Published private(set) var resourceRecords: [String: OTAResourceSyncRecord] = [:]
    /// 资源同步历史。
    @Published private(set) var resourceHistory: [OTAResourceSyncRecord] = []

    // MARK: - 当前版本

    /// 当前应用版本（取 Bundle 的 CFBundleShortVersionString，失败回退 0.0.0）。
    var currentVersion: OTASemanticVersion {
        OTASemanticVersion(currentVersionString) ?? .zero
    }

    /// 当前应用版本字符串。
    var currentVersionString: String {
        LilaResources.marketingVersion ?? "0.0.0"
    }

    /// 当前应用构建号（取 CFBundleVersion，失败回退 0）。
    var currentBuild: Int {
        LilaResources.buildNumber.flatMap(Int.init) ?? 0
    }

    /// 未读公告数量。
    var unreadAnnouncementCount: Int {
        announcements.filter { OTAAnnouncementFilter.isUnread($0, store: store) }.count
    }

    // MARK: - 初始化

    /// 当前安装包型来源（测试可注入）；正式路径读已安装包
    /// 的组件清单判定，见 `detectInstalledVariant`。
    private let installedVariantProvider: () -> OTAPackageVariant?

    /// 当前安装包的真实包型；无法识别时为 nil，更新检查
    /// 失败关闭，绝不猜测包型去下载。
    var installedVariant: OTAPackageVariant? { installedVariantProvider() }

    /// 包型判定只看包内结构，不看 Bundle ID：用户用全能签
    /// 等工具改包名签名后标识全变，旧判定（BundleSigner
    /// 严格清单 + 发布包名守卫）必然失效并暂停检查。
    /// 规则：PlugIns 里存在 PacketTunnel 扩展（扩展点
    /// com.apple.networkextension.packet-tunnel）即 Full，
    /// 否则 Free。扩展点读不到时按扩展名/可执行名兜底。
    nonisolated static func detectInstalledVariant(
        bundleURL: URL = Bundle.main.bundleURL) -> OTAPackageVariant? {
        let plugins = bundleURL.appendingPathComponent("PlugIns", isDirectory: true)
        let appexes = (try? FileManager.default.contentsOfDirectory(
            at: plugins, includingPropertiesForKeys: nil)) ?? []
        for appex in appexes where appex.pathExtension == "appex" {
            if let info = Bundle(url: appex)?.infoDictionary,
               let extensionInfo = info["NSExtension"] as? [String: Any],
               let point = extensionInfo["NSExtensionPointIdentifier"] as? String,
               point == "com.apple.networkextension.packet-tunnel" {
                return .full
            }
            let name = appex.deletingPathExtension().lastPathComponent.lowercased()
            if name.contains("packettunnel") || name.contains("tunnel") {
                return .full
            }
        }
        return .free
    }

    init(store: OTAStore = OTAStore(),
         installedVariantProvider: (() -> OTAPackageVariant?)? = nil) {
        self.store = store
        self.client = OTAClient(store: store)
        self.resourceEngine = OTAResourceEngine(store: store, client: client)
        self.installedVariantProvider = installedVariantProvider
            ?? { Self.detectInstalledVariant() }
        store.packageVariant = self.installedVariantProvider()
        self.channel = store.channel
        self.lastCheckDate = store.lastCheckDate
        self.ignoredBuilds = store.ignoredBuilds
    }

    // MARK: - 检查更新

    func setAutomaticChecks(_ enabled: Bool) {
        objectWillChange.send()
        store.autoCheckEnabled = enabled
        if enabled {
            Self.scheduleBackgroundRefresh()
        } else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: OTAConfig.backgroundRefreshIdentifier)
        }
    }

    /// Only explicit actions pass force. Concurrent requests share
    /// the in-flight check and wait for it: returning early made
    /// the launch prompt read a stale/nil manifest and never
    /// present (57000002 audit). A forced request for another
    /// channel queues one follow-up check, also awaited here.
    func checkForUpdates(force: Bool = false) async {
        guard store.allowsCheck(manual: force), !Task.isCancelled else { return }
        if isChecking {
            if force, checkingChannel != channel { pendingChannel = channel }
            await checkTask?.value
            // A queued follow-up for the current channel may have
            // started in the previous check's defer; wait for it
            // too so callers always read the settled state.
            if isChecking, checkingChannel == channel {
                await checkTask?.value
            }
            return
        }
        if !force, latestManifest != nil, let last = store.lastCheckDate,
           Date().timeIntervalSince(last) < OTAConfig.checkThrottleInterval { return }
        // Claim the check synchronously so a concurrent caller
        // always sees isChecking and waits on checkTask.
        isChecking = true
        checkingChannel = channel
        let task = Task { @MainActor in await self.performCheck() }
        checkTask = task
        await task.value
        if checkTask == task { checkTask = nil }
    }

    private func performCheck() async {
        FeatureReadings.shared.clear("extra.otaUpdateCenter")
        let requestedChannel = channel
        checkingChannel = requestedChannel
        isChecking = true
        defer {
            isChecking = false
            checkingChannel = nil
            let next = pendingChannel
            pendingChannel = nil
            if next == channel {
                Task { if next == channel { await checkForUpdates(force: true) } }
            }
        }
        guard let installed = installedVariant else {
            // 包型无法识别时失败关闭：宁可不提示更新，也不
            // 猜测包型下载可能装不上的包。
            guard requestedChannel == channel else { return }
            cancelDownload()
            latestManifest = nil
            updateStatus = nil
            lastError = LilaCopy.localized(
                "无法识别当前安装包类型（Free / Full），已暂停更新检查，避免下载错误包型。",
                "The installed package type (Free / Full) could not be identified, so update checks are paused to avoid downloading the wrong package.")
            return
        }
        let manifest: OTAReleaseManifest
        do {
            manifest = try await client.fetchChannelManifest(
                requestedChannel, installedVariant: installed)
        } catch {
            guard requestedChannel == channel else { return }
            cancelDownload()
            latestManifest = nil
            updateStatus = nil
            FeatureReadings.shared.record("extra.otaUpdateCenter", AL("Failed"), .failed)
            if case .httpStatus(404)? = error as? OTAError {
                lastError = AL("No update has been published to this Aurora channel.")
            } else {
                lastError = (error as? OTAError)?.errorDescription ?? AL("The update operation could not be completed.")
            }
            return
        }
        let revocations = await client.latestRevocations
        guard requestedChannel == channel, !Task.isCancelled else { return }
        revokedList = revocations
        if let existing = downloadManifest, existing != manifest { cancelDownload() }
        latestManifest = manifest
        lastError = nil
        reevaluate()
        if let saved = checkpoints.removeValue(forKey: channel) {
            if case .updateAvailable? = updateStatus, saved.matches(manifest) {
                downloadManifest = manifest
                hasPausedTransfer = saved.paused
                transferPhase = saved.phase
                downloadedFileURL = saved.file
            } else {
                transfers[channel]?.cancel()
            }
        }
        store.recordCheckNow()
        lastCheckDate = store.lastCheckDate

        Task { await refreshSupplementaryData() }
    }

    private func refreshSupplementaryData() async {
        async let load: Void = loadHistory()
        async let announcementsTask: [OTAAnnouncement]? = try? client.fetchAnnouncements()
        async let flagsTask: OTAFeatureFlagsDocument? = try? client.fetchFeatureFlags()
        await load
        if let fetched = await announcementsTask {
            allAnnouncements = fetched
            announcements = OTAAnnouncementFilter.visible(fetched, store: store)
        }
        if let flagsDoc = await flagsTask {
            featureFlags = OTAFeatureFlagEvaluator.evaluateAll(flagsDoc,
                                                               deviceIOS: OTACompatibility.deviceVersion,
                                                               clientVersion: currentVersion,
                                                               installID: store.installID)
        }
    }

    /// 接口健康检测（供设置与诊断展示）：转发客户端探测结果。
    func endpointHealth() async -> [OTAEndpointHealth] {
        await client.checkEndpointHealth(channel: channel,
                                         variant: installedVariant ?? .aurora)
    }

    func loadHistory(force: Bool = false) async {
        await loadHistory(force: force) { [client] in try await client.fetchHistory() }
    }

    /// Coalesce simultaneous requests from the update check and the view.
    /// Await presentation of the result, not just the network response.
    func loadHistory(force: Bool, fetch: @escaping @MainActor () async throws -> OTAReleaseHistory) async {
        if let task = historyTask { await task.value; return }
        guard !Task.isCancelled else { return }
        if !force, let cached = historyCache, Date().timeIntervalSince(cached.date) < 300,
           historyState == .loaded {
            displayHistory(cached.document)
            return
        }
        historyState = .loading
        let task = Task { @MainActor in
            defer { self.historyTask = nil }
            do {
                let document = try await fetch()
                guard document.schemaVersion == nil || document.schemaVersion == 1 else {
                    self.historyState = .incompatible
                    return
                }
                self.historyCache = (Date(), document)
                self.displayHistory(document)
            } catch {
                self.historyState = .unavailable
            }
        }
        historyTask = task
        await task.value
    }

    private func displayHistory(_ document: OTAReleaseHistory) {
        let variant = installedVariant
        var seen = Set<String>()
        history = document.entries(for: channel, variant: variant)
            .filter { seen.insert($0.id).inserted }
        // 期望条数按同一包型隔离口径计算，其他包型的记录
        // 不算缺失；同构建号 Free/Full 各自成条不去重。
        let expected = document.releases.filter { entry in
            entry.channel == self.channel
                && (variant.map { entry.effectiveVariant.accepts(installed: $0) } ?? true)
        }.count
        historyState = history.count == expected ? .loaded : .partial
    }

    func ignoreLatest() {
        guard let manifest = latestManifest else { return }
        store.ignoreBuild(manifest)
        reevaluate()
    }

    func restoreIgnoredBuild(_ label: String) {
        store.restoreBuild(label)
        reevaluate()
    }

    private func reevaluate() {
        FeatureReadings.shared.clear("extra.otaUpdateCenter")
        ignoredBuilds = store.ignoredBuilds
        guard let manifest = latestManifest else { return }
        if revokedList?.revoked.contains(where: { $0.applies(to: manifest) }) == true {
            updateStatus = .revokedWarning
            cancelDownload()
            return
        }
        updateStatus = OTAUpdateEvaluator.evaluate(currentVersion: currentVersion, currentBuild: currentBuild,
            manifest: manifest, installID: store.installID, ignoredVersions: store.ignoredVersions(matching: manifest),
            installedVariant: installedVariant)
        if case .updateAvailable? = updateStatus {
            FeatureReadings.shared.record("extra.otaUpdateCenter", AL("Update Available"), .updateAvailable)
        } else if case .upToDate? = updateStatus {
            FeatureReadings.shared.record("extra.otaUpdateCenter", AL("Up to Date"), .enabled)
        }
    }

    // MARK: - 下载

    func setWiFiOnly(_ enabled: Bool) {
        guard enabled != store.wifiOnlyDownloads else { return }
        objectWillChange.send()
        store.wifiOnlyDownloads = enabled
        if isDownloading || transferPhase.canResume { cancelDownload() }
        checkpoints = checkpoints.filter { $0.value.phase == .completed }
        for instance in transfers.values { instance.applyPolicyChange() }
    }

    func downloadLatest() async {
        // "Update now" on a paused / waiting-for-Wi-Fi / interrupted
        // transfer resumes it instead of silently doing nothing.
        if transferPhase.canResume {
            await resumeDownload()
            return
        }
        guard transferPhase.allowsStart else { return }
        await transfer(resuming: false)
    }

    func resumeDownload() async {
        guard transferPhase.canResume else { return }
        await transfer(resuming: hasPausedTransfer)
    }

    private func transfer(resuming: Bool) async {
        guard case .updateAvailable? = updateStatus, !isDownloading,
              let manifest = latestManifest, let url = URL(string: manifest.downloadURL),
              !resuming || downloadManifest == manifest else { return }
        let token = UUID()
        transferID = token
        isDownloading = true
        defer { if token == transferID { isDownloading = false } }
        lastError = nil
        downloadManifest = manifest
        transferPhase = transferPhase == .interrupted ? .reconnecting : .checkingNetwork
        if store.wifiOnlyDownloads {
            let available = await OTANetworkMonitor().isWiFiAvailable()
            guard token == transferID else { return }
            guard available else {
                transferPhase = .waitingForWiFi
                return
            }
        }
        guard latestManifest == manifest, !Task.isCancelled else { cancelDownload(); return }
        if !resuming { downloadProgress = nil }
        transferPhase = .downloading
        hasPausedTransfer = false
        do {
            let file: URL
            if resuming {
                file = try await downloader.resume()
            } else {
                file = try await downloader.download(url: url, expectedSize: manifest.fileSize,
                                                      expectedSHA256: manifest.sha256)
            }
            guard token == transferID else {
                try? FileManager.default.removeItem(at: file)
                return
            }
            transferPhase = .verifying
            try await acceptDownloadedPackage(file, manifest: manifest)
            guard token == transferID else { return }
            downloadProgress = nil
            transferPhase = .completed
        } catch {
            guard token == transferID else { return }
            if transferPhase == .pausing, case .cancelled? = error as? OTAError {
                hasPausedTransfer = true
                transferPhase = .paused
                return
            }
            downloadProgress = nil
            if case .network(_)? = error as? OTAError {
                transferPhase = .interrupted
                lastError = AL("Download interrupted. Check your connection and try again.")
                return
            }
            transferPhase = .failed
            lastError = (error as? OTAError)?.errorDescription ?? AL("The update operation could not be completed.")
        }
    }

    func pauseDownload() {
        guard transferPhase == .downloading else { return }
        transferPhase = .pausing
        downloader.pause()
    }

    func cancelDownload() {
        checkpoints[channel] = nil
        transfers[channel]?.cancel()
        resetTransfer(to: downloadManifest == nil ? .idle : .cancelled)
    }

    private func resetTransfer(to phase: OTATransferPhase) {
        transferID = UUID()
        isDownloading = false
        hasPausedTransfer = false
        transferPhase = phase
        downloadManifest = nil
        downloadedFileURL = nil
        downloadProgress = nil
    }

    private func acceptDownloadedPackage(_ file: URL, manifest: OTAReleaseManifest) async throws {
        do {
            try await validatePackage(file, manifest: manifest)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
        downloadedFileURL = file
        lastError = nil
    }

    /// Check the same local bytes again before exposing the URL to the share sheet.
    func packageForInstaller() async -> URL? {
        guard let file = downloadedFileURL, let manifest = downloadManifest else { return nil }
        do {
            try await client.verifyReleaseSignature(manifest)
            if let list = await client.latestRevocations { revokedList = list }
            try await validatePackage(file, manifest: manifest)
            return downloadedFileURL == file ? file : nil
        } catch {
            if downloadedFileURL == file { downloadedFileURL = nil; transferPhase = .failed }
            lastError = (error as? OTAError)?.errorDescription ?? AL("The update operation could not be completed.")
            return nil
        }
    }

    private func validatePackage(_ file: URL, manifest: OTAReleaseManifest) async throws {
        try await Task.detached(priority: .utility) {
            try OTADownloader.validatePackage(file, against: manifest)
        }.value
        guard downloadManifest == manifest, latestManifest == manifest,
              manifest.channel == channel,
              !manifest.revoked,
              revokedList?.revoked.contains(where: { $0.applies(to: manifest) }) != true else {
            throw OTAError.invalidManifest(LilaCopy.localized("安装包已撤销，或当前通道的清单已变更", "The package was revoked, or the current channel manifest changed"))
        }
    }

    // MARK: - 资源同步

    /// 刷新资源索引与本地同步记录、历史（索引抓取失败静默）。
    func liveRevocations() async -> Set<String> {
        let revoked = await client.latestRevocations
        return Set(revoked?.revokedKeyIDs ?? [])
    }

    func refreshResources() async {
        if let index = try? await client.fetchResourceIndex() {
            resourceIndex = index
            var records: [String: OTAResourceSyncRecord] = [:]
            for entry in index.resources {
                if let record = await resourceEngine.record(for: entry.id) {
                    records[entry.id] = record
                }
            }
            resourceRecords = records
        }
        resourceHistory = await resourceEngine.history()
    }

    /// 按当前索引同步全部资源，完成后刷新记录与历史。
    func syncResources() async {
        if resourceIndex == nil {
            await refreshResources()
        }
        guard let index = resourceIndex else { return }
        _ = await resourceEngine.sync(index: index, clientVersion: currentVersion)
        var records: [String: OTAResourceSyncRecord] = [:]
        for entry in index.resources {
            if let record = await resourceEngine.record(for: entry.id) {
                records[entry.id] = record
            }
        }
        resourceRecords = records
        resourceHistory = await resourceEngine.history()
    }

    /// 回滚指定资源到上一版本，随后刷新记录。
    func rollbackResource(_ entry: OTAResourceEntry) async {
        try? await resourceEngine.rollback(id: entry.id)
        if let record = await resourceEngine.record(for: entry.id) {
            resourceRecords[entry.id] = record
        } else {
            resourceRecords[entry.id] = nil
        }
        resourceHistory = await resourceEngine.history()
    }

    /// 把指定资源恢复为出厂默认，随后刷新记录。
    func restoreDefaultResource(_ entry: OTAResourceEntry) async {
        try? await resourceEngine.restoreDefault(id: entry.id)
        resourceRecords[entry.id] = nil
        resourceHistory = await resourceEngine.history()
    }

    // MARK: - 公告操作

    /// 下一条应弹窗的公告（未读且未弹过的第一条），无则 nil。
    var popupAnnouncement: OTAAnnouncement? {
        OTAAnnouncementFilter.popupCandidate(allAnnouncements, store: store)
    }

    private var announcementsRefreshInFlight = false

    /// 独立拉取公告供弹窗与消息中心使用，不依赖更新检查
    /// 是否成功：离线或拉取失败静默保留现有列表，不弹窗
    /// 不报错。并发调用合并为一次拉取。
    func refreshAnnouncements() async {
        guard !announcementsRefreshInFlight else { return }
        announcementsRefreshInFlight = true
        defer { announcementsRefreshInFlight = false }
        guard let fetched = try? await client.fetchAnnouncements() else { return }
        allAnnouncements = fetched
        announcements = OTAAnnouncementFilter.visible(fetched, store: store)
    }

    /// 关掉公告弹窗：记已弹与已读，同一公告不再弹；
    /// 还有下一条未读公告时由弹窗层接着弹。
    func closeAnnouncementPopup(_ a: OTAAnnouncement) {
        store.markAnnouncementPopupClosed(id: a.id)
        announcements = OTAAnnouncementFilter.visible(allAnnouncements, store: store)
    }

    /// 标记公告已读。
    func markAnnouncementRead(_ a: OTAAnnouncement) {
        store.markAnnouncementRead(id: a.id)
        announcements = OTAAnnouncementFilter.visible(allAnnouncements, store: store)
    }

    /// 关闭公告并重算可见列表（critical 级别仍会保留显示）。
    func dismissAnnouncement(_ a: OTAAnnouncement) {
        store.markAnnouncementDismissed(id: a.id)
        announcements = OTAAnnouncementFilter.visible(allAnnouncements, store: store)
    }

    /// 把公告设为不再提醒并重算可见列表。
    func silenceAnnouncement(_ a: OTAAnnouncement) {
        store.markAnnouncementSilenced(id: a.id)
        announcements = OTAAnnouncementFilter.visible(allAnnouncements, store: store)
    }

    // MARK: - 后台刷新

    /// 注册后台刷新任务：遵守自动检查设置及节流间隔。
    static func registerBackgroundTasks() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: OTAConfig.backgroundRefreshIdentifier,
                                        using: nil) { task in
            let refreshTask = Task { @MainActor in
                let center = OTAUpdateCenter.shared
                if center.store.autoCheckEnabled { await center.checkForUpdates() }
                await LiveCenter.shared.scheduled()
                OTAUpdateCenter.scheduleBackgroundRefresh()
                return !Task.isCancelled && center.lastError == nil
            }
            task.expirationHandler = {
                refreshTask.cancel()
            }
            Task {
                let success = await refreshTask.value
                task.setTaskCompleted(success: success)
            }
        }
    }

    /// 提交下一次后台刷新请求（最早 1 小时后）。
    static func scheduleBackgroundRefresh() {
        guard shared.store.autoCheckEnabled || LiveCenter.shared.automatic else { return }
        let request = BGAppRefreshTaskRequest(identifier: OTAConfig.backgroundRefreshIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 3600)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// 应用启动入口：以分离任务异步检查更新，不阻塞启动流程。
    static func handleLaunch() {
        scheduleBackgroundRefresh()
        guard shared.store.autoCheckEnabled else { return }
        Task {
            await OTAUpdateCenter.shared.checkForUpdates()
        }
    }
}
