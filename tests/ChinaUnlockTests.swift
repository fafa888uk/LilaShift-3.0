import Foundation
import XCTest
@testable import GestaltX

final class ChinaUnlockTests: XCTestCase {
    struct Failure: Error { let message: String }

    /// The seven Apple Intelligence keys staged by China Unlock, in the same
    /// order as `ChinaUnlock.aiCapabilityIDs`:
    /// ai, siriAIMode, audioIntelligence, personalTranslator, photosCleanUp,
    /// handwritingSynthesis, alwaysListeningSiri.
    static let aiKeys = [
        "A62OafQ85EJAiiqKn4agtg",
        "a3n5T9sFtlyQ74NEp9ESxg",
        "rb2tKZxlj0Gm2tBmUQSLqQ",
        "M1n2sAqf33NAOgZRGxQYBA",
        "XNCjqOupLM/S8fNyxRNQTA",
        "YgYIIViDt1kgzyIsIV61vA",
        "TusANsf9Lfe3P/9fIXXSrQ",
    ]
    static let siriKey = "K/R1GfGfCkXvEhaPS2Vrng"

    /// China-mainland fixture: eSIM restricted (green-tea on), region CH
    /// with CH/A sales suffixes, no AI keys, a device-specific Siri
    /// value (2) and an Air model number. The default product type is
    /// the native iPhone18,1; pass a non-native product type (for
    /// example iPhone14,7) for the full 10-item unlock.
    static func fixture(cacheUUID: String? = nil, productType: String = "iPhone18,1") throws -> GestaltDocument {
        let layout = MobileGestaltCacheLayout.originalProfile
        var cache = Data(count: layout.byteCount)
        cache[layout.greenTeaOffset] = 1
        cache[layout.notGreenTeaOffset] = 0
        cache[layout.validityOffset(for: layout.greenTeaIndex)] = 1
        cache[layout.validityOffset(for: layout.notGreenTeaIndex)] = 1
        let extra: [String: Any] = [
            GestaltKeys.productType: productType,
            GestaltKeys.regionCode: "CH",
            GestaltKeys.regionInfo: "CH/A",
            GestaltKeys.legacyRegionInfo: "CH/A",
            GestaltKeys.modelNumber: "A3518",
            siriKey: NSNumber(value: 2),
        ]
        return try GestaltDocument(data: PropertyListSerialization.data(fromPropertyList: [
            "CacheVersion": "24C5037i", "CacheUUID": cacheUUID ?? layout.uuid,
            "CacheData": cache, "CacheExtra": extra,
        ], format: .binary, options: 0))
    }

    @MainActor
    func testChinaUnlock() throws {
        // The region mode is a persisted user setting; pin the default
        // here so this test never inherits another run's opt-in Full US mode.
        ChinaUnlockRegionMode.stored = .regionCodeOnly
        // No document: staging and restoring must be a no-op, never a crash,
        // and the failure must name its reason instead of failing silently.
        let empty = GestaltManager()
        XCTAssert(empty.chinaUnlockESIMLayoutError != nil,
                   "No document: the eSIM layout error names the missing read")
        XCTAssert(!empty.stageChinaUnlock(),
                   "No document: staging stops instead of staging region or AI")
        XCTAssert(empty.message?.isEmpty == false,
                   "No document: staging shows the reason")
        XCTAssert(!empty.isChinaUnlockStaged && empty.changeCount == 0,
                   "No document: nothing is staged")
        empty.restoreChinaUnlock()
        XCTAssert(!empty.isChinaUnlockStaged && !empty.isChinaUnlockedInPreview && empty.preview == nil,
                   "No document: China Unlock stages and restores nothing")

        let unsupported = try Self.fixture(cacheUUID: "unsupported-layout")
        let unsupportedSnapshot = try DocumentSnapshot(
            data: unsupported.encoded(), document: unsupported, source: .local, name: "unsupported fixture"
        )
        empty.loadSnapshotForTests(unsupportedSnapshot)
        XCTAssert(empty.previewESIMFlags == nil, "Unknown cache layout has no reliable eSIM status")
        XCTAssert(empty.chinaUnlockESIMLayoutError != nil,
                   "Unsupported layout: the eSIM layout error names the reason")
        XCTAssert(!empty.stageChinaUnlock(),
                   "Unsupported layout: staging stops the whole group")
        XCTAssert(empty.message?.isEmpty == false,
                   "Unsupported layout: staging shows the reason")
        XCTAssert(empty.changeCount == 0 && !empty.isChinaUnlockStaged,
                   "An unsupported eSIM layout does not leave region or AI changes staged")
        XCTAssert(!empty.restoreChinaUnlock(), "Unsupported layout: nothing to restore")

        let layout = MobileGestaltCacheLayout.originalProfile
        let original = try Self.fixture()
        let data = try original.encoded()
        let snapshot = DocumentSnapshot(data: data, document: original, source: .local, name: "fixture")
        let manager = GestaltManager()
        manager.loadSnapshotForTests(snapshot)
        XCTAssert(manager.chinaUnlockESIMLayoutError == nil,
                   "Supported layout: no eSIM layout error")
        XCTAssert(!manager.isChinaUnlockStaged && !manager.isChinaUnlockedInPreview,
                   "Fixture starts locked: eSIM restricted, region CH, AI absent")

        // One tap stages the unlock. The fixture is native Apple
        // Intelligence hardware (iPhone18,1), so only the 3 non-AI
        // items are staged (eSIM + region code) and the seven AI keys
        // are skipped, never staged.
        manager.stageChinaUnlock()
        XCTAssert(manager.isChinaUnlockStaged, "Staged flag is set after one tap")
        XCTAssert(manager.isChinaUnlockedInPreview, "Preview shows the unlock")
        XCTAssert(manager.isChinaESIMRegionStaged,
                   "On native hardware the one-tap is the eSIM+region preset")
        guard let preview = manager.preview else { throw Failure(message: "Preview exists after staging") }
        XCTAssert(try DeviceCacheOptions.flags(in: preview) == .enabled,
                   "Preview enables eSIM: green-tea false, not-green-tea true")
        let before = original.root["CacheData"] as! Data
        let after = preview.root["CacheData"] as! Data
        XCTAssert(before.indices.filter { before[$0] != after[$0] } == [layout.greenTeaOffset, layout.notGreenTeaOffset].sorted(),
                   "Only the two eSIM bytes change in CacheData")
        XCTAssert(preview.extra[GestaltKeys.regionCode] as? String == "LL",
                   "Preview sets RegionCode to LL")
        XCTAssert(preview.extra[GestaltKeys.regionInfo] as? String == "CH/A"
                   && preview.extra[GestaltKeys.legacyRegionInfo] as? String == "CH/A",
                   "Sales-region suffixes stay CH/A")
        for key in Self.aiKeys {
            XCTAssert(preview.extra[key] == nil,
                       "Preview leaves AI key \(key) unstaged on native hardware")
        }
        XCTAssert(manager.chinaUnlockAIEnabledCount == 0, "No AI preset reads as enabled on native hardware")
        XCTAssert((preview.extra[Self.siriKey] as? NSNumber)?.intValue == 2,
                   "siriOnDevice keeps its device-specific value")
        XCTAssert((manager.choices["siriOnDevice"] ?? .keep) == .keep,
                   "siriOnDevice is never staged by China Unlock")
        XCTAssert(preview.extra[GestaltKeys.modelNumber] as? String == "A3518"
                   && manager.modelID == "keep",
                   "Model number is untouched")
        XCTAssert(manager.regionID == "keep", "Sales Region stays keep")
        // Boundary: staging touches exactly the region code in
        // CacheExtra and no other field, added or removed.
        let changedKeys = Set(original.extra.keys).union(preview.extra.keys).filter { key in
            let before = original.extra[key] as? NSObject
            let after = preview.extra[key] as? NSObject
            return (before?.isEqual(after) ?? (after == nil)) == false
        }
        XCTAssert(changedKeys == Set([GestaltKeys.regionCode]),
                   "Staging changes exactly the region key, got \(changedKeys.sorted())")
        // 1 CacheExtra key (region code) + 2 cache bytes.
        XCTAssert(manager.changeCount == 3,
                   "Staged change count is 3 on native hardware, got \(manager.changeCount)")

        // Staging twice is idempotent.
        manager.stageChinaUnlock()
        XCTAssert(manager.changeCount == 3, "Staging the unlock twice does not duplicate changes")

        // One-tap restore returns all three groups to their originals.
        manager.restoreChinaUnlock()
        XCTAssert(!manager.isChinaUnlockStaged && !manager.isChinaUnlockedInPreview,
                   "Restore clears the staged and unlocked state")
        XCTAssert(manager.changeCount == 0, "Restore unstages every change")
        guard let restored = manager.preview else { throw Failure(message: "Preview exists after restore") }
        XCTAssert(restored.matches(original), "Restored preview matches the original document")
        XCTAssert(try DeviceCacheOptions.flags(in: restored) == .restricted,
                   "Restore returns the eSIM flags to restricted")
        XCTAssert(restored.extra[GestaltKeys.regionCode] as? String == "CH",
                   "Restore returns RegionCode to CH")
        for key in Self.aiKeys {
            XCTAssert(restored.extra[key] == nil, "Restore removes AI key \(key)")
        }
        XCTAssert((restored.extra[Self.siriKey] as? NSNumber)?.intValue == 2,
                   "Restore preserves the device-specific Siri value")
        XCTAssert(restored.extra[GestaltKeys.modelNumber] as? String == "A3518",
                   "Restore preserves the model number")

        // The unlock can be staged again after a restore.
        manager.stageChinaUnlock()
        XCTAssert(manager.isChinaUnlockStaged && manager.changeCount == 3,
                   "Unlock stages again after a restore")
    }

    @MainActor
    func testChinaUnlockSubsetSelectionStagesOnlyChosenParts() throws {
        ChinaUnlockRegionMode.stored = .regionCodeOnly
        let original = try Self.fixture()
        let data = try original.encoded()
        let snapshot = DocumentSnapshot(data: data, document: original, source: .local, name: "fixture")
        let manager = GestaltManager()
        manager.loadSnapshotForTests(snapshot)

        // Region code only: eSIM flags stay restricted, and the
        // derived staged selection reports exactly that subset.
        XCTAssert(manager.stageChinaUnlock(selection: ChinaUnlockSelection(
            includeESIM: false, includeRegionCode: true, aiCapabilityIDs: [])))
        XCTAssert(manager.changeCount == 1,
                  "Region-only selection stages exactly one change, got \(manager.changeCount)")
        guard let regionOnly = manager.preview else { throw Failure(message: "Preview exists") }
        XCTAssert(try DeviceCacheOptions.flags(in: regionOnly) == .restricted,
                  "eSIM flags are untouched by a region-only selection")
        XCTAssert(regionOnly.extra[GestaltKeys.regionCode] as? String == "LL",
                  "Region-only selection sets LL")
        XCTAssert(manager.stagedChinaUnlockSelection == ChinaUnlockSelection(
            includeESIM: false, includeRegionCode: true, aiCapabilityIDs: []),
                  "Derived staged selection matches what was staged")
        XCTAssert(!manager.isChinaUnlockStaged,
                  "A subset does not read as the full one-tap staged state")

        // eSIM only: the region code stays CH.
        let manager2 = GestaltManager()
        manager2.loadSnapshotForTests(snapshot)
        XCTAssert(manager2.stageChinaUnlock(selection: ChinaUnlockSelection(
            includeESIM: true, includeRegionCode: false, aiCapabilityIDs: [])))
        XCTAssert(manager2.changeCount == 2,
                  "eSIM-only selection stages exactly the two flag bytes, got \(manager2.changeCount)")
        guard let esimOnly = manager2.preview else { throw Failure(message: "Preview exists") }
        XCTAssert(try DeviceCacheOptions.flags(in: esimOnly) == .enabled,
                  "eSIM-only selection enables the flags")
        XCTAssert(esimOnly.extra[GestaltKeys.regionCode] as? String == "CH",
                  "Region code is untouched by an eSIM-only selection")

        // The recommended starting selection is the checklist's
        // contract: eSIM + region on, five of seven AI items on.
        XCTAssert(ChinaUnlockSelection.recommended.includeESIM
                  && ChinaUnlockSelection.recommended.includeRegionCode)
        XCTAssert(ChinaUnlockSelection.recommended.aiCapabilityIDs == ChinaUnlock.recommendedAIIDs)
        XCTAssert(ChinaUnlock.recommendedAIIDs.count == 5)
        XCTAssert(ChinaUnlockSelection(includeESIM: false, includeRegionCode: false,
                                       aiCapabilityIDs: []).isEmpty)
    }

    @MainActor
    func testChinaUnlockRegionChoiceStagesTheChosenPreset() throws {
        ChinaUnlockRegionMode.stored = .regionCodeOnly
        let original = try Self.fixture()
        let data = try original.encoded()
        let snapshot = DocumentSnapshot(data: data, document: original, source: .local, name: "fixture")
        let manager = GestaltManager()
        manager.loadSnapshotForTests(snapshot)

        // A non-default region goes through the same staging and
        // write path: JP writes its code (J) as the single change,
        // and the derived staged selection round-trips the choice.
        let jp = ChinaUnlockSelection(
            includeESIM: false, includeRegionCode: true, aiCapabilityIDs: [], regionCodeID: "JP")
        XCTAssert(manager.stageChinaUnlock(selection: jp))
        XCTAssert(manager.changeCount == 1,
                  "Region-only JP selection stages exactly one change, got \(manager.changeCount)")
        XCTAssert(manager.preview?.extra[GestaltKeys.regionCode] as? String == "J",
                  "JP selection writes the J region code")
        XCTAssert(manager.stagedChinaUnlockSelection == jp,
                  "Derived staged selection reports the chosen region")

        // The classic one-tap keeps the US default.
        XCTAssert(ChinaUnlockSelection.full.regionCodeID == ChinaUnlock.regionCodeID)
        XCTAssert(ChinaUnlock.regionCodeID == "US")
    }

    func testChinaUnlockRegionChoiceStoredValidation() {
        let key = ChinaUnlockRegionChoice.userDefaultsKey
        let saved = UserDefaults.standard.string(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssert(ChinaUnlockRegionChoice.stored == "US",
                  "Unset choice defaults to US")
        ChinaUnlockRegionChoice.stored = "JP"
        XCTAssert(ChinaUnlockRegionChoice.stored == "JP")
        XCTAssert(ChinaUnlockRegionChoice.storedPreset.code == "J")
        ChinaUnlockRegionChoice.stored = "keep"
        XCTAssert(ChinaUnlockRegionChoice.stored == "US",
                  "The keep sentinel is not a region choice")
        ChinaUnlockRegionChoice.stored = "NOPE"
        XCTAssert(ChinaUnlockRegionChoice.stored == "US",
                  "An unknown id falls back to US")
    }

    @MainActor
    func testChinaUnlockNonNative() throws {
        // The region mode is a persisted user setting; pin the default
        // here so this test never inherits another run's opt-in Full US mode.
        ChinaUnlockRegionMode.stored = .regionCodeOnly
        let layout = MobileGestaltCacheLayout.originalProfile
        let original = try Self.fixture(productType: "iPhone14,7")
        let data = try original.encoded()
        let snapshot = DocumentSnapshot(data: data, document: original, source: .local, name: "fixture")
        let manager = GestaltManager()
        manager.loadSnapshotForTests(snapshot)
        XCTAssert(manager.chinaUnlockESIMLayoutError == nil,
                   "Supported layout: no eSIM layout error")
        XCTAssert(!manager.isChinaUnlockStaged && !manager.isChinaUnlockedInPreview,
                   "Fixture starts locked: eSIM restricted, region CH, AI absent")

        // One tap stages the full unlock on non-native hardware.
        manager.stageChinaUnlock()
        XCTAssert(manager.isChinaUnlockStaged, "Staged flag is set after one tap")
        XCTAssert(manager.isChinaUnlockedInPreview, "Preview shows the full unlock")
        guard let preview = manager.preview else { throw Failure(message: "Preview exists after staging") }
        XCTAssert(try DeviceCacheOptions.flags(in: preview) == .enabled,
                   "Preview enables eSIM: green-tea false, not-green-tea true")
        let before = original.root["CacheData"] as! Data
        let after = preview.root["CacheData"] as! Data
        XCTAssert(before.indices.filter { before[$0] != after[$0] } == [layout.greenTeaOffset, layout.notGreenTeaOffset].sorted(),
                   "Only the two eSIM bytes change in CacheData")
        XCTAssert(preview.extra[GestaltKeys.regionCode] as? String == "LL",
                   "Preview sets RegionCode to LL")
        XCTAssert(preview.extra[GestaltKeys.regionInfo] as? String == "CH/A"
                   && preview.extra[GestaltKeys.legacyRegionInfo] as? String == "CH/A",
                   "Sales-region suffixes stay CH/A")
        for key in Self.aiKeys {
            // Each AI key stages its capability's own value: boolean
            // true for six keys, SiriMode=2 for the siriAIMode key.
            let expected = ChinaUnlock.aiCapabilities
                .first { $0.keys.contains(key) }?.values[key] as? NSNumber
            XCTAssert((preview.extra[key] as? NSNumber)?.intValue == (expected?.intValue ?? 1),
                       "Preview enables AI key \(key) to its staged value")
        }
        XCTAssert(manager.chinaUnlockAIEnabledCount == 7, "All seven AI presets read as enabled")
        XCTAssert((preview.extra[Self.siriKey] as? NSNumber)?.intValue == 2,
                   "siriOnDevice keeps its device-specific value")
        XCTAssert((manager.choices["siriOnDevice"] ?? .keep) == .keep,
                   "siriOnDevice is never staged by China Unlock")
        XCTAssert(preview.extra[GestaltKeys.modelNumber] as? String == "A3518"
                   && manager.modelID == "keep",
                   "Model number is untouched")
        XCTAssert(manager.regionID == "keep", "Sales Region stays keep")
        // Boundary: staging touches exactly the eight CacheExtra keys of
        // the ten-item scope (region code + seven AI keys) and no other
        // field, added or removed.
        let changedKeys = Set(original.extra.keys).union(preview.extra.keys).filter { key in
            let before = original.extra[key] as? NSObject
            let after = preview.extra[key] as? NSObject
            return (before?.isEqual(after) ?? (after == nil)) == false
        }
        XCTAssert(changedKeys == Set([GestaltKeys.regionCode] + Self.aiKeys),
                   "Staging changes exactly region + seven AI keys, got \(changedKeys.sorted())")
        // 8 CacheExtra keys (region code + 7 AI keys) + 2 cache bytes.
        XCTAssert(manager.changeCount == 10,
                   "Staged change count is 10, got \(manager.changeCount)")

        // Staging twice is idempotent.
        manager.stageChinaUnlock()
        XCTAssert(manager.changeCount == 10, "Staging the unlock twice does not duplicate changes")

        // One-tap restore returns all three groups to their originals.
        manager.restoreChinaUnlock()
        XCTAssert(!manager.isChinaUnlockStaged && !manager.isChinaUnlockedInPreview,
                   "Restore clears the staged and unlocked state")
        XCTAssert(manager.changeCount == 0, "Restore unstages every change")
        guard let restored = manager.preview else { throw Failure(message: "Preview exists after restore") }
        XCTAssert(restored.matches(original), "Restored preview matches the original document")
        XCTAssert(try DeviceCacheOptions.flags(in: restored) == .restricted,
                   "Restore returns the eSIM flags to restricted")
        XCTAssert(restored.extra[GestaltKeys.regionCode] as? String == "CH",
                   "Restore returns RegionCode to CH")
        for key in Self.aiKeys {
            XCTAssert(restored.extra[key] == nil, "Restore removes AI key \(key)")
        }
        XCTAssert((restored.extra[Self.siriKey] as? NSNumber)?.intValue == 2,
                   "Restore preserves the device-specific Siri value")
        XCTAssert(restored.extra[GestaltKeys.modelNumber] as? String == "A3518",
                   "Restore preserves the model number")

        // The unlock can be staged again after a restore.
        manager.stageChinaUnlock()
        XCTAssert(manager.isChinaUnlockStaged && manager.changeCount == 10,
                   "Unlock stages again after a restore")
    }

    @MainActor
    func testChangeCountMatchesItsParts() throws {
        // The region mode is a persisted user setting; pin the default
        // here so this test never inherits another run's opt-in Full US mode.
        ChinaUnlockRegionMode.stored = .regionCodeOnly
        let manager = GestaltManager()
        XCTAssertEqual(manager.changeCount, 0, "No document: nothing is staged")
        let original = try Self.fixture(productType: "iPhone14,7")
        let snapshot = DocumentSnapshot(data: try original.encoded(), document: original, source: .local, name: "changeCount fixture")
        manager.loadSnapshotForTests(snapshot)
        XCTAssertEqual(manager.changeCount, 0, "Loaded, nothing staged: the count is 0")
        XCTAssert(manager.stageChinaUnlock(), "Staging the full unlock succeeds")
        // changeCount builds the preview once now (Stage 3), but the
        // value is still exactly the staged CacheExtra keys plus the
        // staged CacheData changes — the two parts it used to sum from
        // two separate preview builds.
        XCTAssertEqual(manager.changeCount, manager.changeKeys.count + manager.cacheDataChanges.count,
                       "changeCount equals staged keys plus staged cache changes")
        XCTAssertGreaterThan(manager.changeCount, 0, "Staging the unlock changes something")
        XCTAssertEqual(manager.changeCount, 10, "The full unlock stages exactly 10 items")
        XCTAssertEqual(manager.changeKeys.count, 8, "Eight CacheExtra keys change (region + seven AI keys)")
        XCTAssertEqual(manager.cacheDataChanges.count, 2, "Two CacheData bytes change (the eSIM flags)")
    }
}
