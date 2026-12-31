// SPDX-License-Identifier: GPL-3.0-only
// Tests for W11 Liquid Glass UI (LilaShift 5.0.0 Wave 2): the new
// appearance-mode surface (`systemImageName`, the storage key),
// the unified motion / haptics / transition tokens, the dark-mode
// glass tokens, the appearance catalog page, and the
// category-scoped / grouped search. The mode basics (default
// light, stored fallback, scheme mapping) are already covered by
// `W11AppearanceModeTests` (ported in the merge) and are not
// repeated here. No snapshot here: the appearance page adds one
// catalog row, so the presets snapshot is re-recorded by CI (see
// the record).
import SwiftUI
import UIKit
import XCTest
@testable import GestaltX

final class W11LiquidGlassTests: XCTestCase {
    // MARK: - Appearance mode (new W11 surface only)

    func testStorageKeyIsStable() {
        XCTAssertEqual(W11AppearanceMode.storageKey, "LilaShift.appearanceMode.v1")
    }

    func testAllModesHaveDistinctTitlesAndSymbols() {
        let titles = W11AppearanceMode.allCases.map { $0.title }
        XCTAssertEqual(W11AppearanceMode.allCases.count, 3)
        XCTAssertEqual(Set(titles).count, 3, "Every mode needs its own title")
        XCTAssertFalse(titles.contains(where: { $0.isEmpty }))
        let symbols = W11AppearanceMode.allCases.map { $0.systemImageName }
        XCTAssertEqual(Set(symbols).count, 3, "Every mode needs its own icon")
        XCTAssertFalse(symbols.contains(where: { $0.isEmpty }))
    }

    // MARK: - Motion, haptics, transitions

    func testMotionDurationsAreOrdered() {
        XCTAssertEqual(LilaMotion.quickDuration, 0.15, accuracy: 0.001)
        XCTAssertEqual(LilaMotion.standardDuration, 0.25, accuracy: 0.001)
        XCTAssertEqual(LilaMotion.slowDuration, 0.4, accuracy: 0.001)
        XCTAssertLessThan(LilaMotion.quickDuration, LilaMotion.standardDuration)
        XCTAssertLessThan(LilaMotion.standardDuration, LilaMotion.slowDuration)
        XCTAssertLessThan(LilaMotion.pressScale, 1)
        XCTAssertGreaterThan(LilaMotion.pressScale, 0.9)
    }

    func testWithStandardAnimationRunsBodyAndReturnsValue() {
        XCTAssertEqual(LilaMotion.withStandardAnimation { 42 }, 42)
        XCTAssertEqual(LilaMotion.withQuickAnimation { "ok" }, "ok")
    }

    func testTransitionsExist() {
        // AnyTransition is not Equatable; constructing the three
        // shared transitions is the assertion (a typo in the
        // combination would not compile).
        _ = LilaTransition.slide
        _ = LilaTransition.fade
        _ = LilaTransition.scale
    }

    func testHapticsDoNotCrash() {
        // No-ops on the simulator; the assertion is that the one
        // entry point runs for every style without trapping.
        LilaHaptics.impact()
        LilaHaptics.impact(.medium)
        LilaHaptics.selection()
        LilaHaptics.success()
        LilaHaptics.warning()
        LilaHaptics.error()
    }

    // MARK: - Dark-mode glass tokens

    func testOpaqueSurfaceAdaptsToDarkMode() {
        let light = UIColor(Color.lilaOpaqueSurface)
            .resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        let dark = UIColor(Color.lilaOpaqueSurface)
            .resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        XCTAssertNotEqual(light, dark, "The Reduce Transparency surface must differ per mode")
    }

    func testLavenderGlassAdaptsToDarkMode() {
        let light = UIColor(Color.lavenderGlass)
            .resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        let dark = UIColor(Color.lavenderGlass)
            .resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        XCTAssertNotEqual(light, dark, "The hero tint must differ per mode")
        // The dark tint stays dark: it must not glow light lavender.
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        XCTAssertTrue(dark.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        XCTAssertLessThan(red, 0.5)
        XCTAssertLessThan(green, 0.5)
        XCTAssertLessThan(blue, 0.5)
    }

    // MARK: - Catalog: the appearance page

    func testAppearancePageIsRegistered() {
        guard let item = FeatureCatalog.allItems.first(where: { $0.id == "page.appearance" }) else {
            XCTFail("The appearance page must be registered in the catalog")
            return
        }
        XCTAssertEqual(item.kind, .page)
        XCTAssertEqual(item.category, .screenLock)
        XCTAssertEqual(item.destination, .officialTools)
        XCTAssertFalse(item.chineseName.isEmpty, "The appearance page needs a name")
        XCTAssertFalse(item.chineseDescription.isEmpty, "The appearance page needs a description")
    }

    func testCatalogCountsAfterW11() {
        let registered = FeatureCatalog.pageItems.filter { $0.category == .screenLock }.map(\.id)
        let presets = PresetCatalog.all.filter { FeatureCatalog.category(for: $0) == .screenLock }.map(\.featureID)
        let visible = FeatureCatalog.allItems.filter { $0.category == .screenLock }.map(\.id)
        XCTAssertTrue(registered.contains("page.appearance"))
        XCTAssertTrue(registered.contains("page.brightnessWrite"))
        XCTAssertEqual(visible.sorted(), (registered + presets).sorted())
    }

    // MARK: - Category-scoped and grouped search

    func testCategoryScopedSearch() {
        let hits = FeatureCatalog.search("亮度", category: .screenLock)
        XCTAssertTrue(hits.contains { $0.id == "page.brightnessWrite" })
        XCTAssertTrue(hits.allSatisfy { $0.category == .screenLock })
        let all = FeatureCatalog.allItems
        for category in FeatureCatalogCategory.allCases {
            let expected = all.filter { $0.category == category }.map(\.id)
            for blank in ["", "   ", "\t\n"] {
                XCTAssertEqual(FeatureCatalog.search(blank, category: category).map(\.id), expected,
                               "Blank searches must keep all IDs in order for \(category)")
            }
        }
        XCTAssertTrue(FeatureCatalog.search("不存在的功能-zzz", category: .screenLock).isEmpty)
    }

    func testGroupByCategoryCoversEveryItemOnceInDisplayOrder() {
        let grouped = FeatureCatalog.groupByCategory(FeatureCatalog.allItems)
        XCTAssertEqual(grouped.count, FeatureCatalogCategory.allCases.count)
        XCTAssertEqual(grouped.map { $0.category }, FeatureCatalogCategory.allCases)
        XCTAssertEqual(
            grouped.flatMap { $0.items }.map { $0.id }.sorted(),
            FeatureCatalog.allItems.map { $0.id }.sorted(),
            "Grouping must neither drop nor duplicate an item")
        XCTAssertTrue(FeatureCatalog.groupByCategory([]).isEmpty)
    }

    func testGroupedSearchKeepsOnlyMatchingCategories() {
        let grouped = FeatureCatalog.groupByCategory(FeatureCatalog.search("壁纸"))
        XCTAssertFalse(grouped.isEmpty)
        XCTAssertTrue(grouped.allSatisfy { !$0.items.isEmpty })
        for item in grouped.flatMap({ $0.items }) {
            let matches = item.chineseName.localizedCaseInsensitiveContains("壁纸")
                || item.englishTitle.localizedCaseInsensitiveContains("壁纸")
                || item.chineseDescription.localizedCaseInsensitiveContains("壁纸")
                || item.id.localizedCaseInsensitiveContains("壁纸")
            XCTAssertTrue(matches, "Grouped result \(item.id) must match the query")
        }
    }
}
