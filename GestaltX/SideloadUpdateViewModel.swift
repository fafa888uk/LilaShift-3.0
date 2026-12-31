// SPDX-License-Identifier: GPL-3.0-only
import BackgroundTasks
import Combine
import Foundation

@MainActor
final class SideloadUpdateViewModel: ObservableObject {
    static let shared = SideloadUpdateViewModel()
    @Published private(set) var library = SideloadUpdateLibrary()
    @Published private(set) var ready = false
    @Published private(set) var storageProblem = false
    @Published private(set) var busy = false
    @Published private(set) var importing = false
    @Published private(set) var savingCredential = false
    @Published private(set) var downloadingID: String?
    @Published private(set) var downloadStatus = ""
    @Published var message: String?
    @Published var shareItem: SideloadShareItem?

    private let store = SideloadTrackingStore()
    private var fetcher = SideloadReleaseFetcher()
    private var lastForegroundCheck: Date?
    private var loading: Task<SideloadUpdateLibrary, Error>?
    private var saving: Task<Void, Never>?
    private var revision: UInt64 = 0
    private var transfer: Task<Void, Never>?
    private var input: Task<Void, Never>?
    private var transferID: UUID?
    private var inputID: UUID?

    var badgeCount: Int { SideloadUpdateEvaluator.badgeCount(library) }

    private func load() async {
        guard !ready else { return }
        if loading == nil { loading = Task { try await store.load() } }
        guard let loading else { return }
        defer { self.loading = nil }
        do {
            let saved = try await loading.value
            guard !ready else { return }
            library = saved
            ready = true
            storageProblem = false
        } catch {
            // In particular, do not overwrite a locked or unreadable file.
            storageProblem = true
        }
    }

    private func commit(_ next: SideloadUpdateLibrary) {
        guard ready else { return }
        library = next
        revision &+= 1
        saving?.cancel()
        saving = Task { [store, revision] in
            guard !Task.isCancelled else { return }
            do {
                try await store.save(next, revision: revision)
                if revision == self.revision { storageProblem = false }
            } catch {
                if revision == self.revision { storageProblem = true }
            }
        }
    }

    func retryStorage() async {
        if ready { commit(library) }
        else {
            await load()
            if ready { updateBackgroundSchedule(); checkOnForeground() }
        }
    }

    // MARK: - Lifecycle
    func appear() async {
        await load()
        guard ready, !Task.isCancelled else { return }
        updateBackgroundSchedule()
        checkOnForeground()
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(1800)) } catch { return }
            guard !Task.isCancelled else { return }
            await checkAll()
        }
    }

    func leave() {
        cancelDownload()
        inputID = nil
        input?.cancel()
        input = nil
        importing = false
    }

    private var monitoring: Bool { library.apps.contains { $0.monitorUpdates && !$0.repo.isEmpty } }

    private func updateBackgroundSchedule() {
        guard ready else { return }
        if monitoring { SideloadBackgroundRefresh.schedule() }
        else { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: SideloadBackgroundRefresh.identifier) }
    }

    nonisolated static func runBackgroundCheck(_ task: BGAppRefreshTask) {
        let work = Task { @MainActor in
            let model = SideloadUpdateViewModel.shared
            await model.load()
            model.updateBackgroundSchedule()
            let ok = await model.checkAll(background: true)
            await model.saving?.value
            task.setTaskCompleted(success: ok && !model.storageProblem && !Task.isCancelled)
        }
        task.expirationHandler = { work.cancel() }
    }

    func checkOnForeground() {
        guard ready, monitoring, !busy else { return }
        if let last = lastForegroundCheck, Date().timeIntervalSince(last) < 300 { return }
        lastForegroundCheck = Date()
        Task { await checkAll() }
    }

    @discardableResult
    func checkAll(background: Bool = false) async -> Bool {
        guard ready, !busy, !savingCredential, !Task.isCancelled else { return false }
        busy = true
        defer { busy = false }
        let credential = await store.credential()
        let snapshots = library.apps.filter { $0.monitorUpdates && !$0.repo.isEmpty }
        var ok = true
        for app in snapshots {
            guard !Task.isCancelled else { return false }
            guard library.currentIndex(for: app) != nil else { continue }
            do {
                let release = try await fetcher.latestRelease(
                    repo: app.repo, channel: app.channel, token: credential)
                try Task.checkCancellation()
                // A deletion, new repository or channel change during await
                // invalidates this response. Never use an old array offset.
                guard let index = library.currentIndex(for: app) else { continue }
                var next = library
                var row = next.apps[index]
                var incoming = release
                if let previous = row.latestRelease, previous.tag == incoming?.tag,
                   previous.assets == incoming?.assets, previous.verifiedPackage != nil {
                    incoming?.verifiedPackage = previous.verifiedPackage
                    incoming?.build = previous.build
                }
                row.latestRelease = incoming
                row.lastChecked = Date()
                if let incoming, SideloadUpdateEvaluator.hasUpdate(row),
                   !row.notifiedReleases.contains(incoming.tag), row.lastNotifiedTag != incoming.tag {
                    row.notifiedReleases.append(incoming.tag)
                    row.lastNotifiedTag = incoming.tag
                    SideloadNotifier.postUpdate(app: row, release: incoming)
                }
                next.apps[index] = row
                commit(next)
            } catch {
                guard !Task.isCancelled else { return false }
                guard library.currentIndex(for: app) != nil else { continue }
                ok = false
                if !background {
                    message = LilaCopy.localized("检查更新失败，请核对仓库和网络后重试。",
                                                 "Update check failed. Check the repository and connection.")
                }
                if let problem = error as? SideloadFetchError, case .rateLimited = problem {
                    if !background {
                        message = LilaCopy.localized("检查次数已达限制，请稍后再试。", "Check limit reached. Try again later.")
                    }
                    break
                }
            }
        }
        return ok && !Task.isCancelled
    }

    // MARK: - Editing
    @discardableResult
    func addApp(name: String, repo: String, bundleId: String,
                version: String, build: String, channel: SideloadChannel) -> Bool {
        let values = [name, repo, bundleId, version, build].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let repo = values[1], bundle = values[2]
        guard !bundle.isEmpty || !repo.isEmpty,
              repo.isEmpty || SideloadReleaseFetcher.validRepository(repo),
              bundle.isEmpty || SideloadImporter.validID(bundle),
              values[0].utf8.count <= 1024, values[3].utf8.count <= 128, values[4].utf8.count <= 128 else {
            message = LilaCopy.localized("请核对包名和仓库格式（owner/repo）。", "Check the bundle ID and repository (owner/repo).")
            return false
        }
        let app = TrackedSideloadApp(
            name: values[0].isEmpty ? (bundle.isEmpty ? repo : bundle) : values[0],
            repo: repo, bundleId: bundle, installedVersion: values[3],
            installedBuild: values[4].isEmpty ? nil : values[4], channel: channel,
            installationConfirmed: !values[3].isEmpty, monitorUpdates: !repo.isEmpty)
        guard merge([app]) else { return false }
        if app.monitorUpdates { SideloadNotifier.requestAuthorization() }
        return true
    }

    private func merge(_ apps: [TrackedSideloadApp]) -> Bool {
        guard ready else { return false }
        var next = library
        do { try next.merge(apps) }
        catch {
            message = LilaCopy.localized("追踪条目过多，请分批整理。", "Too many tracked apps. Review the list and retry.")
            return false
        }
        commit(next)
        updateBackgroundSchedule()
        return true
    }

    func removeApp(_ app: TrackedSideloadApp) {
        if downloadingID == app.id { cancelDownload() }
        var next = library
        next.apps.removeAll { $0.id == app.id }
        next.pendingInstalls.removeAll { $0.appID == app.id }
        commit(next)
        updateBackgroundSchedule()
    }

    func importSourceURL(_ raw: String) {
        guard let url = AppSourceFormat.validatedSourceURL(raw) else {
            message = AppSourceIssue.invalidURL.errorDescription
            return
        }
        read(.remote(url))
    }

    func read(_ action: SideloadTrackingInput) {
        guard !importing, ready else { return }
        let id = UUID()
        importing = true
        inputID = id
        input = Task {
            defer {
                if inputID == id { inputID = nil; input = nil; importing = false }
            }
            do {
                let additions = try await action.read()
                guard !Task.isCancelled, inputID == id, merge(additions) else { return }
                switch action {
                case .manifest:
                    message = LilaCopy.localized("清单已导入。", "Manifest imported.")
                case .ipa:
                    message = LilaCopy.localized("已从 IPA 读取版本，仅作追踪记录，不代表已安装。",
                                                 "Version recorded from IPA. This does not confirm installation.")
                case .source, .remote:
                    message = LilaCopy.localized("已合并应用条目。添加仓库和已装版本后可检查更新。",
                                                 "Apps merged. Add the repository and installed version to check for updates.")
                }
            } catch {
                guard !Task.isCancelled, inputID == id else { return }
                message = LilaCopy.localized("导入失败，请检查文件格式、大小或网络。已有记录已保留。",
                                             "Import failed. Check the format, size or network. Existing records were kept.")
            }
        }
    }

    // MARK: - Confirmed handoff
    func cancelDownload() {
        transferID = nil
        transfer?.cancel()
        transfer = nil
        downloadingID = nil
        downloadStatus = ""
    }

    func downloadAndHandOver(_ app: TrackedSideloadApp, asset: SideloadReleaseAsset) {
        guard ready, transferID == nil, shareItem == nil else { return }
        let id = UUID()
        downloadingID = app.id
        transferID = id
        downloadStatus = LilaCopy.localized("正在下载 IPA…", "Downloading IPA…")
        transfer = Task {
            defer {
                if transferID == id {
                    transferID = nil
                    transfer = nil
                    downloadingID = nil
                    downloadStatus = ""
                }
            }
            do {
                let item = try await SideloadTrackingDownload.prepare(app, asset: asset, retrying: { [weak self] in
                    guard self?.transferID == id else { return }
                    self?.downloadStatus = LilaCopy.localized("连接中断，正在重试…", "Connection interrupted. Retrying…")
                }, verifying: { [weak self] in
                    guard self?.transferID == id else { return }
                    self?.downloadStatus = LilaCopy.localized("正在核对安装包…", "Verifying IPA…")
                })
                guard !Task.isCancelled, transferID == id else { return }
                guard let current = library.currentIndex(for: app), let release = library.apps[current].latestRelease,
                      release.tag == item.tag, release.ipaAssets.contains(item.asset),
                      SideloadUpdateEvaluator.hasUpdate(library.apps[current]),
                      SideloadTrackingDownload.matches(item.package, app: library.apps[current], release: release)
                else { throw SideloadIssue.mismatch }
                shareItem = item
            } catch {
                guard !Task.isCancelled, transferID == id else { return }
                if error is AppSourceIssue || error is URLError {
                    message = AppSourceIssue.packageMessage(for: error)
                } else {
                    message = SideloadIssue.message(for: error)
                }
            }
        }
    }

    func finishShare(_ item: SideloadShareItem, completed: Bool) {
        if shareItem?.id == item.id { shareItem = nil }
        guard completed else { return }
        var next = library
        do {
            try next.recordHandoff(app: item.app, tag: item.tag, asset: item.asset, package: item.package)
            commit(next)
        } catch { message = SideloadIssue.message(for: error) }
    }

    func confirmInstalled(_ pending: PendingSideloadInstall) {
        var next = library
        do {
            try next.confirm(pending)
            commit(next)
            message = LilaCopy.localized("已记录安装完成。", "Install recorded.")
        } catch {
            message = LilaCopy.localized("安装包或版本已变化，请重新核对后再确认。", "The offer changed. Verify the package again.")
        }
    }

    func dismissPending(_ pending: PendingSideloadInstall) {
        var next = library
        guard next.pendingInstalls.contains(pending) else { return }
        next.pendingInstalls.removeAll { $0.appID == pending.appID }
        if let index = next.apps.firstIndex(where: { $0.id == pending.appID }) {
            next.apps[index].downloadedReleaseTag = nil
        }
        commit(next)
    }

    func saveToken(_ value: String) async -> Bool {
        guard !busy, !savingCredential else { return false }
        savingCredential = true
        defer { savingCredential = false }
        guard await store.saveCredential(value) else {
            message = LilaCopy.localized("钥匙串暂未保存更改，请重试。", "Keychain changes were not saved. Try again.")
            return false
        }
        fetcher = SideloadReleaseFetcher()
        message = value.isEmpty ? LilaCopy.localized("已移除令牌。", "Token removed.")
            : LilaCopy.localized("令牌已存入钥匙串。", "Token saved to the Keychain.")
        return true
    }
}
