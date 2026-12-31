import CryptoKit
import Foundation
import XCTest
import ZIPFoundation
@testable import GestaltX

/// 6.4 cloud backup pins: envelope round trip and wrong-key
/// failure, payload verification (hashes + Gestalt parse), and
/// the store-level library transfer the cloud restore lands in —
/// records install as verified pairs, originals only for the
/// matching device ID, and nothing already present is overwritten.
final class CloudBackupTests: XCTestCase {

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
        version.bindingID = expected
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
}
