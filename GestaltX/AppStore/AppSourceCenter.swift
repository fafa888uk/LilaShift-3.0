// SPDX-License-Identifier: GPL-3.0-only
// App source store centre: subscriptions, catalog fetching,
// one-tap download -> verify -> sign -> install, and the
// expiry auto-update loop wired into SigningCenter renewal
// and SideloadCenter update tracking. Original implementation;
// see AppSourceCore.swift for the licence note.
import Combine
import Foundation

enum AppSourceIssue: String, LocalizedError {
    case invalidURL, duplicate, unsafe, large, mismatch, encrypted
    case noDownload, busy, network, invalidSource, renameNeeded
    case parseTimeout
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
            return LilaCopy.localized("源内容无法解析，不是有效的 AltStore/ESign 格式源。",
                                      "The source could not be parsed; it is not a valid AltStore/ESign-format source.")
        case .parseTimeout:
            return LilaCopy.localized("源文件解析超时：源内容过大或格式异常，已停止读取，请稍后重试或联系源作者。",
                                      "Timed out parsing the source: it is too large or malformed. Reading stopped; retry later or contact the source author.")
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
        case is URLError:
            return AppSourceIssue.network.errorDescription ?? ""
        case is DecodingError:
            return AppSourceIssue.invalidSource.errorDescription ?? ""
        default:
            return LilaCopy.localized("操作失败：\(error.localizedDescription)",
                                      "Failed: \(error.localizedDescription)")
        }
    }
}

/// Bounded HTTPS downloads for catalogs and IPAs. Reuses the
/// sideload tracker's redirect/size guard; a source never
/// receives any local inventory or signing material.
actor AppSourceReader {
    private func download(_ url: URL, maximum: Int64) async throws -> URL {
        guard AppSourceFormat.isSafeHTTPS(url) else { throw AppSourceIssue.unsafe }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = maximum > 10_000_000 ? 600 : 45
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let delegate = SideloadHTTPS(limit: maximum)
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(
            "LilaShift/\(GestaltBrand.version) (\(GestaltBrand.build))",
            forHTTPHeaderField: "User-Agent")
        let (temp, response) = try await session.download(for: request)
        do {
            guard let http = response as? HTTPURLResponse, let final = http.url,
                  AppSourceFormat.isSafeHTTPS(final) else { throw AppSourceIssue.unsafe }
            guard http.statusCode == 200 else { throw AppSourceIssue.network }
            guard let count = try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  count > 0, count <= maximum else { throw AppSourceIssue.large }
            return temp
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }

    /// Parse deadline: the download is bounded (32MB cap) but
    /// parsing used to be unbounded, so a pathological source
    /// could leave the row spinning forever with no error. Parse
    /// on a task raced against a deadline; expiry surfaces as a
    /// concrete failure message in the source row instead of an
    /// endless spinner.
    static let parseDeadlineSeconds: UInt64 = 20

    func fetchCatalog(_ url: URL) async throws -> AppSourceCatalog {
        let file = try await download(url, maximum: 32 << 20)
        defer { try? FileManager.default.removeItem(at: file) }
        let data = try Data(contentsOf: file)
        return try await withThrowingTaskGroup(of: AppSourceCatalog.self) { group in
            group.addTask(priority: .userInitiated) {
                try AppSourceFormat.parse(data)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: Self.parseDeadlineSeconds * 1_000_000_000)
                throw AppSourceIssue.parseTimeout
            }
            let catalog = try await group.next()!
            group.cancelAll()
            return catalog
        }
    }

    /// Download one IPA and verify it really is the app and
    /// version the source advertised before it reaches signing.
    func fetchIPA(app: AppSourceApp, version: AppSourceVersion) async throws -> URL {
        guard let url = version.downloadURL, version.isInstallable else {
            throw AppSourceIssue.noDownload
        }
        let file = try await download(url, maximum: 1 << 30)
        do {
            let info = try DVTIPAPackageInspector.inspect(file)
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
    private static let linksKey = "aurora.appSource.links.v1"
    private static let autoUpdateKey = "aurora.appSource.autoUpdate.v1"

    private let reader = AppSourceReader()
    private let defaults: UserDefaults

    @Published private(set) var subscriptions: [AppSourceSubscription] = []
    @Published private(set) var catalogs: [String: AppSourceCatalog] = [:]
    @Published private(set) var sourceErrors: [String: String] = [:]
    @Published private(set) var loadingSources: Set<String> = []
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

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        autoUpdateRequested = defaults.bool(forKey: Self.autoUpdateKey)
        if let data = defaults.data(forKey: Self.subscriptionsKey),
           let decoded = try? JSONDecoder().decode([AppSourceSubscription].self, from: data) {
            subscriptions = decoded.map { sub in
                var sub = sub
                if let fixed = AppSourceFormat.validatedSourceURL(sub.url.absoluteString) {
                    sub.url = fixed
                }
                return sub
            }
        }
        if let data = defaults.data(forKey: Self.linksKey),
           let decoded = try? JSONDecoder().decode(
               [String: AppSourceInstalledLink].self, from: data) {
            links = decoded
        }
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

    func addSource(_ text: String) async {
        guard let url = AppSourceFormat.validatedSourceURL(text) else {
            record(AppSourceIssue.invalidURL.errorDescription ?? "", failed: true)
            return
        }
        guard !subscriptions.contains(where: { $0.url == url }) else {
            record(AppSourceIssue.duplicate.errorDescription ?? "", failed: true)
            return
        }
        let subscription = AppSourceSubscription(url: url)
        subscriptions.append(subscription)
        persist()
        await refreshSource(subscription)
    }

    func removeSource(_ subscription: AppSourceSubscription) {
        subscriptions.removeAll { $0.id == subscription.id }
        catalogs[subscription.id] = nil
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
        guard !loadingSources.contains(subscription.id) else { return }
        loadingSources.insert(subscription.id)
        defer { loadingSources.remove(subscription.id) }
        do {
            let catalog = try await reader.fetchCatalog(subscription.url)
            guard subscriptions.contains(where: { $0.id == subscription.id }) else { return }
            catalogs[subscription.id] = catalog
            sourceErrors[subscription.id] = nil
            if let name = catalog.name, !name.isEmpty,
               let index = subscriptions.firstIndex(where: { $0.id == subscription.id }),
               subscriptions[index].name != name {
                subscriptions[index].name = name
                persist()
            }
        } catch {
            guard subscriptions.contains(where: { $0.id == subscription.id }) else { return }
            sourceErrors[subscription.id] = AppSourceIssue.message(for: error)
        }
    }

    func refreshAllSources() async {
        for subscription in subscriptions {
            await refreshSource(subscription)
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
            record(AppSourceIssue.message(for: error), failed: true)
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
                catalogs[link.sourceURL.absoluteString] = catalog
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
