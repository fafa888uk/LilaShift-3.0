import CryptoKit
import Foundation
import Security
import XCTest
import ZIPFoundation
@testable import GestaltX

/// 6.4 cloud backup pins: envelope round trip and wrong-key
/// failure, payload verification (hashes + Gestalt parse), and
/// the store-level library transfer the cloud restore lands in —
/// records install as verified pairs, originals only for the
/// matching device ID, and nothing already present is overwritten.
final class CloudBackupTests: XCTestCase {

    func testOnlyAnExplicitlyAbsentAnchorAllowsInsertion() throws {
        let record = DeviceAnchor.Record(installID: UUID().uuidString, createdAt: Date(), identityBackup: nil)
        let stored = try JSONEncoder().encode(record)
        XCTAssertEqual(DeviceAnchor.interpret(status: errSecItemNotFound, data: nil), .absent)
        XCTAssertEqual(DeviceAnchor.interpret(status: errSecSuccess, data: stored), .found(record))
        XCTAssertEqual(DeviceAnchor.interpret(status: errSecSuccess, data: Data()), .unavailable)
        XCTAssertEqual(DeviceAnchor.interpret(status: errSecInteractionNotAllowed, data: nil), .unavailable)
        XCTAssertEqual(DeviceAnchor.interpret(status: errSecAuthFailed, data: stored), .unavailable)
    }

    func testConfirmingOneBindingNeverActsOnAnotherWithTheSameVisibleTail() throws {
        let tail = String(UUID().uuidString.suffix(4))
        let a = UUID().uuidString + tail
        let b = UUID().uuidString + tail
        let expected = CloudBackupService.identity(a)
        XCTAssertEqual(try CloudBackupService.confirmedToken(expected, currentToken: a), a)
        XCTAssertThrowsError(try CloudBackupService.confirmedToken(expected, currentToken: b)) { error in
            XCTAssertEqual(error as? CloudBackupError, .bindingChanged)
        }
        XCTAssertThrowsError(try CloudBackupService.confirmedToken(expected, currentToken: nil)) { error in
            XCTAssertEqual(error as? CloudBackupError, .notBound)
        }
        XCTAssertThrowsError(try CloudBackupService.confirmedToken("", currentToken: a))
    }

    func testRestoreChoiceIsBoundLocallyAndNotReloadedFromTheWire() throws {
        let a = "device-a", b = "device-b"
        let row: [String: Any] = ["version": a.count, "size": Data(b.utf8).count,
                                  "created_at": Date().timeIntervalSince1970,
                                  "app_version": "test", "bindingDigest": BackupEngine.sha256Hex(of: Data(a.utf8))]
        let bytes = try JSONSerialization.data(withJSONObject: row)
        let remote = try JSONDecoder().decode(CloudBackupService.RemoteVersion.self, from: bytes)
        XCTAssertFalse(remote.belongs(to: a))
        let selected = remote.scoped(to: a)
        XCTAssertTrue(selected.belongs(to: a))
        XCTAssertFalse(selected.belongs(to: b))
        XCTAssertNotEqual(remote.scoped(to: b), selected)
        let encoded = try JSONEncoder().encode(selected)
        let decoded = try JSONDecoder().decode(CloudBackupService.RemoteVersion.self, from: encoded)
        XCTAssertFalse(decoded.belongs(to: a))
        XCTAssertEqual(decoded, remote)
    }

    func testInterruptedUploadKeepsOnlyDigestEvidenceAndRejectsSameSizeSubstitution() throws {
        let name = "test.cloud.intent." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let body = Data("synthetic-encrypted-envelope".utf8)
        let token = UUID().uuidString
        let intent = try CloudUploadIntent(envelope: body, contentDigest: BackupEngine.sha256Hex(of: body),
                                           token: token)
        let raw = try intent.stage(in: defaults)
        XCTAssertNil(raw.range(of: body))
        XCTAssertNil(raw.range(of: Data(token.utf8)))
        XCTAssertNil(defaults.object(forKey: CloudBackupAuto.confirmedUploadKey))
        XCTAssertThrowsError(try JSONDecoder().decode(CloudUploadReceipt.self, from: raw))
        let journal = try JSONDecoder().decode(CloudUploadIntent.self, from: raw)
        XCTAssertEqual(journal, intent)
        XCTAssertTrue(journal.matches(body, token: token))
        XCTAssertFalse(journal.matches(body, token: UUID().uuidString))
        XCTAssertFalse(journal.matches(Data(body.reversed()), token: token))
        XCTAssertFalse(journal.matches(Data(), token: token))
        XCTAssertThrowsError(try CloudUploadIntent(envelope: body, contentDigest: "digest", token: ""))
        XCTAssertThrowsError(try CloudUploadIntent(envelope: Data(), contentDigest: "digest", token: token))
        XCTAssertFalse(CloudUploadIntent.definitelyUnsent(URLError(.timedOut)))
        XCTAssertFalse(CloudUploadIntent.definitelyUnsent(URLError(.networkConnectionLost)))
        XCTAssertFalse(CloudUploadIntent.definitelyUnsent(CancellationError()))
        XCTAssertTrue(CloudUploadIntent.definitelyUnsent(URLError(.cannotFindHost)))
        // Local failures raised before the request reaches the network
        // are equally certain nothing was sent; server verdicts and the
        // unverified marker itself are not.
        XCTAssertTrue(CloudUploadIntent.definitelyUnsent(CloudBackupError.keyUnavailable))
        XCTAssertTrue(CloudUploadIntent.definitelyUnsent(CloudBackupError.bindingChanged))
        XCTAssertTrue(CloudUploadIntent.definitelyUnsent(CloudBackupError.notBound))
        XCTAssertTrue(CloudUploadIntent.definitelyUnsent(CloudBackupError.invalidPackage))
        XCTAssertFalse(CloudUploadIntent.definitelyUnsent(CloudBackupError.unauthorized))
        XCTAssertFalse(CloudUploadIntent.definitelyUnsent(CloudBackupError.server(status: 500)))
        XCTAssertFalse(CloudUploadIntent.definitelyUnsent(CloudBackupError.uploadUnverified))
        XCTAssertFalse(CloudUploadIntent.definitelyUnsent(CloudBackupError.pendingNotOnServer))
    }

    private func listedVersion(version: Int, size: Int, sha256: String?,
                                 token: String) throws -> CloudBackupService.RemoteVersion {
        var row: [String: Any] = ["version": version, "size": size,
                                  "created_at": Date().timeIntervalSince1970,
                                  "app_version": "test"]
        if let sha256 { row["sha256"] = sha256 }
        let bytes = try JSONSerialization.data(withJSONObject: row)
        return try JSONDecoder().decode(CloudBackupService.RemoteVersion.self, from: bytes).scoped(to: token)
    }

    func testReceiptMatchesOnlyItsOwnListedVersion() throws {
        let body = Data("synthetic-encrypted-envelope".utf8)
        let token = UUID().uuidString
        let intent = try CloudUploadIntent(envelope: body, contentDigest: BackupEngine.sha256Hex(of: body),
                                           token: token)
        let receipt = try CloudUploadReceipt(version: 9, size: body.count, intent: intent)
        // The exact row: version, size, binding and the reported
        // envelope digest all agree.
        XCTAssertTrue(receipt.matchesListedVersion(
            try listedVersion(version: 9, size: body.count, sha256: intent.envelopeDigest, token: token),
            token: token))
        // A server predating the digest field can still prove the row
        // by version, size and binding alone.
        XCTAssertTrue(receipt.matchesListedVersion(
            try listedVersion(version: 9, size: body.count, sha256: nil, token: token),
            token: token))
        // Version alone is not evidence: a different version, a
        // different size, another binding, or a different stored
        // digest each mean this receipt's upload is not that row.
        XCTAssertFalse(receipt.matchesListedVersion(
            try listedVersion(version: 10, size: body.count, sha256: intent.envelopeDigest, token: token),
            token: token))
        XCTAssertFalse(receipt.matchesListedVersion(
            try listedVersion(version: 9, size: body.count + 1, sha256: intent.envelopeDigest, token: token),
            token: token))
        XCTAssertFalse(receipt.matchesListedVersion(
            try listedVersion(version: 9, size: body.count, sha256: intent.envelopeDigest, token: token),
            token: UUID().uuidString))
        XCTAssertFalse(receipt.matchesListedVersion(
            try listedVersion(version: 9, size: body.count,
                              sha256: BackupEngine.sha256Hex(of: Data("other".utf8)), token: token),
            token: token))
    }

    func testClearPendingRemovesOnlyThePendingRecord() throws {
        let name = "test.cloud.clearpending." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("digest", forKey: CloudBackupAuto.digestDefaultsKey)
        defaults.set(123.0, forKey: CloudBackupAuto.confirmedUploadKey)
        defaults.set(7, forKey: CloudBackupAuto.confirmedVersionKey)
        defaults.set(Data("pending".utf8), forKey: CloudBackupAuto.pendingUploadKey)
        XCTAssertTrue(CloudBackupAuto.clearPending(in: defaults))
        XCTAssertNil(defaults.object(forKey: CloudBackupAuto.pendingUploadKey))
        XCTAssertEqual(defaults.string(forKey: CloudBackupAuto.digestDefaultsKey), "digest")
        XCTAssertEqual(defaults.double(forKey: CloudBackupAuto.confirmedUploadKey), 123.0)
        XCTAssertEqual(defaults.integer(forKey: CloudBackupAuto.confirmedVersionKey), 7)
    }

    func testOnlyTheCurrentUnsentAttemptMayRestoreOlderEvidence() throws {
        let name = "test.cloud.undo." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let token = UUID().uuidString
        let original = try CloudUploadIntent(envelope: Data("first".utf8), contentDigest: "first", token: token)
        let first = try original.stage(in: defaults)
        let replacement = try CloudUploadIntent(envelope: Data("second".utf8), contentDigest: "second", token: token)
        let second = try replacement.stage(in: defaults)
        XCTAssertThrowsError(try CloudUploadIntent.undoUnsent(first, previous: nil, in: defaults))
        XCTAssertEqual(defaults.data(forKey: CloudBackupAuto.pendingUploadKey), second)
        try CloudUploadIntent.undoUnsent(second, previous: first, in: defaults)
        XCTAssertEqual(defaults.data(forKey: CloudBackupAuto.pendingUploadKey), first)
        try CloudUploadIntent.undoUnsent(first, previous: nil, in: defaults)
        XCTAssertNil(defaults.object(forKey: CloudBackupAuto.pendingUploadKey))
        XCTAssertNil(defaults.object(forKey: CloudBackupAuto.confirmedUploadKey))
    }

    private func uploadFixture(token: String, key: SymmetricKey) throws -> (Data, CloudUploadIntent) {
        let pref = try LilaPreferenceBackup.data(for: LilaPreferenceSnapshot(), now: Date())
        let item = CloudBackupPackage.Item(path: "preferences.json", byteCount: pref.count,
            sha256: BackupEngine.sha256Hex(of: pref), kind: "preferences")
        let archive = try zipData(entries: [
            ("manifest.json", try manifestData(items: [item])),
            (item.path, pref)
        ])
        let digest = try XCTUnwrap(CloudBackupPackage.contentDigest(archive))
        let body = try CloudBackupCrypto.seal(archive, key: key)
        return (body, try CloudUploadIntent(envelope: body, contentDigest: digest, token: token))
    }

    func testReadbackChecksExactUploadBeforeAdvancingMarkers() throws {
        let name = "test.cloud.readback." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let key = SymmetricKey(size: .bits256)
        let token = UUID().uuidString
        let (body, intent) = try uploadFixture(token: token, key: key)
        var changed = body
        changed[changed.startIndex] ^= 1
        let revision = body.count
        let receipt = try CloudUploadReceipt(version: revision, size: body.count, intent: intent)
        try receipt.stage(in: defaults)
        func confirm(_ saved: CloudUploadReceipt, _ bytes: Data) throws {
            try saved.confirm(bytes, token: token, key: key, in: defaults, isCurrent: { true })
        }
        XCTAssertThrowsError(try confirm(receipt, changed))
        XCTAssertNil(defaults.object(forKey: CloudBackupAuto.confirmedUploadKey))
        XCTAssertNil(defaults.string(forKey: CloudBackupAuto.digestDefaultsKey))
        XCTAssertNotNil(defaults.data(forKey: CloudBackupAuto.pendingUploadKey))
        XCTAssertThrowsError(try confirm(receipt, Data()))
        let newer = try CloudUploadReceipt(version: revision + 1, size: body.count, intent: intent)
        try newer.stage(in: defaults)
        XCTAssertThrowsError(try confirm(receipt, body))
        try confirm(newer, body)
        XCTAssertEqual(defaults.integer(forKey: CloudBackupAuto.confirmedVersionKey), newer.version)
        XCTAssertFalse(CloudBackupAuto.needsCloudReview(in: defaults))
        XCTAssertEqual(defaults.string(forKey: CloudBackupAuto.digestDefaultsKey), intent.contentDigest)
        XCTAssertNotNil(defaults.object(forKey: CloudBackupAuto.confirmedUploadKey))
        XCTAssertNil(defaults.data(forKey: CloudBackupAuto.pendingUploadKey))
        XCTAssertThrowsError(try confirm(newer, body))
        XCTAssertThrowsError(try CloudUploadReceipt(version: revision, size: body.count + 1, intent: intent))
        XCTAssertThrowsError(try CloudUploadReceipt(version: 0, size: body.count, intent: intent))
    }

    func testPersistedReceiptChecksAccountKeyAndPayloadAfterRelaunch() throws {
        let name = "test.cloud.relaunch." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let key = SymmetricKey(size: .bits256)
        let token = UUID().uuidString
        let (body, intent) = try uploadFixture(token: token, key: key)
        let receipt = try CloudUploadReceipt(version: body.count, size: body.count, intent: intent)
        try receipt.stage(in: defaults)
        let journal = try XCTUnwrap(defaults.data(forKey: CloudBackupAuto.pendingUploadKey))
        XCTAssertNil(journal.range(of: Data(token.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(CloudUploadIntent.self, from: journal))
        let saved = try JSONDecoder().decode(CloudUploadReceipt.self, from: journal)
        XCTAssertFalse(saved.belongs(to: UUID().uuidString))
        XCTAssertThrowsError(try saved.confirm(body, token: UUID().uuidString, key: key, in: defaults,
                                               isCurrent: { true }))
        XCTAssertThrowsError(try saved.confirm(body, token: token, key: SymmetricKey(size: .bits256),
                                               in: defaults, isCurrent: { true }))
        XCTAssertThrowsError(try saved.confirm(body, token: token, key: key, in: defaults,
                                               isCurrent: { false }))
        XCTAssertEqual(defaults.data(forKey: CloudBackupAuto.pendingUploadKey), journal)
        let mismatch = try CloudUploadIntent(envelope: body, contentDigest: "wrong", token: token)
        let different = try CloudUploadReceipt(version: saved.version, size: body.count, intent: mismatch)
        try different.stage(in: defaults)
        XCTAssertThrowsError(try different.confirm(body, token: token, key: key, in: defaults,
                                                   isCurrent: { true }))
        XCTAssertNil(defaults.object(forKey: CloudBackupAuto.confirmedUploadKey))
        XCTAssertNil(defaults.string(forKey: CloudBackupAuto.digestDefaultsKey))
        XCTAssertNotNil(defaults.data(forKey: CloudBackupAuto.pendingUploadKey))
    }

    func testLostResponsePreservesIntentAcrossFailedReadbackAndIgnoresStaleRecovery() throws {
        let name = "test.cloud.lost-response." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let key = SymmetricKey(size: .bits256)
        let token = UUID().uuidString
        let (body, intent) = try uploadFixture(token: token, key: key)
        let journal = try intent.stage(in: defaults)
        let receipt = try CloudUploadReceipt(version: body.count, size: body.count, intent: intent)
        XCTAssertThrowsError(try receipt.confirm(body, token: token, key: key, in: defaults,
                                                 isCurrent: { true }))
        XCTAssertThrowsError(try receipt.confirm(body, token: token, key: SymmetricKey(size: .bits256),
                                                 in: defaults, recovering: journal, isCurrent: { true }))
        XCTAssertEqual(defaults.data(forKey: CloudBackupAuto.pendingUploadKey), journal)
        let other = try CloudUploadIntent(envelope: body, contentDigest: "newer", token: token)
        let next = try JSONEncoder().encode(other)
        XCTAssertThrowsError(try receipt.confirm(body, token: token, key: key, in: defaults,
                                                 recovering: journal, isCurrent: {
            defaults.set(next, forKey: CloudBackupAuto.pendingUploadKey)
            return true
        }))
        XCTAssertEqual(defaults.data(forKey: CloudBackupAuto.pendingUploadKey), next)
        XCTAssertNil(defaults.object(forKey: CloudBackupAuto.confirmedUploadKey))
        let retry = try intent.stage(in: defaults)
        try receipt.confirm(body, token: token, key: key, in: defaults, recovering: retry, isCurrent: { true })
        XCTAssertEqual(defaults.string(forKey: CloudBackupAuto.digestDefaultsKey), intent.contentDigest)
        XCTAssertNil(defaults.object(forKey: CloudBackupAuto.pendingUploadKey))
        XCTAssertTrue(CloudBackupAuto.clearEvidence(in: defaults))
        XCTAssertNil(defaults.string(forKey: CloudBackupAuto.digestDefaultsKey))
        XCTAssertNil(defaults.object(forKey: CloudBackupAuto.confirmedUploadKey))
    }

    func testCloudScopeAndReinstallReviewNeverDependOnAutocreatedLocalFiles() throws {
        let name = "test.cloud.scope." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(CloudBackupAuto.needsCloudReview(in: defaults))
        XCTAssertEqual(CloudBackupScope.current(in: defaults), .all)
        defaults.set(CloudBackupScope.preferences.rawValue | 512, forKey: CloudBackupScope.defaultsKey)
        XCTAssertEqual(CloudBackupScope.current(in: defaults), .preferences)
        defaults.set(-1, forKey: CloudBackupScope.defaultsKey)
        XCTAssertTrue(CloudBackupScope.current(in: defaults).isEmpty)
        defaults.set("oldDigest", forKey: CloudBackupAuto.digestDefaultsKey)
        XCTAssertTrue(CloudBackupAuto.needsCloudReview(in: defaults))
        defaults.set(123.0, forKey: CloudBackupAuto.confirmedUploadKey)
        defaults.set(3, forKey: CloudBackupAuto.confirmedVersionKey)
        XCTAssertFalse(CloudBackupAuto.needsCloudReview(in: defaults))
        XCTAssertTrue(CloudBackupAuto.clearEvidence(in: defaults))
        XCTAssertNil(defaults.object(forKey: CloudBackupAuto.confirmedVersionKey))
        XCTAssertTrue(CloudBackupAuto.needsCloudReview(in: defaults))
    }

    func testQuickRestoreUsesLatestOriginEligibleDeviceCopyNotTheListOrder() {
        func item(_ time: TimeInterval, device: String = "test", source: DocumentSource = .device,
                  digest: String? = String(repeating: "a", count: 64)) -> BackupRecord {
            BackupRecord(id: UUID(), date: Date(timeIntervalSince1970: time), reason: "Manual backup",
                         source: source, deviceID: device, byteCount: 64, sha256: digest, provenance: .firstRead)
        }
        let eligible = item(2)
        let all = [item(9, device: "another"), item(8, source: .local), item(7, digest: nil),
                   item(6, digest: "not a digest"), eligible, item(1)]
        XCTAssertEqual(BackupQuickSelection.latest(all, installation: "test"), eligible)
        XCTAssertNil(BackupQuickSelection.latest(all, installation: nil))
    }

    func testTransferGateSerializesManualAndForegroundOperations() {
        let gate = CloudBackupAuto.UploadGate()
        XCTAssertTrue(gate.begin())
        XCTAssertFalse(gate.begin())
        gate.end()
        XCTAssertTrue(gate.begin())
        gate.end()
    }

    func testLibraryWriteCollisionRollsBackOnlyFreshFiles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let payload = root.appendingPathComponent("fixture.plist")
        let companion = root.appendingPathComponent("fixture.json")
        let old = Data("original".utf8)
        try old.write(to: companion)
        let proposed = Data("new".utf8)
        XCTAssertThrowsError(try GestaltFileStore.publishCloudLibraryFiles(
            [(payload, proposed), (companion, proposed)]))
        XCTAssertEqual(try Data(contentsOf: companion), old)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path), [companion.lastPathComponent])
        try fm.removeItem(at: companion)
        try GestaltFileStore.publishCloudLibraryFiles([(payload, proposed), (companion, proposed)])
        XCTAssertEqual(try Data(contentsOf: payload), proposed)
        XCTAssertEqual(try Data(contentsOf: companion), proposed)
    }

    @MainActor
    func testExportVerifiesWithoutReplacingAnExistingFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let content = Data("fixture".utf8)
        try CloudBackupFileIO.writeVerifiedExport(content, to: url)
        XCTAssertThrowsError(try CloudBackupFileIO.writeVerifiedExport(Data("other".utf8), to: url))
        XCTAssertEqual(try Data(contentsOf: url), content)
    }

    // MARK: Envelope crypto

    func testEnvelopeRoundTripAndWrongKeyFails() throws {
        let key = SymmetricKey(size: .bits256)
        let payload = Data("cloud-backup-fixture".utf8)
        let envelope = try CloudBackupCrypto.seal(payload, key: key)
        XCTAssertEqual(try CloudBackupCrypto.open(envelope, key: key), payload)

        let other = SymmetricKey(size: .bits256)
        XCTAssertThrowsError(try CloudBackupCrypto.open(envelope, key: other)) { error in
            XCTAssertEqual(error as? CloudBackupError, .decryptionFailed)
        }
        // Tampered envelope shape is rejected before decryption.
        XCTAssertThrowsError(try CloudBackupCrypto.open(Data("{}".utf8), key: key)) { error in
            XCTAssertEqual(error as? CloudBackupError, .invalidPackage)
        }
        // The server-side envelope contract (format + algorithm)
        // is the same one the install site validates.
        let parsed = try JSONSerialization.jsonObject(with: envelope) as? [String: Any]
        XCTAssertEqual(parsed?["format"] as? String, "lilashift.cloud-backup")
        XCTAssertEqual(parsed?["algorithm"] as? String, "AES-256-GCM")
    }

    func testUnsupportedEnvelopeVersionIsRejectedBeforeUse() throws {
        let key = SymmetricKey(size: .bits256)
        let envelope = try CloudBackupCrypto.seal(Data("fixture".utf8), key: key)
        var doc = try XCTUnwrap(JSONSerialization.jsonObject(with: envelope) as? [String: Any])
        doc["formatVersion"] = 2
        let data = try JSONSerialization.data(withJSONObject: doc)
        XCTAssertThrowsError(try CloudBackupCrypto.open(data, key: key)) { error in
            XCTAssertEqual(error as? CloudBackupError, .invalidPackage)
        }
    }

    func testContentDigestDoesNotRotateOnPreferenceExportTimeAlone() throws {
        func digest(_ time: TimeInterval, grid: Bool = true, home: [String]? = nil,
                    appearance: LilaThemeMode? = nil) throws -> String {
            var sample = LilaPreferenceSnapshot()
            sample[.grid] = .toggle(grid)
            if let home { sample[.essentialsOrder] = .ids(home) }
            if let appearance { sample[.appearance] = .appearance(appearance) }
            let pref = try LilaPreferenceBackup.data(for: sample, now: Date(timeIntervalSince1970: time))
            let item = CloudBackupPackage.Item(path: "preferences.json", byteCount: pref.count,
                sha256: BackupEngine.sha256Hex(of: pref), kind: "preferences")
            let archive = try zipData(entries: [
                ("manifest.json", try manifestData(items: [item])),
                ("preferences.json", pref)
            ])
            return try XCTUnwrap(CloudBackupPackage.contentDigest(archive))
        }
        XCTAssertEqual(try digest(100), try digest(500))
        XCTAssertEqual(try digest(100, appearance: .dark), try digest(500, appearance: .dark))
        XCTAssertNotEqual(try digest(100, appearance: .dark), try digest(100, appearance: .light))
        XCTAssertNotEqual(try digest(100), try digest(100, grid: false))
        let order = ["home.signing", "page.networkProbe"]
        XCTAssertEqual(try digest(100, home: order), try digest(500, home: order))
        XCTAssertNotEqual(try digest(100, home: order), try digest(100, home: Array(order.reversed())))
    }

    // MARK: Bind code normalisation & failure mapping

    /// The site's code page displays the code grouped with a
    /// hyphen (XXXX-XXXX) while the server hashes the bare
    /// code: every as-displayed or casually typed shape must
    /// normalise to the same 8 characters.
    func testRemoteVersionConfirmationBelongsToTheBindingThatListedIt() throws {
        let a = "first-fixture", b = "second-fixture"
        let expected = CloudBackupService.identity(a)
        XCTAssertNoThrow(try CloudBackupService.verifyBinding(expected, currentToken: a))
        XCTAssertThrowsError(try CloudBackupService.verifyBinding(expected, currentToken: b)) {
            XCTAssertEqual($0 as? CloudBackupError, .bindingChanged)
        }
        XCTAssertThrowsError(try CloudBackupService.verifyBinding(nil, currentToken: a)) {
            XCTAssertEqual($0 as? CloudBackupError, .bindingChanged)
        }
        XCTAssertThrowsError(try CloudBackupService.verifyBinding(expected, currentToken: nil)) {
            XCTAssertEqual($0 as? CloudBackupError, .notBound)
        }
        let bytes = Data(#"{"version":1,"size":42,"created_at":10,"app_version":"fixture","bindingID":"untrusted"}"#.utf8)
        var version = try JSONDecoder().decode(CloudBackupService.RemoteVersion.self, from: bytes)
        XCTAssertNil(version.bindingID)
        version = version.scoped(to: a)
        XCTAssertEqual(version.bindingID, expected)
        let encoded = try JSONEncoder().encode(version)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["version", "size", "created_at", "app_version"])
        XCTAssertNil(try JSONDecoder().decode(CloudBackupService.RemoteVersion.self, from: encoded).bindingID)
    }

    func testCloudPresentationNeverEnablesWritesOnAnUnverifiedOrStaleList() {
        for bound in [true, false] {
            for loading in [true, false] {
                for failed in [true, false] {
                    for missing in [true, false] {
                        for populated in [true, false] {
                            let state = CloudBackupDisplayState.resolve(bound: bound, loading: loading, failed: failed,
                                                                        missingKey: missing, hasVersions: populated)
                            let permits = bound && !loading && !failed && !missing
                            XCTAssertEqual(state.permitsUpload, permits)
                            XCTAssertEqual(state.permitsRestore, permits && populated)
                            XCTAssertEqual(state == .unbound, !bound)
                            XCTAssertEqual(state == .empty, permits && !populated)
                            XCTAssertEqual(state == .refreshFailed, bound && !loading && failed)
                        }
                    }
                }
            }
        }
    }

    func testUIAndSubmissionValidateTheSameEightCharacters() {
        for code in ["ＡＢ１２‑ＣＤ３４", "AB12 CD34", "a-b12—cd34"] {
            XCTAssertTrue(CloudBackupService.isValidBindCode(code))
        }
        for code in ["", "AB12CD3", "AB12-CD345", "AB12_C34", "AB12!D34", "一B12CD34"] {
            XCTAssertFalse(CloudBackupService.isValidBindCode(code))
        }
    }

    func testNormalizedBindCodeStripsGroupingAndCase() {
        XCTAssertEqual(CloudBackupService.normalizedBindCode("AB12-CD34"), "AB12CD34")
        XCTAssertEqual(CloudBackupService.normalizedBindCode("ab12cd34"), "AB12CD34")
        XCTAssertEqual(CloudBackupService.normalizedBindCode("ＡＢ１２‑ＣＤ３４"), "AB12CD34")
        XCTAssertEqual(CloudBackupService.normalizedBindCode("AB12 CD34"), "AB12CD34")
        XCTAssertEqual(CloudBackupService.normalizedBindCode(" AB12-CD34 "), "AB12CD34")
    }

    /// The server names the two code failures; the page must
    /// tell them apart (an expired code needs a fresh one, a
    /// wrong one needs a re-check), and unnamed failures keep
    /// the status-only mapping.
    func testBindFailureMapping() {
        XCTAssertEqual(
            CloudBackupService.bindFailure(
                status: 401, data: Data(#"{"error":"BIND_CODE_EXPIRED"}"#.utf8)),
            .bindCodeExpired)
        XCTAssertEqual(
            CloudBackupService.bindFailure(
                status: 401, data: Data(#"{"error":"BIND_CODE_INVALID"}"#.utf8)),
            .bindCodeInvalid)
        XCTAssertEqual(
            CloudBackupService.bindFailure(status: 401, data: Data()),
            .unauthorized)
        XCTAssertEqual(
            CloudBackupService.bindFailure(status: 500, data: Data()),
            .server(status: 500))
    }

    // MARK: Payload verification

    private func zipData(entries: [(String, Data)]) throws -> Data {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: url) }
        let archive = try Archive(url: url, accessMode: .create)
        for (path, data) in entries {
            try archive.addEntry(with: path, type: .file,
                                 uncompressedSize: Int64(data.count),
                                 compressionMethod: .deflate) { offset, count in
                let start = Int(offset)
                let end = min(start + count, data.count)
                guard start < end else { return Data() }
                return data.subdata(in: start..<end)
            }
        }
        return try Data(contentsOf: url)
    }

    private func manifestData(items: [CloudBackupPackage.Item]) throws -> Data {
        let manifest = CloudBackupPackage.Manifest(
            format: CloudBackupPackage.formatID, formatVersion: 1,
            createdAt: Date(), appVersion: "6.4", items: items)
        return try JSONEncoder().encode(manifest)
    }

    func testPayloadVerifyAcceptsAndRejectsTampering() throws {
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CacheExtra": ["k": "v"]], format: .binary, options: 0)
        let item = CloudBackupPackage.Item(
            path: "gestalt/backup.plist", byteCount: plist.count,
            sha256: BackupEngine.sha256Hex(of: plist), kind: "gestalt-backup")
        let good = try zipData(entries: [
            ("manifest.json", try manifestData(items: [item])),
            ("gestalt/backup.plist", plist),
        ])
        XCTAssertEqual(try CloudBackupPackage.verify(good).items, [item])

        // Same package, one payload byte flipped: the recorded
        // digest no longer matches, verification must refuse.
        var flipped = plist
        flipped[flipped.count - 1] ^= 0xFF
        let bad = try zipData(entries: [
            ("manifest.json", try manifestData(items: [item])),
            ("gestalt/backup.plist", flipped),
        ])
        XCTAssertThrowsError(try CloudBackupPackage.verify(bad)) { error in
            XCTAssertEqual(error as? CloudBackupError, .invalidPackage)
        }
        // Content digest is stable for identical item sets.
        XCTAssertEqual(CloudBackupPackage.contentDigest(good),
                       CloudBackupPackage.contentDigest(good))
    }

    func testManifestMustDescribeTheExactPayloadAndItsKind() throws {
        let data = Data("{}".utf8)
        func item(_ path: String, _ kind: String) -> CloudBackupPackage.Item {
            .init(path: path, byteCount: data.count, sha256: BackupEngine.sha256Hex(of: data), kind: kind)
        }
        let good = item("preferences.json", "preferences")
        for bad in [item("identity.json", "preferences"), item("../preferences.json", "preferences"),
                    item("gestalt/nested/x.json", "gestalt-record"), item("other", "preferences")] {
            let zip = try zipData(entries: [("manifest.json", try manifestData(items: [bad])), (bad.path, data)])
            XCTAssertThrowsError(try CloudBackupPackage.verify(zip))
        }
        let extra = try zipData(entries: [("manifest.json", try manifestData(items: [good])),
                                          (good.path, data), ("unlisted.json", data)])
        XCTAssertThrowsError(try CloudBackupPackage.verify(extra))
        let duplicate = try zipData(entries: [("manifest.json", try manifestData(items: [good, good])),
                                              (good.path, data)])
        XCTAssertThrowsError(try CloudBackupPackage.verify(duplicate))
    }

    // MARK: Store library transfer

    private func makeStore(in directory: URL, deviceID: String) throws -> GestaltFileStore {
        let device = directory.appendingPathComponent("device.plist")
        let bytes = try PropertyListSerialization.data(
            fromPropertyList: ["CacheExtra": ["setting": "alpha"]], format: .binary, options: 0)
        try bytes.write(to: device)
        return GestaltFileStore(
            deviceURL: device,
            backupDirectory: directory.appendingPathComponent("backups"),
            deviceID: deviceID, acquire: { 1 }, release: { _ in })
    }

    func testLibraryTransferRoundTripAndDeviceIDGate() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let sourceDir = root.appendingPathComponent("source")
        try fm.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        let source = try makeStore(in: sourceDir, deviceID: "cloud-fixture")
        _ = try await source.loadDevice()
        let sourceRecords = try await source.backups()
        XCTAssertFalse(sourceRecords.isEmpty)

        // An original-values snapshot belonging to this store.
        let sourceBackups = sourceDir.appendingPathComponent("backups")
        let originals: [String: Any] = ["version": 1, "deviceID": "cloud-fixture",
                                        "identity": [String: String](),
                                        "values": [String: Any]()]
        try PropertyListSerialization.data(fromPropertyList: originals, format: .xml, options: 0)
            .write(to: sourceBackups.appendingPathComponent("OriginalValues.plist"))

        let files = try await source.cloudBackupLibraryFiles()
        XCTAssertTrue(files.contains { $0.filename == "OriginalValues.plist" })
        XCTAssertTrue(files.contains { $0.filename.hasSuffix(".json") })

        // Same device ID: records and originals install, and the
        // restored records verify through the normal read path.
        let sameDir = root.appendingPathComponent("same")
        try fm.createDirectory(at: sameDir, withIntermediateDirectories: true)
        let same = try makeStore(in: sameDir, deviceID: "cloud-fixture")
        let installed = try await same.installCloudBackupLibraryFiles(files)
        XCTAssertTrue(installed.installed.contains("OriginalValues.plist"))
        let restored = try await same.backups()
        XCTAssertEqual(Set(restored.map(\.id)), Set(sourceRecords.map(\.id)))
        for record in restored {
            let data = try await same.backupData(record)
            XCTAssertEqual(BackupEngine.sha256Hex(of: data), record.sha256)
        }

        // A second install of the same files overwrites nothing.
        let again = try await same.installCloudBackupLibraryFiles(files)
        XCTAssertTrue(again.installed.isEmpty)

        // Different device ID: records still install (they carry
        // their own digests), the original-values snapshot is
        // refused — recoverOriginals rebuilds from the records.
        let otherDir = root.appendingPathComponent("other")
        try fm.createDirectory(at: otherDir, withIntermediateDirectories: true)
        let other = try makeStore(in: otherDir, deviceID: "another-device")
        let gated = try await other.installCloudBackupLibraryFiles(files)
        XCTAssertTrue(gated.skipped.contains("OriginalValues.plist"))
        XCTAssertFalse(gated.installed.contains("OriginalValues.plist"))
        let otherRecords = try await other.backups()
        XCTAssertEqual(Set(otherRecords.map(\.id)),
                       Set(sourceRecords.map(\.id)))
    }

    /// A record whose payload no longer matches its recorded
    /// digest is refused as a pair — neither file lands.
    func testLibraryTransferRejectsDigestMismatch() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let sourceDir = root.appendingPathComponent("source")
        try fm.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        let source = try makeStore(in: sourceDir, deviceID: "cloud-fixture")
        _ = try await source.loadDevice()
        var files = try await source.cloudBackupLibraryFiles()
        let payloadIndex = files.firstIndex { $0.filename.hasSuffix(".plist") }!
        var tampered = files[payloadIndex].data
        tampered[tampered.count - 1] ^= 0xFF
        files[payloadIndex] = (files[payloadIndex].filename, tampered)

        let targetDir = root.appendingPathComponent("target")
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let target = try makeStore(in: targetDir, deviceID: "cloud-fixture")
        let result = try await target.installCloudBackupLibraryFiles(files)
        XCTAssertTrue(result.installed.isEmpty)
        let targetRecords = try await target.backups()
        XCTAssertTrue(targetRecords.isEmpty)
    }

    // MARK: - Device binding check

    func testDeviceCheckTailReadsLastFourHexCharacters() {
        XCTAssertEqual(CloudBackupDeviceCheck.tail(ofUDID: "00008110-001A2B3C4D5E000A"), "000A")
        XCTAssertEqual(CloudBackupDeviceCheck.tail(ofUDID: "00008110001a2b3c4d5e00ff"), "00FF")
        XCTAssertNil(CloudBackupDeviceCheck.tail(ofUDID: nil))
        XCTAssertNil(CloudBackupDeviceCheck.tail(ofUDID: ""))
        XCTAssertNil(CloudBackupDeviceCheck.tail(ofUDID: "abc"))
    }

    func testDeviceCheckVerdictComparesCaseInsensitively() {
        XCTAssertEqual(CloudBackupDeviceCheck.verdict(boundTail: "000a",
                                                      localUDID: "00008110-001A2B3C4D5E000A"), .matches)
        XCTAssertEqual(CloudBackupDeviceCheck.verdict(boundTail: "00FF",
                                                      localUDID: "00008110-001A2B3C4D5E000A"), .mismatch)
        XCTAssertEqual(CloudBackupDeviceCheck.verdict(boundTail: nil,
                                                      localUDID: "00008110-001A2B3C4D5E000A"), .unknown)
        XCTAssertEqual(CloudBackupDeviceCheck.verdict(boundTail: "000A",
                                                      localUDID: nil), .unknown)
    }

    // Signing-scope classification, pinned against the group sets
    // measured on production artifacts from both house lines
    // (2027-01-01). The direct-install line grants only the team
    // group — the old single-name check missed it and kept cloud
    // backup off for exactly the customers it serves.
    func testSigningScopeAcceptsTheDirectInstallTeamGroup() {
        XCTAssertTrue(CloudBackupSigningScope.isOurs(
            signedGroups: ["group.com.yifansun.aurora"]))
    }

    func testSigningScopeAcceptsTheAppDeclaredGroup() {
        XCTAssertTrue(CloudBackupSigningScope.isOurs(
            signedGroups: ["group.com.fafa.lilashift.aurora"]))
    }

    func testSigningScopeAcceptsThePartnerGroupShape() {
        // One partner-signed build's measured group set: five
        // slots under one random per-certificate prefix.
        let measured = (1...5).map { "group.3f16bf4124bff8d5.\($0)" }
        XCTAssertTrue(CloudBackupSigningScope.isOurs(signedGroups: measured))
        XCTAssertTrue(CloudBackupSigningScope.matchesPartnerGroupShape(
            ["group.5250084a880b035b.2", "group.5250084a880b035b.5",
             "group.5250084a880b035b.3", "group.5250084a880b035b.1"]))
    }

    func testSigningScopePinsTheMeasuredPartnerFamily() {
        // The family measured on the reference device's
        // partner-signed install (all four components agreed)
        // is pinned by name, and the family classifier the
        // permission overview uses reports its prefix.
        let air = (1...5).map { "group.3f16bf4124bff8d5.\($0)" }
        XCTAssertEqual(CloudBackupSigningScope.measuredPartnerFamily, Set(air))
        XCTAssertTrue(CloudBackupSigningScope.isOurs(signedGroups: air))
        XCTAssertEqual(CloudBackupSigningScope.partnerFamilyPrefix(signedGroups: air),
                       "3f16bf4124bff8d5")
        // Three of five is below the family threshold on both
        // the pinned path and the shape path.
        XCTAssertFalse(CloudBackupSigningScope.isOurs(
            signedGroups: Array(air.prefix(3))))
        XCTAssertNil(CloudBackupSigningScope.partnerFamilyPrefix(
            signedGroups: ["group.com.example.other"]))
    }

    func testSigningScopeRejectsForeignAndEmptySignatures() {
        XCTAssertFalse(CloudBackupSigningScope.isOurs(signedGroups: []))
        XCTAssertFalse(CloudBackupSigningScope.isOurs(
            signedGroups: ["group.com.example.someoneelse"]))
        // A split shape — slots under different prefixes — is not
        // the partner template and must not classify as ours.
        XCTAssertFalse(CloudBackupSigningScope.matchesPartnerGroupShape(
            ["group.3f16bf4124bff8d5.1", "group.5250084a880b035b.2",
             "group.922369ba56f2eadf.3", "group.11a11a1461419fc2.4"]))
        // Uppercase or short prefixes are not the measured shape.
        XCTAssertFalse(CloudBackupSigningScope.matchesPartnerGroupShape(
            ["group.3F16BF4124BFF8D5.1", "group.3F16BF4124BFF8D5.2",
             "group.3F16BF4124BFF8D5.3", "group.3F16BF4124BFF8D5.4"]))
    }
}
