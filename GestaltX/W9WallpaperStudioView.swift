// SPDX-License-Identifier: GPL-3.0-only
import CoreGraphics
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct W9WallpaperStudioView: View {
    @State private var inputLayer = W9WallpaperStudio.Layer.background
    @State private var isChoosing = false
    @State private var request: FileRequest?
    @State private var background: LayerImage?
    @State private var foreground: LayerImage?
    @State private var shift = 0.0
    @StateObject private var previewSession = WallpaperPreviewSession<CGImage>()
    @State private var isRendering = false
    @State private var isCutting = false
    @State private var isExporting = false
    @State private var document: PNGDocument?
    @State private var status: String?

    private struct LayerImage: Identifiable {
        let id = UUID()
        let value: CGImage
    }

    private struct FileRequest: Identifiable, Sendable {
        let id = UUID()
        let url: URL
        let layer: W9WallpaperStudio.Layer
    }

    private struct PreviewKey: Equatable {
        let background: UUID?
        let foreground: UUID?
        let shift: Double
    }

    private struct PNGDocument: FileDocument {
        static var readableContentTypes: [UTType] { [.png] }
        let bytes: Data

        init(_ bytes: Data) { self.bytes = bytes }

        init(configuration: ReadConfiguration) throws {
            guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
            self.bytes = bytes
        }

        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
            FileWrapper(regularFileWithContents: bytes)
        }
    }

    static var title: String { LilaLanguage.localized("Parallax Wallpaper Studio", table: "W9Studio") }

    var body: some View {
        List {
            // The catalog promises both workflows. Link to the existing
            // video tool, never to another copy of the studio tab.
            if let video = LilaFeatureRegistry.feature(id: "page.camloVideo") {
                Section {
                    AuroraFeatureLink(feature: video, pressKind: .row) {
                        Label(video.displayName, systemImage: video.systemImage)
                    }
                    .accessibilityIdentifier("studio-open-video")
                    .disabled(isRendering || isCutting || request != nil)
                }
            }
            Section {
                Button { choose(.background) } label: { Label(label("Choose Background"), systemImage: "photo") }
                Button { choose(.foreground) } label: { Label(label("Choose PNG Foreground"), systemImage: "square.stack") }
                    .disabled(background == nil)
                Button { Task { await cutoutForeground() } } label: {
                    Label(LilaCopy.localized("从背景自动抠图生成前景", "Auto-Cutout Foreground from Background"),
                          systemImage: "person.crop.rectangle")
                }
                .disabled(background == nil || isCutting)
                if foreground != nil {
                    Button(label("Remove Foreground")) {
                        foreground = nil
                        shift = 0
                    }
                }
            } header: {
                Text(LilaCopy.localized("图片合成", "Image layers"))
            }
            .disabled(isRendering || request != nil)

            if let preview = previewSession.image {
                Section {
                    Image(decorative: preview, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 260)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                    if foreground != nil {
                        Slider(value: $shift, in: -1...1, step: 0.02) {
                            Text(LilaLanguage.localized("Horizontal Framing", table: "W9Studio"))
                        }
                        if shift != 0 {
                            Button(label("Center Layers")) { shift = 0 }
                        }
                    }
                }
            }

            Section {
                if request != nil || isRendering { ProgressView() }
                Button { exportPNG() } label: {
                    Label(label("Save PNG to Files"), systemImage: "square.and.arrow.up")
                }
                .disabled(background == nil || request != nil || isRendering)
                if let status { Text(status).foregroundStyle(.secondary) }
            } footer: {
                Text(LilaLanguage.localized("Exports a static 1080 × 1920 PNG. It does not set your wallpaper or create a Live Photo.", table: "W9Studio"))
            }
        }
        .navigationTitle(Self.title)
        .fileImporter(
            isPresented: $isChoosing,
            allowedContentTypes: inputLayer == .foreground ? [.png] : [.jpeg, .png, .heic]
        ) { result in
            switch result {
            case .success(let url):
                request = .init(url: url, layer: inputLayer)
                status = nil
            case .failure:
                status = label("Could not open this image.")
            }
        }
        .task(id: request?.id) {
            guard let selected = request else { return }
            let result = await Task.detached(priority: .userInitiated) {
                Result { try W9WallpaperStudio.loadImage(at: selected.url, for: selected.layer) }
            }.value
            guard !Task.isCancelled, request?.id == selected.id else { return }
            request = nil
            switch result {
            case .success(let image):
                if selected.layer == .background { background = .init(value: image) }
                else { foreground = .init(value: image) }
            case .failure(let error):
                status = message(error as? W9WallpaperStudio.Failure)
            }
        }
        .task(id: PreviewKey(background: background?.id, foreground: foreground?.id, shift: shift)) {
            guard !Task.isCancelled else { return }
            guard let background else { previewSession.cancel(clearFrame: true); return }
            let source = WallpaperPreviewSource(primary: background.id, secondary: foreground?.id)
            let foreground = foreground?.value
            let image = background.value
            let shift = shift
            previewSession.submit(source: source) {
                try? W9WallpaperStudio.render(background: image, foreground: foreground,
                                              shift: shift, exporting: false)
            }
        }
        .onDisappear { previewSession.cancel() }
        .fileExporter(
            isPresented: $isExporting, document: document, contentType: .png, defaultFilename: "LilaShift-Wallpaper"
        ) { result in
            document = nil
            switch result {
            case .success: status = label("PNG saved.")
            case .failure: status = label("Could not save PNG.")
            }
        }
    }

    /// Vision subject cutout (line H, S-33): the background's
    /// subject becomes the foreground layer automatically, so
    /// the depth composition no longer needs a hand-made
    /// transparent PNG.
    private func cutoutForeground() async {
        guard let background else { return }
        isCutting = true
        defer { isCutting = false }
        do {
            let cutout = try await SubjectCutoutService.extractForegroundSubject(
                from: background.value)
            foreground = .init(value: cutout)
            status = LilaCopy.localized(
                "主体已抠出并设为前景层，可调横向构图后导出或装包。",
                "Subject cut out and set as the foreground layer. Adjust the framing, then export or package it.")
        } catch {
            status = error.localizedDescription
        }
    }

    private func choose(_ layer: W9WallpaperStudio.Layer) {
        inputLayer = layer
        isChoosing = true
    }

    private func exportPNG() {
        guard let background = background?.value else { return }
        let overlay = foreground?.value
        let framing = shift
        isRendering = true
        status = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try W9WallpaperStudio.png(background: background, foreground: overlay, shift: framing) }
            }.value
            isRendering = false
            switch result {
            case .success(let data):
                document = PNGDocument(data)
                isExporting = true
            case .failure:
                status = label("Could not render PNG.")
            }
        }
    }

    private func label(_ key: String) -> String {
        LilaLanguage.localized(key, table: "W9Studio")
    }

    private func message(_ issue: W9WallpaperStudio.Failure?) -> String {
        switch issue {
        case .tooLarge: label("This image exceeds 20 MiB.")
        case .unsupportedImage: label("The image format, dimensions, or foreground alpha channel are not supported.")
        case .renderFailed: label("Could not render PNG.")
        case .unreadable, nil: label("Could not open this image.")
        }
    }
}
