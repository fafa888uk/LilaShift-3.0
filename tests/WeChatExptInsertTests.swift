// SPDX-License-Identifier: GPL-3.0-only
// Tests for the WeChat mmexpt insert path (checklist item 1a):
// accounts the experiment never reached have no key in the cache
// at all, so a dedicated append-only insert — separate from the
// regular write path — creates the entry, and a field-by-field
// verification proves nothing pre-existing moved.
import Foundation
import XCTest
@testable import GestaltX

final class WeChatExptInsertTests: XCTestCase {
    private let key = WeChatExptEngine.liquidGlassKey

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

    func testInsertAppendsNewEntryAndKeepsExistingPairs() throws {
        let fixture = fixtureCache()
        let outcome = try WeChatExptEngine.insert(
            key: key, value: "1", keyData: fixture.keyData, itemData: fixture.itemData)
        XCTAssertEqual(outcome.strategy, "inserted new item")
        let state = try WeChatExptEngine.state(
            key: key, keyData: outcome.keyData, itemData: outcome.itemData)
        XCTAssertTrue(state.exists)
        XCTAssertEqual(state.value, "1")
        XCTAssertEqual(state.exptId, String(WeChatExptEngine.insertExptId))
        // The pre-existing sibling experiment is untouched.
        let sibling = try WeChatExptEngine.state(
            key: "clicfg_sibling", keyData: outcome.keyData, itemData: outcome.itemData)
        XCTAssertEqual(sibling.value, "keep")
        XCTAssertEqual(
            WeChatExptEngine.verifyInsertion(
                key: key, value: "1",
                beforeKeyData: fixture.keyData, beforeItemData: fixture.itemData,
                afterKeyData: outcome.keyData, afterItemData: outcome.itemData),
            [])
    }

    func testInsertIntoEmptyContainersCreatesBothFiles() throws {
        let outcome = try WeChatExptEngine.insert(
            key: key, value: "1", keyData: Data(), itemData: Data())
        let state = try WeChatExptEngine.state(
            key: key, keyData: outcome.keyData, itemData: outcome.itemData)
        XCTAssertTrue(state.isOn)
        XCTAssertEqual(
            WeChatExptEngine.verifyInsertion(
                key: key, value: "1",
                beforeKeyData: Data(), beforeItemData: Data(),
                afterKeyData: outcome.keyData, afterItemData: outcome.itemData),
            [])
    }

    func testInsertRefusesExistingKey() throws {
        let fixture = fixtureCache()
        let first = try WeChatExptEngine.insert(
            key: key, value: "1", keyData: fixture.keyData, itemData: fixture.itemData)
        XCTAssertThrowsError(try WeChatExptEngine.insert(
            key: key, value: "1", keyData: first.keyData, itemData: first.itemData)) { error in
            XCTAssertEqual(error as? WeChatExptError, .alreadyPresent(key))
        }
    }

    func testInsertRefusesMalformedArchive() {
        let garbage = Data([0xFF, 0xFF, 0xFF, 0xFF, 0x01])
        XCTAssertThrowsError(try WeChatExptEngine.insert(
            key: key, value: "1", keyData: garbage, itemData: Data()))
        XCTAssertThrowsError(try WeChatExptEngine.insert(
            key: key, value: "1", keyData: Data(), itemData: garbage))
    }

    func testInsertedItemIsReadyAndMatchesMapping() throws {
        let fixture = fixtureCache()
        let outcome = try WeChatExptEngine.insert(
            key: key, value: "1", keyData: fixture.keyData, itemData: fixture.itemData)
        let state = try WeChatExptEngine.state(
            key: key, keyData: outcome.keyData, itemData: outcome.itemData)
        let inspection = try XCTUnwrap(state.itemBytes.flatMap { WeChatExptEngine.inspectItem($0) })
        XCTAssertEqual(inspection.exptId, UInt64(WeChatExptEngine.insertExptId))
        XCTAssertEqual(inspection.startTimeSec, 0)
        XCTAssertEqual(inspection.endTimeSec, 0)
        XCTAssertEqual(inspection.args[key], "1")
    }

    func testVerifyInsertionDetectsTampering() throws {
        let fixture = fixtureCache()
        let outcome = try WeChatExptEngine.insert(
            key: key, value: "1", keyData: fixture.keyData, itemData: fixture.itemData)
        // Rewriting the sibling's value after the insert must be caught.
        let tampered = try WeChatExptEngine.write(
            key: "clicfg_sibling", value: "changed",
            keyData: outcome.keyData, itemData: outcome.itemData)
        XCTAssertFalse(WeChatExptEngine.verifyInsertion(
            key: key, value: "1",
            beforeKeyData: fixture.keyData, beforeItemData: fixture.itemData,
            afterKeyData: tampered.keyData, afterItemData: tampered.itemData).isEmpty)
    }
}
