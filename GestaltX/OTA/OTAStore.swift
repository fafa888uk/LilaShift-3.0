// SPDX-License-Identifier: GPL-3.0-only
// OTA 本地持久化：用户偏好、检查节流、防重放序号、安装标识、
// 公告已读状态与 HTTP ETag 缓存。偏好存 UserDefaults，文件缓存存 Caches 目录。

import Foundation

/// OTA 本地存储。内部用锁保护 UserDefaults 的复合读写；
/// UserDefaults 本身线程安全，简单属性读写可直接进行。
final class OTAStore: @unchecked Sendable {
    /// 偏好键名集合，避免字符串散落。
    private enum Keys {
        static let channel = "ota.channel"
        static let autoCheckEnabled = "ota.autoCheckEnabled"
        static let wifiOnlyDownloads = "ota.wifiOnlyDownloads"
        static let statisticsOptIn = "ota.statisticsOptIn"
        static let ignoredVersions = "ota.ignoredVersions"
        static let lastCheckDate = "ota.lastCheckDate"
        static let highestSeenSequence = "ota.highestSeenSequence"
        static let installID = "ota.installID"
        static let readAnnouncements = "ota.announcements.read"
        static let dismissedAnnouncements = "ota.announcements.dismissed"
        static let silencedAnnouncements = "ota.announcements.silenced"
        static let popupShownAnnouncements = "ota.announcements.popupShown"
        static let etagPrefix = "ota.etag."
        static let transferCheckpointPrefix = "ota.transferCheckpoint.v1."
    }

    private let defaults: UserDefaults
    private let lock = NSLock()

    /// 缓存根目录（默认位于 Caches/LilaShiftOTA），初始化时创建。
    var cacheRoot: URL
    /// 下载目录：存放安装包与断点续传数据。
    var downloadsDirectory: URL
    /// 资源目录：存放热更新资源的各版本文件。
    var resourcesDirectory: URL

    /// 指定偏好存储与缓存根目录；`baseDirectory` 为 nil 时
    /// 使用系统 Caches 目录下的 LilaShiftOTA 子目录。
    init(defaults: UserDefaults = .standard, baseDirectory: URL? = nil) {
        self.defaults = defaults
        if let baseDirectory {
            cacheRoot = baseDirectory
        } else if let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            cacheRoot = caches.appendingPathComponent("LilaShiftOTA", isDirectory: true)
        } else {
            cacheRoot = FileManager.default.temporaryDirectory.appendingPathComponent("LilaShiftOTA", isDirectory: true)
        }
        downloadsDirectory = cacheRoot.appendingPathComponent("Downloads", isDirectory: true)
        resourcesDirectory = cacheRoot.appendingPathComponent("Resources", isDirectory: true)
        // 初始化即建好目录树，后续读写不再重复处理建目录错误。
        let manager = FileManager.default
        for directory in [cacheRoot, downloadsDirectory, resourcesDirectory, httpCacheDirectory] {
            try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    /// HTTP 响应缓存目录（ETag 协商缓存的实体文件）。
    private var httpCacheDirectory: URL {
        cacheRoot.appendingPathComponent("HTTP", isDirectory: true)
    }

    // MARK: - 偏好设置

    /// 当前选择的发布通道，默认稳定版。
    var channel: OTAChannel {
        get {
            guard let raw = defaults.string(forKey: Keys.channel),
                  let value = OTAChannel(rawValue: raw) else {
                return .stable
            }
            return value
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.channel) }
    }

    /// 是否自动检查更新，默认开启。
    var autoCheckEnabled: Bool {
        get { defaults.object(forKey: Keys.autoCheckEnabled) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.autoCheckEnabled) }
    }

    /// 是否仅在 Wi-Fi 下下载，默认关闭。
    var wifiOnlyDownloads: Bool {
        get { defaults.bool(forKey: Keys.wifiOnlyDownloads) }
        set { defaults.set(newValue, forKey: Keys.wifiOnlyDownloads) }
    }

    /// 是否参与匿名统计，默认关闭（隐私优先，需用户主动开启）。
    var statisticsOptIn: Bool {
        get { defaults.bool(forKey: Keys.statisticsOptIn) }
        set { defaults.set(newValue, forKey: Keys.statisticsOptIn) }
    }

    // MARK: - 忽略版本

    func allowsCheck(manual: Bool) -> Bool { manual || autoCheckEnabled }

    // The legacy key held version numbers without a channel or build.
    // Preserve it for rollback, but never guess which new artifact it covered.
    // v2 分通道，v3 再分包型：同构建号 Free 与 Full 的忽略
    // 状态互不影响，手动换包型安装不会把忽略带到另一包型。
    /// 当前安装包型（由 OTAUpdateCenter 注入）；nil 时沿用
    /// v2 分通道键，保持旧调用与测试口径。
    var packageVariant: OTAPackageVariant?

    private func ignoredBuildsKey(channel: OTAChannel,
                                  variant: OTAPackageVariant?) -> String {
        guard let variant else { return "ota.ignoredBuilds.v2." + channel.rawValue }
        return "ota.ignoredBuilds.v3." + channel.rawValue + "." + variant.rawValue
    }

    private var ignoredBuildsKey: String {
        ignoredBuildsKey(channel: channel, variant: packageVariant)
    }

    /// 读取指定包型桶；首次读取时把 v2 分通道忽略迁移到
    /// 当前包型桶（升级时用户忽略的正是其安装包型的构建），
    /// 迁移只发生一次，另一包型桶从空开始不继承。
    private func ignoredBuilds(channel: OTAChannel,
                               variant: OTAPackageVariant?) -> [String] {
        let key = ignoredBuildsKey(channel: channel, variant: variant)
        if let saved = defaults.stringArray(forKey: key) {
            return saved.sorted()
        }
        guard variant != nil else { return [] }
        let migratedKey = "ota.ignoredBuilds.v3.migrated." + channel.rawValue
        guard !defaults.bool(forKey: migratedKey) else { return [] }
        let legacy = defaults.stringArray(
            forKey: ignoredBuildsKey(channel: channel, variant: nil)) ?? []
        defaults.set(true, forKey: migratedKey)
        if !legacy.isEmpty {
            defaults.set(legacy.sorted(), forKey: key)
        }
        return legacy.sorted()
    }

    var ignoredBuilds: [String] {
        ignoredBuilds(channel: channel, variant: packageVariant)
    }

    static func buildLabel(_ release: OTAReleaseManifest) -> String {
        "\(release.version) (\(release.buildNumber))"
    }

    func ignoreBuild(_ release: OTAReleaseManifest) {
        lock.lock(); defer { lock.unlock() }
        guard release.channel == channel else { return }
        let variant = packageVariant == nil ? nil : release.effectiveVariant
        var saved = Set(ignoredBuilds(channel: channel, variant: variant))
        saved.insert(Self.buildLabel(release))
        defaults.set(saved.sorted(),
                     forKey: ignoredBuildsKey(channel: channel, variant: variant))
    }

    func restoreBuild(_ label: String) {
        lock.lock(); defer { lock.unlock() }
        defaults.set(ignoredBuilds.filter { $0 != label }, forKey: ignoredBuildsKey)
    }

    func ignoredVersions(matching release: OTAReleaseManifest) -> Set<String> {
        guard release.channel == channel else { return [] }
        let variant = packageVariant == nil ? nil : release.effectiveVariant
        guard ignoredBuilds(channel: channel, variant: variant)
            .contains(Self.buildLabel(release)) else { return [] }
        return [release.version]
    }

    /// 用户已忽略的版本号集合。
    var ignoredVersions: Set<String> {
        get { Set(defaults.stringArray(forKey: Keys.ignoredVersions) ?? []) }
        set { defaults.set(Array(newValue), forKey: Keys.ignoredVersions) }
    }

    /// 忽略指定版本。
    func ignore(version: String) {
        lock.lock(); defer { lock.unlock() }
        var set = ignoredVersions
        set.insert(version)
        ignoredVersions = set
    }

    /// 取消忽略指定版本。
    func unignore(version: String) {
        lock.lock(); defer { lock.unlock() }
        var set = ignoredVersions
        set.remove(version)
        ignoredVersions = set
    }

    // MARK: - 检查节流与防重放

    /// 上次成功检查更新的时间，从未检查时为 nil。
    var lastCheckDate: Date? {
        get { defaults.object(forKey: Keys.lastCheckDate + "." + channel.rawValue) as? Date }
        set { defaults.set(newValue, forKey: Keys.lastCheckDate + "." + channel.rawValue) }
    }

    /// 记录当前时间为最近检查时间。
    func recordCheckNow() {
        lastCheckDate = Date()
    }

    /// 根文件、每个通道、每个通道的每个包型各自按独立的
    /// 发布序号防重放：Free 与 Full 清单序号互不抬高对方
    /// 下限，同构建号双包发布不会互相判为重放。
    enum SequenceStream {
        case root
        /// 历史 Aurora 单包通道流（旧键，保留作迁移下限）。
        case channel(OTAChannel)
        case channelVariant(OTAChannel, OTAPackageVariant)

        fileprivate var suffix: String {
            switch self {
            case .root: "root"
            case .channel(let channel): "channel.\(channel.rawValue)"
            case .channelVariant(let channel, let variant):
                "channel.\(channel.rawValue).\(variant.rawValue)"
            }
        }
    }

    /// 迁移下限：旧版共享计数对所有流生效；历史 Aurora 通道
    /// 计数只作 Full 流下限（Aurora 正式包为 Full 形态，
    /// Full 清单序号须延续历史单包序号单调递增），不抬高
    /// Free 流，避免 Free 首份清单被旧序号误判重放。
    func highestSeenSequence(for stream: SequenceStream) -> Int64 {
        let key = Keys.highestSeenSequence + "." + stream.suffix
        let legacy = Int64(defaults.integer(forKey: Keys.highestSeenSequence))
        var floor = max(legacy,
                        (defaults.object(forKey: key) as? NSNumber)?.int64Value ?? 0)
        if case .channelVariant(let channel, .full) = stream {
            let auroraKey = Keys.highestSeenSequence + ".channel." + channel.rawValue
            floor = max(floor,
                        (defaults.object(forKey: auroraKey) as? NSNumber)?.int64Value ?? 0)
        }
        return floor
    }

    /// 只能由验签成功的调用路径调用。同一流的比较与写入必须原子化。
    @discardableResult
    func recordSequence(_ sequence: Int64, for stream: SequenceStream) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard sequence >= 0, sequence >= highestSeenSequence(for: stream) else { return false }
        let key = Keys.highestSeenSequence + "." + stream.suffix
        defaults.set(NSNumber(value: sequence), forKey: key)
        return true
    }

    // MARK: - 安装标识

    /// 本机安装标识：首次访问时生成 UUID 并持久化，
    /// 用于灰度分桶与功能开关分桶，同一安装内保持稳定。
    var installID: String {
        lock.lock(); defer { lock.unlock() }
        if let existing = defaults.string(forKey: Keys.installID), !existing.isEmpty {
            return existing
        }
        let generated = UUID().uuidString
        defaults.set(generated, forKey: Keys.installID)
        return generated
    }

    // MARK: - 公告状态

    /// 已读公告标识集合。
    var readAnnouncementIDs: Set<String> {
        get { Set(defaults.stringArray(forKey: Keys.readAnnouncements) ?? []) }
        set { defaults.set(Array(newValue), forKey: Keys.readAnnouncements) }
    }

    /// 已关闭公告标识集合。
    var dismissedAnnouncementIDs: Set<String> {
        get { Set(defaults.stringArray(forKey: Keys.dismissedAnnouncements) ?? []) }
        set { defaults.set(Array(newValue), forKey: Keys.dismissedAnnouncements) }
    }

    /// 已设为不再提醒的公告标识集合。
    var silencedAnnouncementIDs: Set<String> {
        get { Set(defaults.stringArray(forKey: Keys.silencedAnnouncements) ?? []) }
        set { defaults.set(Array(newValue), forKey: Keys.silencedAnnouncements) }
    }

    /// 标记公告为已读。
    func markAnnouncementRead(id: String) {
        lock.lock(); defer { lock.unlock() }
        var set = readAnnouncementIDs
        set.insert(id)
        readAnnouncementIDs = set
    }

    /// 标记公告为已关闭。
    func markAnnouncementDismissed(id: String) {
        lock.lock(); defer { lock.unlock() }
        var set = dismissedAnnouncementIDs
        set.insert(id)
        dismissedAnnouncementIDs = set
    }

    /// 标记公告为不再提醒。
    func markAnnouncementSilenced(id: String) {
        lock.lock(); defer { lock.unlock() }
        var set = silencedAnnouncementIDs
        set.insert(id)
        silencedAnnouncementIDs = set
    }

    /// 已弹窗显示并被关掉的公告标识集合。本地持久化，
    /// 升级不重置：旧公告弹过一次后不再弹，新公告 id
    /// 不在集合里，首次打开时再弹一次。
    var popupShownAnnouncementIDs: Set<String> {
        get { Set(defaults.stringArray(forKey: Keys.popupShownAnnouncements) ?? []) }
        set { defaults.set(Array(newValue), forKey: Keys.popupShownAnnouncements) }
    }

    /// 关掉公告弹窗：同时记已弹与已读，同一公告不再弹。
    func markAnnouncementPopupClosed(id: String) {
        lock.lock(); defer { lock.unlock() }
        var shown = popupShownAnnouncementIDs
        shown.insert(id)
        popupShownAnnouncementIDs = shown
        var read = readAnnouncementIDs
        read.insert(id)
        readAnnouncementIDs = read
    }

    // MARK: - ETag 缓存

    /// 缓存文件地址：以 URL 绝对字符串的 SHA-256 摘要命名，避免非法文件名字符。
    private func cacheFileURL(for url: URL) -> URL {
        let name = OTASHA256.hexDigest(Data(url.absoluteString.utf8))
        return httpCacheDirectory.appendingPathComponent("\(name).bin")
    }

    /// 读取指定 URL 缓存的 ETag。
    func etag(for url: URL) -> String? {
        defaults.string(forKey: Keys.etagPrefix + url.absoluteString)
    }

    /// 读取指定 URL 的缓存数据，无缓存时返回 nil。
    func cachedData(for url: URL) -> Data? {
        try? Data(contentsOf: cacheFileURL(for: url))
    }

    /// 写入指定 URL 的缓存数据与 ETag。
    func storeCached(data: Data, etag: String?, for url: URL) {
        try? FileManager.default.createDirectory(at: httpCacheDirectory, withIntermediateDirectories: true)
        try? data.write(to: cacheFileURL(for: url), options: [.atomic])
        if let etag {
            defaults.set(etag, forKey: Keys.etagPrefix + url.absoluteString)
        } else {
            defaults.removeObject(forKey: Keys.etagPrefix + url.absoluteString)
        }
    }

    // MARK: - 传输检查点（跨进程恢复）

    /// 下载传输检查点的持久化键：按通道+包型各存一份，
    /// 与忽略列表 v3 的分桶口径一致，两包型互不覆盖。
    private func transferCheckpointKey(channel: OTAChannel,
                                       variant: OTAPackageVariant) -> String {
        Keys.transferCheckpointPrefix + channel.rawValue + "." + variant.rawValue
    }

    /// 保存传输检查点（清单全文随存，恢复时无需先联网即可
    /// 核对清单与续传数据是否仍匹配）。
    func saveTransferCheckpoint(_ checkpoint: OTATransferCheckpoint) {
        guard let data = try? JSONEncoder().encode(checkpoint) else { return }
        defaults.set(data, forKey: transferCheckpointKey(channel: checkpoint.channel,
                                                         variant: checkpoint.variant))
    }

    /// 读取指定通道+包型的传输检查点，无记录或解码失败返回 nil。
    func transferCheckpoint(channel: OTAChannel,
                            variant: OTAPackageVariant) -> OTATransferCheckpoint? {
        guard let data = defaults.data(
            forKey: transferCheckpointKey(channel: channel, variant: variant)) else {
            return nil
        }
        return try? JSONDecoder().decode(OTATransferCheckpoint.self, from: data)
    }

    /// 清除指定通道+包型的传输检查点。
    func clearTransferCheckpoint(channel: OTAChannel, variant: OTAPackageVariant) {
        defaults.removeObject(forKey: transferCheckpointKey(channel: channel, variant: variant))
    }

    /// 本通道下全部包型的检查点一并清除：取消/换清单等
    /// 收尾路径不逐包型猜测，直接清干净避免旧记录复活。
    func clearTransferCheckpoints(channel: OTAChannel) {
        for variant in OTAPackageVariant.allCases {
            clearTransferCheckpoint(channel: channel, variant: variant)
        }
    }

    // MARK: - 空间统计与清理

    /// 统计缓存根目录下全部文件的总字节数。
    func totalCacheSize() -> Int64 {
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(at: cacheRoot,
                                                  includingPropertiesForKeys: [.fileSizeKey],
                                                  options: [.skipsHiddenFiles]) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    /// 删除下载目录中超过指定天数的 .ipa 与 .tmp 残留文件。
    func cleanupDownloads(olderThanDays days: Int) {
        let manager = FileManager.default
        guard let items = try? manager.contentsOfDirectory(at: downloadsDirectory,
                                                           includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return
        }
        let cutoff = Date().addingTimeInterval(-Double(days) * 24 * 3600)
        for item in items {
            let ext = item.pathExtension.lowercased()
            guard ext == "ipa" || ext == "tmp" else { continue }
            guard let modified = try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  modified < cutoff else { continue }
            try? manager.removeItem(at: item)
        }
    }
}

// MARK: - 传输检查点记录

/// 一次安装包传输的跨进程检查点：进程被杀/被系统回收后，
/// 更新中心靠它把「下载中/已暂停/已完成」的状态接回来，
/// 而不是回到空白的 idle。阶段以名称字符串保存，避免给
/// `OTATransferPhase` 强加 Codable 契约；恢复策略（哪些
/// 阶段可恢复、终态如何处理）在 OTAUpdateCenter 里判定，
/// 本结构只负责如实存取。
struct OTATransferCheckpoint: Codable, Equatable, Sendable {
    var channel: OTAChannel
    var variant: OTAPackageVariant
    var manifest: OTAReleaseManifest
    /// OTATransferPhase 的持久化名称（见 OTAUpdateCenter 的映射）。
    var phase: String
    /// 已下载完成文件的绝对路径（仅 completed 阶段有意义）。
    var filePath: String?
    /// 暂停态是否握有系统续传数据（决定继续时走 resume 还是重下）。
    var paused: Bool
    var savedAt: Date
}
