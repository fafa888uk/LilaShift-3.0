// SPDX-License-Identifier: GPL-3.0-only
//
//  WallpaperCatalogView.swift
//  已装壁纸清单 + 可配置壁纸目录源（默认关）。目录源开启后才联网；
//  下载的 .tendies 先经现有检查器校验，再保存供现有壁纸流程导入。
//  素材版权归创作者，紫序不内置第三方壁纸包。

import Combine
import SwiftUI

@MainActor
final class WallpaperCatalogModel: ObservableObject {
    @Published private(set) var installed: [InstalledWallpaperEntry]?
    @Published private(set) var entries: [WallpaperCatalogEntry] = []
    @Published private(set) var busy = false
    @Published var alertMessage: String?
    @Published var sourceEnabled = WallpaperCatalogSource.isEnabled
    @Published var sourceURLText = WallpaperCatalogSource.sourceURLText
    @Published private(set) var downloadedURL: URL?
    @Published private(set) var queue: [WallpaperCatalogEntry] = []
    @Published private(set) var failed: [WallpaperCatalogEntry] = []
    @Published private(set) var completed = 0
    private var transfer: Task<Void, Never>?

    func cancel() { transfer?.cancel() }

    func refreshInstalled() {
        run { try InstalledWallpaperInventory.list() } apply: { self.installed = $0 }
    }

    func saveSource() {
        do {
            try WallpaperCatalogSource.commitDraft(enabled: sourceEnabled,
                                                   urlText: sourceURLText)
            alertMessage = sourceEnabled
                ? LilaCopy.localized("目录源已开启并保存。点“载入目录”才会联网。",
                                     "Catalog source enabled and saved. It only connects when you load the catalog.")
                : LilaCopy.localized("目录源已关闭，不会联网。",
                                     "Catalog source is off; no network requests.")
        } catch {
            sourceEnabled = WallpaperCatalogSource.isEnabled
            alertMessage = error.localizedDescription
        }
    }

    func loadCatalog() {
        guard !busy else { return }
        // Load acts on what the user sees: persist the current
        // toggle/URL draft first, so an unsaved "on" toggle is
        // never misreported as "source off" by the persisted
        // check inside fetchCatalog.
        do {
            try WallpaperCatalogSource.commitDraft(enabled: sourceEnabled,
                                                   urlText: sourceURLText)
        } catch {
            alertMessage = LilaCopy.localized("载入失败：", "Load failed: ")
                + error.localizedDescription
            return
        }
        busy = true
        Task {
            do {
                entries = try await WallpaperCatalogSource.fetchCatalog()
                failed = []
                completed = 0
            } catch {
                alertMessage = LilaCopy.localized("载入失败：", "Load failed: ")
                    + error.localizedDescription
            }
            busy = false
        }
    }

    // MARK: Built-in channels (line H, S-34)

    @Published var channel: WallpaperChannel = .official
    @Published private(set) var channelEntries: [WallpaperCatalogEntry] = []
    @Published private(set) var channelBusy = false

    func loadChannel() {
        guard !channelBusy else { return }
        channelBusy = true
        let picked = channel
        Task {
            do {
                channelEntries = try await WallpaperChannel.fetch(picked)
                if channelEntries.isEmpty {
                    alertMessage = LilaCopy.localized(
                        "这个频道暂时没有可下载的壁纸包。",
                        "This channel has no downloadable packs right now.")
                }
            } catch {
                alertMessage = LilaCopy.localized("频道载入失败：", "Channel load failed: ")
                    + error.localizedDescription
            }
            channelBusy = false
        }
    }

    func downloadChannelPack(_ entry: WallpaperCatalogEntry) {
        guard !channelBusy else { return }
        channelBusy = true
        Task {
            do {
                let result = try await WallpaperChannel.downloadPack(entry)
                downloadedURL = result.url
                alertMessage = LilaCopy.localized(
                    "已校验保存，需在壁纸工坊中另行导入。",
                    "Verified and saved; import it from the wallpaper studio.")
            } catch {
                alertMessage = error.localizedDescription
            }
            channelBusy = false
        }
    }

    func download(_ entry: WallpaperCatalogEntry) {
        guard !busy || !queue.isEmpty, !queue.contains(entry), queue.count < 12 else { return }
        failed.removeAll { $0.id == entry.id }
        queue.append(entry)
        guard transfer == nil else { return }
        busy = true
        transfer = Task {
            defer { queue = []; busy = false; transfer = nil }
            while let next = queue.first, !Task.isCancelled {
                do {
                    let result = try await WallpaperCatalogSource.downloadPack(next)
                    downloadedURL = result.url
                    completed += 1
                } catch {
                    if !Task.isCancelled { failed.append(next) }
                }
                queue.removeFirst()
            }
            if !Task.isCancelled {
                alertMessage = LilaCopy.localized("已校验保存，需在壁纸工坊中另行导入。失败项可重试。",
                                                  "Verified downloads need separate studio import. Retry failed items.")
                    + " ✓ \(completed) · ! \(failed.count)"
            }
        }
    }

    private func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T,
                                  apply: @escaping (T) -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            let result: Result<T, Error> = await Task.detached(priority: .userInitiated) {
                do { return .success(try work()) }
                catch { return .failure(error) }
            }.value
            busy = false
            switch result {
            case .success(let value): apply(value)
            case .failure(let error):
                alertMessage = LilaCopy.localized("操作失败：", "Failed: ")
                    + error.localizedDescription
            }
        }
    }
}

struct WallpaperCatalogView: View {
    @StateObject private var model = WallpaperCatalogModel()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                installedCard
                channelsCard
                sourceCard
                if !model.entries.isEmpty {
                    entriesCard
                }
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .background(LilaAuroraBackground())
        .navigationTitle(LilaCopy.localized("壁纸目录与已装清单",
                                            "Wallpaper Catalog & Installed"))
        .navigationBarTitleDisplayMode(.inline)
        .task { model.refreshInstalled() }
        .onDisappear { model.cancel() }
        .alert(L("LilaShift"), isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            Button(L("OK")) { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }

    private var installedCard: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                HStack {
                    Text(LilaCopy.localized("已装壁纸清单（只读）",
                                            "Installed Wallpapers (read-only)"))
                        .font(.headline).foregroundStyle(LilaColors.ink)
                    Spacer()
                    Button {
                        model.refreshInstalled()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(model.busy)
                }
                if let installed = model.installed {
                    if installed.isEmpty {
                        Text(LilaCopy.localized(
                            "PosterBoard 里未发现第三方壁纸描述符。",
                            "No third-party wallpaper descriptors found in PosterBoard."))
                            .font(.footnote).foregroundStyle(LilaColors.muted)
                    } else {
                        Text(LilaCopy.localized("共 \(installed.count) 项",
                                                "\(installed.count) item(s)"))
                            .font(.footnote).foregroundStyle(LilaColors.muted)
                        ForEach(installed) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.provider)
                                    .font(.subheadline)
                                    .foregroundStyle(LilaColors.ink)
                                Text(LilaCopy.localized(
                                    "描述符 \(entry.descriptorID ?? "未知") · \(entry.fileCount) 个文件 · \(entry.byteCount) 字节",
                                    "Descriptor \(entry.descriptorID ?? "unknown") · \(entry.fileCount) files · \(entry.byteCount) bytes"))
                                    .font(.caption.monospaced())
                                    .foregroundStyle(LilaColors.muted)
                            }
                        }
                    }
                } else if model.busy {
                    ProgressView()
                }
            }
        }
    }

    private var sourceCard: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                Text(LilaCopy.localized("壁纸目录源（默认关）",
                                        "Wallpaper Catalog Source (off by default)"))
                    .font(.headline).foregroundStyle(LilaColors.ink)
                Text(LilaCopy.localized(
                    "素材版权归创作者，紫序不内置第三方壁纸。",
                    "Artwork copyright stays with creators; no third-party packs are bundled."))
                    .font(.footnote).foregroundStyle(LilaColors.muted)
                Toggle(LilaCopy.localized("开启目录源", "Enable catalog source"),
                       isOn: $model.sourceEnabled)
                    .font(.subheadline)
                    // Persist the toggle the moment it flips
                    // (60000009): it used to live only in the
                    // in-memory draft, so leaving the page without
                    // tapping Save silently lost an "on" the user
                    // believed was set.
                    .onChange(of: model.sourceEnabled) { _, _ in
                        model.saveSource()
                    }
                TextField("https://example.com/catalog.json",
                          text: $model.sourceURLText)
                    .font(.caption.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack(spacing: LilaSpacing.medium) {
                    Button(LilaCopy.localized("保存设置", "Save")) {
                        model.saveSource()
                    }
                    .buttonStyle(.bordered)
                    Button(LilaCopy.localized("载入目录", "Load catalog")) {
                        model.loadCatalog()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.busy || !model.sourceEnabled)
                }
                if let downloaded = model.downloadedURL {
                    ShareLink(item: downloaded) {
                        Label(LilaCopy.localized("分享已下载壁纸包",
                                                 "Share downloaded pack"),
                              systemImage: "square.and.arrow.up")
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    private var channelsCard: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                Text(LilaCopy.localized("云图库频道", "Cloud Gallery Channels"))
                    .font(.headline).foregroundStyle(LilaColors.ink)
                Text(LilaCopy.localized(
                    "四个内置频道 + 下方自定义源。选频道后点载入才会联网；下载的壁纸包先校验再保存。横屏预设在官方频道里以条目名标注。",
                    "Four built-in channels plus the custom source below. Nothing connects until you pick a channel and tap Load; downloaded packs are validated before saving. Landscape presets are marked in the official channel's entry names."))
                    .font(.footnote).foregroundStyle(LilaColors.muted)
                Picker(LilaCopy.localized("频道", "Channel"), selection: $model.channel) {
                    ForEach(WallpaperChannel.allCases) { channel in
                        Text(channel.title).tag(channel)
                    }
                }
                .pickerStyle(.segmented)
                Button(LilaCopy.localized("载入频道", "Load Channel")) {
                    model.loadChannel()
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.channelBusy)
                if model.channelBusy { ProgressView() }
                ForEach(model.channelEntries) { entry in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name)
                                .font(.subheadline)
                                .foregroundStyle(LilaColors.ink)
                            if let author = entry.author {
                                Text(author)
                                    .font(.caption)
                                    .foregroundStyle(LilaColors.muted)
                            }
                        }
                        Spacer()
                        Button(LilaCopy.localized("下载并校验", "Download & verify")) {
                            model.downloadChannelPack(entry)
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)
                        .disabled(model.channelBusy)
                    }
                }
            }
        }
    }

    private var entriesCard: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                Text(LilaCopy.localized("目录条目", "Catalog Entries"))
                    .font(.headline).foregroundStyle(LilaColors.ink)
                if let first = model.queue.first {
                    Text(first.name + " · " + String(model.queue.count))
                    Button(LilaCopy.localized("取消下载队列","Cancel queue")) { model.cancel() }
                }
                ForEach(model.entries) { entry in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name)
                                .font(.subheadline)
                                .foregroundStyle(LilaColors.ink)
                            if let author = entry.author {
                                Text(author)
                                    .font(.caption)
                                    .foregroundStyle(LilaColors.muted)
                            }
                        }
                        Spacer()
                        Button(model.failed.contains(entry) ? L("Retry") : LilaCopy.localized("下载并校验", "Download & verify")) {
                            model.download(entry)
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)
                        .disabled((model.busy && model.queue.isEmpty) || model.queue.contains(entry) || model.queue.count >= 12)
                    }
                }
            }
        }
    }
}
