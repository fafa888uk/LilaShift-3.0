import Foundation
import XCTest
@testable import GestaltX

final class UnchangedRestoreTests: XCTestCase {
    struct Failure: Error { let message: String }
    final class Trace: @unchecked Sendable { var writes = 0; var acquisitions = 0; var releases = 0 }

    func testDeviceLeaseReleasesOnFailureAndDoesNotRunWithDeniedHandle() {
        let trace = Trace()
        let allowed = DeviceAccessLease(acquire: { 1 }, release: { _ in trace.releases += 1 })
        XCTAssertThrowsError(try allowed.withAccess { () throws -> Void in throw Failure(message: "fixture operation failed") })
        XCTAssertEqual(trace.releases, 1)

        let denied = DeviceAccessLease(acquire: { -1 }, release: { _ in trace.releases += 1 })
        XCTAssertThrowsError(try denied.withAccess { trace.writes += 1 }) { error in
            XCTAssertEqual(error as? DeviceAccessLease.Failure, .denied)
        }
        XCTAssertEqual(trace.releases, 1)
        XCTAssertEqual(trace.writes, 0)
    }

    func testInterruptedJournalClassifiesBytesWithoutClaimingSynchronization() throws {
        let original = Data("before".utf8), intended = Data("after".utf8)
        let backupID = UUID()
        var journal = DeviceWriteJournal(backupID: backupID, original: original, intended: intended)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "journal.json")
        XCTAssertNil(try DeviceWriteJournal.load(from: url))
        try journal.save(to: url)
        journal = try XCTUnwrap(DeviceWriteJournal.load(from: url))
        XCTAssertEqual(journal.backupID, backupID)
        XCTAssertEqual(journal.backupFile, backupID.uuidString + ".plist")
        XCTAssertTrue(journal.needsInspection)
        journal.observe(Data("partially written".utf8))
        XCTAssertEqual(journal.stage, .requiresReview)
        journal.observe(original)
        XCTAssertEqual(journal.stage, .originalObserved)
        journal.observe(intended)
        XCTAssertEqual(journal.stage, .intendedObserved)
        XCTAssertFalse(journal.synchronizationVerified)
    }

    func testReadOnlyAndDamagedPreWriteBackupNeverInvokeWriter() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        let device = directory.appendingPathComponent("fixture.plist")
        let backups = directory.appendingPathComponent("backups")
        let original = try PropertyListSerialization.data(fromPropertyList: [
            "CacheExtra": [GestaltKeys.regionCode: "LL"]
        ], format: .binary, options: 0)
        try original.write(to: device)
        let trace = Trace()
        for canWrite in [false, true] {
            let store = GestaltFileStore(deviceURL: device, backupDirectory: backups, deviceID: "fixture",
                                         acquire: { 0 }, release: { _ in }, mayWriteDevice: { canWrite },
                                         mirrorsSystemVault: false,
                                         writeData: { _, _ in trace.writes += 1 })
            let snapshot = try await store.loadDevice()
            var changed = snapshot.document
            changed.set("CH", for: GestaltKeys.regionCode)
            let backup = try await store.createPreWriteBackup(snapshot, reason: "Fixture")
            if canWrite {
                try Data("damaged".utf8).write(to: backups.appendingPathComponent(backup.filename))
            }
            do {
                _ = try await store.commit(changed, expected: snapshot, preWriteBackup: backup)
                XCTFail("The fixture write should have been rejected")
            } catch let failure as GestaltFailure {
                XCTAssertEqual(failure.key, canWrite
                               ? "The backup could not be verified. No system write was started."
                               : "Device access unavailable")
            }
        }
        XCTAssertEqual(trace.writes, 0)
        XCTAssertEqual(try Data(contentsOf: device), original)

        let pending = DeviceWriteJournal(backupID: UUID(), original: Data([1]), intended: Data([2]))
        try pending.save(to: backups.appendingPathComponent("DeviceWriteJournal.json"))
        let store = GestaltFileStore(deviceURL: device, backupDirectory: backups, deviceID: "fixture",
                                     acquire: { 0 }, release: { _ in }, mirrorsSystemVault: false)
        let readable = try await store.loadDevice()
        XCTAssertTrue(readable.writeRequiresReview)
        XCTAssertEqual(readable.data, original)
    }

    func testUnchangedRestore() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        let device = directory.appendingPathComponent("device.plist")
        let backups = directory.appendingPathComponent("backups")
        // Keep the live file in XML to prove the no-op preserves its actual bytes.
        let bytes = try PropertyListSerialization.data(fromPropertyList: [
            "CacheExtra": ["VasUgeSzVyHdB27g2XpN0g": "same-device", "setting": "original"],
            "CacheUUID": "current-layout", "CacheVersion": "version", "CacheData": Data([0, 1, 2])
        ], format: .xml, options: 0)
        try bytes.write(to: device)
        let trace = Trace()
        let store = GestaltFileStore(deviceURL: device, backupDirectory: backups, deviceID: "unchanged-fixture",
                                     acquire: { trace.acquisitions += 1; return 1 }, release: { _ in trace.releases += 1 },
                                     writeData: { data, url in trace.writes += 1; try data.write(to: url) })
        let initial = try await store.loadDevice()
        let record = try await store.backups().first!
        let identical = try GestaltDocument(data: initial.document.encoded())
        let result = try await store.commit(identical, expected: initial, restoring: record)
        XCTAssert(trace.writes == 0, "Restoring identical values must not write the device")
        XCTAssert(try result.data == bytes && Data(contentsOf: device) == bytes, "No-op restoration preserves the original file encoding and snapshot bytes")
        let backupsAfterNoOp = try await store.backups()
        XCTAssert(backupsAfterNoOp.count == 1, "No-op restoration must not create a duplicate backup")
        XCTAssert(!fm.fileExists(atPath: backups.appendingPathComponent("OriginalValues.plist").path), "No-op restoration must not create a journal")
        XCTAssert(trace.acquisitions == 2 && trace.releases == 2, "No-op restoration still checks the live file within a balanced access scope")

        var imported = try await store.loadLocal(data: identical.encoded(), name: "same.plist")
        imported.ownershipVerified = true
        _ = try await store.restoreVerifiedImport(imported, expected: initial)
        let afterImportBackups = try await store.backups()
        XCTAssert(trace.writes == 0 && afterImportBackups.count == 1, "An identical verified import also avoids writing and duplicate backup creation")
        var changed = initial.document
        changed.set("external change", for: "setting")
        try changed.encoded().write(to: device)
        for verifiedImport in [false, true] {
            do {
                if verifiedImport { _ = try await store.restoreVerifiedImport(imported, expected: initial) }
                else { _ = try await store.commit(identical, expected: initial, restoring: record) }
                XCTFail("An identical target bypassed stale snapshot detection")
            } catch let failure as GestaltFailure {
                XCTAssertEqual(failure.key, "MobileGestalt changed since it was loaded. Refresh before applying your edits.", "No-op restore reports a stale snapshot")
            }
        }
        try bytes.write(to: device)
        let foreign = BackupRecord(id: record.id, date: record.date, reason: record.reason, source: .device,
                                   deviceID: "another-device", byteCount: record.byteCount, sha256: record.sha256)
        do {
            _ = try await store.commit(identical, expected: initial, restoring: foreign)
            XCTFail("An identical target bypassed backup ownership validation")
        } catch is GestaltFailure {}
        XCTAssert(trace.writes == 0, "Rejected no-op restores never invoke the writer")

        let corrected = try await store.commit(identical, expected: initial, restoring: record, originallyAbsentKeys: ["confirmed-added"])
        XCTAssert(corrected.originals["confirmed-added"] != nil && corrected.originals["confirmed-added"]?.value == nil,
                   "Explicit original-absence corrections are not discarded as no-ops")
        let writesBeforeChange = trace.writes
        let actualRestore = try await store.commit(changed, expected: corrected, restoring: record)
        XCTAssert(trace.writes == writesBeforeChange + 1 && actualRestore.document.matches(changed), "A real restore still writes and verifies the new document")
    }
}
