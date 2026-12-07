// SPDX-License-Identifier: GPL-3.0-only
// Tests for LilaShift 5.1.2 stages 3-5, task book §6 and §8:
// the dark-mode BrandMark fix (transparent mark, adaptive tile),
// the shared motion tokens (Reduce Motion), the redesigned
// eight-section home (every destination still reachable), the
// frequency sort (real use counts, shared by both orderings),
// and the unified card rendering at the largest Dynamic Type.
//
// No snapshot is recorded here: the snapshot references change
// with this stage's UI and are re-recorded in stage 9.
import SwiftUI
import XCTest

@testable import GestaltX

@MainActor
final class Stage345UITests: XCTestCase {

    // MARK: - Dark mode (BrandMark tile token)

    func testOpaqueSurfaceIsWhiteInLightAndDarkGrayInDark() {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        let light = UIColor(Color.lilaOpaqueSurface).resolvedColor(
            with: UITraitCollection(userInterfaceStyle: .light))
        XCTAssertTrue(light.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        XCTAssertEqual(red, 1.0, accuracy: 0.01)
        XCTAssertEqual(green, 1.0, accuracy: 0.01)
        XCTAssertEqual(blue, 1.0, accuracy: 0.01)
        let dark = UIColor(Color.lilaOpaqueSurface).resolvedColor(
            with: UITraitCollection(userInterfaceStyle: .dark))
        XCTAssertTrue(dark.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        // #1B1A28: the shared opaque surface token (design plan
        // 3.3 convergence — was #1C1C21 before the two design
        // systems were unified on one surface token).
        XCTAssertEqual(red, 0.11, accuracy: 0.01)
        XCTAssertEqual(green, 0.10, accuracy: 0.01)
        XCTAssertEqual(blue, 0.16, accuracy: 0.01)
    }

    func testLaunchBrandUsesAdaptiveAssets() throws {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        for name in ["AppMark", "LaunchBrandMark"] {
            let day = try XCTUnwrap(UIImage(named: name, in: .main, compatibleWith: light)?.pngData())
            let night = try XCTUnwrap(UIImage(named: name, in: .main, compatibleWith: dark)?.pngData())
            XCTAssertNotEqual(day, night, "\(name) must resolve to separate artwork in dark mode")
        }
        let launch = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "UILaunchScreen") as? [String: Any])
        XCTAssertEqual(launch["UIColorName"] as? String, "LaunchBrandBackground")
        let background = try XCTUnwrap(UIColor(named: "LaunchBrandBackground"))
        XCTAssertNotEqual(background.resolvedColor(with: light), background.resolvedColor(with: dark))
    }

    func testAppMarkMatchesDesktopIcon() throws {
        let image = try XCTUnwrap(
            UIImage(named: "AppMark", in: .main, compatibleWith: nil),
            "AppMark must be bundled")
        guard let cgImage = image.cgImage else {
            XCTFail("AppMark has no CGImage")
            return
        }
        // Owner decision 2026-12-07 (overriding the 5.5.0
        // byte-identical plate rule): the in-app mark is the
        // ORIGINAL logo made transparent — corners are fully
        // transparent and the artwork itself carries the alpha.
        // The desktop AppIcon is the same artwork composited onto
        // #101018 (iOS icons may not be transparent), so the two
        // are no longer byte-identical assets.
        XCTAssertEqual(cgImage.width, 1024)
        XCTAssertEqual(cgImage.height, 1024)
        for corner in [CGPoint(x: 0, y: 0), CGPoint(x: 1023, y: 0),
                       CGPoint(x: 0, y: 1023), CGPoint(x: 1023, y: 1023)] {
            XCTAssertEqual(
                alpha(of: image, at: corner), 0,
                "AppMark corner \(corner) must be transparent (original logo)")
        }
        // A known opaque artwork pixel near the top of the mark
        // (504, 112 in the shipped transparent originals): pink —
        // bright red and blue, green held back.
        XCTAssertEqual(alpha(of: image, at: CGPoint(x: 504, y: 112)), 255)
        let star = color(of: image, at: CGPoint(x: 504, y: 112))
        XCTAssertNotNil(star, "artwork pixel must be readable")
        if let star {
            XCTAssertGreaterThan(star.red, 0.8, "artwork pixel must be bright red")
            XCTAssertLessThan(star.green, 0.8, "artwork pixel must be pink, not white")
            XCTAssertGreaterThan(star.blue, 0.8, "artwork pixel must be bright blue")
        }
    }

    /// The RGBA colour of one pixel, in top-left-origin image
    /// coordinates (the same origin the pixel probes use).
    private func color(of image: UIImage, at point: CGPoint) -> (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat)? {
        guard let cgImage = image.cgImage,
              Int(point.x) < cgImage.width, Int(point.y) < cgImage.height,
              let data = cgImage.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else { return nil }
        let bytesPerPixel = cgImage.bitsPerPixel / 8
        let bytesPerRow = cgImage.bytesPerRow
        let offset = Int(point.y) * bytesPerRow + Int(point.x) * bytesPerPixel
        guard offset + 3 < CFDataGetLength(data) else { return nil }
        // The asset is 8-bit RGBA in the standard byte order.
        return (CGFloat(bytes[offset]) / 255, CGFloat(bytes[offset + 1]) / 255,
                CGFloat(bytes[offset + 2]) / 255, CGFloat(bytes[offset + 3]) / 255)
    }

    /// The alpha of one pixel, in top-left-origin image
    /// coordinates (the same origin the pixel probes use).
    private func alpha(of image: UIImage, at point: CGPoint) -> UInt8? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        guard Int(point.x) < width, Int(point.y) < height else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        // Flip so buffer row 0 is the top of the image.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        let offset = (Int(point.y) * width + Int(point.x)) * 4
        return pixels[offset + 3]
    }

    // MARK: - Reduce Motion (shared motion tokens)

    func testMotionDurationsAreOrderedAndPressScaleIsSubtle() {
        XCTAssertGreaterThan(LilaMotion.quickDuration, 0)
        XCTAssertLessThan(LilaMotion.quickDuration, LilaMotion.standardDuration)
        XCTAssertLessThan(LilaMotion.standardDuration, LilaMotion.slowDuration)
        XCTAssertGreaterThan(LilaMotion.pressScale, 0)
        XCTAssertLessThan(LilaMotion.pressScale, 1)
    }

    // MARK: - The eight-section home (§4.1)

    func testNewHomeSectionsHaveTitlesAndSymbols() {
        XCTAssertEqual(DashboardHomeSection.allCases.count, 8)
        XCTAssertEqual(
            DashboardHomeSection.allCases.map(\.rawValue),
            ["myDevice", "deviceStatus", "commonFeatures",
             "smartEnhancement", "diagnosticsSummary", "recentActivity",
             "pendingItems", "allFeatures"])
        for section in DashboardHomeSection.allCases {
            XCTAssertFalse(section.title.isEmpty, "Missing title for \(section)")
            XCTAssertFalse(section.symbol.isEmpty, "Missing symbol for \(section)")
        }
    }

    func testNewHomeSectionsReachEveryDestination() {
        // Sections open eight destinations directly; the two
        // unlock-family pages without a section (Siri AI Mode,
        // eSIM & region) are reached from the four preset-group
        // tiles in Common Features — the same rule the old home
        // test asserted for HomeSectionID.
        let sectionDestinations = Set(
            DashboardHomeSection.allCases.flatMap(\.destinations))
        XCTAssertEqual(
            sectionDestinations,
            [.unlock, .aiOnly, .diagnostics, .restore, .presets,
             .advanced, .officialTools, .dvtLocation])
        let groupTileDestinations = Set(FeatureCatalog.presetItems
            .filter { PresetCatalog.entry(for: $0.id)?.kind == .group }
            .map(\.destination))
        XCTAssertEqual(
            groupTileDestinations,
            [.unlock, .aiOnly, .siriAIMode, .esimRegion])
        XCTAssertEqual(
            sectionDestinations.union(groupTileDestinations),
            Set(DashboardV3Destination.allCases))
    }

    // MARK: - Frequency sort (real use counts)

    private func item(
        id: String,
        chineseName: String,
        category: FeatureCatalogCategory = .appleIntelligence
    ) -> FeatureCatalogItem {
        FeatureCatalogItem(
            id: id, kind: .preset, category: category,
            chineseName: chineseName, englishTitle: id,
            chineseDescription: "", riskLevel: .low,
            destination: .unlock, symbol: "sparkles",
            categorySortRank: category.pageSortRank)
    }

    func testRecordingUseCountsUsesAndIgnoresUnknownIDs() {
        var settings = FeatureCatalogSettings.defaults
        XCTAssertTrue(settings.useCounts.isEmpty)
        settings = FeatureCatalog.recordingUse("ai", in: settings)
        XCTAssertEqual(settings.useCounts["ai"], 1)
        XCTAssertEqual(settings.recentIDs, ["ai"])
        settings = FeatureCatalog.recordingUse("ai", in: settings)
        XCTAssertEqual(settings.useCounts["ai"], 2)
        settings = FeatureCatalog.recordingUse("no-such-feature", in: settings)
        XCTAssertNil(settings.useCounts["no-such-feature"])
        XCTAssertEqual(settings.recentIDs, ["ai"])
    }

    func testCompareByFrequencyRanksCountThenNameThenID() {
        XCTAssertEqual(
            HomeSorting.compareByFrequency(("b", "b", 2), ("a", "a", 1)),
            .orderedAscending, "More uses must come first")
        XCTAssertEqual(
            HomeSorting.compareByFrequency(("a", "a", 1), ("b", "b", 2)),
            .orderedDescending)
        XCTAssertEqual(
            HomeSorting.compareByFrequency(("a", "a", 1), ("b", "b", 1)),
            .orderedAscending, "Equal counts fall back to name")
        XCTAssertEqual(
            HomeSorting.compareByFrequency(("a", "b", 1), ("a", "a", 1)),
            .orderedDescending, "Equal names fall back to id")
        XCTAssertEqual(
            HomeSorting.compareByFrequency(("a", "a", 1), ("a", "a", 1)),
            .orderedSame)
    }

    func testFrequencySortOrdersByCountThenName() {
        // Names sort by localizedStandardCompare (pinyin):
        // 安 (ān) < 白 (bái) < 陈 (chén).
        let items = [
            item(id: "b", chineseName: "白"),
            item(id: "a", chineseName: "安"),
            item(id: "c", chineseName: "陈"),
        ]
        let counts = ["c": 5, "a": 1]
        let ordered = HomeSorting.sortCatalogItems(
            items, by: .byFrequency, favoritesFirst: false,
            favoriteIDs: [], customOrder: [], recentIDs: [],
            useCounts: counts).map(\.id)
        XCTAssertEqual(ordered, ["c", "a", "b"])
    }

    func testFrequencySortMatchesCatalogCardWithCounts() {
        // The one ordering rule: with the same counts the
        // catalog card and the unified catalog must agree, for
        // every sort (the no-counts case is already covered by
        // FeatureCatalogTests).
        let counts = ["ai": 3, "esim": 2, "siriAIMode": 1]
        for sort in CatalogSort.allCases {
            let expected = PersonalizationCenter.sortedEntries(
                PresetCatalog.all, by: sort,
                favoriteIDs: [], favoritesFirst: false,
                useCounts: counts).map(\.featureID)
            let actual = HomeSorting.sortCatalogItems(
                FeatureCatalog.presetItems, by: sort,
                favoritesFirst: false, favoriteIDs: [],
                customOrder: [], recentIDs: [],
                useCounts: counts).map(\.id)
            XCTAssertEqual(actual, expected, "Sort \(sort) must match the catalog card")
        }
    }

    func testHomeTileColumnsKeepCompactAndAccessibilityLabelsReadable() {
        XCTAssertEqual(DashboardV3HomeLayout.tileColumnCount(viewportWidth: 320, accessibility: false), 1)
        XCTAssertEqual(DashboardV3HomeLayout.tileColumnCount(viewportWidth: 390, accessibility: false), 1)
        XCTAssertEqual(DashboardV3HomeLayout.tileColumnCount(viewportWidth: 700, accessibility: true), 1)
        XCTAssertEqual(DashboardV3HomeLayout.tileColumnCount(viewportWidth: 700, accessibility: false), 2)
    }

    // MARK: - Dynamic Type (render, no snapshot)

    func testFeatureCardRendersAtLargestDynamicType() throws {
        // A no-crash render check only: the card must build its
        // body at .accessibility5 without trapping. Pixel
        // regression stays with the snapshot suite (stage 9).
        let item = try XCTUnwrap(FeatureCatalog.presetItems.first { $0.id == "ai" })
        let entry = try XCTUnwrap(PresetCatalog.entry(for: "ai"))
        let detail = FeatureCardDetailBuilder.detail(
            for: item, entry: entry, status: nil, deviceRead: false)
        try FeatureCardRenderAssertions.assertVisible(
            FeatureCardView(detail: detail).environment(\.dynamicTypeSize, .accessibility5))
    }
}
