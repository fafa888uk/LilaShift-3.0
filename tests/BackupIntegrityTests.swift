import Foundation
import XCTest
@testable import GestaltX

final class BackupIntegrityTests: XCTestCase {
    struct Failure: Error { let message: String }
    static func expectRejected(_ store: GestaltFileStore, record: BackupRecord) async {
        do {
            _ = try await store.backupData(record)
            XCTFail("Expected backupData to throw")
        } catch {
            XCTAssertTrue(error is GestaltFailure)
        }
    }

    func testMirrorRequiresTwoIdenticalVerifiedCopiesAndACompatibleRead() {
        var audit = DualVaultBackup.Audit(local: .verified, system: .verified)
        XCTAssertFalse(audit.redundant)
        audit.sameCopy = true
        XCTAssertFalse(audit.redundant)
        audit.matchesRead = true
        XCTAssertTrue(audit.redundant)
        audit.sameCopy = false
        XCTAssertFalse(audit.redundant)
        audit.sameCopy = true
        audit.matchesRead = false
        XCTAssertFalse(audit.redundant)
        audit.sourceCompatible = true
        for state: DualVaultBackup.State in [.unreadable, .invalid, .noDigest, .missing] {
            audit.system = state
            XCTAssertFalse(audit.redundant)
            XCTAssertEqual(audit.canMirror, state == .missing)
        }
    }

    func testVaultCandidateIgnoresOlderImportsManualAndForeignBackups() {
        func backup(_ age: TimeInterval, _ reason: String, _ installation: String = "test",
                    _ source: DocumentSource = .device) -> BackupRecord {
            BackupRecord(id: UUID(), date: Date(timeIntervalSince1970: age), reason: reason,
                         source: source, deviceID: installation, byteCount: 100, provenance: .firstRead)
        }
        let other = [backup(1, "Initial backup", "other"), backup(2, "Manual backup"),
                     backup(3, "Initial backup", "test", .local)]
        XCTAssertNil(GestaltFileStore.vaultSource(in: other, installation: "test"))
        let first = backup(4, "Original values snapshot")
        XCTAssertEqual(GestaltFileStore.vaultSource(in: other + [backup(5, "Initial backup"), first],
                                                    installation: "test"), first)
    }

    func testVaultAuditDoesNotInitializeAnEmptyStoreOrOverwriteCorruption() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let directory = root.appendingPathComponent("Backups")
        let device = root.appendingPathComponent("device.plist")
        let data = try CoreModuleFixtures.document().encoded()
        try data.write(to: device)
        let store = GestaltFileStore(deviceURL: device, backupDirectory: directory, deviceID: "test",
                                     acquire: { 1 }, release: { _ in })
        let before = await DualVaultBackup.audit(store: store, installation: "test", read: nil)
        XCTAssertEqual(before.local, .missing)
        XCTAssertEqual(before.system, .missing)
        XCTAssertNil(before.matchesRead)
        XCTAssertFalse(fm.fileExists(atPath: directory.path))
        let read = try await store.loadDevice()
        let ok = await DualVaultBackup.audit(store: store, installation: "test", read: read)
        XCTAssertTrue(ok.redundant)
        let mirror = root.appendingPathComponent(".gestaltx_factory_vault.plist")
        let damaged = Data([1, 2, 3])
        try damaged.write(to: mirror)
        let status = await store.ensureSystemVaultMirror()
        XCTAssertEqual(status.state, .invalid)
        XCTAssertEqual(try Data(contentsOf: mirror), damaged)
        XCTAssertEqual(try Data(contentsOf: device), data)
    }

    func testBackupIntegrity() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        let device = directory.appendingPathComponent("device.plist")
        let backups = directory.appendingPathComponent("backups")
        let bytes = try PropertyListSerialization.data(fromPropertyList: ["CacheExtra": ["setting": "alpha"]], format: .binary, options: 0)
        try bytes.write(to: device)
        let store = GestaltFileStore(deviceURL: device, backupDirectory: backups, deviceID: "integrity-fixture", acquire: { 1 }, release: { _ in })
        _ = try await store.loadDevice()
        let record = try await store.backups().first!
        let unchangedBackupData = try await store.backupData(record)
        XCTAssert(unchangedBackupData == bytes, "Unchanged backup passes verification")
        let backupURL = backups.appendingPathComponent(record.filename)
        var altered = try GestaltDocument(data: bytes)
        altered.set("omega", for: "setting")
        let replacement = try altered.encoded()
        XCTAssert(replacement.count == record.byteCount, "Fixture replacement is a different valid plist of identical size")
        try replacement.write(to: backupURL)
        await Self.expectRejected(store, record: record)
        try Data(bytes.dropLast()).write(to: backupURL)
        await Self.expectRejected(store, record: record)
        try bytes.write(to: backupURL)
        let metadata = try JSONSerialization.jsonObject(with: Data(contentsOf: backups.appendingPathComponent(record.id.uuidString + ".json"))) as! [String: Any]
        XCTAssert((metadata["sha256"] as? String)?.count == 64, "New backup metadata persists a SHA-256 digest")

        // Decode the actual old schema, rather than relying only on the new
        // initializer's default argument, to verify backward compatibility.
        var legacyJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as! [String: Any]
        legacyJSON.removeValue(forKey: "sha256")
        let legacy = try JSONDecoder().decode(BackupRecord.self, from: JSONSerialization.data(withJSONObject: legacyJSON))
        let legacyBackupData = try await store.backupData(legacy)
        XCTAssert(legacyBackupData == bytes, "Legacy backups of the recorded length remain readable")
        try Data(bytes.dropLast()).write(to: backupURL)
        await Self.expectRejected(store, record: legacy)
        try bytes.write(to: backupURL)
        var wrongDigestJSON = metadata
        wrongDigestJSON["sha256"] = String(repeating: "0", count: 64)
        let wrongDigest = try JSONDecoder().decode(BackupRecord.self, from: JSONSerialization.data(withJSONObject: wrongDigestJSON))
        await Self.expectRejected(store, record: wrongDigest)
        XCTAssert(try Data(contentsOf: device) == bytes, "Rejected backup reads never modify the device")
    }
}
