// SPDX-License-Identifier: GPL-3.0-only
//
//  SideloadUpdateView.swift
//  Page for sideload update tracking (see SideloadUpdateCore.swift
//  for the model, channel filter, version comparison and fetch
//  rules). The badge is the derived count of apps with a real
//  update; browsing, downloading and handing an IPA to the
//  installer never clear it — only the confirmed-install flow
//  does, and only when the offered version really landed.
//

import BackgroundTasks
import Combine
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

// MARK: - Local notifications

enum SideloadNotifier {
    static func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .badge, .sound]) { _, _ in }
    }

    /// One notification per app per version; the caller dedupes
    /// through TrackedSideloadApp.notifiedReleases before calling.
    static func postUpdate(app: TrackedSideloadApp, release: SideloadRelease) {
        let content = UNMutableNotificationContent()
        content.title = LilaCopy.localized("侧载应用有更新", "Sideload Update Available")
        content.body = LilaCopy.localized(
            "\(app.name) 可更新到 \(release.tag)，当前记录为 \(app.installedVersion)。",
            "\(app.name) can update to \(release.tag); recorded installed version is \(app.installedVersion).")
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "sideload.\(app.id).\(release.tag)",
            content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

// MARK: - Background refresh

enum SideloadBackgroundRefresh {
    static let identifier = "com.fafa.lilashift.sideload-updates.refresh"

    /// Registration is best-effort: the identifier also has to be
    /// listed under BGTaskSchedulerPermittedIdentifiers in the app
    /// Info.plist (generator-owned, wired at merge time); without
    /// it registration simply fails and foreground checks remain
    /// the working path.
    static func registerAndSchedule() {
        let registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: identifier, using: nil) { task in
            SideloadUpdateViewModel.runBackgroundCheck(task as? BGAppRefreshTask)
        }
        if registered { schedule() }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 1800)
        try? BGTaskScheduler.shared.submit(request)
    }
}

// MARK: - View model

@MainActor
final class SideloadUpdateViewModel: ObservableObject {
    @Published var library: SideloadUpdateLibrary = SideloadUpdateStorage.load() {
        didSet { SideloadUpdateStorage.save(library) }
    }
    @Published var busy = false
    @Published var message: String?
    @Published var tokenDraft: String = SideloadTokenStore.load() ?? ""
    @Published var shareItem: SideloadShareItem?

    private let fetcher = SideloadReleaseFetcher()
    private var lastForegroundCheck: Date?
    private var periodicTask: Task<Void, Never>?

    var badgeCount: Int { SideloadUpdateEvaluator.badgeCount(library) }

    // MARK: Checking

    /// Foreground/launch checks are rate-limited to one per five
    /// minutes; the page's own timer re-checks about every half
    /// hour while it stays open.
    func checkOnForeground() {
        if let last = lastForegroundCheck, Date().timeIntervalSince(last) < 5 * 60 { return }
        lastForegroundCheck = Date()
        Task { await checkAll() }
    }

    func startPeriodicChecks() {
        periodicTask?.cancel()
        periodicTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30 * 60 * 1_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.checkAll()
            }
        }
    }

    func stopPeriodicChecks() { periodicTask?.cancel() }

    func checkAll() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        SideloadNotifier.requestAuthorization()
        let token = SideloadTokenStore.load()
        for index in library.apps.indices where library.apps[index].monitorUpdates
            && !library.apps[index].repo.isEmpty {
            let app = library.apps[index]
            do {
                if let release = try await fetcher.latestRelease(
                    repo: app.repo, channel: app.channel, token: token) {
                    library.apps[index].latestRelease = release
                    library.apps[index].lastChecked = Date()
                    if SideloadUpdateEvaluator.hasUpdate(library.apps[index]),
                       !library.apps[index].notifiedReleases.contains(release.tag),
                       library.apps[index].lastNotifiedTag != release.tag {
                        library.apps[index].notifiedReleases.append(release.tag)
                        library.apps[index].lastNotifiedTag = release.tag
                        SideloadNotifier.postUpdate(app: library.apps[index], release: release)
                    }
                } else {
                    library.apps[index].lastChecked = Date()
                }
            } catch {
                library.apps[index].lastChecked = Date()
                message = LilaCopy.localized("检查失败：", "Check failed: ")
                    + error.localizedDescription
            }
        }
    }

    static func runBackgroundCheck(_ task: BGAppRefreshTask?) {
        let work = Task { @MainActor in
            let model = SideloadUpdateViewModel()
            await model.checkAll()
            task?.setTaskCompleted(success: true)
            SideloadBackgroundRefresh.schedule()
        }
        task?.expirationHandler = { work.cancel() }
    }

    // MARK: Editing

    func addApp(name: String, repo: String, bundleId: String,
                version: String, build: String, channel: SideloadChannel) {
        let app = TrackedSideloadApp(
            name: name.isEmpty ? (bundleId.isEmpty ? repo : bundleId) : name,
            repo: repo, bundleId: bundleId, installedVersion: version,
            installedBuild: build.isEmpty ? nil : build, channel: channel,
            monitorUpdates: !repo.isEmpty)
        upsert(app)
    }

    func upsert(_ app: TrackedSideloadApp) {
        if let index = library.apps.firstIndex(where: { $0.id == app.id }) {
            var merged = app
            merged.notifiedReleases = library.apps[index].notifiedReleases
            merged.lastNotifiedTag = library.apps[index].lastNotifiedTag
            merged.latestRelease = library.apps[index].latestRelease
            merged.lastChecked = library.apps[index].lastChecked
            library.apps[index] = merged
        } else {
            library.apps.append(app)
        }
    }

    func removeApp(_ app: TrackedSideloadApp) {
        library.apps.removeAll { $0.id == app.id }
        library.pendingInstalls.removeAll { $0.appID == app.id }
    }

    func importManifest(text: String) {
        do {
            let apps = try SideloadImporter.importManifest(Data(text.utf8))
            apps.forEach(upsert)
            message = LilaCopy.localized("清单已导入。", "Manifest imported.")
        } catch {
            message = LilaCopy.localized("清单格式不对，未导入任何内容。",
                                         "The manifest could not be read; nothing was imported.")
        }
    }

    func importSource(text: String) {
        do {
            let apps = try SideloadImporter.importSource(Data(text.utf8))
            apps.forEach(upsert)
            message = LilaCopy.localized("订阅源已导入，填入仓库地址后即可开始追踪。",
                                         "Source imported. Add a repository to start tracking each app.")
        } catch {
            message = LilaCopy.localized("订阅源格式不对，未导入任何内容。",
                                         "The source could not be read; nothing was imported.")
        }
    }

    func importSourceURL(_ raw: String) {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            message = LilaCopy.localized("链接格式不对。", "That link is not valid.")
            return
        }
        Task {
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                let apps = try SideloadImporter.importSource(data)
                apps.forEach(upsert)
                message = LilaCopy.localized("订阅源已导入，填入仓库地址后即可开始追踪。",
                                             "Source imported. Add a repository to start tracking each app.")
            } catch {
                message = LilaCopy.localized("订阅源读取失败，未导入任何内容。",
                                             "The source could not be fetched; nothing was imported.")
            }
        }
    }

    func importIPA(at url: URL) {
        do {
            let info = try SideloadIPAParser.parse(at: url)
            upsert(TrackedSideloadApp(
                name: info.name, bundleId: info.bundleId,
                installedVersion: info.version, installedBuild: info.build,
                installationConfirmed: true, monitorUpdates: false))
            message = LilaCopy.localized("已按 IPA 内的真实信息登记。",
                                         "Recorded from the IPA's own metadata.")
        } catch {
            message = LilaCopy.localized("这个 IPA 读不出应用信息，未登记。",
                                         "No app metadata could be read from that IPA; nothing was recorded.")
        }
    }

    // MARK: Handover & confirmed install

    /// Download the release IPA, then hand it over (system share
    /// sheet: save it or pass it to the signing flow). Handover
    /// writes a PendingInstall; it does NOT clear the badge.
    func downloadAndHandOver(_ app: TrackedSideloadApp) {
        guard let release = app.latestRelease, let asset = release.ipaAsset,
              let url = URL(string: asset.downloadURL) else {
            message = LilaCopy.localized("这个版本没有可下载的 IPA 资源。",
                                         "This release has no downloadable IPA asset.")
            return
        }
        Task {
            do {
                let folder = FileManager.default.urls(
                    for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("SideloadDownloads", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let (temp, _) = try await URLSession.shared.download(from: url)
                let target = folder.appendingPathComponent(asset.name)
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: temp, to: target)
                if let index = library.apps.firstIndex(where: { $0.id == app.id }) {
                    library.apps[index].downloadedReleaseTag = release.tag
                }
                library.pendingInstalls.removeAll { $0.appID == app.id }
                library.pendingInstalls.append(PendingSideloadInstall(
                    appID: app.id,
                    offeredVersion: SideloadVersion.parse(release.tag).map { _ in
                        release.tag.hasPrefix("v") || release.tag.hasPrefix("V")
                            ? String(release.tag.dropFirst()) : release.tag
                    } ?? release.tag,
                    offeredBuild: release.build, handedOverAt: Date()))
                shareItem = SideloadShareItem(url: target)
            } catch {
                message = LilaCopy.localized("下载失败：", "Download failed: ")
                    + error.localizedDescription
            }
        }
    }

    /// The only path that clears an app's update state: the user
    /// confirms the install AND the offered version checks out
    /// (version matches the tracked release; a verified package,
    /// when present, must belong to this app). If the app still
    /// has a newer update afterwards, its badge and notification
    /// state stay.
    func confirmInstalled(_ pending: PendingSideloadInstall) {
        guard let index = library.apps.firstIndex(where: { $0.id == pending.appID }) else {
            library.pendingInstalls.removeAll { $0.appID == pending.appID }
            return
        }
        let app = library.apps[index]
        guard let release = app.latestRelease,
              SideloadVersion.parse(release.tag) == SideloadVersion.parse(pending.offeredVersion) else {
            message = LilaCopy.localized("版本号对不上，未确认安装。",
                                         "The version does not match the tracked release; install not confirmed.")
            return
        }
        if let verified = release.verifiedPackage,
           verified.bundleId.lowercased() != app.bundleId.lowercased() {
            message = LilaCopy.localized("安装包与该应用不匹配，未确认安装。",
                                         "The package does not belong to this app; install not confirmed.")
            return
        }
        library.apps[index].installedVersion = pending.offeredVersion
        if let build = pending.offeredBuild { library.apps[index].installedBuild = build }
        library.apps[index].installationConfirmed = true
        library.apps[index].downloadedReleaseTag = nil
        library.pendingInstalls.removeAll { $0.appID == pending.appID }
        message = LilaCopy.localized("已记录安装完成。", "Install recorded.")
    }

    func dismissPending(_ pending: PendingSideloadInstall) {
        library.pendingInstalls.removeAll { $0.appID == pending.appID }
    }

    func saveToken() {
        if SideloadTokenStore.save(tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)) {
            message = LilaCopy.localized("令牌已存入钥匙串。", "Token saved to the Keychain.")
        } else {
            message = LilaCopy.localized("令牌保存到钥匙串失败（钥匙串当前不可用），请重试。", "Saving the token to the Keychain failed (Keychain unavailable); please retry.")
        }
    }
}

struct SideloadShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

// MARK: - View

struct SideloadUpdateView: View {
    @StateObject private var model = SideloadUpdateViewModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var newName = ""
    @State private var newRepo = ""
    @State private var newBundle = ""
    @State private var newVersion = ""
    @State private var newBuild = ""
    @State private var newChannel: SideloadChannel = .stable
    @State private var importText = ""
    @State private var sourceURL = ""
    @State private var showIPAImporter = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                header
                if !model.library.pendingInstalls.isEmpty { pendingSection }
                appList
                addSection
                importSection
                tokenSection
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .background(LilaAuroraBackground())
        .navigationTitle(LilaCopy.localized("侧载更新追踪", "Sideload Updates"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            SideloadBackgroundRefresh.registerAndSchedule()
            model.checkOnForeground()
            model.startPeriodicChecks()
        }
        .onDisappear { model.stopPeriodicChecks() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.checkOnForeground() }
        }
        .alert(LilaCopy.localized("提示", "Notice"), isPresented: Binding(
            get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button(LilaCopy.localized("好", "OK")) { model.message = nil }
        } message: { Text(model.message ?? "") }
        .sheet(item: $model.shareItem) { item in
            SideloadShareSheet(url: item.url)
        }
        .fileImporter(isPresented: $showIPAImporter,
                      allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data],
                      allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                model.importIPA(at: url)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.small) {
            HStack {
                Text(LilaCopy.localized("有更新的应用", "Apps with updates"))
                    .font(.headline)
                Text("\(model.badgeCount)")
                    .font(.headline.bold())
                    .foregroundStyle(LilaColors.brand)
                Spacer()
                Button(LilaCopy.localized("立即检查", "Check Now")) {
                    Task { await model.checkAll() }
                }
                .buttonStyle(.bordered)
                .disabled(model.busy)
            }
            Text(LilaCopy.localized(
                "系统无法枚举本机已装应用：已装版本只来自你手填、导入的 IPA 或清单，绝不猜测。浏览、下载、交给安装器都不会清掉更新角标，只有确认安装成功后才会清。",
                "iOS cannot list your installed apps: the installed version only ever comes from what you type, an imported IPA, or a manifest — never a guess. Browsing, downloading and handing over never clear the update badge; only a confirmed install does."))
                .font(.footnote)
                .foregroundStyle(LilaColors.muted)
            if model.busy { ProgressView() }
        }
    }

    private var pendingSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                Text(LilaCopy.localized("待确认的安装", "Installs to Confirm"))
                    .font(.headline)
                ForEach(model.library.pendingInstalls, id: \.appID) { pending in
                    let app = model.library.apps.first { $0.id == pending.appID }
                    HStack {
                        Text(LilaCopy.localized(
                            "\(app?.name ?? pending.appID) \(pending.offeredVersion) 装好了吗？",
                            "Did \(app?.name ?? pending.appID) \(pending.offeredVersion) finish installing?"))
                            .font(.subheadline)
                        Spacer()
                        Button(LilaCopy.localized("已安装", "Installed")) {
                            model.confirmInstalled(pending)
                        }
                        .buttonStyle(.borderedProminent)
                        Button(LilaCopy.localized("还没装", "Not Yet")) {
                            model.dismissPending(pending)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private var appList: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            ForEach(model.library.apps) { app in
                LilaGlassCard {
                    VStack(alignment: .leading, spacing: LilaSpacing.small) {
                        HStack {
                            Text(app.name).font(.headline)
                            Spacer()
                            Text(statusText(for: app))
                                .font(.caption.bold())
                                .foregroundStyle(statusColor(for: app))
                        }
                        Text(LilaCopy.localized(
                            "已装 \(app.installedVersion.isEmpty ? "未记录" : app.installedVersion)\(app.installedBuild.map { " (\($0))" } ?? "") · 最新 \(app.latestRelease?.tag ?? "未检查")",
                            "Installed \(app.installedVersion.isEmpty ? "not recorded" : app.installedVersion)\(app.installedBuild.map { " (\($0))" } ?? "") · Latest \(app.latestRelease?.tag ?? "not checked")"))
                            .font(.caption)
                            .foregroundStyle(LilaColors.muted)
                        if !app.repo.isEmpty {
                            Text(app.repo).font(.caption.monospaced())
                                .foregroundStyle(LilaColors.muted)
                        }
                        HStack {
                            Button(LilaCopy.localized("检查", "Check")) {
                                Task { await model.checkAll() }
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.busy)
                            if SideloadUpdateEvaluator.hasUpdate(app) {
                                Button(LilaCopy.localized("下载并交给安装器", "Download & Hand Over")) {
                                    model.downloadAndHandOver(app)
                                }
                                .buttonStyle(.bordered)
                            }
                            Spacer()
                            Button(LilaCopy.localized("删除", "Remove"), role: .destructive) {
                                model.removeApp(app)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
    }

    private var addSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                Text(LilaCopy.localized("添加要追踪的应用", "Track an App"))
                    .font(.headline)
                TextField(LilaCopy.localized("名称", "Name"), text: $newName)
                TextField(LilaCopy.localized("仓库，如 owner/repo", "Repository, e.g. owner/repo"), text: $newRepo)
                    .autocorrectionDisabled()
                TextField(LilaCopy.localized("包名 Bundle ID", "Bundle ID"), text: $newBundle)
                    .autocorrectionDisabled()
                TextField(LilaCopy.localized("已装版本（手填）", "Installed version (type it in)"), text: $newVersion)
                    .autocorrectionDisabled()
                TextField(LilaCopy.localized("已装构建号（可空）", "Installed build (optional)"), text: $newBuild)
                    .autocorrectionDisabled()
                Picker(LilaCopy.localized("通道", "Channel"), selection: $newChannel) {
                    ForEach(SideloadChannel.allCases, id: \.self) { channel in
                        Text(channel.title).tag(channel)
                    }
                }
                .pickerStyle(.segmented)
                Button(LilaCopy.localized("添加", "Add")) {
                    model.addApp(name: newName, repo: newRepo, bundleId: newBundle,
                                 version: newVersion, build: newBuild, channel: newChannel)
                    newName = ""; newRepo = ""; newBundle = ""; newVersion = ""; newBuild = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(newRepo.isEmpty && newBundle.isEmpty)
            }
            .textFieldStyle(.roundedBorder)
        }
    }

    private var importSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                Text(LilaCopy.localized("导入", "Import")).font(.headline)
                TextField(LilaCopy.localized("订阅源链接", "Source URL"), text: $sourceURL)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                Button(LilaCopy.localized("按链接导入订阅源", "Import Source from URL")) {
                    model.importSourceURL(sourceURL)
                }
                .buttonStyle(.bordered)
                TextEditor(text: $importText)
                    .frame(minHeight: 90)
                    .font(.caption.monospaced())
                HStack {
                    Button(LilaCopy.localized("按清单导入", "Import as Manifest")) {
                        model.importManifest(text: importText)
                    }
                    .buttonStyle(.bordered)
                    Button(LilaCopy.localized("按订阅源导入", "Import as Source")) {
                        model.importSource(text: importText)
                    }
                    .buttonStyle(.bordered)
                    Button(LilaCopy.localized("选 IPA 登记", "Record from IPA")) {
                        showIPAImporter = true
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private var tokenSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                Text(LilaCopy.localized("GitHub 令牌（可选）", "GitHub Token (Optional)"))
                    .font(.headline)
                SecureField(LilaCopy.localized("令牌只存本机钥匙串", "Stored only in this device's Keychain"),
                            text: $model.tokenDraft)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                Text(LilaCopy.localized(
                    "不填也能用，只是公开接口的匿名额度更低；填入后额度更高。",
                    "Tracking works without one; the anonymous API limit is simply lower."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                Button(LilaCopy.localized("保存令牌", "Save Token")) { model.saveToken() }
                    .buttonStyle(.bordered)
            }
        }
    }

    private func statusText(for app: TrackedSideloadApp) -> String {
        switch SideloadUpdateEvaluator.status(of: app) {
        case .update:
            return SideloadUpdateEvaluator.hasUpdate(app)
                ? LilaCopy.localized("有更新", "Update")
                : LilaCopy.localized("版本更新（包未核对）", "Newer (package unverified)")
        case .current: return LilaCopy.localized("已是最新", "Current")
        case .ahead: return LilaCopy.localized("比发布还新", "Ahead")
        case .unknown: return LilaCopy.localized("未知", "Unknown")
        case .buildUnverified: return LilaCopy.localized("构建号未核对", "Build Unverified")
        case .nightlyUnverified: return LilaCopy.localized("夜间版未核对", "Nightly Unverified")
        }
    }

    private func statusColor(for app: TrackedSideloadApp) -> Color {
        SideloadUpdateEvaluator.hasUpdate(app) ? LilaColors.brand : LilaColors.muted
    }
}

struct SideloadShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
