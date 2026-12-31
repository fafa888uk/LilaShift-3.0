// SPDX-License-Identifier: GPL-3.0-only
// LOW port views (A16/A17/A19/A20/A21/A22/A23): read-only diagnostics
// and reversible tooling, surfaced under Tools > Advanced &
// Diagnostics. Nothing here writes to the MobileGestalt cache or to
// any system database; the only writes are the asset-tag apply
// (one field in the device-configuration plist, reversible) and the
// dialer-skin apply (keypad PNGs in the Phone container, backed up
// beside themselves and restorable).
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// MARK: - A16 Voice memo export

struct VoiceMemoExportView: View {
    @State private var recordings: [VoiceMemoExport.Recording] = []
    @State private var selected: Set<String> = []
    @State private var isScanning = false
    @State private var scanGeneration = 0
    @State private var isExporting = false
    @State private var activeExportID: UUID?
    @State private var exportTask: Task<Void, Never>?
    @State private var pendingResult: VoiceMemoExport.ExportResult?
    @State private var export: TemporaryExport?
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L("Your own Voice Memos recordings, read-only. Only the recordings the app can legitimately reach through the Voice Memos container are listed; nothing is deleted or modified. Export writes a ZIP of the selected recordings so you can share or back them up."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                NavigationLink { VoiceMemoAICheckView() } label: {
                    Label(L("Voice Memo AI Model Check"), systemImage: "waveform.badge.magnifyingglass")
                }
                .buttonStyle(.plain)
                if !recordings.isEmpty {
                    Button(L("Export all, de-duplicated (flat names)")) { dedupExport() }
                        .buttonStyle(GlassPrimaryButtonStyle())
                        .disabled(isExporting)
                }
                if isScanning {
                    ProgressView(L("Scanning recordings…"))
                } else if recordings.isEmpty {
                    Text(L("No Voice Memos recordings were found."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    GlassCard(cornerRadius: GlassTokens.cardRadius) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(recordings) { recording in
                                Button {
                                    if selected.contains(recording.id) { selected.remove(recording.id) }
                                    else { selected.insert(recording.id) }
                                } label: {
                                    HStack {
                                        Image(systemName: selected.contains(recording.id) ? "checkmark.circle.fill" : "circle")
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(recording.displayTitle).font(.subheadline)
                                            Text("\(recording.durationSeconds.map { VoiceMemoExport.formatDuration($0) } ?? L("Unknown duration")) · \(ByteCountFormatter.string(fromByteCount: recording.fileSizeBytes, countStyle: .file))")
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                    }
                                }
                                .buttonStyle(.plain)
                                Divider()
                            }
                        }
                        .padding(GlassTokens.cardPadding)
                    }
                    HStack {
                        Button(L("Export Selected")) { exportRecordings(selected) }
                            .buttonStyle(GlassPrimaryButtonStyle())
                            .disabled(selected.isEmpty || isExporting)
                        Button(L("Export All")) { exportRecordings(Set(recordings.map(\.id))) }
                            .buttonStyle(GlassPrimaryButtonStyle())
                            .disabled(isExporting)
                    }
                }
                if isExporting {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(L("Preparing export…"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L("Cancel")) { cancelExport() }
                    }
                }
                if let pendingResult {
                    partialExportCard(pendingResult)
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                Button(L("Scan Again")) { scan() }
                    .buttonStyle(GlassPrimaryButtonStyle())
                    .disabled(isScanning)
            }
            .padding()
        }
        .background(GlassBackground())
        .navigationTitle(L("Voice Memo Export"))
        .navigationBarTitleDisplayMode(.large)
        .sheet(item: $export) { ShareSheet(export: $0) }
        .task { scan() }
        .onDisappear {
            exportTask?.cancel()
            if let pendingResult {
                VoiceMemoExport.cleanupTask(pendingResult.taskID)
            }
        }
    }

    /// Line I1 / T-10: hard-link de-duplicated flat export of
    /// every recording into a Documents folder.
    private func dedupExport() {
        isExporting = true
        let all = recordings
        Task.detached(priority: .userInitiated) {
            let outcome = try? VoiceMemoDedupExport.exportAll(recordings: all)
            await MainActor.run {
                isExporting = false
                if let outcome {
                    message = String(format: L("Exported %d recordings (%d hard-link duplicates skipped), %@ copied to %@."),
                                     outcome.exported, outcome.duplicatesSkipped,
                                     ByteCountFormatter.string(fromByteCount: outcome.bytesCopied, countStyle: .file),
                                     outcome.directory.lastPathComponent)
                } else {
                    message = L("The de-duplicated export failed; no partial folder was kept as a result.")
                }
            }
        }
    }

    /// A partial export is never shared silently: the user sees
    /// exactly what is missing and decides (LS-AUDIT-0002).
    @ViewBuilder
    private func partialExportCard(_ result: VoiceMemoExport.ExportResult) -> some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Some recordings could not be exported")).font(.headline)
                LabeledContent(L("Exported"), value: "\(result.verifiedCount) / \(result.selectedCount)")
                ForEach(result.failureReasons, id: \.self) { reason in
                    Text(reason).font(.footnote).foregroundStyle(.secondary)
                }
                HStack {
                    Button(L("Share Anyway")) { sharePendingResult() }
                        .buttonStyle(GlassPrimaryButtonStyle())
                    Button(L("Discard")) { discardPendingResult() }
                }
            }
            .padding(GlassTokens.cardPadding)
        }
    }

    private func scan() {
        scanGeneration += 1
        let generation = scanGeneration
        // A rescan clears the previous scan's message up front, so
        // a successful rescan can never keep showing the old error
        // (LS-AUDIT-0013).
        message = nil
        isScanning = true
        Task.detached(priority: .userInitiated) {
            let roots = VoiceMemoExport.discoverRoots()
            let list = VoiceMemoExport.recordings(in: roots)
            await MainActor.run {
                guard scanGeneration == generation else { return }
                recordings = list
                selected = Set(list.map(\.id))
                isScanning = false
                if roots.isEmpty {
                    message = L("The Voice Memos container could not be opened on this device.")
                }
            }
        }
    }

    private func exportRecordings(_ ids: Set<String>) {
        let chosen = recordings.filter { ids.contains($0.id) }
        guard !chosen.isEmpty, !isExporting else { return }
        if let pendingResult {
            VoiceMemoExport.cleanupTask(pendingResult.taskID)
            self.pendingResult = nil
        }
        message = nil
        let taskID = UUID()
        activeExportID = taskID
        isExporting = true
        exportTask = Task.detached(priority: .userInitiated) {
            let result = VoiceMemoExport.exportRecordings(chosen, taskID: taskID)
            await MainActor.run {
                // A late result from a superseded or cancelled
                // export must never overwrite the current state
                // (VM-021); its workspace is released instead.
                guard activeExportID == taskID else {
                    VoiceMemoExport.cleanupTask(result.taskID)
                    return
                }
                activeExportID = nil
                isExporting = false
                applyExportResult(result)
            }
        }
    }

    private func cancelExport() {
        exportTask?.cancel()
        activeExportID = nil
        isExporting = false
        message = L("Export cancelled.")
    }

    private func applyExportResult(_ result: VoiceMemoExport.ExportResult) {
        switch result.completionState {
        case .complete:
            shareResult(result)
        case .partial:
            pendingResult = result
        case .failed:
            // Nothing is offered for sharing when the export failed.
            message = ([L("Could not export the file.")] + result.failureReasons).joined(separator: " ")
            noteCleanupError(result)
        case .cancelled:
            message = L("Export cancelled.")
            noteCleanupError(result)
        }
    }

    private func shareResult(_ result: VoiceMemoExport.ExportResult) {
        do {
            export = try VoiceMemoExport.stageArchive(from: result)
            if let cleanupError = VoiceMemoExport.cleanupTask(result.taskID) {
                message = L("Some temporary export files could not be removed") + ": " + cleanupError
            }
        } catch {
            VoiceMemoExport.cleanupTask(result.taskID)
            message = error.localizedDescription
        }
    }

    private func sharePendingResult() {
        guard let result = pendingResult else { return }
        pendingResult = nil
        shareResult(result)
    }

    private func discardPendingResult() {
        guard let result = pendingResult else { return }
        pendingResult = nil
        if let cleanupError = VoiceMemoExport.cleanupTask(result.taskID) {
            message = L("Some temporary export files could not be removed") + ": " + cleanupError
        } else {
            message = L("Export discarded.")
        }
    }

    private func noteCleanupError(_ result: VoiceMemoExport.ExportResult) {
        guard let cleanupError = result.cleanupError else { return }
        let note = L("Some temporary export files could not be removed") + ": " + cleanupError
        message = message.map { $0 + " " + note } ?? note
    }
}

// MARK: - A20 Model cache probe

struct ModelCacheProbeView: View {
    @State private var items: [ModelCacheProbe.Item] = []
    @State private var isProbing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L("Which Apple Intelligence model caches are actually present on this device, read-only. The probe reports only what it finds — it never guesses a model is present."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if isProbing {
                    ProgressView(L("Probing model caches…"))
                } else if !items.isEmpty {
                    let accessible = items.filter(\.accessible)
                    let totalFiles = accessible.reduce(0) { $0 + $1.fileCount }
                    let totalBytes = accessible.reduce(Int64(0)) { $0 + $1.totalBytes }
                    GlassCard(cornerRadius: GlassTokens.cardRadius) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L("Summary"))
                                .font(.headline)
                            LabeledContent(L("Containers with caches"), value: "\(accessible.count) / \(items.count)")
                            LabeledContent(L("Total files"), value: "\(totalFiles)")
                            LabeledContent(L("Total size"), value: ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))
                        }
                        .padding(GlassTokens.cardPadding)
                    }
                    ForEach(items) { item in
                        GlassCard(cornerRadius: GlassTokens.cardRadius) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(item.title).font(.headline)
                                if item.accessible {
                                    LabeledContent(L("Files"), value: "\(item.fileCount)")
                                    LabeledContent(L("Size"), value: ByteCountFormatter.string(fromByteCount: item.totalBytes, countStyle: .file))
                                    if item.fileCount == 0 {
                                        Text(L("No model caches found here."))
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    }
                                } else {
                                    Text(item.statusNote)
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            .padding(GlassTokens.cardPadding)
                        }
                    }
                    Text(L("Only the readable system translation, voice-memo transcription and visual-analysis container caches are counted. The Apple Intelligence core model weights live in the MobileAsset read-only volume managed by protected daemons, so this probe does not and cannot report them."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button(L("Probe Again")) { probe() }
                    .buttonStyle(GlassPrimaryButtonStyle())
                    .disabled(isProbing)
            }
            .padding()
        }
        .background(GlassBackground())
        .navigationTitle(L("Model Cache Probe"))
        .navigationBarTitleDisplayMode(.large)
        .task { probe() }
    }

    private func probe() {
        isProbing = true
        Task.detached(priority: .userInitiated) {
            let found = ModelCacheProbe.probe()
            await MainActor.run { items = found; isProbing = false }
        }
    }
}

// MARK: - A19 Asset tag

struct AssetTagView: View {
    @State private var current: String?
    @State private var draft = ""
    @State private var isLoading = false
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L("The asset tag is the text shown at the bottom of the Lock Screen (for example an owner or organization label). It is stored in the device-configuration plist and can be removed again at any time."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                GlassCard(cornerRadius: GlassTokens.cardRadius) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("Current Asset Tag")).font(.headline)
                        Text(current ?? L("Not set"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(GlassTokens.cardPadding)
                }
                TextField(L("Asset tag"), text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                HStack {
                    Button(L("Apply")) { apply() }
                        .buttonStyle(GlassPrimaryButtonStyle())
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoading)
                    Button(L("Remove")) { remove() }
                        .buttonStyle(GlassPrimaryButtonStyle())
                        .disabled(current == nil || isLoading)
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                Button(L("Refresh")) { load() }
                    .buttonStyle(GlassPrimaryButtonStyle())
                    .disabled(isLoading)
            }
            .padding()
        }
        .background(GlassBackground())
        .navigationTitle(L("Asset Tag"))
        .navigationBarTitleDisplayMode(.large)
        .task { load() }
    }

    private func load() {
        isLoading = true
        Task.detached(priority: .userInitiated) {
            let value = AssetTag.read()
            await MainActor.run {
                current = value
                if draft.isEmpty { draft = value ?? "" }
                isLoading = false
            }
        }
    }

    private func apply() {
        isLoading = true
        let valueToApply = draft
        Task.detached(priority: .userInitiated) {
            let ok = AssetTag.apply(valueToApply)
            let value = AssetTag.read()
            await MainActor.run {
                current = value
                message = ok
                    ? L("Asset tag applied. Restart the device to see it on the Lock Screen.")
                    : L("The asset tag could not be applied on this device.")
                isLoading = false
            }
        }
    }

    private func remove() {
        isLoading = true
        Task.detached(priority: .userInitiated) {
            let ok = AssetTag.apply("")
            await MainActor.run {
                if ok {
                    current = nil
                    draft = ""
                    message = L("Asset tag removed. Restart the device to see the change.")
                } else {
                    message = L("The asset tag could not be removed on this device.")
                }
                isLoading = false
            }
        }
    }
}

// MARK: - A18 Dialer skin

/// One keypad button cell: the staged replacement image if there is
/// one, else the current artwork, else a numbered placeholder.
/// A separate view (rather than inline in `DialerSkinView.body`) so
/// the compiler type-checks the grid cell on its own — the combined
/// expression timed out in Release builds.
private struct DialerKeypadButton: View {
    let key: DialerSkin.KeypadID
    let data: Data?
    let circle: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 4) {
                if let data, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 64, height: 64)
                        .clipShape(circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 12)))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.15))
                        Text(key.keyNumber).font(.title2)
                    }
                    .frame(width: 64, height: 64)
                }
                Text(key.keyNumber).font(.caption).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(LilaCardPressStyle())
        .accessibilityLabel(key.keyNumber)
    }
}

struct DialerSkinView: View {
    /// Which keypad artwork set is shown and edited: the Phone app
    /// keeps separate light and dark keypad PNGs. This is an explicit
    /// switch because the app is light-only and no longer follows the
    /// system appearance — without it, the dark keypad set could not
    /// be viewed or edited at all.
    @State private var showDarkKeypads = false
    @State private var comparing = false
    @State private var confirmApply = false
    @State private var confirmRestore = false
    @State private var libraryKey = DialerSkin.KeypadID.one
    @State private var otherDraft: [DialerSkin.KeypadID: Data] = [:]
    @State private var container: URL?
    @State private var containerStep: String?
    @State private var current: [DialerSkin.KeypadID: Data] = [:]
    @State private var replacements: [DialerSkin.KeypadID: Data] = [:]
    @State private var circle = false
    @State private var pickingKey: DialerSkin.KeypadID?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showsPicker = false
    @State private var importingTheme = false
    @State private var importingFolder = false
    @State private var isBusy = false
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L("Custom images for the Phone app keypad buttons, staged the same way as launch images: every replaced file is backed up beside itself and can be restored. This is not a system-wide dialer theme — iOS has no public API for that — it replaces the cached button artwork the Phone app reads. After applying, toggle the appearance or restart the device; never force-quit the Phone app."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if container == nil {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("The Phone app container could not be opened on this device."))
                            .font(.subheadline).foregroundStyle(.secondary)
                        if let containerStep {
                            // One line of the access layer's own
                            // step log: where resolution stopped.
                            Text(containerStep)
                                .font(.caption.monospaced()).foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                } else {
                    Toggle(L("Circular buttons"), isOn: $circle)
                        .accessibilityIdentifier("samae-dialer.circular")
                    Picker(L("Keypad appearance"), selection: $showDarkKeypads) {
                        Text(L("Light")).tag(false)
                        Text(L("Dark")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .disabled(isBusy)
                    .onChange(of: showDarkKeypads) { _, _ in
                        let old = replacements
                        replacements = otherDraft
                        otherDraft = old
                        load()
                    }
                    DisclosureGroup(LilaCopy.localized("素材与草稿","Assets and drafts")) {
                        Picker(LilaCopy.localized("目标按键","Target key"), selection: $libraryKey) {
                            ForEach(DialerSkin.KeypadID.allCases, id: \.self) { key in
                                Text(key.keyNumber).tag(key)
                            }
                        }
                        LibraryPickerButton(kind: .dialer) { entry in
                            guard let data = entry.file else { return }
                            let key = libraryKey, crop = circle
                            isBusy = true
                            Task {
                                let result = await Task.detached {
                                    DialerSkin.resize(data, to: CGSize(width: 250, height: 250), circle: crop)
                                }.value
                                replacements[key] = result
                                isBusy = false
                            }
                        }
                        Toggle(LilaCopy.localized("对比原图","Show originals"), isOn: $comparing)
                        Button(LilaCopy.localized("保存当前草稿","Save draft")) { persistDraft(read: false) }
                            .disabled(replacements.isEmpty)
                        Button(LilaCopy.localized("读取已存草稿","Load saved draft")) { persistDraft(read: true) }
                    }.disabled(isBusy)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: GlassTokens.gridSpacing)], spacing: GlassTokens.gridSpacing) {
                        ForEach(DialerSkin.KeypadID.allCases, id: \.self) { key in
                            DialerKeypadButton(
                                key: key,
                                data: comparing ? current[key] : (replacements[key] ?? current[key]),
                                circle: circle
                            ) {
                                pickingKey = key
                                showsPicker = true
                            }
                        }
                    }
                    HStack {
                        Button(L("Apply")) { confirmApply = true }
                            .buttonStyle(GlassPrimaryButtonStyle())
                            .disabled(replacements.isEmpty || isBusy || comparing)
                        Button(L("Restore Originals")) { confirmRestore = true }
                            .buttonStyle(GlassPrimaryButtonStyle())
                            .disabled(isBusy)
                        Button(L("Import Theme")) { importingTheme = true }
                            .buttonStyle(GlassPrimaryButtonStyle())
                            .disabled(isBusy)
                        Button(LilaCopy.localized("导入文件夹", "Import Folder")) { importingFolder = true }
                            .buttonStyle(GlassPrimaryButtonStyle())
                            .disabled(isBusy)
                    }
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                Button(L("Refresh")) { load() }
                    .buttonStyle(GlassPrimaryButtonStyle())
                    .disabled(isBusy)
                    .accessibilityIdentifier("samae-dialer.refresh")
            }
            .padding()
        }
        .background(GlassBackground())
        .confirmationDialog(LilaCopy.localized("备份并写入按键图片？","Back up and write keypad images?"),
                            isPresented: $confirmApply, titleVisibility: .visible) {
            Button(L("Apply")) { if !isBusy { apply() } }
        }
        .confirmationDialog(LilaCopy.localized("从备份还原按键图片？","Restore keypad images from backups?"),
                            isPresented: $confirmRestore, titleVisibility: .visible) {
            Button(L("Restore Originals"), role: .destructive) { if !isBusy { restore() } }
        }
        .navigationTitle(LilaCopy.localized("拨号键盘主题", "Dialer Keypad Theme"))
        .navigationBarTitleDisplayMode(.large)
        .photosPicker(isPresented: $showsPicker, selection: $pickerItem, matching: .images, preferredItemEncoding: .compatible)
        .onChange(of: pickerItem) { _, item in
            guard let item, let key = pickingKey else { return }
            let cropToCircle = circle
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty else {
                    pickerItem = nil
                    return
                }
                // Image decode runs off the main thread (TASKBOOK §8.2):
                // `resize` decodes the picked photo.
                let resized = await Task.detached(priority: .userInitiated) {
                    DialerSkin.resize(data, to: CGSize(width: 250, height: 250), circle: cropToCircle)
                }.value
                replacements[key] = resized
                pickerItem = nil
            }
        }
        .fileImporter(isPresented: $importingTheme, allowedContentTypes: [.zip], allowsMultipleSelection: false) { result in
            let url: URL
            switch result {
            case .failure(let error):
                if let text = PickedFileFeedback.failureMessage(
                    error, chineseAction: "选择拨号盘主题包", englishAction: "Picking a dialer theme") {
                    message = text
                }
                return
            case .success(let urls):
                if let text = PickedFileFeedback.singleSelectionMessage(
                    count: urls.count, chineseAction: "导入拨号盘主题", englishAction: "Dialer theme import") {
                    message = text
                    return
                }
                if let text = PickedFileFeedback.validate(
                    urls[0], chineseAction: "导入拨号盘主题", englishAction: "Dialer theme import",
                    allowedExtensions: ["zip"]) {
                    message = text
                    return
                }
                url = urls[0]
            }
            guard !isBusy else {
                message = LilaCopy.localized("上一项还在处理中，请等它完成后再导入主题，本次未处理。",
                                             "The previous item is still processing; import the theme after it finishes. Nothing was processed.")
                return
            }
            guard url.startAccessingSecurityScopedResource() else {
                message = LilaCopy.localized(
                    "没有读取「\(url.lastPathComponent)」的权限，临时授权可能已失效，请重新选择主题包授权。",
                    "No permission to read \"\(url.lastPathComponent)\"; the temporary grant may have expired. Pick the theme again to re-grant access.")
                return
            }
            // ZIP extraction + reading every keypad PNG runs off the
            // main thread (TASKBOOK §8.2): a theme archive can be
            // multi-MB, and this handler runs on the main actor. The
            // scoped access stays open until the detached work
            // finishes; state is published back on the main actor.
            isBusy = true
            Task.detached(priority: .userInitiated) {
                defer { url.stopAccessingSecurityScopedResource() }
                do {
                    // One import sorts both appearance layers
                    // (line H, S-04): light files land in the
                    // light draft, dark files in the dark draft.
                    let theme = try DialerSkin.dualLayerTheme(fromZipAt: url)
                    await MainActor.run {
                        adoptDualLayer(theme)
                        isBusy = false
                    }
                } catch {
                    await MainActor.run {
                        message = PickedFileFeedback.describe(error)
                        isBusy = false
                    }
                }
            }
        }
        .fileImporter(isPresented: $importingFolder, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else {
                if case .failure(let error) = result,
                   let text = PickedFileFeedback.failureMessage(
                       error, chineseAction: "选择拨号盘主题文件夹", englishAction: "Picking a dialer theme folder") {
                    message = text
                }
                return
            }
            guard !isBusy else {
                message = LilaCopy.localized("上一项还在处理中，请等它完成后再导入主题，本次未处理。",
                                             "The previous item is still processing; import the theme after it finishes. Nothing was processed.")
                return
            }
            isBusy = true
            Task.detached(priority: .userInitiated) {
                do {
                    let theme = try DialerSkin.dualLayerTheme(fromFolder: url)
                    await MainActor.run {
                        adoptDualLayer(theme)
                        isBusy = false
                    }
                } catch {
                    await MainActor.run {
                        message = PickedFileFeedback.describe(error)
                        isBusy = false
                    }
                }
            }
        }
        .task { load() }
    }

    /// Splits a dual-layer import into the two appearance
    /// drafts: the layer matching the current appearance goes
    /// into `replacements`, the other into `otherDraft`, and
    /// both are persisted so switching appearance keeps them.
    private func adoptDualLayer(_ theme: DialerSkin.DualLayerTheme) {
        if showDarkKeypads {
            replacements = theme.dark
            otherDraft = theme.light
        } else {
            replacements = theme.light
            otherDraft = theme.dark
        }
        let light = theme.light, dark = theme.dark
        Task.detached(priority: .utility) {
            try? DialerDraftStore.save(light, dark: false)
            try? DialerDraftStore.save(dark, dark: true)
        }
        message = LilaCopy.localized(
            "主题已按明暗分拣导入：浅色 \(theme.light.count) 个、深色 \(theme.dark.count) 个按键。检查后点应用。",
            "Theme imported with layers sorted: \(theme.light.count) light and \(theme.dark.count) dark keys. Review, then tap Apply.")
    }

    private func persistDraft(read: Bool) {
        guard !isBusy else { return }
        isBusy = true
        let draft = replacements
        let dark = showDarkKeypads
        Task {
            defer { isBusy = false }
            do {
                let saved = try await Task.detached(priority: .utility) { () throws -> [DialerSkin.KeypadID: Data] in
                    if !read {
                        try DialerDraftStore.save(draft, dark: dark)
                        return draft
                    }
                    return try DialerDraftStore.load(dark: dark)
                }.value
                replacements = saved
                message = LilaCopy.localized("草稿已就绪，未写入系统","Draft ready. System unchanged.")
            } catch { message = LilaCopy.localized("草稿不可用","Draft unavailable") }
        }
    }

    private func load() {
        isBusy = true
        let dark = showDarkKeypads
        Task.detached(priority: .userInitiated) {
            let resolved = DialerSkin.phoneContainerDiagnostic()
            let found = resolved.container
            let keys: [DialerSkin.KeypadID: Data] = found.flatMap { try? DialerSkin.currentKeypads(container: $0, dark: dark) } ?? [:]
            await MainActor.run {
                container = found
                containerStep = found == nil ? resolved.lastStep : nil
                current = keys
                isBusy = false
                // The failure sentence itself is rendered once by
                // the body (with the step line below it); setting
                // the same sentence as the banner message here
                // showed it twice.
            }
        }
    }

    private func apply() {
        guard let container else { return }
        isBusy = true
        let dark = showDarkKeypads
        let images = replacements
        Task.detached(priority: .userInitiated) {
            do {
                let result = try DialerSkin.apply(images: images, container: container)
                let keys = try? DialerSkin.currentKeypads(container: container, dark: dark)
                await MainActor.run {
                    current = keys ?? [:]
                    replacements = [:]
                    LilaOperationState.batch(success: result.applied, failed: result.failed, restored: false)
                        .record("page.dialerTheme")
                    if result.applied > 0 && result.failed == 0 { LilaOperationState.written.record("page.dialerTheme") }
                    message = result.failed == 0
                        ? L("Dialer skin applied. Toggle the appearance or restart the device to see it.")
                        : L("Dialer skin applied with some invalid images skipped.")
                    isBusy = false
                }
            } catch {
                await MainActor.run { message = error.localizedDescription; isBusy = false }
            }
        }
    }

    private func restore() {
        guard let container else { return }
        isBusy = true
        let dark = showDarkKeypads
        Task.detached(priority: .userInitiated) {
            do {
                let count = try DialerSkin.restore(container: container)
                let keys = try? DialerSkin.currentKeypads(container: container, dark: dark)
                await MainActor.run {
                    current = keys ?? [:]
                    replacements = [:]
                    message = count == 0
                        ? L("No backed-up keypad originals were found.")
                        : L("Original keypad images restored. Toggle the appearance or restart the device to see them.")
                    isBusy = false
                }
            } catch {
                await MainActor.run { message = error.localizedDescription; isBusy = false }
            }
        }
    }
}

// MARK: - A21 SiriHub guard

struct SiriHubGuardView: View {
    @State private var status: SiriHubGuard.Status = .unknown

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L("DeviceSupportsSiriHub is the on-device Siri Hub intent-routing slot. When SiriHub routing is on, enabling Siri AI can hang at “Adding Siri support”, so the staging guard blocks AI staging until it is off. The status below is the live system answer, read-only."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                GlassCard(cornerRadius: GlassTokens.cardRadius) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("SiriHub Routing")).font(.headline)
                        switch status {
                        case .conflict:
                            Label(SiriHubGuard.conflictReason, systemImage: "exclamationmark.triangle")
                                .font(.subheadline).foregroundStyle(.orange)
                        case .clear:
                            Label(L("SiriHub routing is off. Siri AI staging is not blocked by this guard."), systemImage: "checkmark.circle")
                                .font(.subheadline).foregroundStyle(.green)
                        case .unknown:
                            Label(SiriHubGuard.unknownNote, systemImage: "minus.circle")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(GlassTokens.cardPadding)
                }
                Text(L("Key: waGD2UTpntjbDXD1r3oALQ. Not present in the 1.1.1 key set."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button(L("Refresh")) { refresh() }
                    .buttonStyle(GlassPrimaryButtonStyle())
            }
            .padding()
        }
        .background(GlassBackground())
        .navigationTitle(L("SiriHub Guard"))
        .navigationBarTitleDisplayMode(.large)
        .task { refresh() }
    }

    private func refresh() {
        Task.detached(priority: .userInitiated) {
            let found = SiriHubGuard.liveStatus()
            await MainActor.run { status = found }
        }
    }
}

// MARK: - A22 MG keys table

struct MGKeysTableView: View {
    @EnvironmentObject private var model: GestaltManager
    @State private var catalogDraft: FieldDraft?
    @State private var query = ""
    /// Debounced search text (TASKBOOK §8.2, Stage 3 pattern): the
    /// full-table filter runs on the debounced value, so fast typing
    /// runs the pipeline once per pause instead of once per keystroke
    /// in the body.
    @StateObject private var searchDebouncer = SearchDebouncer()

    var body: some View {
        VStack(alignment: .leading, spacing: GlassTokens.rowSpacing) {
            Text(L("Every MobileGestalt key the app knows about, with its meaning and the open-source source it was verified against. Nothing here is guessed."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            TextField(L("Search keys"), text: $query)
                .textFieldStyle(.roundedBorder)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .onChange(of: query) { _, newValue in searchDebouncer.submit(newValue) }
            // Line I2 (worstgestalt parity): tapping a catalog row
            // starts a staged edit prefilled with that key — including
            // keys not present in the loaded cache — through the
            // existing FieldDraft staging flow.
            List(MGKeysTable.matching(searchDebouncer.debounced)) { entry in
                Button {
                    if let value = model.preview?.extra[entry.key] {
                        let kind = PlistValueKind.detect(value)
                        catalogDraft = FieldDraft(originalKey: entry.key, key: entry.key, kind: kind, text: kind.text(for: value), originalValue: value)
                    } else {
                        catalogDraft = FieldDraft(key: entry.key)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.name).font(.subheadline)
                        Text(entry.key).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        Text(entry.meaning).font(.caption).foregroundStyle(.secondary)
                        Text(entry.source).font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
        }
        .padding()
        .background(GlassBackground())
        .navigationTitle(L("MobileGestalt Keys"))
        .navigationBarTitleDisplayMode(.large)
        .sheet(item: $catalogDraft) { FieldEditorView(draft: $0).environmentObject(model) }
    }
}

// MARK: - A23 Compatibility matrix

struct CompatibilityMatrixView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(CompatibilityMatrix.verificationDisclaimer)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(L("System Version"))
                    .font(.headline)
                ForEach(CompatibilityMatrix.systemRows) { row in
                    GlassCard(cornerRadius: GlassTokens.cardRadius) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(row.feature).font(.subheadline)
                            ForEach(Array(zip(CompatibilityMatrix.iosColumns, row.cells)), id: \.0) { column, cell in
                                HStack(alignment: .top, spacing: 8) {
                                    compatibilityBadge(cell.status)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(column).font(.caption).foregroundStyle(.secondary)
                                        Text(cell.note).font(.caption)
                                    }
                                }
                            }
                            Text(row.source).font(.caption2).foregroundStyle(.tertiary)
                        }
                        .padding(GlassTokens.cardPadding)
                    }
                }
                Text(L("Device"))
                    .font(.headline)
                ForEach(CompatibilityMatrix.deviceRows) { row in
                    GlassCard(cornerRadius: GlassTokens.cardRadius) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top, spacing: 8) {
                                compatibilityBadge(row.status)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.device).font(.subheadline)
                                    Text(row.feature).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Text(row.note).font(.caption)
                            Text(row.source).font(.caption2).foregroundStyle(.tertiary)
                        }
                        .padding(GlassTokens.cardPadding)
                    }
                }
                Text(L("Installation"))
                    .font(.headline)
                ForEach(CompatibilityMatrix.installRows) { row in
                    GlassCard(cornerRadius: GlassTokens.cardRadius) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(row.method).font(.subheadline)
                            Text(row.requirement).font(.caption)
                            Text(row.note).font(.caption).foregroundStyle(.secondary)
                            Text(row.source).font(.caption2).foregroundStyle(.tertiary)
                        }
                        .padding(GlassTokens.cardPadding)
                    }
                }
            }
            .padding()
        }
        .background(GlassBackground())
        .navigationTitle(L("Compatibility"))
        .navigationBarTitleDisplayMode(.large)
    }

    private func compatibilityBadge(_ status: CompatibilityMatrix.Status) -> some View {
        let (text, symbol, color): (String, String, Color) = {
            switch status {
            case .supported: return (L("Supported"), "checkmark.circle.fill", .green)
            case .unsupported: return (L("Unsupported"), "xmark.circle.fill", .red)
            case .unverified: return (L("Unverified"), "minus.circle.fill", .secondary)
            case .conditional: return (L("Conditional"), "exclamationmark.circle.fill", .orange)
            }
        }()
        return Label(text, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(color)
    }
}
