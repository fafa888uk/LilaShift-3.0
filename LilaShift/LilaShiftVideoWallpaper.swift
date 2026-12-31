// SPDX-License-Identifier: GPL-3.0-only
// Video wallpaper generation (LilaShift 5.8.0).
//
// Clean-room implementation: the CollectionsPoster descriptor
// layout below is written from the on-disk conventions LilaShift
// already imports (`WallpaperPackages` in CustomizationThemes:
// a `descriptors/<uuid>/` folder carrying
// `com.apple.posterkit.provider.descriptor.identifier`, a
// `versions/1/contents/` userInfo plist and a
// `<id>.Custom-<screenClass>.wallpaper` bundle with a
// `Wallpaper.plist` LayeredAnimation asset). No Drift/Pocket (or
// any other generator's) code or template bytes were copied; the
// `.ca` documents are generated here from the frame list.
//
// The product is a `.tendies` package. Generating it writes
// nothing to PosterBoard: the caller imports it through the
// existing `CustomizationStore` chain, and even after it lands
// in the wallpaper gallery the user still picks it in the
// system wallpaper settings. This file never claims the Lock
// Screen was set.
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import ZIPFoundation

/// Failures of video wallpaper generation. Every case is
/// user-facing; an over-budget clip is refused explicitly
/// instead of being silently truncated to the frame cap.
enum CamloVideoWallpaperFailure: LocalizedError, Equatable {
    case unsupportedFrameRate(Int)
    case overBudget(frames: Int, maximum: Int, framesPerSecond: Int, durationSeconds: Double)
    case noVideoTrack
    case invalidDuration
    case frameExtractionFailed(index: Int)
    case renderFailed
    case packageFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFrameRate(let rate):
            return LilaCopy.localized(
                "帧率只支持 12 / 18 / 24 FPS，当前是 \(rate) FPS，未生成。",
                "Only 12 / 18 / 24 FPS are supported; \(rate) FPS was refused, nothing was generated.")
        case .overBudget(let frames, let maximum, let rate, let duration):
            return LilaCopy.localized(
                String(format: "超出帧预算：%.1f 秒 × %d FPS 需要 %d 帧，上限 %d 帧，未生成。请降低帧率或缩短视频。",
                       duration, rate, frames, maximum),
                String(format: "Over the frame budget: %.1fs at %d FPS needs %d frames, the cap is %d. Nothing was generated; lower the frame rate or shorten the clip.",
                       duration, rate, frames, maximum))
        case .noVideoTrack:
            return LilaCopy.localized(
                "这个文件里没有可用的视频轨道，未生成。",
                "This file has no usable video track. Nothing was generated.")
        case .invalidDuration:
            return LilaCopy.localized(
                "读不到这个视频的真实时长，未生成。",
                "The real duration of this video could not be read. Nothing was generated.")
        case .frameExtractionFailed(let index):
            return LilaCopy.localized(
                "第 \(index + 1) 帧抽取失败，未生成壁纸包。",
                "Frame \(index + 1) could not be extracted; no wallpaper package was generated.")
        case .renderFailed:
            return LilaCopy.localized(
                "帧画面渲染或 JPEG 编码失败，未生成壁纸包。",
                "A frame could not be rendered or JPEG-encoded; no wallpaper package was generated.")
        case .packageFailed(let detail):
            return LilaCopy.localized(
                "壁纸包打包失败，未生成：\(detail)",
                "Packaging the wallpaper failed; nothing was generated: \(detail)")
        }
    }
}

/// Real metadata read from the picked video file: duration,
/// stored size, and the display size after the track's
/// `preferredTransform` (a rotated phone recording reports its
/// portrait display size, not the stored landscape size).
struct CamloVideoInfo: Equatable, Sendable {
    let durationSeconds: Double
    let naturalSize: CGSize
    let displaySize: CGSize
}

/// The screen a package is generated for. `screenClass` is the
/// logical class string used in the wallpaper bundle name,
/// e.g. `390w-844h@3x~iphone`. iPad classes (`~ipad`) are
/// generated the same way but are unverified on a real iPad.
struct CamloVideoWallpaperScreen: Equatable, Sendable {
    /// Logical point size, portrait-normalised (width <= height).
    let logicalSize: CGSize
    let scale: CGFloat
    let isPad: Bool

    init(logicalSize: CGSize, scale: CGFloat, isPad: Bool) {
        let width = min(abs(logicalSize.width), abs(logicalSize.height))
        let height = max(abs(logicalSize.width), abs(logicalSize.height))
        self.logicalSize = CGSize(width: width, height: height)
        self.scale = scale > 0 ? scale : 1
        self.isPad = isPad
    }

    var pixelSize: CGSize {
        CGSize(width: (logicalSize.width * scale).rounded(),
               height: (logicalSize.height * scale).rounded())
    }

    var screenClass: String {
        Self.screenClass(logicalSize: logicalSize, scale: scale, isPad: isPad)
    }

    static func screenClass(logicalSize: CGSize, scale: CGFloat, isPad: Bool) -> String {
        let width = Int(min(abs(logicalSize.width), abs(logicalSize.height)).rounded())
        let height = Int(max(abs(logicalSize.width), abs(logicalSize.height)).rounded())
        let scaleText = scale == scale.rounded()
            ? String(Int(scale))
            : String(format: "%g", Double(scale))
        return "\(width)w-\(height)h@\(scaleText)x~\(isPad ? "ipad" : "iphone")"
    }
}

/// One generated `.tendies` package on disk (temporary
/// directory; the caller imports or exports it, then may delete
/// the containing folder).
struct CamloVideoWallpaperPackage: Sendable {
    let fileURL: URL
    let descriptorID: Int
    let frameCount: Int
    let screenClass: String
    let byteCount: Int
}

enum CamloVideoWallpaper {
    /// JPEG quality for extracted frames.
    static let jpegQuality = 0.7

    // MARK: - Inspection

    /// Reads the real duration and sizes from the file. Throws
    /// `.noVideoTrack` / `.invalidDuration` instead of guessing.
    static func inspect(url: URL) async throws -> CamloVideoInfo {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        guard seconds.isFinite, seconds > 0 else {
            throw CamloVideoWallpaperFailure.invalidDuration
        }
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first else {
            throw CamloVideoWallpaperFailure.noVideoTrack
        }
        let (naturalSize, transform) = try await track.load(.naturalSize, .preferredTransform)
        guard naturalSize.width > 0, naturalSize.height > 0 else {
            throw CamloVideoWallpaperFailure.noVideoTrack
        }
        let applied = naturalSize.applying(transform)
        let displaySize = CGSize(width: abs(applied.width), height: abs(applied.height))
        return CamloVideoInfo(
            durationSeconds: seconds, naturalSize: naturalSize, displaySize: displaySize)
    }

    // MARK: - Frame plan

    /// Evenly spaced extraction times for a clip, honouring the
    /// `CamloVideoBudget` rates (12/18/24 FPS) and 150-frame
    /// cap. Over-budget clips are refused with the real numbers
    /// — frames are never silently dropped to fit.
    static func frameTimes(durationSeconds: Double, framesPerSecond: Int) throws -> [Double] {
        guard CamloVideoBudget.frameRates.contains(framesPerSecond) else {
            throw CamloVideoWallpaperFailure.unsupportedFrameRate(framesPerSecond)
        }
        guard durationSeconds.isFinite, durationSeconds > 0 else {
            throw CamloVideoWallpaperFailure.invalidDuration
        }
        let needed = Int(ceil(durationSeconds * Double(framesPerSecond)))
        guard needed <= CamloVideoBudget.maximumFrames else {
            throw CamloVideoWallpaperFailure.overBudget(
                frames: needed, maximum: CamloVideoBudget.maximumFrames,
                framesPerSecond: framesPerSecond, durationSeconds: durationSeconds)
        }
        let count = max(1, needed)
        // Sample at i/count of the clip so the last frame is
        // inside the stream, never exactly at the end.
        return (0..<count).map { durationSeconds * Double($0) / Double(count) }
    }

    // MARK: - Generation

    /// Extracts the frames, builds the CollectionsPoster
    /// descriptor and zips it as `.tendies`. The finished
    /// package is re-opened and run through the existing
    /// `WallpaperPackages.descriptors` classification before it
    /// is handed back, so a package the import chain would
    /// reject (or misclassify as Mercury/Video) fails here
    /// instead of at import time.
    static func generate(
        videoURL: URL,
        framesPerSecond: Int,
        loop: CamloVideoBudget.LoopMode,
        screen: CamloVideoWallpaperScreen,
        name: String = "LilaShift Video"
    ) async throws -> CamloVideoWallpaperPackage {
        let info = try await inspect(url: videoURL)
        let times = try frameTimes(
            durationSeconds: info.durationSeconds, framesPerSecond: framesPerSecond)
        let frames = try extractFramesJPEG(
            videoURL: videoURL, info: info, times: times,
            framesPerSecond: framesPerSecond, screen: screen)
        let descriptorID = Int.random(in: 100_000...Int(Int32.max))
        let entries = try buildEntries(
            framesJPEG: frames, framesPerSecond: framesPerSecond, loop: loop,
            screen: screen, descriptorID: descriptorID,
            descriptorUUID: UUID(), name: name, date: Date())
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GX-VideoWallpaper-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("LilaShift-VideoWallpaper.tendies")
        do {
            try writeTendies(entries: entries, to: fileURL)
            try verifyClassification(of: fileURL)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        let byteCount = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return CamloVideoWallpaperPackage(
            fileURL: fileURL, descriptorID: descriptorID,
            frameCount: frames.count, screenClass: screen.screenClass,
            byteCount: byteCount)
    }

    /// Extracts one JPEG per planned time. Frames are
    /// cover-cropped to the screen aspect and never larger than
    /// the screen's pixel size (a smaller source is kept at its
    /// own cropped size, never upscaled).
    private static func extractFramesJPEG(
        videoURL: URL, info: CamloVideoInfo, times: [Double],
        framesPerSecond: Int, screen: CamloVideoWallpaperScreen
    ) throws -> [Data] {
        let scoped = videoURL.startAccessingSecurityScopedResource()
        defer { if scoped { videoURL.stopAccessingSecurityScopedResource() } }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: videoURL))
        generator.appliesPreferredTrackTransform = true
        // Extract just large enough that the cover crop can fill
        // the screen pixels; never upscale the source.
        let display = info.displaySize
        let pixels = screen.pixelSize
        let coverScale = max(pixels.width / display.width, pixels.height / display.height)
        let extractScale = min(1, coverScale)
        generator.maximumSize = CGSize(
            width: max(1, (display.width * extractScale).rounded()),
            height: max(1, (display.height * extractScale).rounded()))
        let tolerance = CMTime(seconds: 0.5 / Double(framesPerSecond), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        var frames: [Data] = []
        frames.reserveCapacity(times.count)
        for (index, time) in times.enumerated() {
            try Task.checkCancellation()
            let image: CGImage
            do {
                image = try generator.copyCGImage(
                    at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil)
            } catch {
                throw CamloVideoWallpaperFailure.frameExtractionFailed(index: index)
            }
            guard let rendered = coverRender(image, screen: screen),
                  let jpeg = jpegData(rendered) else {
                throw CamloVideoWallpaperFailure.renderFailed
            }
            frames.append(jpeg)
        }
        guard !frames.isEmpty else { throw CamloVideoWallpaperFailure.renderFailed }
        return frames
    }

    /// Cover-crops `image` to the screen aspect at no more than
    /// the screen's pixel size.
    static func coverRender(_ image: CGImage, screen: CamloVideoWallpaperScreen) -> CGImage? {
        let source = CGSize(width: CGFloat(image.width), height: CGFloat(image.height))
        guard source.width > 0, source.height > 0 else { return nil }
        let pixels = screen.pixelSize
        // The crop of the source that matches the screen aspect.
        let aspect = pixels.width / pixels.height
        var crop = source
        if source.width / source.height > aspect {
            crop.width = source.height * aspect
        } else {
            crop.height = source.width / aspect
        }
        let scale = min(1, pixels.width / crop.width, pixels.height / crop.height)
        let target = CGSize(
            width: max(1, (crop.width * scale).rounded()),
            height: max(1, (crop.height * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: Int(target.width), height: Int(target.height),
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(origin: .zero, size: target))
        context.interpolationQuality = .high
        let drawScale = max(target.width / source.width, target.height / source.height)
        let drawSize = CGSize(width: source.width * drawScale, height: source.height * drawScale)
        context.draw(image, in: CGRect(
            x: (target.width - drawSize.width) / 2,
            y: (target.height - drawSize.height) / 2,
            width: drawSize.width, height: drawSize.height))
        return context.makeImage()
    }

    static func jpegData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: jpegQuality
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    // MARK: - Descriptor entries

    /// Every file of the `.tendies` package as (path, bytes),
    /// in write order. Pure apart from the injected identifier,
    /// UUID and date, so tests can pin the layout.
    static func buildEntries(
        framesJPEG: [Data],
        framesPerSecond: Int,
        loop: CamloVideoBudget.LoopMode,
        screen: CamloVideoWallpaperScreen,
        descriptorID: Int,
        descriptorUUID: UUID,
        name: String,
        date: Date
    ) throws -> [(path: String, data: Data)] {
        guard !framesJPEG.isEmpty else { throw CamloVideoWallpaperFailure.renderFailed }
        let screenClass = screen.screenClass
        let descriptor = "descriptors/\(descriptorUUID.uuidString)"
        let contents = "\(descriptor)/versions/1/contents"
        let bundleName = "\(descriptorID).Custom-\(screenClass).wallpaper"
        let bundle = "\(contents)/\(bundleName)"
        let duration = Double(framesJPEG.count) / Double(max(1, framesPerSecond))

        var entries: [(path: String, data: Data)] = []
        entries.append((
            "\(descriptor)/com.apple.posterkit.provider.descriptor.identifier",
            Data(String(descriptorID).utf8)))
        entries.append((
            "\(descriptor)/com.apple.posterkit.role.identifier",
            Data("PRPosterRoleLockScreen".utf8)))
        entries.append(("\(descriptor)/providerInfo.plist", try providerInfoData(date: date)))
        entries.append((
            "\(contents)/com.apple.posterkit.provider.contents.userInfo",
            try binaryPlist([
                "posterEnvironmentOverrides": Data("{}".utf8),
                "wallpaperRepresentingFileName": bundleName,
                "wallpaperRepresentingIdentifier": String(descriptorID),
            ])))
        entries.append((
            "\(bundle)/Wallpaper.plist",
            try binaryPlist([
                "appearanceAware": false,
                "family": "Custom",
                "name": name,
                "identifier": descriptorID,
                "logicalScreenClass": screenClass,
                "version": 1,
                "assets": [
                    "lockAndHome": [
                        "default": [
                            "type": "LayeredAnimation",
                            "identifier": descriptorID,
                            "name": name,
                            "backgroundAnimationFileName": "Background.ca",
                            "floatingAnimationFileName": "Floating.ca",
                            "floatingAnimationFileNameKey": "Floating.ca",
                        ],
                    ],
                ],
            ])))

        let background = "\(bundle)/Background.ca"
        entries.append((
            "\(background)/main.caml",
            Data(backgroundCAML(
                frameCount: framesJPEG.count, duration: duration,
                loop: loop, logicalSize: screen.logicalSize).utf8)))
        entries.append((
            "\(background)/index.xml",
            Data(indexXML(
                logicalSize: screen.logicalSize, assetManifest: "assetManifest.caml").utf8)))
        entries.append((
            "\(background)/assetManifest.caml",
            Data(assetManifestCAML(frameCount: framesJPEG.count).utf8)))
        for (index, frame) in framesJPEG.enumerated() {
            entries.append(("\(background)/assets/\(index).jpg", frame))
        }

        let floating = "\(bundle)/Floating.ca"
        entries.append((
            "\(floating)/main.caml",
            Data(floatingCAML(logicalSize: screen.logicalSize).utf8)))
        entries.append((
            "\(floating)/index.xml",
            Data(indexXML(logicalSize: screen.logicalSize, assetManifest: nil).utf8)))
        return entries
    }

    /// `providerInfo.plist`: an `NSKeyedArchiver` archive of a
    /// mutable dictionary carrying the configuration last-use
    /// date, the shape PosterBoard writes for a descriptor.
    static func providerInfoData(date: Date) throws -> Data {
        let info = NSMutableDictionary()
        info["kConfigurationLastUseDateKey"] = NSDate(timeIntervalSinceReferenceDate:
            date.timeIntervalSinceReferenceDate)
        do {
            return try NSKeyedArchiver.archivedData(
                withRootObject: info, requiringSecureCoding: false)
        } catch {
            throw CamloVideoWallpaperFailure.packageFailed(error.localizedDescription)
        }
    }

    private static func binaryPlist(_ object: [String: Any]) throws -> Data {
        do {
            return try PropertyListSerialization.data(
                fromPropertyList: object, format: .binary, options: 0)
        } catch {
            throw CamloVideoWallpaperFailure.packageFailed(error.localizedDescription)
        }
    }

    // MARK: - Core Animation documents

    private static func number(_ value: CGFloat) -> String {
        value == value.rounded()
            ? String(Int(value))
            : String(format: "%g", Double(value))
    }

    private static func geometry(_ size: CGSize) -> String {
        "bounds=\"0 0 \(number(size.width)) \(number(size.height))\" "
            + "position=\"\(number(size.width / 2)) \(number(size.height / 2))\" "
            + "anchorPoint=\"0.5 0.5\""
    }

    /// Background animation document: Root -> _FLOATING ->
    /// Chip -> frame layer. The frame layer animates `contents`
    /// through the extracted JPEGs with a linear keyframe
    /// animation repeating forever; ping-pong adds
    /// `autoreverses` so the loop plays forward then back with
    /// no jump. Locked / Unlock / Sleep are empty states with
    /// transitions between them, so the animation itself is
    /// state-independent. Geometry is the screen's logical
    /// point size and the frame layer cover-fills it.
    static func backgroundCAML(
        frameCount: Int, duration: Double,
        loop: CamloVideoBudget.LoopMode, logicalSize: CGSize
    ) -> String {
        let geo = geometry(logicalSize)
        let autoreverses = loop == .pingPong ? "1" : "0"
        var values = ""
        for index in 0..<frameCount {
            values += "            <CGImage src=\"assets/\(index).jpg\"/>\n"
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <caml xmlns="http://www.apple.com/CoreAnimation/1.0">
          <CALayer id="Root" name="Root" \(geo)>
            <sublayers>
              <CALayer id="_FLOATING" name="_FLOATING" \(geo)>
                <sublayers>
                  <CALayer id="Chip" name="Chip" \(geo)>
                    <sublayers>
                      <CALayer id="Frame" name="Frame" \(geo) contentsGravity="resizeAspectFill">
                        <contents>
                          <CGImage src="assets/0.jpg"/>
                        </contents>
                        <animations>
                          <CAKeyframeAnimation id="videoFrames" keyPath="contents" duration="\(String(format: "%g", duration))" repeatCount="inf" autoreverses="\(autoreverses)" calculationMode="linear" removedOnCompletion="0">
                            <values>
        \(values)                    </values>
                          </CAKeyframeAnimation>
                        </animations>
                      </CALayer>
                    </sublayers>
                  </CALayer>
                </sublayers>
              </CALayer>
            </sublayers>
            <states>
              <LKState name="Locked"/>
              <LKState name="Unlock"/>
              <LKState name="Sleep"/>
            </states>
            <stateTransitions>
              <LKStateTransition fromState="Sleep" toState="Locked"/>
              <LKStateTransition fromState="Locked" toState="Sleep"/>
              <LKStateTransition fromState="Locked" toState="Unlock"/>
              <LKStateTransition fromState="Unlock" toState="Locked"/>
            </stateTransitions>
          </CALayer>
        </caml>
        """
    }

    /// Floating animation document: one empty layer at screen
    /// geometry (the video lives entirely in Background).
    static func floatingCAML(logicalSize: CGSize) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <caml xmlns="http://www.apple.com/CoreAnimation/1.0">
          <CALayer id="Root" name="Root" \(geometry(logicalSize))>
            <sublayers>
              <CALayer id="_FLOATING" name="_FLOATING" \(geometry(logicalSize))/>
            </sublayers>
            <states>
              <LKState name="Locked"/>
              <LKState name="Unlock"/>
              <LKState name="Sleep"/>
            </states>
            <stateTransitions>
              <LKStateTransition fromState="Sleep" toState="Locked"/>
              <LKStateTransition fromState="Locked" toState="Sleep"/>
              <LKStateTransition fromState="Locked" toState="Unlock"/>
              <LKStateTransition fromState="Unlock" toState="Locked"/>
            </stateTransitions>
          </CALayer>
        </caml>
        """
    }

    /// `.ca` package index: root document, optional asset
    /// manifest, and the document size in logical points.
    static func indexXML(logicalSize: CGSize, assetManifest: String?) -> String {
        var manifestLine = ""
        if let assetManifest {
            manifestLine = """
                <key>assetManifest</key>
                <string>\(assetManifest)</string>

            """
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        \(manifestLine)    <key>documentHeight</key>
            <real>\(number(logicalSize.height))</real>
            <key>documentWidth</key>
            <real>\(number(logicalSize.width))</real>
            <key>rootDocument</key>
            <string>main.caml</string>
        </dict>
        </plist>
        """
    }

    /// Asset manifest listing every extracted frame.
    static func assetManifestCAML(frameCount: Int) -> String {
        var assets = ""
        for index in 0..<frameCount {
            assets += "    <asset id=\"\(index).jpg\" src=\"assets/\(index).jpg\"/>\n"
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <caml xmlns="http://www.apple.com/CoreAnimation/1.0">
          <assetManifest>
        \(assets)  </assetManifest>
        </caml>
        """
    }

    // MARK: - Packaging

    /// Zips the entries as a `.tendies` package with
    /// ZIPFoundation, the same writer shape `AppArchiveEngine`
    /// uses (provider closure per entry).
    static func writeTendies(entries: [(path: String, data: Data)], to fileURL: URL) throws {
        do {
            let archive = try Archive(url: fileURL, accessMode: .create)
            for entry in entries {
                let data = entry.data
                try archive.addEntry(
                    with: entry.path, type: .file,
                    uncompressedSize: Int64(data.count),
                    compressionMethod: .deflate
                ) { position, size in
                    let start = Int(position)
                    let end = min(start + size, data.count)
                    guard start < end else { return Data() }
                    return data.subdata(in: start..<end)
                }
            }
        } catch let failure as CamloVideoWallpaperFailure {
            throw failure
        } catch {
            throw CamloVideoWallpaperFailure.packageFailed(error.localizedDescription)
        }
    }

    /// Re-opens the package through the import chain's own
    /// extraction and classification: exactly one descriptor,
    /// classified CollectionsPoster.
    private static func verifyClassification(of fileURL: URL) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("GX-Verify-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            try CustomizationArchive.extract(fileURL, into: root)
            let descriptors = try WallpaperPackages.descriptors(in: root)
            guard descriptors.count == 1, descriptors[0].1 == .collections else {
                throw CamloVideoWallpaperFailure.packageFailed(
                    LilaCopy.localized(
                        "生成包未被识别为 CollectionsPoster 描述符（识别到 \(descriptors.count) 个）。",
                        "The generated package was not classified as one CollectionsPoster descriptor (found \(descriptors.count))."))
            }
        } catch let failure as CamloVideoWallpaperFailure {
            throw failure
        } catch {
            throw CamloVideoWallpaperFailure.packageFailed(error.localizedDescription)
        }
    }
}
