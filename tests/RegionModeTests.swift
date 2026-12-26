import Foundation
import XCTest
@testable import GestaltX

/// Offline tests for the region mode choice: the US regulatory
/// model mapping (refuses unknown models) and the one-tap unlock.
/// Region-code-only staging is exactly the 10 items on non-native
/// hardware — and exactly the 3 non-AI items on hardware that
/// natively supports Apple Intelligence, where the seven AI keys
/// are skipped. Full US staging (user-selected) additionally
/// writes the sales-region suffix and, when the separate
/// US-model switch is on (its own opt-in since the 2026-12-26
/// iMessage investigation split it out of the mode), for a device
/// with a verified mapping entry, the mapped US regulatory model
/// number in the same batch; an unmapped device stages no model
/// number, never a guessed one. No device or signing is needed.
final class RegionModeTests: XCTestCase {
    struct Failure: Error { let message: String }

    /// China-mainland fixture: region CH with CH/A suffixes, Air model
    /// number A3518 (China mainland), product type iPhone18,1.
    func fixture(productType: String = "iPhone18,1",
                        modelNumber: String = "A3518") throws -> GestaltDocument {
        let layout = MobileGestaltCacheLayout.originalProfile
        var cache = Data(count: layout.byteCount)
        cache[layout.greenTeaOffset] = 1
        cache[layout.notGreenTeaOffset] = 0
        cache[layout.validityOffset(for: layout.greenTeaIndex)] = 1
        cache[layout.validityOffset(for: layout.notGreenTeaIndex)] = 1
        return try GestaltDocument(data: PropertyListSerialization.data(fromPropertyList: [
            "CacheVersion": "24C5037i", "CacheUUID": layout.uuid,
            "CacheData": cache,
            "CacheExtra": [
                GestaltKeys.productType: productType,
                GestaltKeys.regionCode: "CH",
                GestaltKeys.regionInfo: "CH/A",
                GestaltKeys.legacyRegionInfo: "CH/A",
                GestaltKeys.modelNumber: modelNumber,
            ],
        ], format: .binary, options: 0))
    }

    @MainActor
    func testRegionMode() throws {
        // Mapping table spot checks (original reg model first, then
        // product type; unknown models refused, never guessed).
        XCTAssert(USRegulatoryModelMapping.usRegulatoryModel(originalRegModel: "A3718", productType: "iPhone19,3") == "A3473",
                   "A3718 (18 Pro Max China) maps to US A3473")
        XCTAssert(USRegulatoryModelMapping.usRegulatoryModel(originalRegModel: "A3518", productType: "iPhone18,1") == "A3260",
                   "A3518 (Air China) maps to US A3260, not the product-type fallback A3256")
        XCTAssert(USRegulatoryModelMapping.usRegulatoryModel(originalRegModel: nil, productType: "iPhone18,4") == "A3260",
                   "Product-type fallback maps iPhone18,4 to US A3260")
        XCTAssert(USRegulatoryModelMapping.usRegulatoryModel(originalRegModel: "A9999", productType: "iPhone99,9") == nil,
                   "Unknown model and product type map to nil, never a guessed A-number")
        XCTAssert(USRegulatoryModelMapping.usRegulatoryModel(originalRegModel: nil, productType: "iPad16,1") == nil,
                   "iPads map to nil: the unlock is iPhone-focused")

        // Default mode stays region-code-only: staging is byte-identical
        // to the 3-item unlock on this native fixture (verified in
        // ChinaUnlockTests).
        ChinaUnlockRegionMode.stored = .regionCodeOnly
        let original = try fixture()
        let snapshot = DocumentSnapshot(data: try original.encoded(), document: original,
                                        source: .local, name: "fixture")
        let manager = GestaltManager()
        manager.loadSnapshotForTests(snapshot)
        XCTAssert(manager.chinaUnlockRegionMode == .regionCodeOnly,
                   "Default region mode is region-code-only")
        manager.stageChinaUnlock()
        XCTAssert(manager.changeCount == 3 && manager.regionID == "keep",
                   "Region-code-only staging still changes exactly 3 items on native hardware")

        // Full US mode stages the sales-region suffix and the mapped
        // US model number in the same batch as the region code: the
        // 3 region-code-only items on this native fixture, plus both
        // suffixes and the model number (A3518 Air China → A3260).
        ChinaUnlockRegionMode.stored = .fullUS
        ChinaUnlockUSModelSetting.stored = true
        let fullUS = GestaltManager()
        fullUS.loadSnapshotForTests(snapshot)
        XCTAssert(fullUS.chinaUnlockRegionMode == .fullUS, "Stored Full US mode is picked up")
        fullUS.stageChinaUnlock()
        guard let preview = fullUS.preview else { throw Failure(message: "Preview exists after Full US staging") }
        XCTAssert(preview.extra[GestaltKeys.regionCode] as? String == "LL",
                   "Full US sets RegionCode to LL")
        XCTAssert(preview.extra[GestaltKeys.regionInfo] as? String == "LL/A"
                   && preview.extra[GestaltKeys.legacyRegionInfo] as? String == "LL/A",
                   "Full US writes LL/A into both sales-region suffixes")
        XCTAssert(preview.extra[GestaltKeys.modelNumber] as? String == "A3260",
                   "Full US writes the mapped US model number A3260")
        XCTAssert(fullUS.isChinaUnlockedInPreview, "Full US preview reads as unlocked")
        XCTAssert(fullUS.changeCount == 6 && fullUS.regionID == "US" && fullUS.modelID == "A3260",
                   "Full US staging changes exactly 6 items on native hardware, got \(fullUS.changeCount)")

        // Restore after staging returns the original document.
        fullUS.restoreChinaUnlock()
        guard let restored = fullUS.preview else { throw Failure(message: "Preview exists after restore") }
        XCTAssert(restored.matches(original), "Restore returns the original document")
        XCTAssert(restored.extra[GestaltKeys.regionInfo] as? String == "CH/A"
                   && restored.extra[GestaltKeys.legacyRegionInfo] as? String == "CH/A"
                   && restored.extra[GestaltKeys.modelNumber] as? String == "A3518",
                   "Restore returns suffixes and model number to their originals")

        // Unknown device in Full US mode: the one-tap stages the 10
        // items plus the two sales-region suffixes, but no model
        // number — the mapping has no entry for it, and a guessed
        // A-number is never written.
        ChinaUnlockRegionMode.stored = .fullUS
        let unknownOriginal = try fixture(productType: "iPhone99,9", modelNumber: "A9999")
        let unknownSnapshot = DocumentSnapshot(data: try unknownOriginal.encoded(), document: unknownOriginal,
                                               source: .local, name: "unknown fixture")
        let unknown = GestaltManager()
        unknown.loadSnapshotForTests(unknownSnapshot)
        unknown.stageChinaUnlock()
        guard let unknownPreview = unknown.preview else { throw Failure(message: "Preview exists for unknown device") }
        XCTAssert(unknownPreview.extra[GestaltKeys.regionCode] as? String == "LL"
                   && unknownPreview.extra[GestaltKeys.regionInfo] as? String == "LL/A"
                   && unknownPreview.extra[GestaltKeys.legacyRegionInfo] as? String == "LL/A",
                   "Unknown device stages the region code and the sales-region suffixes")
        XCTAssert(unknownPreview.extra[GestaltKeys.modelNumber] as? String == "A9999",
                   "Unknown device leaves the model number untouched")
        XCTAssert(unknown.changeCount == 12,
                   "Unknown device stages exactly 12 items, got \(unknown.changeCount)")
        XCTAssert(unknown.isChinaUnlockedInPreview,
                   "Unknown device still reads as unlocked")

        ChinaUnlockRegionMode.stored = .regionCodeOnly
        ChinaUnlockUSModelSetting.stored = false
    }
}
