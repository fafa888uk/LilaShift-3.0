// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

/// Tiny ZIP_STORED archives generated independently with Python zipfile.
/// Embedding the fixtures makes archive safety checks runnable in every CI job.
final class CustomizationTests: XCTestCase {
    private let fileManager = FileManager.default

    func testValidArchiveExtractsExpectedBytes() throws {
        try withArchive(Self.validArchive) { source, destination, _ in
            try CustomizationArchive.extract(source, into: destination)
            let output = destination.appendingPathComponent("safe/file.txt")
            XCTAssertEqual(try Data(contentsOf: output), Data("LilaShift archive check\n".utf8))
        }
    }

    func testTraversalArchiveCannotModifySiblingFile() throws {
        try withArchive(Self.traversalArchive) { source, destination, parent in
            let outside = parent.appendingPathComponent("outside.txt")
            let original = Data("keep outside contents".utf8)
            try original.write(to: outside)
            XCTAssertThrowsError(try CustomizationArchive.extract(source, into: destination))
            XCTAssertEqual(try Data(contentsOf: outside), original)
            XCTAssertFalse(fileManager.fileExists(atPath: destination.path))
        }
    }

    func testSymbolicLinkArchiveIsRejectedBeforeExtraction() throws {
        try withArchive(Self.symlinkArchive) { source, destination, parent in
            let outside = parent.appendingPathComponent("outside.txt")
            let original = Data("keep symlink target".utf8)
            try original.write(to: outside)
            XCTAssertThrowsError(try CustomizationArchive.extract(source, into: destination))
            XCTAssertEqual(try Data(contentsOf: outside), original)
            XCTAssertFalse(fileManager.fileExists(atPath: destination.path))
        }
    }

    func testCaseCollidingArchiveNamesAreRejected() throws {
        try withArchive(Self.duplicateArchive) { source, destination, _ in
            XCTAssertThrowsError(try CustomizationArchive.extract(source, into: destination))
            XCTAssertFalse(fileManager.fileExists(atPath: destination.path))
        }
    }

    func testCorruptArchiveCRCRemovesPartialExtraction() throws {
        try withArchive(Self.corruptCRCArchive) { source, destination, _ in
            let sourceBefore = try Data(contentsOf: source)
            XCTAssertThrowsError(try CustomizationArchive.extract(source, into: destination))
            XCTAssertFalse(fileManager.fileExists(atPath: destination.path))
            XCTAssertEqual(try Data(contentsOf: source), sourceBefore)
        }
    }

    // MARK: - Transaction rollback ownership
    //
    // A failed transaction rolls back only the values it still owns.
    // If another writer changed, deleted, or rewrote a file after the
    // transaction wrote it, rollback must keep that external version
    // and report the preservation distinctly (the restore-failure
    // error), never silently overwrite it with the pre-transaction
    // value and never report a clean rollback.

    func testRollbackPreservesExternallyChangedExistingFile() throws {
        try runRollbackCase("changed-existing")
    }

    func testRollbackPreservesExternallyChangedAddedFile() throws {
        try runRollbackCase("changed-added")
    }

    func testRollbackPreservesExternallyDeletedExistingFile() throws {
        try runRollbackCase("deleted-existing")
    }

    func testRollbackRestoresOwnedExistingFile() throws {
        try runRollbackCase("rollback-existing")
    }

    func testRollbackRemovesOwnedAddedFile() throws {
        try runRollbackCase("rollback-added")
    }

    private func runRollbackCase(_ name: String) throws {
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("LilaShift-RollbackTests-\(UUID().uuidString)", isDirectory: true)
        let files = root.appendingPathComponent("files", isDirectory: true)
        let first = files.appendingPathComponent("a/resource.bin")
        let second = files.appendingPathComponent("b/resource.bin")
        let storage = root.appendingPathComponent("originals", isDirectory: true)
        try fileManager.createDirectory(at: first.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: second.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }
        let original = Data("original".utf8), replacement = Data("transaction output".utf8)
        let external = Data("newer external edit".utf8)
        let originallyAbsent = name == "changed-added" || name == "rollback-added"
        if !originallyAbsent { try original.write(to: first) }
        try original.write(to: second)
        // The hook runs before each write: the first file is written
        // by the transaction, then — before the second write — an
        // external writer touches the first file and the second
        // write fails, forcing rollback of the first.
        var writes = 0
        let transaction = CustomizationFileTransaction(root: files, storage: storage, device: "test-device", beforeWrite: {
            writes += 1
            guard writes == 2 else { return }
            switch name {
            case "changed-existing", "changed-added":
                try external.write(to: first, options: .atomic)
            case "deleted-existing":
                try FileManager.default.removeItem(at: first)
            default:
                break
            }
            throw CustomizationFailure("Injected write failure.")
        })
        var failure: Error?
        do { try transaction.replace(["a/resource.bin": replacement, "b/resource.bin": replacement]) }
        catch { failure = error }
        XCTAssertEqual(writes, 2, "Both writes must be attempted before observing rollback")
        let failureKey = (failure as? CustomizationFailure)?.key
        XCTAssertEqual(try Data(contentsOf: second), original, "The failed second write changed its original")
        XCTAssertTrue(fileManager.fileExists(atPath: storage.appendingPathComponent("Originals.plist").path),
                      "Originals were lost after rollback")
        switch name {
        case "changed-existing", "changed-added":
            XCTAssertEqual(try Data(contentsOf: first), external,
                           "Rollback overwrote or deleted a newer external edit")
            XCTAssertEqual(failureKey, "Some files could not be restored. The backup has been kept.",
                           "Preserved external edit was not distinguished in the result")
        case "deleted-existing":
            XCTAssertFalse(fileManager.fileExists(atPath: first.path),
                           "Rollback recreated a file removed by another writer")
            XCTAssertEqual(failureKey, "Some files could not be restored. The backup has been kept.",
                           "Preserved external deletion was not distinguished in the result")
        case "rollback-existing":
            XCTAssertEqual(try Data(contentsOf: first), original,
                           "An owned transaction output was not rolled back")
            XCTAssertEqual(failureKey, "Injected write failure.",
                           "Clean rollback must surface the original write error")
        case "rollback-added":
            XCTAssertFalse(fileManager.fileExists(atPath: first.path),
                           "Rollback retained an added transaction output")
            XCTAssertEqual(failureKey, "Injected write failure.",
                           "Clean rollback must surface the original write error")
        default:
            XCTFail("Unknown rollback case: \(name)")
        }
    }

    // MARK: - Empty files
    //
    // An empty file is a real value, distinct from a missing file,
    // across read, journal, replace, restore and rollback.

    func testReadEmptyFileReturnsEmptyDataAndMissingFileThrows() throws {
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("LilaShift-EmptyFileTests-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }
        let empty = root.appendingPathComponent("empty.bin")
        try Data().write(to: empty)
        XCTAssertEqual(try CustomizationFiles.read(empty), Data(),
                       "Reading an empty file must return empty data, not throw")
        XCTAssertThrowsError(try CustomizationFiles.read(root.appendingPathComponent("missing.bin")),
                             "A missing file must not read as empty data")
    }

    func testEmptyOriginalSurvivesReplaceAndRestore() throws {
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("LilaShift-EmptyOriginalTests-\(UUID().uuidString)", isDirectory: true)
        let files = root.appendingPathComponent("files", isDirectory: true)
        let empty = files.appendingPathComponent("a/resource.bin")
        let added = files.appendingPathComponent("b/resource.bin")
        let storage = root.appendingPathComponent("originals", isDirectory: true)
        try fileManager.createDirectory(at: empty.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: added.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }
        try Data().write(to: empty)
        let replacement = Data("transaction output".utf8)
        let transaction = CustomizationFileTransaction(root: files, storage: storage, device: "test-device")
        try transaction.replace(["a/resource.bin": replacement, "b/resource.bin": replacement])
        XCTAssertEqual(try Data(contentsOf: empty), replacement)
        XCTAssertEqual(try Data(contentsOf: added), replacement)
        XCTAssertTrue(transaction.hasChanges, "Replaced empty original was not tracked as a change")
        try transaction.restore()
        XCTAssertTrue(fileManager.fileExists(atPath: empty.path),
                      "Restore deleted a file whose original was empty")
        XCTAssertEqual(try Data(contentsOf: empty), Data(),
                       "Restore did not bring back the empty original")
        XCTAssertFalse(fileManager.fileExists(atPath: added.path),
                       "Restore kept a file whose original was absent")
        XCTAssertFalse(transaction.hasChanges, "Restored empty original still reads as changed")
    }

    func testEmptyOriginalRestoredOnRollback() throws {
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("LilaShift-EmptyRollbackTests-\(UUID().uuidString)", isDirectory: true)
        let files = root.appendingPathComponent("files", isDirectory: true)
        let empty = files.appendingPathComponent("a/resource.bin")
        let second = files.appendingPathComponent("b/resource.bin")
        let storage = root.appendingPathComponent("originals", isDirectory: true)
        try fileManager.createDirectory(at: empty.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: second.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }
        try Data().write(to: empty)
        let original = Data("original".utf8), replacement = Data("transaction output".utf8)
        try original.write(to: second)
        var writes = 0
        let transaction = CustomizationFileTransaction(root: files, storage: storage, device: "test-device", beforeWrite: {
            writes += 1
            if writes == 2 { throw CustomizationFailure("Injected write failure.") }
        })
        XCTAssertThrowsError(
            try transaction.replace(["a/resource.bin": replacement, "b/resource.bin": replacement]),
            "The injected second-write failure must surface")
        XCTAssertTrue(fileManager.fileExists(atPath: empty.path),
                      "Rollback deleted a file whose original was empty")
        XCTAssertEqual(try Data(contentsOf: empty), Data(),
                       "Rollback did not restore the empty original")
        XCTAssertEqual(try Data(contentsOf: second), original,
                       "The failed second write changed its original")
    }

    // MARK: - Restore conflicts with later external edits (P1-12)

    func testRestoreRefusesToOverwriteExternalEditAndClearsJournalAfterSuccess() throws {
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("LilaShift-RestoreConflictTests-\(UUID().uuidString)", isDirectory: true)
        let files = root.appendingPathComponent("files", isDirectory: true)
        let target = files.appendingPathComponent("a/resource.bin")
        let storage = root.appendingPathComponent("originals", isDirectory: true)
        try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }
        let original = Data("original".utf8), replacement = Data("transaction output".utf8)
        let external = Data("newer external edit".utf8)
        try original.write(to: target)
        let transaction = CustomizationFileTransaction(root: files, storage: storage, device: "test-device")
        try transaction.replace(["a/resource.bin": replacement])
        XCTAssertEqual(try Data(contentsOf: target), replacement)
        // Someone else edits after our write: restore must refuse
        // and preserve their version, journal intact for a retry.
        try external.write(to: target, options: .atomic)
        XCTAssertThrowsError(try transaction.restore(),
                             "Restore overwrote a newer external edit")
        XCTAssertEqual(try Data(contentsOf: target), external,
                       "Restore overwrote or deleted the external edit")
        XCTAssertTrue(transaction.hasOriginals, "Refused restore dropped the journal")
        // Back to exactly our written value: restore proceeds,
        // verifies, and clears the journal; repeating it is a no-op.
        try replacement.write(to: target, options: .atomic)
        try transaction.restore()
        XCTAssertEqual(try Data(contentsOf: target), original, "Restore did not return the original")
        XCTAssertFalse(transaction.hasOriginals, "Verified restore left a stale journal")
        XCTAssertFalse(transaction.hasChanges)
        try transaction.restore()
        XCTAssertEqual(try Data(contentsOf: target), original, "Repeat restore changed the file")
    }

    func testRestorePreservesExternalDeletion() throws {
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("LilaShift-RestoreDeletionTests-\(UUID().uuidString)", isDirectory: true)
        let files = root.appendingPathComponent("files", isDirectory: true)
        let target = files.appendingPathComponent("a/resource.bin")
        let storage = root.appendingPathComponent("originals", isDirectory: true)
        try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }
        try Data("original".utf8).write(to: target)
        let transaction = CustomizationFileTransaction(root: files, storage: storage, device: "test-device")
        try transaction.replace(["a/resource.bin": Data("transaction output".utf8)])
        try fileManager.removeItem(at: target)
        XCTAssertThrowsError(try transaction.restore(),
                             "Restore recreated a file deleted by someone else")
        XCTAssertFalse(fileManager.fileExists(atPath: target.path),
                       "Restore recreated the externally deleted file")
        XCTAssertTrue(transaction.hasOriginals, "Refused restore dropped the journal")
    }

    func testRestoreWithMixedLegacyJournalStillRestores() throws {
        // Journal written partly before the `written` field existed:
        // path a has an original but no recorded written value.
        // Restore must not refuse forever over the unknown value,
        // while path b (recorded) is still conflict-checked.
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("LilaShift-RestoreLegacyTests-\(UUID().uuidString)", isDirectory: true)
        let files = root.appendingPathComponent("files", isDirectory: true)
        let storage = root.appendingPathComponent("originals", isDirectory: true)
        try fileManager.createDirectory(at: files, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }
        try Data("written a".utf8).write(to: files.appendingPathComponent("a.bin"))
        try Data("written b".utf8).write(to: files.appendingPathComponent("b.bin"))
        let journal = CustomizationJournal(
            device: "test-device",
            originals: ["a.bin": .init(data: Data("original a".utf8)),
                        "b.bin": .init(data: Data("original b".utf8))],
            written: ["b.bin": .init(data: Data("written b".utf8))])
        try CustomizationFiles.saveVerified(
            journal, to: storage.appendingPathComponent("Originals.plist"))
        let transaction = CustomizationFileTransaction(root: files, storage: storage, device: "test-device")
        try transaction.restore()
        XCTAssertEqual(try Data(contentsOf: files.appendingPathComponent("a.bin")),
                       Data("original a".utf8), "Legacy path was not restored")
        XCTAssertEqual(try Data(contentsOf: files.appendingPathComponent("b.bin")),
                       Data("original b".utf8), "Recorded path was not restored")
        XCTAssertFalse(transaction.hasOriginals)
    }

    private func withArchive(
        _ fixture: String,
        check: (URL, URL, URL) throws -> Void
    ) throws {
        let parent = fileManager.temporaryDirectory
            .appendingPathComponent("LilaShift-ArchiveTests-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: parent) }
        let source = parent.appendingPathComponent("input.zip")
        let destination = parent.appendingPathComponent("output", isDirectory: true)
        try XCTUnwrap(Data(base64Encoded: fixture)).write(to: source)
        try check(source, destination, parent)
    }

    private static let validArchive = "UEsDBBQAAAAAAAAAe12X9ckpGAAAABgAAAANAAAAc2FmZS9maWxlLnR4dExpbGFTaGlmdCBhcmNoaXZlIGNoZWNrClBLAQIUAxQAAAAAAAAAe12X9ckpGAAAABgAAAANAAAAAAAAAAAAAACkgQAAAABzYWZlL2ZpbGUudHh0UEsFBgAAAAABAAEAOwAAAEMAAAAAAA=="
    private static let traversalArchive = "UEsDBBQAAAAAAAAAe10fKKpnAgAAAAIAAAAOAAAALi4vb3V0c2lkZS50eHRub1BLAQIUAxQAAAAAAAAAe10fKKpnAgAAAAIAAAAOAAAAAAAAAAAAAACkgQAAAAAuLi9vdXRzaWRlLnR4dFBLBQYAAAAAAQABADwAAAAuAAAAAAA="
    private static let symlinkArchive = "UEsDBBQAAAAAAAAAe13GnafXDgAAAA4AAAAEAAAAbGluay4uL291dHNpZGUudHh0UEsBAhQDFAAAAAAAAAB7Xcadp9cOAAAADgAAAAQAAAAAAAAAAAAAAP+hAAAAAGxpbmtQSwUGAAAAAAEAAQAyAAAAMAAAAAAA"
    private static let duplicateArchive = "UEsDBBQAAAAAAAAAe13xhmx6AwAAAAMAAAAJAAAAcGhvdG8udHh0b25lUEsDBBQAAAAAAAAAe11misoRAwAAAAMAAAAJAAAAUEhPVE8uVFhUdHdvUEsBAhQDFAAAAAAAAAB7XfGGbHoDAAAAAwAAAAkAAAAAAAAAAAAAAKSBAAAAAHBob3RvLnR4dFBLAQIUAxQAAAAAAAAAe11misoRAwAAAAMAAAAJAAAAAAAAAAAAAACkgSoAAABQSE9UTy5UWFRQSwUGAAAAAAIAAgBuAAAAVAAAAAAA"
    private static let corruptCRCArchive = "UEsDBBQAAAAAAAAAe12X9ckpGAAAABgAAAANAAAAc2FmZS9maWxlLnR4dFhpbGFTaGlmdCBhcmNoaXZlIGNoZWNrClBLAQIUAxQAAAAAAAAAe12X9ckpGAAAABgAAAANAAAAAAAAAAAAAACkgQAAAABzYWZlL2ZpbGUudHh0UEsFBgAAAAABAAEAOwAAAEMAAAAAAA=="
}
