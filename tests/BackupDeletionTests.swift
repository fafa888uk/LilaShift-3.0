import Foundation
import XCTest
@testable import GestaltX

final class BackupDeletionTests: XCTestCase {
    struct Failure: Error { let message: String }
    final class RemovalTrace: @unchecked Sendable {
        var failPayload = true
        var failMetadataOnce = false
        var paths: [String] = []
    }

    func testBackupDeletion() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        let device = directory.appendingPathComponent("device.plist")
        let backups = directory.appendingPathComponent("backups")
        let bytes = try PropertyListSerialization.data(fromPropertyList: ["CacheExtra": ["setting": "original"]], format: .binary, options: 0)
        try bytes.write(to: device)
        let trace = RemovalTrace()
        let store = GestaltFileStore(deviceURL: device, backupDirectory: backups, deviceID: "deletion-fixture",
                                     acquire: { 1 }, release: { _ in }, removeBackupItem: { url in
            trace.paths.append(url.lastPathComponent)
            if trace.failPayload && url.pathExtension == "plist" { throw CocoaError(.fileWriteNoPermission) }
            if trace.failMetadataOnce && url.pathExtension == "json" {
                trace.failMetadataOnce = false
                throw CocoaError(.fileWriteNoPermission)
            }
            try FileManager.default.removeItem(at: url)
        })
        let initial = try await store.loadDevice()
        let record = try await store.backups().first!
        let metadata = backups.appendingPathComponent(record.id.uuidString + ".json")
        let originalMetadata = try Data(contentsOf: metadata)
        do {
            _ = try await store.deleteBackup(record)
            XCTFail("Expected deleteBackup to throw")
        } catch {
            XCTAssertTrue((error as? CocoaError)?.code == .fileWriteNoPermission, "Report the real deletion error")
        }
        let visibleBackups = try await store.backups()
        XCTAssert(visibleBackups.contains { $0.id == record.id }, "A failed payload removal must leave the backup visible")
        let recoveredData = try await store.backupData(record)
        XCTAssert(recoveredData == bytes, "The visible backup remains recoverable")
        XCTAssert(try Data(contentsOf: metadata) == originalMetadata, "A failed payload removal preserves its original metadata")
        XCTAssert(trace.paths == [record.filename], "Metadata removal is not attempted before a successful payload removal")

        trace.failPayload = false
        trace.paths = []
        try await store.deleteBackup(record)
        let remainingBackups = try await store.backups()
        XCTAssert(remainingBackups.isEmpty, "A successful retry removes the backup from the listing")
        XCTAssert(!fm.fileExists(atPath: metadata.path), "A successful delete removes metadata")
        XCTAssert(!fm.fileExists(atPath: backups.appendingPathComponent(record.filename).path), "A successful delete removes payload")
        XCTAssert(try fm.contentsOfDirectory(atPath: backups.path).isEmpty, "A successful delete leaves no staging or orphan files")

        try await store.backup(initial)
        let interrupted = try await store.backups().first!
        let interruptedMetadata = backups.appendingPathComponent(interrupted.id.uuidString + ".json")
        trace.failMetadataOnce = true
        do {
            _ = try await store.deleteBackup(interrupted)
            XCTFail("Expected deleteBackup to throw")
        } catch {
            XCTAssertTrue((error as? CocoaError)?.code == .fileWriteNoPermission, "Metadata errors remain visible to the caller")
        }
        XCTAssert(!fm.fileExists(atPath: backups.appendingPathComponent(interrupted.filename).path), "The interrupted delete already removed the payload")
        XCTAssert(fm.fileExists(atPath: interruptedMetadata.path), "The interrupted delete still has metadata to clean up")
        try await store.deleteBackup(interrupted)
        XCTAssert(try fm.contentsOfDirectory(atPath: backups.path).isEmpty, "Retry after metadata failure tolerates only the missing payload and completes cleanup")
        XCTAssert(try Data(contentsOf: device) == bytes, "Deleting backups never modifies the device file")
    }
}

/// Batch I: deletion protection for the backup an unfinished
/// LegacyAI experiment still references. Every delete entry in
/// BackupsViews (card button, swipe, and the action itself)
/// consults `BackupDeletionProtection`; these tests pin the
/// decision table, including the unreadable-record case where
/// protection must be kept, not dropped.
final class BackupDeletionProtectionTests: XCTestCase {
    private func backupRecord(id: UUID, source: DocumentSource) -> BackupRecord {
        BackupRecord(id: id, date: Date(timeIntervalSince1970: 1_700_000_000),
                     reason: "Before applying", source: source, deviceID: "protection-fixture",
                     byteCount: 1, sha256: nil, provenance: .unknown,
                     appVersion: nil, appBuild: nil, systemVersion: nil)
    }

    private func experimentRecord(phase: LegacyAIExperimentRecord.Phase,
                                  preWriteBackupID: String) -> LegacyAIExperimentRecord {
        LegacyAIExperimentRecord(
            phase: phase,
            createdAt: Date(timeIntervalSinceReferenceDate: 700_000_000),
            updatedAt: Date(timeIntervalSinceReferenceDate: 700_000_000),
            physicalProductType: "iPhone15,4", physicalBoard: "D37AP",
            targetProductType: "iPhone16,1", targetHardwareModel: "D83AP", targetCPU: "t8130",
            identityBefore: [:], regionCodeBefore: nil, aiKeysBefore: [:],
            preWriteBackupID: preWriteBackupID)
    }

    func testReferencedBackupIsProtectedInEveryUnfinishedPhase() {
        let id = UUID()
        let record = backupRecord(id: id, source: .device)
        for phase in [LegacyAIExperimentRecord.Phase.prepared, .applied, .identityRestored] {
            let experiment = experimentRecord(phase: phase, preWriteBackupID: id.uuidString)
            XCTAssertNotNil(BackupDeletionProtection.blocker(for: record, experiment: .valid(experiment)),
                            "\(phase) still owes a restore from this backup")
        }
    }

    func testRolledBackExperimentReleasesItsBackup() {
        let id = UUID()
        let record = backupRecord(id: id, source: .device)
        let experiment = experimentRecord(phase: .rolledBack, preWriteBackupID: id.uuidString)
        XCTAssertNil(BackupDeletionProtection.blocker(for: record, experiment: .valid(experiment)))
    }

    func testUnreferencedBackupsAreNotProtected() {
        let referenced = UUID()
        let other = backupRecord(id: UUID(), source: .device)
        let experiment = experimentRecord(phase: .applied, preWriteBackupID: referenced.uuidString)
        XCTAssertNil(BackupDeletionProtection.blocker(for: other, experiment: .valid(experiment)))
        XCTAssertNil(BackupDeletionProtection.blocker(for: other, experiment: .missing))
    }

    func testUnreadableRecordKeepsProtectionForDeviceBackupsOnly() {
        let deviceRecord = backupRecord(id: UUID(), source: .device)
        let localRecord = backupRecord(id: UUID(), source: .local)
        let unreadableReads: [LegacyAIExperimentReadResult] = [
            .corrupted(reason: "fixture"), .unreadable(reason: "fixture"),
            .unsupportedVersion(found: 99, supported: [1]), .unsupportedPhase("fixture"),
            .invalidStructure(reason: "fixture"),
        ]
        for read in unreadableReads {
            XCTAssertNotNil(BackupDeletionProtection.blocker(for: deviceRecord, experiment: read),
                            "An unreadable record must not drop protection for device backups")
            XCTAssertNil(BackupDeletionProtection.blocker(for: localRecord, experiment: read),
                         "The experiment's backup is always a device backup; local files stay deletable")
        }
    }
}
