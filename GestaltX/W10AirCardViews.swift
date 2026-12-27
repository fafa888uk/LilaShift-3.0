// SPDX-License-Identifier: GPL-3.0-only
// W10 AirCard views (LilaShift 5.0.0 Wave 2) — preview-only UI
// for the wallet card skin, the lock-screen passcode theme, and
// the pairing-file check. Every button here does something real:
// choose an image, preview it, import or export a theme, import
// or export a pairing file. Nothing applies artwork to Wallet or
// the lock screen, and nothing pairs with a device: applying
// needs the airlift path, which is undecided, so each page says
// so in its footer instead of offering a dead Apply button.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// One export document for all three W10 pages: raw bytes written
/// out through the system exporter (a ZIP for the wallet skin and
/// the .passthm theme, the original file bytes for pairing).
struct W10ExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.zip, .data] }
    let bytes: Data

    init(_ bytes: Data) { self.bytes = bytes }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.bytes = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

/// Loads a user-picked image through the W9 loader (PNG / JPEG /
/// HEIC, at most 20 MiB) and keeps its original bytes, so the
/// wallet export can carry the untouched source as its backup.
private func loadSourceImage(at url: URL) throws -> (image: UIImage, original: Data) {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let cgImage = try W9WallpaperStudio.loadImage(at: url, for: .background)
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    guard size > 0, size <= W9WallpaperStudio.sourceByteLimit else {
        throw W10AirCard.Failure.tooLarge
    }
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    guard let data = try handle.readToEnd() else {
        throw W10AirCard.Failure.unreadable
    }
    return (UIImage(cgImage: cgImage), data)
}

@MainActor
struct W10WalletCardView: View {
    private struct SourceImage: Identifiable {
        let id = UUID()
        let value: UIImage
        let original: Data
    }

    private struct PickRequest: Identifiable, Sendable {
        let id = UUID()
        let url: URL
    }

    @State private var isChoosing = false
    @State private var request: PickRequest?
    @State private var source: SourceImage?
    @State private var nickname = ""
    @State private var aid = ""
    @State private var preview: UIImage?
    @State private var isRendering = false
    @State private var isExporting = false
    @State private var exportBytes: Data?
    @State private var status: String?

    static var title: String { L("Wallet Card Skin") }

    private var network: W10AirCard.WalletCardNetwork {
        W10AirCard.WalletCardNetwork.fromAID(aid)
    }

    private var nicknameValid: Bool {
        nickname.isEmpty || W10AirCard.isValidNickname(nickname)
    }

    var body: some View {
        List {
            Section {
                Button { isChoosing = true } label: {
                    Label(L("Choose Photo"), systemImage: "photo")
                }
                TextField(L("Card Nickname"), text: $nickname)
                .autocorrectionDisabled()
                TextField(L("Applet AID (optional)"), text: $aid)
                .autocapitalization(.none)
                .autocorrectionDisabled()
                if !aid.isEmpty {
                    HStack {
                        Text(L("Network"))
                        Spacer()
                        Text(network == .unknown ? L("Unknown") : network.displayName)
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text(L("Paste the card applet AID to detect its network. Leave it empty to skip detection."))
            }
            .disabled(isRendering || request != nil)

            if let preview {
                Section {
                    Image(uiImage: preview)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                    HStack {
                        Text(L("Preview"))
                        Spacer()
                        Text("1536 × 969")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                if request != nil || isRendering { ProgressView() }
                Button { exportSkin() } label: {
                    Label(L("Export Wallet Skin (.zip)"), systemImage: "square.and.arrow.up")
                }
                .disabled(source == nil || !nicknameValid || request != nil || isRendering)
                if !nicknameValid {
                    Text(L("Nicknames are at most 40 characters."))
                        .foregroundStyle(.secondary)
                }
                if let status { Text(status).foregroundStyle(.secondary) }
            } footer: {
                Text(L("Preview only. The exported ZIP holds the card faces, a transit PDF, your original image, and a summary. It never writes to Wallet."))
            }
        }
        .navigationTitle(Self.title)
        .fileImporter(
            isPresented: $isChoosing,
            allowedContentTypes: [.jpeg, .png, .heic]
        ) { result in
            switch result {
            case .success(let url):
                request = .init(url: url)
                status = nil
            case .failure:
                status = L("Could not open this image.")
            }
        }
        .task(id: request?.id) {
            guard let selected = request else { return }
            let result = await Task.detached(priority: .userInitiated) {
                Result { try loadSourceImage(at: selected.url) }
            }.value
            guard !Task.isCancelled, request?.id == selected.id else { return }
            request = nil
            switch result {
            case .success(let loaded):
                source = .init(value: loaded.image, original: loaded.original)
                status = nil
            case .failure:
                status = L("Could not open this image.")
            }
        }
        .task(id: source?.id) {
            guard let source else { preview = nil; return }
            let image = source.value
            let rendered = await Task.detached(priority: .userInitiated) {
                W10AirCard.renderCardArtwork(image, scale: .threeX)
            }.value
            guard !Task.isCancelled else { return }
            preview = rendered
        }
        .fileExporter(
            isPresented: $isExporting,
            document: exportBytes.map(W10ExportDocument.init),
            contentType: .zip, defaultFilename: "LilaShift-Wallet-Card"
        ) { result in
            exportBytes = nil
            switch result {
            case .success: status = L("Wallet skin exported.")
            case .failure: status = L("Could not export the wallet skin.")
            }
        }
    }

    private func exportSkin() {
        guard let source else {
            status = L("Choose a Wallet image first.")
            return
        }
        let image = source.value
        let original = source.original
        let name = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        let cardNetwork = network
        isRendering = true
        status = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    try W10AirCard.exportWalletSkin(
                        source: image, original: original,
                        nickname: name.isEmpty ? nil : name, network: cardNetwork)
                }
            }.value
            isRendering = false
            switch result {
            case .success(let data):
                exportBytes = data
                isExporting = true
            case .failure:
                status = L("Could not export the wallet skin.")
            }
        }
    }
}


@MainActor
struct W10PasscodeThemeView: View {
    private struct SourceImage: Identifiable {
        let id = UUID()
        let value: UIImage
    }

    private struct PickRequest: Identifiable, Sendable {
        let id = UUID()
        let url: URL
    }

    private struct SliceKey: Equatable {
        let source: UUID?
        let mode: W10AirCard.PasscodeSliceMode
        let zoom: Double
    }

    private static let passthmType = UTType(filenameExtension: "passthm") ?? .zip
    private static let languageChoices: [W10AirCard.PasscodeLanguage] = [.en, .uk, .ru, .other]

    @State private var isChoosing = false
    @State private var request: PickRequest?
    @State private var source: SourceImage?
    @State private var mode = W10AirCard.PasscodeSliceMode.poster
    @State private var language = W10AirCard.PasscodeLanguage.en
    @State private var zoom = 1.0
    @State private var preview: UIImage?
    @State private var importedPreview: UIImage?
    @State private var importedCount: Int?
    /// Digit PNGs of the imported .passthm pack, kept so the
    /// apply section can write them to the lock screen.
    @State private var importedKeys: [String: Data] = [:]
    @State private var isImporting = false
    @State private var isRendering = false
    @State private var isExporting = false
    @State private var exportBytes: Data?
    @State private var status: String?

    static var title: String { L("Passcode Theme") }

    var body: some View {
        List {
            Section {
                Button { isChoosing = true } label: {
                    Label(L("Choose Photo"), systemImage: "photo")
                }
                .accessibilityIdentifier("samae-passcode.choose-photo")
                LibraryPickerButton(kind: .lock) { item in
                        guard let bytes = item.file, let image = UIImage(data: bytes) else { return }
                        source = SourceImage(value: image)
                        importedKeys = [:]
                        importedPreview = nil
                        importedCount = nil
                        zoom = 1
                        status = nil
                    }
                Picker(L("Slice Mode"), selection: $mode) {
                    Text(L("Poster Layout")).tag(W10AirCard.PasscodeSliceMode.poster)
                    Text(L("Circle Layout")).tag(W10AirCard.PasscodeSliceMode.individual)
                }
                .pickerStyle(.segmented)
                Picker(L("Number Labels"), selection: $language) {
                    ForEach(Self.languageChoices, id: \.self) { choice in
                        Text(L(choice.displayName)).tag(choice)
                    }
                }
            } footer: {
                Text(L("One image spans all ten keys, or each key gets its own circular cutout."))
            }
            .disabled(isRendering || request != nil)

            if let preview {
                Section {
                    Image(uiImage: preview)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                    Slider(value: $zoom, in: 0.2...5.0, step: 0.05) {
                        Text(L("Zoom"))
                    }
                    if zoom != 1.0 {
                        Button(L("Reset Zoom")) { zoom = 1.0 }
                    }
                } header: {
                    Text(L("Preview"))
                }
            }

            if let importedPreview {
                Section {
                    Image(uiImage: importedPreview)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                    if let importedCount {
                        HStack {
                            Text(L("Keys Found"))
                            Spacer()
                            Text("\(importedCount)")
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text(L("Imported Theme"))
                }
            }

            Section {
                if request != nil || isRendering { ProgressView() }
                Button { isImporting = true } label: {
                    Label(L("Import .passthm Theme"), systemImage: "square.and.arrow.down")
                }
                Button { exportTheme() } label: {
                    Label(L("Export .passthm Theme"), systemImage: "square.and.arrow.up")
                }
                .disabled(source == nil || request != nil || isRendering)
                if let status { Text(status).foregroundStyle(.secondary) }
            } footer: {
                Text(LilaCopy.localized(
                    "导出生成 .passthm 主题包；下方「应用到锁屏」把同一套十个数字图真实写进锁屏密码键盘缓存，原图先备份可恢复。",
                    "Export builds a .passthm pack; Apply to Lock Screen below writes the same ten digit images into the lock-screen passcode cache, with originals backed up for restore."))
            }

            SamaePasscodeApplySection(
                hasDigits: importedKeys.count == 10 || source != nil,
                digitsProvider: { [importedKeys, source, mode, zoom] in
                    if importedKeys.count == 10 { return importedKeys }
                    guard let image = source?.value else { return nil }
                    return await Task.detached(priority: .userInitiated) {
                        let tiles = W10AirCard.slicePoster(
                            image, zoom: zoom, circles: mode == .individual)
                        var pngs: [String: Data] = [:]
                        for (digit, tile) in tiles {
                            if let data = tile.pngData() { pngs[digit] = data }
                        }
                        return pngs.count == 10 ? pngs : nil
                    }.value
                })
        }
        .navigationTitle(Self.title)
        .fileImporter(
            isPresented: $isChoosing,
            allowedContentTypes: [.jpeg, .png, .heic]
        ) { result in
            switch result {
            case .success(let url):
                request = .init(url: url)
                status = nil
            case .failure:
                status = L("Could not open this image.")
            }
        }
        .task(id: request?.id) {
            guard let selected = request else { return }
            let result = await Task.detached(priority: .userInitiated) {
                Result { try loadSourceImage(at: selected.url) }
            }.value
            guard !Task.isCancelled, request?.id == selected.id else { return }
            request = nil
            switch result {
            case .success(let loaded):
                source = .init(value: loaded.image)
                importedPreview = nil
                importedCount = nil
                importedKeys = [:]
                status = nil
            case .failure:
                status = L("Could not open this image.")
            }
        }
        .task(id: SliceKey(source: source?.id, mode: mode, zoom: zoom)) {
            guard let source else { preview = nil; return }
            let image = source.value
            let sliceMode = mode
            let sliceZoom = zoom
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            let rendered = await Task.detached(priority: .userInitiated) {
                let tiles = W10AirCard.slicePoster(
                    image, zoom: sliceZoom, circles: sliceMode == .individual)
                return W10AirCard.previewKeypad(tiles: tiles, circles: sliceMode == .individual)
            }.value
            guard !Task.isCancelled else { return }
            preview = rendered
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [Self.passthmType]
        ) { result in
            switch result {
            case .success(let url):
                importTheme(at: url)
            case .failure:
                status = L("Could not read this theme file.")
            }
        }
        .fileExporter(
            isPresented: $isExporting,
            document: exportBytes.map(W10ExportDocument.init),
            contentType: .zip, defaultFilename: "LilaShift-Passcode-Theme.passthm"
        ) { result in
            exportBytes = nil
            switch result {
            case .success: status = L("Theme exported.")
            case .failure: status = L("Could not export the theme.")
            }
        }
    }

    private func importTheme(at url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let imported = try W10AirCard.inspectPassthm(at: url)
            var tiles: [String: UIImage] = [:]
            for (digit, data) in imported.keys {
                if let image = UIImage(data: data) { tiles[digit] = image }
            }
            importedPreview = W10AirCard.previewKeypad(tiles: tiles, circles: false)
            importedCount = imported.keys.count
            importedKeys = imported.keys
            status = L("Theme imported.")
        } catch {
            status = L("Could not read this theme file.")
        }
    }

    private func exportTheme() {
        guard let source = source?.value else {
            status = L("Choose a theme image first.")
            return
        }
        let image = source
        let sliceMode = mode
        let sliceZoom = zoom
        let exportLanguage = language
        isRendering = true
        status = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    let tiles = W10AirCard.slicePoster(
                        image, zoom: sliceZoom, circles: sliceMode == .individual)
                    var pngs: [String: Data] = [:]
                    for (digit, tile) in tiles {
                        if let data = tile.pngData() { pngs[digit] = data }
                    }
                    return try W10AirCard.buildPassthm(keys: pngs, language: exportLanguage)
                }
            }.value
            isRendering = false
            switch result {
            case .success(let data):
                exportBytes = data
                isExporting = true
            case .failure:
                status = L("Could not export the theme.")
            }
        }
    }
}


@MainActor
struct W10PairingFileView: View {
    @State private var isImporting = false
    @State private var report: W10AirCard.PairingFileReport?
    @State private var originalBytes: Data?
    @State private var isExporting = false
    @State private var status: String?

    static var title: String { L("Pairing File") }

    private var pairingTypes: [UTType] {
        [
            .propertyList,
            UTType(filenameExtension: "mobiledevicepairing") ?? .data,
            UTType(filenameExtension: "mobilepair") ?? .data,
        ]
    }

    var body: some View {
        List {
            Section {
                Button { isImporting = true } label: {
                    Label(L("Import Pairing File"), systemImage: "square.and.arrow.down")
                }
                if let report {
                    HStack {
                        Text(L("File"))
                        Spacer()
                        Text(report.fileName)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text(L("Host ID"))
                        Spacer()
                        Text(report.hostID ?? L("Unknown"))
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text(L("System BUID"))
                        Spacer()
                        Text(report.systemBUID ?? L("Unknown"))
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text(L("Escrow Bag"))
                        Spacer()
                        Text(report.hasEscrowBag ? L("Yes") : L("No"))
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text(L("Structure"))
                        Spacer()
                        Text(report.isStructurallyValid ? L("Structure Valid") : L("Structure Invalid"))
                            .foregroundStyle(.secondary)
                    }
                    if !report.missingKeys.isEmpty {
                        HStack {
                            Text(L("Missing Keys"))
                            Spacer()
                            Text(report.missingKeys.joined(separator: ", "))
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text(L("No pairing file imported."))
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text(L("This check only reads the file structure. It never proves the file works, and this app never pairs with a device."))
            }

            if report != nil {
                Section {
                    Button { isExporting = true } label: {
                        Label(L("Export Original File"), systemImage: "square.and.arrow.up")
                    }
                    .disabled(originalBytes == nil)
                    Button(role: .destructive) {
                        report = nil
                        originalBytes = nil
                        status = L("Pairing file removed.")
                    } label: {
                        Label(L("Remove Pairing File"), systemImage: "trash")
                    }
                }
            }

            if let status { Text(status).foregroundStyle(.secondary) }

            Section {
                Text(L("SideStore already created one: On My iPhone › SideStore › ALTPairingFile.mobiledevicepairing. On a Mac, copy /var/db/lockdown/<UDID>.plist; on Windows, copy the matching file from the Apple Lockdown folder, then send it to this device. On iOS 27 and later, on-device pairing runs from Settings › Privacy & Security › Developer Mode; LilaShift does not perform that handshake."))
            } header: {
                Text(L("How to Get a Pairing File"))
            }
        }
        .navigationTitle(Self.title)
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: pairingTypes
        ) { result in
            switch result {
            case .success(let url):
                importPairingFile(at: url)
            case .failure:
                status = L("Could not read this pairing file.")
            }
        }
        .fileExporter(
            isPresented: $isExporting,
            document: originalBytes.map(W10ExportDocument.init),
            contentType: .data, defaultFilename: report?.fileName ?? "pairing-file"
        ) { result in
            switch result {
            case .success: status = L("File exported.")
            case .failure: status = L("Could not export the file.")
            }
        }
    }

    private func importPairingFile(at url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let checked = try W10AirCard.validatePairingFile(at: url)
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            guard let bytes = try handle.readToEnd() else {
                throw W10AirCard.Failure.unreadable
            }
            originalBytes = bytes
            report = checked
            status = L("Pairing file imported.")
        } catch {
            status = L("Could not read this pairing file.")
        }
    }
}
