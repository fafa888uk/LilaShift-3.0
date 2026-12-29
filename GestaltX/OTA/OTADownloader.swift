// SPDX-License-Identifier: GPL-3.0-only
// OTA 安装包下载器：基于后台 URLSession 的断点续传下载，
// 带进度/速度/剩余时间估算、空间预检与 SHA-256 完整性校验；
// 另含基于 NWPathMonitor 的当前网络类型探针。

import Foundation
import Network
import ZIPFoundation
import os

// MARK: - 下载进度

/// 下载进度快照。
struct OTADownloadProgress: Equatable, Sendable {
    var bytesWritten: Int64
    var totalBytes: Int64
    var fraction: Double
    var speedBytesPerSecond: Double
    var estimatedRemainingSeconds: Double?
}

// MARK: - 网络探针

/// 当前网络路径探针：每次查询临时启动 NWPathMonitor，
/// 取到第一个路径后立即取消，不长期占用系统资源。
final class OTANetworkMonitor {
    /// 保证 continuation 只恢复一次的小型状态盒。
    private final class ResumeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var claimed = false
        /// 首次调用返回 true，后续调用返回 false。
        func claim() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if claimed { return false }
            claimed = true
            return true
        }
    }

    /// 获取当前网络路径。
    private func currentPath() async -> NWPath {
        await withCheckedContinuation { (continuation: CheckedContinuation<NWPath, Never>) in
            let monitor = NWPathMonitor()
            let box = ResumeBox()
            monitor.pathUpdateHandler = { path in
                if box.claim() {
                    monitor.cancel()
                    continuation.resume(returning: path)
                }
            }
            monitor.start(queue: DispatchQueue(label: "com.huami.gestultx.ota.path-monitor"))
        }
    }

    /// 当前是否经 Wi-Fi 接口联网。
    func isWiFiAvailable() async -> Bool {
        let path = await currentPath()
        return path.status == .satisfied && path.usesInterfaceType(.wifi)
    }

    /// 当前是否仅经蜂窝网络联网（已联网、无 Wi-Fi、走蜂窝接口）。
    func isCellularOnly() async -> Bool {
        let path = await currentPath()
        return path.status == .satisfied
            && !path.usesInterfaceType(.wifi)
            && path.usesInterfaceType(.cellular)
    }
}

// MARK: - 后台会话完成处理器登记处

/// 系统唤醒 App 交付后台会话事件时，会先经
/// `application(_:handleEventsForBackgroundURLSession:completionHandler:)`
/// 把完成处理器交给 App；处理器必须等会话事件全部交付
/// （`urlSessionDidFinishEvents`）后再调用，否则系统快照
/// 会被扣住。这里按会话标识暂存，下载器在事件交付完毕
/// 时取走调用。标识动态生成（通道+包型+策略），故按标识分桶。
enum OTABackgroundCompletionRegistry {
    private static let lock = NSLock()
    private static var handlers: [String: () -> Void] = [:]

    static func store(_ handler: @escaping () -> Void, for identifier: String) {
        lock.lock(); defer { lock.unlock() }
        handlers[identifier] = handler
    }

    static func take(for identifier: String) -> (() -> Void)? {
        lock.lock(); defer { lock.unlock() }
        return handlers.removeValue(forKey: identifier)
    }
}

// MARK: - 下载器

/// 安装包下载器。
///
/// 暂停语义说明：`pause()` 保存系统给出的续传数据（resumeData）并取消任务，
/// 正在等待的 `download()` 调用会以 `OTAError.cancelled` 结束；
/// 真正的继续下载走 `resume()`，它用保存的续传数据新建任务并重新校验。
/// 这样设计避免了 continuation 在暂停期间被无限期挂起。
final class OTADownloader: NSObject, URLSessionDownloadDelegate {
    /// 后台会话固定标识：写死常量、跨启动不变。
    /// resumeData 兼容校验（任务 20261210-1541）与它比对，值本身不得更改。
    static let backgroundSessionIdentifier = "com.fafa.lilashift.aurora.ota.download"

    /// 进度回调（在会话委托队列上触发，订阅方需自行切回主线程更新界面）。
    var onProgress: ((OTADownloadProgress) -> Void)?

    /// 孤儿任务完成回调：进程重启后被认领的后台任务下完时，
    /// 没有任何 continuation 在等它，文件经此交给上层按
    /// 清单重新校验收尾（在会话委托队列上触发）。
    var onOrphanedCompletion: ((URL) -> Void)?

    /// 孤儿任务失败回调：认领的任务以错误结束（或落盘文件
    /// 过不了已知期望值校验）时触发，上层据此把状态落回
    /// 可续传态，而不是停在假的「下载中」。
    var onOrphanedFailure: (() -> Void)?

    private let store: OTAStore
    private let channel: OTAChannel
    /// 本下载器绑定的包型：会话标识与续传文件按包型隔离，
    /// 手动换包型安装后旧包型的续传数据不会被新包型续上。
    private let variant: OTAPackageVariant
    private var session: URLSession!
    private var resumedBytes: Int64 = 0
    private var generation = UUID()

    private let lock = NSLock()

    /// 在锁内执行闭合并返回其结果；异步上下文统一经此访问受锁保护的状态，
    /// 避免直接在 async 函数中调用 NSLock.lock/unlock（Swift 6 语言模式下会报错）。
    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private var continuation: CheckedContinuation<URL, Error>?
    private var currentTask: URLSessionDownloadTask?
    /// 进程重启后认领的在途后台任务：它没有对应的
    /// continuation，完成时走 onOrphanedCompletion 上交。
    private var orphanTask: URLSessionDownloadTask?
    /// 孤儿任务已落盘的完成文件（等 didCompleteWithError 统一上交）。
    private var orphanFileURL: URL?
    /// 认领时刻任务已收到的字节数，作进度速度估算的基线。
    private var orphanBaselineBytes: Int64 = 0
    private var finishedFileURL: URL?
    private var finishError: Error?
    private var startDate: Date?
    private var resumeData: Data?
    /// 最近一次 download() 的地址：resumeData 不兼容被丢弃后，
    /// resume() 用它整包重下（见 resumeDataCompatibility）。
    private var lastDownloadURL: URL?
    private var pauseRequested = false
    private var cancelRequested = false

    /// 期望大小与摘要：resume() 时继续沿用，校验标准不变。
    private var expectedSize: Int64 = 0
    private var expectedSHA256: String = ""

    init(store: OTAStore, channel: OTAChannel = .stable,
         variant: OTAPackageVariant = .aurora) {
        self.store = store
        self.channel = channel
        self.variant = variant
        super.init()
        session = makeSession()
    }

    /// 会话标识按通道+包型+Wi-Fi 策略隔离。Full 沿用历史
    /// Aurora 标识（固定标识不得更改，旧续传数据继续兼容），
    /// Free 使用独立后缀，与 Full 的后台任务互不串扰。
    static func sessionID(channel: OTAChannel, wifiOnly: Bool,
                          variant: OTAPackageVariant = .aurora) -> String {
        backgroundSessionIdentifier + (channel == .stable ? "" : "." + channel.rawValue)
            + (variant == .free ? ".free" : "")
            + (wifiOnly ? ".wifi" : "")
    }

    static func resumeName(for channel: OTAChannel,
                           variant: OTAPackageVariant = .aurora) -> String {
        let base = channel == .stable ? "resume" : "resume-" + channel.rawValue
        return base + (variant == .free ? "-free" : "") + ".dat"
    }

    static func configuration(wifiOnly: Bool, channel: OTAChannel = .stable,
                              variant: OTAPackageVariant = .aurora) -> URLSessionConfiguration {
        // A daemon-owned transfer must never inherit the other policy on reconnect.
        let id = sessionID(channel: channel, wifiOnly: wifiOnly, variant: variant)
        let configuration = URLSessionConfiguration.background(withIdentifier: id)
        configuration.allowsCellularAccess = !wifiOnly
        configuration.timeoutIntervalForRequest = OTAConfig.requestTimeout
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        return configuration
    }

    private func makeSession() -> URLSession {
        URLSession(configuration: Self.configuration(wifiOnly: store.wifiOnlyDownloads,
                                                     channel: channel, variant: variant),
                   delegate: self, delegateQueue: nil)
    }

    func applyPolicyChange() {
        cancel()
        session.invalidateAndCancel()
        session = makeSession()
    }

    /// 续传数据文件地址。
    private var resumeFileURL: URL {
        store.downloadsDirectory.appendingPathComponent(
            Self.resumeName(for: channel, variant: variant))
    }

    // MARK: - 空间预检

    /// 当前卷可用于重要用途的可用容量，未知时返回 nil。
    static func availableCapacityBytes() -> Int64? {
        let home = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let capacity = values.volumeAvailableCapacityForImportantUsage else {
            return nil
        }
        return capacity
    }

    /// 判断空间是否足够：可用容量需大于目标大小再加 100 MB 余量；
    /// 容量未知时不拦截，交由系统在写入时报错。
    static func hasSpace(for bytes: Int64) -> Bool {
        guard let available = availableCapacityBytes() else { return true }
        return available > bytes + 100 * 1024 * 1024
    }

    // MARK: - 下载控制

    /// 下载指定 URL 的安装包并校验大小与 SHA-256，
    /// 校验不通过会删除文件并抛出对应错误；成功返回本地文件地址。
    func download(url: URL, expectedSize: Int64, expectedSHA256: String) async throws -> URL {
        guard Self.hasSpace(for: expectedSize) else {
            throw OTAError.insufficientStorage
        }
        discardResumeData()
        self.expectedSize = expectedSize
        self.expectedSHA256 = expectedSHA256
        self.lastDownloadURL = url
        let fileURL: URL = try await withCheckedThrowingContinuation { continuation in
            beginContinuation(continuation)
            var request = URLRequest(url: url)
            request.allowsCellularAccess = !store.wifiOnlyDownloads
            let task = session.downloadTask(with: request)
            locked { currentTask = task }
            task.resume()
        }
        return try validateDownloadedFile(fileURL)
    }

    /// 暂停当前下载：保存续传数据并取消任务；
    /// 等待中的 download() 将以 OTAError.cancelled 结束，继续下载请调用 resume()。
    func pause() {
        lock.lock()
        let token = generation
        pauseRequested = true
        let task = currentTask
        let orphan = orphanTask
        lock.unlock()
        let saveResumeData: (Data?) -> Void = { [weak self] data in
            guard let self, let data else { return }
            self.locked {
                guard self.generation == token, !self.cancelRequested else { return }
                self.resumeData = data
                try? data.write(to: self.resumeFileURL, options: [.atomic])
            }
        }
        task?.cancel(byProducingResumeData: saveResumeData)
        // 认领的孤儿任务同样能产出续传数据：暂停语义与普通
        // 任务一致（保存数据、取消任务），它的结束回调走
        // 孤儿分支通知上层把阶段落到已暂停。orphanTask 不在
        // 这里清，等 didCompleteWithError 统一收尾。
        orphan?.cancel(byProducingResumeData: saveResumeData)
    }

    /// resumeData 兼容判定（任务 20261210-1541）：解析其中的后台
    /// 会话标识，与当前固定标识一致才允许续传；不一致、键缺失、
    /// 数据损坏或解析失败一律不兼容。不尝试修补或迁移不兼容数据。
    enum ResumeDataCompatibility: String, Sendable {
        case compatible
        case incompatibleDiscarded = "incompatible-discarded"
    }

    /// resumeData 内后台会话标识的键名：即 Foundation 常量
    /// `NSURLSessionResumeInfoBackgroundIdentifier` 的字符串值
    /// （该常量未向 Swift 暴露，故写明字面量）。
    static let resumeInfoBackgroundIdentifierKey = "NSURLSessionResumeInfoBackgroundIdentifier"

    static func resumeDataCompatibility(_ data: Data, wifiOnly: Bool = false,
                                        channel: OTAChannel = .stable,
                                        variant: OTAPackageVariant = .aurora) -> ResumeDataCompatibility {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dictionary = plist as? [String: Any],
              let identifier = dictionary[resumeInfoBackgroundIdentifierKey] as? String,
              identifier == sessionID(channel: channel, wifiOnly: wifiOnly,
                                      variant: variant) else {
            return .incompatibleDiscarded
        }
        return .compatible
    }

    /// 丢弃续传数据：删除落盘 resume.dat 并清掉内存副本。
    private func discardResumeData() {
        try? FileManager.default.removeItem(at: resumeFileURL)
        locked { resumeData = nil }
    }

    /// 用此前保存的续传数据继续下载，校验标准沿用 download() 时设定的期望值。
    /// 续传数据先过会话标识兼容校验：不兼容时丢弃并整包重新下载。
    func resume() async throws -> URL {
        let inMemory = locked { resumeData }
        let data = inMemory ?? (try? Data(contentsOf: resumeFileURL))
        guard let data else {
            // Some responses provide no range support. Restart only from the original checked URL.
            guard let url = locked({ lastDownloadURL }) else { throw OTAError.io(LilaCopy.localized("没有可继续的下载数据", "No resumable download data")) }
            return try await download(url: url, expectedSize: expectedSize, expectedSHA256: expectedSHA256)
        }
        // 日志只记阶段与判定结果，不记 resumeData 内容与地址细节。
        let compatibility = Self.resumeDataCompatibility(
            data, wifiOnly: store.wifiOnlyDownloads, channel: channel, variant: variant)
        LilaLog.io.info("ota resume stage=resume verdict=\(compatibility.rawValue, privacy: .public)")
        if compatibility == .incompatibleDiscarded {
            discardResumeData()
            guard let url = locked({ lastDownloadURL }) else {
                // 进程重启后地址不在内存：数据已丢弃，交由上层重新发起下载。
                throw OTAError.io(LilaCopy.localized("没有可继续的下载数据", "No resumable download data"))
            }
            return try await download(url: url, expectedSize: expectedSize, expectedSHA256: expectedSHA256)
        }
        if expectedSize > 0, !Self.hasSpace(for: expectedSize) {
            throw OTAError.insufficientStorage
        }
        let fileURL: URL = try await withCheckedThrowingContinuation { continuation in
            beginContinuation(continuation)
            let task = session.downloadTask(withResumeData: data)
            locked { currentTask = task }
            task.resume()
        }
        return try validateDownloadedFile(fileURL)
    }

    /// 取消下载并使会话失效，同时删除续传数据；
    /// 等待中的调用以 OTAError.cancelled 结束。
    /// 已认领的孤儿任务一并取消并清掉其落盘文件：
    /// 用户明确取消后，它的完成不得再被收尾接纳。
    func cancel() {
        lock.lock()
        cancelRequested = true
        generation = UUID()
        let task = currentTask
        let orphan = orphanTask
        let orphanFile = orphanFileURL
        orphanTask = nil
        orphanFileURL = nil
        lock.unlock()
        task?.cancel()
        orphan?.cancel()
        if let orphanFile { try? FileManager.default.removeItem(at: orphanFile) }
        try? FileManager.default.removeItem(at: resumeFileURL)
        lock.lock(); resumeData = nil; lock.unlock()
        completeContinuation(throwing: OTAError.cancelled)
    }

    /// 当前是否已认领一个在途的孤儿任务。上层据此避免
    /// 在任务还跑着时另起一份重复下载：认领任务的进度与
    /// 完成会自己驱动状态走完。
    var hasAdoptedTask: Bool { locked { orphanTask != nil } }

    /// 认领进程重启前留下的在途后台任务：按下载地址在本
    /// 会话的任务列表里找仍在运行的那一个，登记为孤儿
    /// 任务并沿用给定的期望大小/摘要。它的进度与完成
    /// 回调随后会像普通任务一样到达，只是完成时没有
    /// continuation 等待，改经 onOrphanedCompletion 上交。
    /// 找不到（任务已结束或从未存在）时什么都不做：
    /// 已下完的任务在会话重建时仍会补投递完成回调，
    /// 届时由委托回调里的孤儿兜底分支接住。
    func reclaimInFlight(matching url: URL, expectedSize: Int64, expectedSHA256: String) {
        self.expectedSize = expectedSize
        self.expectedSHA256 = expectedSHA256
        self.lastDownloadURL = url
        session.getAllTasks { [weak self] tasks in
            guard let self else { return }
            let match = tasks.compactMap { $0 as? URLSessionDownloadTask }
                .first { $0.originalRequest?.url == url && $0.state == .running }
            guard let match else { return }
            self.locked {
                guard self.currentTask == nil, self.orphanTask == nil else { return }
                self.orphanTask = match
                self.orphanBaselineBytes = match.countOfBytesReceived
                self.startDate = Date()
            }
        }
    }

    // MARK: - continuation 管理

    /// 登记一次新的下载等待，并重置本次下载的临时状态。
    private func beginContinuation(_ continuation: CheckedContinuation<URL, Error>) {
        lock.lock()
        generation = UUID()
        resumedBytes = 0
        self.continuation = continuation
        finishedFileURL = nil
        finishError = nil
        pauseRequested = false
        cancelRequested = false
        startDate = Date()
        lock.unlock()
    }

    /// 以成功结果恢复等待中的 continuation（只恢复一次）。
    private func completeContinuation(returning url: URL) {
        lock.lock()
        let pending = continuation
        continuation = nil
        currentTask = nil
        lock.unlock()
        pending?.resume(returning: url)
    }

    /// 以错误恢复等待中的 continuation（只恢复一次）。
    private func completeContinuation(throwing error: Error) {
        lock.lock()
        let pending = continuation
        continuation = nil
        currentTask = nil
        lock.unlock()
        pending?.resume(throwing: error)
    }

    /// 校验下载文件的大小与 SHA-256；不符时删除文件并抛错。
    private func validateDownloadedFile(_ fileURL: URL) throws -> URL {
        if expectedSize > 0,
           let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            if Int64(size) > expectedSize {
                try? FileManager.default.removeItem(at: fileURL)
                throw OTAError.fileTooLarge
            }
            if Int64(size) != expectedSize {
                try? FileManager.default.removeItem(at: fileURL)
                throw OTAError.checksumMismatch
            }
        }
        if !expectedSHA256.isEmpty {
            let digest = try OTASHA256.fileDigest(fileURL)
            if digest != expectedSHA256.lowercased() {
                try? FileManager.default.removeItem(at: fileURL)
                throw OTAError.checksumMismatch
            }
        }
        // 下载完整且校验通过，续传数据不再需要。
        try? FileManager.default.removeItem(at: resumeFileURL)
        lock.lock(); resumeData = nil; lock.unlock()
        return fileURL
    }

    /// Reads only the single main app’s bounded Info.plist. No archive entries are written to disk.
    static func validatePackage(_ url: URL, against manifest: OTAReleaseManifest) throws {
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              Int64(size) == manifest.fileSize,
              try OTASHA256.fileDigest(url) == manifest.sha256.lowercased() else {
            throw OTAError.checksumMismatch
        }
        let archive = try Archive(url: url, accessMode: .read)
        let entries = archive.filter { entry in
            let parts = entry.path.split(separator: "/", omittingEmptySubsequences: false)
            return parts.count == 3 && parts[0] == "Payload"
                && parts[1].hasSuffix(".app") && parts[2] == "Info.plist"
        }
        guard entries.count == 1, let entry = entries.first, entry.type == .file,
              entry.uncompressedSize <= 256 * 1024 else {
            throw OTAError.packageIdentityMismatch
        }
        var plist = Data()
        let crc = try archive.extract(entry, bufferSize: 16 * 1024) { bytes in
            guard plist.count + bytes.count <= 256 * 1024 else {
                throw OTAError.packageIdentityMismatch
            }
            plist.append(bytes)
        }
        guard crc == entry.checksum,
              let values = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any],
              let expectedID = manifest.bundleIdentifier,
              values["CFBundleIdentifier"] as? String == expectedID,
              values["CFBundleShortVersionString"] as? String == manifest.version,
              values["CFBundleVersion"] as? String == String(manifest.buildNumber) else {
            throw OTAError.packageIdentityMismatch
        }
        // 包型最终确认：读包内扩展组件标识判定真实形态，
        // 必须与清单有效包型一致。文件名与 variant 字段都
        // 可被改名/标注误导，包内组件不会；Free 清单配
        // Full 包（或反之）在此拦截，绝不交给安装器。
        // 历史 Aurora 清单只接受含隧道的 Full 形态。
        let appName = entry.path.split(separator: "/")[1]
        var componentIDs: Set<String> = [expectedID]
        let appexEntries = archive.filter { candidate in
            let parts = candidate.path.split(separator: "/", omittingEmptySubsequences: false)
            return parts.count == 5 && parts[0] == "Payload" && parts[1] == appName
                && parts[2] == "PlugIns" && parts[3].hasSuffix(".appex")
                && parts[4] == "Info.plist"
        }
        guard appexEntries.count <= 8 else {
            throw OTAError.packageIdentityMismatch
        }
        for appex in appexEntries {
            guard appex.type == .file, appex.uncompressedSize <= 256 * 1024 else {
                throw OTAError.packageIdentityMismatch
            }
            var appexPlist = Data()
            let appexCRC = try archive.extract(appex, bufferSize: 16 * 1024) { bytes in
                guard appexPlist.count + bytes.count <= 256 * 1024 else {
                    throw OTAError.packageIdentityMismatch
                }
                appexPlist.append(bytes)
            }
            guard appexCRC == appex.checksum,
                  let appexValues = try PropertyListSerialization.propertyList(
                      from: appexPlist, format: nil) as? [String: Any],
                  let appexID = appexValues["CFBundleIdentifier"] as? String,
                  appexID.hasPrefix(expectedID + "."),
                  componentIDs.insert(appexID).inserted else {
                throw OTAError.packageIdentityMismatch
            }
        }
        let packageVariant = OTAPackageVariant.installed(componentIDs: componentIDs)
        guard let packageVariant,
              manifest.effectiveVariant.accepts(installed: packageVariant) else {
            // 组件集恰为旧形态时，包与清单并无矛盾（它就
            // 是清单指向的旧版本包），只是形态走不了更新
            // 通道：拦截照旧失败关闭，但原因给官网直装
            // 指路，不再误报类型不一致。其余组合维持原
            // 原因一字不变。
            if packageVariant == nil,
               OTALegacyPackageShape.isLegacy(componentIDs: componentIDs) {
                throw OTAError.variantMismatch(LilaCopy.localized(
                    "下载的更新包是旧版本形态，无法通过更新页安装，此版本请用官网直装。",
                    "The downloaded update package is a legacy-format package and cannot be installed from the update page. Please use the official website direct install for this version."))
            }
            throw OTAError.variantMismatch(LilaCopy.localized(
                "下载的安装包类型与更新清单不一致，已拦截，不会交给安装器。",
                "The downloaded package type does not match the update manifest and was blocked. It will not be handed to the installer."))
        }
    }

    // MARK: - URLSessionDownloadDelegate

    /// 写入进度回调：计算速度与预计剩余时间后转发给订阅方。
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didResumeAtOffset fileOffset: Int64, expectedTotalBytes: Int64) {
        locked {
            if currentTask === downloadTask {
                resumedBytes = max(0, fileOffset)
                startDate = Date()
            } else if orphanTask === downloadTask {
                orphanBaselineBytes = max(orphanBaselineBytes, max(0, fileOffset))
                startDate = Date()
            }
        }
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        let isOrphan = locked({ orphanTask === downloadTask })
        guard locked({ currentTask === downloadTask }) || isOrphan else { return }
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedSize
        let fraction = total > 0 ? min(1.0, Double(totalBytesWritten) / Double(total)) : 0
        var speed: Double = 0
        var remaining: Double? = nil
        let (start, offset) = locked { (startDate, isOrphan ? orphanBaselineBytes : resumedBytes) }
        if let start {
            let elapsed = Date().timeIntervalSince(start)
            if elapsed > 0.1 {
                speed = Double(max(0, totalBytesWritten - offset)) / elapsed
                if speed > 0, total > totalBytesWritten {
                    remaining = Double(total - totalBytesWritten) / speed
                }
            }
        }
        onProgress?(OTADownloadProgress(bytesWritten: totalBytesWritten,
                                        totalBytes: total,
                                        fraction: fraction,
                                        speedBytesPerSecond: speed,
                                        estimatedRemainingSeconds: remaining))
    }

    /// 下载完成回调：系统会在本方法返回后删除临时文件，
    /// 因此必须在此同步把文件移入下载目录并记录路径，
    /// 真正的 continuation 恢复在 didCompleteWithError 中统一进行。
    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        let known = locked({ currentTask === downloadTask })
        var isOrphan = locked({ orphanTask === downloadTask })
        if !known, !isOrphan {
            // 上一进程的任务在会话重建时补投递完成：本进程
            // 还没来得及认领（getAllTasks 只认运行中的任务，
            // 已完成的查不到）。本下载器只服务一条通道+包型
            // 的下载，未知任务只可能是上一进程同一条线的
            // 下载；当场认领并落盘，随后 didCompleteWithError
            // 走孤儿分支上交，文件不随系统临时目录被清掉。
            // 若本进程已有别的任务在飞，则不认领，避免串线。
            isOrphan = locked {
                guard currentTask == nil, orphanTask == nil else { return false }
                orphanTask = downloadTask
                orphanBaselineBytes = downloadTask.countOfBytesReceived
                return true
            }
        }
        guard known || isOrphan else { return }
        let destination = store.downloadsDirectory
            .appendingPathComponent("pending-\(UUID().uuidString).ipa")
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            lock.lock()
            if isOrphan { orphanFileURL = destination } else { finishedFileURL = destination }
            lock.unlock()
        } catch {
            lock.lock(); finishError = OTAError.io(LilaCopy.localized("保存下载文件失败：", "Failed to save the downloaded file: ") + error.localizedDescription); lock.unlock()
        }
    }

    /// 任务结束回调：统一在此恢复 continuation，保证只恢复一次。
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        // 孤儿任务（进程重启后认领、或会话重建时补投递的
        // 上一进程任务）没有 continuation：下完的文件先按
        // 已知期望值校验，再经 onOrphanedCompletion 交上层
        // 按清单复验收尾；出错或校验不过则丢弃，上层保持
        // 可续传态，用户可继续/重下，不假装完成。
        if locked({ orphanTask === task }) {
            lock.lock()
            let file = orphanFileURL
            orphanFileURL = nil
            orphanTask = nil
            lock.unlock()
            guard error == nil, let file else {
                onOrphanedFailure?()
                return
            }
            if expectedSize > 0 || !expectedSHA256.isEmpty {
                guard let valid = try? validateDownloadedFile(file) else {
                    onOrphanedFailure?()
                    return
                }
                onOrphanedCompletion?(valid)
            } else {
                onOrphanedCompletion?(file)
            }
            return
        }
        lock.lock()
        guard currentTask === task else {
            lock.unlock()
            return
        }
        let file = finishedFileURL
        let moveError = finishError
        let wasPaused = pauseRequested
        let wasCancelled = cancelRequested
        lock.unlock()
        if let error {
            if wasPaused || wasCancelled {
                completeContinuation(throwing: OTAError.cancelled)
            } else {
                completeContinuation(throwing: OTAError.network(error.localizedDescription))
            }
            return
        }
        if let moveError {
            completeContinuation(throwing: moveError)
        } else if let file {
            completeContinuation(returning: file)
        } else {
            completeContinuation(throwing: OTAError.network(LilaCopy.localized("下载结束但未找到本地文件", "Download finished but the local file was not found")))
        }
    }

    /// 后台会话事件全部交付完毕：取走系统在唤醒时交给
    /// App 的完成处理器并调用，释放系统快照。处理器由
    /// App 入口的 handleEventsForBackgroundURLSession 按
    /// 会话标识存入登记处；无登记时什么都不做。
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        guard let identifier = session.configuration.identifier,
              let handler = OTABackgroundCompletionRegistry.take(for: identifier) else {
            return
        }
        handler()
    }
}
