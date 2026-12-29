import Foundation
import XCTest
@testable import GestaltX

/// Audit batch 2 (2026-12-29): anchor/backup/spoof/restore
/// cluster. Covers the manifest anti-self-wipe merge rule
/// (P1-1), the spoof mode-switch field clearing (P2-3), the
/// China Unlock subset re-stage reset (P2-4) and the staged
/// Gestalt state relaunch round trip (stability #2). The
/// Keychain-backed writes themselves are verified by read-back
/// inside DeviceAnchor; the pure decision logic is what is
/// pinned here, so these tests never depend on a live Keychain.
final class AuditBatch2Tests: XCTestCase {
    struct Failure: Error { let message: String }

    // MARK: P1-1 — the backup manifest only ever grows

    func testAnchorManifestMergeKeepsExistingOnEmptyRefresh() {
        let a = DeviceAnchor.ManifestEntry(name: "Original-2026-12-01", savedAt: Date(timeIntervalSince1970: 100))
        let b = DeviceAnchor.ManifestEntry(name: "Original-2026-12-20", savedAt: Date(timeIntervalSince1970: 200))
        // The reinstall first-launch scenario: the local backup
        // list is empty, the anchor holds the previous install's
        // manifest — the refresh must not touch it.
        XCTAssertEqual(DeviceAnchor.mergedManifest(existing: [a, b], adding: []), [a, b],
                       "Empty refresh leaves the anchored manifest untouched")
        // New entries union in, sorted, without duplicating.
        XCTAssertEqual(DeviceAnchor.mergedManifest(existing: [a], adding: [b, a]), [a, b],
                       "Merge is a sorted union by entry identity")
        XCTAssertEqual(DeviceAnchor.mergedManifest(existing: [], adding: [b, a]), [a, b],
                       "First population sorts by date")
    }

    // MARK: P2-3 — switching spoof modes clears the old mode's keys

    private func spoofBackup(absent: [String] = []) -> R2IdentityBackup {
        var values: [String: String] = [
            R2SiriAISpoof.productTypeKey: "iPhone14,7",
            R2SiriAISpoof.hardwareModelKey: "D27AP",
            R2SiriAISpoof.cpuModelKey: "t8112",
        ]
        for key in absent { values[key] = nil }
        return R2IdentityBackup(
            purpose: R2SiriAISpoof.backupPurpose,
            savedAt: Date(timeIntervalSince1970: 1_700_000_000),
            detectedProductType: "iPhone14,7",
            valuesJSON: values, absentKeys: absent,
            regionCodeOriginal: "CH")
    }

    func testSpoofClearingRestoresKeysOutsideTheNewWriteSet() {
        // Full mode was staged: all three identity keys hold the
        // target's values and the region code was staged to LL.
        let current: [String: Any] = [
            R2SiriAISpoof.productTypeKey: "iPhone16,1",
            R2SiriAISpoof.hardwareModelKey: "D83AP",
            R2SiriAISpoof.cpuModelKey: "t8130",
            R2SiriAISpoof.regionCodeKey: "LL",
        ]
        let backup = spoofBackup()
        // Switching to identity-light (writes productType only,
        // region staged alongside): hardware model and CPU model
        // return to the originals, product type stays the mode's
        // business, region stays staged.
        let light: Set<String> = [R2SiriAISpoof.groupFlagKey, R2SiriAISpoof.productTypeKey, R2SiriAISpoof.siriModeKey]
        let cleared = R2SiriAISpoof.stageClearing(backup: backup, current: current, writeSet: light, regionStaged: true)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: cleared.fields.map { ($0.key, $0.value) }),
                       [R2SiriAISpoof.hardwareModelKey: "D27AP", R2SiriAISpoof.cpuModelKey: "t8112"],
                       "Keys outside the new mode's write set return to the backup originals")
        XCTAssert(cleared.removals.isEmpty)
        // Same switch without a region stage: the region code
        // still is NOT written back — the current value already
        // is the unlock code, and clearing never restores over
        // it (audit round 2 A-P1-1: regionStage returns nil for
        // an already-LL document, which must not be read as
        // "region free to restore"; the earlier version of this
        // test pinned exactly that confused reading).
        let clearedNoRegion = R2SiriAISpoof.stageClearing(backup: backup, current: current, writeSet: light, regionStaged: false)
        XCTAssertNil(clearedNoRegion.fields.first { $0.key == R2SiriAISpoof.regionCodeKey },
                     "An already-unlock region code is never restored back to the China original")
        // A region value that is neither the original nor the
        // unlock code (staged by some other flow) still returns
        // to the recorded original when this stage does not
        // stage the region.
        var foreignRegion = current
        foreignRegion[R2SiriAISpoof.regionCodeKey] = "JP"
        let clearedForeign = R2SiriAISpoof.stageClearing(backup: backup, current: foreignRegion, writeSet: light, regionStaged: false)
        XCTAssertEqual(clearedForeign.fields.first { $0.key == R2SiriAISpoof.regionCodeKey }?.value, "CH",
                       "A foreign region value returns to the recorded original when the new stage does not stage it")
        // Capability-only (writes no identity key): the product
        // type is cleared back as well.
        let capabilityOnly: Set<String> = [R2SiriAISpoof.groupFlagKey, R2SiriAISpoof.siriModeKey]
        let clearedCap = R2SiriAISpoof.stageClearing(backup: backup, current: current, writeSet: capabilityOnly, regionStaged: true)
        XCTAssertEqual(clearedCap.fields.first { $0.key == R2SiriAISpoof.productTypeKey }?.value, "iPhone14,7",
                       "Capability-only clearing restores the product type too")
    }

    func testSpoofClearingRemovesOriginallyAbsentKeys() {
        // The hardware model key did not exist before the first
        // spoof; clearing must REMOVE it, not write a value.
        // The current document models that first (full) spoof
        // faithfully: every identity key holds the target's
        // value, including the one that was originally absent.
        // (An earlier version of this fixture put only the
        // hardware key in `current`, which made the CPU key
        // look untouched and contradicted the function's
        // contract — every non-written key returns to its
        // recorded state, value or absence.)
        let backup = spoofBackup(absent: [R2SiriAISpoof.hardwareModelKey])
        let current: [String: Any] = [
            R2SiriAISpoof.productTypeKey: "iPhone16,1",
            R2SiriAISpoof.hardwareModelKey: "D83AP",
            R2SiriAISpoof.cpuModelKey: "t8130",
        ]
        let light: Set<String> = [R2SiriAISpoof.groupFlagKey, R2SiriAISpoof.productTypeKey, R2SiriAISpoof.siriModeKey]
        let cleared = R2SiriAISpoof.stageClearing(backup: backup, current: current, writeSet: light, regionStaged: true)
        XCTAssertEqual(cleared.removals, [R2SiriAISpoof.hardwareModelKey],
                       "Originally absent keys are removed, never value-restored")
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: cleared.fields.map { ($0.key, $0.value) }),
                       [R2SiriAISpoof.cpuModelKey: "t8112"],
                       "The other non-written key still returns to its recorded original")
    }

    // MARK: P2-4 — a subset re-stage un-stages what it deselects

    @MainActor
    func testChinaUnlockSubsetAfterFullUnstagesDeselected() throws {
        ChinaUnlockRegionMode.stored = .regionCodeOnly
        let original = try ChinaUnlockTests.fixture(productType: "iPhone14,7")
        let snapshot = DocumentSnapshot(data: try original.encoded(), document: original, source: .local, name: "stacking fixture")
        let manager = GestaltManager()
        manager.loadSnapshotForTests(snapshot)

        // Full unlock first (the stacking scenario).
        XCTAssert(manager.stageChinaUnlock())
        XCTAssertEqual(manager.stagedChinaUnlockSelection, .full)
        XCTAssertEqual(manager.cacheOptionChoice, .enable)

        // Then a subset: region + the first AI item only, no eSIM.
        let subset = ChinaUnlockSelection(includeESIM: false, includeRegionCode: true, aiCapabilityIDs: ["ai"])
        XCTAssert(manager.stageChinaUnlock(selection: subset))
        XCTAssertEqual(manager.stagedChinaUnlockSelection, subset,
                       "The staged selection reads back as exactly the subset")
        for id in ChinaUnlock.aiCapabilityIDs where id != "ai" {
            XCTAssertEqual(manager.choices[id] ?? .keep, .keep,
                           "Deselected \(id) is reset to keep, not left enabled")
        }
        XCTAssertEqual(manager.cacheOptionChoice, .keep,
                       "Deselected eSIM returns to keep")

        guard let preview = manager.preview else { throw Failure(message: "Preview exists after subset staging") }
        XCTAssert(try DeviceCacheOptions.flags(in: preview) == .restricted,
                  "Preview no longer enables eSIM after it was deselected")
        // The selected item is staged; every deselected AI key is
        // absent again — including the ones the baseline repair
        // had filled into the working document during the full
        // stage.
        XCTAssertNotNil(preview.extra[ChinaUnlockTests.aiKeys[0]],
                        "The selected AI item stays staged")
        for key in ChinaUnlockTests.aiKeys.dropFirst() {
            XCTAssertNil(preview.extra[key],
                         "Deselected AI key \(key) must not be written")
        }
        XCTAssertEqual(preview.extra[GestaltKeys.regionCode] as? String, "LL",
                       "The selected region part stays staged")
    }

    // MARK: Stability #2 — staged Gestalt state survives a relaunch

    @MainActor
    func testStagedStateRoundTripAcrossManagers() throws {
        ChinaUnlockRegionMode.stored = .regionCodeOnly
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("audit-batch2-\(UUID().uuidString)", isDirectory: true)
        let library = root.appendingPathComponent("Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let original = try ChinaUnlockTests.fixture(productType: "iPhone14,7")
        let snapshot = DocumentSnapshot(data: try original.encoded(), document: original, source: .local, name: "roundtrip fixture")

        // Session one: load and stage; the record lands on disk.
        let first = GestaltManager(library: library)
        first.loadSnapshotForTests(snapshot)
        XCTAssert(first.stageChinaUnlock())
        let stagedCount = first.changeCount
        XCTAssert(stagedCount > 0)
        let recordURL = root.appendingPathComponent("StagedGestaltState.v1.json")
        XCTAssert(FileManager.default.fileExists(atPath: recordURL.path),
                  "Staging persists a relaunch record next to the backups")

        // Session two (a relaunch): the same baseline restores
        // the staged changes and flags them as restored.
        let second = GestaltManager(library: library)
        second.loadSnapshotRestoringStagedStateForTests(snapshot)
        XCTAssert(second.restoredStagedChanges,
                  "Relaunch flags the restored staged changes for the review banner")
        XCTAssertEqual(second.changeCount, stagedCount,
                       "Restored change count matches the staged session")
        XCTAssertEqual(second.preview?.extra[GestaltKeys.regionCode] as? String, "LL",
                       "Restored preview carries the staged region code")

        // A different baseline must not inherit the record —
        // and the stale record is deleted, not left for a third
        // baseline to trip over.
        let other = try ChinaUnlockTests.fixture(productType: "iPhone15,2")
        let otherSnapshot = DocumentSnapshot(data: try other.encoded(), document: other, source: .local, name: "other fixture")
        let third = GestaltManager(library: library)
        third.loadSnapshotRestoringStagedStateForTests(otherSnapshot)
        XCTAssertFalse(third.restoredStagedChanges,
                       "A record bound to another baseline is never restored")
        XCTAssertEqual(third.changeCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: recordURL.path),
                       "The mismatched record is deleted")

        let fourth = GestaltManager(library: library)
        fourth.loadSnapshotRestoringStagedStateForTests(snapshot)
        XCTAssertFalse(fourth.restoredStagedChanges,
                       "Once deleted, the record does not come back for the original baseline either")
    }
}
