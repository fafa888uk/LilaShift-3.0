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
    static let identifier = LilaBackgroundTaskID.resolve("com.fafa.lilashift.sideload-updates.refresh")

    // iOS requires registration exactly once, before launch finishes.
    // Merely reopening the tracker must never register a handler again.
    private static let registered: Bool = BGTaskScheduler.shared.register(
        forTaskWithIdentifier: identifier, using: .main) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            SideloadUpdateViewModel.runBackgroundCheck(refresh)
        }

    static func register() { _ = registered }

    static func schedule() {
        guard registered else { return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 1800)
        try? BGTaskScheduler.shared.submit(request)
    }
}

// MARK: - View

struct SideloadUpdateView: View {
    @StateObject private var model = SideloadUpdateViewModel.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var tokenDraft = ""
    @State private var removingCredential = false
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
                if model.storageProblem {
                    LilaGlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(model.ready
                                ? LilaCopy.localized("最新更改尚未保存。", "Recent changes are not saved yet.")
                                : LilaCopy.localized("追踪记录暂时读不出，已保留原文件。", "Tracking data is unreadable. The original file was kept."))
                            Button(LilaCopy.localized("重试", "Retry")) { Task { await model.retryStorage() } }
                                .buttonStyle(.bordered)
                        }
                    }
                }
                if model.ready {
                    header
                    if !model.library.pendingInstalls.isEmpty { pendingSection }
                    appList
                    addSection
                    importSection.disabled(model.importing)
                    tokenSection
                } else if !model.storageProblem {
                    ProgressView()
                }
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .background(LilaAuroraBackground())
        .lilaRefreshRateHint()
        .navigationTitle(LilaCopy.localized("侧载更新追踪", "Sideload Updates"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.appear() }
        .onDisappear {
            model.leave()
            tokenDraft = ""
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.checkOnForeground() }
        }
        .alert(LilaCopy.localized("提示", "Notice"), isPresented: Binding(
            get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button(LilaCopy.localized("好", "OK")) { model.message = nil }
        } message: { Text(model.message ?? "") }
        .sheet(item: $model.shareItem) { item in
            SideloadShareSheet(item: item) { completed in
                model.finishShare(item, completed: completed)
            }
        }
        .fileImporter(isPresented: $showIPAImporter,
                      allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data],
                      allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                model.read(.ipa(url))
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
                    VStack(alignment: .leading, spacing: LilaSpacing.small) {
                        if let identity = pending.verifiedBundleID {
                            Text(verbatim: identity + (pending.offeredBuild.map { " · " + $0 } ?? ""))
                                .font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        Text(LilaCopy.localized(
                            "\(app?.name ?? pending.appID) \(pending.offeredVersion) 装好了吗？",
                            "Did \(app?.name ?? pending.appID) \(pending.offeredVersion) finish installing?"))
                            .font(.subheadline)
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
        LazyVStack(alignment: .leading, spacing: LilaSpacing.medium) {
            if model.library.apps.isEmpty {
                LilaGlassCard {
                    VStack(alignment: .leading, spacing: LilaSpacing.small) {
                        Text(LilaCopy.localized("还没有追踪任何应用", "No apps tracked yet"))
                            .font(.headline)
                        Text(LilaCopy.localized("用上方表单添加一个要追踪更新的应用，或导入一份追踪清单后，这里会列出它们的状态。", "Add an app to track above, or import a tracking list, and their status will appear here."))
                            .font(.footnote)
                            .foregroundStyle(LilaColors.muted)
                    }
                }
            }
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
                        let layout = typeSize >= .xLarge
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                            : AnyLayout(HStackLayout(spacing: 8))
                        layout {
                            Button(LilaCopy.localized("检查", "Check")) {
                                Task { await model.checkAll() }
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.busy)
                            if SideloadUpdateEvaluator.hasUpdate(app), let release = app.latestRelease {
                                downloadButton(app, release)
                            }
                            if typeSize < .xLarge { Spacer(minLength: 0) }
                            Button(LilaCopy.localized("删除", "Remove"), role: .destructive) {
                                model.removeApp(app)
                            }
                            .buttonStyle(.bordered)
                        }
                        if model.downloadingID == app.id {
                            HStack {
                                ProgressView()
                                Text(model.downloadStatus).font(.footnote)
                                Spacer()
                                Button(LilaCopy.localized("取消", "Cancel")) { model.cancelDownload() }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func downloadButton(_ app: TrackedSideloadApp, _ release: SideloadRelease) -> some View {
        let assets = release.ipaAssets
        if let asset = release.ipaAsset {
            Button(LilaCopy.localized("下载并分享", "Download & Share")) {
                model.downloadAndHandOver(app, asset: asset)
            }
            .buttonStyle(.bordered)
            .disabled(model.downloadingID != nil)
        } else if !assets.isEmpty {
            Menu(LilaCopy.localized("选择 IPA", "Choose IPA")) {
                ForEach(Array(assets.enumerated()), id: \.offset) { _, asset in
                    Button {
                        model.downloadAndHandOver(app, asset: asset)
                    } label: { Text(verbatim: asset.name) }
                }
            }
            .disabled(model.downloadingID != nil)
        } else {
            Text(LilaCopy.localized("暂无 IPA", "No IPA available"))
                .font(.caption).foregroundStyle(.secondary)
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
                    guard model.addApp(name: newName, repo: newRepo, bundleId: newBundle,
                                       version: newVersion, build: newBuild, channel: newChannel) else { return }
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
                if model.importing { ProgressView() }
                TextEditor(text: $importText)
                    .frame(minHeight: 90)
                    .font(.caption.monospaced())
                HStack {
                    Button(LilaCopy.localized("按清单导入", "Import as Manifest")) {
                        model.read(.manifest(importText))
                    }
                    .buttonStyle(.bordered)
                    Button(LilaCopy.localized("按订阅源导入", "Import as Source")) {
                        model.read(.source(importText))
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
                            text: $tokenDraft)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                Text(LilaCopy.localized(
                    "不填也能用，只是公开接口的匿名额度更低；填入后额度更高。",
                    "Tracking works without one; the anonymous API limit is simply lower."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                Button(LilaCopy.localized("保存令牌", "Save Token")) {
                    let value = tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !value.isEmpty else { return }
                    Task { if await model.saveToken(value) { tokenDraft = "" } }
                }
                .buttonStyle(.bordered)
                .disabled(tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button(LilaCopy.localized("移除令牌", "Remove Token"), role: .destructive) {
                    removingCredential = true
                }
                .confirmationDialog(LilaCopy.localized("移除本机已保存的令牌？", "Remove the saved token from this device?"),
                                    isPresented: $removingCredential, titleVisibility: .visible) {
                    Button(LilaCopy.localized("移除", "Remove"), role: .destructive) {
                        Task { if await model.saveToken("") { tokenDraft = "" } }
                    }
                }
            }
            .disabled(model.savingCredential || model.busy)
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
    let item: SideloadShareItem
    let completion: @MainActor (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [item.url], applicationActivities: nil)
        controller.completionWithItemsHandler = { [completion] _, completed, _, error in
            let delivered = completed && error == nil
            Task { @MainActor in completion(delivered) }
        }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
