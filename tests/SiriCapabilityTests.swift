import Foundation
import XCTest
@testable import GestaltX

final class SiriCapabilityTests: XCTestCase {
    struct Failure: Error { let message: String }

    func fixture(_ value: Any?) throws -> GestaltDocument {
        var extra: [String: Any] = [
            GestaltKeys.regionCode: "LL",
            "A62OafQ85EJAiiqKn4agtg": NSNumber(value: 1),
        ]
        extra["K/R1GfGfCkXvEhaPS2Vrng"] = value
        let layout = MobileGestaltCacheLayout.originalProfile
        var cache = Data(count: layout.byteCount)
        cache[layout.validityOffset(for: layout.greenTeaIndex)] = 1
        cache[layout.validityOffset(for: layout.notGreenTeaIndex)] = 1
        let root: [String: Any] = [
            "CacheExtra": extra, "CacheData": cache, "CacheUUID": layout.uuid, "CacheVersion": "fixture",
        ]
        return try GestaltDocument(data: PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0))
    }

    func testSiriCapability() async throws {
        let siri = Capability.all.first { $0.id == "siriOnDevice" }!
        let key = siri.keys.first!
        XCTAssert(siri.availableChoices == [.keep, .disable, .removeAdded],
                   "Siri exposes current-value and recovery choices")
        for capability in Capability.all where capability.id != siri.id {
            XCTAssert(capability.availableChoices == PresetChoice.allCases,
                       "\(capability.id): all existing preset choices remain available")
        }
        let values: [(String, Any?)] = [
            ("absent", nil), ("false", NSNumber(value: false)), ("true", NSNumber(value: true)),
            ("zero", NSNumber(value: 0)), ("one", NSNumber(value: 1)), ("two", NSNumber(value: 2)),
            ("three", NSNumber(value: 3)), ("four", NSNumber(value: 4)), ("future value", NSNumber(value: 5)),
        ]
        for (label, value) in values {
            let original = try fixture(value)
            let data = try original.encoded()
            let snapshot = DocumentSnapshot(data: data, document: original, source: .local, name: label)
            var document = original
            siri.apply(.keep, to: &document, restoringFrom: snapshot)
            XCTAssert(document.matches(original), "\(label): Keep Current preserves the complete document")
            siri.apply(.enable, to: &document, restoringFrom: snapshot)
            XCTAssert(document.matches(original), "\(label): a forced enable preserves the system capability value")
            let roundtrip = try GestaltDocument(data: document.encoded())
            XCTAssert(roundtrip.matches(original), "\(label): encoding preserves the capability value and type")
            siri.apply(.removeAdded, to: &document, restoringFrom: snapshot)
            XCTAssert(document.extra[key] == nil, "\(label): explicit field removal remains available")
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        for (label, value) in values {
            let original = try fixture(value)
            let device = directory.appendingPathComponent(label + ".plist")
            let backups = directory.appendingPathComponent(label + "-backups")
            try original.encoded().write(to: device)
            let store = GestaltFileStore(deviceURL: device, backupDirectory: backups, deviceID: label,
                                         acquire: { 0 }, release: { _ in })
            let baseline = try await store.loadDevice()
            var previouslyModified = baseline.document
            // Reproduce a value written by v1.0.4/v1.0.5, including its original-value journal.
            previouslyModified.set(NSNumber(value: 1), for: key)
            _ = try await store.commit(previouslyModified, expected: baseline)

            let reloadedStore = GestaltFileStore(deviceURL: device, backupDirectory: backups, deviceID: label,
                                                 acquire: { 0 }, release: { _ in })
            let loaded = try await reloadedStore.loadDevice()
            var restored = loaded.document
            siri.apply(.disable, to: &restored, restoringFrom: loaded)
            XCTAssert(restored.matches(original), "\(label): Restore Original recovers the recorded value and type")
            let result = try await reloadedStore.commit(restored, expected: loaded)
            XCTAssert(result.document.matches(original), "\(label): the restored value survives the normal commit path")
            let readback = try GestaltDocument(data: Data(contentsOf: device))
            XCTAssert(readback.matches(original), "\(label): readback preserves region, AI flags and cache data")
        }
    }
}

/// Batch I: the R2 identity backup store. The backup anchors
/// every later identity restore, so it may only be created from
/// an identity proven by the read-only detection key, and an
/// existing backup file — readable or not — is never replaced.
final class R2IdentityBackupStoreTests: XCTestCase {
    private var directory: URL!
    private var fileURL: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("r2-identity-backup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("SiriAIIdentityBackup.json")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A document extra whose identity fields describe the real
    /// device; `detected` is the read-only detection key's value
    /// (nil omits the key, as a document without it would).
    private func originalExtra(detected: String? = "iPhone15,4",
                               productType: String = "iPhone15,4",
                               includeModelNumber: Bool = true) -> [String: Any] {
        var extra: [String: Any] = [
            GestaltKeys.productType: productType,
            GestaltKeys.hardwareModel: "D37AP",
            GestaltKeys.cpu: "t8101",
        ]
        if includeModelNumber { extra[GestaltKeys.modelNumber] = "A2485" }
        if let detected { extra[R2SiriAISpoof.detectedProductTypeKey] = detected }
        return extra
    }

    func testMissingFileIsMissingNotUnreadable() {
        XCTAssertEqual(R2IdentityBackupStore.status(at: fileURL), .missing)
        XCTAssertNil(R2IdentityBackupStore.load(at: fileURL))
    }

    func testSaveRequiresTheReadOnlyDetectionKey() {
        // The writable identity key alone proves nothing: without
        // the detection key the store must refuse, and must not
        // leave a file behind.
        XCTAssertThrowsError(try R2IdentityBackupStore.save(from: originalExtra(detected: nil), to: fileURL)) { error in
            XCTAssertEqual(error as? R2SiriAISpoof.Failure, .identityUnverifiable)
        }
        XCTAssertEqual(R2IdentityBackupStore.status(at: fileURL), .missing)
    }

    func testSaveRefusesWhenIdentityDisagreesWithDetection() {
        // Identity fields already rewritten (by any route) while
        // the detection key still names the real device: those
        // fields are not the original identity.
        let extra = originalExtra(detected: "iPhone15,4", productType: "iPhone16,1")
        XCTAssertThrowsError(try R2IdentityBackupStore.save(from: extra, to: fileURL)) { error in
            XCTAssertEqual(error as? R2SiriAISpoof.Failure, .identityUnverifiable)
        }
        XCTAssertEqual(R2IdentityBackupStore.status(at: fileURL), .missing)
    }

    func testSaveRecordsTheProvenIdentity() throws {
        try R2IdentityBackupStore.save(from: originalExtra(), to: fileURL)
        guard case .loaded(let record) = R2IdentityBackupStore.status(at: fileURL) else {
            return XCTFail("A saved backup must load back")
        }
        XCTAssertEqual(record.detectedProductType, "iPhone15,4")
        XCTAssertEqual(record.valuesJSON[GestaltKeys.productType], "iPhone15,4")
        XCTAssertEqual(record.valuesJSON[GestaltKeys.hardwareModel], "D37AP")
        XCTAssertEqual(record.valuesJSON[GestaltKeys.cpu], "t8101")
        XCTAssertEqual(record.valuesJSON[GestaltKeys.modelNumber], "A2485")
        XCTAssertTrue(record.absentKeys.isEmpty)
    }

    func testSaveNeverOverwritesAnExistingBackup() throws {
        try R2IdentityBackupStore.save(from: originalExtra(), to: fileURL)
        let before = try Data(contentsOf: fileURL)
        XCTAssertThrowsError(try R2IdentityBackupStore.save(from: originalExtra(), to: fileURL)) { error in
            XCTAssertEqual(error as? R2SiriAISpoof.Failure, .backupAlreadyExists)
        }
        XCTAssertEqual(try Data(contentsOf: fileURL), before, "The existing backup stays byte-for-byte intact")
    }

    func testCorruptedBackupIsUnreadableAndNeverReplaced() throws {
        let garbage = Data("not a backup".utf8)
        try garbage.write(to: fileURL)
        XCTAssertEqual(R2IdentityBackupStore.status(at: fileURL), .unreadable)
        XCTAssertNil(R2IdentityBackupStore.load(at: fileURL),
                     "A corrupted backup reads as no backup through load() — the status is what tells the truth")
        XCTAssertThrowsError(try R2IdentityBackupStore.save(from: originalExtra(), to: fileURL)) { error in
            XCTAssertEqual(error as? R2SiriAISpoof.Failure, .backupUnreadable)
        }
        XCTAssertEqual(try Data(contentsOf: fileURL), garbage,
                       "A corrupted backup is preserved, never silently replaced")
    }

    func testVerifiedDetectionHasNoWritableFallback() {
        XCTAssertEqual(R2SiriAISpoof.verifiedDetectedProductType(in: originalExtra()), "iPhone15,4")
        XCTAssertNil(R2SiriAISpoof.verifiedDetectedProductType(in: originalExtra(detected: nil)))
        XCTAssertNil(R2SiriAISpoof.verifiedDetectedProductType(in: originalExtra(detected: "")))
        XCTAssertNil(R2SiriAISpoof.verifiedDetectedProductType(in: nil))
        // The display-grade helper keeps its documented fallback.
        XCTAssertEqual(R2SiriAISpoof.detectedProductType(in: originalExtra(detected: nil)), "iPhone15,4")
    }

    func testBackupMatchesCurrentIdentity() throws {
        try R2IdentityBackupStore.save(from: originalExtra(includeModelNumber: false), to: fileURL)
        guard case .loaded(let record) = R2IdentityBackupStore.status(at: fileURL) else {
            return XCTFail("A saved backup must load back")
        }
        XCTAssertTrue(R2SiriAISpoof.backup(record, matchesCurrentIdentityIn: originalExtra(includeModelNumber: false)),
                      "The identity the backup was taken from still matches")
        var changed = originalExtra(includeModelNumber: false)
        changed[GestaltKeys.hardwareModel] = "D83AP"
        XCTAssertFalse(R2SiriAISpoof.backup(record, matchesCurrentIdentityIn: changed),
                       "A changed identity field makes the backup stale")
        var reappeared = originalExtra(includeModelNumber: false)
        reappeared[GestaltKeys.modelNumber] = "A2485"
        XCTAssertFalse(R2SiriAISpoof.backup(record, matchesCurrentIdentityIn: reappeared),
                       "A key recorded as absent that is present again makes the backup stale")
    }
}
