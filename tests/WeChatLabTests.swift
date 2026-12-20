// SPDX-License-Identifier: GPL-3.0-only
// Tests for WeChat Lab: built-in manifest shape, config
// import/export partitioning, multi-key engine round trip, and
// home/registry wiring. Device writes stay unverified until a
// real-device pass.
import Foundation
import XCTest
@testable import GestaltX

final class WeChatLabTests: XCTestCase {
    func testBuiltInManifestIsValidAndGrouped() {
        XCTAssertEqual(WeChatLabCatalog.features.count, 33)
        XCTAssertEqual(WeChatLabCatalog.categories.count, 5)
        XCTAssertEqual(WeChatLabCatalog.validate(WeChatLabCatalog.features), [])
        for category in WeChatLabCatalog.categories {
            XCTAssertFalse(WeChatLabCatalog.features(in: category.id).isEmpty,
                           category.id)
        }
        // Liquid glass is the same switch as the App Glass page.
        let glass = WeChatLabCatalog.feature(id: "clicfg_ios26_redesign_enabled")
        XCTAssertEqual(glass?.keys.first?.key, WeChatExptEngine.liquidGlassKey)
        XCTAssertEqual(glass?.keys.first?.value, "1")
        // A known multi-key feature keeps both keys.
        let moments = WeChatLabCatalog.feature(id: "moments_flutter_user_page")
        XCTAssertEqual(moments?.keys.count, 2)
    }

    func testConfigRoundTripJSONAndBase64() throws {
        let config = WeChatLabConfig(enabledFeatureIDs: [
            "clicfg_main_frame_menu_search_entry", "unknown_switch_xyz",
        ])
        let fromJSON = try WeChatLabConfig.decode(
            String(decoding: try config.encodedJSON(), as: UTF8.self))
        XCTAssertEqual(fromJSON, config)
        let fromBase64 = try WeChatLabConfig.decode(try config.encodedBase64())
        XCTAssertEqual(fromBase64, config)
        let (known, unknown) = config.partitioned()
        XCTAssertEqual(known.map(\.id), ["clicfg_main_frame_menu_search_entry"])
        XCTAssertEqual(unknown, ["unknown_switch_xyz"])
        XCTAssertThrowsError(try WeChatLabConfig.decode("not a config!!"))
    }

    func testMultiKeyFeatureEngineRoundTrip() throws {
        let feature = try XCTUnwrap(
            WeChatLabCatalog.feature(id: "moments_flutter_user_page"))
        var keyData = WeChatExptEngine.encodeContainer(.init(pairs: [], hasHeader: true))
        var itemData = WeChatExptEngine.encodeContainer(.init(pairs: [], hasHeader: true))
        for entry in feature.keys {
            let outcome = try WeChatExptEngine.write(
                key: entry.key, value: entry.value, keyData: keyData, itemData: itemData)
            keyData = outcome.keyData
            itemData = outcome.itemData
        }
        for entry in feature.keys {
            let state = try WeChatExptEngine.state(
                key: entry.key, keyData: keyData, itemData: itemData)
            XCTAssertTrue(state.exists)
            XCTAssertEqual(state.value, entry.value)
        }
        // Restore with no prior state removes both keys.
        for entry in feature.keys {
            let outcome = try WeChatExptEngine.restore(
                key: entry.key, exptId: nil, itemBytes: nil,
                keyData: keyData, itemData: itemData)
            keyData = outcome.keyData
            itemData = outcome.itemData
        }
        for entry in feature.keys {
            let state = try WeChatExptEngine.state(
                key: entry.key, keyData: keyData, itemData: itemData)
            XCTAssertFalse(state.exists)
        }
    }

    func testHomeAndRegistryWiring() {
        XCTAssertTrue(AuroraHomeCore.orderedIDs.contains("page.wechatLab"))
        XCTAssertNotNil(AuroraDestination.resolve("page.wechatLab"))
        XCTAssertTrue(FeatureCatalog.pageItems.contains { $0.id == "page.wechatLab" })
        XCTAssertFalse(LilaFeatureRegistry.search("微信实验室").isEmpty)
    }
}

final class AppGlassBatchTests: XCTestCase {
    func testBatchTargetsExcludeCatalogOnlyDouyin() {
        let ids = AppGlassBatch.targets.map(\.id)
        XCTAssertFalse(ids.contains(AppGlassCatalog.douyin.id))
        XCTAssertEqual(ids, ["wechat", "qq", "taobao", "xhs",
                             "bilibili", "weibo", "x", "wecom"])
    }

    func testSummaryLinesReportPerApp() {
        let entries = [
            AppGlassBatchEntry(
                targetID: "wechat",
                status: AppGlassStatus(accounts: [
                    AppGlassAccountStatus(id: "a", isOn: true, value: "1",
                                          locked: false, hasBackup: true),
                ]),
                errorMessage: nil),
            AppGlassBatchEntry(targetID: "qq", status: nil,
                               errorMessage: "No backup; skipped."),
        ]
        let lines = AppGlassBatch.summaryLines(entries) { $0 }
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasPrefix("wechat: "))
        XCTAssertEqual(lines[1], "qq: No backup; skipped.")
    }
}
