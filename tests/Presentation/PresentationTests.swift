// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import GestaltX

/// These checks render the product's actual views in an XCTest host.
/// No shipping executable, simulated success, or device session is involved.
final class PresentationTests: XCTestCase {
    @MainActor
    func testLaunchArtworkAndNativeCanvasUnderBothSystemAppearances() throws {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        let bundle = LilaResources.bundle
        for name in [GestaltBrand.markAsset, "LaunchBrandMark"] {
            let day = try XCTUnwrap(UIImage(named: name, in: bundle, compatibleWith: light))
            let night = try XCTUnwrap(UIImage(named: name, in: bundle, compatibleWith: dark))
            XCTAssertNotEqual(day.pngData(), night.pngData())
        }
        let launch = try XCTUnwrap(UIColor(named: "LaunchBrandBackground", in: bundle, compatibleWith: nil))
        let accent = try XCTUnwrap(UIColor(named: "AccentColor", in: bundle, compatibleWith: light))
        XCTAssertNotEqual(launch.resolvedColor(with: light), launch.resolvedColor(with: dark))
        func check(_ color: UIColor, _ rgb: (CGFloat, CGFloat, CGFloat)) {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a))
            XCTAssertEqual(a, 1, accuracy: 0.001)
            XCTAssertEqual(r * 255, rgb.0, accuracy: 1)
            XCTAssertEqual(g * 255, rgb.1, accuracy: 1)
            XCTAssertEqual(b * 255, rgb.2, accuracy: 1)
        }
        check(launch.resolvedColor(with: light), (246, 246, 244))
        check(launch.resolvedColor(with: dark), (11, 11, 13))
        check(accent.resolvedColor(with: light), (180, 121, 31))
    }

    func testCatalogSearchRetainsExistingChineseNamesAndUsesReadableEnglishTerms() {
        for (id, original, english) in [
            ("page.deviceDiagnostics", "设备诊断", "Device Diagnostics"),
            ("page.resourceMonitor", "实时监控图表", "Live Charts"),
            ("page.wallpaperStudio", "壁纸工坊", "Wallpaper Studio"),
            ("page.appearance", "应用外观", "Appearance & Preferences")
        ] {
            XCTAssertTrue(LilaFeatureRegistry.search(original).contains { $0.id == id })
            XCTAssertTrue(LilaFeatureRegistry.search(english).contains { $0.id == id })
        }
        XCTAssertEqual(LilaFeatureRegistry.feature(id: "page.appearance")?.displayName, "外观与偏好")
    }

    @MainActor
    func testSimulatorUsesChineseAndEveryCatalogIconRenders() {
        XCTAssertEqual(AL("Home"), "首页")
        XCTAssertEqual(LilaCopy.localized("创作", "Create"), "创作")
        XCTAssertEqual(GestaltBrand.productTitle, "紫序 LilaShift")
        for entry in LilaFeatureRegistry.visible {
            XCTAssertNotNil(UIImage(systemName: entry.systemImage), "Missing SF Symbol for \(entry.id): \(entry.systemImage)")
        }
    }

    @MainActor
    func testContrastOfTextOnProductionSurfaces() throws {
        let traits = UITraitCollection(userInterfaceStyle: .light)
        func luma(_ color: Color) throws -> Double {
            let value = UIColor(color).resolvedColor(with: traits)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            XCTAssertTrue(value.getRed(&r, green: &g, blue: &b, alpha: &a))
            XCTAssertEqual(a, 1, accuracy: 0.001)
            return LilaColors.relativeLuminance(red: Double(r), green: Double(g), blue: Double(b))
        }
        // Body text keeps AA on canvas and glass surfaces.
        for canvas in [LilaColors.lightBackground, LilaColors.surface, LilaColors.secondarySurface] {
            for text in [LilaColors.ink, LilaColors.muted, LilaColors.selectedInk] {
                let ratio = try LilaColors.contrastRatio(luma(text), luma(canvas))
                XCTAssertGreaterThanOrEqual(ratio, 4.5)
            }
        }
        // The well (selection pill) carries ink / deepened amber.
        for text in [LilaColors.ink, LilaColors.selectedInk] {
            let ratio = try LilaColors.contrastRatio(luma(text), luma(LilaColors.selection))
            XCTAssertGreaterThanOrEqual(ratio, 4.5)
        }
        // The amber tint is a mark/icon colour, never body text:
        // it clears the 3:1 large-text/icon bar on canvas.
        let accentRatio = try LilaColors.contrastRatio(luma(LilaColors.brand), luma(LilaColors.lightBackground))
        XCTAssertGreaterThanOrEqual(accentRatio, 3.0)
    }

    private func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = start.duration(to: .now).components
        return Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
    }

    private func metrics(_ name: String, values: [String: Double]) throws {
        for measurement in values.values {
            XCTAssertTrue(measurement.isFinite && measurement >= 0)
        }
        let data = try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys])
        let record = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        record.name = "LilaShift-timing-" + name
        record.lifetime = .keepAlways
        add(record)
    }

    @MainActor
    func testImportedArtworkCanBeReopenedInTheGalleryAndEditor() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let gallery = WallpaperLibraryStore(storage: root.appending(path: "Library"))
        let input = root.appending(path: "紫序标记.png")
        let artwork = try XCTUnwrap(UIImage(named: GestaltBrand.markAsset, in: LilaResources.bundle, compatibleWith: nil))
        let bytes = try XCTUnwrap(artwork.pngData())
        try bytes.write(to: input)
        let model = WallpaperLibraryModel(store: gallery)
        await model.importFile(input, category: .other)
        await model.load()
        let entry = try XCTUnwrap(model.entries.first)
        XCTAssertEqual(entry.name, "紫序标记")
        XCTAssertEqual(model.entries.count, 1)
        let saved = try await gallery.imageData(entry.id)
        XCTAssertEqual(saved, bytes)
        let size = CGSize(width: 402, height: 874)
        try await capture(NavigationStack { WallpaperLibraryView(model: model, showsStudioTools: true) },
                          named: "gallery-import", size: size)
        try await capture(NavigationStack { WallpaperEntryDetailView(entryID: entry.id, model: model) },
                          named: "artwork-detail", size: size)
        XCTAssertEqual(try Data(contentsOf: input), bytes)
    }

    @MainActor
    func testGalleryBatchAndIndexTiming() async throws {
        let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let gallery = WallpaperLibraryStore(storage: temporary)
        let asset = try XCTUnwrap(UIImage(named: GestaltBrand.markAsset, in: LilaResources.bundle, compatibleWith: nil))
        let bytes = try XCTUnwrap(asset.pngData())
        let start = ContinuousClock.now
        var expected: Set<UUID> = []
        for number in 1...32 {
            let entry = try await gallery.importImage(bytes, name: "Item " + String(number), category: .other)
            expected.insert(entry.id)
        }
        let importMS = milliseconds(since: start)
        let reading = ContinuousClock.now
        let index = try await gallery.index()
        let indexMS = milliseconds(since: reading)
        XCTAssertEqual(index.unreadableCount, 0)
        XCTAssertEqual(Set(index.entries.map(\.id)), expected)
        XCTAssertEqual(index.entries.count, 32)
        for item in index.entries {
            let original = try await gallery.imageData(item.id)
            XCTAssertEqual(original, bytes)
        }
        try metrics("gallery", values: ["entries": Double(expected.count), "inputBytes": Double(bytes.count),
            "importWithThumbnailMS": importMS, "indexMS": indexMS])
    }

    @MainActor
    func testSearchAndProjectionCost() throws {
        let start = ContinuousClock.now
        var found = 0
        for _ in 0..<1000 {
            for query in ["网络", "settings", "ＤＮＳ 订阅", "eSIM", "暂无此项"] {
                found += LilaFeatureRegistry.search(query).count
            }
        }
        try metrics("search", values: ["queries": 5_000, "searchMS": milliseconds(since: start)])
        XCTAssertGreaterThanOrEqual(found, 4_000)
    }

    @MainActor
    private func readings() async -> AuroraHomeSnapshotInputs {
        await JourneyContent.readings()
    }

    func testBundledNoticesOpenInTheLicenseReader() async {
        let notices = await Task.detached {
            LicenseTextView.loadParagraphs(name: "ThirdPartyNotices")
        }.value
        let text = notices.joined(separator: " ")
        XCTAssertTrue(text.contains("DeviceKit"))
        XCTAssertTrue(text.contains("ZIPFoundation"))
        XCTAssertEqual(LicenseTextView.loadParagraphs(name: "missing-test-file"),
                       [L("License text could not be loaded.")])
    }

    @MainActor
    func testInformationAndOnboarding() async throws {
        let size = CGSize(width: 402, height: 874)
        try await capture(NavigationStack { AboutView() }, named: "about", size: size)
        try await capture(NavigationStack { LilaShiftPrivacyView() }, named: "privacy", size: size)
        try await capture(WelcomeView(onContinue: {}, isReview: true), named: "notice", size: size)
        try await capture(LilaIntroView(onAccept: {}, onBrowse: {}, isReview: true),
                          named: "intro", size: CGSize(width: 375, height: 667))
    }

    @MainActor
    func testNetworkToolsAndFailedBackupSelection() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let vault = NetworkHubVault(root: root, service: "LilaShift.NetworkHub.tests." + UUID().uuidString)
        let model = NetworkHubModel(vault: vault, syncReminders: { _ in })
        try await model.loadLocalLibrary()
        let size = CGSize(width: 402, height: 874)
        try await capture(NavigationStack { AuroraToolsView(networkOnly: true) }, named: "network-tools", size: size)
        try await capture(NavigationStack { NetworkHubSubscriptionsView(model: model) },
                          named: "subscriptions", size: size)
        model.previewBackup(root.appending(path: "missing.lilanetbackup"), recoveryKey: "")
        await model.waitForCurrentOperation()
        XCTAssertNotNil(model.error)
        XCTAssertNil(model.pendingRestore)
        try await capture(NavigationStack { NetworkHubBackupView(model: model, stopTunnel: {}) },
                          named: "network-backup-error", size: size)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    @MainActor
    private func capture<V: View>(_ screen: V, named name: String, size: CGSize, textSize: DynamicTypeSize = .large) async throws {
        let start = ContinuousClock.now
        let view = screen
            .environment(\.dynamicTypeSize, textSize)
            .environment(\.colorScheme, .light)
            .tint(LilaColors.brand)
        let controller = UIHostingController(rootView: view)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive },
            "Screens must render in an active simulator app scene")
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .light
        let container = UIViewController()
        window.rootViewController = container
        window.makeKeyAndVisible()
        defer {
            controller.willMove(toParent: nil)
            controller.view.removeFromSuperview()
            controller.removeFromParent()
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKey()
        }
        container.addChild(controller)
        controller.view.autoresizingMask = []
        controller.view.frame = CGRect(origin: .zero, size: size)
        container.view.addSubview(controller.view)
        controller.didMove(toParent: container)
        container.view.layoutIfNeeded()
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        let initialLayout = milliseconds(since: start)
        // Allow initial tasks, navigation layout and asynchronous List cell presentation.
        try await Task.sleep(for: .milliseconds(720))
        controller.view.layoutIfNeeded()
        if ["studio", "ipad-studio", "tablet-width-studio", "device", "ipad-device"].contains(name) {
            // Empty libraries and completed device reports are separate states
            // from the initial read. Give the running view time to settle.
            let deadline = ContinuousClock.now.advanced(by: .seconds(12))
            var settled = 0
            while settled < 3, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(350))
                controller.view.layoutIfNeeded()
                settled = hasVisibleSpinner(controller.view) ? 0 : settled + 1
            }
            XCTAssertEqual(settled, 3, "The initial read has not finished for \(name)")
        }
        let bounds = controller.view.bounds
        XCTAssertEqual(bounds.size.width, size.width, accuracy: 1)
        XCTAssertEqual(bounds.size.height, size.height, accuracy: 1)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        @MainActor func renderWindow() -> UIImage {
            controller.view.layoutIfNeeded()
            return renderer.image { _ in
                let drew = controller.view.drawHierarchy(in: bounds, afterScreenUpdates: true)
                XCTAssertTrue(drew, name)
            }
        }
        var image = renderWindow()
        if name == "artwork-detail" {
            // Use the real image store, queue and view. The form alone can be
            // visible while the artwork is still loading or has disappeared.
            let deadline = ContinuousClock.now.advanced(by: .seconds(12))
            var matched = try showsImportedMark(image) ? 1 : 0
            while matched < 2, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(300))
                image = renderWindow()
                matched = try showsImportedMark(image) ? matched + 1 : 0
            }
            XCTAssertEqual(matched, 2, "The imported artwork must remain visible in its preview")
        }
        let data = try XCTUnwrap(image.pngData())
        let item = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        item.name = "LilaShift-\(name)"
        item.lifetime = .keepAlways
        add(item)
        XCTAssertGreaterThan(data.count, 12000, "A blank screen is not a usable capture: \(name)")
        try assertVisibleContent(image, name: name)
        if name == "home" {
            try metrics("home", values: ["hostCreationAndFirstLayoutMS": initialLayout])
        }
        if name == "tools" {
            try measureDirectoryScroll(in: controller.view)
        }
    }

    @MainActor
    private func hasVisibleSpinner(_ view: UIView) -> Bool {
        guard !view.isHidden, view.alpha > 0.01 else { return false }
        if let spinner = view as? UIActivityIndicatorView, spinner.isAnimating,
           let window = spinner.window, spinner.convert(spinner.bounds, to: window).intersects(window.bounds) {
            return true
        }
        for child in view.subviews where hasVisibleSpinner(child) { return true }
        return false
    }

    /// This test imports the bundled purple mark into an otherwise empty
    /// gallery. Sample only the inside of its image card at the fixed 402 pt
    /// viewport. The toolbar, filenames and controls cannot satisfy this test.
    private func showsImportedMark(_ image: UIImage) throws -> Bool {
        let bitmap = try XCTUnwrap(image.cgImage)
        let width = CGFloat(bitmap.width), height = CGFloat(bitmap.height)
        let area = CGRect(x: width * 0.10, y: height * 0.18,
                          width: width * 0.80, height: height * 0.22).integral
        let card = try XCTUnwrap(bitmap.cropping(to: area))
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        try pixels.withUnsafeMutableBytes { storage in
            let context = try XCTUnwrap(CGContext(
                data: storage.baseAddress, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.interpolationQuality = .medium
            context.draw(card, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        let purple = stride(from: 0, to: pixels.count, by: 4).filter {
            Int(pixels[$0 + 2]) - Int(pixels[$0 + 1]) > 30 && pixels[$0 + 3] > 240
        }
        // A small indeterminate spinner covers less than one percent of
        // this region. A rendered mark covers several times that area.
        return purple.count > side * side / 50
    }

    /// File size alone does not exclude transparent or entirely uniform frames.
    private func assertVisibleContent(_ image: UIImage, name: String) throws {
        let bitmap = try XCTUnwrap(image.cgImage)
        let width = 96, height = 192
        var samples = [UInt8](repeating: 0, count: width * height * 4)
        try samples.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.interpolationQuality = .medium
            context.draw(bitmap, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        let opaque = stride(from: 0, to: samples.count, by: 4).filter { samples[$0 + 3] > 240 }
        XCTAssertGreaterThan(opaque.count, width * height / 2, name)
        let reds = opaque.map { Int(samples[$0]) }
        XCTAssertGreaterThan((reds.max() ?? 0) - (reds.min() ?? 0), 35, name)
    }

    @MainActor
    private func measureDirectoryScroll(in root: UIView) throws {
        var stack = [root]
        var candidates: [UIScrollView] = []
        while let view = stack.popLast() {
            if let scroll = view as? UIScrollView, scroll.bounds.height > 0,
               scroll.contentSize.height > scroll.bounds.height + 100 { candidates.append(scroll) }
            stack.append(contentsOf: view.subviews)
        }
        let list = try XCTUnwrap(candidates.max(by: { $0.contentSize.height < $1.contentSize.height }))
        let first = list.contentOffset
        let distance = min(900, list.contentSize.height - list.bounds.height)
        let start = ContinuousClock.now
        var moved = 0
        for step in Array(1...12) + Array((0..<12).reversed()) {
            let target = first.y + distance * CGFloat(step) / 12
            list.setContentOffset(CGPoint(x: first.x, y: target), animated: false)
            list.layoutIfNeeded()
            if list.contentOffset.y > first.y + 1 { moved += 1 }
        }
        let elapsed = milliseconds(since: start)
        XCTAssertGreaterThan(moved, 0)
        XCTAssertEqual(list.contentOffset.y, first.y, accuracy: 1)
        try metrics("scroll", values: ["layoutSteps": 24, "pointsOneWay": Double(distance),
                                       "nonAnimatedLayoutMS": elapsed])
    }

    @MainActor
    func testFiveTabScreensAndPreferenceDetails() async throws {
        let oldGrid = UserDefaults.standard.object(forKey: LilaUsageStore.gridKey)
        defer { UserDefaults.standard.set(oldGrid, forKey: LilaUsageStore.gridKey) }
        LilaUsageStore.setFirstRunLayout(in: .standard)
        let inputs = await readings()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive })
        let size = try XCTUnwrap(scene.keyWindow ?? scene.windows.first(where: { !$0.isHidden })).bounds.size
        let tablet = scene.traitCollection.userInterfaceIdiom == .pad
        if tablet { XCTAssertGreaterThan(size.width, 600) }
        let prefix = tablet ? "ipad-" : ""
        try metrics(prefix + "viewport", values: ["widthPT": size.width, "heightPT": size.height])
        for tab in LilaCategory.allCases {
            var state = AuroraProductNavigation()
            state.selectCategory(tab)
            try await capture(AuroraProductTabs(navigation: .constant(state), homeInputs: inputs),
                              named: prefix + tab.rawValue, size: size)
        }
        try await capture(NavigationStack { AuroraSettingsView() }, named: prefix + "settings", size: size)
        try await capture(NavigationStack { LilaPreferencesBackupView() }, named: prefix + "preferences", size: size)
        try await capture(NavigationStack {
            ScrollView { DeviceDiagnosticsCard().padding(LilaSpacing.large) }
                .navigationTitle(LilaCopy.localized("设备详情", "Device Details")).lilaPageBackground()
        }, named: prefix + "device", size: size)
    }

    @MainActor
    func testNarrowAndWideReadingLayouts() async throws {
        let inputs = await readings()
        try await capture(NavigationStack { AuroraHomeView(snapshotInputs: inputs) },
                          named: "small-home", size: CGSize(width: 375, height: 667))
        try await capture(NavigationStack { AuroraToolsView() }, named: "accessible-tools",
                          size: CGSize(width: 375, height: 812), textSize: .accessibility2)
        try await capture(NavigationStack { AuroraProfileView() }, named: "large-profile",
                          size: CGSize(width: 440, height: 956))
        try await capture(NavigationStack { LilaCreationStudioView() }, named: "tablet-width-studio",
                          size: CGSize(width: 820, height: 1180))
    }
}

final class LanguagePreferenceTests: XCTestCase {
    func testExplicitScriptWinsBeforeRegionAndExtensions() {
        let cases = [
            "zh-Hans": "zh-Hans", "zh-Hans-CN": "zh-Hans", "zh-Hans-HK": "zh-Hans",
            "zh-Hans-MO": "zh-Hans", "zh-Hans-TW": "zh-Hans", "zh-Hant-CN": "zh-Hant",
            "zh-Hant-HK": "zh-Hant", "zh-CN": "zh-Hans", "zh-SG": "zh-Hans", "zh-HK": "zh-Hant",
            "zh_hAnS_hk": "zh-Hans", "zh-TW": "zh-Hant", "zh-MO": "zh-Hant",
            "zh-CN-x-hant": "zh-Hans", "zh-Hans-HK-u-nu-latn": "zh-Hans"
        ]
        for (tag, expected) in cases {
            XCTAssertEqual(SharedLocalization.resolve(preferences: [tag]), expected, tag)
        }
        XCTAssertEqual(SharedLocalization.resolve(preferences: ["it-IT", "ko-KR", "en"]), "ko")
        XCTAssertEqual(SharedLocalization.resolve(preferences: ["zh-Latn", "ja-JP"]), "ja")
        XCTAssertEqual(SharedLocalization.resolve(preferences: []), "en")
    }

    func testLegacyAutoValueIsResetAndManualChoiceWins() throws {
        let suite = "LilaShift.language.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = SharedLocalization.storageKey
        // 57000005 also copied v1 into v2. Keep both originals and ask
        // once instead of guessing that they represent a manual choice.
        defaults.set("zh-Hant", forKey: "LilaShift.language.v1")
        defaults.set("zh-Hant", forKey: "LilaShift.language.v2")
        XCTAssertEqual(SharedLocalization.migrateLanguage(in: defaults, domain: suite), "zh-Hant")
        XCTAssertNil(defaults.persistentDomain(forName: suite)?[key])
        XCTAssertEqual(defaults.persistentDomain(forName: suite)?["LilaShift.language.v1"] as? String, "zh-Hant")
        XCTAssertEqual(defaults.persistentDomain(forName: suite)?["LilaShift.language.v2"] as? String, "zh-Hant")
        XCTAssertEqual(SharedLocalization.effectiveCode(
            stored: defaults.string(forKey: key), preferences: ["zh-Hans-CN"]), "zh-Hans")
        XCTAssertFalse(SharedLocalization.isManualSelection(nil))
        XCTAssertFalse(SharedLocalization.isManualSelection("system"))
        // A real manual choice under v3 is preserved and wins.
        defaults.set("zh-Hant", forKey: key)
        XCTAssertNil(SharedLocalization.migrateLanguage(in: defaults, domain: suite, systemCode: "zh-Hant"))
        XCTAssertEqual(defaults.string(forKey: key), "zh-Hant")
        XCTAssertTrue(SharedLocalization.isManualSelection("zh-Hant"))
        XCTAssertEqual(SharedLocalization.effectiveCode(
            stored: "zh-Hant", preferences: ["zh-Hans-CN"]), "zh-Hant")
        defaults.set("system", forKey: key)
        XCTAssertNil(SharedLocalization.migrateLanguage(in: defaults, domain: suite))
        XCTAssertEqual(defaults.string(forKey: key), "system")
        XCTAssertEqual(SharedLocalization.effectiveCode(
            stored: "system", preferences: ["zh-Hans-CN"]), "zh-Hans")
    }

    func testFollowSystemIgnoresPerAppOverride() {
        // Locale.preferredLanguages reports the per-app
        // AppleLanguages override (stale Traditional) while the
        // global domain holds the Simplified system list.
        // Follow System must read the global list, so the UI is
        // Simplified immediately, without a relaunch; a manual
        // Traditional choice still wins over both.
        let preferences = SharedLocalization.systemPreferences(
            global: ["zh-Hans-CN", "en"], fallback: ["zh-Hant-TW"])
        XCTAssertEqual(preferences, ["zh-Hans-CN", "en"])
        XCTAssertEqual(SharedLocalization.effectiveCode(
            stored: "system", preferences: preferences), "zh-Hans")
        XCTAssertEqual(SharedLocalization.effectiveCode(
            stored: nil, preferences: preferences), "zh-Hans")
        XCTAssertEqual(SharedLocalization.effectiveCode(
            stored: "zh-Hant", preferences: preferences), "zh-Hant")
        // No global list (or an empty one) falls back to the
        // process list instead of guessing.
        XCTAssertEqual(SharedLocalization.systemPreferences(
            global: nil, fallback: ["zh-Hant-TW"]), ["zh-Hant-TW"])
        XCTAssertEqual(SharedLocalization.systemPreferences(
            global: [], fallback: ["zh-Hans-CN"]), ["zh-Hans-CN"])
        // Global domain denied: Locale.current (Simplified) beats
        // a stale per-app Traditional fallback.
        XCTAssertEqual(SharedLocalization.systemPreferences(
            global: nil, fallback: ["zh-Hant-TW"], current: "zh-Hans-CN"),
            ["zh-Hans-CN", "zh-Hant-TW"])
    }

    func testTraditionalLockResetOnSimplifiedSystem() throws {
        let suite = "LilaShift.language.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = SharedLocalization.storageKey
        defaults.set("zh-Hant", forKey: key)
        defaults.set(["zh-Hant-TW"], forKey: "AppleLanguages")
        XCTAssertNil(SharedLocalization.migrateLanguage(
            in: defaults, domain: suite, systemCode: "zh-Hans"))
        XCTAssertEqual(defaults.string(forKey: key), "system")
        XCTAssertNil(defaults.persistentDomain(forName: suite)?["AppleLanguages"])
        // A Traditional choice made after the reset is respected.
        defaults.set("zh-Hant", forKey: key)
        XCTAssertNil(SharedLocalization.migrateLanguage(
            in: defaults, domain: suite, systemCode: "zh-Hans"))
        XCTAssertEqual(defaults.string(forKey: key), "zh-Hant")
    }

    func testBareAndRegionalChineseTagsResolveByScript() {
        // A bare zh carries no script or region: Simplified, never
        // Traditional, so a Simplified system cannot render 繁體.
        XCTAssertEqual(SharedLocalization.resolve(preferences: ["zh"]), "zh-Hans")
        XCTAssertEqual(SharedLocalization.resolve(preferences: ["zh-CN", "zh-Hant-TW"]), "zh-Hans")
        XCTAssertNil(SharedLocalization.normalizedSelection("zh"))
        XCTAssertNil(SharedLocalization.normalizedSelection("xx-YY"))
        XCTAssertNil(SharedLocalization.normalizedSelection(nil))
        XCTAssertEqual(SharedLocalization.normalizedSelection("zh-Hant-TW"), "zh-Hant")
        XCTAssertEqual(SharedLocalization.normalizedSelection("zh-Hans-CN"), "zh-Hans")
        XCTAssertEqual(SharedLocalization.normalizedSelection("system"), "system")
    }

    func testMigrationNormalizesV3AndClearsStalePerAppLanguageOnce() throws {
        let suite = "LilaShift.language.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = SharedLocalization.storageKey
        // Stale per-app Traditional override + legacy keys + a
        // regional v3 variant: the override and legacy keys go,
        // the manual choice survives in canonical form.
        defaults.set(["zh-Hant-TW"], forKey: "AppleLanguages")
        defaults.set("zh-Hant", forKey: "LilaShift.language.v1")
        defaults.set("zh-Hant-TW", forKey: key)
        SharedLocalization.migrateLanguage(in: defaults, domain: suite, systemCode: "zh-Hant")
        XCTAssertNil(defaults.persistentDomain(forName: suite)?["AppleLanguages"])
        XCTAssertNil(defaults.persistentDomain(forName: suite)?["LilaShift.language.v1"])
        XCTAssertEqual(defaults.string(forKey: key), "zh-Hant")
        // A per-app choice made after the one-time reset is kept.
        defaults.set(["zh-Hant-TW"], forKey: "AppleLanguages")
        SharedLocalization.migrateLanguage(in: defaults, domain: suite, systemCode: "zh-Hant")
        XCTAssertNotNil(defaults.persistentDomain(forName: suite)?["AppleLanguages"])
        // An unusable v3 value drops back to Follow System, which
        // resolves a Simplified system to Simplified.
        defaults.set("zh", forKey: key)
        SharedLocalization.migrateLanguage(in: defaults, domain: suite)
        XCTAssertNil(defaults.persistentDomain(forName: suite)?[key])
        XCTAssertEqual(SharedLocalization.effectiveCode(
            stored: defaults.string(forKey: key), preferences: ["zh-Hans-CN"]), "zh-Hans")
    }

    private func withLanguageSuite(_ run: (UserDefaults, String) throws -> Void) throws {
        let domain = "LilaShift.language.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        try run(defaults, domain)
    }

    func testV2PickerSurvivesRestartAndChangedRegion() throws {
        for choice in ["zh-Hans", "zh-Hant", "ja"] {
            try withLanguageSuite { defaults, domain in
                defaults.set(choice, forKey: "LilaShift.language.v2")
                XCTAssertNil(SharedLocalization.migrateLanguage(in: defaults, domain: domain))
                let reopened = try XCTUnwrap(UserDefaults(suiteName: domain))
                XCTAssertNil(SharedLocalization.migrateLanguage(in: reopened, domain: domain))
                let stored = SharedLocalization.selection(in: reopened)
                XCTAssertEqual(stored, choice)
                for tag in ["zh-HK", "zh-MO", "zh-TW", "zh-CN", "en-GB"] {
                    XCTAssertEqual(SharedLocalization.effectiveCode(stored: stored, preferences: [tag]), choice, tag)
                }
            }
        }
    }

    func testV2FollowSystemUsesCurrentLanguageListNotOldCache() throws {
        try withLanguageSuite { defaults, domain in
            defaults.set("zh-Hant", forKey: "LilaShift.language.v1")
            defaults.set("system", forKey: "LilaShift.language.v2")
            XCTAssertNil(SharedLocalization.migrateLanguage(in: defaults, domain: domain))
            let stored = SharedLocalization.selection(in: defaults)
            XCTAssertEqual(stored, "system")
            XCTAssertEqual(SharedLocalization.effectiveCode(stored: stored, preferences: ["it", "zh-Hans-HK"]), "zh-Hans")
            XCTAssertEqual(SharedLocalization.effectiveCode(stored: stored, preferences: ["zh-Hant-CN"]), "zh-Hant")
        }
    }

    func testNewerManualSelectionAlwaysWinsOverOldTraditionalValue() throws {
        try withLanguageSuite { defaults, domain in
            defaults.set("zh-Hant", forKey: "LilaShift.language.v1")
            defaults.set("zh-Hans", forKey: "LilaShift.language.v2")
            XCTAssertNil(SharedLocalization.migrateLanguage(in: defaults, domain: domain))
            XCTAssertEqual(SharedLocalization.selection(in: defaults), "zh-Hans")
            defaults.set("zh-Hant", forKey: "LilaShift.language.v2")
            XCTAssertNil(SharedLocalization.migrateLanguage(in: defaults, domain: domain))
            XCTAssertEqual(SharedLocalization.selection(in: defaults), "zh-Hans")
        }
    }

    func testV1OnlyPromptsUntilConfirmedWithoutImportingRegisteredDefaults() throws {
        try withLanguageSuite { defaults, domain in
            defaults.register(defaults: ["LilaShift.language.v2": "zh-Hant"])
            XCTAssertNil(SharedLocalization.migrateLanguage(in: defaults, domain: domain))
            XCTAssertNil(defaults.persistentDomain(forName: domain)?[SharedLocalization.storageKey])
            defaults.set("zh-Hans", forKey: "LilaShift.language.v1")
            XCTAssertEqual(SharedLocalization.migrateLanguage(in: defaults, domain: domain), "zh-Hans")
            XCTAssertNil(defaults.persistentDomain(forName: domain)?[SharedLocalization.storageKey])
            defaults.set("system", forKey: SharedLocalization.storageKey)
            XCTAssertNil(SharedLocalization.migrateLanguage(in: defaults, domain: domain))
            XCTAssertEqual(SharedLocalization.selection(in: defaults), "system")
        }
    }

    func testAppSelectionAndExtensionMirrorsNeverOverrideEachOther() throws {
        try withLanguageSuite { app, _ in
            try withLanguageSuite { group, _ in
                app.set("zh-Hans", forKey: SharedLocalization.storageKey)
                group.set("zh-Hant", forKey: SharedLocalization.storageKey)
                XCTAssertEqual(SharedLocalization.selection(in: app), "zh-Hans")
                XCTAssertNil(SharedLocalization.selection(in: app, extensionMirrors: []))
                for choice in ["zh-Hans", "zh-Hant", "system"] {
                    SharedLocalization.mirrorSelection(choice, to: [group])
                    XCTAssertEqual(SharedLocalization.selection(in: app, extensionMirrors: [group]), choice)
                    XCTAssertEqual(SharedLocalization.selection(in: app), "zh-Hans")
                }
            }
        }
    }

}

// These lookups require the staged application resource bundle. The pure
// language preference tests above also run on non-Apple Foundation.
final class LanguageCatalogTests: XCTestCase {
    func testSwiftUILocaleAndLanguageCatalogsUseTheSameScript() {
        XCTAssertEqual(LilaLanguage.locale(for: "system", preferences: ["zh-Hant-CN"]),
                       Locale(identifier: "zh-Hant-TW"))
        XCTAssertEqual(LilaLanguage.locale(for: "zh-Hans", preferences: ["zh-TW"]),
                       Locale(identifier: "zh-Hans"))
        XCTAssertEqual(LilaLanguage.languages.map(\.code), SharedLocalization.supportedCodes)
        let examples: [(String?, String, String, String)] = [
            (nil, "Backup", "备份", "備份"),
            ("Aurora", "Home", "首页", "首頁"),
            ("NetworkHub", "Subscriptions", "我的订阅", "我的訂閱"),
            ("W11Appearance", "Follow System", "跟随系统", "跟隨系統")
        ]
        for (table, key, simplified, traditional) in examples {
            for (code, expected) in [("zh-Hant", traditional), ("zh-Hans", simplified), ("en", key)] {
                XCTAssertEqual(SharedLocalization.localized(key, table: table, baseBundle: LilaResources.bundle,
                                                            code: code), expected, "\(key): \(code)")
            }
        }
    }
}

final class NetworkHubEntryTests: XCTestCase {
    func testExplicitShortcutWinsOverPendingRestoreOnlyOnce() {
        let pending = NetworkHubEntry(selected: true, request: 3, resume: true)
        XCTAssertEqual(pending.action(after: 2), .root)
        XCTAssertEqual(NetworkHubEntry(selected: true, request: 3, resume: false).action(after: 3), .keep)
        XCTAssertEqual(pending.action(after: 3), .restore)
    }

    func testTabSwitchAndHiddenHubDoNotConsumeRequests() {
        XCTAssertEqual(NetworkHubEntry(selected: false, request: 9, resume: true).action(after: 8), .keep)
        XCTAssertEqual(NetworkHubEntry(selected: true, request: 9, resume: false).action(after: 8), .root)
        XCTAssertEqual(NetworkHubEntry(selected: true, request: 0, resume: false).action(after: 0), .keep)
        XCTAssertEqual(NetworkHubEntry(selected: true, request: 0, resume: true).action(after: 0), .restore)
    }
}

final class ImportFormTests: XCTestCase {
    func testFileKindsStaySeparateEvenWithDataFallback() {
        let samples: [(SigningIntake, String)] = [
            (.identity, "a.P12"), (.identity, "f.pfx"), (.identity, "g.cer"),
            (.profiles, "b.mobileprovision"), (.profiles, "c.PROVISIONPROFILE"),
            (.team, "d.p8"), (.app, "e.ipa")
        ]
        for kind in [SigningIntake.identity, .profiles, .team, .app] {
            for (expected, file) in samples {
                XCTAssertEqual(kind.accepts(URL(fileURLWithPath: "/tmp/" + file)), kind == expected)
            }
            XCTAssertFalse(kind.accepts(URL(fileURLWithPath: "/tmp/other.p12.txt")))
            XCTAssertFalse(kind.accepts(URL(fileURLWithPath: "/tmp/directory.p12", isDirectory: true)))
            XCTAssertFalse(kind.accepts(URL(string: "https://example.org/a.p12")!))
        }
    }

    func testPairingRefreshTracksOnlyAutomaticValues() {
        var field = PairingField()
        field.refresh(validatedPeer: nil)
        XCTAssertTrue(field.value.isEmpty)
        field.refresh(validatedPeer: "A")
        XCTAssertEqual(field.value, "A")
        field.refresh(validatedPeer: "B")
        XCTAssertEqual(field.value, "B")
        field.edit("B")
        field.refresh(validatedPeer: "C")
        XCTAssertEqual(field.value, "B")
        field.refresh(validatedPeer: nil)
        XCTAssertEqual(field.value, "B")
        field.edit(" ")
        field.refresh(validatedPeer: "C")
        XCTAssertEqual(field.value, "C")
        field.refresh(validatedPeer: nil)
        XCTAssertTrue(field.value.isEmpty)
    }
}

final class GPXJourneyTests: XCTestCase {
    func testTwoSegmentsRoundTripAndPlaybackState() throws {
        let input = """
        <gpx version="1.1" creator="XCTest"><trk><name>Lake</name>
        <trkseg><trkpt lat="35" lon="139"/><trkpt lat="35.001" lon="139"/></trkseg>
        <trkseg><trkpt lat="35.002" lon="139"/><trkpt lat="35.003" lon="139"/></trkseg>
        </trk></gpx>
        """
        let decoded = try GPXCodec.parse(data: Data(input.utf8))
        XCTAssertEqual(decoded.points.map(\.latitude), [35, 35.001, 35.002, 35.003])
        let exported = try GPXCodec.exportRoute(name: "Lake", points: decoded.points)
        XCTAssertEqual(String(decoding: exported, as: UTF8.self).components(separatedBy: "<trkseg>").count - 1, 2)
        let points = try GPXCodec.parse(data: exported).points
        XCTAssertEqual(points.map(\.latitude), decoded.points.map(\.latitude))
        let distance = RouteGeometry.totalDistance(of: points)
        var engine = RoutePlaybackEngine(points: points, speed: distance, loopMode: .once)
        engine.play()
        XCTAssertNotNil(engine.tick(dt: 0.2))
        let saved = engine.progress
        engine.pause()
        XCTAssertNil(engine.tick(dt: 1))
        XCTAssertEqual(engine.progress, saved)
        engine.play()
        XCTAssertNotNil(engine.tick(dt: 0.8))
        XCTAssertEqual(engine.progress, 1, accuracy: 1e-8)
        engine.pause()
        XCTAssertNil(engine.tick(dt: 1))
        XCTAssertThrowsError(try GPXCodec.parse(data: Data("<gpx>".utf8)))
        XCTAssertThrowsError(try GPXCodec.parse(data: Data("<gpx/>".utf8)))
    }
}
