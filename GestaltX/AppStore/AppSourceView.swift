// SPDX-License-Identifier: GPL-3.0-only
// App source store page: subscribe to AltStore-format sources,
// browse their apps, one-tap download -> sign -> install, and
// manage expiry auto-update per installed app.
import Combine
import SwiftUI

/// Cached app-list filtering for the source page (P0-4).
/// Filtering a large catalog used to run inline in the view
/// body on every evaluation; here the result is computed once
/// per (source id, catalog version, query) and reused until one
/// of those inputs changes. The cap matches the page's old
/// behaviour: first 200 matches, in catalog order.
@MainActor
final class AppSourceFilterCache: ObservableObject {
    /// Explicit publisher: with no @Published properties the
    /// compiler does not synthesize `objectWillChange` for this
    /// cache, and the @StateObject holding it requires the
    /// ObservableObject conformance to be complete. The cache
    /// never sends on it; view refreshes are driven by the
    /// page's search state, exactly as designed.
    nonisolated let objectWillChange = ObservableObjectPublisher()

    struct Key: Hashable {
        let sourceID: String
        let catalogVersion: Int
        let query: String
    }

    private var cache: [Key: [AppSourceApp]] = [:]

    func filteredApps(sourceID: String, catalogVersion: Int,
                      catalog: AppSourceCatalog, query: String) -> [AppSourceApp] {
        let key = Key(sourceID: sourceID, catalogVersion: catalogVersion, query: query)
        if let cached = cache[key] { return cached }
        let result = Array(catalog.apps.filter { app in
            query.isEmpty
                || app.name.localizedCaseInsensitiveContains(query)
                || (app.subtitle?.localizedCaseInsensitiveContains(query) ?? false)
        }.prefix(200))
        // One source's previous-query results are the only ones
        // worth keeping; a new catalog version or a new source
        // drops the rest instead of growing without bound.
        cache = cache.filter { $0.key.sourceID == sourceID && $0.key.catalogVersion == catalogVersion }
        cache[key] = result
        return result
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
    @StateObject private var filterCache = AppSourceFilterCache()

    var body: some View {
        Form {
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
        .background(LilaColors.lightBackground)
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
            _ = await signing.readOverview()
            await center.refreshAllSources(onlyStale: true)
        }
        .onChange(of: appSearch) { _, newValue in searchDebouncer.submit(newValue) }
        .confirmationDialog(
            LilaCopy.localized("需要改包名才能签名", "Rename required to sign"),
            isPresented: Binding(
                get: { center.pendingRename != nil },
                set: { if !$0 { center.pendingRename = nil } }),
            presenting: center.pendingRename
        ) { rename in
            ForEach(rename.candidates, id: \.self) { candidate in
                Button(LilaCopy.localized("改名为 \(candidate) 并安装",
                                          "Rename to \(candidate) and install")) {
                    Task { await center.confirmRename(rename, target: candidate) }
                }
            }
            Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) {
                center.pendingRename = nil
            }
        } message: { rename in
            Text(LilaCopy.localized(
                "当前证书绑定的包名与 \(rename.app.name) 的原包名 \(rename.app.bundleIdentifier) 不一致。改名后与原应用是两个应用，数据不互通。",
                "The saved certificate is bound to a different identifier than \(rename.app.name)'s \(rename.app.bundleIdentifier). A renamed install is a separate app with separate data."))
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
            ForEach(center.links.values.sorted { $0.appName < $1.appName }) { link in
                linkRow(link)
            }
        } header: {
            Text(LilaCopy.localized("自动更新", "Auto-Update"))
        } footer: {
            Text(LilaCopy.localized(
                "签名到期前 2 天起检查源：有新版就下载、重签并安装新版，没有新版就续签当前版本。后台运行时间由 iOS 决定，打开紫序也会立即检查。自动更新依赖签名页的自动续签，开启时会一并打开。",
                "From 2 days before expiry the source is checked: a newer version is downloaded, re-signed and installed; otherwise the current version is renewed. iOS decides background timing; opening LilaShift checks immediately. This relies on auto-renewal on the Signing page and turns it on too."))
        }
    }

    @ViewBuilder
    private func linkRow(_ link: AppSourceInstalledLink) -> some View {
        let record = signing.overview.signedApps.first {
            $0.bundleID == link.installedBundleID
        }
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
    private var addSourceSection: some View {
        Section {
            TextField("https://example.com/apps.json", text: $newSourceURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("appSource.addField")
            Button(LilaCopy.localized("添加源", "Add Source")) {
                let text = newSourceURL
                newSourceURL = ""
                Task { await center.addSource(text) }
            }
            .accessibilityIdentifier("appSource.addButton")
            .disabled(newSourceURL.trimmingCharacters(in: .whitespaces).isEmpty)
        } header: {
            Text(LilaCopy.localized("添加源", "Add Source"))
        } footer: {
            // Limitation notice only.
            Text(LilaCopy.localized(
                "源里的应用由源作者提供，紫序只负责下载、校验、签名和安装，不保证应用本身安全；ESign 源锁定条目需先在源方解锁才有下载链接。",
                "Apps come from the source author; LilaShift downloads, verifies, signs and installs, and does not vouch for the apps themselves. Locked ESign entries need unlocking with the source first."))
        }
    }

    @ViewBuilder
    private func sourceSection(_ subscription: AppSourceSubscription) -> some View {
        let catalog = center.catalogs[subscription.id]
        Section {
            if center.loadingSources.contains(subscription.id), catalog == nil {
                HStack {
                    ProgressView()
                    Text(LilaCopy.localized("正在读取源…", "Loading source…"))
                    Spacer()
                    Button(LilaCopy.localized("取消", "Cancel")) {
                        center.cancelRefresh(subscription)
                    }
                    .accessibilityIdentifier("appSource.cancelRefresh.\(subscription.id)")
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
                if catalog.apps.count > 50 {
                    TextField(LilaCopy.localized("搜索应用", "Search apps"),
                              text: $appSearch)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("appSource.search")
                    Text(LilaCopy.localized(
                        "共 \(catalog.apps.count) 个应用，显示前 200 个匹配项，搜索可缩小范围。",
                        "\(catalog.apps.count) apps; showing first 200 matches, search to narrow."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(filterCache.filteredApps(
                    sourceID: subscription.id,
                    catalogVersion: center.catalogVersion(for: subscription.id),
                    catalog: catalog,
                    query: searchDebouncer.debounced)) { app in
                    NavigationLink {
                        AppSourceAppDetailView(app: app, sourceURL: subscription.url)
                    } label: {
                        appRow(app)
                    }
                    .accessibilityIdentifier("appSource.app.\(app.bundleIdentifier)")
                }
            }
            Button(LilaCopy.localized("删除这个源", "Delete this source"), role: .destructive) {
                center.removeSource(subscription)
            }
            .accessibilityIdentifier("appSource.deleteSource.\(subscription.id)")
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
                        .accessibilityIdentifier("appSource.cancelRefreshHeader.\(subscription.id)")
                    }
                } else {
                    Button(LilaCopy.localized("刷新", "Refresh")) {
                        Task { await center.refreshSource(subscription) }
                    }
                    .font(.caption)
                    .accessibilityIdentifier("appSource.refreshSource.\(subscription.id)")
                }
            }
        } footer: {
            Text(subscription.url.absoluteString)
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
    let app: AppSourceApp
    let sourceURL: URL
    @ObservedObject private var center = AppSourceCenter.shared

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
                    Button {
                        Task {
                            await center.install(
                                app: app, version: latest, from: sourceURL)
                        }
                    } label: {
                        if center.busyAppID == app.bundleIdentifier {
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
                } else {
                    Text(LilaCopy.localized(
                        "源里没有可安装的版本（缺少 HTTPS 下载链接）。",
                        "No installable version in this source (missing HTTPS download link)."))
                        .font(.footnote).foregroundStyle(.orange)
                }
                if !center.message.isEmpty {
                    Text(center.message)
                        .font(.footnote)
                        .foregroundStyle(center.messageFailed ? .red : .secondary)
                }
            }
            if let description = app.localizedDescription, !description.isEmpty {
                Section(LilaCopy.localized("介绍", "About")) {
                    Text(description).font(.subheadline)
                }
            }
            if !app.screenshotURLs.isEmpty {
                Section(LilaCopy.localized("截图", "Screenshots")) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(app.screenshotURLs, id: \.absoluteString) { url in
                                AsyncImage(url: url) { phase in
                                    switch phase {
                                    case .success(let image):
                                        image.resizable().scaledToFit()
                                    default:
                                        Image(systemName: "photo")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(height: 320)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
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
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
