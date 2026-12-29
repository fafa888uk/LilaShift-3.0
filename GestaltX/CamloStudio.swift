// SPDX-License-Identifier: GPL-3.0-only
// Camlo creation subset (LilaShift 5.0.0 Wave 2, W9 Camlo).
//
// Reimplemented from Kianuni/Camlo 1.3.4 (GPL-3.0,
// https://github.com/Kianuni/Camlo, commit be573b398da45b3834cb11104748ce742e826c38):
// the six Slide-to-Morph curves, the 25%-100% parallax depth, the
// eight particle styles, the 12/18/24 FPS frame budget with a 150
// frame cap, the appearanceAware day/night pair, and the on-device
// Vision foreground cutout. No Camlo source file was copied
// verbatim; the mechanisms below are LilaShift's own Swift, and the
// value ranges (0.35-1.40s, 0-100% tension, 25-100% depth) follow
// Camlo's docs/FEATURES.md. See THIRD_PARTY_NOTICES.md.
//
// Red line for this wave: everything here only exports files
// (static PNG, or a day/night manifest JSON). Nothing writes
// PosterBoard or the system Lock Screen; direct PosterBoard
// writing is a separate second-stage item, not this file.
import AVFoundation
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Shared failures for the Camlo creation subset. All are
/// user-facing through the view's `message(_:)` mapping; none is
/// ever presented as a successful Lock Screen write.
enum CamloStudioFailure: Error, Equatable, Sendable {
    case noFrames
    case frameCountOutOfRange
    case renderFailed
    case visionUnavailable
    case noSubjectFound
    case posterFrameFailed
    case packageTooLarge
    case invalidPackage
}

enum CamloStudio {
    /// Transparent PNG encoding (alpha preserved, unlike the
    /// opaque W9 studio export). Used for cutout foregrounds.
    static func pngData(from image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.png.identifier as CFString, 1, nil
        ) else { throw CamloStudioFailure.renderFailed }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CamloStudioFailure.renderFailed
        }
        return data as Data
    }
}

// MARK: - Slide-to-Morph Studio

/// One of Camlo's six morph curves. Titles follow Camlo's
/// docs/FEATURES.md (Chinese name first, English in parentheses
/// in the docs); `englishTitle` is the docs' English name.
/// `title` is the Chinese source name (stable data, like
/// `PresetEntry.chineseName`); views show `displayTitle`, which
/// localizes at the display layer only.
enum CamloMorphPreset: String, CaseIterable, Identifiable, Sendable {
    case curtainRise
    case burstAwaken
    case silkCrossfade
    case flashMorph
    case holoFlip
    case aodGaze

    var id: String { rawValue }

    var title: String {
        switch self {
        case .curtainRise: return ArText.d("上滑揭幕")
        case .burstAwaken: return ArText.d("破屏觉醒")
        case .silkCrossfade: return ArText.d("丝滑叠化")
        case .flashMorph: return ArText.d("圣光瞬变")
        case .holoFlip: return ArText.d("光栅幻卡")
        case .aodGaze: return ArText.d("暗夜睁眼")
        }
    }

    var englishTitle: String {
        switch self {
        case .curtainRise: return "Curtain Rise"
        case .burstAwaken: return "Burst Awaken"
        case .silkCrossfade: return "Silk Crossfade"
        case .flashMorph: return "Flash Morph"
        case .holoFlip: return "Holo Flip"
        case .aodGaze: return "AOD Gaze"
        }
    }

    /// Localized name for display; `title`/`englishTitle` stay
    /// the stable Chinese/English source pair.
    var displayTitle: String { LilaCopy.localized(title, englishTitle) }
}

/// A morph plan: 2-3 frames (Sleep / Locked, plus Unlock),
/// one curve, a transition duration and a spring tension, and
/// whether a dedicated Always-On Display frame is supplied.
/// Camlo's ranges: duration 0.35-1.40s, tension 0-100%.
struct CamloMorphPlan: Equatable, Sendable {
    static let minimumDuration = 0.35
    static let maximumDuration = 1.40
    static let minimumTension = 0.0
    static let maximumTension = 100.0

    let frameCount: Int
    let preset: CamloMorphPreset
    let duration: Double
    let tension: Double
    let hasAODFrame: Bool

    init(
        frameCount: Int, preset: CamloMorphPreset,
        duration: Double, tension: Double, hasAODFrame: Bool
    ) {
        self.frameCount = min(3, max(2, frameCount))
        self.preset = preset
        self.duration = Self.clampedDuration(duration)
        self.tension = Self.clampedTension(tension)
        self.hasAODFrame = hasAODFrame
    }

    static func clampedDuration(_ value: Double) -> Double {
        guard value.isFinite else { return minimumDuration }
        return min(maximumDuration, max(minimumDuration, value))
    }

    static func clampedTension(_ value: Double) -> Double {
        guard value.isFinite else { return minimumTension }
        return min(maximumTension, max(minimumTension, value))
    }

    /// The LayerKit three-state names this plan covers.
    var stateNames: [String] {
        frameCount == 3 ? ["Sleep", "Locked", "Unlock"] : ["Sleep", "Locked"]
    }
}

/// Crossfade renderer for a morph plan. `progress` 0...1 scrubs
/// from the first frame to the last; the preview renders at
/// 270x480 and the export at 1080x1920. The export is a static
/// PNG of one scrubbed frame, not a live morph.
enum CamloMorphRenderer {
    static func previewImage(
        frames: [CGImage], plan: CamloMorphPlan, progress: Double
    ) -> CGImage? {
        render(frames: frames, progress: progress, width: 270, height: 480)
    }

    static func exportPNG(
        frames: [CGImage], plan: CamloMorphPlan, progress: Double
    ) throws -> Data {
        guard let image = render(frames: frames, progress: progress, width: 1_080, height: 1_920) else {
            throw CamloStudioFailure.renderFailed
        }
        return try CamloStudio.pngData(from: image)
    }

    static func render(
        frames: [CGImage], progress: Double, width: Int, height: Int
    ) -> CGImage? {
        guard !frames.isEmpty, width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { return nil }
        let clamped = progress.isFinite ? min(1, max(0, progress)) : 0
        let canvas = CGSize(width: CGFloat(width), height: CGFloat(height))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(origin: .zero, size: canvas))
        context.interpolationQuality = .high
        let scaled = clamped * Double(max(frames.count - 1, 0))
        let index = min(frames.count - 1, Int(scaled))
        let fraction = scaled - Double(index)
        context.draw(frames[index], in: coverRect(for: frames[index], canvas: canvas))
        if fraction > 0, index + 1 < frames.count {
            context.setAlpha(CGFloat(fraction))
            context.draw(frames[index + 1], in: coverRect(for: frames[index + 1], canvas: canvas))
            context.setAlpha(1)
        }
        return context.makeImage()
    }

    private static func coverRect(for image: CGImage, canvas: CGSize) -> CGRect {
        let source = CGSize(width: CGFloat(image.width), height: CGFloat(image.height))
        guard source.width > 0, source.height > 0 else {
            return CGRect(origin: .zero, size: canvas)
        }
        let scale = max(canvas.width / source.width, canvas.height / source.height)
        let width = source.width * scale
        let height = source.height * scale
        return CGRect(
            x: (canvas.width - width) / 2, y: (canvas.height - height) / 2,
            width: width, height: height)
    }
}

// MARK: - Naked-eye 3D parallax

/// Camlo's ParameterizedCA parallax: device motion on, six
/// parallax groups, depth 25%-100%. The depth only sets how far
/// the layers travel; the actual shift is rendered by
/// `W9WallpaperStudio` (background and foreground move in
/// opposite directions), so no second render pipeline exists.
struct CamloParallaxSettings: Equatable, Sendable {
    static let minimumDepth = 25.0
    static let maximumDepth = 100.0
    /// Camlo's fixed group count (`<wallpaperParallaxGroups>`).
    static let parallaxGroupCount = 6
    static let wantsDeviceMotion = true

    let depthPercent: Double

    init(depthPercent: Double) {
        self.depthPercent = Self.clampedDepth(depthPercent)
    }

    static func clampedDepth(_ value: Double) -> Double {
        guard value.isFinite else { return minimumDepth }
        return min(maximumDepth, max(minimumDepth, value))
    }

    /// The largest shift the depth allows, in the W9 studio's
    /// -1...1 shift units.
    var maxShift: Double { depthPercent / 100 }

    /// A drag in -1...1, limited to what the depth allows.
    func shift(forDrag drag: Double) -> Double {
        guard drag.isFinite else { return 0 }
        return min(maxShift, max(-maxShift, drag))
    }
}

// MARK: - Particle light

/// One of Camlo's eight Foreground.ca particle styles.
enum CamloParticleStyle: String, CaseIterable, Identifiable, Sendable {
    case starfall
    case tyndall
    case aurora
    case petals
    case snow
    case starburst
    case embers
    case fireflies

    var id: String { rawValue }

    var title: String {
        switch self {
        case .starfall: return ArText.d("星河流星")
        case .tyndall: return ArText.d("丁达尔晨光")
        case .aurora: return ArText.d("幻彩流光")
        case .petals: return ArText.d("落樱缤纷")
        case .snow: return ArText.d("冰晶飞雪")
        case .starburst: return ArText.d("十字星芒")
        case .embers: return ArText.d("流火飞星")
        case .fireflies: return ArText.d("森系流萤")
        }
    }

    var englishTitle: String {
        switch self {
        case .starfall: return "Starfall"
        case .tyndall: return "Tyndall Light"
        case .aurora: return "Aurora Flow"
        case .petals: return "Falling Petals"
        case .snow: return "Crystal Snow"
        case .starburst: return "Starburst"
        case .embers: return "Flying Embers"
        case .fireflies: return "Fireflies"
        }
    }

    /// Localized name for display; `title`/`englishTitle` stay
    /// the stable Chinese/English source pair.
    var displayTitle: String { LilaCopy.localized(title, englishTitle) }

    /// How many sprites the style draws in one still.
    var particleCount: Int {
        switch self {
        case .starfall: return 40
        case .tyndall: return 24
        case .aurora: return 48
        case .petals: return 36
        case .snow: return 60
        case .starburst: return 16
        case .embers: return 30
        case .fireflies: return 24
        }
    }

    /// The sprite colour as 0...1 RGB. White for snow and
    /// starburst; warm for embers; green-yellow for fireflies.
    var color: (red: CGFloat, green: CGFloat, blue: CGFloat) {
        switch self {
        case .starfall: return (0.75, 0.85, 1.0)
        case .tyndall: return (1.0, 0.85, 0.55)
        case .aurora: return (0.55, 0.95, 0.85)
        case .petals: return (1.0, 0.65, 0.75)
        case .snow: return (1.0, 1.0, 1.0)
        case .starburst: return (1.0, 1.0, 1.0)
        case .embers: return (1.0, 0.55, 0.2)
        case .fireflies: return (0.75, 1.0, 0.45)
        }
    }
}

/// The Lock Screen state a particle field is drawn for. Camlo
/// parks the emitter in Sleep: birthRate and animation speed go
/// to zero so the Always-On Display costs no extra standby power.
enum CamloParticleState: Sendable {
    case sleep
    case locked
    case unlock

    /// The emitter birth rate multiplier for this state.
    var birthRate: Double {
        switch self {
        case .sleep: return 0
        case .locked, .unlock: return 1
        }
    }
}

/// A deterministic particle field: the same style and seed always
/// lay out the same sprites, so a still export is reproducible
/// and tests can pin it. Positions are 0...1 fractions of the
/// canvas.
enum CamloParticleField {
    struct Particle: Equatable, Sendable {
        let x: Double
        let y: Double
        let size: Double
        let alpha: Double
    }

    static func layout(
        style: CamloParticleStyle, seed: UInt64, canvas: CGSize
    ) -> [Particle] {
        guard canvas.width > 0, canvas.height > 0 else { return [] }
        var random = SeededRandom(seed: seed)
        var particles: [Particle] = []
        particles.reserveCapacity(style.particleCount)
        for index in 0..<style.particleCount {
            var x = random.nextDouble()
            var y = random.nextDouble()
            // The aurora band hugs a sine curve across the frame;
            // the Tyndall beams cluster into three vertical shafts.
            switch style {
            case .aurora:
                let phase = Double(index) / Double(max(style.particleCount, 1))
                y = 0.5 + 0.26 * sin((x + phase) * Double.pi * 3)
            case .tyndall:
                let beam = Double(index % 3)
                x = min(1, max(0, 0.2 + beam * 0.3 + (random.nextDouble() - 0.5) * 0.12))
            default:
                break
            }
            particles.append(Particle(
                x: x, y: y,
                size: 2 + random.nextDouble() * 6,
                alpha: 0.35 + random.nextDouble() * 0.65))
        }
        return particles
    }

    /// Renders the field over a background image at export size.
    /// The result is a static still, not a live emitter.
    static func render(
        style: CamloParticleStyle, seed: UInt64,
        over background: CGImage, width: Int, height: Int
    ) -> CGImage? {
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        let canvas = CGSize(width: CGFloat(width), height: CGFloat(height))
        context.interpolationQuality = .high
        context.draw(background, in: CGRect(origin: .zero, size: canvas))
        let particles = layout(style: style, seed: seed, canvas: canvas)
        let color = style.color
        for particle in particles {
            let point = CGPoint(
                x: CGFloat(particle.x) * canvas.width,
                y: CGFloat(particle.y) * canvas.height)
            context.setFillColor(CGColor(
                red: color.red, green: color.green, blue: color.blue,
                alpha: CGFloat(particle.alpha)))
            switch style {
            case .starfall, .embers:
                // A short diagonal streak, slanted like a trail.
                context.saveGState()
                context.translateBy(x: point.x, y: point.y)
                context.rotate(by: -0.6)
                context.fill(CGRect(
                    x: -CGFloat(particle.size) * 2, y: -1,
                    width: CGFloat(particle.size) * 4, height: 2))
                context.restoreGState()
            case .starburst:
                // A four-point star: two crossed bars.
                let half = CGFloat(particle.size) * 1.6
                context.fill(CGRect(x: point.x - half, y: point.y - 1, width: half * 2, height: 2))
                context.fill(CGRect(x: point.x - 1, y: point.y - half, width: 2, height: half * 2))
            default:
                context.fillEllipse(in: CGRect(
                    x: point.x - CGFloat(particle.size) / 2,
                    y: point.y - CGFloat(particle.size) / 2,
                    width: CGFloat(particle.size), height: CGFloat(particle.size)))
            }
        }
        return context.makeImage()
    }

    /// A small deterministic generator (LCG). Not for security;
    /// only so a particle still renders identically every time.
    private struct SeededRandom {
        var state: UInt64

        init(seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 &+ 1 }

        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state >> 33
        }

        mutating func nextDouble() -> Double {
            Double(next() % 1_000_000) / 1_000_000
        }
    }
}

// MARK: - Video / Live Photo budget

/// Camlo's frame budget for a video or Live Photo Lock Screen:
/// 12/18/24 FPS, at most 150 frames, so the PosterBoard
/// extension is never Jetsam-killed into a black wallpaper.
/// LilaShift only plans the budget and exports a poster frame
/// PNG; it does not build a live video Lock Screen.
enum CamloVideoBudget {
    static let frameRates = [12, 18, 24]
    static let maximumFrames = 150

    enum LoopMode: String, CaseIterable, Identifiable, Sendable {
        case pingPong
        case standard

        var id: String { rawValue }

        /// Chinese source name; views show `displayTitle`.
        var title: String {
            switch self {
            case .pingPong: return ArText.d("无缝乒乓往返")
            case .standard: return ArText.d("标准单向循环")
            }
        }

        var englishTitle: String {
            switch self {
            case .pingPong: return "Seamless Ping-Pong"
            case .standard: return "Standard Loop"
            }
        }

        /// Localized name for display; `title`/`englishTitle`
        /// stay the stable Chinese/English source pair.
        var displayTitle: String { LilaCopy.localized(title, englishTitle) }
    }

    /// Frames needed for a clip of this length at this rate,
    /// capped at the Jetsam-safe maximum.
    static func frameCount(durationSeconds: Double, framesPerSecond: Int) -> Int {
        guard durationSeconds.isFinite, durationSeconds > 0, framesPerSecond > 0 else { return 0 }
        return min(maximumFrames, Int(ceil(durationSeconds * Double(framesPerSecond))))
    }

    static func isWithinBudget(durationSeconds: Double, framesPerSecond: Int) -> Bool {
        durationSeconds.isFinite && durationSeconds > 0
            && ceil(durationSeconds * Double(framesPerSecond)) <= Double(maximumFrames)
    }

    /// Frames in one playback loop. Ping-pong plays forward then
    /// back without repeating the end frames, so the loop has no
    /// visible jump; standard repeats the source frames as-is.
    static func playbackFrameCount(sourceFrames: Int, loop: LoopMode) -> Int {
        guard sourceFrames > 0 else { return 0 }
        switch loop {
        case .standard: return sourceFrames
        case .pingPong: return sourceFrames == 1 ? 1 : sourceFrames * 2 - 2
        }
    }

    /// Where the poster frame is taken: half a second in, or
    /// halfway through a shorter clip.
    static func posterTime(durationSeconds: Double) -> Double {
        guard durationSeconds.isFinite, durationSeconds > 0 else { return 0 }
        return min(0.5, durationSeconds / 2)
    }
}

/// The poster frame of a video file: one still at
/// `CamloVideoBudget.posterTime`, with the track transform
/// applied, exported by the caller as a PNG.
enum CamloVideoPoster {
    static func posterFrame(from url: URL, at seconds: Double) throws -> CGImage {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let asset = AVAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        do {
            return try generator.copyCGImage(
                at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil)
        } catch {
            throw CamloStudioFailure.posterFrameFailed
        }
    }
}

// MARK: - Day & night pair

/// Camlo's appearanceAware pair: one day image and one night
/// image, declared together so the Lock Screen can switch with
/// the system appearance. LilaShift renders the night variant
/// as a moonlit grade of the day image and exports both PNGs
/// plus this manifest; it never writes the system wallpaper.
enum CamloDayNight {
    struct Manifest: Codable, Equatable, Sendable {
        let appearanceAware: Bool
        let dayFileName: String
        let nightFileName: String
        let version: Int
    }

    static func manifest(dayFileName: String, nightFileName: String) -> Manifest {
        Manifest(
            appearanceAware: true, dayFileName: dayFileName,
            nightFileName: nightFileName, version: 1)
    }

    static func manifestJSON(dayFileName: String, nightFileName: String) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(manifest(dayFileName: dayFileName, nightFileName: nightFileName))
    }

    /// A moonlit grade: the day image darkened with a cool
    /// blue cast, the same pixel size as the source.
    static func nightImage(from image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.interpolationQuality = .high
        context.draw(image, in: rect)
        context.setFillColor(CGColor(gray: 0, alpha: 0.45))
        context.fill(rect)
        context.setFillColor(CGColor(red: 0.08, green: 0.12, blue: 0.30, alpha: 0.18))
        context.fill(rect)
        return context.makeImage()
    }
}

// MARK: - AI subject cutout

/// On-device foreground cutout via the Vision framework
/// (`VNGenerateForegroundInstanceMaskRequest`, Apple Neural
/// Engine). The image never leaves the device. The mask path is
/// kept separate from the request so tests can pin the
/// compositing without running Vision.
enum CamloCutoutService {
    /// Lifts every foreground subject out of the image and
    /// returns it on a transparent background, at full size.
    /// Throws `.noSubjectFound` when Vision finds no foreground
    /// subject (for example a plain sky or a blank wall).
    static func cutout(image: CGImage) throws -> CGImage {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        do {
            try handler.perform([request])
        } catch {
            throw CamloStudioFailure.visionUnavailable
        }
        guard let observation = request.results?.first as? VNInstanceMaskObservation else {
            throw CamloStudioFailure.noSubjectFound
        }
        guard !observation.allInstances.isEmpty else {
            throw CamloStudioFailure.noSubjectFound
        }
        let maskBuffer: CVPixelBuffer
        do {
            maskBuffer = try observation.generateScaledMaskForImage(
                forInstances: observation.allInstances, from: handler)
        } catch {
            throw CamloStudioFailure.visionUnavailable
        }
        let input = CIImage(cgImage: image)
        let mask = CIImage(cvPixelBuffer: maskBuffer)
        guard let composited = apply(mask: mask, to: input),
              let rendered = ciContext.createCGImage(composited, from: composited.extent) else {
            throw CamloStudioFailure.renderFailed
        }
        return rendered
    }

    /// Composites `image` over a transparent background using
    /// `mask` (white keeps the subject, black drops it).
    static func apply(mask: CIImage, to image: CIImage) -> CIImage? {
        let filter = CIFilter.blendWithMask()
        filter.inputImage = image
        filter.backgroundImage = CIImage(color: .clear).cropped(to: image.extent)
        filter.maskImage = mask
        return filter.outputImage
    }

    private static let ciContext = CIContext()
}
