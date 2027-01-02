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

    /// 检查点持久化用的稳定名称（与 OTATransferCheckpoint.phase 对应）。
    var persistedName: String {
        switch self {
        case .idle: return "idle"
        case .checkingNetwork: return "checkingNetwork"
        case .waitingForWiFi: return "waitingForWiFi"
        case .downloading: return "downloading"
        case .pausing: return "pausing"
        case .paused: return "paused"
        case .verifying: return "verifying"
        case .completed: return "completed"
        case .failed: return "failed"
        case .cancelled: return "cancelled"
        case .interrupted: return "interrupted"
        case .reconnecting: return "reconnecting"
        }
    }

    init?(persistedName: String) {
        switch persistedName {
        case "idle": self = .idle
        case "checkingNetwork": self = .checkingNetwork
        case "waitingForWiFi": self = .waitingForWiFi
        case "downloading": self = .downloading
        case "pausing": self = .pausing
        case "paused": self = .paused
        case "verifying": self = .verifying
        case "completed": self = .completed
        case "failed": self = .failed
        case "cancelled": self = .cancelled
        case "interrupted": self = .interrupted
        case "reconnecting": self = .reconnecting
        default: return nil
        }
    }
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
    /// 孤儿任务下完但本通道清单尚未核对（刚启动、还没检查）
    /// 时先扣下的完成文件；检查恢复出同一清单后立即按
    /// 清单复验收尾，核对不上则删除，不长期占盘。
    private var pendingOrphanFiles: [OTAChannel: URL] = [:]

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
                guard let self, self.channel == lane,
                      self.transferPhase == .downloading || self.transferPhase == .interrupted,
                      self.downloadManifest?.channel == lane else { return }
                // 认领回来的孤儿任务在恢复态下先把阶段推进到
                // 下载中，进度才有地方落；普通下载与原来一致。
                if self.transferPhase == .interrupted { self.transferPhase = .downloading }
                self.downloadProgress = progress
            }
        }
        instance.onOrphanedCompletion = { [weak self] file in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.acceptOrphanedDownload(file, lane: lane)
            }
        }
        instance.onOrphanedFailure = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.channel == lane, !self.isDownloading else { return }
                if self.transferPhase == .pausing {
                    // 认领态下暂停：没有 transfer() 在等结果，
                    // 由这里把阶段落到已暂停（续传数据已由
                    // 下载器保存，继续时走 resume）。
                    self.hasPausedTransfer = true
                    self.downloadProgress = nil
                    self.transferPhase = .paused
                    self.persistCheckpoint()
                    return
                }
                guard self.transferPhase == .downloading || self.transferPhase == .interrupted
                else { return }
                // 认领的任务没能下完：落回可续传态并落盘，
                // 用户回来能看到「继续」，而不是假下载中。
                self.downloadProgress = nil
                self.transferPhase = .interrupted
                self.persistCheckpoint()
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
                // 下载中切通道：先落盘「已暂停」检查点，再让旧
                // 通道下载器按暂停语义停（cancel 会连续传数据
                // 一起删，pause 才保得住）。回到旧通道检查到
                // 同一清单时检查点恢复成可继续态，接着下，
                // 而不是整包重来。等待中的 transfer() 靠
                // transferID 令牌守卫静默退出，不会误清检查点。
                if let manifest = downloadManifest, manifest.channel == oldValue {
                    checkpoints[oldValue] = Checkpoint(manifest: manifest, phase: .paused,
                                                       file: nil, paused: true)
                    persistCheckpoint(manifest: manifest, phase: .paused,
                                      file: nil, paused: true)
                }
                transfers[oldValue]?.pause()
            } else if let manifest = downloadManifest, manifest.channel == oldValue {
                checkpoints[oldValue] = Checkpoint(manifest: manifest, phase: transferPhase,
                                                   file: downloadedFileURL, paused: hasPausedTransfer)
                persistCheckpoint(manifest: manifest, phase: transferPhase,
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

    /// The structured reason the pre-download material gate
    /// last rejected an update with (nil when it passed or
    /// has not run). The update pages read this to show the
    /// direct-install fallback next to the rejection text.
    @Published private(set) var lastHandoffRejection: OTAUpdateHandoffError?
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

    /// 远程开关是否放行某个功能面（键见 OTAFeatureFlagKey）。
    /// 评估结果缺失该键时默认放行，口径见 OTAFeatureGate。
    func remoteFeatureEnabled(_ key: String) -> Bool {
        OTAFeatureGate.isEnabled(featureFlags, key: key)
    }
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
        // PlugIns 目录本身读不到（不存在/不可读）时包型无从
        // 判定：返回 nil 让检查走失败关闭分支，绝不把「读
        // 不到」当成「没有隧道扩展」误判 Free 去下错包型。
        guard let appexes = try? FileManager.default.contentsOfDirectory(
            at: plugins, includingPropertiesForKeys: nil) else { return nil }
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
        restorePersistedCheckpoint()
        performStartupHousekeeping()
    }

    /// 启动清扫（审计 stability #5）：清掉无主的
    /// pending-*.ipa 残留，并真正跑一次按天清理——
    /// cleanupDownloads 此前定义了却无人调用。仍被任一
    /// 传输检查点引用的文件一律保留：那是用户下好等着
    /// 安装的包，不是残留。
    private func performStartupHousekeeping() {
        var referenced = Set<String>()
        for lane in OTAChannel.allCases {
            for variant in OTAPackageVariant.allCases {
                if let path = store.transferCheckpoint(channel: lane, variant: variant)?.filePath {
                    referenced.insert(path)
                }
            }
        }
        store.sweepOrphanedPendingDownloads(referencedPaths: referenced,
                                            olderThan: 24 * 3600)
        store.cleanupDownloads(olderThanDays: 7, excluding: referenced)
    }

    // MARK: - 传输检查点（落盘/恢复/认领）

    /// 把当前传输状态落盘。只在已有目标清单时有意义；
    /// 终态与活动态都如实记，恢复策略在恢复端判定。
    private func persistCheckpoint() {
        guard let manifest = downloadManifest else { return }
        persistCheckpoint(manifest: manifest, phase: transferPhase,
                          file: downloadedFileURL, paused: hasPausedTransfer)
    }

    private func persistCheckpoint(manifest: OTAReleaseManifest, phase: OTATransferPhase,
                                   file: URL?, paused: Bool) {
        store.saveTransferCheckpoint(OTATransferCheckpoint(
            channel: manifest.channel, variant: manifest.effectiveVariant,
            manifest: manifest, phase: phase.persistedName,
            filePath: file?.path, paused: paused, savedAt: Date()))
    }

    /// 清掉某通道全部包型的落盘检查点。
    private func clearPersistedCheckpoint(for lane: OTAChannel) {
        store.clearTransferCheckpoints(channel: lane)
    }

    /// 启动恢复：把落盘检查点接回内存状态。
    /// 恢复策略（与需求口径一致）：
    /// - completed：文件还在才恢复为已完成，文件没了整条作废；
    /// - paused / waitingForWiFi：原样恢复为可继续态；
    /// - 传输中途（downloading 等活动态，以及上次已落为
    ///   interrupted 的检查点）：进程是被打断的，
    ///   一律落为 interrupted 并尝试认领后台任务——任务还在
    ///   就接着下，只剩续传数据就等用户点继续，都没有则
    ///   继续时整包重下，状态本身不再凭空消失；
    /// - failed / cancelled / idle：终态不跨进程复活，清除。
    /// 清单被撤销或与当前通道对不上时同样作废。
    private func restorePersistedCheckpoint() {
        guard let variant = installedVariant else { return }
        let lane = channel
        guard let saved = store.transferCheckpoint(channel: lane, variant: variant) else { return }
        let manifest = saved.manifest
        guard manifest.channel == lane, !manifest.revoked,
              let phase = OTATransferPhase(persistedName: saved.phase) else {
            clearPersistedCheckpoint(for: lane)
            return
        }
        switch phase {
        case .completed:
            guard let path = saved.filePath,
                  FileManager.default.fileExists(atPath: path) else {
                clearPersistedCheckpoint(for: lane)
                return
            }
            downloadManifest = manifest
            downloadedFileURL = URL(fileURLWithPath: path)
            hasPausedTransfer = false
            transferPhase = .completed
        case .paused, .waitingForWiFi:
            checkpoints[lane] = Checkpoint(manifest: manifest, phase: phase,
                                           file: nil, paused: saved.paused)
            downloadManifest = manifest
            hasPausedTransfer = saved.paused
            transferPhase = phase
        case .downloading, .checkingNetwork, .reconnecting, .pausing, .verifying, .interrupted:
            checkpoints[lane] = Checkpoint(manifest: manifest, phase: .interrupted,
                                           file: nil, paused: saved.paused)
            downloadManifest = manifest
            hasPausedTransfer = saved.paused
            transferPhase = .interrupted
            reclaimTransfer(for: manifest)
        case .failed, .cancelled, .idle:
            clearPersistedCheckpoint(for: lane)
        }
    }

    /// 让本通道下载器认领上一进程留下的在途后台任务，
    /// 并沿用清单的地址与校验标准。
    private func reclaimTransfer(for manifest: OTAReleaseManifest) {
        guard let url = URL(string: manifest.downloadURL) else { return }
        downloader.reclaimInFlight(matching: url, expectedSize: manifest.fileSize,
                                   expectedSHA256: manifest.sha256)
    }

    /// 孤儿任务下完后的收尾：文件先扣下，待本通道清单
    /// 确认（恢复出的下载清单或刚检查到的最新清单）后按
    /// 与正常下载完全相同的校验路径接纳；核对不上删除。
    private func acceptOrphanedDownload(_ file: URL, lane: OTAChannel) async {
        pendingOrphanFiles[lane] = file
        await settleOrphanedDownload(lane: lane)
    }

    private func settleOrphanedDownload(lane: OTAChannel) async {
        guard let file = pendingOrphanFiles[lane] else { return }
        // 接纳必须以「刚验签过的最新清单」为准（与正常下载
        // 的 validatePackage 守卫同一口径）：清单还没检查到
        // 时先扣着文件，等检查完成再由 performCheck 补结算。
        guard channel == lane,
              let manifest = latestManifest, manifest.channel == lane,
              downloadManifest == nil || downloadManifest == manifest else { return }
        pendingOrphanFiles[lane] = nil
        downloadManifest = manifest
        do {
            transferPhase = .verifying
            try await acceptDownloadedPackage(file, manifest: manifest)
            downloadProgress = nil
            transferPhase = .completed
            persistCheckpoint()
        } catch {
            try? FileManager.default.removeItem(at: file)
            transferPhase = .interrupted
            lastError = AL("Download interrupted. Check your connection and try again.")
            persistCheckpoint()
        }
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
            failCheck(message: LilaCopy.localized(
                "无法识别当前安装包类型（Free / Full），已暂停更新检查，避免下载错误包型。",
                "The installed package type (Free / Full) could not be identified, so update checks are paused to avoid downloading the wrong package."))
            return
        }
        let manifest: OTAReleaseManifest
        do {
            manifest = try await client.fetchChannelManifest(
                requestedChannel, installedVariant: installed)
        } catch {
            guard requestedChannel == channel else { return }
            FeatureReadings.shared.record("extra.otaUpdateCenter", AL("Failed"), .failed)
            if case .httpStatus(404)? = error as? OTAError {
                failCheck(message: AL("No update has been published to this Aurora channel."))
            } else {
                failCheck(message: (error as? OTAError)?.errorDescription ?? AL("The update operation could not be completed."))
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
                if saved.phase == .interrupted {
                    // 跨进程恢复出的中断态：后台任务可能还在，
                    // 让下载器认领，进度与完成都有人接。
                    reclaimTransfer(for: manifest)
                }
            } else {
                transfers[channel]?.cancel()
                clearPersistedCheckpoint(for: channel)
            }
        }
        store.recordCheckNow()
        lastCheckDate = store.lastCheckDate
        // 孤儿文件若先于本次检查到达，现在清单已确认，补结算。
        await settleOrphanedDownload(lane: channel)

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
        if transferPhase != .completed { clearPersistedCheckpoint(for: channel) }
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
        // Pre-download material gate: the saved signing
        // material is judged against the incoming package's
        // variant BEFORE any byte is downloaded. A team
        // mismatch (or any other material rejection) used to
        // surface only at import time, after the user had
        // downloaded the whole package for nothing; now the
        // download never starts and the reason — with its own
        // next step, not a template — is stated up front. The
        // import-time verification still runs in full later;
        // this gate consumes nothing.
        if case .updateAvailable? = updateStatus, let manifest = latestManifest {
            if let rejection = await SigningCenter.shared
                .otaUpdateMaterialRejection(variant: manifest.effectiveVariant) {
                lastHandoffRejection = rejection
                lastError = rejection.userMessage + " · "
                    + LilaCopy.localized("下一步：", "Next step: ")
                    + rejection.nextStep
                return
            }
            lastHandoffRejection = nil
        }
        await transfer(resuming: false)
    }

    func resumeDownload() async {
        guard transferPhase.canResume else { return }
        // 跨进程恢复出的可继续态可能还没有本进程的清单：
        // 先强制检查一次，检查的恢复逻辑会把清单与检查点
        // 对齐（清单变了则旧传输会被取消，不盲目续错包）。
        if latestManifest == nil || downloadManifest == nil {
            await checkForUpdates(force: true)
        }
        guard transferPhase.canResume, downloadManifest != nil else { return }
        // 后台任务已被认领且还在跑：不再另起一份下载，
        // 阶段推进到下载中，等它的进度/完成回调收尾。
        if downloader.hasAdoptedTask {
            transferPhase = .downloading
            persistCheckpoint()
            return
        }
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
                persistCheckpoint()
                return
            }
        }
        guard latestManifest == manifest, !Task.isCancelled else { cancelDownload(); return }
        if !resuming { downloadProgress = nil }
        transferPhase = .downloading
        hasPausedTransfer = false
        persistCheckpoint()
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
            persistCheckpoint()
        } catch {
            guard token == transferID else { return }
            if transferPhase == .pausing, case .cancelled? = error as? OTAError {
                hasPausedTransfer = true
                transferPhase = .paused
                persistCheckpoint()
                return
            }
            downloadProgress = nil
            if case .network(_)? = error as? OTAError {
                transferPhase = .interrupted
                lastError = AL("Download interrupted. Check your connection and try again.")
                persistCheckpoint()
                return
            }
            transferPhase = .failed
            clearPersistedCheckpoint(for: manifest.channel)
            lastError = (error as? OTAError)?.errorDescription ?? AL("The update operation could not be completed.")
        }
    }

    func pauseDownload() {
        guard transferPhase == .downloading else { return }
        transferPhase = .pausing
        downloader.pause()
    }

    /// 检查失败的统一收尾：只清清单与状态结论并记错误，
    /// 绝不动传输状态。已恢复或进行中的下载（落盘检查点、
    /// 孤儿文件、续传数据）只在新清单确认变更或被撤销时
    /// 才清除——一次网络抖动或包型识别失败，不该抹掉
    /// 用户已经下好的包。
    private func failCheck(message: String) {
        latestManifest = nil
        updateStatus = nil
        lastError = message
    }

    func cancelDownload() {
        checkpoints[channel] = nil
        if let pending = pendingOrphanFiles.removeValue(forKey: channel) {
            try? FileManager.default.removeItem(at: pending)
        }
        clearPersistedCheckpoint(for: channel)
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
        downloadedFileURL = relocateVerifiedPackage(file, manifest: manifest)
        lastError = nil
    }

    /// 把校验通过的包从 Caches 下载目录移入保管目录
    /// （Application Support）：Caches 在系统存储压力下
    /// 会被清掉，下完并校验好的包不能跟着凭空消失（审计
    /// stability #5）。移动失败不丢包——原地保留照常交付，
    /// 调用方随后落盘的检查点记下的仍是有效路径。
    private func relocateVerifiedPackage(_ file: URL, manifest: OTAReleaseManifest) -> URL {
        let name = "LilaShift-\(manifest.version)-\(manifest.buildNumber)-\(manifest.effectiveVariant.rawValue).ipa"
        let destination = store.verifiedDirectory.appendingPathComponent(name)
        guard file.standardizedFileURL != destination.standardizedFileURL else { return file }
        do {
            try FileManager.default.createDirectory(at: store.verifiedDirectory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: file, to: destination)
            return destination
        } catch {
            return file
        }
    }

    /// 「去签名安装」专用：全链复验通过后（packageForInstaller
    /// 内的清单验签＋撤销列表刷新＋包字节校验全部过关）才
    /// 签发一次性移交凭据，与包地址一起交给界面层转交
    /// 签名中心。凭据绑定清单的 SHA-256、sequence 与包型，
    /// 5 分钟过期、消费一次即失效；分享路径只用
    /// packageForInstaller，不签发凭据。
    func packageForInstallerWithHandoff() async -> OTAInstallerHandoff? {
        guard let url = await packageForInstaller(),
              let manifest = downloadManifest else { return nil }
        let credential = OTAUpdateHandoffRegistry.shared.issue(
            sha256: manifest.sha256, sequence: manifest.sequence,
            variant: manifest.effectiveVariant)
        return OTAInstallerHandoff(url: url, credential: credential)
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

    /// 系统因后台下载事件唤醒 App 时由 App 入口调用：
    /// 确保共享中心与当前通道下载器已建立——后台会话只有
    /// 被重建，其上一进程任务的完成回调才有委托可投递，
    /// 检查点恢复出的孤儿任务也才认领得上。其他通道的
    /// 会话不在此处重建：下载只发生在当前通道上，切换
    /// 通道时旧传输已被取消，不会有别通道的在途任务。
    static func handleBackgroundEvents(for identifier: String) {
        Task { @MainActor in
            _ = OTAUpdateCenter.shared.downloader
        }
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
