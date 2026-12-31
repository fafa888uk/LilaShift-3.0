// SPDX-License-Identifier: AGPL-3.0-only
import BackgroundTasks
import Combine
import Foundation
import UserNotifications

enum SideloadIssue: String, LocalizedError {
    case source, missing, version, feed, unsafe, large, notifications, busy, mismatch, noRelease
    case incomplete, network, invalid, interrupted, storage, schedule, other
    var errorDescription: String? { AL("tracker.error." + rawValue) }

    /// User-facing text for a failed check, categorized so the
    /// stored per-app error matches the documented error copy.
    static func message(for error: Error) -> String {
        switch error {
        case let issue as SideloadIssue: return issue.errorDescription ?? AL("tracker.error.other")
        case let issue as AppSourceIssue: return AppSourceIssue.packageMessage(for: issue)
        case is DVTInstallError: return AL("tracker.error.invalid")
        case let device as DVTError: return L(device.messageKey)
        case is CancellationError: return AL("tracker.error.interrupted")
        case is URLError: return AL("tracker.error.network")
        case is DecodingError: return AL("tracker.error.invalid")
        case let failure as NSError where failure.domain == "HTTP":
            return AL("tracker.error.invalid")
        default: return AL("tracker.error.other")
        }
    }
}

actor SideloadReader {
    struct Check: Sendable {
        var app: TrackedApp
        let update: AvailableUpdate?
    }

    static func validate(id: String, source: String, channel: UpdateChannel) throws -> TrackedApp {
        let rule = #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#
        guard id.count <= 255, id.range(of: rule, options: .regularExpression) != nil else { throw SideloadIssue.source }
        var item = TrackedApp(id: id, name: id, installedVersion: "", channel: channel)
        if source.count <= 200, source.range(of: #"^[a-zA-Z0-9-]+/[a-zA-Z0-9_.-]+$"#, options: .regularExpression) != nil,
           !source.hasSuffix("/."), !source.hasSuffix("/..") {
            item.githubRepo = source
        } else if let url = URL(string: source), SideloadHTTPS.allowed(url), url.query == nil {
            item.altStoreSourceURL = url
        } else { throw SideloadIssue.source }
        return item
    }

    private func installed(_ id: String) async throws -> String {
        let transport = DVTFFITransport(pairingStore: DVTPairingStore())
        do {
            _ = try await transport.verifyPairing()
            try await transport.persistPairingFileIfNeeded()
            _ = try await transport.createTunnel()
            try await transport.persistPairingFileIfNeeded()
            let app = try await transport.makeInstallTransport().lookupInstalledApp(bundleID: id)
            guard let app, app.bundleID == id else { throw SideloadIssue.missing }
            guard let version = app.version, VersionCompare.isValidVersion(version)
            else { throw SideloadIssue.version }
            await transport.close()
            return version
        } catch {
            await transport.close()
            throw error
        }
    }

    /// One bounded download through the shared BoundedDownloader
    /// (P0-6): same ephemeral session, redirect/size guards,
    /// 25 s stall and size-based total budget as the copy this
    /// replaces, with the tracker's own failures preserved —
    /// a non-200 answer still surfaces as an NSError in the
    /// "HTTP" domain carrying the status code, which
    /// `SideloadIssue.message(for:)` maps to the invalid-feed
    /// copy exactly as before.
    private func download(_ url: URL, maximum: Int64) async throws -> URL {
        guard SideloadHTTPS.allowed(url) else { throw SideloadIssue.unsafe }
        do {
            return try await BoundedDownloader.shared.download(
                url, maximum: maximum,
                budget: .sizeBased(maximum: maximum),
                validateURL: { SideloadHTTPS.allowed($0) })
        } catch let error as BoundedDownloadError {
            switch error {
            case .unsafeURL: throw SideloadIssue.unsafe
            case .tooLarge: throw SideloadIssue.large
            case .httpStatus(let http): throw NSError(domain: "HTTP", code: http.statusCode)
            }
        }
    }

    /// All releases within the documented limit: 100 per page, at
    /// most 10 pages. A full tenth page means more may exist beyond
    /// the limit, so the check fails as incomplete and the previous
    /// result is kept instead of reporting a truncated answer.
    private func githubReleases(repo: String) async throws -> [GitHubRelease] {
        var all: [GitHubRelease] = []
        var page = 1
        while true {
            guard let url = SideloadUpdateTracker.releasesURL(repo: repo, page: page)
            else { throw SideloadIssue.source }
            let file = try await download(url, maximum: 8 << 20)
            let releases: [GitHubRelease]
            do {
                releases = try JSONDecoder().decode(
                    [GitHubRelease].self, from: Data(contentsOf: file))
            } catch {
                try? FileManager.default.removeItem(at: file)
                throw error
            }
            try? FileManager.default.removeItem(at: file)
            all += releases
            try Task.checkCancellation()
            switch SideloadUpdateTracker.pagination(afterPage: page,
                                                    receivedCount: releases.count) {
            case .complete: return all
            case .nextPage(let next): page = next
            case .incomplete: throw SideloadIssue.incomplete
            }
        }
    }

    func check(_ item: TrackedApp) async throws -> Check {
        var app = item
        app.installedVersion = try await installed(item.id)
        try Task.checkCancellation()
        let update: AvailableUpdate?
        if let repo = item.githubRepo {
            let releases = try await githubReleases(repo: repo)
            guard releases.contains(where: {
                !$0.draft && VersionCompare.isValidVersion($0.tagName)
                    && (app.channel == .beta || (!$0.prerelease && !SideloadUpdateTracker.prerelease($0.tagName)))
            }) else { throw SideloadIssue.noRelease }
            update = SideloadUpdateTracker.update(from: releases, for: app)
        } else {
            guard let source = item.altStoreSourceURL else { throw SideloadIssue.source }
            let file = try await download(source, maximum: 8 << 20)
            defer { try? FileManager.default.removeItem(at: file) }
            let data = try Data(contentsOf: file)
            let catalog = try JSONDecoder().decode(SideloadUpdateTracker.AltStoreSource.self, from: data)
            guard let entry = catalog.apps.first(where: { $0.bundleIdentifier == item.id }) else {
                throw SideloadIssue.feed
            }
            let versions = (entry.versions?.isEmpty == false ? entry.versions?.map(\.version) : entry.version.map { [$0] }) ?? []
            guard versions.contains(where: {
                VersionCompare.isValidVersion($0)
                    && (app.channel == .beta || !SideloadUpdateTracker.prerelease($0))
            })
            else { throw SideloadIssue.noRelease }
            app.name = entry.name
            update = SideloadUpdateTracker.update(from: catalog, for: app)
        }
        return Check(app: app, update: update)
    }

    func fetchUpdate(_ update: AvailableUpdate) async throws -> URL {
        guard update.downloadAmbiguous != true, let url = update.downloadURL, SideloadHTTPS.allowed(url)
        else { throw SideloadIssue.unsafe }
        let offered = AppSourceVersion(version: update.version, downloadURL: url,
                                       size: update.exactBytes, sha256: update.sha256)
        let (file, info) = try await AppSourceReader.fetchInspected(offered, exactSize: update.exactBytes)
        do {
            try Task.checkCancellation()
            guard info.bundleID == update.appID, let version = info.version,
                  VersionCompare.isValidVersion(version), VersionCompare.isValidVersion(update.version),
                  VersionCompare.compare(version, update.version) == 0 else { throw SideloadIssue.mismatch }
            return file
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    func discard(_ url: URL) { try? FileManager.default.removeItem(at: url) }
}

@MainActor
final class SideloadCenter: ObservableObject {
    static let shared = SideloadCenter()
    private static let taskID = LilaBackgroundTaskID.resolve("com.fafa.lilashift.aurora.sideload.refresh")
    private static let storeKey = "aurora.tracked.v1"
    private static let stateKey = "aurora.tracked.state.v2"
    private static let legacyDatesKey = "aurora.tracked.checkedAt.v1"
    private static let alertsKey = "aurora.tracked.alerts"
    private let reader = SideloadReader()
    private let notifications = UNUserNotificationCenter.current()
    @Published private(set) var apps: [TrackedApp] = []
    /// Independent per-app check history, persisted across launches.
    @Published private(set) var states: [String: SideloadCheckState] = [:]
    @Published private(set) var checking: Set<String> = []
    private var refreshTasks: [String: (token: UUID, task: Task<Bool, Never>)] = [:]
    @Published private(set) var schedulingIssue = ""
    @Published private(set) var busy = false
    @Published private(set) var alerts = UserDefaults.standard.bool(forKey: "aurora.tracked.alerts")
    @Published var issue = ""
    @Published var incoming: AvailableUpdate?
    @Published var showSigning = false
    @Published var showTracking = false

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { task in
            let work = Task { @MainActor in
                guard shared.alerts, !shared.apps.isEmpty else { return true }
                shared.scheduleNext()
                return await shared.refresh(dueOnly: true)
            }
            task.expirationHandler = { work.cancel() }
            Task {
                let success = await work.value
                task.setTaskCompleted(success: success && !work.isCancelled)
            }
        }
    }

    /// Background refresh is scheduled for the nearest per-app
    /// eligible time, so a failed app retries after 15 minutes
    /// without waiting for apps that succeeded.
    private func scheduleNext() {
        guard alerts, !apps.isEmpty else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskID)
            return
        }
        let task = BGAppRefreshTaskRequest(identifier: Self.taskID)
        task.earliestBeginDate = SideloadCheckState.earliestNextEligible(
            in: apps.map { states[$0.id] ?? SideloadCheckState() }, at: Date())
        do { try BGTaskScheduler.shared.submit(task) }
        catch { schedulingIssue = AL("tracker.error.schedule"); return }
        schedulingIssue = ""
    }

    private init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.storeKey) {
            do { apps = try JSONDecoder().decode([TrackedApp].self, from: data) }
            catch { issue = AL("tracker.error.storage") }
        }
        if let data = defaults.data(forKey: Self.stateKey) {
            do { states = try JSONDecoder().decode([String: SideloadCheckState].self, from: data) }
            catch { issue = AL("tracker.error.storage") }
        } else {
            migrateLegacyState(defaults)
        }
    }

    /// Carry over the old global last-checked dates and per-app
    /// notified versions into per-app state, once.
    private func migrateLegacyState(_ defaults: UserDefaults) {
        let dates = defaults.dictionary(forKey: Self.legacyDatesKey) as? [String: Date] ?? [:]
        for app in apps {
            var state = SideloadCheckState()
            if let date = dates[app.id] {
                state.lastAttemptAt = date
                state.lastSuccessAt = date
            }
            if let notified = defaults.string(forKey: "aurora.sideload." + app.id) {
                state.notifiedVersion = VersionCompare.normalized(notified)
            }
            if state != SideloadCheckState() { states[app.id] = state }
        }
        guard !states.isEmpty else { return }
        persist()
        defaults.removeObject(forKey: Self.legacyDatesKey)
        for app in apps { defaults.removeObject(forKey: "aurora.sideload." + app.id) }
    }

    private func persist() {
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(apps), forKey: Self.storeKey)
            UserDefaults.standard.set(try JSONEncoder().encode(states), forKey: Self.stateKey)
        } catch { issue = AL("tracker.error.storage") }
    }

    func add(id: String, source: String, channel: UpdateChannel) throws {
        let app = try SideloadReader.validate(id: id.trimmingCharacters(in: .whitespacesAndNewlines),
            source: source.trimmingCharacters(in: .whitespacesAndNewlines), channel: channel)
        remove(app.id)
        apps.append(app)
        persist()
        scheduleNext()
    }

    func remove(_ id: String) {
        // Deleting one app cancels only its own check; the late
        // result is discarded by the snapshot check in checkOne.
        refreshTasks[id]?.task.cancel()
        apps.removeAll { $0.id == id }
        states[id] = nil
        let key = "aurora.sideload." + id
        notifications.removeDeliveredNotifications(withIdentifiers: [key])
        notifications.removePendingNotificationRequests(withIdentifiers: [key])
        UserDefaults.standard.removeObject(forKey: key)
        persist()
        scheduleNext()
    }

    func setAlerts(_ enabled: Bool) async {
        do {
            if enabled {
                let granted = try await notifications.requestAuthorization(options: [.alert, .sound])
                guard granted else { throw SideloadIssue.notifications }
            } else {
                notifications.removePendingNotificationRequests(withIdentifiers: apps.map { "aurora.sideload." + $0.id })
            }
            alerts = enabled
            UserDefaults.standard.set(enabled, forKey: Self.alertsKey)
            issue = ""
            scheduleNext()
            if enabled { await refresh(dueOnly: true) }
        } catch { issue = SideloadIssue.message(for: error) }
    }

    /// Ignore the currently shown version: no prompt, no
    /// notification, until a different version or a resume.
    func ignore(id: String) {
        guard var state = states[id], let update = state.visibleUpdate else { return }
        state.ignore(version: update.version)
        states[id] = state
        let key = "aurora.sideload." + id
        notifications.removeDeliveredNotifications(withIdentifiers: [key])
        notifications.removePendingNotificationRequests(withIdentifiers: [key])
        persist()
    }

    func resume(id: String) async {
        guard var state = states[id], state.ignoredVersion != nil else { return }
        state.resumeAlerts()
        states[id] = state
        persist()
        if !alerts {
            issue = LilaCopy.localized("已恢复提醒，但更新通知总开关未打开。",
                                       "Alerts resumed, but update notifications are turned off.")
        }
        if let update = state.visibleUpdate {
            do { try await notify(update) }
            catch { issue = SideloadIssue.message(for: error) }
        }
    }

    private func notify(_ update: AvailableUpdate) async throws {
        guard alerts, var state = states[update.appID], state.shouldNotify(update) else { return }
        let settings = await notifications.notificationSettings()
        guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else {
            throw SideloadIssue.notifications
        }
        let text = SideloadUpdateTracker.notificationText(for: update)
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = AL(update.isPrerelease ? "tracker.betaReady" : "tracker.ready")
        content.sound = NotificationAudio.current
        content.userInfo = ["trackedID": update.appID, "version": update.version]
        try await notifications.add(UNNotificationRequest(
            identifier: "aurora.sideload." + update.appID, content: content, trigger: nil))
        // Reload: the user may have ignored or deleted this app
        // while the notification was being scheduled. Never let
        // the stale copy overwrite that choice.
        guard var current = states[update.appID],
              apps.contains(where: { $0.id == update.appID }),
              !current.isIgnored(update.version) else {
            notifications.removeDeliveredNotifications(
                withIdentifiers: ["aurora.sideload." + update.appID])
            notifications.removePendingNotificationRequests(
                withIdentifiers: ["aurora.sideload." + update.appID])
            return
        }
        current.markNotified(update)
        states[update.appID] = current
        persist()
    }

    func refreshIfDue() async {
        guard alerts, !apps.isEmpty else { return }
        await refresh(dueOnly: true)
    }

    /// Check tracked apps independently: each app has its own
    /// task, so one slow or cancelled check never blocks adding,
    /// deleting, ignoring or refreshing another app. Manual checks
    /// cover every targeted app; automatic checks (`dueOnly`) skip
    /// apps still inside their own success/failure window. Returns
    /// whether every checked app succeeded.
    @discardableResult
    func refresh(only id: String? = nil, dueOnly: Bool = false) async -> Bool {
        guard !SigningCenter.shared.busy else {
            issue = AL("tracker.error.busy")
            return false
        }
        let now = Date()
        let targets = apps.filter { app in
            (id == nil || app.id == id)
                && !checking.contains(app.id)
                && (!dueOnly || (states[app.id] ?? SideloadCheckState()).isDue(at: now))
        }
        guard !targets.isEmpty else { return id == nil }
        issue = ""
        var tasks: [(String, UUID, Task<Bool, Never>)] = []
        for item in targets {
            let token = UUID()
            let task = Task { await self.checkOne(item) }
            refreshTasks[item.id] = (token, task)
            tasks.append((item.id, token, task))
        }
        // Unstructured per-app tasks do not inherit cancellation
        // (background-task expiry), so forward it explicitly.
        let allSucceeded = await withTaskCancellationHandler {
            var succeeded = true
            for (appID, token, task) in tasks {
                if !(await task.value) { succeeded = false }
                if refreshTasks[appID]?.token == token { refreshTasks[appID] = nil }
            }
            return succeeded
        } onCancel: {
            for (_, _, task) in tasks { task.cancel() }
        }
        scheduleNext()
        return allSucceeded && !Task.isCancelled
    }

    /// Cancel one app's in-flight check. History is kept as-is;
    /// a cancelled check records neither success nor failure.
    func cancelCheck(id: String) {
        refreshTasks[id]?.task.cancel()
    }

    private func checkOne(_ item: TrackedApp) async -> Bool {
        guard !checking.contains(item.id) else { return false }
        checking.insert(item.id)
        defer { checking.remove(item.id) }
        do {
            let result = try await reader.check(item)
            try Task.checkCancellation()
            // The user edited or deleted this app mid-check: the
            // result describes the old configuration, discard it.
            guard let position = apps.firstIndex(where: { $0.id == item.id }),
                  apps[position] == item else { return false }
            apps[position] = result.app
            var state = states[item.id] ?? SideloadCheckState()
            state.recordSuccess(update: result.update, at: Date())
            states[item.id] = state
            persist()
            if let update = result.update {
                do { try await notify(update) }
                catch { issue = SideloadIssue.message(for: error) }
            }
            return true
        } catch is CancellationError {
            return false
        } catch {
            guard apps.contains(where: { $0 == item }) else { return false }
            var state = states[item.id] ?? SideloadCheckState()
            state.recordFailure(SideloadIssue.message(for: error), at: Date())
            states[item.id] = state
            persist()
            return false
        }
    }

    /// A tapped (possibly old) notification: re-check that app and
    /// either present the exact version or land on the tracking
    /// page with the reason it cannot be presented.
    func follow(id: String, version: String) async {
        guard apps.contains(where: { $0.id == id }) else {
            issue = LilaCopy.localized("该应用已不在跟踪列表中。",
                                       "This app is no longer being tracked.")
            showTracking = true
            return
        }
        while checking.contains(id) && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
        }
        guard !Task.isCancelled else { return }
        await refresh(only: id)
        let state = states[id]
        if state?.lastError == nil,
           let update = state?.visibleUpdate,
           VersionCompare.normalized(update.version) == VersionCompare.normalized(version),
           update.downloadURL != nil {
            incoming = update
            return
        }
        if let error = state?.lastError {
            issue = error
        } else if let update = state?.lastUpdate,
                  VersionCompare.normalized(update.version) == VersionCompare.normalized(version) {
            issue = state?.isIgnored(update.version) == true
                ? LilaCopy.localized("该版本已被忽略，可在下方恢复提醒。",
                                     "This version is ignored; resume alerts below.")
                : LilaCopy.localized("该版本没有可唯一确定的 IPA，无法直接签名。",
                                     "No unique IPA could be identified for this version.")
        } else {
            issue = LilaCopy.localized("该版本已不是最新可用版本，请查看下方跟踪结果。",
                                       "That version is no longer the available update; see the tracking result below.")
        }
        showTracking = true
    }

    func importForSigning(_ update: AvailableUpdate) async {
        guard !busy else { return }
        // Tracking LilaShift itself: its packages are refused
        // by the signing centre's self-package guard. Explain
        // in this scene's terms instead of forwarding the
        // signing page's renewal wording (audit S2).
        guard update.appID != OTAConfig.releaseBundleIdentifier else {
            issue = LilaCopy.localized(
                "跟踪的应用是紫序自身，下载的更新包不能按普通应用签名；紫序更新请走「软件更新」，或用签名页的续签功能。",
                "The tracked app is LilaShift itself; its update package cannot be signed like a regular app. Update LilaShift from Software Update, or use the Signing page's renewal.")
            return
        }
        busy = true
        defer { busy = false }
        do {
            let file = try await reader.fetchUpdate(update)
            guard !Task.isCancelled else { await reader.discard(file); return }
            let ok = await SigningCenter.shared.importIPA(file)
            await reader.discard(file)
            guard ok else { issue = SigningCenter.shared.message; return }
            if showTracking { showTracking = false; try? await Task.sleep(for: .milliseconds(450)) }
            showSigning = true
        } catch { issue = SideloadIssue.message(for: error) }
    }
}
