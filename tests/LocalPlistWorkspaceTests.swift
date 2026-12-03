// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

final class LocalPlistWorkspaceTests: XCTestCase {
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

    private func plist(_ value: [String: Any], _ format: PropertyListSerialization.PropertyListFormat) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: format, options: 0)
    }
}
