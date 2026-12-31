// SPDX-License-Identifier: GPL-3.0-only
// Tests for the Stage 5 backup/diff/restore pipeline: SHA-256
// convergence, `.legacyNoDigest`, the SecurityEngine allowlist and
// pre-write backup rule, the pre-write orchestration (no double
// backup), the eight-step RestoreEngine pipeline, and the hashed
// device fingerprint (audit R-4). No device or signing is needed.
import Foundation
import XCTest
@testable import GestaltX

final class BackupRestorePipelineTests: XCTestCase {
    // MARK: - Helpers

    private func tempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func store(in directory: URL) -> GestaltFileStore {
        let device = directory.appendingPathComponent("device.plist")
        let backups = directory.appendingPathComponent("backups")
        return GestaltFileStore(deviceURL: device, backupDirectory: backups,
                                deviceID: "install-1", acquire: { 1 }, release: { _ in })
    }

    private func backupFile(in directory: URL, document: GestaltDocument, digest: Bool) throws -> BackupRecord {
        let data = try document.encoded()
        let record = BackupRecord(id: UUID(), date: Date(), reason: "Test backup", source: .device,
                                  deviceID: "install-1", byteCount: data.count,
                                  sha256: digest ? BackupEngine.sha256Hex(of: data) : nil,
                                  provenance: .preModification)
        try data.write(to: directory.appendingPathComponent(record.filename))
        return record
    }

    // MARK: - SHA-256 convergence (ADR-2-08)

    func testSingleSHA256Implementation() {
        // The known SHA-256 of "abc".
        let expected = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        let data = Data("abc".utf8)
        XCTAssertEqual(BackupEngine.sha256Hex(of: data), expected)
        XCTAssertEqual(GestaltFileStore.sha256Hex(of: data), expected,
                       "GestaltFileStore delegates to BackupEngine")
        XCTAssertEqual(HistoryJournal.sha256Hex(of: data), expected,
                       "HistoryJournal delegates to BackupEngine")
        XCTAssertEqual(CustomizationFiles.digest(data), expected,
                       "CustomizationFiles delegates to BackupEngine")
    }

    // MARK: - Legacy backups are never "verified" (ADR-2-08 R-6)

    func testBackupVersionMetadataIsOptionalForOlderRecords() throws {
        let record = BackupRecord(id: UUID(), date: Date(), reason: "Manual backup", source: .local,
                                  deviceID: "fixture", byteCount: 20, appVersion: "5.5.2", appBuild: "55020001")
        let encoded = try JSONEncoder().encode(record)
        let next = try JSONDecoder().decode(BackupRecord.self, from: encoded)
        XCTAssertEqual(next.appBuild, record.appBuild)
        XCTAssertEqual(next.sourceVersionLabel, "LilaShift 5.5.2 (55020001)")
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy.removeValue(forKey: "appBuild")
        legacy.removeValue(forKey: "appVersion")
        let old = try JSONDecoder().decode(BackupRecord.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertNil(old.appBuild)
        XCTAssertNil(old.appVersion)
        XCTAssertNil(old.sourceVersionLabel)
        XCTAssertEqual(old.id, record.id)
    }

    func testBackupOrganizationRequiresDistinctVerifiedCopiesAndBoundsUntrustedSizes() throws {
        func item(_ count: Int = 25) -> BackupRecord {
            BackupRecord(id: UUID(), date: Date(), reason: "Manual backup", source: .local,
                         deviceID: "test", byteCount: count, sha256: String(repeating: "a", count: 64))
        }
        let one = item(), two = item()
        let first = BackupVerification(record: one, status: .verified, layoutMatchesCurrent: nil)
        let second = BackupVerification(record: two, status: .verified, layoutMatchesCurrent: nil)
        let missing = BackupVerification(record: two, status: .notFound, layoutMatchesCurrent: nil)
        XCTAssertTrue(BackupLabels.duplicates([first, first, missing]).isEmpty)
        XCTAssertEqual(BackupLabels.duplicates([first, second]), Set([one.id, two.id]))
        XCTAssertEqual(BackupLabels.totalBytes([one, two]), 50)
        XCTAssertNil(BackupLabels.totalBytes([item(-1)]))
        XCTAssertNil(BackupLabels.totalBytes([item(Int.max), two]))
        var labels = BackupLabels()
        labels.favorites.insert(one.id)
        labels.setNote("  test note  ", for: one.id)
        XCTAssertEqual(labels.notes[one.id], "test note")
        labels.setNote(String(repeating: "字", count: 190), for: one.id)
        XCTAssertEqual(labels.notes[one.id]?.count, 160)
        XCTAssertEqual(try JSONDecoder().decode(BackupLabels.self, from: JSONEncoder().encode(labels)), labels)
        labels.setNote("   ", for: one.id)
        XCTAssertNil(labels.notes[one.id])
    }

    func testBatchExportVerifiesEveryMemberAndLeavesSourcesUntouched() async throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = store(in: directory)
        let root = directory.appendingPathComponent("backups")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let document = try CoreModuleFixtures.document()
        let a = try backupFile(in: root, document: document, digest: true)
        let b = try backupFile(in: root, document: document, digest: true)
        let original = try Data(contentsOf: root.appendingPathComponent(a.filename))
        let second = try Data(contentsOf: root.appendingPathComponent(b.filename))
        let key = Data(repeating: 0x51, count: 32)
        let export = try await files.archiveBackups([a, b], sealingWith: {
            try DeviceBoundPlist.seal($0, key: key)
        }, verifyProof: { try DeviceBoundPlist.verify($0, key: key) })
        defer { export.cleanUp() }
        let zip = try Data(contentsOf: export.url)
        XCTAssertTrue(zip.starts(with: [0x50, 0x4b, 3, 4]))
        for item in [a,b] {
            XCTAssertNotNil(zip.range(of: Data(item.filename.utf8)))
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(item.filename)), item.id == a.id ? original : second)
        }
        do {
            let rejected = try await files.archiveBackups([a, b], sealingWith: {
                try DeviceBoundPlist.seal($0, key: key)
            }, verifyProof: { _ in nil })
            rejected.cleanUp()
            XCTFail("An unreadable proof inside a finished archive must stop sharing")
        } catch let failure as RestoreEngine.SandboxFailure {
            XCTAssertEqual(failure, .invalidExternalProof(.cannotVerify))
        }
        try Data([0]).write(to: root.appendingPathComponent(b.filename))
        do {
            _ = try await files.archiveBackups([a,b], sealingWith: { $0 })
            XCTFail("A partial archive must never reach the share sheet")
        } catch is GestaltFailure { }
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(a.filename)), original)
    }

    func testLegacyBackupReportsLegacyNoDigest() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let document = try CoreModuleFixtures.document()
        let legacy = try backupFile(in: directory, document: document, digest: false)
        let verified = try backupFile(in: directory, document: document, digest: true)
        let results = RestoreIntelligence.verifyBackups([legacy, verified], against: document, directory: directory)
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results.first { $0.record.id == legacy.id }?.status, .legacyNoDigest,
                       "A backup with no digest is never shown as verified")
        XCTAssertEqual(results.first { $0.record.id == verified.id }?.status, .verified)
        XCTAssertEqual(results.first { $0.record.id == verified.id }?.layoutMatchesCurrent, true)
    }

    func testTamperedBackupFailsEvenWithDigest() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        // "alpha" -> "omega" keeps the encoded size identical, so
        // only the digest can catch the replacement (mirrors
        // BackupIntegrityTests).
        let document = try CoreModuleFixtures.document(extra: ["setting": "alpha"])
        let record = try backupFile(in: directory, document: document, digest: true)
        var tampered = try CoreModuleFixtures.document(extra: ["setting": "alpha"])
        tampered.set("omega", for: "setting")
        let tamperedData = try tampered.encoded()
        XCTAssertEqual(tamperedData.count, record.byteCount,
                       "The fixture replacement must be the same size so only the digest can catch it")
        try tamperedData.write(to: directory.appendingPathComponent(record.filename))
        let results = RestoreIntelligence.verifyBackups([record], against: document, directory: directory)
        if case .failed = results.first?.status { /* Expected. */ }
        else { XCTFail("A tampered backup with a recorded digest must fail verification") }
    }

    func testMissingBackupReportsNotFound() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let document = try CoreModuleFixtures.document()
        let record = BackupRecord(id: UUID(), date: Date(), reason: "Gone", source: .device,
                                  deviceID: "install-1", byteCount: 1, sha256: "00", provenance: .unknown)
        let results = RestoreIntelligence.verifyBackups([record], against: document, directory: directory)
        XCTAssertEqual(results.first?.status, .notFound)
    }

    func testLegacyChecklistIsUnknownNotFailed() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let document = try CoreModuleFixtures.document()
        let legacy = try backupFile(in: directory, document: document, digest: false)
        let verifications = RestoreIntelligence.verifyBackups([legacy], against: document, directory: directory)
        let checklist = RestorePreviewChecklistBuilder.buildForBackup(
            record: legacy, verifications: verifications, deviceID: "install-1",
            deviceDisplayName: "Test iPhone", current: document, layout: nil)
        XCTAssertNil(checklist.fileIntegrityOK,
                     "A legacy backup's integrity is unknown, not failed — the two-step confirmation is its gate")
        XCTAssertTrue(checklist.noCheckFailed,
                      "Unknown integrity does not block the way a failed check does")
        XCTAssert(checklist.fileIntegrity.contains("Legacy"),
                  "The checklist says plainly that integrity was not verified")
    }

    // MARK: - SecurityEngine allowlist (§3.4)

    func testAllowlistCoversStagedKeysOnly() {
        let allowlist = SecurityEngine.writeAllowlist
        XCTAssertTrue(Capability.all.flatMap(\.keys).allSatisfy { allowlist.contains($0) },
                      "Every capability key is allowlisted")
        for key in [GestaltKeys.regionCode, GestaltKeys.regionInfo, GestaltKeys.legacyRegionInfo,
                    GestaltKeys.modelNumber, GestaltKeys.artwork,
                    SecurityEngine.modelNameKey1, SecurityEngine.modelNameKey2] {
            XCTAssertTrue(allowlist.contains(key), "Special key \(key) is allowlisted")
        }
        for key in GestaltKeys.hardwareIdentity where key != GestaltKeys.modelNumber {
            XCTAssertFalse(allowlist.contains(key),
                           "Hardware-identity key \(key) is never allowlisted for the apply path")
        }
        XCTAssertFalse(allowlist.contains("UniqueDeviceID"), "The UDID is never writable through the apply path")
        XCTAssertFalse(allowlist.contains("SerialNumber"), "The serial number is never writable through the apply path")
    }

    func testAuthorizeWriteAllowsStagedKeys() throws {
        let key = try XCTUnwrap(Capability.all.flatMap(\.keys).first, "At least one capability key exists")
        let before = try CoreModuleFixtures.document()
        var after = before
        after.set(NSNumber(value: true), for: key)
        XCTAssertNoThrow(try SecurityEngine.authorizeWrite(from: before, to: after),
                         "Changing an allowlisted capability key is authorized")
    }

    func testAuthorizeWriteRejectsUnstagedKeys() throws {
        let before = try CoreModuleFixtures.document()
        var after = before
        after.set("ATTACKER", for: "SomeUnstagedKey")
        XCTAssertThrowsError(try SecurityEngine.authorizeWrite(from: before, to: after),
                             "Changing a key no feature stages is refused")
        var identity = before
        identity.set("00008150-000C0C5A14D2401C", for: "UniqueDeviceID")
        XCTAssertThrowsError(try SecurityEngine.authorizeWrite(from: before, to: identity),
                             "Writing a UDID through the apply path is refused")
    }

    func testAuthorizeWriteRejectsUnknownArtworkKeys() throws {
        let before = try CoreModuleFixtures.document()
        var after = before
        XCTAssertTrue(after.setArtwork("X", for: "ArtworkDeviceProductDescription"),
                      "The artwork container is editable in the fixture")
        XCTAssertNoThrow(try SecurityEngine.authorizeWrite(from: before, to: after),
                         "The known artwork key is authorized")
        var bad = before
        XCTAssertTrue(bad.setArtwork("X", for: "UnknownArtworkKey"))
        XCTAssertThrowsError(try SecurityEngine.authorizeWrite(from: before, to: bad),
                             "An unknown nested artwork key is refused")
    }

    // MARK: - Pre-write backup rule (§3.4)

    func testRequirePreWriteBackup() throws {
        let data = Data("device-bytes".utf8)
        let digest = BackupEngine.sha256Hex(of: data)
        let record = BackupRecord(id: UUID(), date: Date(), reason: "Before applying", source: .device,
                                  deviceID: "install-1", byteCount: data.count, sha256: digest,
                                  provenance: .preModification)
        XCTAssertNoThrow(try SecurityEngine.requirePreWriteBackup(nil, covering: data),
                         "No record means commit creates the backup itself")
        XCTAssertNoThrow(try SecurityEngine.requirePreWriteBackup(record, covering: data),
                         "A record covering the current bytes is accepted")
        let stale = BackupRecord(id: UUID(), date: Date(), reason: "Before applying", source: .device,
                                 deviceID: "install-1", byteCount: 1, sha256: digest,
                                 provenance: .preModification)
        XCTAssertThrowsError(try SecurityEngine.requirePreWriteBackup(stale, covering: data),
                             "A record with the wrong byte count cannot prove coverage")
        let noDigest = BackupRecord(id: UUID(), date: Date(), reason: "Before applying", source: .device,
                                    deviceID: "install-1", byteCount: data.count, sha256: nil,
                                    provenance: .preModification)
        XCTAssertThrowsError(try SecurityEngine.requirePreWriteBackup(noDigest, covering: data),
                             "A record with no digest cannot prove coverage")
        let wrongDigest = BackupRecord(id: UUID(), date: Date(), reason: "Before applying", source: .device,
                                       deviceID: "install-1", byteCount: data.count,
                                       sha256: String(repeating: "0", count: 64),
                                       provenance: .preModification)
        XCTAssertThrowsError(try SecurityEngine.requirePreWriteBackup(wrongDigest, covering: data),
                             "A record with the wrong digest cannot prove coverage")
    }

    // MARK: - Pre-write orchestration: no double backup

    func testCommitWithPreWriteBackupWritesOneBackup() async throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = store(in: directory)
        let document = try CoreModuleFixtures.document()
        let snapshot = DocumentSnapshot(data: try document.encoded(), document: document,
                                        source: .local, name: "test")
        var edited = document
        edited.set("LL", for: GestaltKeys.regionCode)
        let preWrite = try await BackupEngine.createPreWriteBackup(store: store, snapshot: snapshot, reason: "Before applying")
        XCTAssertEqual(preWrite.reason, "Before editing",
                       "A locally opened file always records 'Before editing'")
        XCTAssertEqual(preWrite.provenance, .importedHistory)
        _ = try await store.commit(edited, expected: snapshot, preWriteBackup: preWrite)
        let backupCountAfterCommit = try await store.backups().count
        XCTAssertEqual(backupCountAfterCommit, 1,
                       "One pre-write backup exists — commit did not write a second one")

        // The same edit without an orchestrated record still gets
        // exactly one backup, created inside commit.
        let snapshot2 = DocumentSnapshot(data: try edited.encoded(), document: edited,
                                         source: .local, name: "test")
        var edited2 = edited
        edited2.set("US", for: GestaltKeys.regionCode)
        _ = try await store.commit(edited2, expected: snapshot2)
        let backupCountAfterSecondCommit = try await store.backups().count
        XCTAssertEqual(backupCountAfterSecondCommit, 2,
                       "Commit without a supplied record creates the backup itself")
    }

    func testCommitRejectsStalePreWriteBackup() async throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = store(in: directory)
        let document = try CoreModuleFixtures.document()
        let snapshot = DocumentSnapshot(data: try document.encoded(), document: document,
                                        source: .local, name: "test")
        let preWrite = try await BackupEngine.createPreWriteBackup(store: store, snapshot: snapshot, reason: "Before applying")
        // The pre-write state moved on after the backup was taken.
        let movedOn = try CoreModuleFixtures.document(extra: ["MovedOn": "yes"])
        let snapshot2 = DocumentSnapshot(data: try movedOn.encoded(), document: movedOn,
                                         source: .local, name: "test")
        var edited = movedOn
        edited.set("LL", for: GestaltKeys.regionCode)
        do {
            _ = try await store.commit(edited, expected: snapshot2, preWriteBackup: preWrite)
            XCTFail("A stale pre-write backup must refuse the write")
        } catch {
            XCTAssertTrue(error is GestaltFailure)
        }
    }

    // MARK: - RestoreEngine eight-step pipeline (DATA_MODELS §5)

    private func engineFixture() throws -> (directory: URL, document: GestaltDocument, snapshot: DocumentSnapshot) {
        let directory = try tempDirectory()
        let document = try CoreModuleFixtures.document()
        let snapshot = CoreModuleFixtures.snapshot(document: document)
        return (directory, document, snapshot)
    }

    private func engineReport(for record: BackupRecord, snapshot: DocumentSnapshot,
                              directory: URL, allowLegacy: Bool = false,
                              installationDeviceID: String? = "install-1",
                              currentBuild: String? = "24C5037i",
                              execute: ((BackupRecord, BackupRecord) async throws -> GestaltDocument)? = nil,
                              readBack: (() async throws -> GestaltDocument)? = nil) async -> RestoreEngine.Report {
        let restored = snapshot.document
        return await RestoreEngine.run(
            plan: RestoreEngine.Plan(record: record, allowLegacyNoDigest: allowLegacy),
            snapshot: snapshot, installationDeviceID: installationDeviceID,
            currentBuild: currentBuild, deviceDisplayName: "Test iPhone", directory: directory,
            createPreWriteBackup: { _ in
                BackupRecord(id: UUID(), date: Date(), reason: "Before restoring", source: .device,
                             deviceID: "install-1", byteCount: 0, sha256: "", provenance: .preModification)
            },
            execute: execute ?? { _, _ in restored },
            readBack: readBack ?? { restored })
    }

    func testRestorePreviewBindsExactBytesAndRejectsForeignOrTamperedInput() throws {
        let (directory, current, _) = try engineFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        var saved = current
        saved.set("preview", for: "preview-only-key")
        let record = try backupFile(in: directory, document: saved, digest: true)
        let bytes = try Data(contentsOf: directory.appendingPathComponent(record.filename))
        let preview: GestaltManager.DeviceBackupPreview = try RestoreEngine.preview(
            record, bytes: bytes, current: current, installation: "install-1")
        var changedVersion = saved.root
        changedVersion["CacheVersion"] = "incompatible-cache-revision"
        let bytesWithNewVersion = try PropertyListSerialization.data(
            fromPropertyList: changedVersion, format: .binary, options: 0)
        let different = try GestaltDocument(data: bytesWithNewVersion)
        let foreign = try backupFile(in: directory, document: different, digest: true)
        let original = try Data(contentsOf: directory.appendingPathComponent(foreign.filename))
        XCTAssertThrowsError(try RestoreEngine.preview(foreign, bytes: original, current: current, installation: "install-1"))
        XCTAssertEqual(RestoreIntelligence.verifyBackups([foreign], against: current,
                                                        directory: directory).first?.layoutMatchesCurrent, false)
        XCTAssertEqual(preview.fieldChanges, 1)
        XCTAssertFalse(preview.cacheChanges)
        XCTAssertEqual(preview.digest, record.sha256)
        XCTAssertThrowsError(try RestoreEngine.preview(record, bytes: bytes, current: current, installation: "other"))
        XCTAssertThrowsError(try RestoreEngine.preview(record, bytes: bytes + Data([0]), current: current, installation: "install-1"))
    }

    func testRestoreEngineHappyPath() async throws {
        let (directory, document, snapshot) = try engineFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let record = try backupFile(in: directory, document: document, digest: true)
        let report = await engineReport(for: record, snapshot: snapshot, directory: directory)
        XCTAssertTrue(report.succeeded, "All eight steps pass on a verified same-device backup")
        XCTAssertEqual(report.outcomes.count, RestoreEngine.Step.allCases.count)
        XCTAssertTrue(report.outcomes.allSatisfy(\.passed))
        XCTAssertNotNil(report.preWriteBackup, "Step 5 created a pre-write backup")
    }

    func testRestoreEngineLegacyNeedsExplicitConfirmation() async throws {
        let (directory, document, snapshot) = try engineFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let legacy = try backupFile(in: directory, document: document, digest: false)
        let refused = await engineReport(for: legacy, snapshot: snapshot, directory: directory)
        XCTAssertFalse(refused.succeeded, "A legacy backup without explicit confirmation stops at step 1")
        XCTAssertFalse(refused.outcomes[0].passed)
        XCTAssertEqual(refused.outcomes[0].step, .verifyIntegrity)
        XCTAssert(refused.outcomes.dropFirst().allSatisfy { !$0.passed && $0.detail.hasPrefix("Not run") },
                  "No later step runs after a failed gate")

        let allowed = await engineReport(for: legacy, snapshot: snapshot, directory: directory, allowLegacy: true)
        XCTAssertTrue(allowed.succeeded, "With explicit confirmation the legacy backup restores")
    }

    func testRestoreEngineFailsClosed() async throws {
        let (directory, document, snapshot) = try engineFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let record = try backupFile(in: directory, document: document, digest: true)

        let wrongDevice = await engineReport(for: record, snapshot: snapshot, directory: directory,
                                             installationDeviceID: "another-install")
        XCTAssertFalse(wrongDevice.succeeded)
        XCTAssertEqual(wrongDevice.outcomes[1].step, .verifyDeviceIdentity)
        XCTAssertFalse(wrongDevice.outcomes[1].passed)

        let noDevice = await engineReport(for: record, snapshot: snapshot, directory: directory,
                                          installationDeviceID: nil)
        XCTAssertFalse(noDevice.succeeded, "No installation ID at all fails the identity gate")

        let blocked = await engineReport(for: record, snapshot: snapshot, directory: directory,
                                         currentBuild: "24C5049d")
        XCTAssertFalse(blocked.succeeded)
        XCTAssertEqual(blocked.outcomes[2].step, .verifyVersionCompatibility)
        XCTAssertFalse(blocked.outcomes[2].passed)

        // Fail-open (P0-3): an unparseable build no longer fails the
        // version gate — it is not evidence of a block, so the gate
        // passes and the lease attempt decides.
        let unparseableBuild = await engineReport(for: record, snapshot: snapshot, directory: directory,
                                                  currentBuild: "not-a-build")
        XCTAssertEqual(unparseableBuild.outcomes[2].step, .verifyVersionCompatibility)
        XCTAssertTrue(unparseableBuild.outcomes[2].passed,
                      "An unparseable build passes the version gate (fail-open)")

        let executeFailed = await engineReport(for: record, snapshot: snapshot, directory: directory,
                                               execute: { _, _ in throw GestaltFailure("write failed") })
        XCTAssertFalse(executeFailed.succeeded)
        XCTAssertEqual(executeFailed.outcomes[5].step, .execute)
        XCTAssertFalse(executeFailed.outcomes[5].passed)
        XCTAssertFalse(executeFailed.outcomes[6].passed, "Read-back never runs after a failed execute")

        let changed = try CoreModuleFixtures.document(extra: ["Changed": "yes"])
        let mismatch = await engineReport(for: record, snapshot: snapshot, directory: directory,
                                          readBack: { changed })
        XCTAssertFalse(mismatch.succeeded)
        XCTAssertEqual(mismatch.outcomes[6].step, .readBackVerify)
        XCTAssertFalse(mismatch.outcomes[6].passed)
    }

    // MARK: - Hashed device fingerprint (audit R-4)

    func testFingerprintStoresHashNeverPlaintextUDID() throws {
        let udid = "TEST-UDID-1234567890"
        let document = try CoreModuleFixtures.document(extra: ["UniqueDeviceID": udid])
        let snapshot = CoreModuleFixtures.snapshot(document: document)
        let profile = CoreModuleFixtures.profile(productType: "iPhone14,7", isNativeAI: false)
        let fingerprint = try XCTUnwrap(DeviceFingerprintCapture.capture(profile: profile, snapshot: snapshot))
        XCTAssertEqual(fingerprint.deviceID, BackupEngine.sha256Hex(of: Data(udid.utf8)),
                       "The fingerprint carries the SHA-256 of the UDID, never the UDID")
        XCTAssertNotEqual(fingerprint.deviceID, udid)
        XCTAssertEqual(fingerprint.version, 2, "Version 2 is the first hashed version")

        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DeviceFingerprintStore(directory: directory, deviceID: "install-1")
        try store.save(fingerprint)
        let raw = try Data(contentsOf: directory.appendingPathComponent(DeviceFingerprintStore.fileName))
        XCTAssertNil(raw.range(of: Data(udid.utf8)),
                     "The stored fingerprint file contains no plaintext UDID")
        XCTAssertNotNil(raw.range(of: Data(fingerprint.deviceID.utf8)),
                        "The stored file does contain the hash (ownership is proven by hash comparison)")
        XCTAssertEqual(try store.load(), fingerprint, "The hashed fingerprint round-trips")
    }

    func testStaleVersionOneFingerprintIsNotTrusted() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DeviceFingerprintStore(directory: directory, deviceID: "install-1")
        let stale = DeviceFingerprint(version: 1, deviceID: "plaintext-udid",
                                      productType: nil, modelNumber: nil, osVersion: nil, osBuild: nil,
                                      regionCode: nil, salesRegionSuffix: nil, cacheLayoutUUID: nil,
                                      cacheSlotCount: nil, cacheByteCount: nil, esimGreenTea: nil,
                                      esimNotGreenTea: nil, wapiEnabled: nil, audioIntelligenceSlot: nil,
                                      personalTranslatorSlot: nil, isNativeAppleIntelligence: nil,
                                      appGroupAvailable: nil, backupCount: nil, hasTrustedBackup: nil,
                                      recordedAt: Date())
        try store.save(stale)
        XCTAssertNil(try store.load(),
                     "A version-1 fingerprint (plaintext UDID) loads as nothing — it is re-captured, never trusted")
    }
}

// The portable-preferences path is tested against isolated defaults and real
// temporary files. Keep these in the simulator CI's existing selected suite.
extension BackupRestorePipelineTests {
    @MainActor
    private func withPreferenceStore(
        _ body: @MainActor (UserDefaults, LilaPreferenceStore, URL) async throws -> Void
    ) async throws {
        let suite = "LilaShift.preference-tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = try tempDirectory()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let files = LilaPreferenceFiles(directory: root.appendingPathComponent("Copies", isDirectory: true))
        try await body(defaults, LilaPreferenceStore(defaults: defaults, files: files), root)
    }

    @MainActor
    func testHomeOrderBackupKeepsLegacyFilesPortableAndPreservesNewerChoices() async throws {
        try await withPreferenceStore { defaults, store, _ in
            let key = LilaUsageStore.essentialsOrderKey
            let ids = ["home.signing", "page.watchPairing", "page.dvtLocation"]
            let legacy = try LilaPreferenceBackup.data(for: store.snapshot())
            XCTAssertEqual(try LilaPreferenceBackup.decode(legacy).payload.version, 1)
            defaults.set(LilaUsageStore.encode(ids), forKey: key)
            defaults.set(true, forKey: LilaUsageStore.professionalModeKey)
            let old = try await store.preview(legacy)
            XCTAssertEqual(old.changes, [.professional])
            try await store.restore(old)
            XCTAssertEqual(try store.snapshot()[.essentialsOrder], .ids(ids))

            let bytes = try await store.files.export(store.snapshot())
            let archive = try LilaPreferenceBackup.decode(bytes)
            XCTAssertEqual(archive.payload.version, 2)
            XCTAssertEqual(archive.payload.entries.map(\.field),
                           LilaPreferenceField.allCases.filter { $0 != .appearance })
            defaults.removeObject(forKey: key)
            let plan = try await store.preview(bytes)
            XCTAssertEqual(plan.changes, [.essentialsOrder])
            try await store.restore(plan)
            let restored = try XCTUnwrap(defaults.string(forKey: key))
            XCTAssertEqual(Array(AuroraHomeCore.orderedEssentials(restored).prefix(ids.count)), ids)
            XCTAssertEqual(Set(AuroraHomeCore.orderedEssentials(restored)), Set(AuroraHomeCore.essentialIDs))
        }
    }

    @MainActor
    func testAppearanceSurvivesOlderImportsAndRoundTripsWithoutPrivateDefaults() async throws {
        try await withPreferenceStore { defaults, store, _ in
            let key = LilaThemeMode.storageKey
            let v1 = try LilaPreferenceBackup.data(for: LilaPreferenceSnapshot())
            var previous = LilaPreferenceSnapshot()
            previous[.essentialsOrder] = .ids(["home.signing"])
            let v2 = try LilaPreferenceBackup.data(for: previous)
            defaults.set("oled", forKey: key)
            defaults.set("not-a-portable-value", forKey: LilaThemeMode.customAccentStorageKey)
            for bytes in [v1, v2] {
                let plan = try await store.preview(bytes)
                XCTAssertEqual(plan.after[.appearance], .appearance(.oled))
                XCTAssertFalse(plan.changes.contains(.appearance))
                try await store.restore(plan)
                XCTAssertEqual(defaults.string(forKey: key), "oled")
            }
            for mode in LilaThemeMode.allCases {
                defaults.set(mode.rawValue, forKey: key)
                let bytes = try await store.files.export(store.snapshot())
                XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("not-a-portable-value"))
                let decoded = try LilaPreferenceBackup.decode(bytes)
                XCTAssertEqual(decoded.payload.version, 3)
                XCTAssertEqual(decoded.payload.entries.map(\.field), LilaPreferenceField.allCases)
                XCTAssertEqual(decoded.snapshot[.appearance], .appearance(mode))
                defaults.removeObject(forKey: key)
                let plan = try await store.preview(bytes)
                XCTAssertEqual(plan.changes, [.appearance])
                try await store.restore(plan)
                XCTAssertEqual(defaults.string(forKey: key), mode.rawValue)
            }
        }
    }

    @MainActor
    func testAppearanceJournalCanUndoFirstSelectionAndRejectsWrongValueKinds() async throws {
        try await withPreferenceStore { defaults, store, _ in
            var state = LilaPreferenceSnapshot()
            state[.appearance] = .toggle(true)
            XCTAssertThrowsError(try LilaPreferenceBackup.data(for: state))
            state[.appearance] = .appearance(.dark)
            state[.professional] = .appearance(.light)
            XCTAssertThrowsError(try LilaPreferenceBackup.data(for: state))
            state[.professional] = .unset
            let plan = try await store.preview(LilaPreferenceBackup.data(for: state))
            try await store.files.prepareRestore(plan)
            let pending = try await store.files.pendingRestore()
            let journal = try XCTUnwrap(pending)
            XCTAssertEqual(try LilaPreferenceBackup.decode(journal.beforeData).payload.version, 3)
            defaults.set("dark", forKey: LilaThemeMode.storageKey)
            let undo = try await store.preview(journal.beforeData)
            XCTAssertEqual(undo.changes, [.appearance])
            try await store.restore(undo)
            XCTAssertNil(defaults.object(forKey: LilaThemeMode.storageKey))
            let cleared = try await store.files.pendingRestore()
            XCTAssertNil(cleared)
        }
    }

    @MainActor
    func testHomeOrderRestoreJournalPreservesUnsetAndRejectsInvalidTiles() async throws {
        try await withPreferenceStore { defaults, store, _ in
            var state = LilaPreferenceSnapshot()
            for ids in [["extra.networkHub"], ["page.backups", "page.backups"], ["page.ipaAudit"], ["missing"]] {
                state[.essentialsOrder] = .ids(ids)
                XCTAssertThrowsError(try LilaPreferenceBackup.data(for: state))
            }
            state[.essentialsOrder] = .ids(["page.networkProbe", "home.signing"])
            let plan = try await store.preview(LilaPreferenceBackup.data(for: state))
            try await store.files.prepareRestore(plan)
            let interrupted = try await store.files.pendingRestore()
            let journal = try XCTUnwrap(interrupted)
            XCTAssertEqual(try LilaPreferenceBackup.decode(journal.beforeData).payload.version, 2)
            defaults.set("page.networkProbe,home.signing", forKey: LilaUsageStore.essentialsOrderKey)
            let undo = try await store.preview(journal.beforeData)
            XCTAssertEqual(undo.after[.essentialsOrder], .unset)
            try await store.restore(undo)
            XCTAssertNil(defaults.object(forKey: LilaUsageStore.essentialsOrderKey))
            let cleared = try await store.files.pendingRestore()
            XCTAssertNil(cleared)
        }
    }

    @MainActor
    func testPreferenceBackupMigratesAliasesPreservesOrderAndRestoresAnEmptyGrid() async throws {
        try await withPreferenceStore { defaults, store, _ in
            defaults.set("classic.backups,dash.dvtLocation,page.backups", forKey: LilaUsageStore.favoritesKey)
            defaults.set("page.dvtLocation,page.backups", forKey: LilaUsageStore.recentKey)
            defaults.set("", forKey: LilaUsageStore.shortcutsKey)
            defaults.set(false, forKey: LilaUsageStore.gridKey)
            defaults.set(true, forKey: LilaUsageStore.professionalModeKey)
            defaults.set("page.wallpaperStudio,page.backups,extra.networkHub", forKey: "LilaShift.aurora.tools.order.v1")
            defaults.set("extra.networkHub", forKey: "LilaShift.aurora.tools.hidden.v1")
            defaults.set(true, forKey: NetworkHubQuotaReminders.enabledKey)
            defaults.set(false, forKey: "ota.autoCheckEnabled")
            defaults.set(true, forKey: "ota.wifiOnlyDownloads")
            defaults.set("https://example.invalid/sub?token=private-sentinel", forKey: "subscriptionURL")
            defaults.set(true, forKey: "LilaShift.NetworkHub.LockEnabled")
            defaults.set("private-sentinel", forKey: "ota.installID")

            let data = try await store.files.export(store.snapshot())
            let text = String(decoding: data, as: UTF8.self)
            for excluded in ["subscriptionURL", "example.invalid", "private-sentinel", "LockEnabled", "installID"] {
                XCTAssertFalse(text.contains(excluded))
            }
            let archive = try LilaPreferenceBackup.decode(data)
            XCTAssertEqual(archive.payload.version, 1)
            XCTAssertEqual(archive.sha256.count, 64)
            XCTAssertEqual(archive.snapshot[.favorites], .ids(["page.backups", "page.dvtLocation"]))
            XCTAssertEqual(archive.snapshot[.recent], .ids(["page.dvtLocation", "page.backups"]))
            XCTAssertEqual(archive.snapshot[.toolOrder], .ids(["page.wallpaperStudio", "page.backups", "extra.networkHub"]))
            XCTAssertEqual(archive.snapshot[.hiddenTools], .ids(["extra.networkHub"]))
            XCTAssertEqual(archive.snapshot[.shortcuts], .ids([]))
            XCTAssertEqual(archive.snapshot[.quotaReminders], .toggle(true))
            XCTAssertEqual(archive.snapshot[.professional], .toggle(true))
            XCTAssertEqual(archive.snapshot[.automaticUpdates], .toggle(false))
            XCTAssertEqual(archive.snapshot[.wifiOnly], .toggle(true))
            XCTAssertEqual(archive.snapshot[.grid], .toggle(false))

            for field in LilaPreferenceField.allCases { defaults.removeObject(forKey: field.key) }
            let plan = try await store.preview(data)
            XCTAssertEqual(plan.changes.count, 10)
            XCTAssertEqual(try store.snapshot(), LilaPreferenceSnapshot(), "Preview must not write")
            try await store.restore(plan)
            XCTAssertEqual(try store.snapshot(), archive.snapshot)
            XCTAssertEqual(defaults.string(forKey: LilaUsageStore.shortcutsKey), "")
            XCTAssertTrue(defaults.bool(forKey: "LilaShift.NetworkHub.LockEnabled"))
            XCTAssertEqual(defaults.string(forKey: "ota.installID"), "private-sentinel")

            let copies = try await store.files.list()
            XCTAssertEqual(copies.count, 1)
            let saved = try await store.files.data(XCTUnwrap(copies.first))
            let undo = try await store.preview(saved)
            XCTAssertEqual(undo.after[.shortcuts], .unset)
            try await store.restore(undo)
            XCTAssertNil(defaults.object(forKey: LilaUsageStore.shortcutsKey))
            XCTAssertEqual(try store.snapshot(), LilaPreferenceSnapshot())
            let noChanges = try await store.preview(saved)
            XCTAssertTrue(noChanges.changes.isEmpty)
            try await store.restore(noChanges)
            let finalCopies = try await store.files.list()
            XCTAssertEqual(finalCopies.count, 2, "No-op must not add backups")
        }
    }

    @MainActor
    func testPreferenceBackupRejectsUnknownKeysVersionsBadChecksumsAndUnsafeValues() async throws {
        try await withPreferenceStore { defaults, store, _ in
            let data = try LilaPreferenceBackup.data(for: store.snapshot())
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            func expect(_ data: Data, _ failure: LilaPreferenceError) {
                XCTAssertThrowsError(try LilaPreferenceBackup.decode(data)) { error in
                    XCTAssertEqual(error as? LilaPreferenceError, failure)
                }
            }
            expect(Data(), .empty)
            expect(Data(repeating: 0, count: LilaPreferenceBackup.maxBytes + 1), .oversized)
            expect(Data("{}".utf8), .invalid)
            expect(Data(data.dropLast()), .invalid)
            json["extra"] = "unknown"
            expect(try JSONSerialization.data(withJSONObject: json, options: .sortedKeys), .invalid)
            json.removeValue(forKey: "extra")
            json["sha256"] = String(repeating: "0", count: 64)
            expect(try JSONSerialization.data(withJSONObject: json), .checksum)
            var payload = try XCTUnwrap(json["payload"] as? [String: Any])
            payload["version"] = 8
            json["payload"] = payload
            expect(try JSONSerialization.data(withJSONObject: json), .incompatible)

            var state = LilaPreferenceSnapshot()
            state[.shortcuts] = .ids(Array(LilaFeatureRegistry.visible.prefix(5)).map(\.id))
            XCTAssertThrowsError(try LilaPreferenceBackup.data(for: state))
            state[.shortcuts] = .toggle(true)
            XCTAssertThrowsError(try LilaPreferenceBackup.data(for: state))
            state[.shortcuts] = .ids(["page.backups", "page.backups"])
            XCTAssertThrowsError(try LilaPreferenceBackup.data(for: state))
            state[.shortcuts] = .ids(["../../private"])
            XCTAssertThrowsError(try LilaPreferenceBackup.data(for: state))
            defaults.set("https://example.invalid?token=do-not-export", forKey: LilaUsageStore.favoritesKey)
            XCTAssertThrowsError(try store.snapshot()) { XCTAssertEqual($0 as? LilaPreferenceError, .invalidCurrent(.favorites)) }
            defaults.removeObject(forKey: LilaUsageStore.favoritesKey)
            defaults.set(2, forKey: LilaUsageStore.gridKey)
            do { _ = try await store.preview(data); XCTFail("Invalid current grid allowed") }
            catch { XCTAssertEqual(error as? LilaPreferenceError, .invalidCurrent(.grid)) }
            XCTAssertEqual(defaults.integer(forKey: LilaUsageStore.gridKey), 2)
            let copies = try await store.files.list()
            XCTAssertTrue(copies.isEmpty)
        }
    }

    @MainActor
    func testPreferenceBackupRejectsStalePreviewAndRequiresSuccessfulPreflightBackup() async throws {
        try await withPreferenceStore { defaults, store, root in
            var target = LilaPreferenceSnapshot()
            target[.shortcuts] = .ids(["page.backups"])
            let data = try LilaPreferenceBackup.data(for: target)
            let plan = try await store.preview(data)
            defaults.set("page.dvtLocation", forKey: LilaUsageStore.recentKey)
            do { try await store.restore(plan); XCTFail("Stale preview accepted") }
            catch { XCTAssertEqual(error as? LilaPreferenceError, .stale) }
            XCTAssertNil(defaults.object(forKey: LilaUsageStore.shortcutsKey))
            XCTAssertEqual(defaults.string(forKey: LilaUsageStore.recentKey), "page.dvtLocation")
            let blocked = root.appendingPathComponent("occupied")
            try Data("keep".utf8).write(to: blocked)
            let unavailable = LilaPreferenceStore(defaults: defaults, files: LilaPreferenceFiles(directory: blocked))
            let fresh = try await unavailable.preview(data)
            do { try await unavailable.restore(fresh); XCTFail("Wrote without a verified backup") }
            catch { XCTAssertEqual(error as? LilaPreferenceError, .couldNotSave) }
            XCTAssertEqual(try store.snapshot(), fresh.before)
            XCTAssertEqual(try Data(contentsOf: blocked), Data("keep".utf8))
            try await store.restore(fresh)
            XCTAssertEqual(try store.snapshot(), target)
        }
    }

    @MainActor
    func testPreferenceBackupRollsBackItsWritesAndPreservesExternalEditsAndRemovals() async throws {
        enum Scenario: CaseIterable { case failure, edit, removal, unreadable, unrelatedUnreadable }
        for scenario in Scenario.allCases {
            try await withPreferenceStore { defaults, store, _ in
                defaults.set("page.backups", forKey: LilaUsageStore.favoritesKey)
                let before = try store.snapshot()
                var target = before
                target[.favorites] = .ids(["page.dvtLocation"])
                target[.recent] = .ids(["page.backups"])
                target[.grid] = .toggle(false)
                let data = try LilaPreferenceBackup.data(for: target)
                let interrupted = LilaPreferenceStore(defaults: defaults, files: store.files) { field in
                    guard field == .grid else { return }
                    switch scenario {
                    case .failure: break
                    case .edit: defaults.set("extra.networkHub", forKey: LilaUsageStore.favoritesKey)
                    case .removal: defaults.removeObject(forKey: LilaUsageStore.favoritesKey)
                    case .unreadable: defaults.set(["other"], forKey: LilaUsageStore.favoritesKey)
                    case .unrelatedUnreadable: defaults.set(2, forKey: LilaPreferenceField.wifiOnly.key)
                    }
                    throw CocoaError(.fileWriteUnknown)
                }
                let plan = try await interrupted.preview(data)
                do { try await interrupted.restore(plan); XCTFail("Interrupted restore succeeded") }
                catch {
                    let expected: LilaPreferenceError
                    switch scenario {
                    case .failure: expected = .rolledBack
                    case .edit, .removal: expected = .externalChange
                    case .unreadable, .unrelatedUnreadable: expected = .recoveryRequired
                    }
                    XCTAssertEqual(error as? LilaPreferenceError, expected)
                }
                XCTAssertNil(defaults.object(forKey: LilaUsageStore.recentKey))
                XCTAssertNil(defaults.object(forKey: LilaUsageStore.gridKey))
                switch scenario {
                case .failure: XCTAssertEqual(try store.snapshot(), before)
                case .edit: XCTAssertEqual(defaults.string(forKey: LilaUsageStore.favoritesKey), "extra.networkHub")
                case .removal: XCTAssertNil(defaults.object(forKey: LilaUsageStore.favoritesKey))
                case .unreadable: XCTAssertEqual(defaults.stringArray(forKey: LilaUsageStore.favoritesKey), ["other"])
                case .unrelatedUnreadable:
                    XCTAssertEqual(defaults.integer(forKey: LilaPreferenceField.wifiOnly.key), 2)
                    XCTAssertEqual(defaults.string(forKey: LilaUsageStore.favoritesKey), "page.backups")
                }
                let copies = try await store.files.list()
                XCTAssertEqual(copies.count, 1)
                let bytes = try await store.files.data(XCTUnwrap(copies.first))
                XCTAssertEqual(try LilaPreferenceBackup.decode(bytes).snapshot, before)
            }
        }
    }

    @MainActor
    func testPreferenceBackupChecksPickedFileSizeTypeAndLocalCopies() async throws {
        try await withPreferenceStore { _, store, root in
            let files = store.files
            let picked = root.appendingPathComponent("preview.json")
            let bytes = try LilaPreferenceBackup.data(for: store.snapshot())
            do { _ = try await files.importedData(picked); XCTFail("Read a missing file") }
            catch { XCTAssertEqual(error as? LilaPreferenceError, .missing) }
            try bytes.write(to: picked)
            let result = try await files.importedData(picked)
            XCTAssertEqual(result, bytes)
            let linked = root.appendingPathComponent("linked.json")
            try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: picked)
            for url in [root, linked] {
                do { _ = try await files.importedData(url); XCTFail("Expected a regular file") }
                catch { XCTAssertEqual(error as? LilaPreferenceError, .unreadable) }
            }
            try Data().write(to: picked)
            do { _ = try await files.importedData(picked); XCTFail("Accepted a zero-byte file") }
            catch { XCTAssertEqual(error as? LilaPreferenceError, .empty) }
            try Data(repeating: 0, count: LilaPreferenceBackup.maxBytes + 1).write(to: picked)
            do { _ = try await files.importedData(picked); XCTFail("Accepted an oversized file") }
            catch { XCTAssertEqual(error as? LilaPreferenceError, .oversized) }

            let copy = try await files.save(store.snapshot())
            let stored = try await files.data(copy)
            XCTAssertEqual(try LilaPreferenceBackup.decode(stored).snapshot, LilaPreferenceSnapshot())
            let preview = try await store.preview(copy)
            XCTAssertTrue(preview.changes.isEmpty)
            let removal = try await files.prepareDeletion(copy)
            try await files.remove(removal)
            do { _ = try await store.preview(copy); XCTFail("Read a deleted backup") }
            catch { XCTAssertEqual(error as? LilaPreferenceError, .missing) }
            let fresh = try store.recheck(preview)
            XCTAssertEqual(fresh.archive.sha256, preview.archive.sha256)
            let copies = try await files.list()
            XCTAssertTrue(copies.isEmpty)
            XCTAssertTrue(FileManager.default.fileExists(atPath: picked.path))
        }
    }

    @MainActor
    func testPreferenceDocumentWritesReimportsAndRestoresOnlyTheTenPortableSettings() async throws {
        try await withPreferenceStore { defaults, store, root in
            defaults.set("", forKey: LilaUsageStore.shortcutsKey)
            defaults.set(true, forKey: LilaUsageStore.professionalModeKey)
            defaults.set("zh-Hans", forKey: "LilaShift.language.v3")
            for key in ["password", "privateKey", "deviceIdentifier", "accessToken", "ota.channel"] {
                defaults.set("excluded-\(key)", forKey: key)
            }
            let original = try store.snapshot()
            let copy = try await store.files.save(original)
            let bytes = try await store.files.data(copy)
            let encoded = String(decoding: bytes, as: UTF8.self)
            XCTAssertFalse(encoded.contains("excluded-"))
            XCTAssertFalse(encoded.contains("zh-Hans"))
            XCTAssertEqual(try LilaPreferenceBackup.decode(bytes).payload.entries.count, 10)

            // Write the production document's FileWrapper to disk. This is
            // not a simulated success callback from the system file picker.
            let url = root.appendingPathComponent("Preferences.json")
            let document = LilaPreferenceDocument(data: bytes)
            try document.exportWrapper().write(to: url, options: .atomic, originalContentsURL: nil)
            try await store.files.verifyExport(url, expected: bytes)
            let reimported = try await store.files.importedData(url)
            XCTAssertEqual(reimported, bytes)

            defaults.set(false, forKey: LilaUsageStore.professionalModeKey)
            defaults.set("zh-Hant", forKey: "LilaShift.language.v3")
            let plan = try await store.preview(reimported)
            XCTAssertEqual(plan.changes, [.professional])
            XCTAssertEqual(plan.before[.professional], .toggle(false))
            XCTAssertEqual(plan.after[.professional], .toggle(true))
            XCTAssertFalse(defaults.bool(forKey: LilaUsageStore.professionalModeKey))
            try await store.restore(plan)
            let reopened = LilaPreferenceStore(defaults: defaults, files: store.files)
            XCTAssertEqual(try reopened.snapshot(), original)
            XCTAssertEqual(defaults.string(forKey: "LilaShift.language.v3"), "zh-Hant")
            XCTAssertEqual(defaults.string(forKey: "privateKey"), "excluded-privateKey")
            let same = try await reopened.preview(reimported)
            XCTAssertTrue(same.changes.isEmpty)

            let replacement = try LilaPreferenceBackup.data(for: plan.before)
            try replacement.write(to: url, options: .atomic)
            do {
                try await store.files.verifyExport(url, expected: bytes)
                XCTFail("A different but valid file was reported as the export")
            } catch { XCTAssertEqual(error as? LilaPreferenceError, .checksum) }
            XCTAssertEqual(try Data(contentsOf: url), replacement)
        }
    }

    @MainActor
    func testPreferenceLocalPreviewRejectsMovedDamagedOrReplacedSourcesBeforeWriting() async throws {
        enum Change: CaseIterable { case moved, damaged, replaced }
        for change in Change.allCases {
            try await withPreferenceStore { defaults, store, root in
                let copy = try await store.files.save(store.snapshot())
                let url = root.appendingPathComponent("Copies/\(copy.id.uuidString).json")
                defaults.set(true, forKey: LilaUsageStore.professionalModeKey)
                let current = try store.snapshot()
                let preview = try await store.preview(copy)
                XCTAssertEqual(preview.changes, [.professional])
                let moved = root.appendingPathComponent("moved.json")
                let original = try Data(contentsOf: url)
                switch change {
                case .moved: try FileManager.default.moveItem(at: url, to: moved)
                case .damaged: try Data(original.dropLast()).write(to: url)
                case .replaced: try LilaPreferenceBackup.data(for: current).write(to: url, options: .atomic)
                }
                let remaining = change == .moved ? moved : url
                let kept = try Data(contentsOf: remaining)
                for plan in [preview, try store.recheck(preview)] {
                    do { try await store.restore(plan); XCTFail("Restored a changed local source") }
                    catch { XCTAssertEqual(error as? LilaPreferenceError, .sourceChanged) }
                }
                XCTAssertEqual(try store.snapshot(), current)
                XCTAssertEqual(try Data(contentsOf: remaining), kept)
                let copies = try await store.files.list()
                XCTAssertEqual(copies.count, change == .moved ? 0 : 1, "Failed preflight must not create a new backup")
            }
        }
    }

    @MainActor
    func testPreferenceDeletionRequiresTheSameDirectoryAndConfirmedBytes() async throws {
        try await withPreferenceStore { _, store, root in
            let left = store.files
            let rightDirectory = root.appendingPathComponent("Other", isDirectory: true)
            try FileManager.default.createDirectory(at: rightDirectory, withIntermediateDirectories: false)
            let right = LilaPreferenceFiles(directory: rightDirectory)
            let copy = try await left.save(store.snapshot())
            let name = copy.id.uuidString + ".json"
            let a = root.appendingPathComponent("Copies").appendingPathComponent(name)
            let b = rightDirectory.appendingPathComponent(name)
            try FileManager.default.copyItem(at: a, to: b)
            let original = try Data(contentsOf: a)
            let request = try await left.prepareDeletion(copy)
            // A canceled confirmation performs no write at all.
            XCTAssertEqual(try Data(contentsOf: a), original)
            do { try await right.remove(request); XCTFail("Deleted a same-name copy in a different library") }
            catch { XCTAssertEqual(error as? LilaPreferenceError, .stale) }
            do { _ = try await right.data(copy); XCTFail("Exported another library's copy") }
            catch { XCTAssertEqual(error as? LilaPreferenceError, .stale) }

            let metadata = try FileManager.default.attributesOfItem(atPath: a.path)
            var edited = original
            edited[0] ^= 1
            try edited.write(to: a)
            let modified = try XCTUnwrap(metadata[.modificationDate] as? Date)
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: a.path)
            do { try await left.remove(request); XCTFail("Deleted bytes changed while confirmation was open") }
            catch { XCTAssertEqual(error as? LilaPreferenceError, .stale) }
            XCTAssertEqual(try Data(contentsOf: a), edited)
            XCTAssertEqual(try Data(contentsOf: b), original)

            let copies = try await right.list()
            let ownCopy = try XCTUnwrap(copies.first)
            let confirmed = try await right.prepareDeletion(ownCopy)
            try await right.remove(confirmed)
            XCTAssertFalse(FileManager.default.fileExists(atPath: b.path))
            XCTAssertEqual(try Data(contentsOf: a), edited)
        }
    }

    @MainActor
    func testPreferenceEmptyFileIsNotMissingAndCanceledDeletionLeavesItIntact() async throws {
        try await withPreferenceStore { _, store, root in
            let copy = try await store.files.save(store.snapshot())
            let url = root.appendingPathComponent("Copies/\(copy.id.uuidString).json")
            try Data().write(to: url)
            let copies = try await store.files.list()
            let empty = try XCTUnwrap(copies.first)
            do { _ = try await store.preview(empty); XCTFail("Empty archive accepted") }
            catch { XCTAssertEqual(error as? LilaPreferenceError, .empty) }
            _ = try await store.files.prepareDeletion(empty)
            XCTAssertEqual(try Data(contentsOf: url), Data())
            try FileManager.default.removeItem(at: url)
            do { _ = try await store.preview(empty); XCTFail("Removed archive accepted") }
            catch { XCTAssertEqual(error as? LilaPreferenceError, .missing) }
        }
    }

    @MainActor
    func testPreferencePartialFailureRestoresEmptyAndAbsentValuesWithoutOverwritingLaterEdits() async throws {
        try await withPreferenceStore { defaults, store, _ in
            defaults.set("", forKey: LilaUsageStore.shortcutsKey)
            let before = try store.snapshot()
            var target = before
            target[.recent] = .ids(["page.backups"])
            target[.shortcuts] = .ids(["page.backups"])
            target[.professional] = .toggle(false)
            let writer = LilaPreferenceStore(defaults: defaults, files: store.files) { field in
                if field == .shortcuts {
                    // Simulate another writer changing a not-yet-written field.
                    defaults.set(true, forKey: LilaUsageStore.professionalModeKey)
                }
            }
            let plan = try await writer.preview(LilaPreferenceBackup.data(for: target))
            do { try await writer.restore(plan); XCTFail("Overwrote a concurrent edit") }
            catch { XCTAssertEqual(error as? LilaPreferenceError, .externalChange) }
            XCTAssertNil(defaults.object(forKey: LilaUsageStore.recentKey))
            XCTAssertEqual(defaults.string(forKey: LilaUsageStore.shortcutsKey), "")
            XCTAssertTrue(defaults.bool(forKey: LilaUsageStore.professionalModeKey))
            let copies = try await store.files.list()
            XCTAssertEqual(copies.count, 1)
            let retained = try await store.files.archive(XCTUnwrap(copies.first))
            XCTAssertEqual(retained.snapshot, before)
        }
    }

    @MainActor
    func testPreferenceRestoreJournalSurvivesInterruptionAndClearsOnVerifiedFinish() async throws {
        try await withPreferenceStore { defaults, store, root in
            defaults.set(true, forKey: LilaUsageStore.professionalModeKey)
            let before = try store.snapshot()
            var target = before
            target[.professional] = .toggle(false)
            target[.grid] = .toggle(false)
            let plan = try await store.preview(LilaPreferenceBackup.data(for: target))
            let initialPending = try await store.pendingRestore()
            XCTAssertNil(initialPending, "Journal existed before any restore")
            // Simulate a kill after preparation: pre-restore backup
            // and journal exist, preferences untouched.
            try await store.files.prepareRestore(plan)
            let pendingValue = try await store.pendingRestore()
            let pending = try XCTUnwrap(pendingValue,
                                        "Interrupted restore left no recoverable record")
            XCTAssertEqual(pending.before, before, "Journal lost the pre-restore state")
            XCTAssertEqual(pending.targetDigest, plan.archive.sha256)
            XCTAssertEqual(try store.snapshot(), before, "Preparation wrote preferences")
            // The journal file is not listed as a backup copy.
            let copies = try await store.files.list()
            XCTAssertEqual(copies.count, 1, "Journal leaked into the backup list")
            // Completing the restore verifies and clears the journal.
            let wrote = try await store.restore(plan)
            XCTAssertEqual(wrote, .applied, "Restore reported a no-op after writing")
            XCTAssertEqual(try store.snapshot(), target)
            let clearedPending = try await store.pendingRestore()
            XCTAssertNil(clearedPending,
                         "Verified restore left an unfinished-restore record")
            // Duplicate restore of the same preview is a truthful
            // no-op: no writes, no extra pre-restore copy.
            let copiesBefore = try await store.files.list().count
            let again = try await store.restore(plan)
            XCTAssertEqual(again, .alreadyMatching, "Duplicate restore claimed to write")
            XCTAssertEqual(try store.snapshot(), target)
            let copiesAfter = try await store.files.list().count
            XCTAssertEqual(copiesAfter, copiesBefore,
                           "Duplicate restore saved another pre-restore copy")
            let finalPending = try await store.pendingRestore()
            XCTAssertNil(finalPending)
            _ = root
        }
    }

    @MainActor
    func testPreferencePendingRestoreCanBeDismissedAndCorruptJournalSurfaces() async throws {
        try await withPreferenceStore { defaults, store, root in
            defaults.set(true, forKey: LilaUsageStore.professionalModeKey)
            let before = try store.snapshot()
            var target = before
            target[.professional] = .toggle(false)
            let plan = try await store.preview(LilaPreferenceBackup.data(for: target))
            try await store.files.prepareRestore(plan)
            let pendingBeforeDismiss = try await store.pendingRestore()
            XCTAssertNotNil(pendingBeforeDismiss)
            // User confirms current preferences: record clears,
            // preferences unchanged.
            try await store.files.dismissPendingRestore()
            let pendingAfterDismiss = try await store.pendingRestore()
            XCTAssertNil(pendingAfterDismiss)
            XCTAssertEqual(try store.snapshot(), before, "Dismissing the record changed preferences")
            // A corrupt journal is an error, never silently dropped.
            let journal = root.appendingPathComponent("Copies/RestoreJournal.json")
            try Data("not json".utf8).write(to: journal)
            do {
                _ = try await store.pendingRestore()
                XCTFail("Corrupt restore journal was silently ignored")
            } catch {
                XCTAssertEqual(error as? LilaPreferenceError, .unreadable)
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: journal.path),
                          "Corrupt journal was deleted instead of surfaced")
        }
    }

    @MainActor
    func testPreferenceNoChangeRestoreWritesNothingAndSavesNoCopy() async throws {
        try await withPreferenceStore { defaults, store, _ in
            defaults.set(true, forKey: LilaUsageStore.professionalModeKey)
            let plan = try await store.preview(LilaPreferenceBackup.data(for: store.snapshot()))
            XCTAssertTrue(plan.changes.isEmpty)
            let wrote = try await store.restore(plan)
            XCTAssertEqual(wrote, .alreadyMatching, "No-change restore claimed to write")
            let noChangeCopies = try await store.files.list()
            XCTAssertTrue(noChangeCopies.isEmpty,
                          "No-change restore saved a pre-restore copy")
            let noChangePending = try await store.pendingRestore()
            XCTAssertNil(noChangePending,
                         "No-change restore left a journal")
        }
    }

    @MainActor
    func testPreferenceNewRestoreNeverOverwritesPendingJournal() async throws {
        try await withPreferenceStore { defaults, store, root in
            defaults.set(true, forKey: LilaUsageStore.professionalModeKey)
            let before = try store.snapshot()
            var target = before
            target[.professional] = .toggle(false)
            let interrupted = try await store.preview(LilaPreferenceBackup.data(for: target))
            try await store.files.prepareRestore(interrupted)
            // A different restore must not silently replace the
            // interrupted record.
            var other = before
            other[.grid] = .toggle(false)
            let otherPlan = try await store.preview(LilaPreferenceBackup.data(for: other))
            do {
                _ = try await store.restore(otherPlan)
                XCTFail("New restore overwrote the pending journal")
            } catch {
                XCTAssertEqual(error as? LilaPreferenceError, .recoveryRequired)
            }
            XCTAssertEqual(try store.snapshot(), before, "Refused restore wrote preferences")
            let survivingPending = try await store.pendingRestore()
            XCTAssertEqual(survivingPending?.targetDigest,
                           interrupted.archive.sha256, "Pending journal was replaced")
            // Returning to the pre-interruption state is allowed and
            // clears the record once verified (here it is a no-op
            // write-wise only after preferences actually move).
            defaults.set(false, forKey: LilaUsageStore.professionalModeKey)
            let backPlan = try await store.preview(LilaPreferenceBackup.data(for: before))
            let wrote = try await store.restore(backPlan)
            XCTAssertEqual(wrote, .applied)
            XCTAssertEqual(try store.snapshot(), before)
            let returnedPending = try await store.pendingRestore()
            XCTAssertNil(returnedPending,
                         "Verified return left the journal behind")
            // A corrupt journal also blocks preparation instead of
            // being overwritten.
            let journal = root.appendingPathComponent("Copies/RestoreJournal.json")
            try Data("not json".utf8).write(to: journal)
            let plan = try await store.preview(LilaPreferenceBackup.data(for: target))
            do {
                try await store.files.prepareRestore(plan)
                XCTFail("Corrupt journal was overwritten by a new restore")
            } catch {
                XCTAssertEqual(error as? LilaPreferenceError, .unreadable)
            }
            XCTAssertEqual(try Data(contentsOf: journal), Data("not json".utf8),
                           "Corrupt journal bytes were replaced")
        }
    }

    // LS-AUDIT-0009 / PF-corrupt: preferences already match the
    // backup, but the on-disk restore journal is damaged. The
    // restore must not report a plain no-op: the damaged journal
    // is a distinct outcome, its bytes stay untouched, a repeat
    // attempt reports the same state, and the next launch still
    // surfaces the journal as unreadable.
    @MainActor
    func testPreferenceNoChangeRestoreReportsDamagedJournalInsteadOfPlainNoOp() async throws {
        try await withPreferenceStore { defaults, store, root in
            defaults.set(true, forKey: LilaUsageStore.professionalModeKey)
            let target = try store.snapshot()
            let plan = try await store.preview(LilaPreferenceBackup.data(for: target))
            XCTAssertTrue(plan.changes.isEmpty)
            let journal = root.appendingPathComponent("Copies/RestoreJournal.json")
            try FileManager.default.createDirectory(at: journal.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try Data("not json".utf8).write(to: journal)
            let outcome = try await store.restore(plan)
            XCTAssertEqual(outcome, .alreadyMatchingJournalPending(.unreadable),
                           "No-change restore folded a damaged journal into a plain no-op")
            XCTAssertEqual(try Data(contentsOf: journal), Data("not json".utf8),
                           "Damaged journal bytes were modified or deleted")
            let repeated = try await store.restore(plan)
            XCTAssertEqual(repeated, outcome,
                           "Repeat no-change restore did not report the same pending state")
            XCTAssertEqual(try store.snapshot(), target,
                           "No-change restore wrote preferences")
            do {
                _ = try await store.pendingRestore()
                XCTFail("Damaged journal was silently dropped")
            } catch {
                XCTAssertEqual(error as? LilaPreferenceError, .unreadable)
            }
        }
    }

    // LS-AUDIT-0009 / PF-other-journal: preferences already match
    // this backup, but the on-disk journal belongs to a different,
    // interrupted restore. This restore must neither consume that
    // journal nor report a plain no-op.
    @MainActor
    func testPreferenceNoChangeRestoreLeavesOtherRestoreJournalAndReportsIt() async throws {
        try await withPreferenceStore { defaults, store, root in
            defaults.set(true, forKey: LilaUsageStore.professionalModeKey)
            let before = try store.snapshot()
            var otherTarget = before
            otherTarget[.professional] = .toggle(false)
            let otherPlan = try await store.preview(LilaPreferenceBackup.data(for: otherTarget))
            // An interrupted restore of the other backup leaves its
            // journal (and its pre-restore copy) behind.
            try await store.files.prepareRestore(otherPlan)
            let journal = root.appendingPathComponent("Copies/RestoreJournal.json")
            let journalBytes = try Data(contentsOf: journal)
            // Preferences now already match this backup exactly.
            let plan = try await store.preview(LilaPreferenceBackup.data(for: before))
            XCTAssertTrue(plan.changes.isEmpty)
            let outcome = try await store.restore(plan)
            guard case let .alreadyMatchingJournalPending(.otherRestore(digest, _)) = outcome else {
                XCTFail("No-change restore hid another restore's journal: \(outcome)")
                return
            }
            XCTAssertEqual(digest, otherPlan.archive.sha256)
            XCTAssertEqual(try Data(contentsOf: journal), journalBytes,
                           "Another restore's journal was consumed or rewritten")
            let pending = try await store.pendingRestore()
            XCTAssertEqual(pending?.targetDigest, otherPlan.archive.sha256,
                           "Pending record no longer describes the interrupted restore")
            XCTAssertEqual(try store.snapshot(), before,
                           "No-change restore wrote preferences")
        }
    }

    // The one close-out a no-change restore performs without a
    // pending report: the journal is this same restore's, left by
    // an interruption after its writes had already landed. It is
    // closed, verified gone, and the outcome is a plain no-op.
    @MainActor
    func testPreferenceNoChangeRestoreClosesOwnInterruptedJournal() async throws {
        try await withPreferenceStore { defaults, store, _ in
            defaults.set(true, forKey: LilaUsageStore.professionalModeKey)
            let before = try store.snapshot()
            var target = before
            target[.professional] = .toggle(false)
            let plan = try await store.preview(LilaPreferenceBackup.data(for: target))
            try await store.files.prepareRestore(plan)
            // The interrupted restore had in fact finished writing
            // before the interruption.
            defaults.set(false, forKey: LilaUsageStore.professionalModeKey)
            XCTAssertEqual(try store.snapshot(), target)
            let outcome = try await store.restore(plan)
            XCTAssertEqual(outcome, .alreadyMatching,
                           "Own interrupted journal was not closed by the no-change restore")
            let pending = try await store.pendingRestore()
            XCTAssertNil(pending, "Own journal survived its verified close-out")
        }
    }
}
