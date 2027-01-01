// SPDX-License-Identifier: GPL-3.0-only
// App source store page: subscribe to AltStore-format sources,
// browse their apps, one-tap download -> sign -> install, and
// manage expiry auto-update per installed app.
import Combine
import SwiftUI

/// Search retains only row offsets, never a second copy of the catalog.
/// A change in source, generation or query discards the page and its worker.
enum AppSourceFilterCache {
    struct Key: Hashable, Sendable {
        let sourceID: String
        let catalogVersion: Int
        let query: String
    }
    static let pageSize = 12

    static func search(_ apps: [AppSourceApp], query: String) throws -> [Int] {
        var offsets: [Int] = []
        for (index, app) in apps.enumerated() {
            if index.isMultiple(of: 64) { try Task.checkCancellation() }
            if app.name.localizedCaseInsensitiveContains(query)
                || app.bundleIdentifier.localizedCaseInsensitiveContains(query)
                || (app.subtitle?.localizedCaseInsensitiveContains(query) ?? false) {
                offsets.append(index)
            }
        }
        return offsets
    }

    static func page(_ requested: Int, count: Int) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        let start = min(max(0, requested), (count - 1) / pageSize) * pageSize
        return start..<(start + min(pageSize, count - start))
    }
}

private struct AppSourceRows<Row: View>: View {
    let key: AppSourceFilterCache.Key
    let apps: [AppSourceApp]
    let row: (AppSourceApp) -> Row
    @State private var matches: [Int]?
    @State private var page = 0

    var body: some View {
        if key.query.isEmpty {
            results(offsets: nil)
        } else if let matches {
            if matches.isEmpty {
                Text(LilaCopy.localized("没有匹配项", "No matches")).font(.footnote).foregroundStyle(.secondary)
            } else {
                results(offsets: matches)
            }
        } else {
            ProgressView(LilaCopy.localized("正在查找…", "Searching…"))
                .task(id: key) {
                    let apps = self.apps
                    let query = key.query
                    let task = Task.detached(priority: .userInitiated) {
                        try AppSourceFilterCache.search(apps, query: query)
                    }
                    let values = await withTaskCancellationHandler(operation: { try? await task.value },
                                                                   onCancel: { task.cancel() })
                    if !Task.isCancelled, let values { matches = values }
                }
        }
    }

    @ViewBuilder private func results(offsets: [Int]?) -> some View {
        let count = offsets?.count ?? apps.count
        let range = AppSourceFilterCache.page(page, count: count)
        let visible = range.map { apps[offsets?[$0] ?? $0] }
        ForEach(visible) { app in row(app) }
        if count > AppSourceFilterCache.pageSize {
            HStack {
                Button { page -= 1 } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                    .disabled(range.lowerBound == 0)
                    .accessibilityLabel(LilaCopy.localized("上一页", "Previous page"))
                Spacer()
                Text("\(range.lowerBound + 1)–\(range.upperBound) / \(count)").font(.footnote.monospacedDigit())
                Spacer()
                Button { page += 1 } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                    .disabled(range.upperBound == count)
                    .accessibilityLabel(LilaCopy.localized("下一页", "Next page"))
            }.buttonStyle(.borderless)
        }
    }
}

struct AppSourceView: View {
    @ObservedObject private var center = AppSourceCenter.shared
    @ObservedObject private var signing = SigningCenter.shared
    @State private var newSourceURL = ""
    @State private var appSearch = ""
    /// Debounced search text (the repo's SearchDebouncer
    /// pattern): the filter runs on the settled query, not on
    /// every keystroke.
    @StateObject private var searchDebouncer = SearchDebouncer()

    var body: some View {
        Form {
            sourceOverview
            autoUpdateSection
            if center.subscriptionsLoadFailed {
                Section {
                    Text(LilaCopy.localized(
                        "订阅数据读取失败：原始数据已备份，并已恢复为默认源列表显示。",
                        "Saved source data could not be read; the original data was backed up and the default sources were restored."))
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("appSource.loadFailed")
                }
            }
            if let seedingNote = center.seedingNote {
                Section {
                    Text(seedingNote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("appSource.seedingNote")
                }
            }
            if !center.message.isEmpty {
                Section {
                    Text(center.message)
                        .font(.footnote)
                        .foregroundStyle(center.messageFailed ? .red : .secondary)
                        .accessibilityIdentifier("appSource.message")
                }
            }
            addSourceSection
            ForEach(center.subscriptions) { subscription in
                sourceSection(subscription)
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .lilaRefreshRateHint()
        .navigationTitle(LilaCopy.localized("应用源商店", "App Source Store"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await center.refreshAllSources() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(LilaCopy.localized("刷新全部源", "Refresh all sources"))
                .accessibilityIdentifier("appSource.refreshAll")
                .disabled(center.subscriptions.isEmpty || !center.loadingSources.isEmpty)
            }
        }
        .task {
            // Snapshot-first (P0-4): catalogs the centre already
            // holds render immediately from `center.catalogs`;
            // only missing or stale sources go to the network.
            // The toolbar button remains the manual full refresh.
            async let signingStatus = signing.readOverview()
            await center.refreshAllSources(onlyStale: true)
            _ = await signingStatus
        }
        .onChange(of: appSearch) { _, newValue in searchDebouncer.submit(newValue) }
        .confirmationDialog(
            LilaCopy.localized("需要改包名才能签名", "Rename required to sign"),
            isPresented: Binding(
                get: { center.pendingRename != nil },
                set: { if !$0 { center.pendingRename = nil } }),
            presenting: center.pendingRename
        ) { rename in
            ForEach(rename.confirmableCandidates, id: \.self) { candidate in
                Button(LilaCopy.localized("改名为 \(candidate) 并安装",
                                          "Rename to \(candidate) and install")) {
                    Task { await center.confirmRename(rename, target: candidate) }
                }
            }
            Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) {
                center.pendingRename = nil
            }
        } message: { rename in
            if rename.confirmableCandidates.isEmpty,
               rename.firstBlockedExtensionCount > 0 {
                Text(LilaCopy.localized(
                    "此包有 \(rename.firstBlockedExtensionCount) 个扩展，这份描述文件签不了它们，改名后仍会失败。这份描述文件只够签没有扩展的应用；要签这个包，需要能覆盖主应用和每个扩展的描述文件。",
                    "This package has \(rename.firstBlockedExtensionCount) extension(s) the saved profile cannot cover, so renaming would still fail. This profile can only sign apps without extensions; signing this package needs profiles covering the app and every extension."))
            } else {
                Text(LilaCopy.localized(
                    "当前证书绑定的包名与 \(rename.app.name) 的原包名 \(rename.app.bundleIdentifier) 不一致。改名后与原应用是两个应用，数据不互通。",
                    "The saved certificate is bound to a different identifier than \(rename.app.name)'s \(rename.app.bundleIdentifier). A renamed install is a separate app with separate data."))
            }
        }
    }

    // MARK: Auto-update

    @ViewBuilder
    private var autoUpdateSection: some View {
        Section {
            Toggle(LilaCopy.localized("到期前自动更新", "Auto-update before expiry"),
                   isOn: Binding(
                       get: { center.autoUpdateActive(renewalEnabled: signing.automatic) },
                       set: { value in Task { await center.setAutoUpdateEnabled(value) } }))
                .disabled(center.changingAutoUpdate)
                .accessibilityIdentifier("appSource.autoUpdateToggle")
            if center.changingAutoUpdate {
                ProgressView(LilaCopy.localized("正在确认自动续签…", "Checking auto-renewal…"))
            } else if center.autoUpdateRequested && !signing.automatic {
                Text(LilaCopy.localized("自动续签已关闭，应用源自动更新暂未生效。请重新开启或清除已保存的选择。",
                                        "Auto-renewal is off. Source updates are paused. Enable again or clear your saved choice."))
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("appSource.autoUpdatePaused")
                Button(LilaCopy.localized("清除已保存的选择", "Clear saved choice")) {
                    Task { await center.setAutoUpdateEnabled(false) }
                }
            }
            if center.links.isEmpty {
                Text(LilaCopy.localized(
                    "从源里安装应用后，这里会列出每个应用的到期时间和自动更新状态。",
                    "Apps installed from a source appear here with their expiry and auto-update state."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            // Index the signed-app records once per section
            // pass; each row used to linear-scan the whole list,
            // making the section quadratic in the number of
            // installed apps (PERF-AUDIT P3-2).
            let recordsByBundleID = Dictionary(
                signing.overview.signedApps.map { ($0.bundleID, $0) },
                uniquingKeysWith: { first, _ in first })
            ForEach(center.links.values.sorted { $0.appName < $1.appName }) { link in
                linkRow(link, record: recordsByBundleID[link.installedBundleID])
            }
        } header: {
            Text(LilaCopy.localized("自动更新", "Auto-Update"))
        }
    }

    @ViewBuilder
    private func linkRow(_ link: AppSourceInstalledLink, record: SignedAppRecord?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(link.appName).font(.headline)
                    Text(LilaCopy.localized(
                        "已装 \(link.installedVersion) · \(link.installedBundleID)",
                        "Installed \(link.installedVersion) · \(link.installedBundleID)"))
                        .font(.caption).foregroundStyle(.secondary)
                    if let record {
                        Text(LilaCopy.localized(
                            "签名剩余 \(signingRemainingText(expiry: record.expiry))，到期 \(record.expiry.formatted(date: .abbreviated, time: .shortened))",
                            "Signing left \(signingRemainingText(expiry: record.expiry)), expires \(record.expiry.formatted(date: .abbreviated, time: .shortened))"))
                            .font(.caption).foregroundStyle(.secondary)
                        if !record.autoRenewActive {
                            Text(LilaCopy.localized(
                                "该应用续签已暂停或已停止，自动更新不会运行，请到签名页处理。",
                                "Renewal for this app is paused or stopped, so auto-update will not run; handle it on the Signing page."))
                                .font(.caption).foregroundStyle(.orange)
                        }
                    } else {
                        Text(LilaCopy.localized(
                            "签名记录里没有这个应用，自动更新无法运行。",
                            "No signing record for this app; auto-update cannot run."))
                            .font(.caption).foregroundStyle(.orange)
                    }
                    if let error = link.lastError {
                        Text(LilaCopy.localized("上次自动更新失败：\(error)",
                                                "Last auto-update failed: \(error)"))
                            .font(.caption).foregroundStyle(.red)
                    }
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { link.autoUpdate },
                    set: { center.setLinkAutoUpdate(link, enabled: $0) }))
                    .labelsHidden()
                    .accessibilityLabel(LilaCopy.localized(
                        "\(link.appName) 自动更新", "\(link.appName) auto-update"))
                    .accessibilityIdentifier("appSource.linkToggle.\(link.installedBundleID)")
            }
        }
        .swipeActions {
            Button(LilaCopy.localized("移除记录", "Remove record"), role: .destructive) {
                center.removeLink(link)
            }
        }
    }

    // MARK: Sources

    @ViewBuilder
    private var sourceOverview: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label(LilaCopy.localized("源状态", "Source status"), systemImage: "square.stack.3d.up")
                    .font(.headline).foregroundStyle(Color.gestaltAccent)
                Text(LilaCopy.localized("已读取 \(center.catalogs.count) / \(center.subscriptions.count) 个源", "Loaded \(center.catalogs.count) of \(center.subscriptions.count) sources"))
                    .font(.title3.bold()).monospacedDigit()
                if !center.loadingSources.isEmpty {
                    Label(LilaCopy.localized("正在读取 \(center.loadingSources.count) 个源", "Reading \(center.loadingSources.count) sources"), systemImage: "arrow.triangle.2.circlepath")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if !center.sourceErrors.isEmpty {
                    Button(LilaCopy.localized("仅重试未完成的 \(center.sourceErrors.count) 个源", "Retry \(center.sourceErrors.count) unfinished sources")) {
                        Task { await center.retryFailed() }
                    }.disabled(!center.loadingSources.isEmpty)
                }
            }.padding(.vertical, 4)
            TextField(LilaCopy.localized("搜索所有源的应用或包名", "Find app or bundle ID"), text: $appSearch)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("appSource.search")
        }
    }

    private var addSourceSection: some View {
        let preview = AppSourceFormat.preview(newSourceURL, existing: center.subscriptions.map(\.url))
        return Section {
            TextField("https://example.com/apps.json", text: $newSourceURL, axis: .vertical)
                .lineLimit(1...4).textInputAutocapitalization(.never)
                .autocorrectionDisabled().privacySensitive()
                .accessibilityIdentifier("appSource.addField")
            if newSourceURL.isEmpty, let preset = AppSourceCenter.missingCoda(in: center.subscriptions) {
                Button {
                    Task { await center.addReviewedSources([preset]) }
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(LilaCopy.localized("添加", "Add") + " · " + AppSourceCenter.codaTitle)
                            Text(verbatim: preset.host ?? "HTTPS").font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "plus.circle.fill") }
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("appSource.addCoda")
            }
            if !newSourceURL.isEmpty {
                if preview.tooMany {
                    Text(LilaCopy.localized("一次最多 20 行、64 KB。", "Up to 20 lines or 64 KB at a time.")).foregroundStyle(.orange)
                } else {
                    Text(LilaCopy.localized("可添加 \(preview.accepted.count) · 重复 \(preview.duplicates) · 无效 \(preview.invalid)",
                                            "Ready \(preview.accepted.count) · Duplicates \(preview.duplicates) · Invalid \(preview.invalid)"))
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(preview.accepted, id: \.self) { url in
                        Label(url.host ?? "HTTPS", systemImage: "checkmark.circle").font(.footnote)
                    }
                }
            }
            HStack {
                PasteButton(payloadType: String.self) { values in
                    newSourceURL = values.joined(separator: "\n")
                }
                Spacer()
                Button(LilaCopy.localized("添加源", "Add Source")) {
                    let candidates = preview.accepted
                    newSourceURL = ""
                    Task { await center.addReviewedSources(candidates) }
                }
                .buttonStyle(.borderedProminent).tint(NativeDesign.prominentFill)
                .accessibilityIdentifier("appSource.addButton")
                .disabled(preview.accepted.isEmpty || preview.tooMany || preview.invalid > 0)
            }
        } header: {
            Text(LilaCopy.localized("添加源", "Add Source"))
        } footer: {
            Text(LilaCopy.localized("每行一个 HTTPS 目录或源分享链接。先核对域名，添加后再请求目录。只安装可信来源的应用。",
                                    "One HTTPS catalog or source share link per line. Check hosts before adding. Install only from trusted sources."))
        }
    }

    @ViewBuilder
    private func sourceSection(_ subscription: AppSourceSubscription) -> some View {
        let catalog = center.catalogs[subscription.id]
        Section {
            if center.loadingSources.contains(subscription.id), catalog == nil {
                HStack {
                    ProgressView()
                    Text(center.retryingSources.contains(subscription.id)
                         ? LilaCopy.localized("连接中断，正在重试…", "Retrying connection…")
                         : LilaCopy.localized("正在读取源…", "Loading source…"))
                    Spacer()
                    Button(LilaCopy.localized("取消", "Cancel")) {
                        center.cancelRefresh(subscription)
                    }
                    .accessibilityIdentifier("appSource.cancelRefresh.\(subscription.rowID)")
                }
            } else if let error = center.sourceErrors[subscription.id], catalog == nil {
                Text(error).font(.footnote).foregroundStyle(.red)
                Button(LilaCopy.localized("重试", "Retry")) {
                    Task { await center.refreshSource(subscription) }
                }
            } else if let catalog {
                // A cached catalog must not hide a failed
                // refresh: show the error and when this copy
                // was fetched, with a retry (audit P3-8).
                if center.loadingSources.contains(subscription.id) {
                    HStack {
                        ProgressView()
                        Text(LilaCopy.localized("正在刷新…", "Refreshing…"))
                    }
                } else if let error = center.sourceErrors[subscription.id] {
                    Text(error).font(.footnote).foregroundStyle(.red)
                    if let fetchedAt = center.catalogFetchedAt[subscription.id] {
                        Text(LilaCopy.localized("当前显示的是上次成功读取的目录：", "Showing the last successfully fetched catalog: ")
                             + fetchedAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button(LilaCopy.localized("重试", "Retry")) {
                        Task { await center.refreshSource(subscription) }
                    }
                }
                if catalog.apps.isEmpty {
                    Text(LilaCopy.localized("这个源里没有可浏览的应用。",
                                            "No browsable apps in this source."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if catalog.skippedApps > 0 {
                    Text(LilaCopy.localized("已忽略 \(catalog.skippedApps) 个重复或格式异常的条目", "Skipped \(catalog.skippedApps) duplicate or malformed entries"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                let key = AppSourceFilterCache.Key(sourceID: subscription.id,
                    catalogVersion: center.catalogVersion(for: subscription.id),
                    query: searchDebouncer.debounced.trimmingCharacters(in: .whitespacesAndNewlines))
                AppSourceRows(key: key, apps: catalog.apps) { app in
                    NavigationLink {
                        AppSourceAppDetailView(app: app, sourceURL: subscription.url)
                    } label: {
                        appRow(app)
                    }
                    .accessibilityIdentifier("appSource.app.\(app.bundleIdentifier)")
                }
                .id(key)
            }
            Button(LilaCopy.localized("删除这个源", "Delete this source"), role: .destructive) {
                center.removeSource(subscription)
            }
            .accessibilityIdentifier("appSource.deleteSource.\(subscription.rowID)")
        } header: {
            HStack {
                Text(subscription.displayName)
                Spacer()
                if center.loadingSources.contains(subscription.id) {
                    HStack(spacing: 8) {
                        ProgressView()
                        Button(LilaCopy.localized("取消", "Cancel")) {
                            center.cancelRefresh(subscription)
                        }
                        .font(.caption)
                        .accessibilityIdentifier("appSource.cancelRefreshHeader.\(subscription.rowID)")
                    }
                } else {
                    Button(LilaCopy.localized("刷新", "Refresh")) {
                        Task { await center.refreshSource(subscription) }
                    }
                    .font(.caption)
                    .accessibilityIdentifier("appSource.refreshSource.\(subscription.rowID)")
                }
            }
        } footer: {
            Text(subscription.shortReference)
                .font(.caption2)
        }
    }

    @ViewBuilder
    private func appRow(_ app: AppSourceApp) -> some View {
        HStack(spacing: 12) {
            Self.appIcon(app.iconURL, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.headline).lineLimit(1)
                if let latest = app.latestVersion {
                    Text(Self.versionLine(latest))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if let description = app.localizedDescription, !description.isEmpty {
                    Text(description)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer()
            if center.busyAppID == app.bundleIdentifier {
                ProgressView()
            }
        }
    }

    static func versionLine(_ version: AppSourceVersion) -> String {
        var parts = ["v\(version.version)"]
        if let date = version.date {
            parts.append(date.formatted(date: .abbreviated, time: .omitted))
        }
        if let size = version.size, size > 0 {
            parts.append(ByteCountFormatter.string(
                fromByteCount: size, countStyle: .file))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    static func appIcon(_ url: URL?, size: CGFloat) -> some View {
        if let url {
            // Icons go through the shared image pipeline cache
            // (P0-5): decoded once, reused across rows and
            // appearances, instead of AsyncImage re-downloading
            // and re-decoding per render.
            LilaCachedRemoteImage(url: url, maxSide: 160)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
        } else {
            Image(systemName: "app.dashed")
                .frame(width: size, height: size)
                .foregroundStyle(.secondary)
        }
    }
}

struct AppSourceAppDetailView: View {
    private struct Screenshot: Identifiable {
        let id: URL
    }
    @State private var preview: Screenshot?
    @State private var showSigning = false
    let app: AppSourceApp
    let sourceURL: URL
    @ObservedObject private var center = AppSourceCenter.shared
    @Environment(\.signingDestination) private var signingDestination

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    AppSourceView.appIcon(app.iconURL, size: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name).font(.title3.bold())
                        if let developer = app.developerName, !developer.isEmpty {
                            Text(developer).font(.subheadline).foregroundStyle(.secondary)
                        }
                        if app.hasSyntheticBundleID {
                            Text(LilaCopy.localized(
                                "ESign 源条目（源里无包名，安装时以 IPA 实际包名为准）",
                                "ESign entry (no bundle ID in source; the IPA's own ID is used)"))
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text(app.bundleIdentifier)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if app.isLocked {
                            Text(LilaCopy.localized(
                                "此条目被源锁定，需先在源方解锁，解锁前没有下载链接。",
                                "Locked by the source; unlock it with the source first — no download link until then."))
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                if let latest = app.installableVersion {
                    if latest.sha256 != nil {
                        Label(LilaCopy.localized("下载完成后核对源声明的 SHA-256", "Catalog SHA-256 will be checked after download"),
                              systemImage: "checkmark.shield").font(.footnote)
                    }
                    // Download and sign-install are separate
                    // actions: downloading only fetches and keeps
                    // the file (never blocked by a source
                    // annotation mismatch); the one-tap chain
                    // keeps its full verify -> sign -> install
                    // behaviour.
                    HStack(spacing: 12) {
                        Button {
                            Task {
                                await center.install(
                                    app: app, version: latest, from: sourceURL)
                            }
                        } label: {
                            if center.busyAppID == app.bundleIdentifier, !center.busyDownload {
                                HStack {
                                    ProgressView()
                                    Text(LilaCopy.localized("下载签名安装中…",
                                                            "Downloading, signing, installing…"))
                                }
                            } else {
                                Text(LilaCopy.localized(
                                    "一键下载签名安装 \(latest.version)",
                                    "Download, sign & install \(latest.version)"))
                            }
                        }
                        .accessibilityIdentifier("appSource.install.\(app.bundleIdentifier)")
                        .disabled(center.busyAppID != nil)
                        Button {
                            Task {
                                await center.download(
                                    app: app, version: latest, from: sourceURL)
                            }
                        } label: {
                            if center.busyAppID == app.bundleIdentifier, center.busyDownload {
                                HStack {
                                    ProgressView()
                                    Text(LilaCopy.localized("下载中…", "Downloading…"))
                                }
                            } else {
                                Text(LilaCopy.localized("下载", "Download"))
                            }
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("appSource.download.\(app.bundleIdentifier)")
                        .disabled(center.busyAppID != nil)
                    }
                } else {
                    Text(LilaCopy.localized(
                        "源里没有可安装的版本（缺少 HTTPS 下载链接）。",
                        "No installable version in this source (missing HTTPS download link)."))
                        .font(.footnote).foregroundStyle(.orange)
                }
                if center.canCancelDownload(app.bundleIdentifier) {
                    Button(LilaCopy.localized("取消下载", "Cancel download"), role: .cancel) {
                        center.cancelDownload(app.bundleIdentifier)
                    }
                    .accessibilityIdentifier("appSource.cancelDownload")
                }
                if center.messageAppID == app.bundleIdentifier, !center.message.isEmpty {
                    Text(center.message)
                        .font(.footnote)
                        .foregroundStyle(center.messageFailed ? .red : .secondary)
                }
                if let downloaded = center.shareableDownload(for: app) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(LilaCopy.localized(
                            "已下载 \(downloaded.sourceVersion) · \(downloaded.actualBundleID)",
                            "Downloaded \(downloaded.sourceVersion) · \(downloaded.actualBundleID)"),
                            systemImage: "arrow.down.circle.fill")
                            .font(.footnote)
                        if downloaded.mismatch {
                            Text(LilaCopy.localized(
                                "源里标注的应用信息与 IPA 不一致，签名安装时将以 IPA 实际信息为准。",
                                "The source's app info does not match the IPA; signing will use the IPA's actual identity."))
                                .font(.caption).foregroundStyle(.orange)
                        }
                        HStack(spacing: 12) {
                            ShareLink(item: downloaded.fileURL) {
                                Label(LilaCopy.localized("分享/导出 IPA", "Share / export IPA"),
                                      systemImage: "square.and.arrow.up")
                            }
                            .accessibilityIdentifier("appSource.shareDownloaded.\(app.bundleIdentifier)")
                            if signingDestination != nil {
                                Button {
                                    showSigning = true
                                } label: {
                                    Label(LilaCopy.localized("去签名安装", "Sign & install"),
                                          systemImage: "signature")
                                }
                                .accessibilityIdentifier("appSource.openSigning.\(app.bundleIdentifier)")
                            }
                        }
                        .font(.footnote)
                    }
                }
            }
            if let description = app.localizedDescription, !description.isEmpty {
                Section(LilaCopy.localized("介绍", "About")) {
                    Text(description).font(.subheadline)
                }
            }
            let pictures = app.screenshots(tablet: UIDevice.current.userInterfaceIdiom == .pad)
            if !pictures.isEmpty {
                Section(LilaCopy.localized("截图", "Screenshots")) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 12) {
                            ForEach(Array(pictures.enumerated()), id: \.element) { index, url in
                                Button { preview = Screenshot(id: url) } label: {
                                    LilaCachedRemoteImage(url: url, maxSide: 1280, mode: .fit, placeholder: "photo")
                                        .frame(width: 184, height: 320)
                                        .background(.quaternary.opacity(0.6))
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(LilaCopy.localized(
                                    "查看截图 \(index + 1)，共 \(pictures.count) 张",
                                    "View screenshot \(index + 1) of \(pictures.count)"))
                            }
                        }
                    }
                }
            }

            Section(LilaCopy.localized("全部版本", "All Versions")) {
                ForEach(app.versions) { version in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(version.version).font(.headline)
                            Text(AppSourceView.versionLine(version))
                                .font(.caption).foregroundStyle(.secondary)
                            if let notes = version.localizedDescription, !notes.isEmpty {
                                Text(notes).font(.caption)
                                    .foregroundStyle(.secondary).lineLimit(3)
                            }
                            if let minOS = version.minOSVersion, !minOS.isEmpty {
                                Text(LilaCopy.localized("需要 iOS \(minOS) 或更高",
                                                        "Requires iOS \(minOS) or later"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if version.isInstallable {
                            Button(LilaCopy.localized("下载", "Download")) {
                                Task {
                                    await center.download(
                                        app: app, version: version, from: sourceURL)
                                }
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier(
                                "appSource.downloadVersion.\(app.bundleIdentifier).\(version.version)")
                            .disabled(center.busyAppID != nil)
                            Button(LilaCopy.localized("安装", "Install")) {
                                Task {
                                    await center.install(
                                        app: app, version: version, from: sourceURL)
                                }
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier(
                                "appSource.installVersion.\(app.bundleIdentifier).\(version.version)")
                            .disabled(center.busyAppID != nil)
                        } else {
                            Text(LilaCopy.localized("无下载链接", "No download"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaColors.lightBackground)
        .lilaRefreshRateHint()
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showSigning) {
            if let signingDestination { signingDestination() }
        }
        .sheet(item: $preview) { photo in
            NavigationStack {
                LilaCachedRemoteImage(url: photo.id, maxSide: 1280, mode: .fit, placeholder: "photo")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .navigationTitle(app.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L("Done")) { preview = nil }
                        }
                    }
            }
        }
    }
}
