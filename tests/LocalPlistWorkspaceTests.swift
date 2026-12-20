// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

final class LocalPlistWorkspaceTests: XCTestCase {
    func testCompleteGestaltFixtureBackupRestoreAndFailedReadback() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = LocalPlistWorkspace(root: root)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let cacheBytes = Data([0, 1, 128, 255])
        let nested: [Any] = ["value", true, 42, 1.25, date, cacheBytes]
        let original = try plist([
            "CacheUUID": "synthetic-layout",
            "CacheData": cacheBytes,
            "CacheExtra": ["synthetic": nested],
            "FutureField": ["nested": "retain across round trips"],
        ], .binary)
        let parsed = try GestaltDocument(data: original)
        XCTAssertEqual(parsed.cacheUUID, "synthetic-layout")
        XCTAssertEqual(parsed.cacheData, cacheBytes)
        XCTAssertTrue(try parsed.matches(GestaltDocument(data: parsed.encoded())))

        let originalSHA = BackupEngine.sha256Hex(of: original)
        let backup = BackupRecord(id: UUID(), date: date, reason: "Manual backup", source: .local,
                                  deviceID: "fixture", byteCount: original.count, sha256: originalSHA)
        let review = try RestoreEngine.prepareSandboxCopy(backup, bytes: original)
        XCTAssertTrue(review.digestVerified)
        let copy = try RestoreEngine.restoreSandboxCopy(review, in: workspace, acceptLegacy: false).copy
        let updated = try plist(["CacheExtra": ["synthetic": "changed"]], .xml)
        let change = try workspace.stage(xml: String(decoding: updated, as: UTF8.self), for: copy)
        let file = root.appendingPathComponent(copy.id.uuidString + ".json")
        let savedEnvelope = try Data(contentsOf: file)
        let failing = LocalPlistWorkspace(root: root, beforeReadBack: { _ in throw CocoaError(.fileReadUnknown) })
        XCTAssertThrowsError(try failing.apply(change)) {
            XCTAssertEqual($0 as? LocalPlistWorkspace.Failure, .writeRolledBack)
        }
        XCTAssertEqual(try Data(contentsOf: file), savedEnvelope)
        let applied = try workspace.apply(change)
        XCTAssertEqual(try workspace.records().first?.working, updated)
        XCTAssertEqual(applied.previousSHA, originalSHA)
        let restored = try workspace.restoreOriginal(id: applied.id, expectedSHA: applied.workingSHA)
        XCTAssertEqual(restored.working, original)
        XCTAssertEqual(restored.workingSHA, originalSHA)
    }

    func testFailedFirstReadbackRemovesOnlyTheNewWorkspaceCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = LocalPlistWorkspace(root: root, beforeReadBack: { _ in throw CocoaError(.fileReadUnknown) })
        XCTAssertThrowsError(try workspace.importCopy(plist(["fixture": true], .xml), name: "fixture.plist")) {
            XCTAssertEqual($0 as? LocalPlistWorkspace.Failure, .writeRolledBack)
        }
        XCTAssertTrue(try workspace.records().isEmpty)
    }

    func testMatchingHashesDoNotTurnAnInvalidPayloadIntoAWorkspaceCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let blob = Data("not a plist".utf8)
        let digest = BackupEngine.sha256Hex(of: blob)
        let id = UUID()
        let record = LocalPlistWorkspace.Record(id: id, name: "malformed", original: blob,
                                                originalSHA: digest, working: blob, workingSHA: digest)
        try JSONEncoder().encode(record).write(to: root.appendingPathComponent(id.uuidString + ".json"))
        let listing = try LocalPlistWorkspace(root: root).listCopies()
        XCTAssertTrue(listing.records.isEmpty)
        XCTAssertEqual(listing.unreadable, 1)
    }

    func testEditDiffReadbackAndByteExactRestore() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let work = LocalPlistWorkspace(root: root)
        let original = try plist(["name": "one", "enabled": true], .binary)
        let record = try work.importCopy(original, name: "source.plist")
        let candidate = try plist(["name": "two", "count": 42, "enabled": 1], .xml)
        let change = try work.stage(xml: String(decoding: candidate, as: UTF8.self), for: record)
        XCTAssertEqual(change.changedKeys, ["count", "enabled", "name"])
        let applied = try work.apply(change)
        XCTAssertEqual(applied.working, candidate)
        XCTAssertEqual(applied.original, original)
        XCTAssertEqual(try work.records(), [applied])
        let restored = try work.restoreOriginal(id: applied.id, expectedSHA: applied.workingSHA)
        XCTAssertEqual(restored.working, original)
        XCTAssertEqual(restored.workingSHA, record.originalSHA)
    }

    func testSecondWriteCanRestoreToPreviousWorkingCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let work = LocalPlistWorkspace(root: root)
        let original = try plist(["name": "first"], .binary)
        let starting = try work.importCopy(original, name: "source.plist")
        let middle = try plist(["name": "middle"], .xml)
        let applied = try work.apply(work.stage(xml: String(decoding: middle, as: UTF8.self), for: starting))
        let last = try plist(["name": "last"], .xml)
        let final = try work.apply(work.stage(xml: String(decoding: last, as: UTF8.self), for: applied))
        XCTAssertEqual(final.previous, middle)
        let undone = try work.restorePrevious(id: final.id, expectedSHA: final.workingSHA)
        XCTAssertEqual(undone.working, middle)
        XCTAssertEqual(undone.original, original)
    }

    func testOldProposalCannotOverwriteNewerRevision() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let work = LocalPlistWorkspace(root: root)
        let record = try work.importCopy(plist(["name": "one"], .binary), name: "source.plist")
        let bytes = try plist(["name": "two"], .xml)
        let proposal = try work.stage(xml: String(decoding: bytes, as: UTF8.self), for: record)
        let applied = try work.apply(proposal)
        XCTAssertThrowsError(try work.apply(proposal)) {
            XCTAssertEqual($0 as? LocalPlistWorkspace.Failure, .staleRevision)
        }
        XCTAssertThrowsError(try work.restoreOriginal(id: applied.id, expectedSHA: record.workingSHA)) {
            XCTAssertEqual($0 as? LocalPlistWorkspace.Failure, .staleRevision)
        }
        XCTAssertEqual(try work.records(), [applied])
    }

    func testSameDataDoesNotCreateChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let work = LocalPlistWorkspace(root: root)
        let record = try work.importCopy(plist(["name": "one"], .binary), name: "source.plist")
        XCTAssertThrowsError(try work.stage(xml: LocalPlistWorkspace.editableXML(record.working), for: record)) {
            XCTAssertEqual($0 as? LocalPlistWorkspace.Failure, .noChange)
        }
    }

    func testLegacyLocalRecordKeepsExactOriginalAndRollbackBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let recordID = UUID()
        let original = try plist(["name": "original", "unmapped": ["legacy": true]], .binary)
        let working = try plist(["name": "working", "unmapped": ["legacy": true]], .xml)
        let originalSHA = BackupEngine.sha256Hex(of: original)
        let workingSHA = BackupEngine.sha256Hex(of: working)
        // The v5.4 workspace envelope is Codable JSON. Optional previous
        // fields are omitted before the first saved change; no hardware data.
        let legacy = try JSONSerialization.data(withJSONObject: [
            "id": recordID.uuidString, "name": "synthetic-54.plist",
            "original": original.base64EncodedString(), "originalSHA": originalSHA,
            "working": working.base64EncodedString(), "workingSHA": workingSHA
        ], options: [.prettyPrinted, .sortedKeys])
        let file = root.appendingPathComponent(recordID.uuidString).appendingPathExtension("json")
        try legacy.write(to: file)
        let failing = LocalPlistWorkspace(root: root, beforeReadBack: { _ in throw CocoaError(.fileReadUnknown) })
        XCTAssertThrowsError(try failing.restoreOriginal(id: recordID, expectedSHA: workingSHA)) {
            XCTAssertEqual($0 as? LocalPlistWorkspace.Failure, .writeRolledBack)
        }
        XCTAssertEqual(try Data(contentsOf: file), legacy)

        let work = LocalPlistWorkspace(root: root)
        let restored = try work.restoreOriginal(id: recordID, expectedSHA: workingSHA)
        XCTAssertEqual(restored.working, original)
        XCTAssertEqual(restored.previous, working)
        let bytesAfterRestore = try Data(contentsOf: file)
        XCTAssertEqual(try work.restoreOriginal(id: recordID, expectedSHA: originalSHA), restored)
        XCTAssertEqual(try Data(contentsOf: file), bytesAfterRestore)
    }

    func testUnknownEnvelopeDoesNotHideOtherCopiesOrGetRewritten() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let work = LocalPlistWorkspace(root: root)
        let intact = try work.importCopy(plist(["name": "intact"], .xml), name: "intact.plist")
        let legacy = try work.importCopy(plist(["name": "future"], .binary), name: "future.plist")
        let file = root.appendingPathComponent(legacy.id.uuidString).appendingPathExtension("json")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        object["futureSchema"] = 2
        let changed = try JSONSerialization.data(withJSONObject: object)
        try changed.write(to: file)
        let listing = try work.listCopies()
        XCTAssertEqual(listing.records, [intact])
        XCTAssertEqual(listing.unreadable, 1)
        XCTAssertThrowsError(try work.restoreOriginal(id: legacy.id, expectedSHA: legacy.workingSHA))
        XCTAssertEqual(try Data(contentsOf: file), changed)
    }

    func testImportRejectsSymlinkAndOversizedPlainFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("source.plist")
        let link = root.appendingPathComponent("link.plist")
        try plist(["fixture": true], .xml).write(to: source)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        XCTAssertThrowsError(try LocalPlistWorkspace.readSelectedFile(link)) {
            XCTAssertEqual($0 as? LocalPlistWorkspace.Failure, .unsupportedFile)
        }
        try Data(repeating: 0x20, count: LocalPlistWorkspace.maxBytes + 1).write(to: source)
        XCTAssertThrowsError(try LocalPlistWorkspace.readSelectedFile(source)) {
            XCTAssertEqual($0 as? LocalPlistWorkspace.Failure, .tooLarge)
        }
    }

    func testSandboxRestoresSourceCompatibleLegacyConfigurationByteForByte() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = LocalPlistWorkspace(root: root)
        // BackupRecord in the 5.4 source used the same XML / binary
        // dictionary payload and optional digest; no genuine device data.
        let bytes = try plist(["CacheExtra": ["synthetic": "preserve"],
                               "unknownFutureKey": ["nested": 7]], .binary)
        let legacy = BackupRecord(id: UUID(), date: Date(timeIntervalSince1970: 1_700_000_000),
                                  reason: "Manual backup", source: .device, deviceID: "fixture",
                                  byteCount: bytes.count)
        let review = try RestoreEngine.prepareSandboxCopy(legacy, bytes: bytes)
        XCTAssertFalse(review.digestVerified)
        XCTAssertEqual(review.fieldCount, 1)
        XCTAssertThrowsError(try RestoreEngine.restoreSandboxCopy(review, in: workspace, acceptLegacy: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        let copy = try RestoreEngine.restoreSandboxCopy(review, in: workspace, acceptLegacy: true)
        XCTAssertEqual(copy.copy.id, legacy.id)
        XCTAssertEqual(copy.copy.working, bytes)
        XCTAssertEqual(try workspace.records().first?.original, bytes)
        let recordFile = root.appendingPathComponent(legacy.id.uuidString).appendingPathExtension("json")
        let firstWrite = try Data(contentsOf: recordFile)
        let repeatRestore = try RestoreEngine.restoreSandboxCopy(review, in: workspace, acceptLegacy: true)
        XCTAssertFalse(repeatRestore.changed)
        XCTAssertEqual(try Data(contentsOf: recordFile), firstWrite)
    }

    func testSandboxRejectsDamagedPayloadWithoutReplacingTheOriginalCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = LocalPlistWorkspace(root: root)
        let bytes = try plist(["CacheExtra": ["synthetic": "valid"]], .binary)
        let uuid = UUID()
        let record = BackupRecord(id: uuid, date: Date(), reason: "Manual backup", source: .local,
                                  deviceID: "fixture", byteCount: bytes.count,
                                  sha256: BackupEngine.sha256Hex(of: bytes))
        let review = try RestoreEngine.prepareSandboxCopy(record, bytes: bytes)
        let original = try RestoreEngine.restoreSandboxCopy(review, in: workspace, acceptLegacy: false)
        XCTAssertTrue(original.digestVerified)
        let truncated = Data(bytes.dropLast())
        XCTAssertThrowsError(try RestoreEngine.prepareSandboxCopy(record, bytes: truncated))
        var damaged = bytes
        damaged[damaged.index(before: damaged.endIndex)] ^= 1
        XCTAssertThrowsError(try RestoreEngine.prepareSandboxCopy(record, bytes: damaged))

        let different = try plist(["CacheExtra": ["synthetic": "different"]], .binary)
        let sameID = BackupRecord(id: uuid, date: Date(), reason: "Manual backup", source: .local,
                                  deviceID: "fixture", byteCount: different.count,
                                  sha256: BackupEngine.sha256Hex(of: different))
        let other = try RestoreEngine.prepareSandboxCopy(sameID, bytes: different)
        XCTAssertThrowsError(try RestoreEngine.restoreSandboxCopy(other, in: workspace, acceptLegacy: false)) {
            XCTAssertEqual($0 as? LocalPlistWorkspace.Failure, .backupIdentityConflict)
        }
        XCTAssertEqual(try workspace.records(), [original.copy])
    }

    func testVersion54ExportCanRestoreAReadBackWorkspaceCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = LocalPlistWorkspace(root: root)
        let payload = try plist(["CacheExtra": ["field": "synthetic"], "unknownFutureKey": 17], .binary)
        let fixtureKey = Data(repeating: 0x28, count: 32)
        // v5.4.0 uses the same DeviceBoundPlist format as this fixture.
        let exported = try DeviceBoundPlist.seal(payload, key: fixtureKey)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let inputFile = root.appendingPathComponent("old.plist")
        try exported.write(to: inputFile)
        let selected = try LocalPlistWorkspace.readSelectedBackupExport(inputFile)
        let review = try RestoreEngine.prepareExternalSandboxCopy(selected, filename: inputFile.lastPathComponent) {
            try DeviceBoundPlist.verify($0, key: fixtureKey)
        }
        XCTAssertEqual(review.proof, .verifiedExport)
        XCTAssertFalse(review.requiresConfirmationWithoutProof)
        let result = try RestoreEngine.restoreSandboxCopy(review, in: workspace, acceptLegacy: false)
        let verifiedPayload = try DeviceBoundPlist.verify(exported, key: fixtureKey)
        XCTAssertEqual(result.copy.working, verifiedPayload)
        XCTAssertEqual(try workspace.records().first?.original, verifiedPayload)

        let renamed = try RestoreEngine.prepareExternalSandboxCopy(exported, filename: "renamed.plist") {
            try DeviceBoundPlist.verify($0, key: fixtureKey)
        }
        let repeated = try RestoreEngine.restoreSandboxCopy(renamed, in: workspace, acceptLegacy: false)
        XCTAssertFalse(repeated.changed)
        XCTAssertEqual(repeated.copy.id, result.copy.id)
        XCTAssertEqual(try workspace.records().count, 1)
        XCTAssertEqual(try Data(contentsOf: inputFile), exported)
    }

    func testExternalProofCannotFallBackToUnverifiedOnFailure() throws {
        // 44 accidentally accepted all three errors as warned imports.
        // None may be saved through a confirmation or become verified.
        let payload = try plist(["CacheExtra": ["field": "synthetic"]], .binary)
        let fixtureKey = Data(repeating: 0x28, count: 32)
        let otherFixtureKey = Data(repeating: 0x2a, count: 32)
        let exported = try DeviceBoundPlist.seal(payload, key: fixtureKey)
        XCTAssertThrowsError(try RestoreEngine.prepareExternalSandboxCopy(exported, filename: "old.plist") {
            try DeviceBoundPlist.verify($0, key: otherFixtureKey)
        }) { XCTAssertEqual($0 as? RestoreEngine.SandboxFailure, .invalidExternalProof(.checksumFailed)) }
        XCTAssertThrowsError(try RestoreEngine.prepareExternalSandboxCopy(exported, filename: "old.plist") { _ in nil }) {
            XCTAssertEqual($0 as? RestoreEngine.SandboxFailure, .invalidExternalProof(.cannotVerify))
        }
        var altered = try XCTUnwrap(PropertyListSerialization.propertyList(from: exported, format: nil) as? [String: Any])
        altered["CacheExtra"] = ["field": "tampered"]
        let tampered = try plist(altered, .binary)
        XCTAssertThrowsError(try RestoreEngine.prepareExternalSandboxCopy(tampered, filename: "old.plist") {
            try DeviceBoundPlist.verify($0, key: fixtureKey)
        }) { XCTAssertEqual($0 as? RestoreEngine.SandboxFailure, .invalidExternalProof(.checksumFailed)) }
        var future = try XCTUnwrap(altered[DeviceBoundPlist.proofKey] as? [String: Any])
        future["version"] = 99
        altered[DeviceBoundPlist.proofKey] = future
        let unsupported = try plist(altered, .binary)
        XCTAssertThrowsError(try RestoreEngine.prepareExternalSandboxCopy(unsupported, filename: "old.plist") {
            try DeviceBoundPlist.verify($0, key: fixtureKey)
        })
    }

    func testPlainLegacyExportIsReadOnlyAndDoesNotRequestProofKeys() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = try plist(["CacheExtra": ["field": "synthetic"]], .xml)
        let review = try RestoreEngine.prepareExternalSandboxCopy(payload, filename: "plain.plist") { _ in
            throw CocoaError(.fileReadUnknown) // Plain exports must not call the verifier.
        }
        let workspace = LocalPlistWorkspace(root: root)
        XCTAssertEqual(review.proof, .noProof)
        XCTAssertTrue(review.requiresConfirmationWithoutProof)
        XCTAssertThrowsError(try RestoreEngine.restoreSandboxCopy(review, in: workspace, acceptLegacy: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        XCTAssertThrowsError(try RestoreEngine.restoreSandboxCopy(review, in: workspace, acceptLegacy: true))
        XCTAssertEqual(review.bytes, payload)
        XCTAssertEqual(review.proof, .noProof)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    private func plist(_ value: [String: Any], _ format: PropertyListSerialization.PropertyListFormat) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: format, options: 0)
    }
}

extension LocalPlistWorkspaceTests {
    func testAPFSOriginalRoundTripKeepsBinaryFormatAndRejectsStaleRevision() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let item = base.appendingPathComponent("sample.plist")
        let vault = SelectedFileVault(root: base.appendingPathComponent("vault"))
        let original = try plist(["key": 1], .binary)
        try original.write(to: item)
        let before = try vault.open(item)
        let edited = try LocalPlistWorkspace.editableXML(plist(["key": 2], .binary))
        let entry = try vault.write(before, draft: edited)
        XCTAssertEqual(try vault.entries().first?.hash, before.hash)
        let after = try vault.open(item)
        XCTAssertTrue(after.bytes.starts(with: Data("bplist".utf8)))
        XCTAssertNotEqual(after.hash, before.hash)
        XCTAssertThrowsError(try vault.write(before, draft: edited))
        _ = try vault.restore(entry, to: after)
        XCTAssertEqual(try Data(contentsOf: item), original)
        XCTAssertEqual(try vault.entries().count, 2)
    }

    func testMGComparisonDistinguishesBoolFromIntegerAndDetectsMissingValues() throws {
        let a = try plist(["CacheExtra": ["a": true, "b": 3, "c": "old", "e": "same"]], .binary)
        let b = try plist(["CacheExtra": ["a": 1, "c": "new", "d": "added", "e": "same"]], .xml)
        let changes = try MGFileComparison.differences(a, b)
        XCTAssertEqual(changes.map(\.id), ["a", "b", "c", "d"])
        XCTAssertEqual(changes.map(\.change), [.type, .removed, .value, .added])
    }
}

extension LocalPlistWorkspaceTests {
    // 58000038: proof failures are classified, never downgraded.
    func testExternalProofFailureKindsAreDistinct() throws {
        let payload = try plist(["CacheExtra": ["field": "synthetic"]], .binary)
        let key = Data(repeating: 0x28, count: 32)
        let otherKey = Data(repeating: 0x2a, count: 32)
        let exported = try DeviceBoundPlist.seal(payload, key: key)

        // Proof mismatch / unverifiable: distinct hard failures,
        // never downgraded to a warned unverified import.
        XCTAssertThrowsError(try RestoreEngine.prepareExternalSandboxCopy(exported, filename: "old.plist") {
            try DeviceBoundPlist.verify($0, key: otherKey)
        }) { XCTAssertEqual($0 as? RestoreEngine.SandboxFailure,
                             .invalidExternalProof(.checksumFailed)) }
        XCTAssertThrowsError(try RestoreEngine.prepareExternalSandboxCopy(exported, filename: "old.plist") { _ in nil }) {
            XCTAssertEqual($0 as? RestoreEngine.SandboxFailure,
                           .invalidExternalProof(.cannotVerify))
        }
        var altered = try XCTUnwrap(PropertyListSerialization.propertyList(from: exported, format: nil) as? [String: Any])
        var future = try XCTUnwrap(altered[DeviceBoundPlist.proofKey] as? [String: Any])
        future["version"] = 99
        altered[DeviceBoundPlist.proofKey] = future
        XCTAssertThrowsError(try RestoreEngine.prepareExternalSandboxCopy(
            try plist(altered, .binary), filename: "old.plist") {
            try DeviceBoundPlist.verify($0, key: key)
        }) { XCTAssertEqual($0 as? RestoreEngine.SandboxFailure,
                             .invalidExternalProof(.unsupportedVersion(99))) }
        altered[DeviceBoundPlist.proofKey] = "damaged"
        XCTAssertThrowsError(try RestoreEngine.prepareExternalSandboxCopy(
            try plist(altered, .binary), filename: "old.plist") {
            try DeviceBoundPlist.verify($0, key: key)
        }) { XCTAssertEqual($0 as? RestoreEngine.SandboxFailure,
                             .invalidExternalProof(.corrupted)) }
        XCTAssertThrowsError(try RestoreEngine.prepareExternalSandboxCopy(
            Data("not a plist".utf8), filename: "old.plist")) {
            XCTAssertEqual($0 as? RestoreEngine.SandboxFailure,
                           .invalidExternalProof(.corrupted))
        }
        let oversized = Data(repeating: 0x20, count: LocalPlistWorkspace.maxExternalBackupBytes + 1)
        XCTAssertThrowsError(try RestoreEngine.prepareExternalSandboxCopy(oversized, filename: "big.plist")) {
            XCTAssertEqual($0 as? RestoreEngine.SandboxFailure,
                           .invalidExternalProof(.tooLarge(actual: oversized.count,
                                                            limit: LocalPlistWorkspace.maxExternalBackupBytes)))
        }
    }

    func testDuplicateImportPoliciesKeepSaveAsNewAndRestoreWithRollback() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = LocalPlistWorkspace(root: root)
        let original = try plist(["CacheExtra": ["field": "original"]], .binary)
        let key = Data(repeating: 0x65, count: 32)
        let exported = try DeviceBoundPlist.seal(original, key: key)
        let review = try RestoreEngine.prepareExternalSandboxCopy(exported, filename: "dup.plist") {
            try DeviceBoundPlist.verify($0, key: key)
        }
        let first = try RestoreEngine.restoreSandboxCopy(review, in: workspace, acceptLegacy: true)
        XCTAssertEqual(workspace.duplicateState(id: review.copyID, data: original), .identical)
        // Edit the copy, then re-import the same backup.
        let edited = try plist(["CacheExtra": ["field": "edited"]], .xml)
        let applied = try workspace.apply(workspace.stage(
            xml: String(decoding: edited, as: UTF8.self), for: first.copy))
        XCTAssertEqual(workspace.duplicateState(id: review.copyID, data: original), .editedCopy)

        let kept = try RestoreEngine.restoreSandboxCopy(
            review, in: workspace, acceptLegacy: true, duplicatePolicy: .keepEdited)
        XCTAssertFalse(kept.changed)
        XCTAssertEqual(kept.copy.working, edited)

        let separate = try RestoreEngine.restoreSandboxCopy(
            review, in: workspace, acceptLegacy: true, duplicatePolicy: .saveAsNew)
        XCTAssertTrue(separate.changed)
        XCTAssertNotEqual(separate.copy.id, applied.id)
        XCTAssertEqual(try workspace.records().count, 2)

        let restored = try RestoreEngine.restoreSandboxCopy(
            review, in: workspace, acceptLegacy: true, duplicatePolicy: .restoreOriginal)
        XCTAssertTrue(restored.changed)
        XCTAssertEqual(restored.copy.working, original)
        // The edited bytes survive as the rollback.
        XCTAssertEqual(restored.copy.previous, edited)
    }

    func testImportedBackupRegistersLibraryCardOnceAndUpgradesProof() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = try plist(["CacheExtra": ["field": "card"]], .binary)
        let card = try GestaltManager.registerImportedCard(
            directory: root, deviceID: "fixture-installation", bytes: bytes,
            name: "my-backup.plist", verified: false)
        XCTAssertTrue(card.isImportedCard)
        XCTAssertFalse(card.isVerifiedImport)
        XCTAssertEqual(card.source, .local)
        XCTAssertEqual(card.provenance, .importedHistory)
        XCTAssertEqual(card.importedDisplayName, "my-backup.plist")
        XCTAssertEqual(card.sha256, BackupEngine.sha256Hex(of: bytes))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(card.filename)), bytes)

        let again = try GestaltManager.registerImportedCard(
            directory: root, deviceID: "fixture-installation", bytes: bytes,
            name: "my-backup.plist", verified: false)
        XCTAssertEqual(again.id, card.id)

        let upgraded = try GestaltManager.registerImportedCard(
            directory: root, deviceID: "fixture-installation", bytes: bytes,
            name: "my-backup.plist", verified: true)
        XCTAssertEqual(upgraded.id, card.id)
        XCTAssertTrue(upgraded.isVerifiedImport)
        let stored = try JSONDecoder().decode(
            BackupRecord.self,
            from: Data(contentsOf: root.appendingPathComponent(card.id.uuidString + ".json")))
        XCTAssertEqual(stored, upgraded)
    }

    func testImportFormatRoutingDistinguishesEntries() throws {
        typealias Format = GestaltManager.BackupImportFormat
        XCTAssertEqual(Format.sniff(Data([0x50, 0x4b, 0x03, 0x04, 0]), filename: "a.zip"), .zipArchive)
        XCTAssertEqual(Format.sniff(Data([0x50, 0x4b, 0x03, 0x04, 0]), filename: "migration.zip"), .migrationArchive)
        XCTAssertEqual(Format.sniff(Data("x".utf8), filename: "net.lilanetbackup"), .unknown)
        let network = Data("LILANETB".utf8) + Data([2]) + Data(repeating: 0x35, count: 40)
        XCTAssertEqual(Format.sniff(network, filename: "已重命名.plist"), .networkBackup)
        let layout = try plist(["iconLists": []], .binary)
        XCTAssertEqual(Format.sniff(layout, filename: "IconState.plist"), .layoutBackup)
        let preference = try JSONSerialization.data(withJSONObject: [
            "payload": ["format": "LilaShift.Preferences"], "sha256": "x"])
        XCTAssertEqual(Format.sniff(preference, filename: "prefs.json"), .preferenceBackup)
        XCTAssertEqual(Format.sniff(Data("{}".utf8), filename: "other.json"), .jsonUnknown)
        let backup = try plist(["CacheExtra": ["a": 1]], .binary)
        for name in ["backup.plist", "中文名", "backup.lilanetbackup", "iconstate.plist", "settings.json"] {
            XCTAssertEqual(Format.sniff(backup, filename: name), .plistBackup)
        }
        let redacted = try DeidentifiedExport.strip(backup).data
        XCTAssertEqual(Format.sniff(redacted, filename: "备份"), .deidentified)
        XCTAssertThrowsError(try RestoreEngine.prepareExternalSandboxCopy(redacted, filename: "备份")) {
            XCTAssertEqual($0 as? RestoreEngine.SandboxFailure, .invalidExternalProof(.deidentified))
        }
        XCTAssertNotNil(Format.zipArchive.guidance)
        XCTAssertNotNil(Format.networkBackup.guidance)
        XCTAssertNil(Format.plistBackup.guidance)
    }
}
