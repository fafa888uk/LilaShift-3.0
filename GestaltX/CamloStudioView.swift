// SPDX-License-Identifier: GPL-3.0-only
// Camlo creation studio (LilaShift 5.0.0 Wave 2, W9 Camlo).
//
// The hub and the first two creation views (Slide-to-Morph,
// naked-eye 3D parallax). Every view here only exports files;
// nothing writes PosterBoard or the system Lock Screen.
// Image loading and the parallax render reuse
// `W9WallpaperStudio` instead of duplicating them.
import CoreGraphics
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shared export documents

/// A PNG file export (transparent PNGs keep their alpha).
struct CamloPNGDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.png] }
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

/// A JSON file export (the day/night pair manifest).
struct CamloJSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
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

/// One picked file, with the slot it belongs to. Mirrors the
/// `FileRequest` shape of `W9WallpaperStudioView`.
struct CamloFileRequest: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    let slot: String
}

/// The identity of a scrubbed preview: the image generation
/// plus the scrub position. A new image bumps `version`, so a
/// replacement re-renders even when the frame count is unchanged.
struct CamloPreviewKey: Equatable {
    let version: UUID
    let progress: Double
    let depth: Double

    init(version: UUID, progress: Double, depth: Double = 0) {
        self.version = version
        self.progress = progress
        self.depth = depth
    }
}

private struct CamloMorphPreviewKey: Equatable {
    let version: UUID
    let progress: Double
    let plan: CamloMorphPlan
}

// MARK: - Hub

@MainActor
struct CamloStudioView: View {
    var body: some View {
        List {
            Section {
                NavigationLink {
                    CamloMorphView()
                } label: {
                    Label(L("上滑变身工坊"), systemImage: "square.stack.3d.up")
                }
                NavigationLink {
                    CamloParallaxView()
                } label: {
                    Label(L("裸眼3D视差"), systemImage: "move.3d")
                }
                NavigationLink {
                    CamloCutoutView()
                } label: {
                    Label(L("AI 抠图破框"), systemImage: "person.crop.circle")
                }
                NavigationLink {
                    CamloParticlesView()
                } label: {
                    Label(L("粒子流光"), systemImage: "sparkles")
                }
                NavigationLink {
                    CamloVideoView()
                } label: {
                    Label(L("视频海报帧导出"), systemImage: "film")
                }
                NavigationLink {
                    CamloDayNightView()
                } label: {
                    Label(L("昼夜双生"), systemImage: "moon.stars")
                }
                NavigationLink {
                    CamloPreviewView()
                } label: {
                    Label(L("试穿预览"), systemImage: "eye")
                }
                NavigationLink {
                    CamloInstalledView()
                } label: {
                    Label(L("已导入壁纸管理"), systemImage: "square.stack")
                }
                NavigationLink {
                    CamloXRayView()
                } label: {
                    Label(L("X-Ray 透视/导出"), systemImage: "doc.text.magnifyingglass")
                }
            } footer: {
                Text(L("Inspired by Kianuni/Camlo 1.3.4 (GPL-3.0). Everything here exports files only; nothing writes the Lock Screen directly."))
            }
        }
        .navigationTitle(L("Camlo Studio"))
    }
}

// MARK: - Slide-to-Morph Studio

@MainActor
struct CamloMorphView: View {
    @State private var isChoosing = false
    @State private var choosingSlot = "sleep"
    @State private var request: CamloFileRequest?
    @State private var imageVersion = UUID()
    @State private var sleepImage: CGImage?
    @State private var lockedImage: CGImage?
    @State private var unlockImage: CGImage?
    @State private var aodImage: CGImage?
    @State private var useAODFrame = false
    @State private var preset = CamloMorphPreset.curtainRise
    @State private var duration = 0.7
    @State private var tension = 50.0
    @State private var progress = 0.0
    @StateObject private var previewSession = WallpaperPreviewSession<CGImage>()
    @State private var isRendering = false
    @State private var document: CamloPNGDocument?
    @State private var isExporting = false
    @State private var status: String?

    private var frames: [CGImage] {
        var frames: [CGImage] = []
        if let aod = aodImage, useAODFrame {
            // A dedicated AOD frame stands in for Sleep at the
            // start of the scrub; the footer says so.
            frames.append(aod)
        } else if let sleep = sleepImage {
            frames.append(sleep)
        }
        if let locked = lockedImage { frames.append(locked) }
        if let unlock = unlockImage { frames.append(unlock) }
        return frames
    }

    private var plan: CamloMorphPlan {
        CamloMorphPlan(
            frameCount: frames.count, preset: preset,
            duration: duration, tension: tension,
            hasAODFrame: useAODFrame && aodImage != nil)
    }

    var body: some View {
        List {
            Section {
                Button { choose("sleep") } label: {
                    Label(L("Choose Sleep Image"), systemImage: "moon")
                }
                Button { choose("locked") } label: {
                    Label(L("Choose Locked Image"), systemImage: "lock")
                }
                .disabled(sleepImage == nil && aodImage == nil)
                Button { choose("unlock") } label: {
                    Label(L("Choose Unlock Image"), systemImage: "lock.open")
                }
                .disabled(lockedImage == nil)
                Toggle(L("AOD Frame"), isOn: $useAODFrame)
                if useAODFrame {
                    Button { choose("aod") } label: {
                        Label(L("Choose AOD Image"), systemImage: "moon.stars")
                    }
                }
            } footer: {
                Text(L("Pick two or three images to build the morph."))
            }
            .disabled(isRendering || request != nil)

            Section {
                Picker(L("Morph Preset"), selection: $preset) {
                    ForEach(CamloMorphPreset.allCases) { preset in
                        Text(preset.displayTitle).tag(preset)
                    }
                }
                Slider(value: $duration, in: 0.35...1.40, step: 0.05) {
                    Text(L("Duration"))
                }
                Text(String(format: "%.2f s", duration))
                    .foregroundStyle(.secondary)
                Slider(value: $tension, in: 0...100, step: 1) {
                    Text(L("Spring Tension"))
                }
                Text(String(format: "%.0f%%", tension))
                    .foregroundStyle(.secondary)
            }
            .disabled(frames.count < 2)

            if let preview = previewSession.image {
                Section {
                    Image(decorative: preview, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 260)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                    Slider(value: $progress, in: 0...1, step: 0.01) {
                        Text(L("Scrub the morph"))
                    }
                    Text(plan.stateNames.joined(separator: " / "))
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                if request != nil || isRendering { ProgressView() }
                Button { exportPNG() } label: {
                    Label(L("Export Morph Frame"), systemImage: "square.and.arrow.up")
                }
                .disabled(frames.count < 2 || request != nil || isRendering)
                if let status { Text(status).foregroundStyle(.secondary) }
            } footer: {
                Text(L("Exports one scrubbed frame as a static PNG. The AOD frame, when set, stands in for Sleep at the start of the scrub."))
            }
        }
        .navigationTitle(L("上滑变身工坊"))
        .fileImporter(
            isPresented: $isChoosing,
            allowedContentTypes: [.jpeg, .png, .heic]
        ) { result in
            switch result {
            case .success(let url):
                request = .init(url: url, slot: choosingSlot)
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
                switch selected.slot {
                case "sleep": sleepImage = image
                case "locked": lockedImage = image
                case "unlock": unlockImage = image
                case "aod": aodImage = image
                default: break
                }
                imageVersion = UUID()
            case .failure:
                status = L("This image could not be used. Choose another image.")
            }
        }
        .task(id: CamloMorphPreviewKey(version: imageVersion, progress: progress, plan: plan)) {
            guard !Task.isCancelled else { return }
            let frames = frames
            guard frames.count >= 2 else { previewSession.cancel(clearFrame: true); return }
            let plan = plan
            let progress = progress
            let source = WallpaperPreviewSource(primary: imageVersion, variant: useAODFrame)
            previewSession.submit(source: source) {
                CamloMorphRenderer.previewImage(frames: frames, plan: plan, progress: progress)
            }
        }
        .onDisappear { previewSession.cancel() }
        .fileExporter(
            isPresented: $isExporting, document: document, contentType: .png,
            defaultFilename: "LilaShift-Morph"
        ) { result in
            document = nil
            switch result {
            case .success: status = L("PNG saved.")
            case .failure: status = L("Could not save PNG.")
            }
        }
    }

    private func choose(_ slot: String) {
        choosingSlot = slot
        isChoosing = true
    }

    private func exportPNG() {
        let frames = frames
        let plan = plan
        let progress = progress
        guard frames.count >= 2 else { return }
        isRendering = true
        status = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try CamloMorphRenderer.exportPNG(frames: frames, plan: plan, progress: progress) }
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

// MARK: - Naked-eye 3D parallax

@MainActor
struct CamloParallaxView: View {
    @State private var isChoosing = false
    @State private var choosingForeground = false
    @State private var request: CamloFileRequest?
    @State private var imageVersion = UUID()
    @State private var background: CGImage?
    @State private var foreground: CGImage?
    @State private var depth = 60.0
    @State private var shift = 0.0
    @StateObject private var previewSession = WallpaperPreviewSession<CGImage>()
    @State private var isRendering = false
    @State private var document: CamloPNGDocument?
    @State private var isExporting = false
    @State private var status: String?

    private var settings: CamloParallaxSettings {
        CamloParallaxSettings(depthPercent: depth)
    }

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
                if foreground != nil {
                    Button(L("Remove Foreground")) {
                        foreground = nil
                        shift = 0
                        imageVersion = UUID()
                    }
                }
            } footer: {
                Text(L("Use a JPG, PNG, or HEIC background and an optional PNG with transparency. Images stay on this device."))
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
                    Slider(value: $depth, in: 25...100, step: 1) {
                        Text(L("Depth"))
                    }
                    Text(String(format: "%.0f%%", depth))
                        .foregroundStyle(.secondary)
                    Slider(value: $shift, in: -1...1, step: 0.02) {
                        Text(L("Drag to preview the parallax."))
                    }
                    if shift != 0 {
                        Button(L("Center Layers")) { shift = 0 }
                    }
                }
            }

            Section {
                if request != nil || isRendering { ProgressView() }
                Button { exportPNG() } label: {
                    Label(L("Export Parallax PNG"), systemImage: "square.and.arrow.up")
                }
                .disabled(background == nil || request != nil || isRendering)
                if let status { Text(status).foregroundStyle(.secondary) }
            } footer: {
                Text(L("Exports a static 1080 × 1920 PNG at the current depth and shift. It does not set your wallpaper."))
            }
        }
        .navigationTitle(L("裸眼3D视差"))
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
        .task(id: CamloPreviewKey(version: imageVersion, progress: shift, depth: depth)) {
            guard !Task.isCancelled else { return }
            guard let background else { previewSession.cancel(clearFrame: true); return }
            let foreground = foreground
            let shift = CamloParallaxSettings(depthPercent: depth).shift(forDrag: shift)
            previewSession.submit(source: WallpaperPreviewSource(primary: imageVersion)) {
                try? W9WallpaperStudio.render(background: background, foreground: foreground,
                                              shift: shift, exporting: false)
            }
        }
        .onDisappear { previewSession.cancel() }
        .fileExporter(
            isPresented: $isExporting, document: document, contentType: .png,
            defaultFilename: "LilaShift-Parallax"
        ) { result in
            document = nil
            switch result {
            case .success: status = L("PNG saved.")
            case .failure: status = L("Could not save PNG.")
            }
        }
    }

    private func chooseForeground(_ value: Bool) {
        choosingForeground = value
        isChoosing = true
    }

    private func exportPNG() {
        guard let background else { return }
        let foreground = foreground
        let shift = settings.shift(forDrag: shift)
        isRendering = true
        status = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try W9WallpaperStudio.png(background: background, foreground: foreground, shift: shift) }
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
