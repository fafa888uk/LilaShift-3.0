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
        XCTAssertEqual(
            AppGlassCatalog.all.filter { $0.support == .writable }.map(\.id),
            ["wechat", "qq", "taobao", "xhs", "bilibili",
             "weibo", "x", "wecom", "douyin"])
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
        XCTAssertNotEqual(state.exptId, "12345")
        XCTAssertGreaterThanOrEqual(UInt32(state.exptId ?? "0") ?? 0,
                                    WeChatExptEngine.syntheticExptIdBase)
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

    // MARK: - QQ write failure classification (2026-12-21)

    func testQQPermissionDeniedTextRecognisesStrerrorWording() {
        // The shim/Darwin path reports strerror text, never the
        // symbolic errno names the old check looked for.
        XCTAssertTrue(AppGlassStore.isPermissionDeniedText(
            "Read/write failed: Operation not permitted (open)"))
        XCTAssertTrue(AppGlassStore.isPermissionDeniedText(
            "Permission denied (open)"))
        XCTAssertTrue(AppGlassStore.isPermissionDeniedText("EPERM"))
        XCTAssertFalse(AppGlassStore.isPermissionDeniedText(
            "No such file or directory (open)"))
        XCTAssertFalse(AppGlassStore.isPermissionDeniedText(
            "No space left on device (write)"))
    }

    func testQQPlistSemanticMatchIgnoresNormalisation() throws {
        // cfprefsd may reorder keys and add its own between
        // write and read-back; only our switch keys are checked.
        let data = try PropertyListSerialization.data(
            fromPropertyList: [
                "qq_liquid_glass_enabled_10001": true,
                "cfprefsd_added_key": "x",
                "unrelated": 42,
            ], format: .binary, options: 0)
        XCTAssertTrue(AppGlassStore.qqPlistMatches(
            data,
            expected: ["qq_liquid_glass_enabled_10001": NSNumber(value: true)],
            absentKeys: ["qq_liquid_glass_enabled_10002"]))
        XCTAssertFalse(AppGlassStore.qqPlistMatches(
            data,
            expected: ["qq_liquid_glass_enabled_10001": NSNumber(value: false)],
            absentKeys: []))
        XCTAssertFalse(AppGlassStore.qqPlistMatches(
            data, expected: [:],
            absentKeys: ["qq_liquid_glass_enabled_10001"]))
        XCTAssertFalse(AppGlassStore.qqPlistMatches(
            Data([0xFF, 0xFF]), expected: [:], absentKeys: []))
    }

    func testQQBackupAndStageErrorsAreDistinct() {
        // Language-agnostic: copy follows the selected language,
        // so assert on the invariant detail and on the absence
        // of token wording in either language.
        let backup = AppGlassError.backupFailed(
            app: "QQ", detail: "createFile state.plist")
        XCTAssertTrue(backup.errorDescription?
            .contains("createFile state.plist") == true)
        XCTAssertFalse(backup.errorDescription?.contains("令牌") == true)
        XCTAssertFalse(backup.errorDescription?
            .lowercased().contains("token") == true)
        let stage = AppGlassError.writeStageFailed(
            app: "QQ", stage: "open prefs file (permission denied)",
            detail: "Operation not permitted (open)")
        XCTAssertTrue(stage.errorDescription?
            .contains("open prefs file (permission denied)") == true)
        XCTAssertTrue(stage.errorDescription?
            .contains("Operation not permitted (open)") == true)
    }

    func testQQBackupRecordWithAbsentKeysSerialises() throws {
        // Regression (2026-12-22 device): absent keys were
        // stored as NSNull, which Cocoa plist serialization
        // cannot encode, so backup always threw and QQ glass
        // could never enable. The record must round-trip.
        let record = AppGlassStore.qqBackupRecord(
            dict: ["qq_liquid_glass_enabled_10001": NSNumber(value: true)],
            uins: ["10001", "10002", "10003"])
        let data = try PropertyListSerialization.data(
            fromPropertyList: record, format: .binary, options: 0)
        let decoded = try XCTUnwrap(PropertyListSerialization.propertyList(
            from: data, options: [], format: nil) as? [String: Any])
        let plan = AppGlassStore.qqBackupRestorePlan(record: decoded)
        XCTAssertEqual(
            (plan.assignments["qq_liquid_glass_enabled_10001"] as? NSNumber)?.boolValue,
            true)
        XCTAssertEqual(Set(plan.absentKeys), [
            "qq_liquid_glass_enabled_10002",
            "qq_liquid_glass_enabled_10003",
        ])
        // All-absent (the exact device shape) also serialises.
        let empty = AppGlassStore.qqBackupRecord(dict: [:], uins: ["10001"])
        XCTAssertNoThrow(try PropertyListSerialization.data(
            fromPropertyList: empty, format: .binary, options: 0))
    }

    func testQQBackupRestorePlanReadsLegacyFlatRecord() {
        let plan = AppGlassStore.qqBackupRestorePlan(record: [
            "qq_liquid_glass_enabled_10001": NSNumber(value: false),
            "qq_liquid_glass_enabled_10002": NSNull(),
        ])
        XCTAssertEqual(
            (plan.assignments["qq_liquid_glass_enabled_10001"] as? NSNumber)?.boolValue,
            false)
        XCTAssertEqual(plan.absentKeys, ["qq_liquid_glass_enabled_10002"])
    }

    func testBackupErrorDetailNamesStageAndCode() {
        let error = NSError(domain: NSCocoaErrorDomain, code: 512)
        let detail = AppGlassStore.backupErrorDetail(
            stage: "序列化备份记录", error: error)
        XCTAssertTrue(detail.contains("序列化备份记录"))
        XCTAssertTrue(detail.contains("512"))
        // Never the system-localised sentence (surfaced in
        // Traditional Chinese on device).
        XCTAssertFalse(detail.contains("無法"))
        XCTAssertFalse(detail.contains("資料"))
    }

    func testWiringResolvesHomeEntry() {
        XCTAssertEqual(AuroraDestination.resolve("page.appGlass"),
                       .official(.appGlass))
        XCTAssertNotNil(FeatureCatalog.pageItems.first { $0.id == "page.appGlass" })
        XCTAssertNotNil(LilaFeatureRegistry.feature(id: "page.appGlass"))
        XCTAssertTrue(LilaFeatureRegistry.search("微信液态玻璃")
            .contains { $0.id == "page.appGlass" })
    }
    // MARK: - Douyin probe helpers (read-only)

    func testDouyinProbePatternMatching() {
        for key in ["ttk_liquid_glass_enabled", "ios26_tab_bar_redesign",
                    "solarium_capsule", "floatingTabbar", "TUX_glass"] {
            XCTAssertTrue(AppGlassStore.douyinKeyMatchesProbe(key), key)
        }
        for key in ["user_id", "experiment_bucket", "theme_name"] {
            XCTAssertFalse(AppGlassStore.douyinKeyMatchesProbe(key), key)
        }
        XCTAssertEqual(AppGlassStore.probeQuotedIdentifier("a\"b"), "\"a\"\"b\"")
    }

    func testDouyinProbeValueSummaryDesensitisesStrings() {
        let secret = "a-very-long-secret-token-value-that-must-not-print"
        let summary = AppGlassStore.probeValueSummary(foundationValue: secret)
        XCTAssertFalse(summary.contains(secret))
        XCTAssertTrue(summary.contains("text len=\(secret.utf8.count)"))
        XCTAssertTrue(summary.contains("sha256="))
    }

    func testDouyinProbeJSONSummaryListsSubkeysAndScalarValues() {
        let json = "{\"glass_enabled\":true,\"tabbar_style\":2,"
            + "\"note\":\"another-long-string-that-must-not-print\"}"
        let cell = AppGlassStore.DouyinProbeCell(
            typeName: "text", text: json, integer: nil, data: Data(json.utf8))
        let summary = AppGlassStore.probeValueSummary(cell)
        XCTAssertTrue(summary.contains("glass_enabled=bool:true"), summary)
        XCTAssertTrue(summary.contains("tabbar_style=number:2"), summary)
        XCTAssertTrue(summary.contains("note=text(len="), summary)
        XCTAssertFalse(summary.contains("another-long-string"), summary)
    }

    func testDouyinProbePlistSummaryListsSubkeys() throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["liquid_glass": true, "capsule_count": 3],
            format: .binary, options: 0)
        let cell = AppGlassStore.DouyinProbeCell(
            typeName: "blob", text: nil, integer: nil, data: data)
        let summary = AppGlassStore.probeValueSummary(cell)
        XCTAssertTrue(summary.contains("blob len=\(data.count)"), summary)
        XCTAssertTrue(summary.contains("liquid_glass=bool:true"), summary)
        XCTAssertTrue(summary.contains("capsule_count=number:3"), summary)
    }

    // MARK: - Douyin writer (AWEStorage experiment blocks)

    private func douyinArchivedBlock(_ dict: [String: Any]) throws -> Data {
        try NSKeyedArchiver.archivedData(
            withRootObject: dict as NSDictionary, requiringSecureCoding: false)
    }

    func testDouyinGlassKeyCatalogue() {
        XCTAssertEqual(AppGlassStore.douyinGlassKeys.count, 30)
        XCTAssertEqual(Set(AppGlassStore.douyinGlassKeys).count, 30)
        XCTAssertTrue(AppGlassStore.douyinGlassKeys.contains(AppGlassStore.douyinMasterKey))
        XCTAssertEqual(AppGlassStore.douyinStorageRows.count, 4)
        XCTAssertEqual(AppGlassCatalog.douyin.support, .writable)
    }

    func testDouyinPatchBlockEnablesAndRemovesKeys() throws {
        let original = try douyinArchivedBlock(["existing_key": NSNumber(value: 7)])
        let enabled = try XCTUnwrap(AppGlassStore.douyinPatchBlock(original, enabled: true))
        let enabledDict = try XCTUnwrap(
            (try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(enabled)) as? NSDictionary)
        for key in AppGlassStore.douyinGlassKeys {
            XCTAssertEqual((enabledDict[key] as? NSNumber)?.boolValue, true, key)
        }
        XCTAssertEqual((enabledDict["existing_key"] as? NSNumber)?.intValue, 7)

        let disabled = try XCTUnwrap(AppGlassStore.douyinPatchBlock(enabled, enabled: false))
        let disabledDict = try XCTUnwrap(
            (try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(disabled)) as? NSDictionary)
        for key in AppGlassStore.douyinGlassKeys {
            XCTAssertNil(disabledDict[key], key)
        }
        XCTAssertEqual((disabledDict["existing_key"] as? NSNumber)?.intValue, 7)
    }

    func testDouyinPatchBlockRejectsForeignData() {
        XCTAssertNil(AppGlassStore.douyinPatchBlock(Data("not a block".utf8), enabled: true))
        XCTAssertNil(AppGlassStore.douyinPatchBlock(Data(), enabled: true))
    }

    // MARK: - Snappy decoder (Douyin probe v4)

    /// Fixtures below were produced by an independent
    /// reference encoder written from the Snappy format
    /// specification (and cross-checked against a reference
    /// decoder), so they pin the format, not this decoder's
    /// own behaviour.
    private func snappyHex(_ hex: String) -> [UInt8] {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        return bytes
    }

    private let snappyPlainText =
        "ttk_tabbar_liquid_glass_enabled and some repeated repeated repeated data"

    /// Literal-only block carrying `snappyPlainText`.
    private var snappyLiteralBlock: [UInt8] {
        snappyHex("48f04774746b5f7461626261725f6c69717569645f676c6173735f"
            + "656e61626c656420616e6420736f6d6520726570656174656420726570"
            + "65617465642072657065617465642064617461")
    }

    func testSnappyCRC32CKnownVector() {
        XCTAssertEqual(
            AppGlassSnappy.crc32c([UInt8]("123456789".utf8)), 0xe306_9283)
        XCTAssertEqual(
            AppGlassSnappy.unmaskCRC(AppGlassSnappy.maskCRC(0xdead_beef)),
            0xdead_beef)
    }

    func testSnappyLiteralOnlyBlock() throws {
        let block = try XCTUnwrap(AppGlassSnappy.decompressBlock(
            snappyLiteralBlock, start: 0, maxOutput: 1 << 20))
        XCTAssertEqual(String(decoding: block.output, as: UTF8.self), snappyPlainText)
        XCTAssertEqual(block.consumed, snappyLiteralBlock.count)
        XCTAssertEqual(
            AppGlassSnappy.declaredLength(snappyLiteralBlock, start: 0),
            snappyPlainText.utf8.count)
    }

    func testSnappyCopyBlocks() throws {
        // literal "abcd" + copy-1 (offset 4, length 8) +
        // literal "XYZ" + copy-2 (offset 15, length 3).
        let mixed = try XCTUnwrap(AppGlassSnappy.decompressBlock(
            snappyHex("120c6162636411040858595a0a0f00"),
            start: 0, maxOutput: 1 << 20))
        XCTAssertEqual(
            String(decoding: mixed.output, as: UTF8.self), "abcdabcdabcdXYZabc")
        // literal "hello " + copy-4 (offset 6, length 5).
        let copy4 = try XCTUnwrap(AppGlassSnappy.decompressBlock(
            snappyHex("0b1468656c6c6f201306000000"),
            start: 0, maxOutput: 1 << 20))
        XCTAssertEqual(String(decoding: copy4.output, as: UTF8.self), "hello hello")
    }

    func testSnappyEmbeddedBlockAtOffset() throws {
        let bytes = [0xde, 0xad, 0xbe, 0xef] + snappyLiteralBlock + [0x00, 0x11]
        let block = try XCTUnwrap(AppGlassSnappy.decompressBlock(
            bytes, start: 4, maxOutput: 1 << 20))
        XCTAssertEqual(String(decoding: block.output, as: UTF8.self), snappyPlainText)
        XCTAssertEqual(block.consumed, snappyLiteralBlock.count)
    }

    func testSnappyRejectsInvalidStreams() {
        XCTAssertNil(AppGlassSnappy.decompressBlock(
            [0xff, 0xff, 0xff, 0xff, 0xff, 0xff], start: 0, maxOutput: 1 << 20))
        XCTAssertNil(AppGlassSnappy.decompressBlock(
            [0x05, 0x00, 0xff], start: 0, maxOutput: 1 << 20))
        // Declared length over the caller's cap.
        XCTAssertNil(AppGlassSnappy.decompressBlock(
            snappyLiteralBlock, start: 0, maxOutput: 4))
        // Truncated literal body.
        XCTAssertNil(AppGlassSnappy.decompressBlock(
            Array(snappyLiteralBlock.prefix(10)), start: 0, maxOutput: 1 << 20))
        XCTAssertNil(AppGlassSnappy.declaredLength(
            [0xff, 0xff, 0xff, 0xff, 0xff, 0xff], start: 0))
    }

    func testSnappyFramedStream() throws {
        let framed = snappyHex(
            "ff060000734e61507059"
            + "004f0000f90fb98b"
            + "48f04774746b5f7461626261725f6c69717569645f676c6173735f"
            + "656e61626c656420616e6420736f6d6520726570656174656420726570"
            + "65617465642072657065617465642064617461")
        XCTAssertTrue(AppGlassSnappy.isFramedStream(framed, start: 0))
        XCTAssertFalse(AppGlassSnappy.isFramedStream(snappyLiteralBlock, start: 0))
        let chunks = try XCTUnwrap(AppGlassSnappy.parseFramed(
            framed, start: 0, maxOutputPerChunk: 1 << 20))
        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks[0].type, 0x00)
        XCTAssertEqual(chunks[0].note, "crc ok")
        XCTAssertEqual(
            String(decoding: try XCTUnwrap(chunks[0].output), as: UTF8.self),
            snappyPlainText)
    }
}
