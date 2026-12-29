// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

extension LiveResource.Kind {
    var title: String {
        switch self {
        case .wallpaper: return LilaCopy.localized("壁纸","Wallpapers")
        case .icon: return LilaCopy.localized("图标","Icons")
        case .wallet: return LilaCopy.localized("卡面","Wallet artwork")
        case .ringtone: return LilaCopy.localized("铃声","Ringtones")
        case .dialer: return LilaCopy.localized("拨号盘","Keypad")
        case .lock: return LilaCopy.localized("锁屏","Lock screen")
        case .artwork: return LilaCopy.localized("启动图","Launch images")
        case .network: return LilaCopy.localized("网络规则","Network rules")
        case .dns: return LilaCopy.localized("DNS 模板","DNS templates")
        case .compatibility: return LilaCopy.localized("兼容性","Compatibility")
        case .recommendation: return LilaCopy.localized("推荐","Recommendations")
        case .status: return LilaCopy.localized("功能说明","Feature notes")
        case .announcement: return LilaCopy.localized("公告","Announcements")
        case .issue: return LilaCopy.localized("故障说明","Known issues")
        case .tutorial: return LilaCopy.localized("教程","Tutorials")
        }
    }

    /// Kinds with a real apply path: exactly the five media
    /// kinds that feature pages pick through LibraryPickerButton
    /// (wallpaper/icon/wallet/dialer/lock).
    var hasApplyPath: Bool {
        switch self {
        case .wallpaper, .icon, .wallet, .dialer, .lock: return true
        default: return false
        }
    }

    /// Everything without an apply path is display-only data:
    /// launch images have no apply path, ringtones can only be
    /// auditioned (iOS offers no programmatic ringtone slot),
    /// and the eight non-media kinds (network/dns/compatibility/
    /// recommendation/status/announcement/issue/tutorial) are
    /// text entries the schema forbids from carrying files and
    /// no module reads back — displaying them is their endpoint,
    /// so an action-sounding category name (network rules,
    /// DNS templates) must never imply the entry takes effect.
    /// They are labelled preview-only wherever they appear and
    /// never presented as applied.
    var previewOnly: Bool { !hasApplyPath }
}

extension LiveResource {
    var identity: String { kind.rawValue + "-" + (sha256 ?? OTASHA256.hexDigest(Data((id+title+detail).utf8))) }
}

private enum ShelfSelection {
    static func toggled(_ id: String, in raw: String) -> String {
        var ids = LilaUsageStore.decode(raw)
        if ids.contains(id) { ids.removeAll { $0 == id } } else { ids.append(id) }
        return LilaUsageStore.encode(Array(ids.suffix(256)))
    }

    static func recent(_ id: String, in raw: String) -> String {
        LilaUsageStore.encode([id] + Array(LilaUsageStore.decode(raw).filter { $0 != id }.prefix(31)))
    }
}

private actor LiveShelf {
    static let shared = LiveShelf()
    private let file = URL.applicationSupportDirectory.appending(path: "LilaShiftOTA/PersonalV1.json")
    private let thumbnails = NSCache<NSString, UIImage>()

    init() {
        thumbnails.countLimit = 72
        thumbnails.totalCostLimit = 16 * 1024 * 1024
    }

    func clear() { thumbnails.removeAllObjects() }

    func preview(_ entry: LiveResource, edge: Int) -> UIImage? {
        guard !Task.isCancelled, let data = entry.file, let format = entry.format, format != .wav else { return nil }
        let key = (entry.identity + "-\(edge)") as NSString
        if let old = thumbnails.object(forKey: key) { return old }
        guard let src = LiveResource.source(data, format: format),
              let image = LiveResource.thumbnail(src, edge: edge) else { return nil }
        let result = UIImage(cgImage: image)
        if edge <= 256 { thumbnails.setObject(result, forKey: key, cost: image.bytesPerRow*image.height) }
        return result
    }

    func existing() throws -> [LiveResource] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try LiveDocument.checked(Data(contentsOf: file)).items
    }

    func export(_ entries: [LiveResource]) throws -> Data {
        let pack = LiveDocument(schema: 1, ui: LiveStyle(), copy: [], items: entries)
        let data = try JSONEncoder().encode(pack)
        _ = try LiveDocument.checked(data)
        return data
    }

    func merge(_ urls: [URL], kind: LiveResource.Kind) throws -> [LiveResource] {
        var result = try existing()
        var known = Set(result.map(\.identity))
        var remaining = LiveContract.maxBytes
        guard !urls.isEmpty, urls.count <= 32 else { throw LiveFailure.invalid }
        for url in urls {
            try Task.checkCancellation()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, size <= remaining else { throw LiveFailure.invalid }
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            guard let data = try input.read(upToCount: remaining+1), data.count == size else { throw LiveFailure.invalid }
            remaining -= size
            let incoming: [LiveResource]
            if url.pathExtension.lowercased() == "json" {
                // A personal theme may import assets, never styling, signed-channel state or notices.
                let doc = try LiveDocument.checked(data)
                guard doc.items.allSatisfy({ $0.kind.media }) else { throw LiveFailure.invalid }
                incoming = doc.items
            } else {
                let ext = url.pathExtension.lowercased()
                let format = LiveResource.Format(rawValue: ext == "jpeg" ? "jpg" : ext)
                let hash = OTASHA256.hexDigest(data)
                let media = LiveResource(id: hash, title: url.deletingPathExtension().lastPathComponent,
                                         detail: kind.title, kind: kind, format: format, file: data, sha256: hash)
                try media.validate()
                incoming = [media]
            }
            for item in incoming where known.insert(item.identity).inserted {
                result.append(item)
            }
        }
        let data = try export(result)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        return result
    }

    func remove(_ key: String) throws -> [LiveResource] {
        let result = try existing().filter { $0.identity != key }
        try export(result).write(to: file, options: .atomic)
        return result
    }
}

private struct PersonalThemeFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let bytes: Data
    init(_ data: Data) { bytes = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw LiveFailure.invalid }
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

private struct LiveImage: View {
    let entry: LiveResource
    let edge: Int
    @State private var thumbnail: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        Group {
            if let thumbnail {
                Image(uiImage: thumbnail).resizable().scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: 14).fill(.quaternary).aspectRatio(1, contentMode: .fit)
            }
        }
        .task(id: entry.identity) {
            let next = await LiveShelf.shared.preview(entry, edge: edge)
            guard !Task.isCancelled else { return }
            withAnimation(reduce ? nil : LilaMotion.quick) { thumbnail = next }
        }
        .onDisappear { if edge > 256 { thumbnail = nil } }
        .accessibilityLabel(entry.title)
    }
}

struct LiveLibraryView: View {
    var filter: LiveResource.Kind? = nil
    var choose: ((LiveResource) -> Void)? = nil
    @ObservedObject private var center = LiveCenter.shared
    @State private var personal: [LiveResource] = []
    @State private var category: LiveResource.Kind?
    @State private var query = ""
    @State private var favoritesOnly = false
    @State private var recentFirst = false
    @State private var importing = false
    @State private var exporting = false
    @State private var document: PersonalThemeFile?
    @State private var busy = false
    @State private var feedback: String?
    @State private var selected: LiveResource?
    @State private var removing: LiveResource?
    @AppStorage("live.personal.favorites") private var stars = ""
    @AppStorage("live.personal.recent") private var recent = ""
    @AppStorage("live.personal.draft") private var draft = ""
    @Environment(\.dismiss) private var dismiss
    @Namespace private var zoom
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.lilaLightweightEffects) private var light

    private var all: [LiveResource] {
        var keys = Set<String>()
        return (personal + (center.snapshot?.document?.items ?? [])).filter { keys.insert($0.identity).inserted }
    }

    private var filtered: [LiveResource] {
        let favorites = Set(LilaUsageStore.decode(stars))
        let history = LilaUsageStore.decode(recent)
        let kind = filter ?? category
        let matches = all.filter {
            (kind == nil || kind == $0.kind) && (!favoritesOnly || favorites.contains($0.identity)) &&
            (query.isEmpty || ($0.title + " " + $0.detail).localizedCaseInsensitiveContains(query))
        }
        return recentFirst ? matches.sorted {
            (history.firstIndex(of: $0.identity) ?? Int.max) < (history.firstIndex(of: $1.identity) ?? Int.max)
        } : matches
    }

    private func update(_ operation: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await operation() }
            catch { feedback = LilaCopy.localized("操作失败，请检查文件格式、重复 ID 或 8 MiB 容量上限。","Check format, duplicate IDs or the 8 MiB library limit.") }
        }
    }

    var body: some View {
        List {
            Section {
                if let intro = center.snapshot?.document?.message(filter == .wallet ? .walletIntro : filter == .wallpaper ? .wallpaperIntro : .libraryIntro) {
                    Text(intro).font(.callout)
                }
                if filter == nil {
                    Picker(LilaCopy.localized("分类", "Category"), selection: $category) {
                        Text(LilaCopy.localized("全部", "All")).tag(nil as LiveResource.Kind?)
                        ForEach(LiveResource.Kind.allCases, id: \.self) { kind in Text(kind.title).tag(Optional(kind)) }
                    }
                }
                Toggle(LilaCopy.localized("只看收藏","Favorites only"), isOn: $favoritesOnly)
                Toggle(LilaCopy.localized("最近使用优先","Recent first"), isOn: $recentFirst)
                if busy { ProgressView() }
            }
            let rows = filtered
            if rows.isEmpty {
                ContentUnavailableView(LilaCopy.localized("暂无匹配资源","No matching resources"),
                                       systemImage: "photo.on.rectangle.angled",
                                       description: Text(LilaCopy.localized("导入本地素材或检查资源更新。","Import local files or check for updates.")))
            }
            ForEach(rows, id: \.identity) { item in
                Button {
                    recent = ShelfSelection.recent(item.identity, in: recent)
                    selected = item
                } label: {
                    HStack {
                        if item.kind.media && item.kind != .ringtone {
                            LiveImage(entry: item, edge: 180).frame(width: 54, height: 54)
                        }
                        VStack(alignment: .leading) {
                            Text(item.title).foregroundStyle(.primary)
                            Text(item.kind.title + (item.kind.previewOnly
                                ? LilaCopy.localized(" · 仅预览", " · Preview only") : ""))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if LilaUsageStore.decode(stars).contains(item.identity) { Image(systemName: "star.fill") }
                        if LilaUsageStore.decode(draft).contains(item.identity) { Image(systemName: "checkmark.circle") }
                    }
                    .contentShape(Rectangle())
                }
                .matchedTransitionSource(id: item.identity, in: zoom)
                .buttonStyle(LilaCardPressStyle())
                .swipeActions {
                    if personal.contains(where: { $0.identity == item.identity }) {
                        Button(role: .destructive) { removing = item } label: { Image(systemName: "trash") }
                    }
                }
            }
            Section {
                Button(LilaCopy.localized("批量导入素材或主题包","Import media or theme packs")) { importing = true }
                    .disabled(busy || (filter ?? category)?.media == false)
                let selectedKeys = Set(LilaUsageStore.decode(draft))
                Button(LilaCopy.localized("导出主题方案","Export theme")+" (\(selectedKeys.count))") {
                    let chosen = all.filter { selectedKeys.contains($0.identity) && $0.kind.media }
                    update {
                        guard chosen.count == selectedKeys.count else { throw LiveFailure.invalid }
                        document = PersonalThemeFile(try await LiveShelf.shared.export(chosen))
                        exporting = true
                    }
                }.disabled(busy || selectedKeys.isEmpty)
                if !draft.isEmpty { Button(LilaCopy.localized("清空方案选择","Clear selection")) { draft = "" } }
                Button(LilaCopy.localized("清理缩略图缓存","Clear thumbnail cache")) {
                    Task { await LiveShelf.shared.clear(); feedback = LilaCopy.localized("缓存已清理","Cache cleared") }
                }
            }
        }
        .navigationTitle(LilaCopy.localized("美化资源库","Resource library"))
        .searchable(text: $query)
        .task { do { personal = try await LiveShelf.shared.existing() } catch { feedback = LilaCopy.localized("本地资源校验失败","Local integrity check failed") } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json,.png,.jpeg,.wav], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            let kind = filter ?? category ?? .wallpaper
            update {
                let before = personal.count
                personal = try await LiveShelf.shared.merge(urls, kind: kind)
                feedback = LilaCopy.localized("已导入（自动去重）","Imported after deduplication")+" · \(personal.count-before)"
            }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "LilaTheme") { result in
            document = nil
            if case .failure = result { feedback = LilaCopy.localized("导出失败","Export failed") }
        }
        .confirmationDialog(LilaCopy.localized("从本地资源库删除？","Remove from the local library?"),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { item in
            Button(LilaCopy.localized("删除","Remove"), role: .destructive) {
                update { personal = try await LiveShelf.shared.remove(item.identity) }
            }
        }
        .sheet(item: $selected) { entry in
            let preview = LivePreview(entry: entry, stars: $stars, draft: $draft,
                                      onChoose: choose.map { use in
                { selected = nil; use(entry) }
            })
            if !reduce && !light { preview.navigationTransition(.zoom(sourceID: entry.identity, in: zoom)) }
            else { preview }
        }
        .lilaMessageToast(message: $feedback)
    }
}

private struct LivePreview: View {
    let entry: LiveResource
    @Binding var stars: String
    @Binding var draft: String
    let onChoose: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State private var player: AVAudioPlayer?
    @State private var error = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if entry.kind == .ringtone, let data = entry.file {
                        Button(LilaCopy.localized("试听 / 停止","Play / Stop")) {
                            if player?.isPlaying == true { player?.stop(); return }
                            player = try? AVAudioPlayer(data: data)
                            error = player?.play() != true
                        }
                        if error { Text(LilaCopy.localized("无法试听","Playback failed")) }
                    } else if entry.kind.media {
                        LiveImage(entry: entry, edge: 1600)
                            .modifier(LilaArtworkTilt(enabled: entry.kind == .wallet))
                    }
                    if entry.kind.previewOnly {
                        Text(LilaCopy.localized("仅预览：这类资源在紫序内暂无应用入口，不会写入系统。", "Preview only: this kind of resource has no apply path in LilaShift yet and is never written to the system."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text(verbatim: entry.detail).textSelection(.enabled)
                    let favorite = LilaUsageStore.decode(stars).contains(entry.identity)
                    Button {
                        stars = ShelfSelection.toggled(entry.identity, in: stars)
                        LilaHaptics.selection()
                    } label: {
                        Label(favorite ? LilaCopy.localized("取消收藏","Unfavorite") : LilaCopy.localized("收藏","Favorite"),
                              systemImage: favorite ? "star.fill" : "star")
                    }
                    if entry.kind.media {
                        let included = LilaUsageStore.decode(draft).contains(entry.identity)
                        Button(included ? LilaCopy.localized("移出方案","Remove from theme") : LilaCopy.localized("加入方案","Add to theme")) {
                            draft = ShelfSelection.toggled(entry.identity, in: draft)
                            LilaHaptics.selection()
                        }
                    }
                    if let onChoose {
                        Button(LilaCopy.localized("选用此素材","Use this asset"), action: onChoose).buttonStyle(.glassProminent)
                    }
                }.padding().lilaContentWidth()
            }
            .navigationTitle(entry.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(L("Done")) { dismiss() } }
        }
        .onChange(of: scene) { _, phase in if phase != .active { player?.stop() } }
        .onDisappear { player?.stop(); player = nil }
    }
}

struct LibraryPickerButton: View {
    let kind: LiveResource.Kind
    let choose: (LiveResource) -> Void
    @State private var presenting = false
    @State private var picked: LiveResource?
    var body: some View {
        Button { presenting = true } label: {
            Label(LilaCopy.localized("资源库", "Library") + " · " + kind.title, systemImage: "square.stack")
        }
        .sheet(isPresented: $presenting, onDismiss: {
            if let picked { self.picked = nil; choose(picked) }
        }) {
            NavigationStack {
                LiveLibraryView(filter: kind) { entry in
                    picked = entry
                    presenting = false
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { presenting = false } }
                }
            }
        }
    }
}
