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
}
