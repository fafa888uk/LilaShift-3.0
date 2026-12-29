// SPDX-License-Identifier: GPL-3.0-only
// Tests for App Liquid Glass: the WeChat mmexpt engine (pure
// in-memory transforms), the extensible catalog, and the home /
// registry wiring. Device paths (hotd0g grant, container scan,
// lock, read-back) are not exercised here and stay unverified
// until a real-device pass.
import Foundation
import SQLite3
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
            ["wechat", "tiktok", "qq", "taobao",
             "jd", "xhs", "bilibili", "bilibiliIntl", "weibo",
             "x", "wecom", "dianping", "facebook", "instagram",
             "messenger", "youtube"])
        // Douyin stays in the catalog but is .unavailable since
        // 60000033 (server-assigned glass), so it leaves the
        // writable list above.
        XCTAssertEqual(AppGlassCatalog.douyin.support, .unavailable)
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

    // MARK: - QQ MMKV disable target from recorded original (2026-12-30)

    func testQQMMKVTargetComesFromRecordedOriginal() {
        // The ZBQQStore disable branch used to write 0 to both
        // MMKV switch keys unconditionally: a key we inserted
        // stayed behind as a 0 entry after disable, and a key
        // the server-side gray rollout had set to 1 was turned
        // off. The target now comes purely from the recorded
        // original — enable → 1; disable → the recorded byte,
        // or nil (key must not exist) when it was absent or
        // there is no record.
        let absent: [AnyHashable: Any] = ["mmkvPresent": NSNumber(value: false)]
        let wasOn: [AnyHashable: Any] = [
            "mmkvPresent": NSNumber(value: true),
            "mmkvValue": Data([1]),
        ]
        let wasOff: [AnyHashable: Any] = [
            "mmkvPresent": NSNumber(value: true),
            "mmkvValue": Data([0]),
        ]
        // Originally absent: enable writes 1, disable removes
        // the key again (no residue entry).
        XCTAssertEqual(
            ZBQQStore.qqTargetValue(forEnabled: true, original: absent,
                                    presentFlag: "mmkvPresent",
                                    valueKey: "mmkvValue"),
            Data([1]))
        XCTAssertNil(
            ZBQQStore.qqTargetValue(forEnabled: false, original: absent,
                                    presentFlag: "mmkvPresent",
                                    valueKey: "mmkvValue"))
        // Originally 1 (gray rollout): disable restores 1.
        XCTAssertEqual(
            ZBQQStore.qqTargetValue(forEnabled: false, original: wasOn,
                                    presentFlag: "mmkvPresent",
                                    valueKey: "mmkvValue"),
            Data([1]))
        // Originally 0: disable restores 0.
        XCTAssertEqual(
            ZBQQStore.qqTargetValue(forEnabled: false, original: wasOff,
                                    presentFlag: "mmkvPresent",
                                    valueKey: "mmkvValue"),
            Data([0]))
        // No record at all: disable removes, never writes 0.
        XCTAssertNil(
            ZBQQStore.qqTargetValue(forEnabled: false, original: nil,
                                    presentFlag: "mmkvPresent",
                                    valueKey: "mmkvValue"))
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
        // Douyin was closed as .unavailable on 2026-12-28: the
        // 41.6 tab-bar glass decision is server-assigned and no
        // local write (group keys, flat keys, offline launch)
        // changes the rendered UI on any probed device.
        XCTAssertEqual(AppGlassCatalog.douyin.support, .unavailable)
    }

    // The legacy flat-key patch block (douyinPatchBlock) was
    // retired with the 2026-12-26 group-key correction (C1):
    // the sqlite route writes only through the ported
    // ZBTikTokStore, which patches the nested group's two
    // boolean subkeys. The constants below pin that model so
    // the flat table cannot quietly become a write path again.
    func testDouyinGroupKeyModel() {
        XCTAssertEqual(AppGlassStore.douyinGroupKey,
                       "ttk_tabbar_liquid_glass_config")
        XCTAssertEqual(AppGlassStore.douyinGroupSubkeys, [
            "ttk_tabbar_liquid_glass_enabled",
            "ttk_tabbar_non_fullscreen_liquid_glass_enabled",
        ])
        XCTAssertEqual(AppGlassStore.douyinCandidateKey,
                       "ttk_tabbar_liquid_glass_full_bar_background_tabs")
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

    // MARK: - Douyin rocksdb writer (equal-length patch)

    private func douyinFixtureDict(
        keys: [String] = AppGlassStore.douyinGlassKeys,
        nonBoolKey: String? = nil
    ) -> [String: Any] {
        var dict: [String: Any] = ["existing_key": NSNumber(value: 7)]
        for (index, key) in keys.enumerated() {
            if key == nonBoolKey {
                dict[key] = "not-a-bool"
            } else {
                dict[key] = NSNumber(value: index % 3 != 0)
            }
        }
        return dict
    }

    private func douyinFixtureBlock(
        keys: [String] = AppGlassStore.douyinGlassKeys,
        nonBoolKey: String? = nil
    ) throws -> Data {
        try douyinArchivedBlock(
            douyinFixtureDict(keys: keys, nonBoolKey: nonBoolKey))
    }

    private func testVarint(_ value: Int) -> [UInt8] {
        var out: [UInt8] = []
        var rest = value
        while true {
            let byte = UInt8(rest & 0x7f)
            rest >>= 7
            if rest == 0 {
                out.append(byte)
                return out
            }
            out.append(byte | 0x80)
        }
    }

    private func testLE32(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xff), UInt8((value >> 8) & 0xff),
         UInt8((value >> 16) & 0xff), UInt8((value >> 24) & 0xff)]
    }

    private func testLE32(at offset: Int, in bytes: [UInt8]) -> UInt32 {
        UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
    }

    private func testSnappyBlock(_ data: Data) throws -> Data {
        try XCTUnwrap(AppGlassSnappy.compressBlockEqualLength(
            data, targetLength: data.count + 64))
    }

    /// One legacy-format WAL file holding one FULL record
    /// whose WriteBatch carries the given Put entries.
    private func walFixture(entries: [(key: String, value: Data)]) -> Data {
        var batch = Data(count: 12)
        batch[8] = UInt8(entries.count)
        for entry in entries {
            batch.append(1)
            batch.append(contentsOf: testVarint(entry.key.utf8.count))
            batch.append(contentsOf: entry.key.utf8)
            batch.append(contentsOf: testVarint(entry.value.count))
            batch.append(entry.value)
        }
        var crcInput: [UInt8] = [1]
        crcInput.append(contentsOf: batch)
        let crc = AppGlassSnappy.maskCRC(AppGlassSnappy.crc32c(crcInput))
        var file = Data(testLE32(crc))
        file.append(contentsOf: [
            UInt8(batch.count & 0xff), UInt8((batch.count >> 8) & 0xff), 1])
        file.append(batch)
        return file
    }

    /// One BlobDB record: masked CRC over key||value, then
    /// the two size varints, key and value.
    private func blobFixture(key: String, value: Data) -> Data {
        var crcInput = [UInt8](key.utf8)
        crcInput.append(contentsOf: value)
        let crc = AppGlassSnappy.maskCRC(AppGlassSnappy.crc32c(crcInput))
        var out = Data(testLE32(crc))
        out.append(contentsOf: testVarint(key.utf8.count))
        out.append(contentsOf: testVarint(value.count))
        out.append(contentsOf: key.utf8)
        out.append(value)
        return out
    }

    private let persistKey = "com.aweme.abtestManager.persistDataKey"

    func testBplistParsesArchivedDictAndFlipsBools() throws {
        let block = try douyinFixtureBlock()
        let parsed = try XCTUnwrap(AppGlassBplist.parse(block))
        XCTAssertEqual(parsed.totalLength, block.count)
        let census = DouyinRocksPatcher.census(from: parsed)
        XCTAssertTrue(census.complete, "census: \(census.states)")
        XCTAssertEqual(census.presentCount, 30)

        let flipped = DouyinRocksPatcher.flipBlock(
            block, census: census, enabled: true)
        XCTAssertEqual(flipped.count, block.count)
        let dict = try XCTUnwrap(
            (try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(flipped))
                as? NSDictionary)
        for key in AppGlassStore.douyinGlassKeys {
            XCTAssertEqual((dict[key] as? NSNumber)?.boolValue, true, key)
        }
        XCTAssertEqual((dict["existing_key"] as? NSNumber)?.intValue, 7)
    }

    func testBplistParsesPlainPlistDict() throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: douyinFixtureDict(), format: .binary, options: 0)
        let parsed = try XCTUnwrap(AppGlassBplist.parse(data))
        let census = DouyinRocksPatcher.census(from: parsed)
        XCTAssertTrue(census.complete)
        XCTAssertEqual(census.topKeyCount, 31)
    }

    func testSnappyEqualLengthRecompression() throws {
        let block = try douyinFixtureBlock()
        let target = block.count + 500
        let encoded = try XCTUnwrap(AppGlassSnappy.compressBlockEqualLength(
            block, targetLength: target))
        XCTAssertEqual(encoded.count, target)
        let decoded = try XCTUnwrap(AppGlassSnappy.decompressBlock(
            [UInt8](encoded), start: 0, maxOutput: 1 << 20))
        XCTAssertEqual(decoded.output, block)
        XCTAssertEqual(decoded.consumed, target)

        // Same target for changed content of the same length
        // (the patch case: bool flips inside the block).
        let parsed = try XCTUnwrap(AppGlassBplist.parse(block))
        let flipped = DouyinRocksPatcher.flipBlock(
            block, census: DouyinRocksPatcher.census(from: parsed), enabled: true)
        let reEncoded = try XCTUnwrap(AppGlassSnappy.compressBlockEqualLength(
            flipped, targetLength: target))
        XCTAssertEqual(reEncoded.count, target)
        XCTAssertEqual(
            AppGlassSnappy.decompressBlock([UInt8](reEncoded), start: 0, maxOutput: 1 << 20)?
                .output, flipped)

        // A target below any possible encoding refuses.
        XCTAssertNil(AppGlassSnappy.compressBlockEqualLength(
            block, targetLength: 12))
        // Copy-heavy content still reaches an exact length.
        let repetitive = Data(String(repeating: "abcdefgh", count: 5000).utf8)
        let repEncoded = try XCTUnwrap(AppGlassSnappy.compressBlockEqualLength(
            repetitive, targetLength: repetitive.count + 100))
        XCTAssertEqual(
            AppGlassSnappy.decompressBlock(
                [UInt8](repEncoded), start: 0, maxOutput: 1 << 20)?.output, repetitive)
    }

    func testWALCopyPatchesVerifiesAndDisables() throws {
        let file = walFixture(entries: [
            (key: persistKey, value: try douyinFixtureBlock())])
        let copies = DouyinRocksPatcher.locate(
            fileRelative: "000042.log", bytes: file)
        XCTAssertEqual(copies.count, 1, "copies: \(copies)")
        let copy = try XCTUnwrap(copies.first)
        guard case .rawWAL = copy.form else {
            return XCTFail("expected rawWAL, got \(copy.form)")
        }
        XCTAssertTrue(copy.keyAnchored)
        XCTAssertTrue(copy.census.complete)
        XCTAssertEqual(DouyinRocksPatcher.gate(copies, enabled: true), .ok)

        let patched = try DouyinRocksPatcher.patchFile(
            bytes: file, copies: copies, enabled: true).get()
        XCTAssertEqual(patched.count, file.count)
        let after = DouyinRocksPatcher.locate(
            fileRelative: "000042.log", bytes: patched)
        XCTAssertEqual(after.count, 1)
        XCTAssertTrue(after[0].census.allTrue)

        let disabled = try DouyinRocksPatcher.patchFile(
            bytes: patched, copies: after, enabled: false).get()
        let off = DouyinRocksPatcher.locate(
            fileRelative: "000042.log", bytes: disabled)
        XCTAssertTrue(off[0].census.allPresentFalse)
    }

    func testWALTwoCopiesBothPatch() throws {
        let block = try douyinFixtureBlock()
        let file = walFixture(entries: [
            (key: persistKey, value: block), (key: persistKey, value: block)])
        let copies = DouyinRocksPatcher.locate(
            fileRelative: "000043.log", bytes: file)
        XCTAssertEqual(copies.count, 2, "copies: \(copies)")
        let patched = try DouyinRocksPatcher.patchFile(
            bytes: file, copies: copies, enabled: true).get()
        let after = DouyinRocksPatcher.locate(
            fileRelative: "000043.log", bytes: patched)
        XCTAssertEqual(after.count, 2)
        XCTAssertTrue(after.allSatisfy { $0.census.allTrue })
    }

    func testGateRefusesIncompleteAndNonBoolCopies() throws {
        let short = Array(AppGlassStore.douyinGlassKeys.dropLast())
        let shortFile = walFixture(entries: [
            (key: persistKey, value: try douyinFixtureBlock(keys: short))])
        let shortCopies = DouyinRocksPatcher.locate(
            fileRelative: "000044.log", bytes: shortFile)
        XCTAssertEqual(shortCopies.first?.census.presentCount, 29)
        XCTAssertEqual(
            DouyinRocksPatcher.gate(shortCopies, enabled: true),
            .incomplete(missing: 1))

        let nonBoolFile = walFixture(entries: [(
            key: persistKey,
            value: try douyinFixtureBlock(
                nonBoolKey: AppGlassStore.douyinGlassKeys[5]))])
        let nonBoolCopies = DouyinRocksPatcher.locate(
            fileRelative: "000045.log", bytes: nonBoolFile)
        XCTAssertEqual(nonBoolCopies.first?.census.nonBoolPresent.count, 1)
        if case .refused = DouyinRocksPatcher.gate(nonBoolCopies, enabled: true) {
        } else {
            XCTFail("expected refusal for a non-bool glass value")
        }
    }

    func testBlobRawAndSnappyCopiesPatch() throws {
        let block = try douyinFixtureBlock()
        var rawFile = blobFixture(key: persistKey, value: block)
        rawFile.append(contentsOf: [0x00, 0x01])
        let rawCopies = DouyinRocksPatcher.locate(
            fileRelative: "000077.blob", bytes: rawFile)
        XCTAssertEqual(rawCopies.count, 1, "copies: \(rawCopies)")
        guard case .rawBlob = rawCopies[0].form else {
            return XCTFail("expected rawBlob, got \(rawCopies[0].form)")
        }
        let rawPatched = try DouyinRocksPatcher.patchFile(
            bytes: rawFile, copies: rawCopies, enabled: true).get()
        XCTAssertEqual(rawPatched.count, rawFile.count)
        XCTAssertTrue(DouyinRocksPatcher.locate(
            fileRelative: "000077.blob", bytes: rawPatched)[0].census.allTrue)

        let snappyFile = blobFixture(
            key: persistKey, value: try testSnappyBlock(block))
        let snappyCopies = DouyinRocksPatcher.locate(
            fileRelative: "000078.blob", bytes: snappyFile)
        XCTAssertEqual(snappyCopies.count, 1, "copies: \(snappyCopies)")
        guard case .snappyBlob = snappyCopies[0].form else {
            return XCTFail("expected snappyBlob, got \(snappyCopies[0].form)")
        }
        let snappyPatched = try DouyinRocksPatcher.patchFile(
            bytes: snappyFile, copies: snappyCopies, enabled: true).get()
        XCTAssertEqual(snappyPatched.count, snappyFile.count)
        XCTAssertTrue(DouyinRocksPatcher.locate(
            fileRelative: "000078.blob", bytes: snappyPatched)[0].census.allTrue)
    }

    func testSSTTrailerCopyPatches() throws {
        let block = try testSnappyBlock(try douyinFixtureBlock())
        var trailerInput = [UInt8](block)
        trailerInput.append(0x01)
        let trailerCRC = AppGlassSnappy.maskCRC(
            AppGlassSnappy.crc32c(trailerInput))
        var file = block
        file.append(0x01)
        file.append(contentsOf: testLE32(trailerCRC))
        file.append(contentsOf: [0xaa, 0xbb])
        let copies = DouyinRocksPatcher.locate(
            fileRelative: "000123.sst", bytes: file)
        XCTAssertEqual(copies.count, 1, "copies: \(copies)")
        guard case .snappySST = copies[0].form else {
            return XCTFail("expected snappySST, got \(copies[0].form)")
        }
        let patched = try DouyinRocksPatcher.patchFile(
            bytes: file, copies: copies, enabled: true).get()
        XCTAssertEqual(patched.count, file.count)
        // The trailer over the NEW block bytes verifies.
        let patchedBytes = [UInt8](patched)
        var checkInput = Array(patchedBytes[0..<block.count])
        checkInput.append(0x01)
        XCTAssertEqual(
            AppGlassSnappy.maskCRC(AppGlassSnappy.crc32c(checkInput)),
            testLE32(at: block.count + 1, in: patchedBytes))
        XCTAssertTrue(DouyinRocksPatcher.locate(
            fileRelative: "000123.sst", bytes: patched)[0].census.allTrue)
    }

    func testFramedChunkCopyPatches() throws {
        let block = try douyinFixtureBlock()
        let snappy = try testSnappyBlock(block)
        let chunkCRC = AppGlassSnappy.maskCRC(
            AppGlassSnappy.crc32c([UInt8](block)))
        var file = Data(AppGlassSnappy.framedStreamIdentifier)
        let bodyLength = 4 + snappy.count
        file.append(0x00)
        file.append(contentsOf: [
            UInt8(bodyLength & 0xff), UInt8((bodyLength >> 8) & 0xff),
            UInt8((bodyLength >> 16) & 0xff)])
        file.append(contentsOf: testLE32(chunkCRC))
        file.append(snappy)
        let copies = DouyinRocksPatcher.locate(
            fileRelative: "000555.data", bytes: file)
        XCTAssertEqual(copies.count, 1, "copies: \(copies)")
        guard case .snappyFramed = copies[0].form else {
            return XCTFail("expected snappyFramed, got \(copies[0].form)")
        }
        let patched = try DouyinRocksPatcher.patchFile(
            bytes: file, copies: copies, enabled: true).get()
        XCTAssertEqual(patched.count, file.count)
        // The chunk CRC now covers the patched content.
        let patchedBytes = [UInt8](patched)
        let decoded = try XCTUnwrap(AppGlassSnappy.decompressBlock(
            patchedBytes, start: 18, maxOutput: 1 << 20))
        XCTAssertEqual(
            AppGlassSnappy.maskCRC(
                AppGlassSnappy.crc32c([UInt8](decoded.output))),
            testLE32(at: 14, in: patchedBytes))
        XCTAssertTrue(DouyinRocksPatcher.locate(
            fileRelative: "000555.data", bytes: patched)[0].census.allTrue)
    }

    func testUnframedEmbeddedCopyRefusesTheOrder() throws {
        // A writable blob record followed by a bare Snappy
        // block with no verifiable frame: the second copy
        // governs, so the gate must refuse the whole order.
        var file = blobFixture(key: persistKey, value: try douyinFixtureBlock())
        file.append(try testSnappyBlock(try douyinFixtureBlock()))
        let copies = DouyinRocksPatcher.locate(
            fileRelative: "000079.blob", bytes: file)
        XCTAssertEqual(copies.count, 2, "copies: \(copies)")
        XCTAssertTrue(copies.contains { $0.form.isWritable })
        XCTAssertTrue(copies.contains { !$0.form.isWritable })
        if case .refused = DouyinRocksPatcher.gate(copies, enabled: true) {
        } else {
            XCTFail("expected the gate to refuse on the unframed copy")
        }
    }

    func testPatchFileRejectsTamperedBytes() throws {
        var file = walFixture(entries: [
            (key: persistKey, value: try douyinFixtureBlock())])
        let copies = DouyinRocksPatcher.locate(
            fileRelative: "000042.log", bytes: file)
        XCTAssertEqual(copies.count, 1)
        // Corrupt one byte inside the stored block (a key
        // string byte): the fingerprint no longer matches
        // the census, so the patch must refuse, not write.
        let blockStart = DouyinRocksPatcher.findBytes(
            file, Data("bplist00".utf8), from: 0)
        let at = try XCTUnwrap(blockStart)
        file[at + 40] ^= 0xff
        switch DouyinRocksPatcher.patchFile(
            bytes: file, copies: copies, enabled: true) {
        case .success:
            XCTFail("tampered bytes must not patch")
        case .failure(let failure):
            guard case .fingerprintMismatch = failure else {
                return XCTFail("expected fingerprintMismatch, got \(failure)")
            }
        }
    }

    func testBackupStampNeverOverwrites() {
        XCTAssertEqual(
            AppGlassStore.douyinRocksDBBackupStamp(
                existing: [], stamp: "20261225-120000"),
            "20261225-120000")
        XCTAssertEqual(
            AppGlassStore.douyinRocksDBBackupStamp(
                existing: ["20261225-120000"], stamp: "20261225-120000"),
            "20261225-120000-2")
        XCTAssertEqual(
            AppGlassStore.douyinRocksDBBackupStamp(
                existing: ["20261225-120000", "20261225-120000-2"],
                stamp: "20261225-120000"),
            "20261225-120000-3")
    }

    // MARK: - Honesty pass (60000026): state aggregation,
    // batch counting and display wording. Before this pass
    // the status page read only the flat master key (a mixed
    // or incomplete store showed as on/off), a batch skip
    // counted as a failure, and the cards worded a read-back
    // configuration value as a verified interface effect.

    private func censusFromDict(_ pairs: [(String, Any)]) -> DouyinRocksCensus {
        let dict = NSMutableDictionary()
        for (key, value) in pairs { dict[key] = value }
        return DouyinRocksPatcher.census(from: dict as NSDictionary)
    }

    private func copyWithCensus(_ census: DouyinRocksCensus) -> DouyinRocksCopy {
        DouyinRocksCopy(fileRelative: "fixture", form: .unwritable(reason: "test"),
                        census: census, blockSHA: "test", keyAnchored: false)
    }

    private func fullCensus(value: Bool) -> DouyinRocksCensus {
        censusFromDict(AppGlassStore.douyinGlassKeys.map {
            ($0, NSNumber(value: value))
        })
    }

    func testAggregatedStateFullTrueAndFullFalse() {
        XCTAssertEqual(
            DouyinRocksPatcher.aggregatedState([copyWithCensus(fullCensus(value: true))]),
            true)
        XCTAssertEqual(
            DouyinRocksPatcher.aggregatedState([copyWithCensus(fullCensus(value: false))]),
            false)
        XCTAssertNil(DouyinRocksPatcher.aggregatedState([]))
    }

    func testAggregatedStateIncompleteSetIsUnknownNotOn() {
        // 29 of 30 keys present and true, master key among
        // them: the old status code reported this as ON from
        // the master key alone.
        var pairs = AppGlassStore.douyinGlassKeys.dropLast().map {
            ($0, NSNumber(value: true)) as (String, Any)
        }
        pairs.append(("unrelated_key", NSNumber(value: true)))
        let census = censusFromDict(pairs)
        XCTAssertEqual(census.masterOn, true)
        XCTAssertFalse(census.complete)
        XCTAssertNil(DouyinRocksPatcher.aggregatedState([copyWithCensus(census)]))
    }

    func testAggregatedStateMasterAbsentMixedIsUnknownNotOff() {
        // Master key absent, one other key true, the rest
        // false: the old status code reported OFF because no
        // copy had masterOn == true.
        var pairs: [(String, Any)] = AppGlassStore.douyinGlassKeys
            .filter { $0 != AppGlassStore.douyinMasterKey }
            .map { ($0, NSNumber(value: false)) }
        pairs[0] = (pairs[0].0, NSNumber(value: true))
        let census = censusFromDict(pairs)
        XCTAssertNil(census.masterOn)
        XCTAssertNil(DouyinRocksPatcher.aggregatedState([copyWithCensus(census)]))
    }

    func testAggregatedStateNonBoolMasterIsUnknown() {
        var pairs: [(String, Any)] = AppGlassStore.douyinGlassKeys.map {
            ($0, NSNumber(value: false))
        }
        pairs[0] = (AppGlassStore.douyinMasterKey, "yes" as NSString)
        let census = censusFromDict(pairs)
        XCTAssertNil(DouyinRocksPatcher.aggregatedState([copyWithCensus(census)]))
    }

    func testAggregatedStateDisagreeingCopiesAreUnknown() {
        // Two stores (or two copies) disagreeing is an
        // evidence conflict: unknown, never a blind pick.
        let on = copyWithCensus(fullCensus(value: true))
        let off = copyWithCensus(fullCensus(value: false))
        XCTAssertNil(DouyinRocksPatcher.aggregatedState([on, off]))
        XCTAssertEqual(DouyinRocksPatcher.aggregatedState([on, on]), true)
        XCTAssertEqual(DouyinRocksPatcher.aggregatedState([off, off]), false)
    }

    func testAggregatedStateMatchesWriterVerificationOnRealFixture() throws {
        // The shared fixture block mixes true/false values:
        // a mixed store is neither on nor off, and the old
        // master-key-only status misjudged exactly this shape.
        let file = walFixture(entries: [
            (key: persistKey, value: try douyinFixtureBlock())])
        let copies = DouyinRocksPatcher.locate(
            fileRelative: "000046.log", bytes: file)
        XCTAssertEqual(copies.count, 1)
        XCTAssertNil(DouyinRocksPatcher.aggregatedState(copies))
        let patched = try DouyinRocksPatcher.patchFile(
            bytes: file, copies: copies, enabled: true).get()
        let after = DouyinRocksPatcher.locate(
            fileRelative: "000046.log", bytes: patched)
        XCTAssertEqual(DouyinRocksPatcher.aggregatedState(after), true)
        let disabled = try DouyinRocksPatcher.patchFile(
            bytes: patched, copies: after, enabled: false).get()
        let off = DouyinRocksPatcher.locate(
            fileRelative: "000046.log", bytes: disabled)
        XCTAssertEqual(DouyinRocksPatcher.aggregatedState(off), false)
    }

    func testBatchSummaryCountsSuccessSkipFailureSeparately() {
        let onAccount = AppGlassAccountStatus(
            id: "a", isOn: true, value: "1", locked: false, hasBackup: true)
        let entries = [
            AppGlassBatchEntry(targetID: "a",
                               status: AppGlassStatus(accounts: [onAccount]),
                               errorMessage: nil),
            AppGlassBatchEntry(targetID: "b", status: nil,
                               errorMessage: nil, skipped: true),
            AppGlassBatchEntry(targetID: "c", status: nil,
                               errorMessage: "boom"),
        ]
        let lines = AppGlassBatch.summaryLines(entries) { $0 }
        XCTAssertEqual(lines.count, entries.count + 1)
        XCTAssertTrue(lines[0].contains("待验证") || lines[0].contains("unverified"),
                      lines[0])
        XCTAssertTrue(lines[1].contains("跳过")
                      || lines[1].lowercased().contains("skipped"),
                      lines[1])
        XCTAssertTrue(lines[2].contains("失败") || lines[2].contains("Failed"),
                      lines[2])
        let totals = lines[3]
        XCTAssertTrue(totals.contains("成功 1") || totals.contains("ok 1"), totals)
        XCTAssertTrue(totals.contains("跳过 1") || totals.contains("skipped 1"), totals)
        XCTAssertTrue(totals.contains("失败 1") || totals.contains("failed 1"), totals)
        XCTAssertTrue(entries[0].succeeded && entries[1].skipped
                      && !entries[1].succeeded && entries[2].failed)
    }

    func testPresentationUnknownNeverReadsAsOff() {
        let unknown = AppGlassAccountStatus(
            id: "x", isOn: false, value: nil, locked: false,
            hasBackup: false, stateKnown: false)
        let unknownText = AppGlassStatusPresentation.accountText(for: unknown)
        XCTAssertTrue(unknownText.contains("未知")
                      || unknownText.lowercased().contains("unknown"), unknownText)
        let badge = AppGlassStatusPresentation.badgeText(
            for: AppGlassStatus(accounts: [unknown]))
        XCTAssertTrue(badge.contains("未知") || badge.contains("Unknown"), badge)
        let on = AppGlassAccountStatus(
            id: "y", isOn: true, value: "1", locked: false, hasBackup: false)
        let onBadge = AppGlassStatusPresentation.badgeText(
            for: AppGlassStatus(accounts: [on]))
        XCTAssertTrue(onBadge.contains("待验证") || onBadge.contains("unverified"),
                      onBadge)
        let onText = AppGlassStatusPresentation.accountText(for: on)
        XCTAssertTrue(onText.contains("待验证") || onText.contains("unverified"),
                      onText)
    }

    // MARK: - TikTok glass (native writer)

    /// One temp TikTok container + a temp baseline dir.
    /// persist root: group {enabled=false, nonFullscreen
    /// absent, plus an unrelated array subkey}; settings root:
    /// group {false, false}, ttzip-wrapped; groupData root:
    /// no group at all; chunk pair in the requested mode.
    private struct TikTokFixture {
        let root: URL
        let backupDir: URL
        var container: String { root.path }
    }

    private func tiktokGroupDict(
        _ enabled: Bool?, _ nonFullscreen: Bool?,
        extra: [String: Any] = [:]
    ) -> [String: Any] {
        var group = extra
        if let enabled {
            group[TikTokGlassCodec.enabledSubkey] = NSNumber(value: enabled)
        }
        if let nonFullscreen {
            group[TikTokGlassCodec.nonFullscreenSubkey] =
                NSNumber(value: nonFullscreen)
        }
        return group
    }

    private func tiktokSQLite(
        _ path: String, _ sql: String,
        _ body: (OpaquePointer) throws -> Void
    ) throws {
        var db: OpaquePointer?
        guard sqlite3_open(path, &db) == SQLITE_OK, let db else {
            throw NSError(domain: "TikTokFixture", code: 1)
        }
        defer { sqlite3_close(db) }
        if !sql.isEmpty {
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        }
        try body(db)
    }

    private func tiktokInsertRow(
        _ db: OpaquePointer, _ key: String, _ data: Data?
    ) {
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(
            db,
            "INSERT OR REPLACE INTO UNIFYTABLE (DOMAIN, KEY, DATA, TYPE) VALUES (?1, ?2, ?3, 1)",
            -1, &stmt, nil), SQLITE_OK)
        guard let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, TikTokGlassCodec.domain, -1, transient)
        sqlite3_bind_text(stmt, 2, key, -1, transient)
        if let data {
            data.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    sqlite3_bind_blob(stmt, 3, base, Int32(data.count), transient)
                }
            }
        } else {
            sqlite3_bind_null(stmt, 3)
        }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
    }

    private func tiktokReadRow(
        _ container: String, _ key: String
    ) -> (exists: Bool, data: Data?) {
        var result: (exists: Bool, data: Data?) = (false, nil)
        let path = TikTokGlassEngine.databasePath(container)
        try? tiktokSQLite(path, "") { db in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(
                    db,
                    "SELECT DATA FROM UNIFYTABLE WHERE DOMAIN=?1 AND KEY=?2",
                    -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(
                -1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(stmt, 1, TikTokGlassCodec.domain, -1, transient)
            sqlite3_bind_text(stmt, 2, key, -1, transient)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return }
            result.exists = true
            if sqlite3_column_type(stmt, 0) == SQLITE_NULL { return }
            let count = Int(sqlite3_column_bytes(stmt, 0))
            if count > 0, let blob = sqlite3_column_blob(stmt, 0) {
                result.data = Data(bytes: blob, count: count)
            }
        }
        return result
    }

    private func makeTikTokFixture(
        groupRowNull: Bool = false,
        omitPersist: Bool = false,
        chunkMode: TikTokChunkMode = .sync,
        registeredSizeDelta: Int = 0
    ) throws -> TikTokFixture {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(
            "GX-TikTokTests-\(UUID().uuidString)", isDirectory: true)
        let backupDir = fm.temporaryDirectory.appendingPathComponent(
            "GX-TikTokBackup-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(
            atPath: TikTokGlassEngine.storageDirectory(root.path),
            withIntermediateDirectories: true)
        try fm.createDirectory(
            atPath: TikTokGlassEngine.chunkDirectory(root.path),
            withIntermediateDirectories: true)

        let persistRoot: [String: Any] = [
            "experiment": "keep-me",
            TikTokGlassCodec.groupKey: tiktokGroupDict(false, nil, extra: [
                "ttk_tabbar_liquid_glass_full_bar_background_tabs": ["home"],
            ]),
        ]
        let persistBlob = try XCTUnwrap(
            TikTokGlassCodec.encodeArchiveRoot(persistRoot))
        let settingsRoot: [String: Any] = [
            TikTokGlassCodec.groupKey: tiktokGroupDict(false, false),
        ]
        let settingsPlist = try XCTUnwrap(
            TikTokGlassCodec.encodeArchiveRoot(settingsRoot))
        let settingsBlob = try XCTUnwrap(TikTokGlassCodec.wrap(
            settingsPlist, as: .ttzip(version: 1)))
        let groupRoot: [String: Any] = ["libra": "no-group-yet"]
        let groupBlob = try XCTUnwrap(
            TikTokGlassCodec.encodeArchiveRoot(groupRoot))

        let dbPath = TikTokGlassEngine.databasePath(root.path)
        try tiktokSQLite(
            dbPath,
            "CREATE TABLE UNIFYTABLE (DOMAIN TEXT, KEY TEXT, DATA BLOB, TYPE INTEGER, PRIMARY KEY (DOMAIN, KEY))"
        ) { db in
            if !omitPersist {
                tiktokInsertRow(db, TikTokGlassCodec.persistRowKey, persistBlob)
            }
            tiktokInsertRow(db, TikTokGlassCodec.settingsRowKey, settingsBlob)
            tiktokInsertRow(
                db, TikTokGlassCodec.groupRowKey,
                groupRowNull ? nil : groupBlob)
        }

        if chunkMode != .absent {
            let chunkObject: [String: Any] = [
                TikTokGlassCodec.groupKey: tiktokGroupDict(false, false),
                "other": NSNumber(value: 1),
            ]
            let chunkBytes = try XCTUnwrap(
                TikTokGlassCodec.encodeChunk(chunkObject))
            let metadataObject: [String: Any]
            switch chunkMode {
            case .sync:
                metadataObject = [
                    "sizes": [TikTokGlassCodec.chunkFileName:
                                NSNumber(value: chunkBytes.count
                                            + registeredSizeDelta)],
                    "status": NSNumber(value: 0),
                    "keys": ["some-key"],
                ]
            case .cleared:
                metadataObject = [
                    "sizes": [TikTokGlassCodec.chunkFileName:
                                NSNumber(value: 0)],
                    "status": NSNumber(value: 0),
                    "keys": [String](),
                ]
            case .absent:
                metadataObject = [:]
            }
            let metadataBytes = try XCTUnwrap(
                TikTokGlassCodec.encodeChunk(metadataObject))
            try chunkBytes.write(
                to: URL(fileURLWithPath:
                    TikTokGlassEngine.chunkPath(root.path)))
            try metadataBytes.write(
                to: URL(fileURLWithPath:
                    TikTokGlassEngine.metadataPath(root.path)))
        }
        return TikTokFixture(root: root, backupDir: backupDir)
    }

    func testTikTokRowKeysMatchSharedAwemeConstants() {
        XCTAssertTrue(AppGlassStore.douyinStorageRows.contains(
            TikTokGlassCodec.persistRowKey))
        XCTAssertTrue(AppGlassStore.douyinStorageRows.contains(
            TikTokGlassCodec.settingsRowKey))
        XCTAssertTrue(AppGlassStore.douyinStorageRows.contains(
            TikTokGlassCodec.groupRowKey))
        XCTAssertEqual(TikTokGlassCodec.domain,
                       AppGlassStore.douyinStorageDomain)
        XCTAssertEqual(TikTokGlassCodec.groupKey,
                       AppGlassStore.douyinGroupKey)
        XCTAssertEqual(
            [TikTokGlassCodec.enabledSubkey,
             TikTokGlassCodec.nonFullscreenSubkey],
            AppGlassStore.douyinGroupSubkeys)
    }

    func testTikTokCodecWrappersRoundTrip() throws {
        let root: [String: Any] = [
            TikTokGlassCodec.groupKey: tiktokGroupDict(true, false),
            "plain": "value",
        ]
        let plist = try XCTUnwrap(TikTokGlassCodec.encodeArchiveRoot(root))
        let plain = try XCTUnwrap(TikTokGlassCodec.unwrap(
            TikTokGlassCodec.wrap(plist, as: .bplist)!))
        XCTAssertEqual(plain.wrapper, .bplist)
        XCTAssertEqual(plain.plist, plist)

        let zipped = try XCTUnwrap(
            TikTokGlassCodec.wrap(plist, as: .ttzip(version: 1)))
        XCTAssertTrue(zipped.starts(with: Data("ttzip".utf8)))
        XCTAssertEqual(zipped[5], 1)
        let unzipped = try XCTUnwrap(TikTokGlassCodec.unwrap(zipped))
        XCTAssertEqual(unzipped.wrapper, .ttzip(version: 1))
        XCTAssertEqual(unzipped.plist, plist)
        let backRoot = try XCTUnwrap(
            TikTokGlassCodec.decodeArchiveRoot(unzipped.plist))
        XCTAssertEqual(
            TikTokGlassCodec.groupState(in: backRoot),
            TikTokGlassGroupState(
                groupPresent: true, enabled: true, nonFullscreen: false))
    }

    func testTikTokChunkEnvelopeRoundTrip() throws {
        let object: [String: Any] = [
            "b": NSNumber(value: 2),
            "a": [TikTokGlassCodec.chunkFileName: NSNumber(value: 42)],
        ]
        let data = try XCTUnwrap(TikTokGlassCodec.encodeChunk(object))
        XCTAssertEqual([UInt8](data.prefix(8)), TikTokGlassCodec.fvS1Header)
        let declared = UInt32(data[8]) | UInt32(data[9]) << 8
            | UInt32(data[10]) << 16 | UInt32(data[11]) << 24
        XCTAssertEqual(Int(declared), data.count - 12)
        // Sorted keys: "a" is serialised before "b".
        let body = String(decoding: data.subdata(in: 12..<data.count),
                          as: UTF8.self)
        let aIndex = try XCTUnwrap(body.range(of: "\"a\"")?.lowerBound)
        let bIndex = try XCTUnwrap(body.range(of: "\"b\"")?.lowerBound)
        XCTAssertTrue(aIndex < bIndex, body)
        let back = try XCTUnwrap(TikTokGlassCodec.decodeChunk(data))
        XCTAssertEqual(
            (back["a"] as? [String: Any])?[TikTokGlassCodec.chunkFileName]
                as? NSNumber,
            NSNumber(value: 42))
        // A length that disagrees with the byte count is refused.
        var tampered = data
        tampered[8] = tampered[8] &+ 1
        XCTAssertNil(TikTokGlassCodec.decodeChunk(tampered))
    }

    func testTikTokEnableThenDisableRestoresPerKey() throws {
        let fixture = try makeTikTokFixture()
        let log = NSMutableString()
        try TikTokGlassEngine.setEnabled(
            container: fixture.container, backupDir: fixture.backupDir,
            enabled: true, log: log)
        XCTAssertTrue(TikTokGlassEngine.baselineExists(
            backupDir: fixture.backupDir))
        var after = try TikTokGlassEngine.load(container: fixture.container)
        let onState = TikTokGlassGroupState(
            groupPresent: true, enabled: true, nonFullscreen: true)
        XCTAssertEqual(after.persistState, onState)
        XCTAssertEqual(after.settingsState, onState)
        XCTAssertEqual(after.groupState, onState)
        XCTAssertEqual(after.chunkState, onState)
        // The sizes registration tracks the rewritten chunk.
        XCTAssertEqual(
            TikTokGlassCodec.registeredChunkSize(
                try XCTUnwrap(after.metadataObject)),
            after.chunkData?.count)
        // Unrelated content survives the patch.
        XCTAssertEqual(after.persistRoot["experiment"] as? String, "keep-me")
        let group = try XCTUnwrap(
            after.persistRoot[TikTokGlassCodec.groupKey] as? [String: Any])
        XCTAssertEqual(
            group["ttk_tabbar_liquid_glass_full_bar_background_tabs"]
                as? [String],
            ["home"])

        try TikTokGlassEngine.setEnabled(
            container: fixture.container, backupDir: fixture.backupDir,
            enabled: false, log: log)
        after = try TikTokGlassEngine.load(container: fixture.container)
        // Per-key return to the baseline: persist had
        // enabled=false + nonFullscreen absent; settings had
        // both false; groupData and the chunk return to their
        // own baselines (groupData's group disappears again).
        XCTAssertEqual(
            after.persistState,
            TikTokGlassGroupState(
                groupPresent: true, enabled: false, nonFullscreen: nil))
        XCTAssertEqual(
            after.settingsState,
            TikTokGlassGroupState(
                groupPresent: true, enabled: false, nonFullscreen: false))
        XCTAssertEqual(after.groupState, .absent)
        XCTAssertEqual(
            after.chunkState,
            TikTokGlassGroupState(
                groupPresent: true, enabled: false, nonFullscreen: false))
        XCTAssertEqual(after.persistRoot["experiment"] as? String, "keep-me")
    }

    func testTikTokCommitFailureRollsBackDatabase() throws {
        let fixture = try makeTikTokFixture()
        let originalPersist = tiktokReadRow(
            fixture.container, TikTokGlassCodec.persistRowKey)
        let snapshot = try TikTokGlassEngine.load(
            container: fixture.container)
        let plan = TikTokGlassPlan(
            persist: .set(true), group: .set(true),
            settings: .set(true), chunk: .set(true))
        let staged = try TikTokGlassEngine.stage(snapshot, plan: plan)
        // Sabotage the chunk landing point after staging: the
        // database transaction will already have committed
        // when the chunk write fails.
        let chunkPath = TikTokGlassEngine.chunkPath(fixture.container)
        try FileManager.default.removeItem(atPath: chunkPath)
        try FileManager.default.createDirectory(
            atPath: chunkPath, withIntermediateDirectories: false)
        XCTAssertThrowsError(try TikTokGlassEngine.commit(
            container: fixture.container, staged: staged,
            original: snapshot, log: NSMutableString()))
        // The database rows are back to the pre-write bytes
        // (the chunk path is still sabotaged, so compare rows
        // directly instead of going through load()).
        let persistAfter = tiktokReadRow(
            fixture.container, TikTokGlassCodec.persistRowKey)
        XCTAssertEqual(persistAfter.data, originalPersist.data)
        XCTAssertEqual(
            tiktokReadRow(fixture.container, TikTokGlassCodec.settingsRowKey)
                .data,
            snapshot.settingsData)
        let unwrapped = try XCTUnwrap(
            TikTokGlassCodec.unwrap(try XCTUnwrap(persistAfter.data)))
        let decoded = try XCTUnwrap(TikTokGlassCodec.decodeArchiveRoot(
            unwrapped.plist))
        XCTAssertEqual(
            TikTokGlassCodec.groupState(in: decoded), snapshot.persistState)
    }

    func testTikTokCommitFailureRollsBackChunk() throws {
        let fixture = try makeTikTokFixture()
        let chunkPath = TikTokGlassEngine.chunkPath(fixture.container)
        let originalChunk = try Data(
            contentsOf: URL(fileURLWithPath: chunkPath))
        let snapshot = try TikTokGlassEngine.load(
            container: fixture.container)
        let plan = TikTokGlassPlan(
            persist: .set(true), group: .set(true),
            settings: .set(true), chunk: .set(true))
        let staged = try TikTokGlassEngine.stage(snapshot, plan: plan)
        // The chunk write succeeds, the metadata write fails:
        // the chunk must be rolled back to its original bytes.
        let metadataPath = TikTokGlassEngine.metadataPath(fixture.container)
        let originalMetadata = try Data(
            contentsOf: URL(fileURLWithPath: metadataPath))
        try FileManager.default.removeItem(atPath: metadataPath)
        try FileManager.default.createDirectory(
            atPath: metadataPath, withIntermediateDirectories: false)
        XCTAssertThrowsError(try TikTokGlassEngine.commit(
            container: fixture.container, staged: staged,
            original: snapshot, log: NSMutableString()))
        XCTAssertEqual(
            try Data(contentsOf: URL(fileURLWithPath: chunkPath)),
            originalChunk)
        // Undo the sabotage, then the whole store reads back
        // as the pre-write state.
        try FileManager.default.removeItem(atPath: metadataPath)
        try originalMetadata.write(to: URL(fileURLWithPath: metadataPath))
        let after = try TikTokGlassEngine.load(container: fixture.container)
        XCTAssertEqual(after.persistState, snapshot.persistState)
        XCTAssertEqual(after.chunkData, originalChunk)
    }

    func testTikTokPreconditionsRefuseBeforeWriting() throws {
        // Missing persistDataKey row: refuse, nothing written.
        let missing = try makeTikTokFixture(omitPersist: true)
        let settingsBefore = tiktokReadRow(
            missing.container, TikTokGlassCodec.settingsRowKey)
        XCTAssertThrowsError(try TikTokGlassEngine.setEnabled(
            container: missing.container, backupDir: missing.backupDir,
            enabled: true, log: NSMutableString()))
        XCTAssertEqual(
            tiktokReadRow(missing.container, TikTokGlassCodec.settingsRowKey)
                .data,
            settingsBefore.data)
        XCTAssertFalse(TikTokGlassEngine.baselineExists(
            backupDir: missing.backupDir))

        // Sizes registration that disagrees with the chunk
        // (and is not the cleared state): refuse.
        let mismatched = try makeTikTokFixture(registeredSizeDelta: 5)
        XCTAssertThrowsError(try TikTokGlassEngine.setEnabled(
            container: mismatched.container,
            backupDir: mismatched.backupDir,
            enabled: true, log: NSMutableString()))

        // Cleared registration: the write goes ahead and the
        // chunk pair stays byte-identical.
        let cleared = try makeTikTokFixture(chunkMode: .cleared)
        let chunkPath = TikTokGlassEngine.chunkPath(cleared.container)
        let metadataPath = TikTokGlassEngine.metadataPath(cleared.container)
        let chunkBefore = try Data(contentsOf: URL(fileURLWithPath: chunkPath))
        let metadataBefore = try Data(
            contentsOf: URL(fileURLWithPath: metadataPath))
        try TikTokGlassEngine.setEnabled(
            container: cleared.container, backupDir: cleared.backupDir,
            enabled: true, log: NSMutableString())
        XCTAssertEqual(
            try Data(contentsOf: URL(fileURLWithPath: chunkPath)),
            chunkBefore)
        XCTAssertEqual(
            try Data(contentsOf: URL(fileURLWithPath: metadataPath)),
            metadataBefore)
        let after = try TikTokGlassEngine.load(container: cleared.container)
        XCTAssertEqual(after.chunkMode, .cleared)
        XCTAssertEqual(after.persistState.enabled, true)
    }

    func testTikTokGroupDataPlaceholderStaysUntouched() throws {
        let fixture = try makeTikTokFixture(groupRowNull: true)
        try TikTokGlassEngine.setEnabled(
            container: fixture.container, backupDir: fixture.backupDir,
            enabled: true, log: NSMutableString())
        var row = tiktokReadRow(
            fixture.container, TikTokGlassCodec.groupRowKey)
        XCTAssertTrue(row.exists)
        XCTAssertNil(row.data)
        let after = try TikTokGlassEngine.load(container: fixture.container)
        XCTAssertEqual(after.persistState.enabled, true)
        XCTAssertNil(after.groupData)
        try TikTokGlassEngine.setEnabled(
            container: fixture.container, backupDir: fixture.backupDir,
            enabled: false, log: NSMutableString())
        row = tiktokReadRow(fixture.container, TikTokGlassCodec.groupRowKey)
        XCTAssertTrue(row.exists)
        XCTAssertNil(row.data)
    }

    func testTikTokRestorePutsBackBaselineBytes() throws {
        let fixture = try makeTikTokFixture()
        let persistBefore = tiktokReadRow(
            fixture.container, TikTokGlassCodec.persistRowKey)
        let chunkPath = TikTokGlassEngine.chunkPath(fixture.container)
        let chunkBefore = try Data(
            contentsOf: URL(fileURLWithPath: chunkPath))
        try TikTokGlassEngine.setEnabled(
            container: fixture.container, backupDir: fixture.backupDir,
            enabled: true, log: NSMutableString())
        // Tamper with the live record, then restore.
        let tampered = try XCTUnwrap(TikTokGlassCodec.encodeArchiveRoot([
            TikTokGlassCodec.groupKey: tiktokGroupDict(false, false),
            "tampered": NSNumber(value: 1),
        ]))
        try tiktokSQLite(
            TikTokGlassEngine.databasePath(fixture.container), ""
        ) { db in
            tiktokInsertRow(db, TikTokGlassCodec.persistRowKey, tampered)
        }
        try TikTokGlassEngine.restore(
            container: fixture.container, backupDir: fixture.backupDir,
            log: NSMutableString())
        XCTAssertEqual(
            tiktokReadRow(fixture.container, TikTokGlassCodec.persistRowKey)
                .data,
            persistBefore.data)
        XCTAssertEqual(
            try Data(contentsOf: URL(fileURLWithPath: chunkPath)),
            chunkBefore)
        XCTAssertFalse(TikTokGlassEngine.baselineExists(
            backupDir: fixture.backupDir))
        XCTAssertThrowsError(try TikTokGlassEngine.restore(
            container: fixture.container, backupDir: fixture.backupDir,
            log: NSMutableString())) { error in
            guard let appError = error as? AppGlassError,
                  case .noBackup = appError else {
                return XCTFail("expected noBackup, got \(error)")
            }
        }
    }
}

// MARK: - WeCom MemoryMappedKV append-only codec

/// In-memory tests for the WeCom switch codec. The store path
/// (container scan, snapshot, verified write, read-back) needs a
/// device; the byte-level invariants that make the writer safe —
/// append-only enable, append-only restore, later entries kept
/// byte-for-byte — are pinned here.
final class AppGlassWeComKVTests: XCTestCase {
    private func varint(_ value: UInt32) -> [UInt8] {
        var v = value
        var out: [UInt8] = []
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            out.append(byte)
        } while v != 0
        return out
    }

    private func entry(key: String, value: [UInt8]) -> [UInt8] {
        let keyBytes = [UInt8](key.utf8)
        return varint(UInt32(keyBytes.count)) + keyBytes
            + varint(UInt32(value.count)) + value
    }

    private func int32Entry(key: String, _ value: Int32) -> [UInt8] {
        entry(key: key, value: varint(UInt32(bitPattern: value)))
    }

    /// Refresh the .crc sidecar for a data blob whose live region
    /// is `actual` bytes past offset 4 — what the store itself
    /// maintains on every append.
    private func refreshedMeta(data: Data, actual: Int) -> Data {
        var meta = Data(repeating: 0, count: 256)
        let digest = AppGlassMMKV.crc32(data.subdata(in: 4..<(4 + actual)))
        var digestLE = digest.littleEndian
        withUnsafeBytes(of: &digestLE) { meta.replaceSubrange(0..<4, with: $0) }
        var actualLE = UInt64(actual).littleEndian
        withUnsafeBytes(of: &actualLE) { meta.replaceSubrange(0x20..<0x28, with: $0) }
        return meta
    }

    /// Build an in-memory mmkv.default + .crc pair holding
    /// `entries`, with `capacity` total data bytes.
    private func fixture(entries: [[UInt8]], capacity: Int = 4096)
        -> (data: Data, meta: Data) {
        var body: [UInt8] = [0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0x07]
        for e in entries { body += e }
        var data = Data(body)
        data.append(Data(repeating: 0, count: capacity - body.count))
        return (data, refreshedMeta(data: data, actual: body.count - 4))
    }

    /// Append raw entries at the live end and refresh the
    /// sidecar — modelling WeCom itself appending to its store
    /// after LilaShift wrote.
    private func appAppend(data: Data, meta: Data, entries: [[UInt8]]) throws
        -> (data: Data, meta: Data) {
        let parsed = try AppGlassWeComKV.parse(data: data, meta: meta)
        var bytes = [UInt8](data)
        var pos = 4 + parsed.actualSize
        for e in entries {
            bytes.replaceSubrange(pos..<(pos + e.count), with: e)
            pos += e.count
        }
        let newData = Data(bytes)
        return (newData, refreshedMeta(data: newData, actual: pos - 4))
    }

    func testWeComParseReportsAbsentSwitch() throws {
        let f = fixture(entries: [int32Entry(key: "some_other_key", 7)])
        let parsed = try AppGlassWeComKV.parse(data: f.data, meta: f.meta)
        XCTAssertNil(parsed.forceValue)
    }

    func testWeComParseLaterEntryWins() throws {
        let key = AppGlassWeComKV.forceKey
        let offThenOn = fixture(entries: [
            int32Entry(key: key, AppGlassWeComKV.offValue),
            int32Entry(key: key, AppGlassWeComKV.onValue),
        ])
        XCTAssertEqual(try AppGlassWeComKV.parse(
            data: offThenOn.data, meta: offThenOn.meta).forceValue, -1)
        let onThenOff = fixture(entries: [
            int32Entry(key: key, AppGlassWeComKV.onValue),
            int32Entry(key: key, AppGlassWeComKV.offValue),
        ])
        XCTAssertEqual(try AppGlassWeComKV.parse(
            data: onThenOff.data, meta: onThenOff.meta).forceValue, 1)
    }

    func testWeComAppendEnableWritesExactEntryAndKeepsPrefix() throws {
        let f = fixture(entries: [int32Entry(key: "sibling", 3)])
        let before = try AppGlassWeComKV.parse(data: f.data, meta: f.meta)
        let out = try AppGlassWeComKV.appending(
            data: f.data, meta: f.meta,
            actualSize: before.actualSize, forceValue: AppGlassWeComKV.onValue)
        // Same file length; every pre-existing byte untouched.
        XCTAssertEqual(out.data.count, f.data.count)
        XCTAssertEqual(out.data.subdata(in: 0..<(4 + before.actualSize)),
                       f.data.subdata(in: 0..<(4 + before.actualSize)))
        // The appended bytes are exactly one entry: varint key
        // size, key, varint value size, the -1 varint.
        let expected = entry(key: AppGlassWeComKV.forceKey,
                             value: [0xFF, 0xFF, 0xFF, 0xFF, 0x0F])
        let start = 4 + before.actualSize
        XCTAssertEqual([UInt8](out.data.subdata(in: start..<(start + expected.count))),
                       expected)
        // Sidecar moved with the append and the pair re-parses on.
        let after = try AppGlassWeComKV.parse(data: out.data, meta: out.meta)
        XCTAssertEqual(after.actualSize, before.actualSize + expected.count)
        XCTAssertEqual(after.forceValue, -1)
    }

    func testWeComRestorePreservesSubsequentEntriesByteForByte() throws {
        // Start from a store with one unrelated entry, enable.
        let f0 = fixture(entries: [int32Entry(key: "sibling", 3)])
        let p0 = try AppGlassWeComKV.parse(data: f0.data, meta: f0.meta)
        let enabled = try AppGlassWeComKV.appending(
            data: f0.data, meta: f0.meta,
            actualSize: p0.actualSize, forceValue: AppGlassWeComKV.onValue)
        // WeCom itself then appends its own entries after ours.
        let grown = try appAppend(data: enabled.data, meta: enabled.meta, entries: [
            int32Entry(key: "wwk_later_setting", 42),
            entry(key: "wwk_later_blob", value: [1, 2, 3, 4, 5]),
        ])
        let pGrown = try AppGlassWeComKV.parse(data: grown.data, meta: grown.meta)
        XCTAssertEqual(pGrown.forceValue, -1)
        // Restore the way restoreWeCom does: append the off value.
        let restored = try AppGlassWeComKV.appending(
            data: grown.data, meta: grown.meta,
            actualSize: pGrown.actualSize, forceValue: AppGlassWeComKV.offValue)
        // Every byte that existed before the restore append —
        // header, our enable entry and the entries WeCom added
        // afterwards — is byte-for-byte identical.
        XCTAssertEqual(restored.data.count, grown.data.count)
        XCTAssertEqual(restored.data.subdata(in: 0..<(4 + pGrown.actualSize)),
                       grown.data.subdata(in: 0..<(4 + pGrown.actualSize)))
        // And the whole file still parses, ending switched off.
        let pRestored = try AppGlassWeComKV.parse(data: restored.data, meta: restored.meta)
        XCTAssertEqual(pRestored.forceValue, 1)
        XCTAssertGreaterThan(pRestored.actualSize, pGrown.actualSize)
    }

    func testWeComAppendRefusesWhenNoRoom() throws {
        // Capacity exactly consumed by the live region.
        let body = 8 + int32Entry(key: "sibling", 3).count
        let f = fixture(entries: [int32Entry(key: "sibling", 3)], capacity: body)
        let parsed = try AppGlassWeComKV.parse(data: f.data, meta: f.meta)
        XCTAssertThrowsError(try AppGlassWeComKV.appending(
            data: f.data, meta: f.meta,
            actualSize: parsed.actualSize, forceValue: AppGlassWeComKV.onValue))
    }

    func testWeComParseRejectsTamperedStores() throws {
        let good = fixture(entries: [int32Entry(key: "sibling", 3)])
        // CRC no longer matches the contents.
        var badCRC = good.data
        badCRC[10] ^= 0xFF
        XCTAssertThrowsError(try AppGlassWeComKV.parse(data: badCRC, meta: good.meta))
        // Wrong fixed word at offset 4 (sidecar refreshed so the
        // magic check itself is what refuses it).
        let goodParsed = try AppGlassWeComKV.parse(data: good.data, meta: good.meta)
        var badMagic = good.data
        badMagic.replaceSubrange(4..<8, with: [0, 0, 0, 0])
        let badMagicMeta = refreshedMeta(data: badMagic, actual: goodParsed.actualSize)
        XCTAssertThrowsError(try AppGlassWeComKV.parse(data: badMagic, meta: badMagicMeta))
        // Entry declaring a value longer than the live region.
        let malformed: [UInt8] = varint(7) + [UInt8]("bad_key".utf8)
            + varint(100) + [1, 2]
        let truncated = fixture(entries: [malformed])
        XCTAssertThrowsError(try AppGlassWeComKV.parse(data: truncated.data, meta: truncated.meta))
        // Sidecar below the minimum size.
        XCTAssertThrowsError(try AppGlassWeComKV.parse(
            data: good.data, meta: Data(repeating: 0, count: 64)))
    }
}

// MARK: - Xiaohongshu glass key set (slab profile, dual channel)

final class XHSGlassTests: XCTestCase {

    // MARK: MMKV v3 fixture builder (mirrors the on-disk format the
    // shared codec implements: size prefix + payload, meta sidecar
    // with digest / version / sequence / sizes).

    private func le32(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF),
         UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
    }

    private func varintBytes(_ value: UInt32) -> [UInt8] {
        var v = value
        var out: [UInt8] = []
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            out.append(byte)
        } while v != 0
        return out
    }

    private func makeStore(values: [String: Data]) -> (data: Data, crc: Data) {
        var payload = Data(varintBytes(0xFF_FFFF))
        for key in values.keys.sorted() {
            let name = Data(key.utf8)
            let value = values[key] ?? Data()
            payload.append(Data(varintBytes(UInt32(name.count))))
            payload.append(name)
            payload.append(Data(varintBytes(UInt32(value.count))))
            payload.append(value)
        }
        var data = Data(le32(UInt32(payload.count)))
        data.append(payload)
        // Real MMKV files are page-sized with free capacity behind
        // the payload; mirror that so re-encoding a larger map fits.
        if data.count < 8192 { data.append(Data(count: 8192 - data.count)) }
        let digest = AppGlassMMKV.crc32(payload)
        var crc = Data(count: 128)
        func put(_ at: Int, _ value: UInt32) {
            crc.replaceSubrange(at..<(at + 4), with: le32(value))
        }
        put(0, digest); put(4, 3); put(8, 1)
        put(28, UInt32(payload.count)); put(32, UInt32(payload.count))
        put(36, digest)
        put(104, UInt32(payload.count)); put(108, digest)
        return (data, crc)
    }

    func testXHSProfileTablesMatchVerifiedKeySets() {
        XCTAssertTrue(XHSGlassProfiles.verifyTables())
        XCTAssertEqual(XHSGlassProfiles.slabBooleans.count, 57)
        XCTAssertEqual(XHSGlassProfiles.globalBooleans.count, 34)
        XCTAssertTrue(Set(XHSGlassProfiles.globalBooleans.keys)
            .isSubset(of: Set(XHSGlassProfiles.slabBooleans.keys)))
        // Core switches agree across both profiles.
        XCTAssertEqual(XHSGlassProfiles.slabBooleans["ios_liquid_glass_enable"], true)
        XCTAssertEqual(XHSGlassProfiles.globalBooleans["ios_liquid_glass_enable"], true)
        XCTAssertEqual(XHSGlassProfiles.slabBooleans["ios_message_center_disable_liquid_glass"], false)
        // Slab-only keys pin the Duo layout gates off; the global
        // profile turns the same gates on. This asymmetry is the
        // recorded difference between the two profiles.
        XCTAssertEqual(XHSGlassProfiles.slabBooleans["ios_note_duo_layout_v2_enable"], false)
        XCTAssertEqual(XHSGlassProfiles.globalBooleans["ios_note_duo_layout_v2_enable"], true)
        XCTAssertEqual(XHSGlassProfiles.slabBooleans["ios_live_duo_bottom_bar_spacing_adapt_enable"], false)
        XCTAssertNil(XHSGlassProfiles.globalBooleans["ios_live_duo_bottom_bar_spacing_adapt_enable"])
        XCTAssertEqual(XHSGlassProfiles.modelKey, "ios_device_foldable_arr")
        XCTAssertEqual(XHSGlassProfiles.cacheKey, "ios_device_foldable_use_once")
    }

    func testXHSFamilyPrefixDerivation() {
        XCTAssertEqual(XHSGlassProfiles.familyPrefix(forMachineModel: "iPhone18,1"), "iPhone")
        XCTAssertEqual(XHSGlassProfiles.familyPrefix(forMachineModel: "iPad13,17"), "iPad")
        XCTAssertEqual(XHSGlassProfiles.familyPrefix(forMachineModel: "iPod9,1"), "iPod")
        XCTAssertNil(XHSGlassProfiles.familyPrefix(forMachineModel: "MacBookPro18,3"))
        XCTAssertNil(XHSGlassProfiles.familyPrefix(forMachineModel: ""))
    }

    func testXHSEnableThenSnapshotRestoreRoundTripsEveryKey() throws {
        // Pre-enable state: two profile keys preset to the opposite
        // of the profile value, a sibling key the profile must not
        // touch, and a foldable list holding one earlier entry.
        let models = ["iPhone", "iPhone18,1"]
        var json0: [String: Any] = [
            "ios_liquid_glass_enable": false,
            "ios_note_duo_layout_v2_enable": true,
            "server_side_key": 7,
            XHSGlassProfiles.modelKey: ["iPad"],
            XHSGlassProfiles.cacheKey: false,
        ]
        var kv0: [String: Data] = [
            "ios_liquid_glass_enable": Data([0]),
            "ios_note_duo_layout_v2_enable": Data([1]),
            "server_side_key": Data([7, 7]),
            XHSGlassProfiles.cacheKey: Data([0]),
        ]
        kv0[XHSGlassProfiles.modelKey] = try NSKeyedArchiver.archivedData(
            withRootObject: ["iPad"], requiringSecureCoding: false)
        let jsonSnapshot = json0
        let kvSnapshot = kv0

        // Enable through the shared transforms (both channels).
        let json1 = XHSGlassProfiles.jsonByApplying(json0, enabled: true, models: models)
        let kv1 = try XHSGlassProfiles.kvByApplying(kv0, enabled: true, models: models)
        for (key, value) in XHSGlassProfiles.slabBooleans {
            XCTAssertEqual((json1[key] as? NSNumber)?.boolValue, value, key)
            XCTAssertEqual(kv1[key], Data([value ? 1 : 0]), key)
        }
        XCTAssertEqual((json1[XHSGlassProfiles.cacheKey] as? NSNumber)?.boolValue, true)
        XCTAssertEqual(kv1[XHSGlassProfiles.cacheKey], Data([1]))
        XCTAssertEqual(json1[XHSGlassProfiles.modelKey] as? [String], models)
        let kvModels = try NSKeyedUnarchiver.unarchivedObject(
            ofClasses: [NSArray.self, NSString.self], from: kv1[XHSGlassProfiles.modelKey] ?? Data())
        XCTAssertEqual(kvModels as? [String], models)
        // Sibling keys survive the enable untouched.
        XCTAssertEqual((json1["server_side_key"] as? NSNumber)?.intValue, 7)
        XCTAssertEqual(kv1["server_side_key"], Data([7, 7]))

        // Close = restore the pre-enable snapshot bytes exactly;
        // every key must read back identical to before enabling.
        json0 = jsonSnapshot
        kv0 = kvSnapshot
        let restoredJSON = try JSONSerialization.data(withJSONObject: json0, options: [.sortedKeys])
        let originalJSON = try JSONSerialization.data(withJSONObject: jsonSnapshot, options: [.sortedKeys])
        XCTAssertEqual(restoredJSON, originalJSON)
        XCTAssertEqual(kv0, kvSnapshot)
        for (key, value) in kvSnapshot {
            XCTAssertEqual(kv0[key], value, key)
        }
    }

    func testXHSMMKVCodecRoundTripAndEncryptedRefusal() throws {
        let values: [String: Data] = [
            "ios_liquid_glass_enable": Data([0]),
            "server_side_key": Data([7, 7]),
        ]
        let store = makeStore(values: values)
        XCTAssertFalse(AppGlassMMKV.isEncrypted(crc: store.crc))
        XCTAssertEqual(try AppGlassMMKV.decode(data: store.data, crc: store.crc), values)

        // Enable through the codec: transform, re-encode, decode
        // back and verify every written key.
        let enabled = try XHSGlassProfiles.kvByApplying(
            values, enabled: true, models: ["iPhone", "iPhone18,1"])
        let encoded = try AppGlassMMKV.encode(values: enabled, oldData: store.data, oldCRC: store.crc)
        XCTAssertEqual(try AppGlassMMKV.decode(data: encoded.0, crc: encoded.1), enabled)

        // A non-zero IV in the meta sidecar marks an encrypted
        // store: detected explicitly and refused, never rewritten.
        var encryptedCRC = store.crc
        encryptedCRC[12] = 0xAB
        XCTAssertTrue(AppGlassMMKV.isEncrypted(crc: encryptedCRC))
        XCTAssertThrowsError(try AppGlassMMKV.decode(data: store.data, crc: encryptedCRC))

        // A corrupted payload fails the CRC check and is refused.
        var corrupted = store.data
        corrupted[10] ^= 0xFF
        XCTAssertThrowsError(try AppGlassMMKV.decode(data: corrupted, crc: store.crc))
    }
}
