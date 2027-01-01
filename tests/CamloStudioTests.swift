// SPDX-License-Identifier: GPL-3.0-only
// Tests for the Camlo creation subset (LilaShift 5.0.0 Wave 2,
// W9 Camlo): morph plan clamping and rendering, parallax
// depth, deterministic particle fields, the video frame
// budget, the day/night pair, the cutout compositing, the
// `.tendies` X-Ray (with a stored-ZIP fixture in the style of
// `IPAAuditTests`), and the nine catalog registrations.
//
// The on-device Vision request itself is not run here: it
// needs a real photo and the Neural Engine. What is pinned is
// the compositing it feeds into (`apply(mask:to:)`), so a
// mask mistake cannot silently ship.
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import GestaltX

final class CamloStudioTests: XCTestCase {
    private func solidImage(red: CGFloat, green: CGFloat, blue: CGFloat, size: Int = 12) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        return try XCTUnwrap(context.makeImage())
    }

    /// The centre pixel of an image, downsampled to 1x1.
    private func centerPixel(of image: CGImage) -> (red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8)? {
        guard let context = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let data = context.data else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = data.bindMemory(to: UInt8.self, capacity: 4)
        return (bytes[0], bytes[1], bytes[2], bytes[3])
    }

    // MARK: - Morph plan

    func testMorphPlanClampsDurationTensionAndFrameCount() {
        let plan = CamloMorphPlan(
            frameCount: 5, preset: .silkCrossfade,
            duration: 2.0, tension: 150, hasAODFrame: false)
        XCTAssertEqual(plan.frameCount, 3)
        XCTAssertEqual(plan.duration, 1.40, accuracy: 1e-9)
        XCTAssertEqual(plan.tension, 100, accuracy: 1e-9)
        XCTAssertEqual(plan.stateNames, ["Sleep", "Locked", "Unlock"])
        let short = CamloMorphPlan(
            frameCount: 1, preset: .curtainRise,
            duration: 0.1, tension: -5, hasAODFrame: true)
        XCTAssertEqual(short.frameCount, 2)
        XCTAssertEqual(short.duration, 0.35, accuracy: 1e-9)
        XCTAssertEqual(short.tension, 0, accuracy: 1e-9)
        XCTAssertEqual(short.stateNames, ["Sleep", "Locked"])
        XCTAssertTrue(short.hasAODFrame)
    }

    func testMorphPresetTitlesCoverAllSixCurves() {
        XCTAssertEqual(CamloMorphPreset.allCases.count, 6)
        XCTAssertEqual(
            Set(CamloMorphPreset.allCases.map(\.title)),
            ["上滑揭幕", "破屏觉醒", "丝滑叠化", "圣光瞬变", "光栅幻卡", "暗夜睁眼"])
        XCTAssertEqual(
            Set(CamloMorphPreset.allCases.map(\.englishTitle)),
            ["Curtain Rise", "Burst Awaken", "Silk Crossfade", "Flash Morph", "Holo Flip", "AOD Gaze"])
    }

    func testMorphRendererCoversTheCanvasAtEveryProgress() throws {
        let red = try solidImage(red: 1, green: 0, blue: 0)
        let blue = try solidImage(red: 0, green: 0, blue: 1)
        let plan = CamloMorphPlan(
            frameCount: 2, preset: .silkCrossfade,
            duration: 0.7, tension: 50, hasAODFrame: false)
        for progress in [0.0, 0.5, 1.0] {
            let image = try XCTUnwrap(CamloMorphRenderer.previewImage(
                frames: [red, blue], plan: plan, progress: progress))
            XCTAssertEqual(image.width, 270)
            XCTAssertEqual(image.height, 480)
        }
        let start = try XCTUnwrap(centerPixel(of: try XCTUnwrap(CamloMorphRenderer.render(
            frames: [red, blue], progress: 0, width: 12, height: 12))))
        XCTAssertGreaterThan(start.red, 200)
        XCTAssertLessThan(start.blue, 50)
        let end = try XCTUnwrap(centerPixel(of: try XCTUnwrap(CamloMorphRenderer.render(
            frames: [red, blue], progress: 1, width: 12, height: 12))))
        XCTAssertGreaterThan(end.blue, 200)
        XCTAssertLessThan(end.red, 50)
    }

    func testMorphExportIsAPNGAt1080x1920() throws {
        let red = try solidImage(red: 1, green: 0, blue: 0)
        let blue = try solidImage(red: 0, green: 0, blue: 1)
        let plan = CamloMorphPlan(
            frameCount: 2, preset: .curtainRise,
            duration: 0.7, tension: 50, hasAODFrame: false)
        let data = try CamloMorphRenderer.exportPNG(frames: [red, blue], plan: plan, progress: 0.5)
        XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 1_080)
        XCTAssertEqual(image.height, 1_920)
    }

    func testMorphRendererWithNoFramesReturnsNil() {
        let plan = CamloMorphPlan(
            frameCount: 2, preset: .curtainRise,
            duration: 0.7, tension: 50, hasAODFrame: false)
        XCTAssertNil(CamloMorphRenderer.previewImage(frames: [], plan: plan, progress: 0))
    }

    // MARK: - Parallax

    func testParallaxDepthClampsAndLimitsShift() {
        XCTAssertEqual(CamloParallaxSettings.parallaxGroupCount, 6)
        XCTAssertTrue(CamloParallaxSettings.wantsDeviceMotion)
        XCTAssertEqual(CamloParallaxSettings(depthPercent: 10).depthPercent, 25, accuracy: 1e-9)
        XCTAssertEqual(CamloParallaxSettings(depthPercent: 150).depthPercent, 100, accuracy: 1e-9)
        let shallow = CamloParallaxSettings(depthPercent: 25)
        XCTAssertEqual(shallow.maxShift, 0.25, accuracy: 1e-9)
        XCTAssertEqual(shallow.shift(forDrag: 1), 0.25, accuracy: 1e-9)
        XCTAssertEqual(shallow.shift(forDrag: -1), -0.25, accuracy: 1e-9)
        XCTAssertEqual(shallow.shift(forDrag: 0.1), 0.1, accuracy: 1e-9)
        XCTAssertEqual(CamloParallaxSettings(depthPercent: 100).shift(forDrag: 1), 1, accuracy: 1e-9)
    }

    // MARK: - Particles

    func testParticleFieldCountsMatchEachStyle() {
        let canvas = CGSize(width: 270, height: 480)
        for style in CamloParticleStyle.allCases {
            XCTAssertEqual(
                CamloParticleField.layout(style: style, seed: 7, canvas: canvas).count,
                style.particleCount, "Style \(style) must lay out its own count")
        }
        XCTAssertEqual(CamloParticleStyle.allCases.count, 8)
    }

    func testParticleFieldIsDeterministicForASeed() {
        let canvas = CGSize(width: 270, height: 480)
        let first = CamloParticleField.layout(style: .snow, seed: 7, canvas: canvas)
        let second = CamloParticleField.layout(style: .snow, seed: 7, canvas: canvas)
        XCTAssertEqual(first, second)
        let other = CamloParticleField.layout(style: .snow, seed: 8, canvas: canvas)
        XCTAssertNotEqual(first, other)
        for particle in first {
            XCTAssertTrue((0...1).contains(particle.x))
            XCTAssertTrue((0...1).contains(particle.y))
            XCTAssertGreaterThan(particle.size, 0)
            XCTAssertTrue((0...1).contains(particle.alpha))
        }
    }

    func testParticleBirthRateIsZeroInSleep() {
        XCTAssertEqual(CamloParticleState.sleep.birthRate, 0, accuracy: 1e-9)
        XCTAssertEqual(CamloParticleState.locked.birthRate, 1, accuracy: 1e-9)
        XCTAssertEqual(CamloParticleState.unlock.birthRate, 1, accuracy: 1e-9)
    }

    func testParticleRenderProducesAnImage() throws {
        let background = try solidImage(red: 0, green: 0, blue: 0.2)
        let image = try XCTUnwrap(CamloParticleField.render(
            style: .fireflies, seed: 7, over: background, width: 270, height: 480))
        XCTAssertEqual(image.width, 270)
        XCTAssertEqual(image.height, 480)
    }

    // MARK: - Video budget

    func testVideoFrameBudgetCapsAt150() {
        XCTAssertEqual(CamloVideoBudget.frameCount(durationSeconds: 3, framesPerSecond: 24), 72)
        XCTAssertEqual(CamloVideoBudget.frameCount(durationSeconds: 10, framesPerSecond: 24), 150)
        XCTAssertEqual(CamloVideoBudget.frameCount(durationSeconds: 0, framesPerSecond: 24), 0)
        XCTAssertTrue(CamloVideoBudget.isWithinBudget(durationSeconds: 6.25, framesPerSecond: 24))
        XCTAssertFalse(CamloVideoBudget.isWithinBudget(durationSeconds: 6.3, framesPerSecond: 24))
        XCTAssertEqual(CamloVideoBudget.frameRates, [12, 18, 24])
        XCTAssertEqual(CamloVideoBudget.maximumFrames, 150)
    }

    func testVideoPlaybackFrameCountForBothLoops() {
        XCTAssertEqual(
            CamloVideoBudget.playbackFrameCount(sourceFrames: 10, loop: .standard), 10)
        XCTAssertEqual(
            CamloVideoBudget.playbackFrameCount(sourceFrames: 10, loop: .pingPong), 18)
        XCTAssertEqual(
            CamloVideoBudget.playbackFrameCount(sourceFrames: 1, loop: .pingPong), 1)
        XCTAssertEqual(
            CamloVideoBudget.playbackFrameCount(sourceFrames: 0, loop: .standard), 0)
    }

    func testVideoPosterTimeIsHalfASecondOrHalfTheClip() {
        XCTAssertEqual(CamloVideoBudget.posterTime(durationSeconds: 3), 0.5, accuracy: 1e-9)
        XCTAssertEqual(CamloVideoBudget.posterTime(durationSeconds: 0.6), 0.3, accuracy: 1e-9)
        XCTAssertEqual(CamloVideoBudget.posterTime(durationSeconds: 0), 0, accuracy: 1e-9)
    }

    // MARK: - Day & night pair

    func testDayNightManifestDeclaresAppearanceAware() throws {
        let manifest = CamloDayNight.manifest(
            dayFileName: "LilaShift-Day.png", nightFileName: "LilaShift-Night.png")
        XCTAssertTrue(manifest.appearanceAware)
        XCTAssertEqual(manifest.version, 1)
        let data = try CamloDayNight.manifestJSON(
            dayFileName: "LilaShift-Day.png", nightFileName: "LilaShift-Night.png")
        let decoded = try JSONDecoder().decode(CamloDayNight.Manifest.self, from: data)
        XCTAssertEqual(decoded, manifest)
    }

    func testNightImageIsDarkerThanTheDayImage() throws {
        let day = try solidImage(red: 1, green: 0.5, blue: 0)
        let night = try XCTUnwrap(CamloDayNight.nightImage(from: day))
        XCTAssertEqual(night.width, day.width)
        XCTAssertEqual(night.height, day.height)
        let dayPixel = try XCTUnwrap(centerPixel(of: day))
        let nightPixel = try XCTUnwrap(centerPixel(of: night))
        XCTAssertLessThan(nightPixel.red, dayPixel.red)
        XCTAssertLessThan(nightPixel.green, dayPixel.green)
    }

    // MARK: - Cutout compositing

    func testCutoutApplyKeepsSubjectAndDropsBackground() throws {
        let input = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
        let whiteMask = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
        let blackMask = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
        let kept = try XCTUnwrap(CamloCutoutService.apply(mask: whiteMask, to: input))
        XCTAssertEqual(kept.extent, input.extent)
        let keptImage = try XCTUnwrap(CIContext().createCGImage(kept, from: kept.extent))
        let keptPixel = try XCTUnwrap(centerPixel(of: keptImage))
        XCTAssertGreaterThan(keptPixel.red, 200)
        XCTAssertGreaterThan(keptPixel.alpha, 200)
        let dropped = try XCTUnwrap(CamloCutoutService.apply(mask: blackMask, to: input))
        let droppedImage = try XCTUnwrap(CIContext().createCGImage(dropped, from: dropped.extent))
        let droppedPixel = try XCTUnwrap(centerPixel(of: droppedImage))
        XCTAssertEqual(droppedPixel.alpha, 0)
    }

    func testTransparentPNGDataDecodesWithAlpha() throws {
        let image = try solidImage(red: 1, green: 0, blue: 0)
        let data = try CamloStudio.pngData(from: image)
        XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let identifier = try XCTUnwrap(CGImageSourceGetType(source))
        XCTAssertEqual(identifier as String, UTType.png.identifier)
    }

    // MARK: - `.tendies` X-Ray

    func testUnsafePathRule() {
        for path in ["/absolute", "../escape", "a/../b", "a\\b", "", "a/\0b"] {
            XCTAssertTrue(CamloTendiesInspector.isUnsafePath(path), "\(path) must be unsafe")
        }
        for path in ["Wallpaper.plist", "wallpaper.ca", "a/b/c.png", "a.b/c"] {
            XCTAssertFalse(CamloTendiesInspector.isUnsafePath(path), "\(path) must be safe")
        }
    }

    func testManifestParsingReadsAppearanceAware() throws {
        let dict: [String: Any] = ["appearanceAware": true, "canvasWidth": 1_080]
        let data = try PropertyListSerialization.data(
            fromPropertyList: dict, format: .xml, options: 0)
        let parsed = CamloTendiesInspector.manifest(from: data)
        XCTAssertEqual(parsed.keys, ["appearanceAware", "canvasWidth"])
        XCTAssertEqual(parsed.appearanceAware, true)
        let garbage = CamloTendiesInspector.manifest(from: Data("not a plist".utf8))
        XCTAssertEqual(garbage.keys, [])
        XCTAssertNil(garbage.appearanceAware)
    }

    func testInspectorReadsASyntheticPackage() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CamloStudioTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let manifest: [String: Any] = ["appearanceAware": true]
        let manifestData = try PropertyListSerialization.data(
            fromPropertyList: manifest, format: .xml, options: 0)
        let url = directory.appendingPathComponent("test.tendies")
        try makeZIP(entries: [
            ZipEntrySpec(path: "Wallpaper.plist", data: manifestData),
            ZipEntrySpec(path: "wallpaper.ca", data: Data("ca".utf8)),
            ZipEntrySpec(path: "Images/background.png", data: Data("png".utf8)),
        ]).write(to: url, options: .atomic)
        let report = try CamloTendiesInspector.inspect(url: url)
        XCTAssertEqual(report.fileName, "test.tendies")
        XCTAssertEqual(report.entryCount, 3)
        XCTAssertEqual(report.caFileCount, 1)
        XCTAssertEqual(report.imageFileCount, 1)
        XCTAssertEqual(report.plistFileCount, 1)
        XCTAssertEqual(report.manifestKeys, ["appearanceAware"])
        XCTAssertEqual(report.appearanceAware, true)
        XCTAssertFalse(report.hasUnsafePaths)
        XCTAssertEqual(report.sha256.count, 64)
    }

    func testInspectorFlagsAnUnsafeEntry() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CamloStudioTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("evil.tendies")
        try makeZIP(entries: [
            ZipEntrySpec(path: "wallpaper.ca", data: Data("ca".utf8)),
            ZipEntrySpec(path: "../evil.txt", data: Data("evil".utf8)),
        ]).write(to: url, options: .atomic)
        let report = try CamloTendiesInspector.inspect(url: url)
        XCTAssertTrue(report.hasUnsafePaths)
        XCTAssertEqual(report.unsafePaths, ["../evil.txt"])
    }

    func testInspectorRejectsANonPackage() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CamloStudioTests-" + UUID().uuidString + ".tendies")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not a zip".utf8).write(to: url)
        XCTAssertThrowsError(try CamloTendiesInspector.inspect(url: url)) { error in
            XCTAssertEqual(error as? CamloStudioFailure, .invalidPackage)
        }
    }

    // MARK: - Catalog registration

    func testNineCamloPagesAreRegisteredInLaunchArtwork() {
        let expected: [(id: String, destination: DashboardV3Destination)] = [
            ("page.camloMorph", .officialTools),
            ("page.camloParallax", .officialTools),
            ("page.camloCutout", .officialTools),
            ("page.camloParticles", .officialTools),
            ("page.camloVideo", .officialTools),
            ("page.camloDayNight", .officialTools),
            ("page.camloPreview", .officialTools),
            ("page.camloInstalled", .officialTools),
            ("page.camloXray", .officialTools),
        ]
        for item in expected {
            guard let page = FeatureCatalog.pageItems.first(where: { $0.id == item.id }) else {
                XCTFail("Missing Camlo page \(item.id)")
                continue
            }
            XCTAssertEqual(page.category, .launchArtwork, "\(item.id) must be launch artwork")
            XCTAssertEqual(page.destination, item.destination, "\(item.id) must open the official tools page")
            XCTAssertFalse(page.chineseName.isEmpty, "\(item.id) must have a title")
            XCTAssertFalse(page.chineseDescription.isEmpty, "\(item.id) must have a subtitle")
            XCTAssertNil(page.riskLevel, "\(item.id) must not carry a risk level")
        }
    }

    // MARK: - Video wallpaper generation

    func testVideoWallpaperScreenClassFormat() {
        XCTAssertEqual(
            CamloVideoWallpaperScreen.screenClass(
                logicalSize: CGSize(width: 390, height: 844), scale: 3, isPad: false),
            "390w-844h@3x~iphone")
        // Landscape bounds normalise to portrait.
        XCTAssertEqual(
            CamloVideoWallpaperScreen(
                logicalSize: CGSize(width: 844, height: 390), scale: 3, isPad: false).screenClass,
            "390w-844h@3x~iphone")
        XCTAssertEqual(
            CamloVideoWallpaperScreen.screenClass(
                logicalSize: CGSize(width: 820, height: 1180), scale: 2, isPad: true),
            "820w-1180h@2x~ipad")
    }

    func testVideoWallpaperFrameTimesHonourBudgetAndRefuseOverBudget() throws {
        let times = try CamloVideoWallpaper.frameTimes(durationSeconds: 3, framesPerSecond: 18)
        XCTAssertEqual(times.count, 54)
        XCTAssertEqual(times.first, 0)
        XCTAssertLessThan(times.last ?? 3, 3)
        XCTAssertThrowsError(
            try CamloVideoWallpaper.frameTimes(durationSeconds: 10, framesPerSecond: 24)
        ) { error in
            XCTAssertEqual(
                error as? CamloVideoWallpaperFailure,
                .overBudget(frames: 240, maximum: 150, framesPerSecond: 24, durationSeconds: 10))
        }
        XCTAssertThrowsError(
            try CamloVideoWallpaper.frameTimes(durationSeconds: 3, framesPerSecond: 30)
        ) { error in
            XCTAssertEqual(error as? CamloVideoWallpaperFailure, .unsupportedFrameRate(30))
        }
    }

    func testVideoWallpaperEntriesLayoutAndClassification() throws {
        let screen = CamloVideoWallpaperScreen(
            logicalSize: CGSize(width: 390, height: 844), scale: 3, isPad: false)
        let uuid = UUID()
        let frames = [Data([0xFF, 0xD8, 0xFF, 1]), Data([0xFF, 0xD8, 0xFF, 2]),
                      Data([0xFF, 0xD8, 0xFF, 3])]
        let entries = try CamloVideoWallpaper.buildEntries(
            framesJPEG: frames, framesPerSecond: 12, loop: .pingPong,
            screen: screen, descriptorID: 424242, descriptorUUID: uuid,
            name: "LilaShift Video", date: Date(timeIntervalSince1970: 1_700_000_000))
        let byPath = Dictionary(uniqueKeysWithValues: entries.map { ($0.path, $0.data) })
        let descriptor = "descriptors/\(uuid.uuidString)"
        let bundle = "\(descriptor)/versions/1/contents/424242.Custom-390w-844h@3x~iphone.wallpaper"

        XCTAssertEqual(
            String(decoding: try XCTUnwrap(
                byPath["\(descriptor)/com.apple.posterkit.provider.descriptor.identifier"]),
                as: UTF8.self),
            "424242")
        XCTAssertEqual(
            String(decoding: try XCTUnwrap(
                byPath["\(descriptor)/com.apple.posterkit.role.identifier"]), as: UTF8.self),
            "PRPosterRoleLockScreen")

        let providerInfo = try XCTUnwrap(NSKeyedUnarchiver.unarchivedObject(
            ofClasses: [NSMutableDictionary.self, NSString.self, NSDate.self],
            from: try XCTUnwrap(byPath["\(descriptor)/providerInfo.plist"]))) as? NSDictionary
        XCTAssertTrue(providerInfo?["kConfigurationLastUseDateKey"] is NSDate)

        let userInfo = try XCTUnwrap(PropertyListSerialization.propertyList(
            from: try XCTUnwrap(
                byPath["\(descriptor)/versions/1/contents/com.apple.posterkit.provider.contents.userInfo"]),
            format: nil) as? [String: Any])
        XCTAssertEqual(userInfo["posterEnvironmentOverrides"] as? Data, Data("{}".utf8))
        XCTAssertEqual(
            userInfo["wallpaperRepresentingFileName"] as? String,
            "424242.Custom-390w-844h@3x~iphone.wallpaper")
        XCTAssertEqual(userInfo["wallpaperRepresentingIdentifier"] as? String, "424242")

        let wallpaper = try XCTUnwrap(PropertyListSerialization.propertyList(
            from: try XCTUnwrap(byPath["\(bundle)/Wallpaper.plist"]),
            format: nil) as? [String: Any])
        XCTAssertEqual(wallpaper["appearanceAware"] as? Bool, false)
        XCTAssertEqual(wallpaper["family"] as? String, "Custom")
        XCTAssertEqual(wallpaper["identifier"] as? Int, 424242)
        XCTAssertEqual(wallpaper["logicalScreenClass"] as? String, "390w-844h@3x~iphone")
        XCTAssertEqual(wallpaper["version"] as? Int, 1)
        let asset = try XCTUnwrap(
            ((wallpaper["assets"] as? [String: Any])?["lockAndHome"] as? [String: Any])?["default"]
                as? [String: Any])
        XCTAssertEqual(asset["type"] as? String, "LayeredAnimation")
        XCTAssertEqual(asset["backgroundAnimationFileName"] as? String, "Background.ca")
        XCTAssertEqual(asset["floatingAnimationFileName"] as? String, "Floating.ca")

        let caml = String(decoding: try XCTUnwrap(
            byPath["\(bundle)/Background.ca/main.caml"]), as: UTF8.self)
        for needle in ["id=\"Root\"", "id=\"_FLOATING\"", "id=\"Chip\"",
                       "CAKeyframeAnimation", "keyPath=\"contents\"",
                       "calculationMode=\"linear\"", "repeatCount=\"inf\"",
                       "autoreverses=\"1\"", "assets/0.jpg", "assets/2.jpg",
                       "LKState name=\"Locked\"", "LKState name=\"Unlock\"",
                       "LKState name=\"Sleep\"", "LKStateTransition",
                       "bounds=\"0 0 390 844\""] {
            XCTAssertTrue(caml.contains(needle), "main.caml must contain \(needle)")
        }
        let index = try XCTUnwrap(PropertyListSerialization.propertyList(
            from: try XCTUnwrap(byPath["\(bundle)/Background.ca/index.xml"]),
            format: nil) as? [String: Any])
        XCTAssertEqual(index["rootDocument"] as? String, "main.caml")
        XCTAssertEqual(index["assetManifest"] as? String, "assetManifest.caml")
        XCTAssertEqual((index["documentWidth"] as? NSNumber)?.doubleValue, 390)
        XCTAssertEqual((index["documentHeight"] as? NSNumber)?.doubleValue, 844)
        XCTAssertNotNil(byPath["\(bundle)/Background.ca/assetManifest.caml"])
        XCTAssertEqual(byPath["\(bundle)/Background.ca/assets/1.jpg"], frames[1])
        XCTAssertNotNil(byPath["\(bundle)/Floating.ca/main.caml"])
        XCTAssertNotNil(byPath["\(bundle)/Floating.ca/index.xml"])

        // The import chain must classify the package as exactly
        // one CollectionsPoster descriptor.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CamloVideoWallpaperTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let tendies = directory.appendingPathComponent("test.tendies")
        try CamloVideoWallpaper.writeTendies(entries: entries, to: tendies)
        let extracted = directory.appendingPathComponent("extracted", isDirectory: true)
        try CustomizationArchive.extract(tendies, into: extracted)
        let descriptors = try WallpaperPackages.descriptors(in: extracted)
        XCTAssertEqual(descriptors.count, 1)
        XCTAssertEqual(descriptors.first?.1, .collections)
    }

    // Upstream GestaltX 45a16b7, transplanted verbatim: legacy
    // packs zipped on macOS carry a __MACOSX tree whose AppleDouble
    // mirror of the descriptor folder must not be discovered as a
    // second descriptor.
    func testWallpaperDescriptorsSkipMacOSXMetadataTree() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WallpaperMacOSXTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let marker = "com.apple.posterkit.provider.descriptor.identifier"
        for base in ["pack", "pack/__MACOSX"] {
            let descriptor = directory.appendingPathComponent("\(base)/descriptors/one", isDirectory: true)
            try FileManager.default.createDirectory(at: descriptor, withIntermediateDirectories: true)
            try Data("1".utf8).write(to: descriptor.appendingPathComponent(marker))
        }
        let descriptors = try WallpaperPackages.descriptors(in: directory.appendingPathComponent("pack"))
        XCTAssertEqual(descriptors.count, 1)
        XCTAssertFalse(descriptors[0].0.path.contains("__MACOSX"))
    }

    // Upstream GestaltX 45a16b7, transplanted verbatim: a legacy
    // pack missing the descriptor.identifier marker gets it created
    // during randomize, carrying the same generated number the
    // plist identifiers are rewritten to.
    func testWallpaperRandomizeCreatesMissingDescriptorMarker() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WallpaperMarkerTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let plist: [String: Any] = ["identifier": 1]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            .write(to: directory.appendingPathComponent("Wallpaper.plist"))
        try WallpaperPackages.randomize(directory)
        let marker = directory.appendingPathComponent("com.apple.posterkit.provider.descriptor.identifier")
        let markerValue = try String(decoding: Data(contentsOf: marker), as: UTF8.self)
        let rewritten = try XCTUnwrap(PropertyListSerialization.propertyList(
            from: Data(contentsOf: directory.appendingPathComponent("Wallpaper.plist")),
            format: nil) as? [String: Any])
        XCTAssertEqual(markerValue, String(describing: try XCTUnwrap(rewritten["identifier"] as? NSNumber)))
        XCTAssertNotEqual(markerValue, "1")
    }

    func testVideoWallpaperCoverRenderCapsAtScreenPixels() throws {
        let screen = CamloVideoWallpaperScreen(
            logicalSize: CGSize(width: 100, height: 200), scale: 3, isPad: false)
        let big = try solidImage(red: 1, green: 0, blue: 0, size: 900)
        let rendered = try XCTUnwrap(CamloVideoWallpaper.coverRender(big, screen: screen))
        XCTAssertEqual(rendered.width, 300)
        XCTAssertEqual(rendered.height, 600)
        // A smaller source is cover-cropped, never upscaled.
        let small = try solidImage(red: 0, green: 1, blue: 0, size: 100)
        let smallRendered = try XCTUnwrap(CamloVideoWallpaper.coverRender(small, screen: screen))
        XCTAssertEqual(smallRendered.width, 50)
        XCTAssertEqual(smallRendered.height, 100)
        let jpeg = try XCTUnwrap(CamloVideoWallpaper.jpegData(rendered))
        XCTAssertEqual(Array(jpeg.prefix(3)), [0xFF, 0xD8, 0xFF])
    }

    // MARK: - Stored-ZIP fixture (mirrors `IPAAuditTests`)

    private func u16le(_ value: UInt16) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    private func u32le(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    private func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    private struct ZipEntrySpec {
        let path: String
        let data: Data
    }

    private func makeZIP(entries: [ZipEntrySpec]) -> Data {
        var out = Data()
        var central = Data()
        for spec in entries {
            let name = Data(spec.path.utf8)
            let crc = crc32(spec.data)
            let localOffset = out.count
            out.append(u32le(0x0403_4b50))
            out.append(u16le(20))
            out.append(u16le(0))
            out.append(u16le(0))
            out.append(u16le(0))
            out.append(u16le(0))
            out.append(u32le(crc))
            out.append(u32le(UInt32(spec.data.count)))
            out.append(u32le(UInt32(spec.data.count)))
            out.append(u16le(UInt16(name.count)))
            out.append(u16le(0))
            out.append(name)
            out.append(spec.data)
            central.append(u32le(0x0201_4b50))
            central.append(u16le(20))
            central.append(u16le(20))
            central.append(u16le(0))
            central.append(u16le(0))
            central.append(u16le(0))
            central.append(u16le(0))
            central.append(u32le(crc))
            central.append(u32le(UInt32(spec.data.count)))
            central.append(u32le(UInt32(spec.data.count)))
            central.append(u16le(UInt16(name.count)))
            central.append(u16le(0))
            central.append(u16le(0))
            central.append(u16le(0))
            central.append(u16le(0))
            central.append(u32le(0))
            central.append(u32le(UInt32(localOffset)))
            central.append(name)
        }
        let cdOffset = out.count
        out.append(central)
        out.append(u32le(0x0605_4b50))
        out.append(u16le(0))
        out.append(u16le(0))
        out.append(u16le(UInt16(entries.count)))
        out.append(u16le(UInt16(entries.count)))
        out.append(u32le(UInt32(central.count)))
        out.append(u32le(UInt32(cdOffset)))
        out.append(u16le(0))
        return out
    }
}
