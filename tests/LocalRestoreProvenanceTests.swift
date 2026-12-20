import Foundation
import XCTest
@testable import GestaltX

final class LocalRestoreProvenanceTests: XCTestCase {
    struct Failure: Error { let message: String }

    func testLocalRestoreProvenance() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        let device = directory.appendingPathComponent("device.plist")
        func fixture(_ serial: String, _ value: String) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: [
                "CacheExtra": ["VasUgeSzVyHdB27g2XpN0g": serial, "setting": value],
                "CacheUUID": "same-layout", "CacheVersion": "same-version", "CacheData": Data([0, 1, 2])
            ], format: .binary, options: 0)
        }
        let initialBytes = try fixture("current-device", "original")
        try initialBytes.write(to: device)
        let store = GestaltFileStore(deviceURL: device, backupDirectory: directory.appendingPathComponent("backups"),
                                     deviceID: "provenance-fixture", acquire: { 1 }, release: { _ in })
        let live = try await store.loadDevice()
        var verified = try await store.loadLocal(data: initialBytes, name: "verified-export.plist")
        verified.ownershipVerified = true
        var edit = verified.document
        // "setting" is not a staged key (Stage 5 §3.4 allowlist
        // gate); the region code is staged.
        edit.set("local edit", for: GestaltKeys.regionCode)
        let savedEdit = try await store.commit(edit, expected: verified)
        XCTAssert(savedEdit.ownershipVerified, "Ordinary edits preserve a verified import's ownership")

        let untrustedBytes = try fixture("foreign-device", "unverified backup")
        let untrusted = try await store.loadLocal(data: untrustedBytes, name: "foreign.plist")
        try await store.backup(untrusted)
        let record = try await store.backups().first { $0.source == .local && $0.reason == "Manual backup" }!
        let replacement = try GestaltDocument(data: await store.backupData(record))
        let restored = try await store.commit(replacement, expected: savedEdit, restoring: record)
        XCTAssert(restored.source == .local && restored.document.matches(replacement), "Unverified backups remain available for local editing")
        XCTAssert(!restored.ownershipVerified, "A replacement backup must not inherit the previous import's device ownership")
        do {
            _ = try await store.restoreVerifiedImport(restored, expected: live)
            throw Failure(message: "The replacement backup incorrectly qualified as a verified import")
        } catch let failure as GestaltFailure {
            XCTAssert(failure.key == "This plist's device proof could not be verified on this device.", "Reject replacement at the ownership gate")
        }
        XCTAssert(try Data(contentsOf: device) == initialBytes, "Local replacement never writes the device")

        var anotherEdit = restored.document
        anotherEdit.set("further edit", for: GestaltKeys.regionCode)
        let stillUnverified = try await store.commit(anotherEdit, expected: restored)
        XCTAssert(!stillUnverified.ownershipVerified, "Later edits cannot regain the discarded ownership")
        let identical = try await store.commit(verified.document, expected: verified, restoring: record)
        XCTAssert(!identical.ownershipVerified, "A backup replacement requires fresh verification even when its values happen to match")

        // --- P0-2 backup provenance ---
        let provenanceDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: provenanceDir, withIntermediateDirectories: true)
        let provenanceDevice = provenanceDir.appendingPathComponent("device.plist")
        try initialBytes.write(to: provenanceDevice)
        let writingStore = GestaltFileStore(deviceURL: provenanceDevice,
                                            backupDirectory: provenanceDir.appendingPathComponent("backups"),
                                            deviceID: "provenance-writing", acquire: { 1 }, release: { _ in },
                                            writeData: { data, url in try data.write(to: url) })
        let liveSnapshot = try await writingStore.loadDevice()
        XCTAssert(liveSnapshot.provenance == .firstRead,
                   "A live device snapshot is first-read state, not factory state")
        let importedSnapshot = try await writingStore.loadLocal(data: initialBytes, name: "imported.plist")
        XCTAssert(importedSnapshot.provenance == .importedHistory,
                   "A locally opened file is imported history, not factory state")

        // A pre-write backup records pre-modification provenance, and it
        // survives the JSON round-trip through the backup listing.
        var deviceEdit = liveSnapshot.document
        deviceEdit.set("edited", for: GestaltKeys.regionCode)
        _ = try await writingStore.commit(deviceEdit, expected: liveSnapshot)
        let writtenBackups = try await writingStore.backups()
        XCTAssert(writtenBackups.first { $0.reason == "Before applying" }?.provenance == .preModification,
                   "A backup taken before applying records pre-modification provenance")
        XCTAssert(writtenBackups.first { $0.reason == "Initial backup" }?.provenance == .firstRead,
                   "The initial backup keeps first-read provenance after later writes")

        // Manual backups record what they read: live device reads are
        // first-read state; local snapshots are imported history.
        try await writingStore.backup(liveSnapshot)
        let manualDevice = try await writingStore.backups().first { $0.reason == "Manual backup" && $0.source == .device }
        XCTAssert(manualDevice?.provenance == .firstRead,
                   "A manual backup of the live device is first-read state")
        let localSnapshot = try await writingStore.loadLocal(data: initialBytes, name: "manual-local.plist")
        try await writingStore.backup(localSnapshot)
        let manualLocal = try await writingStore.backups().first { $0.reason == "Manual backup" && $0.source == .local }
        XCTAssert(manualLocal?.provenance == .importedHistory,
                   "A manual backup of a local file is imported history")

        // A verified import is saved as imported history even though it is
        // stored as a device backup for the restore mechanics, and the
        // restored snapshot carries that provenance.
        let changedBytes = try fixture("current-device", "imported-change")
        var imported = try await writingStore.loadLocal(data: changedBytes, name: "verified-import.plist")
        imported.ownershipVerified = true
        let currentLive = try await writingStore.loadDevice()
        let restoredVerified = try await writingStore.restoreVerifiedImport(imported, expected: currentLive)
        XCTAssert(restoredVerified.provenance == .importedHistory,
                   "A restored verified import carries imported-history provenance")
        let verifiedRecord = try await writingStore.backups().first { $0.reason == "Verified import" }
        XCTAssert(verifiedRecord?.provenance == .importedHistory && verifiedRecord?.source == .device,
                   "A verified import is recorded as imported history, not as a device-origin backup")
        let beforeRestoring = try await writingStore.backups().first { $0.reason == "Before restoring" }
        XCTAssert(beforeRestoring?.provenance == .preModification,
                   "Restoring first records the pre-restoration state")
    }
}

extension LocalRestoreProvenanceTests {
    @MainActor
    func testManagerImportSelectionConsentAndReopenInWorkspace() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let library = root.appendingPathComponent("library")
        let device = root.appendingPathComponent("fixture.plist")
        let pick = root.appendingPathComponent("首次备份")
        let initial = try CoreModuleFixtures.document(extra: ["fixture": "initial"]).encoded()
        let other = try CoreModuleFixtures.document(extra: ["fixture": "second"]).encoded()
        let current = try CoreModuleFixtures.document(extra: ["fixture": "live"]).encoded()
        try initial.write(to: device)
        let store = GestaltFileStore(deviceURL: device, backupDirectory: library, deviceID: "fixture",
                                     acquire: { 1 }, release: { _ in }, mirrorsSystemVault: false,
                                     writeData: { data, url in try data.write(to: url) })
        let original = try await store.loadDevice()
        try other.write(to: device)
        try await store.backup(original)
        try current.write(to: device)
        func manager() -> GestaltManager {
            GestaltManager(deviceStore: store, library: library, installation: "fixture", restoreBuild: { "24C5037i" })
        }
        let model = manager()
        try initial.write(to: pick)
        let firstPick = await model.prepareSandboxBackupExport(pick)
        let first = try XCTUnwrap(firstPick)
        XCTAssertEqual(first.proof, .recordedDigest)
        try other.write(to: pick)
        let nextPick = await model.prepareSandboxBackupExport(pick)
        let second = try XCTUnwrap(nextPick)
        guard case .cancelled = await model.saveSandboxBackup(first, acceptLegacy: false) else {
            return XCTFail("An earlier pick must be invalidated")
        }
        guard case .saved(let secondCard) = await model.saveSandboxBackup(second, acceptLegacy: false) else {
            return XCTFail("The current pick was not saved")
        }
        XCTAssertEqual(secondCard.sha256, BackupEngine.sha256Hex(of: other))
        let again = await model.prepareSandboxBackupExport(pick)
        guard case .existing(let duplicate) = await model.saveSandboxBackup(try XCTUnwrap(again), acceptLegacy: false) else {
            return XCTFail("The same card must be returned")
        }
        XCTAssertEqual(secondCard, duplicate)
        try initial.write(to: pick)
        let reselection = await model.prepareSandboxBackupExport(pick)
        guard case .saved(let firstCard) = await model.saveSandboxBackup(try XCTUnwrap(reselection), acceptLegacy: false) else {
            return XCTFail("Same name with different contents requires a second card")
        }
        XCTAssertNotEqual(firstCard.id, secondCard.id)
        XCTAssertEqual(model.backups.filter(\.isImportedCard).count, 2)
        let premature = await model.restore(firstCard, previewDigest: firstCard.sha256)
        XCTAssertFalse(premature)
        let diff = await model.previewDeviceRestore(firstCard)
        let wrong = await model.restore(secondCard, previewDigest: try XCTUnwrap(diff).digest)
        XCTAssertFalse(wrong)
        XCTAssertEqual(try Data(contentsOf: device), current)
        let immediate = await model.previewDeviceRestore(firstCard)
        let restored = await model.restore(firstCard, previewDigest: try XCTUnwrap(immediate).digest)
        XCTAssertTrue(restored, "\(String(describing: model.lastRestoreReport))")
        XCTAssertNotNil(model.lastRestoreReport?.preWriteBackup)
        let restarted = manager()
        await restarted.reloadBackups()
        XCTAssertEqual(restarted.recentRestore?.id, firstCard.id)
        await restarted.recheckRestoration()
        XCTAssertNotNil(restarted.recheckResult)
        XCTAssertTrue(restarted.backups.contains(secondCard))
        await restarted.openBackup(secondCard)
        XCTAssertFalse(restarted.sourceIsDevice)
        let preview = await restarted.previewDeviceRestore(secondCard)
        XCTAssertEqual(preview?.fieldChanges, 1)
        let later = await restarted.restore(secondCard, previewDigest: try XCTUnwrap(preview).digest)
        XCTAssertTrue(later)
        XCTAssertTrue(restarted.sourceIsDevice)
        XCTAssertTrue(try GestaltDocument(data: Data(contentsOf: device)).matches(GestaltDocument(data: other)))
        let originalRecord = try XCTUnwrap(restarted.backups.first(where: \.isOriginalBackup))
        let untouched = try await store.backupData(originalRecord)
        XCTAssertEqual(untouched, initial)
        XCTAssertEqual(try Data(contentsOf: pick), initial)
        // A failed later save must never resolve to the preceding success.
        let selected = await restarted.prepareSandboxBackupExport(pick)
        let cardURL = library.appendingPathComponent(firstCard.filename)
        try Data([0]).write(to: cardURL)
        guard case .failed = await restarted.saveSandboxBackup(try XCTUnwrap(selected), acceptLegacy: false) else {
            return XCTFail("A mismatching stored payload must not be reused or overwritten")
        }
        XCTAssertNil(restarted.lastSandboxRestore)
        XCTAssertNotNil(restarted.backupIssue)
        XCTAssertEqual(try Data(contentsOf: cardURL), Data([0]))
        XCTAssertEqual(try Data(contentsOf: pick), initial)
    }
}
