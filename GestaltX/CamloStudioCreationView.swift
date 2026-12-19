// SPDX-License-Identifier: GPL-3.0-only
// Camlo creation views, part 2 (LilaShift 5.0.0 Wave 2, W9 Camlo):
// AI subject cutout, particle light, video wallpaper generation,
// day & night pair, and the 120Hz try-on preview.
//
// The try-on preview is a preview only: it scrubs stills the
// app rendered itself. It measures no frame rate and claims
// none; the footer says so in every locale.
import CoreGraphics
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - AI subject cutout

@MainActor
struct CamloCutoutView: View {
    @State private var isChoosing = false
    @State private var request: CamloFileRequest?
    @State private var source: CGImage?
    @State private var cutout: CGImage?
    @State private var isWorking = false
    @State private var document: CamloPNGDocument?
    @State private var isExporting = false
    @State private var status: String?

    var body: some View {
        List {
            Section {
                Button { isChoosing = true } label: {
                    Label(L("Choose Photo"), systemImage: "photo")
                }
                Button { runCutout() } label: {
                    Label(L("Cut Out Subject"), systemImage: "person.crop.circle")
                }
                .disabled(source == nil || isWorking || request != nil)
            } footer: {
                Text(L("The cutout runs on this device with the Apple Neural Engine. Nothing is uploaded."))
            }
            .disabled(isWorking || request != nil)

            if let cutout {
                Section {
                    Image(decorative: cutout, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 260)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                } footer: {
                    Text(L("The transparent PNG can be picked as the foreground in the parallax studio."))
                }
            }

            Section {
                if request != nil || isWorking { ProgressView() }
                Button { exportPNG() } label: {
                    Label(L("Export Cutout PNG"), systemImage: "square.and.arrow.up")
                }
                .disabled(cutout == nil || isWorking || request != nil)
                if let status { Text(status).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(L("AI 抠图破框"))
        .fileImporter(
            isPresented: $isChoosing,
            allowedContentTypes: [.jpeg, .png, .heic]
        ) { result in
            switch result {
            case .success(let url):
                request = .init(url: url, slot: "source")
                status = nil
            case .failure:
                status = L("This image could not be used. Choose another image.")
            }
        }
        .task(id: request?.id) {
            guard let selected = request else { return }
            let result = await Task.detached(priority: .userInitiated) {
                Result { try W9WallpaperStudio.loadImage(at: selected.url, for: .background) }
            }.value
            guard !Task.isCancelled, request?.id == selected.id else { return }
            request = nil
            switch result {
            case .success(let image):
                source = image
                cutout = nil
            case .failure:
                status = L("This image could not be used. Choose another image.")
            }
        }
        .fileExporter(
            isPresented: $isExporting, document: document, contentType: .png,
            defaultFilename: "LilaShift-Cutout"
        ) { result in
            document = nil
            switch result {
            case .success: status = L("PNG saved.")
            case .failure: status = L("Could not save PNG.")
            }
        }
    }

    private func runCutout() {
        guard let source else { return }
        isWorking = true
        status = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try CamloCutoutService.cutout(image: source) }
            }.value
            isWorking = false
            switch result {
            case .success(let image):
                cutout = image
            case .failure(let error):
                switch error as? CamloStudioFailure {
                case .noSubjectFound:
                    status = L("No foreground subject was found in this image.")
                default:
                    status = L("Vision could not run on this image.")
                }
            }
        }
    }

    private func exportPNG() {
        guard let cutout else { return }
        isWorking = true
        status = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try CamloStudio.pngData(from: cutout) }
            }.value
            isWorking = false
            switch result {
            case .success(let data):
                document = CamloPNGDocument(data)
                isExporting = true
            case .failure:
                status = L("Could not render PNG.")
            }
        }
    }
}

// MARK: - Particle light

@MainActor
struct CamloParticlesView: View {
    @State private var isChoosing = false
    @State private var request: CamloFileRequest?
    @State private var background: CGImage?
    @State private var style = CamloParticleStyle.starfall
    @State private var seed = 7
    @State private var imageVersion = UUID()
    @StateObject private var previewSession = WallpaperPreviewSession<CGImage>()
    @State private var isRendering = false
    @State private var document: CamloPNGDocument?
    @State private var isExporting = false
    @State private var status: String?

    var body: some View {
        List {
            Section {
                Button { isChoosing = true } label: {
                    Label(L("Choose Background"), systemImage: "photo")
                }
            } footer: {
                Text(L("Use a JPG, PNG, or HEIC background. Images stay on this device."))
            }
            .disabled(isRendering || request != nil)

            Section {
                Picker(L("Particle Style"), selection: $style) {
                    ForEach(CamloParticleStyle.allCases) { style in
                        Text(style.displayTitle).tag(style)
                    }
                }
                Stepper(value: $seed, in: 1...99) {
                    Text(L("Seed"))
                }
                Text(String(format: "%d", seed))
                    .foregroundStyle(.secondary)
            }
            .disabled(background == nil)

            if let preview = previewSession.image {
                Section {
                    Image(decorative: preview, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 260)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                } footer: {
                    Text(L("In Sleep, the emitter rests: birth rate is zero, so the Always-On Display costs no extra standby power."))
                }
            }

            Section {
                if request != nil || isRendering { ProgressView() }
                Button { exportPNG() } label: {
                    Label(L("Export Particle PNG"), systemImage: "square.and.arrow.up")
                }
                .disabled(background == nil || request != nil || isRendering)
                if let status { Text(status).foregroundStyle(.secondary) }
            } footer: {
                Text(L("Exports a static 1080 × 1920 PNG of the particle still. It does not set your wallpaper."))
            }
        }
        .navigationTitle(L("粒子流光"))
        .fileImporter(
            isPresented: $isChoosing,
            allowedContentTypes: [.jpeg, .png, .heic]
        ) { result in
            switch result {
            case .success(let url):
                request = .init(url: url, slot: "background")
                status = nil
            case .failure:
                status = L("This image could not be used. Choose another image.")
            }
        }
        .task(id: request?.id) {
            guard let selected = request else { return }
            let result = await Task.detached(priority: .userInitiated) {
                Result { try W9WallpaperStudio.loadImage(at: selected.url, for: .background) }
            }.value
            guard !Task.isCancelled, request?.id == selected.id else { return }
            request = nil
            switch result {
            case .success(let image):
                background = image
                imageVersion = UUID()
            case .failure:
                status = L("This image could not be used. Choose another image.")
            }
        }
        .task(id: CamloParticleKey(version: imageVersion, style: style, seed: seed)) {
            guard !Task.isCancelled else { return }
            guard let background else { previewSession.cancel(clearFrame: true); return }
            let style = style
            let seed = UInt64(seed)
            previewSession.submit(source: WallpaperPreviewSource(primary: imageVersion)) {
                CamloParticleField.render(style: style, seed: seed, over: background, width: 270, height: 480)
            }
        }
        .onDisappear { previewSession.cancel() }
        .fileExporter(
            isPresented: $isExporting, document: document, contentType: .png,
            defaultFilename: "LilaShift-Particles"
        ) { result in
            document = nil
            switch result {
            case .success: status = L("PNG saved.")
            case .failure: status = L("Could not save PNG.")
            }
        }
    }

    private func exportPNG() {
        guard let background else { return }
        let style = style
        let seed = seed
        isRendering = true
        status = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    guard let image = CamloParticleField.render(
                        style: style, seed: UInt64(seed), over: background,
                        width: 1_080, height: 1_920) else {
                        throw CamloStudioFailure.renderFailed
                    }
                    return try CamloStudio.pngData(from: image)
                }
            }.value
            isRendering = false
            switch result {
            case .success(let data):
                document = CamloPNGDocument(data)
                isExporting = true
            case .failure:
                status = L("Could not render PNG.")
            }
        }
    }
}

private struct CamloParticleKey: Equatable {
    let version: UUID
    let style: CamloParticleStyle
    let seed: Int
}

// MARK: - Video wallpaper

/// A `.tendies` wallpaper package export.
struct CamloTendiesDocument: FileDocument {
    static var readableContentTypes: [UTType] { [contentType] }
    static let contentType = UTType(filenameExtension: "tendies") ?? .zip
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

@MainActor
struct CamloVideoView: View {
    @State private var isChoosing = false
    @State private var request: CamloFileRequest?
    @State private var videoURL: URL?
    @State private var info: CamloVideoInfo?
    @State private var framesPerSecond = 18
    @State private var loop = CamloVideoBudget.LoopMode.pingPong
    @State private var poster: CGImage?
    @State private var isWorking = false
    @State private var document: CamloPNGDocument?
    @State private var isExporting = false
    @State private var tendiesDocument: CamloTendiesDocument?
    @State private var isExportingTendies = false
    @State private var status: String?

    private var duration: Double { info?.durationSeconds ?? 0 }

    private var frameCount: Int {
        CamloVideoBudget.frameCount(durationSeconds: duration, framesPerSecond: framesPerSecond)
    }

    /// Frames the clip really needs before the cap, so an
    /// over-budget refusal can show the true number.
    private var neededFrames: Int {
        duration > 0 ? Int(ceil(duration * Double(framesPerSecond))) : 0
    }

    private var withinBudget: Bool {
        info != nil && CamloVideoBudget.isWithinBudget(
            durationSeconds: duration, framesPerSecond: framesPerSecond)
    }

    private var screen: CamloVideoWallpaperScreen {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }.first
        let display = scene?.screen ?? UIScreen.main
        return CamloVideoWallpaperScreen(
            logicalSize: display.bounds.size, scale: display.scale,
            isPad: UIDevice.current.userInterfaceIdiom == .pad)
    }

    var body: some View {
        List {
            Section {
                Button { isChoosing = true } label: {
                    Label(L("Choose Video"), systemImage: "film")
                }
                if let info {
                    LabeledContent(
                        LilaCopy.localized("真实时长", "Real Duration")) {
                        Text(String(format: "%.2f s", info.durationSeconds))
                    }
                    LabeledContent(
                        LilaCopy.localized("画面尺寸", "Display Size")) {
                        Text(String(
                            format: "%d × %d",
                            Int(info.displaySize.width.rounded()),
                            Int(info.displaySize.height.rounded())))
                    }
                }
            } footer: {
                Text(LilaCopy.localized(
                    "按真实时长抽帧生成视频壁纸包（12 / 18 / 24 FPS，最多 150 帧，超预算会明确拒绝、不会截断）。生成后导入并加入壁纸画廊，再到系统「设置 > 墙纸」里选择它；紫序不会直接把它设为锁屏。iPad 屏幕规格未真机验证。",
                    "Frames are extracted by the real duration (12 / 18 / 24 FPS, at most 150 frames; over-budget clips are refused, never truncated). The package is imported into the wallpaper gallery, then you pick it in Settings > Wallpaper; LilaShift does not set it as your Lock Screen directly. The iPad screen class is unverified on a real iPad."))
            }
            .disabled(isWorking || request != nil)

            Section {
                Picker(L("Frame Rate"), selection: $framesPerSecond) {
                    ForEach(CamloVideoBudget.frameRates, id: \.self) { rate in
                        Text(String(format: "%d FPS", rate)).tag(rate)
                    }
                }
                .pickerStyle(.segmented)
                Picker(L("Loop"), selection: $loop) {
                    ForEach(CamloVideoBudget.LoopMode.allCases) { loop in
                        Text(loop.displayTitle).tag(loop)
                    }
                }
                LabeledContent(L("Frame Budget")) {
                    Text(String(format: "%d / %d", neededFrames, CamloVideoBudget.maximumFrames))
                }
                LabeledContent(L("Loop Frames")) {
                    Text(String(format: "%d", CamloVideoBudget.playbackFrameCount(sourceFrames: frameCount, loop: loop)))
                }
                LabeledContent(LilaCopy.localized("本机屏幕规格", "Screen Class")) {
                    Text(screen.screenClass)
                }
                if info != nil && !withinBudget {
                    Text(LilaCopy.localized(
                        "超出帧预算：需要 \(neededFrames) 帧，上限 \(CamloVideoBudget.maximumFrames) 帧。请降低帧率或缩短视频，未生成。",
                        "Over the frame budget: \(neededFrames) frames needed, cap is \(CamloVideoBudget.maximumFrames). Lower the frame rate or shorten the clip; nothing was generated."))
                        .foregroundStyle(.red)
                }
            }
            .disabled(isWorking || request != nil)

            if let poster {
                Section {
                    Image(decorative: poster, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 260)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                } footer: {
                    Text(L("Poster Frame"))
                }
            }

            Section {
                if request != nil || isWorking { ProgressView() }
                Button { generateAndImport() } label: {
                    Label(
                        LilaCopy.localized("生成视频壁纸并导入", "Generate Video Wallpaper & Import"),
                        systemImage: "wand.and.stars")
                }
                .disabled(videoURL == nil || !withinBudget || isWorking || request != nil)
                Button { exportTendies() } label: {
                    Label(
                        LilaCopy.localized("导出 .tendies", "Export .tendies"),
                        systemImage: "square.and.arrow.up")
                }
                .disabled(videoURL == nil || !withinBudget || isWorking || request != nil)
                Button { takePosterFrame() } label: {
                    Label(L("Poster Frame"), systemImage: "photo")
                }
                .disabled(videoURL == nil || isWorking || request != nil)
                Button { exportPNG() } label: {
                    Label(L("Export Poster Frame"), systemImage: "square.and.arrow.up")
                }
                .disabled(poster == nil || isWorking || request != nil)
                if let status { Text(status).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(LilaCopy.localized("视频壁纸生成", "Video Wallpaper"))
        .fileImporter(
            isPresented: $isChoosing,
            allowedContentTypes: [.movie]
        ) { result in
            switch result {
            case .success(let url):
                request = .init(url: url, slot: "video")
                poster = nil
                info = nil
                status = nil
            case .failure:
                status = L("This video could not be used. Choose another video.")
            }
        }
        .task(id: request?.id) {
            guard let selected = request else { return }
            videoURL = selected.url
            do {
                info = try await CamloVideoWallpaper.inspect(url: selected.url)
            } catch {
                info = nil
                status = error.localizedDescription
            }
            if request?.id == selected.id { request = nil }
        }
        .fileExporter(
            isPresented: $isExporting, document: document, contentType: .png,
            defaultFilename: "LilaShift-Poster"
        ) { result in
            document = nil
            switch result {
            case .success: status = L("PNG saved.")
            case .failure: status = L("Could not save PNG.")
            }
        }
        .fileExporter(
            isPresented: $isExportingTendies, document: tendiesDocument,
            contentType: CamloTendiesDocument.contentType,
            defaultFilename: "LilaShift-VideoWallpaper"
        ) { result in
            tendiesDocument = nil
            switch result {
            case .success:
                status = LilaCopy.localized(
                    ".tendies 已导出。可在紫序壁纸库导入，或分享给其他支持 .tendies 的工具；导出本身没有设置锁屏。",
                    ".tendies exported. Import it in the LilaShift wallpaper library or share it to another .tendies tool; exporting did not set your Lock Screen.")
            case .failure:
                status = LilaCopy.localized(
                    ".tendies 导出失败，未保存文件。",
                    "Exporting the .tendies failed; no file was saved.")
            }
        }
    }

    /// Generates the package, then runs the existing import
    /// chain: `CustomizationStore.importWallpaper` into the
    /// library, then `applyWallpaper` into the system gallery.
    /// The final pick in Settings > Wallpaper stays the user's.
    private func generateAndImport() {
        guard let videoURL else { return }
        let rate = framesPerSecond
        let loop = loop
        let screen = screen
        isWorking = true
        status = LilaCopy.localized(
            "正在抽帧生成视频壁纸包…", "Extracting frames and building the wallpaper package…")
        Task {
            do {
                let package = try await Task.detached(priority: .userInitiated) {
                    try await CamloVideoWallpaper.generate(
                        videoURL: videoURL, framesPerSecond: rate,
                        loop: loop, screen: screen)
                }.value
                defer {
                    try? FileManager.default.removeItem(
                        at: package.fileURL.deletingLastPathComponent())
                }
                let store = CustomizationStore(
                    storage: AppDirectories.customizationStorage,
                    device: UIDevice.current.identifierForVendor?.uuidString ?? "local")
                let packID = UUID()
                _ = try await store.importWallpaper(package.fileURL, id: packID)
                do {
                    let packs = try await store.applyWallpaper(packID)
                    let state = packs.first { $0.id == packID }?.installState
                    if state == .applied {
                        status = LilaCopy.localized(
                            "已生成 \(package.frameCount) 帧视频壁纸并加入壁纸画廊。请到系统「设置 > 墙纸」里选择它；紫序没有直接把它设为锁屏。若画廊里没出现，重启设备后再看。",
                            "Generated a \(package.frameCount)-frame video wallpaper and added it to the wallpaper gallery. Pick it in Settings > Wallpaper; LilaShift did not set it as your Lock Screen. If it does not appear, restart the device.")
                    } else {
                        status = LilaCopy.localized(
                            "已生成并导入紫序壁纸库，但加入画廊未完成（状态未确认）。可在壁纸库里继续完成或核验；尚未设为锁屏。",
                            "Generated and imported into the LilaShift library, but adding it to the gallery did not finish (state unconfirmed). Continue or verify it in the wallpaper library; it is not set as your Lock Screen.")
                    }
                } catch {
                    status = LilaCopy.localized(
                        "已生成并导入紫序壁纸库，但加入画廊失败：\(error.localizedDescription) 可在壁纸库里重试应用；尚未设为锁屏。",
                        "Generated and imported into the LilaShift library, but adding it to the gallery failed: \(error.localizedDescription) Retry applying it in the wallpaper library; it is not set as your Lock Screen.")
                }
            } catch {
                status = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func exportTendies() {
        guard let videoURL else { return }
        let rate = framesPerSecond
        let loop = loop
        let screen = screen
        isWorking = true
        status = LilaCopy.localized(
            "正在抽帧生成视频壁纸包…", "Extracting frames and building the wallpaper package…")
        Task {
            do {
                let data = try await Task.detached(priority: .userInitiated) { () throws -> Data in
                    let package = try await CamloVideoWallpaper.generate(
                        videoURL: videoURL, framesPerSecond: rate,
                        loop: loop, screen: screen)
                    defer {
                        try? FileManager.default.removeItem(
                            at: package.fileURL.deletingLastPathComponent())
                    }
                    return try Data(contentsOf: package.fileURL)
                }.value
                tendiesDocument = CamloTendiesDocument(data)
                isExportingTendies = true
                status = nil
            } catch {
                status = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func takePosterFrame() {
        guard let videoURL else { return }
        let at = CamloVideoBudget.posterTime(durationSeconds: duration)
        isWorking = true
        status = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try CamloVideoPoster.posterFrame(from: videoURL, at: at) }
            }.value
            isWorking = false
            switch result {
            case .success(let image):
                poster = image
            case .failure:
                status = L("This video could not be used. Choose another video.")
            }
        }
    }

    private func exportPNG() {
        guard let poster else { return }
        isWorking = true
        status = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try CamloStudio.pngData(from: poster) }
            }.value
            isWorking = false
            switch result {
            case .success(let data):
                document = CamloPNGDocument(data)
                isExporting = true
            case .failure:
                status = L("Could not render PNG.")
            }
        }
    }
}

// MARK: - Day & night pair

@MainActor
struct CamloDayNightView: View {
    @State private var isChoosing = false
    @State private var request: CamloFileRequest?
    @State private var dayImage: CGImage?
    @State private var nightImage: CGImage?
    @State private var isWorking = false
    @State private var pngDocument: CamloPNGDocument?
    @State private var jsonDocument: CamloJSONDocument?
    @State private var isExportingPNG = false
    @State private var isExportingJSON = false
    @State private var exportingNight = false
    @State private var status: String?

    var body: some View {
        List {
            Section {
                Button { isChoosing = true } label: {
                    Label(L("Choose Background"), systemImage: "photo")
                }
            } footer: {
                Text(L("The night variant is a moonlit grade of the day image."))
            }
            .disabled(isWorking || request != nil)

            if let dayImage, let nightImage {
                Section {
                    Image(decorative: dayImage, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 200)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                } header: {
                    Text(L("Day Variant"))
                }
                Section {
                    Image(decorative: nightImage, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 200)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                } header: {
                    Text(L("Night Variant"))
                }
            }

            Section {
                if request != nil || isWorking { ProgressView() }
                Button { exportDay() } label: {
                    Label(L("Export Day PNG"), systemImage: "sun.max")
                }
                .disabled(dayImage == nil || isWorking || request != nil)
                Button { exportNight() } label: {
                    Label(L("Export Night PNG"), systemImage: "moon")
                }
                .disabled(nightImage == nil || isWorking || request != nil)
                Button { exportManifest() } label: {
                    Label(L("Export Pair Manifest"), systemImage: "doc")
                }
                .disabled(dayImage == nil || isWorking || request != nil)
                if let status { Text(status).foregroundStyle(.secondary) }
            } footer: {
                Text(L("Exports the day PNG, the night PNG, and an appearanceAware manifest JSON. Nothing is written to the Lock Screen."))
            }
        }
        .navigationTitle(L("昼夜双生"))
        .fileImporter(
            isPresented: $isChoosing,
            allowedContentTypes: [.jpeg, .png, .heic]
        ) { result in
            switch result {
            case .success(let url):
                request = .init(url: url, slot: "background")
                status = nil
            case .failure:
                status = L("This image could not be used. Choose another image.")
            }
        }
        .task(id: request?.id) {
            guard let selected = request else { return }
            let result = await Task.detached(priority: .userInitiated) {
                Result { try W9WallpaperStudio.loadImage(at: selected.url, for: .background) }
            }.value
            guard !Task.isCancelled, request?.id == selected.id else { return }
            request = nil
            switch result {
            case .success(let image):
                dayImage = image
                nightImage = CamloDayNight.nightImage(from: image)
            case .failure:
                status = L("This image could not be used. Choose another image.")
            }
        }
        .fileExporter(
            isPresented: $isExportingPNG, document: pngDocument, contentType: .png,
            defaultFilename: exportingNight ? "LilaShift-Night" : "LilaShift-Day"
        ) { result in
            pngDocument = nil
            switch result {
            case .success: status = L("PNG saved.")
            case .failure: status = L("Could not save PNG.")
            }
        }
        .fileExporter(
            isPresented: $isExportingJSON, document: jsonDocument, contentType: .json,
            defaultFilename: "LilaShift-DayNight"
        ) { result in
            jsonDocument = nil
            switch result {
            case .success: status = L("Manifest saved.")
            case .failure: status = L("Could not save the manifest.")
            }
        }
    }

    private func exportDay() {
        export(image: dayImage, night: false)
    }

    private func exportNight() {
        export(image: nightImage, night: true)
    }

    private func export(image: CGImage?, night: Bool) {
        guard let image else { return }
        isWorking = true
        status = nil
        exportingNight = night
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try CamloStudio.pngData(from: image) }
            }.value
            isWorking = false
            switch result {
            case .success(let data):
                pngDocument = CamloPNGDocument(data)
                isExportingPNG = true
            case .failure:
                status = L("Could not render PNG.")
            }
        }
    }

    private func exportManifest() {
        isWorking = true
        status = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    try CamloDayNight.manifestJSON(
                        dayFileName: "LilaShift-Day.png",
                        nightFileName: "LilaShift-Night.png")
                }
            }.value
            isWorking = false
            switch result {
            case .success(let data):
                jsonDocument = CamloJSONDocument(data)
                isExportingJSON = true
            case .failure:
                status = L("Could not save the manifest.")
            }
        }
    }
}

// MARK: - 120Hz try-on preview

@MainActor
struct CamloPreviewView: View {
    @State private var isChoosing = false
    @State private var choosingForeground = false
    @State private var request: CamloFileRequest?
    @State private var imageVersion = UUID()
    @State private var background: CGImage?
    @State private var foreground: CGImage?
    @State private var depth = 60.0
    @State private var progress = 0.0
    @StateObject private var previewSession = WallpaperPreviewSession<CGImage>()
    @State private var dragStart: Double?
    @State private var isWorking = false
    @State private var status: String?

    var body: some View {
        List {
            Section {
                Button { chooseForeground(false) } label: {
                    Label(L("Choose Background"), systemImage: "photo")
                }
                Button { chooseForeground(true) } label: {
                    Label(L("Choose Foreground"), systemImage: "square.stack")
                }
                .disabled(background == nil)
            } footer: {
                Text(L("Use a JPG, PNG, or HEIC background and an optional PNG with transparency. Images stay on this device."))
            }
            .disabled(isWorking || request != nil)

            if let preview = previewSession.image {
                Section {
                    Image(decorative: preview, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 300)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    if dragStart == nil { dragStart = progress }
                                    let start = dragStart ?? 0
                                    progress = min(1, max(0, start + Double(value.translation.width / 200)))
                                }
                                .onEnded { _ in dragStart = nil }
                        )
                    Slider(value: $progress, in: 0...1, step: 0.01) {
                        Text(L("Drag sideways to scrub the morph and parallax."))
                    }
                    Picker(L("Depth"), selection: $depth) {
                        Text(String(format: "%.0f%%", 25.0)).tag(25.0)
                        Text(String(format: "%.0f%%", 60.0)).tag(60.0)
                        Text(String(format: "%.0f%%", 100.0)).tag(100.0)
                    }
                    .pickerStyle(.segmented)
                    if let status { Text(status).foregroundStyle(.secondary) }
                } footer: {
                    Text(L("Preview only: this animation is driven by the preview renderer. No frame rate is measured or claimed."))
                }
            } else {
                Section {
                    Text(L("Choose a background to start the try-on."))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(L("试穿预览"))
        .fileImporter(
            isPresented: $isChoosing,
            allowedContentTypes: choosingForeground ? [.png] : [.jpeg, .png, .heic]
        ) { result in
            switch result {
            case .success(let url):
                request = .init(url: url, slot: choosingForeground ? "foreground" : "background")
                status = nil
            case .failure:
                status = L("This image could not be used. Choose another image.")
            }
        }
        .task(id: request?.id) {
            guard let selected = request else { return }
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    try W9WallpaperStudio.loadImage(
                        at: selected.url,
                        for: selected.slot == "foreground" ? .foreground : .background)
                }
            }.value
            guard !Task.isCancelled, request?.id == selected.id else { return }
            request = nil
            switch result {
            case .success(let image):
                if selected.slot == "foreground" { foreground = image }
                else { background = image }
                imageVersion = UUID()
            case .failure:
                status = L("This image could not be used. Choose another image.")
            }
        }
        .task(id: CamloPreviewKey(version: imageVersion, progress: progress, depth: depth)) {
            guard !Task.isCancelled else { return }
            guard let background else { previewSession.cancel(clearFrame: true); return }
            let foreground = foreground
            // Scrubbing drives both the morph progress and parallax shift.
            let shift = CamloParallaxSettings(depthPercent: depth).shift(forDrag: progress * 2 - 1)
            previewSession.submit(source: WallpaperPreviewSource(primary: imageVersion)) {
                try? W9WallpaperStudio.render(background: background, foreground: foreground,
                                              shift: shift, exporting: false)
            }
        }
        .onDisappear { previewSession.cancel() }
    }

    private func chooseForeground(_ value: Bool) {
        choosingForeground = value
        isChoosing = true
    }
}
