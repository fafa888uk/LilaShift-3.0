// SPDX-License-Identifier: GPL-3.0-only
// Tests for App Liquid Glass: the WeChat mmexpt engine (pure
// in-memory transforms), the extensible catalog, and the home /
// registry wiring. Device paths (hotd0g grant, container scan,
// lock, read-back) are not exercised here and stay unverified
// until a real-device pass.
import Foundation
import XCTest
@testable import GestaltX

final class AppGlassTests: XCTestCase {
    private let key = WeChatExptEngine.liquidGlassKey

    /// Build a two-file cache holding one server item with a
    /// sibling key, the shape WeChat itself writes.
    private func fixtureCache() -> (keyData: Data, itemData: Data) {
        let item = WeChatExptEngine.encodeItem(
            exptId: 12345, key: "clicfg_sibling", value: "keep")
        let keys = WeChatExptEngine.encodeContainer(.init(
            pairs: [(Data("clicfg_sibling".utf8), Data("12345".utf8))],
            hasHeader: true))
        let items = WeChatExptEngine.encodeContainer(.init(
            pairs: [(Data("12345".utf8), item)], hasHeader: true))
        return (keys, items)
    }

    func testCatalogStartsWithWritableWeChatAndQQ() {
        XCTAssertEqual(AppGlassCatalog.all.first?.id, "wechat")
        XCTAssertEqual(AppGlassCatalog.wechat.bundleID, "com.tencent.xin")
        XCTAssertEqual(AppGlassCatalog.wechat.support, .writable)
        XCTAssertEqual(AppGlassCatalog.qq.support, .writable)
        XCTAssertTrue(AppGlassCatalog.all.dropFirst(2)
            .allSatisfy { $0.support == .catalogOnly })
        XCTAssertEqual(Set(AppGlassCatalog.all.map(\.id)).count,
                       AppGlassCatalog.all.count)
    }

    func testEnableMissingKeyCreatesDedicatedItemAndKeepsSibling() throws {
        let cache = fixtureCache()
        let outcome = try WeChatExptEngine.write(
            key: key, value: "1", keyData: cache.keyData, itemData: cache.itemData)
        let state = try WeChatExptEngine.state(
            key: key, keyData: outcome.keyData, itemData: outcome.itemData)
        XCTAssertTrue(state.exists)
        XCTAssertTrue(state.isOn)
        // Dedicated synthetic item, never borrowed onto the donor.
        let numeric = try XCTUnwrap(UInt32(state.exptId ?? ""))
        XCTAssertGreaterThanOrEqual(numeric, WeChatExptEngine.syntheticExptIdBase)
        let sibling = try WeChatExptEngine.state(
            key: "clicfg_sibling", keyData: outcome.keyData, itemData: outcome.itemData)
        XCTAssertEqual(sibling.value, "keep")
    }

    func testRestoreOriginallyAbsentKeyRemovesOnlyThatKey() throws {
        let cache = fixtureCache()
        let enabled = try WeChatExptEngine.write(
            key: key, value: "1", keyData: cache.keyData, itemData: cache.itemData)
        let restored = try WeChatExptEngine.restore(
            key: key, exptId: nil, itemBytes: nil,
            keyData: enabled.keyData, itemData: enabled.itemData)
        let state = try WeChatExptEngine.state(
            key: key, keyData: restored.keyData, itemData: restored.itemData)
        XCTAssertFalse(state.exists)
        let sibling = try WeChatExptEngine.state(
            key: "clicfg_sibling", keyData: restored.keyData, itemData: restored.itemData)
        XCTAssertEqual(sibling.value, "keep")
    }

    func testDisableExistingKeyAndRestoreExactItem() throws {
        // Server-issued key already present with value "0".
        let originalItem = WeChatExptEngine.encodeItem(
            exptId: 777, key: key, value: "0")
        let keys = WeChatExptEngine.encodeContainer(.init(
            pairs: [(Data(key.utf8), Data("777".utf8))], hasHeader: true))
        let items = WeChatExptEngine.encodeContainer(.init(
            pairs: [(Data("777".utf8), originalItem)], hasHeader: true))

        let before = try WeChatExptEngine.state(
            key: key, keyData: keys, itemData: items)
        XCTAssertTrue(before.exists)
        XCTAssertFalse(before.isOn)

        let enabled = try WeChatExptEngine.write(
            key: key, value: "1", keyData: keys, itemData: items)
        XCTAssertTrue(try WeChatExptEngine.state(
            key: key, keyData: enabled.keyData, itemData: enabled.itemData).isOn)

        let restored = try WeChatExptEngine.restore(
            key: key, exptId: before.exptId, itemBytes: before.itemBytes,
            keyData: enabled.keyData, itemData: enabled.itemData)
        let after = try WeChatExptEngine.state(
            key: key, keyData: restored.keyData, itemData: restored.itemData)
        XCTAssertEqual(after.value, "0")
        XCTAssertEqual(after.itemBytes, originalItem)
    }

    func testEmptyCacheCreatesSyntheticItem() throws {
        let empty = WeChatExptEngine.encodeContainer(.init(pairs: [], hasHeader: true))
        let outcome = try WeChatExptEngine.write(
            key: key, value: "1", keyData: empty, itemData: empty)
        let state = try WeChatExptEngine.state(
            key: key, keyData: outcome.keyData, itemData: outcome.itemData)
        XCTAssertTrue(state.isOn)
        let numeric = try XCTUnwrap(UInt32(state.exptId ?? ""))
        XCTAssertGreaterThanOrEqual(numeric, WeChatExptEngine.syntheticExptIdBase)
    }

    func testMalformedContainerIsRefused() {
        XCTAssertThrowsError(try WeChatExptEngine.write(
            key: key, value: "1",
            keyData: Data([0xFF, 0xFF, 0xFF]), itemData: Data()))
    }

    func testDuplicateMappingsLastWinsAndWriteDedupes() throws {
        // PBCoder appends; WeChat decodes last-wins. A later
        // appended "0" must read as off, and re-enabling must
        // leave exactly one mapping, appended last.
        let onItem = WeChatExptEngine.encodeItem(
            exptId: WeChatExptEngine.syntheticExptIdBase, key: key, value: "1")
        let offItem = WeChatExptEngine.encodeItem(
            exptId: 999, key: key, value: "0")
        let keys = WeChatExptEngine.encodeContainer(.init(pairs: [
            (Data(key.utf8), Data(String(WeChatExptEngine.syntheticExptIdBase).utf8)),
            (Data(key.utf8), Data("999".utf8)),
        ], hasHeader: true))
        let items = WeChatExptEngine.encodeContainer(.init(pairs: [
            (Data(String(WeChatExptEngine.syntheticExptIdBase).utf8), onItem),
            (Data("999".utf8), offItem),
        ], hasHeader: true))
        XCTAssertFalse(try WeChatExptEngine.state(
            key: key, keyData: keys, itemData: items).isOn)

        let outcome = try WeChatExptEngine.write(
            key: key, value: "1", keyData: keys, itemData: items)
        let state = try WeChatExptEngine.state(
            key: key, keyData: outcome.keyData, itemData: outcome.itemData)
        XCTAssertTrue(state.isOn)
        let parsed = try WeChatExptEngine.parseContainer(outcome.keyData)
        XCTAssertEqual(parsed.pairs.filter { $0.0 == Data(key.utf8) }.count, 1)
        XCTAssertEqual(parsed.pairs.last?.0, Data(key.utf8))
    }

    func testWriteScrubsKeyFromPollutedDonorItem() throws {
        // Previous donor-borrowing build left our key inside a
        // server item; enabling must remove that copy.
        let donor = WeChatExptEngine.encodeItem(
            exptId: 12345, key: key, value: "1")
        let keys = WeChatExptEngine.encodeContainer(.init(
            pairs: [(Data(key.utf8), Data("12345".utf8))], hasHeader: true))
        let items = WeChatExptEngine.encodeContainer(.init(
            pairs: [(Data("12345".utf8), donor)], hasHeader: true))
        let outcome = try WeChatExptEngine.write(
            key: key, value: "1", keyData: keys, itemData: items)
        let parsedItems = try WeChatExptEngine.parseContainer(outcome.itemData)
        let donorAfter = try XCTUnwrap(
            parsedItems.pairs.last(where: { $0.0 == Data("12345".utf8) })?.1)
        XCTAssertNil(WeChatExptEngine.argsDictionary(ofItem: donorAfter)[key])
        XCTAssertTrue(try WeChatExptEngine.state(
            key: key, keyData: outcome.keyData, itemData: outcome.itemData).isOn)
    }

    func testWiringResolvesHomeEntry() {
        XCTAssertEqual(AuroraDestination.resolve("page.appGlass"),
                       .official(.appGlass))
        XCTAssertNotNil(FeatureCatalog.pageItems.first { $0.id == "page.appGlass" })
        XCTAssertNotNil(LilaFeatureRegistry.feature(id: "page.appGlass"))
        XCTAssertTrue(LilaFeatureRegistry.search("微信液态玻璃")
            .contains { $0.id == "page.appGlass" })
    }
}
