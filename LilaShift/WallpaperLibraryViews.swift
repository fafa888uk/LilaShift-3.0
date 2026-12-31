// SPDX-License-Identifier: GPL-3.0-only
// The user's own pictures, imported via the system pickers. All
// image work goes through the store. Sharing and Photos saves use
// verified originals. A previous home selection stays in the library.
import CoreTransferable
import SwiftUI
import Combine
import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Photos supplies a temporary file. Read it within the provider's
/// lifetime and apply the same byte limit as the Files picker.
private struct WallpaperPhotoTransfer: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            WallpaperPhotoTransfer(data: try WallpaperLibraryStore.readSelectedImage(received.file))
        }
    }
}

// MARK: - Model

/// Serialize reads of legacy gallery metadata away from SwiftUI. The live
/// settings store is resolved on demand so an installation change is visible.
actor WallpaperSelectionStore {
    static let shared = WallpaperSelectionStore()
    private let resolve: @Sendable () -> PersonalizationSettingsStore?

    init(resolve: @escaping @Sendable () -> PersonalizationSettingsStore? = {
        PersonalizationCenter.wallpaperSettingsStore()
    }) {
        self.resolve = resolve
    }

    func read() -> PersonalizationSettingsLoad? { resolve()?.load() }

    func clear(ifSelected id: UUID) -> PersonalizationSettingsLoad? {
        resolve()?.replaceWallpaper(nil, onlyIfSelected: id)
    }
}

/// The wallpaper library model. Owns the store and the Photos
/// exporter (injectable, so tests record the export request instead
/// of claiming a real Photos write). All file work goes through
/// the store; the view only calls this model.
@MainActor
final class WallpaperLibraryModel: ObservableObject {
    @Published private(set) var entries: [WallpaperLibraryEntry] = []
    @Published private(set) var busy = false
    @Published private(set) var loadFailure: String?
    @Published private(set) var hasLoaded = false
    @Published private(set) var unreadableCount = 0
    @Published private(set) var processingStep: ProcessingStep?

    struct ProcessingStep: Equatable {
        let title: String
        let completed: Int
    }

    private var processingTask: Task<Void, Error>?
    private var previewGeneration = UUID()
    @Published var message: String?
    @Published private(set) var homeBackgroundID: UUID?

    typealias FileReader = @Sendable (URL) async throws -> Data

    private let store: WallpaperLibraryStore
    private let selection: WallpaperSelectionStore
    private let readFile: FileReader
    private let exporter: WallpaperPhotoExporting
    private let previewCache: PreviewImageCache
    private let previewQueue: WallpaperLibraryPreviewQueue

    init(store: WallpaperLibraryStore = WallpaperLibraryStore(storage: AppDirectories.wallpaperLibraryStorage),
         exporter: WallpaperPhotoExporting = PhotoLibraryWallpaperExporter(),
         maxPreviewCount: Int = 40,
         previewLoader: WallpaperLibraryPreviewQueue.Loader? = nil,
         fileReader: FileReader? = nil,
         selection: WallpaperSelectionStore = .shared) {
        self.store = store
        self.selection = selection
        self.readFile = fileReader ?? { url in try await store.readPickedDocument(url) }
        self.exporter = exporter
        self.previewCache = PreviewImageCache(maxCount: maxPreviewCount, maxDecodedBytes: 32 * 1024 * 1024)
        self.previewQueue = WallpaperLibraryPreviewQueue(load: previewLoader ?? { request in
            try await store.previewImage(request)
        })
    }

    private func run(_ operation: () async throws -> Void) async {
        guard !busy, !Task.isCancelled else { return }
        busy = true
        message = nil
        defer { busy = false }
        do { try await operation() }
        catch is CancellationError { }
        catch { message = error.localizedDescription }
    }

    /// Progress advances only when a real read/render completes. The
    /// second step commits the image and verifies its stored bytes.
    private func process(_ title: String, operation: @escaping @MainActor () async throws -> Void) async {
        await run {
            processingStep = ProcessingStep(title: title, completed: 0)
            let task = Task { @MainActor in
                try Task.checkCancellation()
                try await operation()
            }
            processingTask = task
            defer {
                processingTask = nil
                processingStep = nil
            }
            do {
                try await withTaskCancellationHandler {
                    try await task.value
                } onCancel: {
                    task.cancel()
                }
            } catch {
                if task.isCancelled {
                    message = LilaCopy.localized("已取消处理", "Processing canceled")
                } else {
                    throw error
                }
            }
        }
    }

    func cancelProcessing() { processingTask?.cancel() }

    private func saveImage(_ data: Data, name: String, category: WallpaperCategory) async throws {
        try Task.checkCancellation()
        processingStep = ProcessingStep(
            title: LilaCopy.localized("正在保存并核对图片", "Saving and verifying the image"), completed: 1)
        let entry = try await store.importImage(data, name: name, category: category)
        accept(entry)
        message = LilaCopy.localized("已保存到我的作品", "Saved to My Creations")
    }

    /// A metadata edit or new copy updates just that entry. Avoid a
    /// complete filesystem scan for each star, title or category edit.
    private func accept(_ entry: WallpaperLibraryEntry) {
        var updated = entries.filter { $0.id != entry.id }
        let position = updated.firstIndex { WallpaperLibraryQuery.Sort.favoritesFirst.precedes(entry, $0) }
        updated.insert(entry, at: position ?? updated.endIndex)
        entries = updated
    }

    func clearPreviewCache() {
        previewGeneration = UUID()
        previewCache.removeAll()
        message = LilaCopy.localized("已清理缩略图内存缓存，原图已保留", "Thumbnail memory cache cleared. Originals kept.")
    }

    func cachedPreview(for request: WallpaperLibraryPreviewRequest) -> UIImage? {
        previewCache.image(for: request)
    }

    func loadPreview(_ request: WallpaperLibraryPreviewRequest) async -> UIImage? {
        guard !Task.isCancelled, entries.contains(where: { $0.id == request.id && $0.sha256 == request.digest }) else { return nil }
        if let cached = cachedPreview(for: request) { return cached }
        let generation = previewGeneration
        guard let bitmap = try? await previewQueue.image(for: request),
              !Task.isCancelled,
              entries.contains(where: { $0.id == request.id && $0.sha256 == request.digest }) else { return nil }
        if let cached = cachedPreview(for: request) { return cached }
        let image = UIImage(cgImage: bitmap)
        // Only small thumbnails survive the view. The full-size derived
        // detail rendition stays with the visible detail screen.
        if request.quality == .thumbnail, generation == previewGeneration { previewCache.store(image, for: request) }
        return image
    }

    func load() async {
        await run {
            do {
                let index = try await store.index()
                let choice = await selection.read()
                try Task.checkCancellation()
                if entries != index.entries { entries = index.entries }
                unreadableCount = index.unreadableCount
                homeBackgroundID = choice?.settings.homeWallpaperID
                if let error = choice?.error { message = error }
                loadFailure = nil
                hasLoaded = true
            } catch is CancellationError {
                return
            } catch {
                // Keep the last good list available for inspection.
                loadFailure = error.localizedDescription
            }
        }
    }

    func importLibrary(_ item: LiveResource, category: WallpaperCategory) async {
        guard let data = item.file, item.kind == .wallpaper else { return }
        await process(LilaCopy.localized("正在导入壁纸","Importing wallpaper")) { [self] in
            try await saveImage(data, name: item.title, category: category)
        }
    }

    func importPhoto(_ item: PhotosPickerItem, category: WallpaperCategory) async {
        await process(LilaCopy.localized("正在读取所选照片", "Reading the selected photo")) { [self] in
            guard let transfer = try await item.loadTransferable(type: WallpaperPhotoTransfer.self) else {
                throw CustomizationFailure("This image could not be used. Choose another image.")
            }
            try await saveImage(transfer.data, name: L("Wallpaper"), category: category)
        }
    }

    func importFile(_ url: URL, category: WallpaperCategory) async {
        await process(LilaCopy.localized("正在读取所选文件", "Reading the selected file")) { [self] in
            let data = try await readFile(url)
            try await saveImage(data, name: url.deletingPathExtension().lastPathComponent, category: category)
        }
    }

    func setFavorite(_ entry: WallpaperLibraryEntry, isFavorite: Bool) async {
        await run { accept(try await store.setFavorite(entry.id, isFavorite: isFavorite)) }
    }

    func setCategory(_ entry: WallpaperLibraryEntry, category: WallpaperCategory) async {
        await run { accept(try await store.setCategory(entry.id, category: category)) }
    }

    func rename(_ entry: WallpaperLibraryEntry, name: String) async {
        await run { accept(try await store.rename(entry.id, name: name)) }
    }

    @discardableResult
    func deleteEntry(_ entry: WallpaperLibraryEntry) async -> Bool {
        var deleted = false
        await run {
            try await store.delete(entry.id)
            deleted = true
            entries.removeAll { $0.id == entry.id }
            previewCache.remove(for: WallpaperLibraryPreviewRequest(id: entry.id, digest: entry.sha256, quality: .thumbnail))
            // A stale gallery must never clear a newer selection.
            let choice = await selection.clear(ifSelected: entry.id)
            homeBackgroundID = choice?.settings.homeWallpaperID
            if let error = choice?.error { message = error }
        }
        return deleted
    }

    func shareOriginal(_ entry: WallpaperLibraryEntry) async -> TemporaryExport? {
        var export: TemporaryExport?
        await run {
            let copy = try await store.shareOriginal(entry.id)
            guard !Task.isCancelled else {
                copy.cleanUp()
                return
            }
            export = copy
        }
        return export
    }

    func saveToPhotos(_ entry: WallpaperLibraryEntry) async {
        await run {
            let data = try await store.imageData(entry.id)
            guard entry.format == AppAppearanceImageFormat.detect(from: data) else {
                throw CustomizationFailure("This wallpaper is damaged. Delete it and import it again.")
            }
            try Task.checkCancellation()
            try await exporter.saveToPhotos(data, filename: entry.exportFilename())
            message = L("Wallpaper saved to Photos. Set it from Photos (Use as Wallpaper) or with the Shortcuts Set Wallpaper action.")
        }
    }

    /// Converts the entry to PNG or JPEG and saves the result as a
    /// new library entry. The original is kept.
    func convertAndSaveCopy(_ entry: WallpaperLibraryEntry, to format: AppAppearanceImageFormat) async {
        await process(LilaCopy.localized("正在转换格式", "Converting the image")) { [self] in
            guard format == .png || format == .jpeg else {
                throw CustomizationFailure("This image format is not supported. Use PNG, JPEG, or HEIC.")
            }
            guard let converted = try await store.convertedImage(entry.id, format: format) else {
                throw CustomizationFailure("This image could not be converted. Choose another image.")
            }
            try await saveImage(
                converted, name: "\(entry.name) (\(format.displayName))", category: entry.category)
        }
    }

    /// Renders the suggested crop at the target size and saves it
    /// as a new library entry. The original is kept.
    func saveCroppedCopy(_ entry: WallpaperLibraryEntry, suggestion: WallpaperCropSuggestion, format: AppAppearanceImageFormat) async {
        await process(LilaCopy.localized("正在裁剪副本", "Cropping a copy")) { [self] in
            guard format == .png || format == .jpeg else {
                throw CustomizationFailure("This image format is not supported. Use PNG, JPEG, or HEIC.")
            }
            guard let rendered = try await store.croppedImage(entry.id, crop: suggestion.crop,
                size: CGSize(width: suggestion.targetWidth, height: suggestion.targetHeight), format: format) else {
                throw CustomizationFailure("This image could not be cropped. Choose another image.")
            }
            try await saveImage(
                rendered, name: "\(entry.name) · \(suggestion.label)", category: entry.category)
        }
    }

    /// Clear an older saved selection only on explicit user request.
    func useDefaultHomeBackground() async {
        await run {
            guard let previous = homeBackgroundID else { return }
            guard let choice = await selection.clear(ifSelected: previous) else {
                message = LilaCopy.localized("暂时无法读取旧版背景选择。", "The previous wallpaper choice is unavailable.")
                return
            }
            homeBackgroundID = choice.settings.homeWallpaperID
            if let error = choice.error { message = error }
            else if homeBackgroundID != nil {
                message = LilaCopy.localized("旧版背景选择已变化，已保留最新选择。", "The newer wallpaper choice was kept.")
            }
        }
    }
}

// MARK: - Home background

/// A bounded preview of the selection saved by earlier releases.
@MainActor
final class HomeBackgroundModel: ObservableObject {
    @Published private(set) var image: UIImage?

    private let store: WallpaperLibraryStore
    private var memoryWarningObserver: NSObjectProtocol?
    private var displayedID: UUID?
    private var reloadToken = UUID()

    init(store: WallpaperLibraryStore = WallpaperLibraryStore(storage: AppDirectories.wallpaperLibraryStorage)) {
        self.store = store
        // A previous selection can be reloaded from the original.
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.dropImage() }
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    private func dropImage() {
        reloadToken = UUID()
        displayedID = nil
        image = nil
    }

    func reload() async {
        guard !Task.isCancelled else { return }
        let ticket = UUID()
        reloadToken = ticket
        let choice = await WallpaperSelectionStore.shared.read()
        guard !Task.isCancelled, ticket == reloadToken else { return }
        guard let id = choice?.settings.homeWallpaperID else { dropImage(); return }
        if displayedID == id, image != nil { return }
        let bitmap = try? await store.homeBackgroundImage(id)
        guard !Task.isCancelled, ticket == reloadToken else { return }
        displayedID = bitmap == nil ? nil : id
        image = bitmap.map { UIImage(cgImage: $0) }
    }
}

// MARK: - Creation studio

/// The first row starts projects; the second refines them. Expansion is
/// still a projection of the registry, not a second source of routes.
enum LilaStudioShelf {
    static let featuredIDs = [
        "page.wallpaperStudio", "page.camloVideo", "page.camloCutout",
        "page.camloMorph", "page.camloParallax", "page.camloParticles"
    ]
    enum Group: String, CaseIterable, Identifiable {
        case compose, effects, library, other
        var id: String { rawValue }
        var title: String {
            switch self {
            case .compose: return LilaCopy.localized("图片与视频", "Photos & video")
            case .effects: return LilaCopy.localized("特效与预览", "Effects & preview")
            case .library: return LilaCopy.localized("壁纸管理", "Manage wallpapers")
            case .other: return LilaCopy.localized("其他工具", "More tools")
            }
        }
        static func group(_ id: String) -> Self {
            switch id {
            case "page.wallpaperStudio", "page.camloVideo", "page.camloCutout", "page.camloDayNight":
                return .compose
            case "page.camloMorph", "page.camloParallax", "page.camloParticles", "page.camloPreview":
                return .effects
            case "page.camloInstalled", "page.camloXray", "page.posterBoard", "page.installedWallpapers":
                return .library
            default: return .other
            }
        }
    }

    static func ordered(_ items: [LilaFeature]) -> [LilaFeature] {
        let available = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        return (featuredIDs + items.map(\.id)).compactMap { id -> LilaFeature? in
            guard seen.insert(id).inserted else { return nil }
            return available[id]
        }
    }

    static func title(for item: LilaFeature) -> String {
        switch item.id {
        case "page.wallpaperStudio": return LilaCopy.localized("壁纸工坊", "Wallpapers")
        case "page.camloVideo": return LilaCopy.localized("视频壁纸", "Video Wallpaper")
        case "page.camloCutout": return LilaCopy.localized("AI 抠图", "AI Cutout")
        case "page.camloMorph": return LilaCopy.localized("上滑变身", "Slide Morph")
        case "page.camloParallax": return LilaCopy.localized("3D 视差", "3D Parallax")
        case "page.camloParticles": return LilaCopy.localized("粒子流光", "Particles")
        default: return item.displayName
        }
    }

    static func tint(for id: String) -> Color {
        switch id {
        case "page.wallpaperStudio": return .indigo
        case "page.camloVideo": return .pink
        case "page.camloCutout": return .teal
        case "page.camloMorph": return .purple
        case "page.camloParallax": return .blue
        case "page.camloParticles": return .orange
        default: return LilaColors.brand
        }
    }
}

/// Both the fourth tab and the existing library route use the same gallery.
/// Only the tab lists creation tools, so the wallpaper workshop never
/// navigates recursively through another studio.
struct LilaCreationStudioView: View {
    @StateObject private var library = WallpaperLibraryModel()

    var body: some View {
        WallpaperLibraryView(model: library, showsStudioTools: true)
    }
}

private extension WallpaperLibraryQuery.Sort {
    var title: String {
        switch self {
        case .favoritesFirst: return LilaCopy.localized("收藏优先", "Favorites first")
        case .newest: return LilaCopy.localized("最近添加", "Newest first")
        case .name: return LilaCopy.localized("按名称", "Name")
        case .largest: return LilaCopy.localized("文件从大到小", "Largest first")
        }
    }
}

private struct WallpaperWorkProgress: View {
    @ObservedObject var model: WallpaperLibraryModel

    var body: some View {
        if let step = model.processingStep {
            HStack(spacing: LilaSpacing.medium) {
                VStack(alignment: .leading, spacing: LilaSpacing.small) {
                    Text("\(step.completed + 1)/2 · \(step.title)").font(.subheadline)
                    ProgressView(value: Double(step.completed), total: 2)
                        .accessibilityLabel(step.title)
                }
                Button { model.cancelProcessing() } label: {
                    Text(L("Cancel"))
                        .frame(minWidth: LilaSpacing.minTapTarget, minHeight: LilaSpacing.minTapTarget)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("studio-cancel-processing")
            }
            .padding(LilaSpacing.large)
            .background(LilaColors.surface)
        }
    }
}

struct WallpaperLibraryView: View {
    @ObservedObject var model: WallpaperLibraryModel
    var showsStudioTools = false

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var showsAllTools = false
    @State private var query = WallpaperLibraryQuery()
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showsPhotos = false
    @State private var showsFilePicker = false
    @State private var importCategory: WallpaperCategory = .other
    @Namespace private var transition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.lilaLightweightEffects) private var lightweight
    @State private var selectedEntryID: UUID?

    private var columns: [GridItem] {
        let size: GridItem.Size = typeSize.isAccessibilitySize
            ? .flexible() : .adaptive(minimum: 138, maximum: 280)
        return [GridItem(size, spacing: LilaSpacing.medium, alignment: .top)]
    }

    private var tools: [LilaFeature] {
        guard showsStudioTools else { return [] }
        if LilaFeatureRegistry.searchKey(query.search).isEmpty {
            return LilaStudioShelf.ordered(LilaFeatureRegistry.features(in: .studio))
        }
        return LilaFeatureRegistry.search(query.search, category: .studio)
    }

    private var visibleEntries: [WallpaperLibraryEntry] {
        if !query.isFiltering, query.sort == .favoritesFirst { return model.entries }
        return query.results(in: model.entries)
    }

    private var selection: Binding<WallpaperLibraryEntry?> {
        Binding(
            get: { selectedEntryID.flatMap { id in model.entries.first(where: { $0.id == id }) } },
            set: { selectedEntryID = $0?.id }
        )
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                toolGrid
                galleryHeading
                if !model.entries.isEmpty || query.isFiltering { filters }
                indexStatus
                gallery
                Text(L("LilaShift cannot set the system wallpaper directly. Save an image to Photos, then set it from Photos (Use as Wallpaper) or with the Shortcuts Set Wallpaper action."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .background {
            if showsStudioTools { LilaBrandCanvas() }
            else { LilaColors.lightBackground.ignoresSafeArea() }
        }
        .navigationTitle(showsStudioTools ? LilaCopy.localized("创作", "Create") : L("Wallpaper Library"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query.search, prompt: showsStudioTools
                    ? LilaCopy.localized("搜索作品或创作工具", "Search creations or tools")
                    : LilaCopy.localized("搜索名称、分类或格式", "Search names, categories or formats"))
        .scrollDismissesKeyboard(.interactively)
        .lilaRefreshRateHint()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { libraryMenu }
        }
        .refreshable { await model.load() }
        .task { await model.load() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selectedEntryID == nil { WallpaperWorkProgress(model: model) }
        }
        .photosPicker(isPresented: $showsPhotos, selection: $selectedPhoto,
                      matching: .images, preferredItemEncoding: .current)
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            selectedPhoto = nil
            Task { await model.importPhoto(item, category: importCategory) }
        }
        .fileImporter(isPresented: $showsFilePicker, allowedContentTypes: [.png, .jpeg, .heic]) { result in
            switch result {
            case .success(let url): Task { await model.importFile(url, category: importCategory) }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { model.message = error.localizedDescription }
            }
        }
        .sheet(item: selection) { entry in
            NavigationStack {
                WallpaperEntryDetailView(entryID: entry.id, model: model)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(L("Done")) { selectedEntryID = nil }.disabled(model.busy)
                        }
                    }
            }
            .interactiveDismissDisabled(model.busy)
            .modifier(ArtworkTransition(id: entry.id, namespace: transition,
                                        enabled: !reduceMotion && !lightweight))
        }
        .lilaMessageToast(message: $model.message)
    }

    @ViewBuilder
    private var toolGrid: some View {
        let matches = tools
        if !matches.isEmpty {
            // Keep the import control and gallery on the first screen.
            // Search always considers the entire catalog.
            let limit = typeSize.isAccessibilitySize ? 2 : LilaStudioShelf.featuredIDs.count
            let searching = !LilaFeatureRegistry.searchKey(query.search).isEmpty
            let folding = !searching && matches.count > limit
            let stack = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: LilaSpacing.xSmall))
                : AnyLayout(HStackLayout(spacing: LilaSpacing.small))
            stack {
                Text(LilaCopy.localized("创作工具", "Creative Tools"))
                    .font(.title2.bold())
                    .foregroundStyle(LilaColors.ink)
                    .accessibilityAddTraits(.isHeader)
                if folding {
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    Button { showsAllTools.toggle() } label: {
                        Label(
                            showsAllTools ? LilaCopy.localized("收起", "Show less")
                                : LilaCopy.localized("全部 \(matches.count) 项", "All \(matches.count) tools"),
                            systemImage: showsAllTools ? "chevron.up" : "chevron.down"
                        )
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(LilaColors.selectedInk)
                        .frame(minWidth: LilaSpacing.minTapTarget, minHeight: LilaSpacing.minTapTarget)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("studio-toggle-tools")
                }
            }
            if searching {
                // Keep exact search results ahead of partial matches.
                toolTiles(matches, showcase: false)
            } else if !showsAllTools && folding {
                toolTiles(Array(matches.prefix(limit)), showcase: true)
            } else {
                let grouped = Dictionary(grouping: matches) { LilaStudioShelf.Group.group($0.id) }
                ForEach(LilaStudioShelf.Group.allCases) { group in
                    if let items = grouped[group], !items.isEmpty {
                        VStack(alignment: .leading, spacing: LilaSpacing.small) {
                            Text(group.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LilaColors.muted)
                                .accessibilityAddTraits(.isHeader)
                            toolTiles(items, showcase: false)
                        }
                    }
                }
            }
        }
    }

    private func toolTiles(_ items: [LilaFeature], showcase: Bool) -> some View {
        let useGems = showcase && typeSize < .xxxLarge
        let regular = widthClass == .regular
        let count = useGems
            ? (typeSize >= .xLarge ? (regular ? 3 : 2) : (regular ? 6 : 3))
            : LilaLayout.gridColumns(widthClass, accessibility: typeSize >= .xxLarge)
        let cells = Array(repeating: GridItem(.flexible(), spacing: LilaSpacing.small, alignment: .top), count: count)
        return LazyVGrid(columns: cells, spacing: LilaSpacing.medium) {
            ForEach(items) { feature in
                AuroraFeatureLink(feature: feature) {
                    if useGems {
                        VStack(spacing: LilaSpacing.small) {
                            LilaToolGem(symbol: feature.systemImage, tint: LilaStudioShelf.tint(for: feature.id))
                            Text(LilaStudioShelf.title(for: feature))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(LilaColors.ink)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget)
                        .contentShape(Rectangle())
                    } else {
                        HStack(spacing: LilaSpacing.small) {
                            Image(systemName: feature.systemImage)
                                .foregroundStyle(LilaStudioShelf.tint(for: feature.id))
                                .frame(width: 24)
                                .accessibilityHidden(true)
                            Text(LilaStudioShelf.title(for: feature))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LilaColors.ink)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, LilaSpacing.medium)
                        .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget, alignment: .leading)
                        .padding(.vertical, LilaSpacing.xSmall)
                        .background(Color(uiColor: .secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: LilaSpacing.tileRadius, style: .continuous))
                        .contentShape(Rectangle())
                    }
                }
                .accessibilityIdentifier("aurora-catalog-feature.\(feature.id)")
            }
        }
        .padding(.horizontal, useGems ? LilaSpacing.small : 0)
        .padding(.vertical, useGems ? LilaSpacing.large : 0)
        .background {
            if useGems {
                RoundedRectangle(cornerRadius: LilaSpacing.cardRadius, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
            }
        }
    }

    private var galleryHeading: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: LilaSpacing.small))
            : AnyLayout(HStackLayout(spacing: LilaSpacing.medium))
        return layout {
            Text(LilaCopy.localized("我的作品", "My Creations"))
                .font(.title2.bold()).foregroundStyle(LilaColors.ink)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                Button { showsPhotos = true } label: {
                    Label(L("Import from Photos"), systemImage: "photo.badge.plus")
                }
                Button { showsFilePicker = true } label: {
                    Label(L("Import an Image File"), systemImage: "folder.badge.plus")
                }
                Picker(L("Category for new imports"), selection: $importCategory) {
                    ForEach(WallpaperCategory.allCases, id: \.self) { category in
                        Text(category.title).tag(category)
                    }
                }
            } label: {
                Label(LilaCopy.localized("导入", "Import"), systemImage: "plus")
                    .font(.headline)
                    .foregroundStyle(NativeDesign.onTint)
                    .padding(.horizontal, LilaSpacing.large)
                    .frame(minHeight: LilaSpacing.minTapTarget)
                    .background(LilaColors.brand, in: Capsule())
            }
            .disabled(model.busy)
            .accessibilityIdentifier("studio-import")
        }
    }

    private var libraryMenu: some View {
        Menu {
            LibraryPickerButton(kind: .wallpaper) { item in
                    Task { await model.importLibrary(item, category: importCategory) }
                }
            Button { Task { await model.load() } } label: {
                Label(LilaCopy.localized("刷新作品", "Refresh creations"), systemImage: "arrow.clockwise")
            }
            Button { model.clearPreviewCache() } label: {
                Label(LilaCopy.localized("清理缩略图内存缓存", "Clear thumbnail memory cache"),
                      systemImage: "memorychip")
            }
            .accessibilityIdentifier("studio-clear-cache")
        } label: {
            Label(LilaCopy.localized("管理作品", "Manage creations"), systemImage: "ellipsis.circle")
                .frame(minWidth: LilaSpacing.minTapTarget, minHeight: LilaSpacing.minTapTarget)
        }
        .disabled(model.busy)
    }

    private var filters: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: LilaSpacing.small))
            : AnyLayout(HStackLayout(spacing: LilaSpacing.small))
        return layout {
            Menu {
                Picker(L("Category"), selection: $query.category) {
                    Text(L("All")).tag(nil as WallpaperCategory?)
                    ForEach(WallpaperCategory.allCases, id: \.self) { category in
                        Text(category.title).tag(category as WallpaperCategory?)
                    }
                }
            } label: {
                Label(query.category?.title ?? L("All"), systemImage: "line.3.horizontal.decrease")
                    .frame(minHeight: LilaSpacing.minTapTarget)
            }
            .accessibilityIdentifier("studio-category")
            Menu {
                Picker(LilaCopy.localized("排序", "Sort"), selection: $query.sort) {
                    ForEach(WallpaperLibraryQuery.Sort.allCases, id: \.self) { sort in
                        Text(sort.title).tag(sort)
                    }
                }
            } label: {
                Label(query.sort.title, systemImage: "arrow.up.arrow.down")
                    .frame(minHeight: LilaSpacing.minTapTarget)
            }
            .accessibilityIdentifier("studio-sort")
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Button { query.favoritesOnly.toggle() } label: {
                Image(systemName: query.favoritesOnly ? "star.fill" : "star")
                    .frame(minWidth: LilaSpacing.minTapTarget, minHeight: LilaSpacing.minTapTarget)
                    .background(query.favoritesOnly ? LilaColors.selection : Color.clear, in: Circle())
            }
            .accessibilityLabel(L("Favorites only"))
            .accessibilityAddTraits(query.favoritesOnly ? .isSelected : [])
            .accessibilityIdentifier("studio-only-favorites")
        }
        .font(.subheadline.weight(.medium))
        .tint(LilaColors.brand)
        .padding(.horizontal, LilaSpacing.medium)
        .padding(.vertical, LilaSpacing.xSmall)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LilaColors.surface, in: RoundedRectangle(cornerRadius: LilaSpacing.tileRadius))
    }

    @ViewBuilder
    private var indexStatus: some View {
        if let failure = model.loadFailure {
            issue(LilaCopy.localized("暂时无法读取作品库", "Could not open the library"), detail: failure)
        } else if model.unreadableCount > 0 {
            issue(LilaCopy.localized("有 \(model.unreadableCount) 项无法读取",
                                     "Unreadable items: \(model.unreadableCount)"),
                  detail: LilaCopy.localized("原文件已保留，可重新读取。", "The files were kept. You can retry."))
        } else if !model.hasLoaded {
            ProgressView(LilaCopy.localized("正在读取作品", "Loading creations"))
                .frame(maxWidth: .infinity)
        }
    }

    private func issue(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: LilaSpacing.small) {
            Label(title, systemImage: "exclamationmark.triangle").font(.headline)
            Text(detail).font(.footnote).foregroundStyle(LilaColors.muted)
            Button(LilaCopy.localized("重新读取", "Retry")) { Task { await model.load() } }
                .frame(minHeight: LilaSpacing.minTapTarget)
                .disabled(model.busy)
        }
        .padding(LilaSpacing.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LilaColors.surface, in: RoundedRectangle(cornerRadius: LilaSpacing.tileRadius))
        .accessibilityIdentifier("studio-library-issue")
    }

    @ViewBuilder
    private var gallery: some View {
        let entries = visibleEntries
        if !entries.isEmpty {
            LazyVGrid(columns: columns, spacing: LilaSpacing.medium) {
                ForEach(entries) { entry in
                    artwork(entry)
                }
            }
            .accessibilityIdentifier("studio-gallery")
        } else if model.hasLoaded, model.loadFailure == nil,
                  model.unreadableCount == 0 || !model.entries.isEmpty {
            VStack(spacing: LilaSpacing.medium) {
                Image(systemName: query.isFiltering ? "magnifyingglass" : "photo.on.rectangle.angled")
                    .font(.largeTitle).foregroundStyle(LilaColors.brand)
                    .accessibilityHidden(true)
                if query.isFiltering {
                    Text(LilaCopy.localized("没有符合条件的作品", "No matching creations"))
                        .font(.headline)
                    Button { query.clearFilters() } label: {
                        Text(LilaCopy.localized("清除搜索和筛选", "Clear search and filters"))
                            .frame(minHeight: LilaSpacing.minTapTarget)
                            .contentShape(Rectangle())
                    }
                } else {
                    Text(LilaCopy.localized("从一张图片开始", "Start with an image")).font(.headline)
                    Text(L("PNG, JPEG, or HEIC, up to 5 MB and 4096 pixels on the longest side."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                    Button { showsPhotos = true } label: {
                        Text(L("Import from Photos"))
                            .frame(minHeight: LilaSpacing.minTapTarget)
                            .contentShape(Rectangle())
                    }
                    .disabled(model.busy)
                }
            }
            .multilineTextAlignment(.center)
            .padding(LilaSpacing.xLarge)
            .frame(maxWidth: .infinity)
            .background(LilaColors.surface, in: RoundedRectangle(cornerRadius: LilaSpacing.cardRadius))
            .accessibilityIdentifier(query.isFiltering ? "studio-no-matches" : "studio-empty")
        }
    }

    private func artwork(_ entry: WallpaperLibraryEntry) -> some View {
        VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
            Button { selectedEntryID = entry.id } label: {
                VStack(alignment: .leading, spacing: LilaSpacing.small) {
                    Rectangle()
                        .fill(LilaColors.secondarySurface)
                        .aspectRatio(1, contentMode: .fit)
                        .overlay {
                            WallpaperLibraryPreviewImage(model: model, entry: entry, quality: .thumbnail) { image, failed in
                                if let image {
                                    Image(uiImage: image).resizable().scaledToFill()
                                } else if failed {
                                    Image(systemName: "exclamationmark.triangle").foregroundStyle(LilaColors.muted)
                                } else {
                                    ProgressView()
                                }
                            }
                        }
                        .clipped()
                    Text(entry.name)
                        .font(.headline).foregroundStyle(LilaColors.ink)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .padding(.horizontal, LilaSpacing.medium)
                }
                .contentShape(Rectangle())
            }
            .matchedTransitionSource(id: entry.id, in: transition)
            .buttonStyle(LilaCardPressStyle())
            .accessibilityLabel("\(entry.name), \(entry.category.title), \(entry.resolutionText), \(entry.format.displayName)")
            .accessibilityIdentifier("studio-open.\(entry.id)")
            HStack(spacing: LilaSpacing.xSmall) {
                VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                    Text(entry.resolutionText)
                    Text("\(entry.category.title) · \(entry.format.displayName)")
                    if model.homeBackgroundID == entry.id {
                        Text(LilaCopy.localized("旧版首页背景", "Previous home image"))
                    }
                }
                .font(.caption)
                .foregroundStyle(LilaColors.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { Task { await model.setFavorite(entry, isFavorite: !entry.isFavorite) } } label: {
                    Image(systemName: entry.isFavorite ? "star.fill" : "star")
                        .foregroundStyle(LilaColors.brand)
                        .frame(minWidth: LilaSpacing.minTapTarget, minHeight: LilaSpacing.minTapTarget)
                }
                .disabled(model.busy)
                .onChange(of: entry.isFavorite) { _, _ in LilaHaptics.selection() }
                .accessibilityLabel(entry.isFavorite
                    ? LilaCopy.localized("取消收藏", "Unfavorite") + " " + entry.name
                    : LilaCopy.localized("收藏", "Favorite") + " " + entry.name)
                .accessibilityIdentifier("studio-favorite.\(entry.id)")
            }
            .padding(.leading, LilaSpacing.medium)
            .padding(.trailing, LilaSpacing.xSmall)
            .padding(.bottom, LilaSpacing.small)
        }
        .background(LilaColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: LilaSpacing.cardRadius))
    }
}

/// Per-appearance image retention: a row can stay drawn during cache
/// eviction, and scrolling it back in starts a new cancellable demand.
private struct ArtworkTransition: ViewModifier {
    let id: UUID
    let namespace: Namespace.ID
    let enabled: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if enabled { content.navigationTransition(.zoom(sourceID: id, in: namespace)) }
        else { content }
    }
}

private struct WallpaperLibraryPreviewImage<Content: View>: View {
    let model: WallpaperLibraryModel
    let entry: WallpaperLibraryEntry
    let quality: WallpaperLibraryPreviewQuality
    @ViewBuilder var content: (UIImage?, Bool) -> Content
    @State private var failed: WallpaperLibraryPreviewRequest?
    @State private var loaded: (WallpaperLibraryPreviewRequest, UIImage)?

    var body: some View {
        let key = WallpaperLibraryPreviewRequest(id: entry.id, digest: entry.sha256, quality: quality)
        // A loading indicator and a decoded image have different SwiftUI
        // identities. Keep the reader and its lifetime on a stable parent so
        // replacing the indicator cannot clear the newly retained detail image.
        ZStack {
            content(loaded?.0 == key ? loaded?.1 : model.cachedPreview(for: key), failed == key)
        }
        .task(id: key) {
            guard loaded?.0 != key else { return }
            loaded = nil
            failed = nil
            let image = await model.loadPreview(key)
            guard !Task.isCancelled else { return }
            if let image { loaded = (key, image) }
            else { failed = key }
        }
        .onDisappear { loaded = nil }
    }
}

// MARK: - Entry detail

/// Always resolve the newest metadata by ID after each edit.
struct WallpaperEntryDetailView: View {
    let entryID: UUID
    @ObservedObject var model: WallpaperLibraryModel
    @Environment(\.dismiss) private var dismiss

    @State private var nameDraft = ""
    @State private var targetDevice: WallpaperDevice?
    @State private var windowPixels: CGSize?
    @State private var orientation: WallpaperCropSuggestion.Orientation = .portrait
    @State private var pendingDelete = false
    @State private var showsCrop = false
    @State private var previewAttempt = UUID()
    @State private var shareExport: TemporaryExport?

    private var entry: WallpaperLibraryEntry? {
        model.entries.first(where: { $0.id == entryID })
    }


    private var deviceName: String {
        targetDevice?.name ?? L("This Device")
    }

    private var suggestions: [WallpaperCropSuggestion] {
        guard let entry, let devicePixelSize = targetDevice?.pixelSize ?? windowPixels else { return [] }
        return WallpaperCropSuggestions.suggestions(
            for: entry.pixelSize, targetPixelSize: devicePixelSize, deviceName: deviceName)
    }

    private var selectedSuggestion: WallpaperCropSuggestion? {
        suggestions.first(where: { $0.orientation == orientation })
    }

    var body: some View {
        if let entry {
            ScrollViewReader { proxy in
                detailList(entry)
                    .background {
                        LilaWindowScreenObserver { screen in
                            windowPixels = WallpaperCropSuggestions.portraitPixels(screen.nativeBounds.size)
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    .onChange(of: showsCrop) { _, _ in proxy.scrollTo("studio-preview", anchor: .top) }
            }
        } else {
            ContentUnavailableView(L("Wallpaper not found"), systemImage: "photo.on.rectangle.angled")
                .navigationTitle(L("Wallpaper"))
                .navigationBarTitleDisplayMode(.inline)
                .task { dismiss() }
        }
    }

    @ViewBuilder
    private func detailList(_ entry: WallpaperLibraryEntry) -> some View {
        List {
            Section {
                preview(entry).id("studio-preview")
                Text(String(format: L("Image: %@ · %d × %d · %d KB"),
                            entry.format.displayName, entry.width, entry.height, entry.byteCount / 1024))
                    .font(.caption).foregroundStyle(LilaColors.muted)
            }

            Section {
                TextField(L("Name"), text: $nameDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { Task { await model.rename(entry, name: nameDraft) } }
                if nameDraft != entry.name {
                    Button(LilaCopy.localized("保存名称", "Save name")) {
                        Task { await model.rename(entry, name: nameDraft) }
                    }
                }
                Picker(L("Category"), selection: Binding(
                    get: { entry.category },
                    set: { category in Task { await model.setCategory(entry, category: category) } }
                )) {
                    ForEach(WallpaperCategory.allCases, id: \.self) { category in
                        Text(category.title).tag(category)
                    }
                }
                .pickerStyle(.menu)
                Toggle(L("Favorite"), isOn: Binding(
                    get: { entry.isFavorite },
                    set: { isFavorite in Task { await model.setFavorite(entry, isFavorite: isFavorite) } }
                ))
            } header: {
                Text(L("Details"))
            }

            Section {
                Picker(L("Device"), selection: $targetDevice) {
                    Text(L("This Device")).tag(nil as WallpaperDevice?)
                    ForEach(WallpaperDevice.knownDevices, id: \.name) { device in
                        Text("\(device.name) · \(device.width) × \(device.height)").tag(device as WallpaperDevice?)
                    }
                }
                .pickerStyle(.menu)
                Picker(L("Orientation"), selection: $orientation) {
                    Text(L("Portrait")).tag(WallpaperCropSuggestion.Orientation.portrait)
                    Text(L("Landscape")).tag(WallpaperCropSuggestion.Orientation.landscape)
                    Text(L("Square")).tag(WallpaperCropSuggestion.Orientation.square)
                }
                .pickerStyle(.menu)
                if let suggestion = selectedSuggestion {
                    Text(String(format: L("Crop: %d × %d from %d × %d"),
                                Int(suggestion.crop.width), Int(suggestion.crop.height),
                                entry.width, entry.height))
                        .font(.caption).foregroundStyle(LilaColors.muted)
                    if suggestion.needsUpscale {
                        Label(L("This image is smaller than the device screen. The cropped copy will be upscaled and may look soft."),
                              systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(Color.gestaltAccent)
                    }
                    Text(LilaCopy.localized("输出尺寸", "Output size") + " · \(suggestion.targetWidth) × \(suggestion.targetHeight)")
                        .font(.caption).foregroundStyle(LilaColors.muted)
                    Toggle(LilaCopy.localized("预览裁剪效果", "Preview crop"), isOn: $showsCrop)
                    Button(L("Save Cropped Copy (PNG)")) {
                        Task { await model.saveCroppedCopy(entry, suggestion: suggestion, format: .png) }
                    }
                    Button(L("Save Cropped Copy (JPEG)")) {
                        Task { await model.saveCroppedCopy(entry, suggestion: suggestion, format: .jpeg) }
                    }
                } else if targetDevice == nil && windowPixels == nil {
                    Text(LilaCopy.localized("无法获取当前屏幕尺寸，请在上方选择目标机型。",
                                            "Screen size unavailable. Select a target device above."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
            } header: {
                Text(L("Crop for a Device"))
            } footer: {
                Text(L("The crop fills the screen without stretching. The original is kept."))
            }

            Section {
                Button(L("Convert to PNG")) { Task { await model.convertAndSaveCopy(entry, to: .png) } }
                Button(L("Convert to JPEG")) { Task { await model.convertAndSaveCopy(entry, to: .jpeg) } }
            } header: {
                Text(LilaCopy.localized("另存副本", "Save a copy"))
            }

            Section {
                Button { Task { await model.saveToPhotos(entry) } } label: {
                    Label(L("Save to Photos"), systemImage: "square.and.arrow.down")
                }
                Button { Task { shareExport = await model.shareOriginal(entry) } } label: {
                    Label(LilaCopy.localized("分享或存储原图", "Share or save original"), systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("studio-share-original")
            } footer: {
                Text(LilaCopy.localized("原图可能包含拍摄位置等信息。请只分享给你信任的人。",
                                        "Originals can include location metadata. Share only with people you trust."))
            }

            if model.homeBackgroundID == entry.id {
                Section {
                    Button(LilaCopy.localized("清除旧版首页背景标记", "Clear previous home selection")) {
                        Task { await model.useDefaultHomeBackground() }
                    }
                } footer: {
                    Text(LilaCopy.localized("首页已使用统一浅紫色。清除旧版标记会保留这张图片。",
                                            "Home uses a lavender background. Clearing the old selection keeps this image."))
                }
            }

            Section {
                Button(L("Delete Wallpaper"), role: .destructive) { pendingDelete = true }
            } footer: {
                Text(L("This only deletes the image from the LilaShift library."))
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background(LilaColors.lightBackground.ignoresSafeArea())
        .environment(\.defaultMinListRowHeight, LilaSpacing.minTapTarget)
        .navigationTitle(entry.name)
        .navigationBarTitleDisplayMode(.inline)
        .disabled(model.busy)
        .safeAreaInset(edge: .bottom, spacing: 0) { WallpaperWorkProgress(model: model) }
        .sheet(item: $shareExport) { export in
            // ShareSheet cleans its temporary file on activity completion.
            ShareSheet(export: export)
        }
        .onAppear { nameDraft = entry.name }
        .onChange(of: entry.name) { _, name in nameDraft = name }
        .alert(L("Delete this wallpaper?"), isPresented: $pendingDelete) {
            Button(L("Cancel"), role: .cancel) { pendingDelete = false }
            Button(L("Delete"), role: .destructive) {
                pendingDelete = false
                Task { if await model.deleteEntry(entry) { dismiss() } }
            }
        } message: {
            Text(L("This only deletes the image from the LilaShift library."))
        }
        .lilaMessageToast(message: $model.message)
    }

    private func preview(_ entry: WallpaperLibraryEntry) -> some View {
        WallpaperLibraryPreviewImage(model: model, entry: entry, quality: .detail) { image, failed in
            if let image {
                if showsCrop, let suggestion = selectedSuggestion {
                    let ratio = CGFloat(suggestion.targetWidth) / CGFloat(suggestion.targetHeight)
                    Rectangle()
                        .fill(LilaColors.secondarySurface)
                        .aspectRatio(ratio, contentMode: .fit)
                        .overlay { Image(uiImage: image).resizable().scaledToFill() }
                        .clipShape(RoundedRectangle(cornerRadius: LilaSpacing.tileRadius))
                        .frame(maxWidth: .infinity, maxHeight: 320)
                        .accessibilityLabel(LilaCopy.localized("裁剪预览", "Crop preview"))
                } else {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(maxHeight: 320)
                        .clipShape(RoundedRectangle(cornerRadius: LilaSpacing.tileRadius))
                        .accessibilityLabel(entry.name)
                }
            } else if failed {
                VStack(spacing: LilaSpacing.small) {
                    Label(LilaCopy.localized("无法读取原图", "Original unavailable"),
                          systemImage: "exclamationmark.triangle")
                    Button(LilaCopy.localized("重新读取", "Retry")) { previewAttempt = UUID() }
                        .frame(minHeight: LilaSpacing.minTapTarget)
                }
                .frame(maxWidth: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 180)
            }
        }
        .id(previewAttempt)
    }
}
