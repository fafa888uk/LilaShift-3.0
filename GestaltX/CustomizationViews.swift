// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import Combine
import Photos
import UniformTypeIdentifiers

@MainActor
final class CustomizationModel: ObservableObject {
    @Published private(set) var packs: [WallpaperPack] = []
    /// Archived installations whose imported pack was deleted;
    /// still verifiable and undoable, never invisible orphans.
    @Published private(set) var history: [WallpaperPack] = []
    @Published private(set) var previews: [UUID: Data] = [:]
    /// Decoded preview images, one per pack (Stage 9, TASKBOOK
    /// §8.2). The view reads from here and never calls
    /// `UIImage(data:)` in its body; the decode runs once per pack
    /// in `loadPreviews`, off the main thread.
    private(set) var previewCache = PreviewImageCache()
    @Published private(set) var busy = false
    @Published private(set) var isPresenting = false
    private var presentationOwners = Set<UUID>()
    func setPresenting(_ presenting: Bool, owner: UUID) {
        if presenting { presentationOwners.insert(owner) } else { presentationOwners.remove(owner) }
        isPresenting = !presentationOwners.isEmpty
    }
    @Published var message: String?
    private let store: CustomizationStore
    init() {
        store = CustomizationStore(storage: AppDirectories.customizationStorage, device: UIDevice.current.identifierForVendor?.uuidString ?? "local")
    }
    private func run(_ operation: () async throws -> Void) async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        do { try await operation() } catch is CancellationError {} catch { message = error.localizedDescription }
    }
    private func loadPreviews() async {
        for pack in packs where previews[pack.id] == nil {
            guard let data = try? await store.wallpaperPreview(pack.id) else { continue }
            // Decode off the main thread (TASKBOOK §8.2) and store
            // the decoded image; the view reads `previewCache` and
            // never re-decodes on every render. The data is published
            // after the image is stored, so the render that follows
            // the publish always finds the image.
            if let image = await Task.detached(priority: .userInitiated) { UIImage(data: data) }.value {
                previewCache.store(image, for: pack.id)
            }
            previews[pack.id] = data
        }
    }
    func loadWallpapers() async {
        await run {
            packs = try await store.listWallpapers()
            history = (try? await store.installationHistory()) ?? []
            await loadPreviews()
        }
    }
    private func reload() async throws {
        packs = try await store.listWallpapers()
        history = (try? await store.installationHistory()) ?? []
    }
    @discardableResult
    func importWallpaper(_ url: URL, id: UUID = UUID()) async -> Bool {
        defer { CustomizationFiles.discardStagedDirectory(containing: url) }
        guard !busy else { return false }
        busy = true; defer { busy = false }
        do { packs = try await store.importWallpaper(url, id: id); await loadPreviews(); return true }
        catch { message = error.localizedDescription; return false }
    }
    func applyWallpaper(_ pack: WallpaperPack) async {
        await run {
            let wasApplied = pack.isApplied
            packs = try await store.applyWallpaper(pack.id)
            history = (try? await store.installationHistory()) ?? []
            // Report the state that was actually reached and read
            // back, not the state the tap hoped for.
            let state = packs.first { $0.id == pack.id }?.installState
            switch state {
            case .applied where wasApplied:
                message = LilaCopy.localized("这份壁纸已经应用，无需重复应用。",
                                             "This wallpaper is already applied; nothing was installed again.")
            case .applied:
                message = L("Wallpaper added. Open the wallpaper gallery to select it. If it does not appear, restart the device.")
            case .partiallyApplied, .needsRecovery, .applying:
                message = LilaCopy.localized("壁纸尚未完全应用，记录已保留。可继续完成、核验或撤销。",
                                             "The wallpaper is not fully applied yet; the record was kept. Continue, verify, or undo.")
            default:
                message = LilaCopy.localized("壁纸未应用。", "The wallpaper was not applied.")
            }
        }
    }
    func verifyWallpaper(_ pack: WallpaperPack) async {
        await run {
            let result = try await store.verifyWallpaper(pack.id)
            try await reload()
            message = LilaCopy.localized(
                "核验完成：\(result.verified)/\(result.total) 项完整，缺失 \(result.missing) 项，已修改 \(result.changed) 项。",
                "Verified: \(result.verified)/\(result.total) complete, \(result.missing) missing, \(result.changed) changed.")
        }
    }
    func revertWallpaper(_ pack: WallpaperPack) async {
        await run {
            packs = try await store.revertWallpaper(pack.id)
            history = (try? await store.installationHistory()) ?? []
            message = LilaCopy.localized("已撤销这份壁纸的已应用内容，导入包与后来新增的内容已保留。",
                                         "This wallpaper's installation was undone. The imported pack and content added later were kept.")
        }
    }
    func deleteHistory(_ pack: WallpaperPack) async {
        await run {
            try await store.deleteInstallationHistory(pack.id)
            try await reload()
            message = LilaCopy.localized("历史记录已删除。", "History record deleted.")
        }
    }
    /// Saves the pack's wallpaper image to Photos (public Photos API). This
    /// does not set the system wallpaper: the user sets it from Photos
    /// (Use as Wallpaper) or with the Shortcuts Set Wallpaper action.
    func saveWallpaperToPhotos(_ pack: WallpaperPack) async {
        await run {
            let data = try await store.wallpaperImageData(pack.id)
            var authorization = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            if authorization == .notDetermined { authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly) }
            guard authorization == .authorized || authorization == .limited else {
                throw CustomizationFailure("Allow LilaShift to add photos in Settings, then try again.")
            }
            let kind = CustomizationImages.kind(of: data) ?? "png"
            let name = pack.name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = "\(name.isEmpty ? "wallpaper" : name)-wallpaper.\(kind)"
                request.addResource(with: .photo, data: data, options: options)
            }
            message = L("Wallpaper saved to Photos. Set it from Photos (Use as Wallpaper) or with the Shortcuts Set Wallpaper action.")
        }
    }
    func removeWallpaper(_ pack: WallpaperPack) async {
        await run {
            packs = try await store.removeWallpaper(pack.id)
            history = (try? await store.installationHistory()) ?? []
            previews.removeValue(forKey: pack.id); previewCache.remove(for: pack.id)
            message = LilaCopy.localized("已撤销已应用内容并删除导入包。",
                                         "The installation was undone and the imported pack deleted.")
        }
    }
    func deleteImportedWallpaper(_ pack: WallpaperPack) async {
        await run {
            try await store.deleteImportedWallpaper(pack.id)
            packs.removeAll { $0.id == pack.id }
            history = (try? await store.installationHistory()) ?? []
            previews.removeValue(forKey: pack.id)
            previewCache.remove(for: pack.id)
        }
    }
    func open(_ identifier: String) {
        guard GXCustomizationAccess.openApplication(identifier) else {
            message = L("The app could not be opened. Open it manually."); return
        }
    }
}

/// Copy mode owns the document inside this app; it does not depend on retained Files bookmarks.
struct CustomizationFilePicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let complete: (Result<URL, Error>) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(complete, cancel: { dismiss() }) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data, .zip], asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }
    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let complete: (Result<URL, Error>) -> Void
        let cancel: () -> Void
        init(_ complete: @escaping (Result<URL, Error>) -> Void, cancel: @escaping () -> Void) { self.complete = complete; self.cancel = cancel }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { cancel() }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let source = urls.first else { return }
            Task {
                let result: Result<URL, Error> = await Task.detached(priority: .userInitiated) {
                    Result { try CustomizationFiles.stagePickedFile(source) }
                }.value
                complete(result)
            }
        }
    }
}

struct WallpapersView: View {
    @ObservedObject var model: CustomizationModel
    @State private var showsImport = false
    @State private var pendingApply: WallpaperPack?
    @State private var pendingRevert: WallpaperPack?
    @State private var pendingDelete: WallpaperPack?
    @State private var presentationOwner = UUID()

    private func stateLabel(_ pack: WallpaperPack) -> (String, String, Color) {
        switch pack.installState {
        case .notStarted:
            return (LilaCopy.localized("未应用", "Not applied"), "circle", .secondary)
        case .applying:
            return (LilaCopy.localized("应用中", "Applying"), "arrow.triangle.2.circlepath", .orange)
        case .partiallyApplied:
            return (LilaCopy.localized(
                "部分完成 \(pack.committedInstallations)/\(pack.expectedInstallations ?? pack.installations.count)",
                "Partially applied \(pack.committedInstallations)/\(pack.expectedInstallations ?? pack.installations.count)"),
                "exclamationmark.triangle.fill", .orange)
        case .applied:
            return (L("Applied"), "checkmark.circle.fill", .green)
        case .needsRecovery:
            return (LilaCopy.localized("待恢复", "Needs recovery"), "wrench.and.screwdriver.fill", .orange)
        }
    }

    var body: some View {
        List {
            Section {
                Button { showsImport = true } label: { Label(L("Import Wallpaper"), systemImage: "square.and.arrow.down") }
            } footer: { Text(L("Import a .tendies or .zip wallpaper pack. You can also share it to LilaShift.")) }
            if model.packs.isEmpty {
                Section { ContentUnavailableView(L("No Wallpapers"), systemImage: "photo.on.rectangle.angled") }
            } else {
                Section {
                    ForEach(model.packs) { pack in
                        HStack(spacing: 14) {
                            preview(pack).frame(width: 70, height: 110).clipShape(RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 8) {
                                Text(pack.name).font(.headline).lineLimit(2)
                                Label(String(pack.descriptors.count), systemImage: "square.stack").font(.caption).foregroundStyle(.secondary)
                                let state = stateLabel(pack)
                                Label(state.0, systemImage: state.1).font(.caption).foregroundStyle(state.2)
                                HStack {
                                    switch pack.installState {
                                    case .notStarted:
                                        Button(L("Apply")) { pendingApply = pack }
                                    case .applying, .partiallyApplied, .needsRecovery:
                                        Button(LilaCopy.localized("继续完成", "Continue")) { pendingApply = pack }
                                        Button(LilaCopy.localized("核验", "Verify")) {
                                            Task { await model.verifyWallpaper(pack) }
                                        }
                                        Button(LilaCopy.localized("撤销", "Undo"), role: .destructive) {
                                            pendingRevert = pack
                                        }
                                    case .applied:
                                        Button(LilaCopy.localized("核验", "Verify")) {
                                            Task { await model.verifyWallpaper(pack) }
                                        }
                                        Button(LilaCopy.localized("撤销已应用", "Undo installation"), role: .destructive) {
                                            pendingRevert = pack
                                        }
                                    }
                                    Button { Task { await model.saveWallpaperToPhotos(pack) } } label: {
                                        Label(L("Save to Photos"), systemImage: "square.and.arrow.down")
                                    }
                                    Spacer()
                                    Button(role: .destructive) { pendingDelete = pack } label: { Image(systemName: "trash") }
                                        .accessibilityLabel(L("Delete"))
                                }.buttonStyle(.borderless)
                            }
                        }.padding(.vertical, 5)
                    }
                }
            }
            if !model.history.isEmpty {
                Section {
                    ForEach(model.history) { pack in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(pack.name).font(.headline).lineLimit(2)
                            let state = stateLabel(pack)
                            Label(state.0, systemImage: state.1).font(.caption).foregroundStyle(state.2)
                            HStack {
                                if !pack.installations.isEmpty {
                                    Button(LilaCopy.localized("核验", "Verify")) {
                                        Task { await model.verifyWallpaper(pack) }
                                    }
                                    Button(LilaCopy.localized("撤销已应用", "Undo installation"), role: .destructive) {
                                        pendingRevert = pack
                                    }
                                } else {
                                    Button(LilaCopy.localized("删除记录", "Delete record"), role: .destructive) {
                                        Task { await model.deleteHistory(pack) }
                                    }
                                }
                            }.buttonStyle(.borderless)
                        }.padding(.vertical, 5)
                    }
                } header: {
                    Text(LilaCopy.localized("已删除导入包的历史记录", "History of deleted imports"))
                } footer: {
                    Text(LilaCopy.localized(
                        "导入包已删除，但已应用壁纸仍可核验和撤销；撤销后记录会被清除。",
                        "The imported pack is gone, but installed wallpapers can still be verified and undone; undoing clears the record."))
                }
            }
            Section {
                Button { model.open("com.apple.PosterBoard") } label: { Label(L("Open Wallpaper Gallery"), systemImage: "photo.on.rectangle") }
            }
        }
        .navigationTitle(L("Wallpaper Settings"))
        .navigationBarTitleDisplayMode(.inline)
        .disabled(model.busy)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { if model.busy { ProgressView() } } }
        .task { await model.loadWallpapers() }
        .onChange(of: showsImport || pendingApply != nil || pendingRevert != nil || pendingDelete != nil || model.message != nil, initial: true) { _, presenting in
            model.setPresenting(presenting, owner: presentationOwner)
        }
        .onDisappear { if !showsImport { model.setPresenting(false, owner: presentationOwner) } }
        .sheet(isPresented: $showsImport) {
            CustomizationFilePicker { result in
                showsImport = false
                switch result {
                case .success(let url): Task { await model.importWallpaper(url) }
                case .failure(let error): model.message = error.localizedDescription
                }
            }.ignoresSafeArea()
        }
        .alert(L("Apply these changes?"), isPresented: Binding(get: { pendingApply != nil }, set: { if !$0 { pendingApply = nil } })) {
            Button(L("Cancel"), role: .cancel) { pendingApply = nil }
            Button(L("Apply")) { if let pack = pendingApply { Task { await model.applyWallpaper(pack) } }; pendingApply = nil }
        } message: {
            if let pack = pendingApply, pack.installState != .notStarted {
                Text(LilaCopy.localized(
                    "将从中断处继续：已完成 \(pack.committedInstallations)/\(pack.expectedInstallations ?? pack.installations.count) 项，剩余项会逐项复制并校验，已有内容不会被覆盖。",
                    "This resumes where applying stopped: \(pack.committedInstallations)/\(pack.expectedInstallations ?? pack.installations.count) done. Remaining items are copied and verified one by one; existing content is not overwritten."))
            } else {
                Text(L("This adds new wallpapers without replacing your existing ones."))
            }
        }
        .alert(LilaCopy.localized("撤销这份壁纸的已应用内容？", "Undo this wallpaper's installation?"),
               isPresented: Binding(get: { pendingRevert != nil }, set: { if !$0 { pendingRevert = nil } })) {
            Button(L("Cancel"), role: .cancel) { pendingRevert = nil }
            Button(LilaCopy.localized("撤销", "Undo"), role: .destructive) {
                if let pack = pendingRevert { Task { await model.revertWallpaper(pack) } }
                pendingRevert = nil
            }
        } message: {
            Text(LilaCopy.localized(
                "只移除紫序跟踪安装的 \(pendingRevert?.installations.count ?? 0) 项；后来新增的内容和其他壁纸会保留。导入包不会被删除。",
                "Only the \(pendingRevert?.installations.count ?? 0) tracked item(s) LilaShift installed are removed; content added later and other wallpapers are kept. The imported pack is not deleted."))
        }
        .alert(L("Delete the imported wallpaper pack?"), isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            Button(L("Cancel"), role: .cancel) { pendingDelete = nil }
            Button(L("Delete"), role: .destructive) { if let pack = pendingDelete { Task { await model.deleteImportedWallpaper(pack) } }; pendingDelete = nil }
        } message: {
            Text(LilaCopy.localized(
                "只删除紫序内的导入包。已应用壁纸会保留，安装记录会转入下方历史记录，之后仍可核验和撤销。",
                "Only the imported pack inside LilaShift is deleted. Applied wallpapers are kept and the installation record moves to the history below, where it can still be verified and undone."))
        }
        .lilaMessageToast(message: $model.message)
    }
    @ViewBuilder private func preview(_ pack: WallpaperPack) -> some View {
        // The decoded image comes from the cache (Stage 9): decoding
        // `UIImage(data:)` here would re-decode on every render.
        if let image = model.previewCache.image(for: pack.id) {
            Image(uiImage: image).resizable().scaledToFill().clipped()
        } else {
            RoundedRectangle(cornerRadius: 12).fill(Color(uiColor: .tertiarySystemFill))
                .overlay { Image(systemName: "photo.on.rectangle.angled").foregroundStyle(.secondary) }
        }
    }
}
