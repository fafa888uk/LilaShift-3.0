// SPDX-License-Identifier: GPL-3.0-only
// OTA 更新中心：面向界面的状态中枢（主线程 ObservableObject），
// 组合存储、客户端、下载器与资源引擎，提供检查更新、下载、
// 公告、历史、撤销列表、功能开关与资源同步的统一入口，并注册后台刷新。

import Foundation
import Combine
import BackgroundTasks

/// OTA 更新中心（单例，全部状态在主线程发布）。
@MainActor
final class OTAUpdateCenter: ObservableObject {
    /// 全局共享实例。
    static let shared = OTAUpdateCenter()

    /// 本地存储。
    let store: OTAStore
    private let client: OTAClient
    /// 安装包下载器。
    let downloader: OTADownloader
    private let resourceEngine: OTAResourceEngine

    /// 公告全量列表（未过滤），供标记已读/关闭后重算可见列表。
    private var allAnnouncements: [OTAAnnouncement] = []
    private var downloadManifest: OTAReleaseManifest?
    private var needsForcedCheck = false

    // MARK: - 发布状态

    /// 当前通道，修改时同步写入存储。
    @Published var channel: OTAChannel {
        didSet {
            store.channel = channel
            guard oldValue != channel else { return }
            latestManifest = nil
            updateStatus = nil
            lastError = nil
            history = []
            cancelDownload()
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
    /// 当前可见公告列表（已按规则过滤排序）。
    @Published private(set) var announcements: [OTAAnnouncement] = []
    /// 历史发布条目。
    @Published private(set) var history: [OTAHistoryEntry] = []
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
        OTASemanticVersion(currentVersionString) ?? OTASemanticVersion("0.0.0")!
    }

    /// 当前应用版本字符串。
    var currentVersionString: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    /// 当前应用构建号（取 CFBundleVersion，失败回退 0）。
    var currentBuild: Int {
        guard let raw = Bundle.main.infoDictionary?["CFBundleVersion"] as? String else { return 0 }
        return Int(raw) ?? 0
    }

    /// 未读公告数量。
    var unreadAnnouncementCount: Int {
        announcements.filter { OTAAnnouncementFilter.isUnread($0, store: store) }.count
    }

    // MARK: - 初始化

    init() {
        let store = OTAStore()
        self.store = store
        self.client = OTAClient(store: store)
        self.downloader = OTADownloader(store: store)
        self.resourceEngine = OTAResourceEngine(store: store, client: client)
        self.channel = store.channel
        self.lastCheckDate = store.lastCheckDate
        // 下载进度转发到发布属性；弱引用避免循环持有。
        downloader.onProgress = { [weak self] progress in
            Task { @MainActor [weak self] in
                guard let self, let manifest = self.downloadManifest, manifest.channel == self.channel else { return }
                self.downloadProgress = progress
            }
        }
    }

    // MARK: - 检查更新

    /// 检查更新主流程：
    /// 非强制时受节流间隔约束且已有清单则直接返回；
    /// 并发抓取撤销列表与历史（失败忽略），通道清单失败则记录错误返回；
    /// 成功后评估状态并记录检查时间，再并发刷新公告与功能开关（失败静默）。
    func checkForUpdates(force: Bool = false) async {
        if !force,
           let last = store.lastCheckDate,
           Date().timeIntervalSince(last) < OTAConfig.checkThrottleInterval,
           latestManifest != nil {
            return
        }
        if isChecking {
            needsForcedCheck = needsForcedCheck || force
            return
        }
        let requestedChannel = channel
        isChecking = true
        defer {
            isChecking = false
            if needsForcedCheck {
                needsForcedCheck = false
                Task { await checkForUpdates(force: true) }
            }
        }

        // 撤销列表与历史独立抓取，失败不阻断主流程。
        async let revokedTask: OTARevokedList? = try? client.fetchRevoked()
        async let historyTask: OTAReleaseHistory? = try? client.fetchHistory()
        if let revoked = await revokedTask {
            revokedList = revoked
        }
        if let historyDoc = await historyTask, requestedChannel == channel {
            history = historyDoc.entries(for: requestedChannel)
        }
        guard requestedChannel == channel else { return }

        let manifest: OTAReleaseManifest
        do {
            manifest = try await client.fetchChannelManifest(requestedChannel)
        } catch {
            guard requestedChannel == channel else { return }
            if case .httpStatus(404)? = error as? OTAError {
                lastError = AL("No update has been published to this Aurora channel.")
            } else {
                lastError = (error as? OTAError)?.errorDescription ?? AL("The update operation could not be completed.")
            }
            return
        }
        guard requestedChannel == channel else { return }
        if downloadManifest != manifest { downloadedFileURL = nil }
        latestManifest = manifest
        lastError = nil
        updateStatus = OTAUpdateEvaluator.evaluate(currentVersion: currentVersion,
                                                   currentBuild: currentBuild,
                                                   manifest: manifest,
                                                   installID: store.installID,
                                                   ignoredVersions: store.ignoredVersions)
        store.recordCheckNow()
        lastCheckDate = store.lastCheckDate

        // 公告与功能开关随后刷新，失败静默不影响更新结论。
        async let announcementsTask: [OTAAnnouncement]? = try? client.fetchAnnouncements()
        async let flagsTask: OTAFeatureFlagsDocument? = try? client.fetchFeatureFlags()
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

    /// 单独加载历史发布列表（失败静默）。
    /// 接口健康检测（供设置与诊断展示）：转发客户端探测结果。
    func endpointHealth() async -> [OTAEndpointHealth] {
        await client.checkEndpointHealth(channel: channel)
    }

    func loadHistory() async {
        let requestedChannel = channel
        if let document = try? await client.fetchHistory(), requestedChannel == channel {
            history = document.entries(for: requestedChannel)
        }
    }

    /// 忽略当前最新版本，并立即重算更新状态。
    func ignoreLatest() {
        guard let manifest = latestManifest else { return }
        store.ignore(version: manifest.version)
        updateStatus = OTAUpdateEvaluator.evaluate(currentVersion: currentVersion,
                                                   currentBuild: currentBuild,
                                                   manifest: manifest,
                                                   installID: store.installID,
                                                   ignoredVersions: store.ignoredVersions)
    }

    // MARK: - 下载

    /// 下载最新版本安装包：受“仅 Wi-Fi 下载”设置约束，
    /// 成功后记录文件地址，失败记录错误说明。
    func downloadLatest() async {
        guard case .updateAvailable? = updateStatus,
              let manifest = latestManifest, !isDownloading else { return }
        guard let url = URL(string: manifest.downloadURL) else {
            lastError = OTAError.invalidManifest("下载地址无效").errorDescription
            return
        }
        if store.wifiOnlyDownloads {
            let monitor = OTANetworkMonitor()
            let onWiFi = await monitor.isWiFiAvailable()
            guard latestManifest == manifest else { return }
            if !onWiFi {
                lastError = OTAError.notOnWiFi.errorDescription
                return
            }
        }
        guard !isDownloading, latestManifest == manifest else { return }
        isDownloading = true
        downloadedFileURL = nil
        downloadManifest = manifest
        downloadProgress = nil
        defer { isDownloading = false }
        do {
            let file = try await downloader.download(url: url,
                                                     expectedSize: manifest.fileSize,
                                                     expectedSHA256: manifest.sha256)
            try await acceptDownloadedPackage(file, manifest: manifest)
        } catch {
            guard downloadManifest == manifest, manifest.channel == channel else { return }
            lastError = (error as? OTAError)?.errorDescription ?? AL("The update operation could not be completed.")
        }
    }

    /// 暂停当前下载（继续下载走 resumeDownload）。
    func pauseDownload() {
        downloader.pause()
    }

    /// 继续此前暂停的下载。
    func resumeDownload() async {
        guard !isDownloading, let manifest = downloadManifest, manifest == latestManifest else { return }
        isDownloading = true
        defer { isDownloading = false }
        do {
            let file = try await downloader.resume()
            try await acceptDownloadedPackage(file, manifest: manifest)
        } catch {
            guard downloadManifest == manifest, manifest.channel == channel else { return }
            lastError = (error as? OTAError)?.errorDescription ?? AL("The update operation could not be completed.")
        }
    }

    /// 取消当前下载并清理进度状态。
    func cancelDownload() {
        downloadManifest = nil
        downloadedFileURL = nil
        downloader.cancel()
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
            if let list = try? await client.fetchRevoked() { revokedList = list }
            try await validatePackage(file, manifest: manifest)
            return downloadedFileURL == file ? file : nil
        } catch {
            if downloadedFileURL == file { downloadedFileURL = nil }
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
              revokedList?.revoked.contains(where: {
                  $0.version == manifest.version && $0.buildNumber == manifest.buildNumber
              }) != true else {
            throw OTAError.invalidManifest("安装包已撤销，或当前通道的清单已变更")
        }
    }

    // MARK: - 资源同步

    /// 刷新资源索引与本地同步记录、历史（索引抓取失败静默）。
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

    /// 注册后台刷新任务：触发时强制检查一次更新并续排下一次。
    static func registerBackgroundTasks() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: OTAConfig.backgroundRefreshIdentifier,
                                        using: nil) { task in
            let refreshTask = Task { @MainActor in
                await OTAUpdateCenter.shared.checkForUpdates(force: true)
                OTAUpdateCenter.scheduleBackgroundRefresh()
            }
            task.expirationHandler = {
                refreshTask.cancel()
            }
            Task {
                _ = await refreshTask.value
                task.setTaskCompleted(success: true)
            }
        }
    }

    /// 提交下一次后台刷新请求（最早 1 小时后）。
    static func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: OTAConfig.backgroundRefreshIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 3600)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// 应用启动入口：以分离任务异步检查更新，不阻塞启动流程。
    static func handleLaunch() {
        Task.detached {
            await OTAUpdateCenter.shared.checkForUpdates()
        }
    }
}
