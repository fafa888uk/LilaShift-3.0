import Foundation
import CryptoKit
import Security
import XCTest
@testable import GestaltX

final class BackupExportProofTests: XCTestCase {
    struct Failure: Error { let message: String }
    final class Trace: @unchecked Sendable { var seals = 0 }
    func testBackupExportProof() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: directory) }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let device = directory.appendingPathComponent("device.plist")
        let backups = directory.appendingPathComponent("backups", isDirectory: true)
        // Real caches can omit all stable identifiers; their exports need proof.
        let original = try PropertyListSerialization.data(fromPropertyList: ["CacheExtra": ["feature": true]], format: .binary, options: 0)
        try original.write(to: device)
        let store = GestaltFileStore(deviceURL: device, backupDirectory: backups, deviceID: "this-installation", acquire: { 1 }, release: { _ in })
        _ = try await store.loadDevice()
        let owned = try await store.backups().first!
        let key = Data(repeating: 0x31, count: 32)
        let exported = try await store.backupExportData(owned, sealingWith: { try DeviceBoundPlist.seal($0, key: key) })
        let verified = try DeviceBoundPlist.verify(exported, key: key)
        XCTAssert(try GestaltDocument(data: verified).matches(GestaltDocument(data: original)), "An owned device backup round-trips through proof verification")
        let storedBackupData = try await store.backupData(owned)
        XCTAssert(storedBackupData == original, "Export never changes the stored backup")
        XCTAssertThrowsError(try DeviceBoundPlist.verify(exported, key: Data(repeating: 0x32, count: 32))) { error in
            XCTAssertTrue(error is SharedPlistError)
        }

        let trace = Trace()
        let foreign = BackupRecord(id: owned.id, date: owned.date, reason: owned.reason, source: .device,
                                   deviceID: "other-installation", byteCount: owned.byteCount, sha256: owned.sha256)
        let foreignData = try await store.backupExportData(foreign, sealingWith: { data in trace.seals += 1; return data })
        XCTAssert(foreignData == original && trace.seals == 0, "Foreign device metadata cannot acquire this installation's proof")
        let local = try await store.loadLocal(data: original, name: "local.plist")
        try await store.backup(local)
        let localRecord = try await store.backups().first { $0.source == .local }!
        let localData = try await store.backupExportData(localRecord, sealingWith: { data in trace.seals += 1; return data })
        XCTAssert(localData == original && trace.seals == 0, "Local backup exports remain unproven")

        do {
            _ = try await store.backupExportData(owned, sealingWith: { _ in throw Failure(message: "Sealing unavailable") })
            XCTFail("Expected backupExportData to throw")
        } catch {
            XCTAssertTrue((error as? Failure)?.message == "Sealing unavailable", "Propagate a sealing failure")
        }
        try Data("corrupt backup".utf8).write(to: backups.appendingPathComponent(owned.filename))
        do {
            _ = try await store.backupExportData(owned, sealingWith: { data in trace.seals += 1; return data })
            XCTFail("Expected backupExportData to throw")
        } catch {
            XCTAssertTrue(error is GestaltFailure)
        }
        XCTAssert(trace.seals == 0, "Verify backup integrity before invoking the sealer")
    }
}

extension BackupExportProofTests {
    // Frozen v1 writer from b0119c9 (21), 8f7bbe4 (43) and 07648de
    // (44). They share the same seal body and do NOT store build/date.
    // Do not use today's writer for these fixtures: the old one recoded
    // the dictionary before signing, even for XML and binary input.
    private func historicalExport(_ data: Data, key: Data) throws -> Data {
        try SharedPlistInbox.validate(data)
        var root = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        root.removeValue(forKey: "GestaltXDeviceProof")
        let plain = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        let tag = Data(HMAC<SHA256>.authenticationCode(for: plain, using: SymmetricKey(data: key)))
        root["GestaltXDeviceProof"] = ["version": 1, "payload": plain, "tag": tag]
        return try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
    }

    private func fixtureStore(_ directory: URL, failWrite: Bool = false) -> GestaltFileStore {
        GestaltFileStore(deviceURL: directory.appendingPathComponent("fixture.plist"),
                         backupDirectory: directory.appendingPathComponent("library"),
                         deviceID: "fixture", acquire: { 1 }, release: { _ in },
                         mirrorsSystemVault: false, writeData: { bytes, url in
            try (failWrite ? Data([1]) : bytes).write(to: url)
        })
    }

    private func restore(_ card: BackupRecord, from directory: URL, using files: GestaltFileStore,
                         failBackup: Bool = false) async throws -> RestoreEngine.Report {
        let current = try await files.loadDevice()
        let bytes = try await files.backupData(card)
        let preview = try RestoreEngine.preview(card, bytes: bytes, current: current.document, installation: "fixture")
        XCTAssertEqual(preview.digest, card.sha256)
        XCTAssertGreaterThan(preview.fieldChanges, 0)
        return await RestoreEngine.run(
            plan: .init(record: card, allowLegacyNoDigest: false),
            snapshot: current, installationDeviceID: "fixture", currentBuild: "24C5037i",
            deviceDisplayName: "Fixture", directory: directory.appendingPathComponent("library"),
            createPreWriteBackup: { snapshot in
                if failBackup { throw CocoaError(.fileWriteOutOfSpace) }
                return try await BackupEngine.createPreWriteBackup(store: files, snapshot: snapshot, reason: "Before restoring")
            },
            execute: { target, backup in
                let data = try await files.backupData(target)
                XCTAssertEqual(BackupEngine.sha256Hex(of: data), preview.digest)
                return try await files.commit(GestaltDocument(data: data), expected: current,
                                              restoring: target, preWriteBackup: backup).document
            }, readBack: { try await files.loadDevice().document })
    }

    func testHistoricalAndCurrentFilesRoundTripThroughLibraryAndDeviceReadback() async throws {
        let key = Data(repeating: 0x53, count: 32)
        let verify: RestoreEngine.ProofVerifier = { try DeviceBoundPlist.verify($0, key: key) }
        for build in [58000021, 58000043, 58000044, 58000045] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let device = directory.appendingPathComponent("fixture.plist")
            let library = directory.appendingPathComponent("library")
            let workspace = directory.appendingPathComponent("workspace")
            let current = try CoreModuleFixtures.document().encoded()
            try current.write(to: device)
            let files = fixtureStore(directory)
            _ = try await files.loadDevice()
            let initial = try await files.backups()
            let first = try XCTUnwrap(initial.first)
            let target = try CoreModuleFixtures.document(extra: ["test-source": build])
            let plain = try PropertyListSerialization.data(fromPropertyList: target.root,
                                                           format: build % 2 == 1 ? .xml : .binary, options: 0)
            let export: Data
            if build == 58000045 { export = try DeviceBoundPlist.seal(plain, key: key) }
            else { export = try historicalExport(plain, key: key) }
            let picked = directory.appendingPathComponent("原始备份 \(build)")
            try export.write(to: picked, options: .atomic)
            let read = try await LocalPlistWorkspace.readSelectedFileAsync(picked, limit: SharedPlistInbox.maximumByteCount)
            let name = picked.lastPathComponent
            XCTAssertEqual(GestaltManager.BackupImportFormat.sniff(read, filename: name), .plistBackup)
            let review = try RestoreEngine.reviewBackupFile(read, filename: name, records: initial,
                directory: library, installation: "fixture", verifyProof: verify)
            XCTAssertEqual(review.proof, .verifiedExport)
            XCTAssertNil(review.matchedOriginal)
            let receipt = try RestoreEngine.restoreSandboxCopy(review, in: LocalPlistWorkspace(root: workspace), acceptLegacy: false)
            XCTAssertEqual(receipt.copy.original, review.bytes)
            let card = try GestaltManager.registerImportedCard(directory: library, deviceID: "fixture",
                bytes: review.bytes, name: review.name, verified: review.proof == .verifiedExport, fileSize: read.count)
            XCTAssertNotEqual(card.id, first.id)
            XCTAssertEqual(card.originalFileSize, read.count)
            XCTAssertNil(card.appBuild, "v1 does not record a build, so do not substitute the current version")
            let reopened = fixtureStore(directory)
            let indexed = try await reopened.backups()
            XCTAssertEqual(indexed.first(where: { $0.id == card.id }), card)
            XCTAssertEqual(try LocalPlistWorkspace(root: workspace).records().first, receipt.copy)
            let second = try await reopened.backupExportData(card, sealingWith: { try DeviceBoundPlist.seal($0, key: key) })
            let renamed = directory.appendingPathComponent("再次导出.json")
            try second.write(to: renamed)
            try RestoreEngine.verifyExport(at: renamed, expected: second, sealed: true, verifyProof: verify)
            let reread = try LocalPlistWorkspace.readSelectedFile(renamed, limit: SharedPlistInbox.maximumByteCount)
            let again = try RestoreEngine.reviewBackupFile(reread, filename: renamed.lastPathComponent, records: indexed,
                directory: library, installation: "fixture", verifyProof: verify)
            XCTAssertEqual(again.copyID, review.copyID)
            let duplicate = try GestaltManager.registerImportedCard(directory: library, deviceID: "fixture",
                bytes: again.bytes, name: again.name, verified: again.proof == .verifiedExport)
            XCTAssertEqual(duplicate, card)
            let report = try await restore(duplicate, from: directory, using: reopened)
            XCTAssertTrue(report.succeeded, "\(build): \(report.outcomes)")
            XCTAssertEqual(report.preWriteBackup?.sha256, BackupEngine.sha256Hex(of: current))
            XCTAssertTrue(try GestaltDocument(data: Data(contentsOf: device)).matches(target))
            XCTAssertEqual(try Data(contentsOf: picked), export)
            XCTAssertEqual(try Data(contentsOf: library.appendingPathComponent(first.filename)), current)
            let after = try await reopened.backups()
            XCTAssertEqual(after.filter(\.isImportedCard), [card])
            XCTAssertEqual(after.filter { $0.reason == "Before restoring" }.count, 1)
            try Data(second.dropLast(6)).write(to: renamed)
            XCTAssertThrowsError(try RestoreEngine.verifyExport(at: renamed, expected: second, sealed: true, verifyProof: verify))
        }
    }
}

extension BackupExportProofTests {
    func testMissingCredentialCanUseOnlyIndependentlyCheckedHistory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let document = try CoreModuleFixtures.document(extra: ["feature": true])
        let original = try PropertyListSerialization.data(fromPropertyList: document.root, format: .xml, options: 0)
        let history = BackupRecord(id: UUID(), date: Date(timeIntervalSince1970: 1_700_000_000),
            reason: "Initial backup", source: .device, deviceID: "fixture", byteCount: original.count,
            sha256: BackupEngine.sha256Hex(of: original), provenance: .firstRead,
            appVersion: "5.8.0", appBuild: "58000021", systemVersion: "iOS 27.0.1")
        let file = directory.appendingPathComponent(history.filename)
        let index = directory.appendingPathComponent(history.id.uuidString + ".json")
        try original.write(to: file)
        try JSONEncoder().encode(history).write(to: index)
        let key = Data(repeating: 0x45, count: 32)
        let signed = try historicalExport(original, key: key)
        func inspect(_ bytes: Data, installation: String = "fixture",
                     verify: RestoreEngine.ProofVerifier = { _ in throw DeviceBoundPlist.keychainFailure(errSecItemNotFound) })
            throws -> RestoreEngine.SandboxReview {
            try RestoreEngine.reviewBackupFile(bytes, filename: "old", records: [history], directory: directory,
                                                installation: installation, verifyProof: verify)
        }
        let review = try inspect(signed)
        XCTAssertEqual(review.matchedOriginal, history)
        XCTAssertEqual(review.proof, .recordedDigest)
        XCTAssertEqual(review.bytes, original, "Use the checked XML original, not the externally presented binary payload")
        XCTAssertEqual(review.createdAt, history.date)
        XCTAssertEqual(review.versionLabel, history.sourceVersionLabel)
        XCTAssertEqual(try inspect(document.encoded()).bytes, original)
        XCTAssertThrowsError(try inspect(signed, installation: "different")) {
            XCTAssertEqual($0 as? RestoreEngine.SandboxFailure, .invalidExternalProof(.cannotVerify))
        }
        XCTAssertThrowsError(try inspect(signed) { _ in throw DeviceBoundPlist.keychainFailure(errSecInteractionNotAllowed) }) {
            XCTAssertEqual($0 as? RestoreEngine.SandboxFailure, .invalidExternalProof(.credentialUnavailable))
        }
        XCTAssertThrowsError(try inspect(signed) { try DeviceBoundPlist.verify($0, key: Data(repeating: 0x44, count: 32)) }) {
            XCTAssertEqual($0 as? RestoreEngine.SandboxFailure, .invalidExternalProof(.checksumFailed))
        }
        var outer = try XCTUnwrap(PropertyListSerialization.propertyList(from: signed, format: nil) as? [String: Any])
        outer["CacheExtra"] = ["feature": 1]
        let tampered = try PropertyListSerialization.data(fromPropertyList: outer, format: .binary, options: 0)
        XCTAssertThrowsError(try inspect(tampered)) {
            XCTAssertEqual($0 as? RestoreEngine.SandboxFailure, .invalidExternalProof(.checksumFailed))
        }
        let edited = try CoreModuleFixtures.document(extra: ["feature": 1]).encoded()
        XCTAssertEqual(try inspect(edited).proof, .noProof)
        XCTAssertNil(try inspect(edited).matchedOriginal)
        let card = try GestaltManager.registerImportedCard(directory: directory, deviceID: "fixture",
            bytes: review.bytes, name: review.name, verified: review.matchedOriginal != nil,
            original: review.matchedOriginal, fileSize: signed.count)
        XCTAssertEqual(card.appBuild, "58000021")
        XCTAssertEqual(card.originalDate, history.date)
        XCTAssertNotEqual(card.id, history.id)
        XCTAssertEqual(try Data(contentsOf: file), original)
        try Data(original.dropLast()).write(to: file)
        XCTAssertThrowsError(try inspect(signed))
        try original.write(to: file)
        try Data([0]).write(to: index)
        XCTAssertThrowsError(try inspect(signed))
    }

    func testRestoreHaltsOnBackupFailureAndRollsBackBadReadback() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let device = directory.appendingPathComponent("fixture.plist")
        let library = directory.appendingPathComponent("library")
        let original = try CoreModuleFixtures.document().encoded()
        try original.write(to: device)
        let files = fixtureStore(directory, failWrite: true)
        _ = try await files.loadDevice()
        let initial = try await files.backups()
        let first = try XCTUnwrap(initial.first)
        let incoming = try CoreModuleFixtures.document(extra: ["changed": 1]).encoded()
        let key = Data(repeating: 0x26, count: 32)
        let review = try RestoreEngine.prepareExternalSandboxCopy(historicalExport(incoming, key: key), filename: "first") {
            try DeviceBoundPlist.verify($0, key: key)
        }
        let card = try GestaltManager.registerImportedCard(directory: library, deviceID: "fixture",
            bytes: review.bytes, name: review.name, verified: review.proof == .verifiedExport)
        let stopped = try await restore(card, from: directory, using: files, failBackup: true)
        XCTAssertFalse(stopped.succeeded)
        XCTAssertNil(stopped.preWriteBackup)
        XCTAssertEqual(stopped.outcomes.first { !$0.passed }?.step, .backUpFirst)
        XCTAssertEqual(try Data(contentsOf: device), original)
        let rolledBack = try await restore(card, from: directory, using: files)
        XCTAssertFalse(rolledBack.succeeded)
        XCTAssertNotNil(rolledBack.preWriteBackup)
        XCTAssertEqual(rolledBack.outcomes.first { !$0.passed }?.step, .execute)
        XCTAssertEqual(try Data(contentsOf: device), original)
        XCTAssertEqual(try Data(contentsOf: library.appendingPathComponent(first.filename)), original)
        XCTAssertEqual(try Data(contentsOf: library.appendingPathComponent(card.filename)), review.bytes)
    }

    func testUntrustedLibraryEntriesHaveNoDeviceOrResealRights() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = directory.appendingPathComponent("library")
        let target = try CoreModuleFixtures.document()
        let bytes = try target.encoded()
        let unverified = try GestaltManager.registerImportedCard(directory: library, deviceID: "fixture",
            bytes: bytes, name: "same", verified: false)
        let other = try GestaltManager.registerImportedCard(directory: library, deviceID: "fixture",
            bytes: CoreModuleFixtures.document(extra: ["different": true]).encoded(), name: "same", verified: false)
        XCTAssertNotEqual(other.id, unverified.id)
        let legacy = BackupRecord(id: unverified.id, date: Date(), reason: "Verified import",
            source: .device, deviceID: "fixture", byteCount: bytes.count,
            sha256: unverified.sha256, provenance: .importedHistory)
        let store = fixtureStore(directory)
        for record in [unverified, legacy] {
            XCTAssertFalse(record.canVerifyOrigin(installation: "fixture"))
            XCTAssertThrowsError(try RestoreEngine.preview(record, bytes: bytes, current: target, installation: "fixture"))
            let plain = try await store.backupExportData(record, sealingWith: { _ in
                throw Failure(message: "No untrusted or derived import may be sealed")
            })
            XCTAssertEqual(plain, bytes)
            XCTAssertEqual(try RestoreEngine.prepareExternalSandboxCopy(plain, filename: "same").proof, .noProof)
        }
    }

    func testEmptyTruncatedCancellationAndReselection() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data().write(to: file)
        XCTAssertThrowsError(try LocalPlistWorkspace.readSelectedFile(file)) {
            XCTAssertEqual($0 as? LocalPlistWorkspace.Failure, .emptyFile)
        }
        let bytes = try CoreModuleFixtures.document().encoded()
        XCTAssertThrowsError(try RestoreEngine.prepareExternalSandboxCopy(Data(bytes.dropLast(8)), filename: "short"))
        try bytes.write(to: file)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await LocalPlistWorkspace.readSelectedFileAsync(file, limit: LocalPlistWorkspace.maxBytes)
        }
        do {
            _ = try await cancelled.value
            XCTFail("Cancelled file selection must not produce a review")
        } catch is CancellationError { }
        let second = try await LocalPlistWorkspace.readSelectedFileAsync(file, limit: LocalPlistWorkspace.maxBytes)
        XCTAssertEqual(second, bytes)
    }
}
