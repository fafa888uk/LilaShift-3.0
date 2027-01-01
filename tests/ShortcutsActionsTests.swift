// SPDX-License-Identifier: GPL-3.0-only
// Tests for the 快捷指令动作集 core: coordinate resolution,
// expiry/refresh summary wording, and catalog/home/registry
// wiring. Engine execution (DVT session, re-signing) stays a
// real-device acceptance item; nothing here fakes it.
import Foundation
import XCTest
@testable import GestaltX

final class ShortcutsActionsTests: XCTestCase {
    // MARK: Coordinate resolution

    func testFavoriteWinsOverTypedCoordinates() {
        let favorite = FavoriteLocation(
            name: "家", latitude: 31.23, longitude: 121.47, altitude: 15)
        let result = ShortcutsActionCore.resolveCoordinate(
            favorite: favorite, latitude: 0, longitude: 0, name: "别处")
        XCTAssertEqual(
            result,
            .success(.init(latitude: 31.23, longitude: 121.47,
                           altitude: 15, name: "家")))
    }

    func testTypedCoordinatesNeedBothAndValidRange() {
        XCTAssertEqual(
            ShortcutsActionCore.resolveCoordinate(
                favorite: nil, latitude: 31.23, longitude: nil, name: nil),
            .failure(.missingCoordinate))
        XCTAssertEqual(
            ShortcutsActionCore.resolveCoordinate(
                favorite: nil, latitude: nil, longitude: nil, name: nil),
            .failure(.missingCoordinate))
        XCTAssertEqual(
            ShortcutsActionCore.resolveCoordinate(
                favorite: nil, latitude: 91, longitude: 0, name: nil),
            .failure(.invalidLatitude))
        XCTAssertEqual(
            ShortcutsActionCore.resolveCoordinate(
                favorite: nil, latitude: .nan, longitude: 0, name: nil),
            .failure(.invalidLatitude))
        XCTAssertEqual(
            ShortcutsActionCore.resolveCoordinate(
                favorite: nil, latitude: 0, longitude: -181, name: nil),
            .failure(.invalidLongitude))
        XCTAssertEqual(
            ShortcutsActionCore.resolveCoordinate(
                favorite: nil, latitude: -90, longitude: 180, name: " 极点 "),
            .success(.init(latitude: -90, longitude: 180,
                           altitude: 10, name: "极点")))
    }

    func testFailureMessagesAreActionableChinese() {
        for failure in [ShortcutsActionCore.Failure.missingCoordinate,
                        .invalidLatitude, .invalidLongitude] {
            XCTAssertFalse(failure.message.isEmpty)
        }
    }

    // MARK: Expiry summary

    func testExpirySummaryEmptyIsHonest() {
        let text = ShortcutsActionCore.expirySummary(
            installedExpiry: nil, apps: [], now: Date())
        XCTAssertTrue(text.contains("没有") || text.contains("No sideload"),
                      text)
    }

    func testExpirySummarySortsSoonestFirstAndMarksSuspended() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let text = ShortcutsActionCore.expirySummary(
            installedExpiry: now.addingTimeInterval(6 * 86400),
            apps: [
                (label: "com.example.later",
                 expiry: now.addingTimeInterval(3 * 86400), suspended: false),
                (label: "com.example.paused",
                 expiry: now.addingTimeInterval(1 * 86400), suspended: true),
            ],
            now: now)
        let paused = text.range(of: "com.example.paused")
        let later = text.range(of: "com.example.later")
        XCTAssertNotNil(paused)
        XCTAssertNotNil(later)
        if let paused, let later {
            XCTAssertTrue(paused.lowerBound < later.lowerBound, text)
        }
        XCTAssertTrue(text.contains("续签已暂停") || text.contains("renewal paused"),
                      text)
    }

    // MARK: Refresh summary

    func testRefreshSummaryEmptyIsHonest() {
        let text = ShortcutsActionCore.refreshSummary(
            results: [], suspendedCount: 0, submittedSelfRenewal: false)
        XCTAssertTrue(text.contains("没有") || text.contains("Nothing"), text)
    }

    func testRefreshSummaryCountsFailuresSuspendedAndSelfSubmission() {
        let text = ShortcutsActionCore.refreshSummary(
            results: [("com.example.ok", true), ("com.example.bad", false)],
            suspendedCount: 2,
            submittedSelfRenewal: true)
        XCTAssertTrue(text.contains("2") && text.contains("1"), text)
        XCTAssertTrue(text.contains("com.example.bad"), text)
        XCTAssertFalse(text.contains("com.example.ok"), text)
        XCTAssertTrue(text.contains("已暂停") || text.contains("paused"), text)
        XCTAssertTrue(text.contains("回读验证") || text.contains("verifies"), text)
    }

    // MARK: Wiring

    func testCatalogHomeAndRegistryWiring() {
        let item = FeatureCatalog.pageItems.first { $0.id == "page.shortcutsActions" }
        XCTAssertNotNil(item)
        XCTAssertEqual(item?.category, .advancedTools)
        XCTAssertEqual(
            AuroraDestination.resolve("page.shortcutsActions"),
            .official(.shortcutsActions))
        // Filed in the Tools directory's automation group since
        // the 2027-01-01 layout ruling; it is not a Home entry.
        XCTAssertTrue(
            LilaToolGroup.automation.orderedIDs.contains("page.shortcutsActions"))
        XCTAssertFalse(
            LilaFeatureRegistry.search("快捷指令").isEmpty)
        XCTAssertTrue(
            LilaFeatureRegistry.search("快捷指令")
                .contains { $0.id == "page.shortcutsActions" })
    }

    func testFavoriteEntityRoundTrips() {
        let favorite = FavoriteLocation(
            name: "公司", latitude: 22.54, longitude: 114.05, altitude: 30)
        let entity = FavoritePlaceEntity(favorite)
        XCTAssertEqual(entity.id, favorite.id)
        XCTAssertEqual(entity.favoriteLocation, favorite)
    }
}
