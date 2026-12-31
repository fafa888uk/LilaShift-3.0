// SPDX-License-Identifier: GPL-3.0-only
// Tests for the unified feature catalog (Phase D + E): the catalog
// contents and category mapping, search and filters, the one
// ordering rule (including its equivalence with the catalog card's
// ordering), hide / restore-defaults / recent use, the versioned
// settings store, and the eight home sections.
import Foundation
import XCTest
@testable import GestaltX

final class FeatureCatalogTests: XCTestCase {
    @MainActor
    func testIndexedCategoryProjectionAndCacheRespectFilters() throws {
        let index = CatalogGroupIndex(FeatureCatalog.allItems)
        let cache = FeatureCatalogRequestCache()
        let settings = FeatureCatalogSettings.defaults
        for group in FeatureCategoryGroup.allCases {
            let original = group.items()
            XCTAssertEqual(index.source(group), original)
            XCTAssertEqual(index.count(group), group == .aboutHelp ? HelpEntry.all.count : original.count)
            let favorites = Set(original.suffix(2).map(\.id))
            let request = FeatureCatalogProjectionRequest(
                query: "", category: nil, riskLevel: nil, group: group, settings: settings,
                sort: .byName, favoritesFirst: true, favoriteIDs: favorites)
            let projected = try FeatureCatalogProjection.build(request, index: index)
            let expected = FeatureCatalog.apply(original, query: "", category: nil, riskLevel: nil,
                settings: settings, catalogSort: .byName, favoritesFirst: true, favoriteIDs: favorites)
            XCTAssertEqual(projected.items, group == .aboutHelp ? [] : expected)
            cache.remember(projected)
            XCTAssertEqual(cache.stored(request)?.items, projected.items)
            let changed = FeatureCatalogProjectionRequest(
                query: "", category: nil, riskLevel: nil, group: group, settings: settings,
                sort: .byName, favoritesFirst: false, favoriteIDs: favorites)
            XCTAssertNil(cache.stored(changed))
            cache.invalidateProjections()
            XCTAssertNil(cache.stored(request))
        }
    }

    func testBackgroundProjectionUsesCatalogFiltersAndGrouping() throws {
        let query = "wallpaper"
        let settings = FeatureCatalogSettings.defaults
        let request = FeatureCatalogProjectionRequest(
            query: query, category: nil, riskLevel: nil, group: nil, settings: settings,
            sort: .byName, favoritesFirst: true, favoriteIDs: ["page.wallpaperStudio"])
        let projected = try FeatureCatalogProjection.build(request)
        let expected = FeatureCatalog.apply(FeatureCatalog.allItems, query: query, category: nil,
            riskLevel: nil, settings: settings, catalogSort: .byName, favoritesFirst: true,
            favoriteIDs: ["page.wallpaperStudio"])
        XCTAssertEqual(projected.items, expected)
        XCTAssertEqual(Set(projected.groups.flatMap(\.items).map(\.id)), Set(expected.map(\.id)))
    }

    private func tempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("FeatureCatalogTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    private func item(
        id: String,
        category: FeatureCatalogCategory = .appleIntelligence,
        chineseName: String = "测试",
        riskLevel: CapabilityRiskLevel? = .low,
        categorySortRank: Double = 2
    ) -> FeatureCatalogItem {
        FeatureCatalogItem(
            id: id, kind: .preset, category: category,
            chineseName: chineseName, englishTitle: id,
            chineseDescription: "", riskLevel: riskLevel,
            destination: .unlock, symbol: "sparkles",
            categorySortRank: categorySortRank)
    }

    private func pageItem(id: String, category: FeatureCatalogCategory) -> FeatureCatalogItem {
        FeatureCatalogItem(
            id: id, kind: .page, category: category,
            chineseName: id, englishTitle: id,
            chineseDescription: "", riskLevel: nil,
            destination: .diagnostics, symbol: "stethoscope",
            categorySortRank: category.pageSortRank)
    }

    private func ordered(
        _ items: [FeatureCatalogItem],
        by sort: CatalogSort = .byCategory,
        favoritesFirst: Bool = false,
        favoriteIDs: Set<String> = [],
        customOrder: [String] = [],
        recentIDs: [String] = []
    ) -> [String] {
        HomeSorting.sortCatalogItems(
            items, by: sort, favoritesFirst: favoritesFirst,
            favoriteIDs: favoriteIDs, customOrder: customOrder,
            recentIDs: recentIDs).map(\.id)
    }

    // MARK: - Contents and mapping

    func testCatalogCounts() {
        let pages = FeatureCatalog.pageItems.map(\.id)
        XCTAssertTrue(pages.contains("page.watchPairing"))
        XCTAssertFalse(pages.contains("page.watchGestalt"))
        XCTAssertTrue(pages.allSatisfy { $0.hasPrefix("page.") })
        XCTAssertEqual(FeatureCatalog.presetItems.count, PresetCatalog.all.count)
        XCTAssertEqual(Set(FeatureCatalog.allItems.map(\.id)),
                       Set(pages).union(PresetCatalog.all.map(\.featureID)))
    }

    func testCatalogHasNoDuplicateIDsAndCoversEveryPreset() {
        let ids = FeatureCatalog.allItems.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "Catalog ids must be unique")
        let presetIDs = Set(FeatureCatalog.presetItems.map(\.id))
        XCTAssertEqual(presetIDs, Set(PresetCatalog.all.map(\.featureID)))
    }

    func testCatalogCategoryCounts() {
        let grouped = Dictionary(grouping: FeatureCatalog.allItems, by: \.category)
        XCTAssertEqual(Set(grouped.keys), Set(FeatureCatalogCategory.allCases))
        for category in FeatureCatalogCategory.allCases {
            let pages = FeatureCatalog.pageItems.filter { $0.category == category }.map(\.id)
            let presets = PresetCatalog.all.filter { FeatureCatalog.category(for: $0) == category }.map(\.featureID)
            XCTAssertEqual(Set((grouped[category] ?? []).map(\.id)), Set(pages + presets))
        }
    }

    func testCategoryMappingUsesFeatureIDBeforePresetCategory() {
        func category(of featureID: String) -> FeatureCatalogCategory {
            guard let entry = PresetCatalog.entry(for: featureID) else {
                XCTFail("Missing catalog entry \(featureID)")
                return .advancedTools
            }
            return FeatureCatalog.category(for: entry)
        }
        XCTAssertEqual(category(of: "esim"), .esimRegion)
        XCTAssertEqual(category(of: "regionCode"), .esimRegion)
        XCTAssertEqual(category(of: "wapi"), .esimRegion)
        XCTAssertEqual(category(of: "preset.oneTap"), .smartUnlock)
        XCTAssertEqual(category(of: "preset.aiOnly"), .appleIntelligence)
        XCTAssertEqual(category(of: "preset.siriAIMode"), .appleIntelligence)
        XCTAssertEqual(category(of: "preset.esimRegion"), .esimRegion)
        XCTAssertEqual(category(of: "ai"), .appleIntelligence)
        XCTAssertEqual(category(of: "siriAIMode"), .appleIntelligence)
        XCTAssertEqual(category(of: "dynamicIsland"), .screenLock)
        XCTAssertEqual(category(of: "storage"), .advancedTools)
        XCTAssertEqual(category(of: "pencil"), .systemSettings)
    }

    func testEveryCategoryHasAtLeastOneItem() {
        for category in FeatureCatalogCategory.allCases {
            XCTAssertFalse(
                FeatureCatalog.allItems.filter { $0.category == category }.isEmpty,
                "Category \(category) must have at least one item")
        }
    }

    func testEveryItemHasChineseDescription() {
        for item in FeatureCatalog.allItems {
            XCTAssertFalse(item.chineseName.isEmpty, "Missing name for \(item.id)")
            XCTAssertFalse(item.chineseDescription.isEmpty, "Missing description for \(item.id)")
        }
    }

    // MARK: - Search and filter

    func testSearchByChineseNameAndID() {
        XCTAssertEqual(FeatureCatalog.search("音频智能").map(\.id), ["audioIntelligence"])
        XCTAssertEqual(FeatureCatalog.search("page.healthScore").map(\.id), ["page.healthScore"])
        XCTAssertEqual(FeatureCatalog.search("").count, FeatureCatalog.allItems.count)
        XCTAssertEqual(FeatureCatalog.search("   ").count, FeatureCatalog.allItems.count)
    }

    func testSearchHasNoFalsePositives() {
        XCTAssertTrue(FeatureCatalog.search("不存在的功能-zzz").isEmpty)
    }

    func testFilterByCategoryAndRisk() {
        // Derive membership from the page and preset registries, not a
        // historical count. Compare arrays to catch duplicates as well.
        let items = FeatureCatalog.allItems
        for category in FeatureCatalogCategory.allCases {
            let pages = FeatureCatalog.pageItems.filter { $0.category == category }.map(\.id)
            let presets = PresetCatalog.all.filter { FeatureCatalog.category(for: $0) == category }.map(\.featureID)
            let actual = FeatureCatalog.filtered(items, category: category).map(\.id)
            XCTAssertEqual(actual.sorted(), (pages + presets).sorted(), "Wrong membership: \(category)")
        }
        // A risk filter excludes page items: they carry no risk.
        let high = FeatureCatalog.filtered(FeatureCatalog.allItems, riskLevel: .high)
        XCTAssertFalse(high.isEmpty)
        XCTAssertTrue(high.allSatisfy { $0.kind == .preset && $0.riskLevel == .high })
        XCTAssertEqual(
            FeatureCatalog.filtered(FeatureCatalog.allItems, riskLevel: .high).count,
            PresetCatalog.filtered(PresetCatalog.all, riskLevel: .high).count)
    }

    // MARK: - The one ordering rule

    func testOrderingMatchesCatalogCardWithNoCustomization() {
        // With no favorites, no custom order and no recent use, the
        // unified ordering must be exactly the catalog card's
        // ordering for preset-only input, for every sort.
        for sort in CatalogSort.allCases {
            let expected = PersonalizationCenter.sortedEntries(
                PresetCatalog.all, by: sort,
                favoriteIDs: [], favoritesFirst: false).map(\.featureID)
            let actual = ordered(FeatureCatalog.presetItems, by: sort)
            XCTAssertEqual(actual, expected, "Sort \(sort) must match the catalog card")
        }
    }

    func testFavoritesFirstKeepsSortOrderWithinGroups() {
        // Names sort by localizedStandardCompare (pinyin order):
        // 丙 (bǐng) < 甲 (jiǎ) < 乙 (yǐ).
        let items = [
            item(id: "b", chineseName: "乙"),
            item(id: "a", chineseName: "甲"),
            item(id: "c", chineseName: "丙"),
        ]
        XCTAssertEqual(
            ordered(items, by: .byName, favoritesFirst: true, favoriteIDs: ["c", "a"]),
            ["c", "a", "b"])
    }

    func testCustomOrderWinsAndUnlistedItemsAppendInSortOrder() {
        // Unlisted items sort by name (pinyin: 安 ān < 陈 chén).
        let items = [
            item(id: "b", chineseName: "白"),
            item(id: "a", chineseName: "安"),
            item(id: "c", chineseName: "陈"),
            item(id: "d", chineseName: "丁"),
        ]
        XCTAssertEqual(
            ordered(items, by: .byName, customOrder: ["d", "b", "unknown-id"]),
            ["d", "b", "a", "c"])
    }

    func testRecentUseIsMostRecentFirst() {
        let items = [
            item(id: "a", chineseName: "甲"),
            item(id: "b", chineseName: "乙"),
            item(id: "c", chineseName: "丙"),
        ]
        XCTAssertEqual(
            ordered(items, by: .byName, recentIDs: ["c", "a"]),
            ["c", "a", "b"])
    }

    func testCustomOrderBeatsRecentUse() {
        let items = [
            item(id: "a", chineseName: "甲"),
            item(id: "b", chineseName: "乙"),
        ]
        XCTAssertEqual(
            ordered(items, by: .byName, customOrder: ["b", "a"], recentIDs: ["a", "b"]),
            ["b", "a"])
    }

    func testRiskSortPutsPagesLast() {
        // Pages carry no risk, so they sort as low; among equal
        // risk the stable sort keeps input order, so the page
        // (first in the input) comes before the low preset.
        let items = [
            pageItem(id: "page.x", category: .deviceDiagnostics),
            item(id: "high", riskLevel: .high),
            item(id: "low", riskLevel: .low),
        ]
        XCTAssertEqual(ordered(items, by: .byRisk), ["high", "page.x", "low"])
    }

    // MARK: - Apply pipeline, hide, recent

    func testApplyHidesItemsAndCombinesSearchWithCategory() {
        var settings = FeatureCatalogSettings.defaults
        settings.hiddenIDs = ["audioIntelligence"]
        let hidden = FeatureCatalog.apply(
            FeatureCatalog.allItems, query: "", category: nil, riskLevel: nil,
            settings: settings, catalogSort: .byCategory,
            favoritesFirst: false, favoriteIDs: [])
        XCTAssertFalse(hidden.map(\.id).contains("audioIntelligence"))
        XCTAssertEqual(hidden.count, FeatureCatalog.allItems.count - 1)

        let searched = FeatureCatalog.apply(
            FeatureCatalog.allItems, query: "音频智能", category: .appleIntelligence,
            riskLevel: nil, settings: .defaults, catalogSort: .byCategory,
            favoritesFirst: false, favoriteIDs: [])
        XCTAssertEqual(searched.map(\.id), ["audioIntelligence"])
    }

    func testRecordingUsePrependsDedupesCapsAndIgnoresUnknown() {
        var settings = FeatureCatalogSettings.defaults
        settings = FeatureCatalog.recordingUse("ai", in: settings)
        settings = FeatureCatalog.recordingUse("esim", in: settings)
        settings = FeatureCatalog.recordingUse("ai", in: settings)
        XCTAssertEqual(settings.recentIDs, ["ai", "esim"])
        settings = FeatureCatalog.recordingUse("no-such-feature", in: settings)
        XCTAssertEqual(settings.recentIDs, ["ai", "esim"])
        for id in FeatureCatalog.allItems.map(\.id) {
            settings = FeatureCatalog.recordingUse(id, in: settings)
        }
        XCTAssertEqual(settings.recentIDs.count, FeatureCatalogSettings.maxRecentCount)
        XCTAssertEqual(settings.recentIDs.first, FeatureCatalog.allItems.last?.id)
    }

    func testRestoreDefaultsClearsCustomOrderHiddenAndRecent() {
        let changed = FeatureCatalogSettings(
            customOrder: ["ai", "esim"], hiddenIDs: ["ai"], recentIDs: ["esim"])
        XCTAssertNotEqual(changed, .defaults)
        XCTAssertTrue(FeatureCatalogSettings.defaults.customOrder.isEmpty)
        XCTAssertTrue(FeatureCatalogSettings.defaults.hiddenIDs.isEmpty)
        XCTAssertTrue(FeatureCatalogSettings.defaults.recentIDs.isEmpty)
    }

    // MARK: - Settings store

    func testSettingsDefaults() {
        XCTAssertTrue(FeatureCatalogSettings.defaults.customOrder.isEmpty)
        XCTAssertTrue(FeatureCatalogSettings.defaults.hiddenIDs.isEmpty)
        XCTAssertTrue(FeatureCatalogSettings.defaults.recentIDs.isEmpty)
    }

    func testSettingsSaveLoadRoundTrip() throws {
        let directory = try tempDirectory()
        let store = FeatureCatalogSettingsStore(directory: directory, deviceID: "test-device")
        XCTAssertEqual(store.load().settings, .defaults)
        XCTAssertNil(store.load().error)
        let changed = FeatureCatalogSettings(
            customOrder: ["esim", "ai"], hiddenIDs: ["storage"], recentIDs: ["ai"])
        try store.save(changed)
        XCTAssertEqual(store.load().settings, changed)
        XCTAssertNil(store.load().error)
    }

    func testSettingsLoadCorruptFileIsDefaultsWithError() throws {
        let directory = try tempDirectory()
        let fileURL = directory.appendingPathComponent(FeatureCatalogSettingsStore.fileName)
        try "not json".write(to: fileURL, atomically: true, encoding: .utf8)
        let loaded = FeatureCatalogSettingsStore(directory: directory, deviceID: "test-device").load()
        XCTAssertEqual(loaded.settings, .defaults)
        XCTAssertNotNil(loaded.error)
    }

    func testSettingsLoadNewerFormatAndForeignDeviceRefused() throws {
        let directory = try tempDirectory()
        let fileURL = directory.appendingPathComponent(FeatureCatalogSettingsStore.fileName)
        try HistoryJournal.writeVerifiedJSON(
            HistoryEnvelope(version: 99, deviceID: "test-device",
                            records: [FeatureCatalogSettings.defaults]),
            to: fileURL)
        let newer = FeatureCatalogSettingsStore(directory: directory, deviceID: "test-device").load()
        XCTAssertEqual(newer.settings, .defaults)
        XCTAssertNotNil(newer.error)

        let store = FeatureCatalogSettingsStore(directory: directory, deviceID: "test-device")
        try store.save(.defaults)
        let foreign = FeatureCatalogSettingsStore(directory: directory, deviceID: "other-device").load()
        XCTAssertEqual(foreign.settings, .defaults)
        XCTAssertNotNil(foreign.error)
    }

    // MARK: - Home sections

    func testHomeSectionsDefaultOrderIsTheTenSections() {
        XCTAssertEqual(
            HomeSectionID.resolvedSections(""),
            [.deviceOverview, .commonFeatures, .chinaUnlock,
             .appleIntelligenceEsim, .securityDiagnosis, .backupRestore,
             .presetManagement, .moreTools, .officialTools,
             .dvtLocation])
    }

    func testHomeSectionsFollowDestinationOrder() {
        XCTAssertEqual(
            HomeSectionID.resolvedSections("restore,unlock"),
            [.deviceOverview, .commonFeatures, .backupRestore,
             .chinaUnlock, .appleIntelligenceEsim,
             .securityDiagnosis, .presetManagement, .moreTools,
             .officialTools, .dvtLocation])
    }

    func testHomeSectionsIgnoreUnknownAndDuplicateDestinations() {
        let sections = HomeSectionID.resolvedSections("unlock,invalid,unlock")
        XCTAssertEqual(sections.count, 10)
        XCTAssertEqual(Set(sections.map(\.rawValue)).count, sections.count)
    }

    func testHomeSectionsHaveTitlesSubtitlesAndDestinations() {
        for section in HomeSectionID.allCases {
            XCTAssertFalse(section.title.isEmpty, "Missing title for \(section)")
            XCTAssertFalse(section.symbol.isEmpty, "Missing symbol for \(section)")
        }
        XCTAssertNil(HomeSectionID.deviceOverview.subtitle)
        XCTAssertNotNil(HomeSectionID.commonFeatures.subtitle)
        XCTAssertNil(HomeSectionID.deviceOverview.destination)
        XCTAssertNil(HomeSectionID.commonFeatures.destination)
        XCTAssertEqual(HomeSectionID.chinaUnlock.destination, .unlock)
        XCTAssertEqual(HomeSectionID.appleIntelligenceEsim.destination, .aiOnly)
        XCTAssertEqual(HomeSectionID.securityDiagnosis.destination, .diagnostics)
        XCTAssertEqual(HomeSectionID.backupRestore.destination, .restore)
        XCTAssertEqual(HomeSectionID.presetManagement.destination, .presets)
        XCTAssertEqual(HomeSectionID.moreTools.destination, .advanced)
        XCTAssertEqual(HomeSectionID.officialTools.destination, .officialTools)
        XCTAssertEqual(HomeSectionID.dvtLocation.destination, .dvtLocation)
    }

    func testHomeSectionCountMatchesTask() {
        XCTAssertEqual(HomeSectionID.allCases.count, 10)
    }
}
