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

    // MARK: - F1: region code staged with the identity modes

    func testRegionStageOnlyForChinaRegionInIdentityModes() {
        // A China region code is the one value the eligibility
        // region input rejects: identity modes stage the unlock
        // region code and report the original for the backup.
        let full = R2SiriAISpoof.regionStage(currentValue: "CH", mode: .full)
        XCTAssertEqual(full?.original, "CH")
        XCTAssertEqual(full?.staged, "LL")
        XCTAssertEqual(full?.staged, R2SiriAISpoof.unlockRegionCode)
        let light = R2SiriAISpoof.regionStage(currentValue: "CH", mode: .identityLight)
        XCTAssertEqual(light?.original, "CH")
        XCTAssertEqual(light?.staged, "LL")
        // The staged value is the China Unlock's own US-preset
        // code, not a second hard-coded copy.
        XCTAssertEqual(R2SiriAISpoof.unlockRegionCode,
                       RegionPreset.all.first { $0.id == ChinaUnlock.regionCodeID }?.code)
    }

    func testRegionStageLeavesNonChinaAndCapabilityOnlyUntouched() {
        // Already on the unlock code, another region, or no
        // readable value: nothing is staged and nothing recorded.
        XCTAssertNil(R2SiriAISpoof.regionStage(currentValue: "LL", mode: .full))
        XCTAssertNil(R2SiriAISpoof.regionStage(currentValue: "ZA", mode: .full))
        XCTAssertNil(R2SiriAISpoof.regionStage(currentValue: nil, mode: .full))
        // The capability-only route never writes the region code;
        // its region story belongs to the China Unlock.
        XCTAssertNil(R2SiriAISpoof.regionStage(currentValue: "CH", mode: .capabilityOnly))
        XCTAssertTrue(R2SiriAISpoof.isChinaRegionCode("CH"))
        XCTAssertFalse(R2SiriAISpoof.isChinaRegionCode("LL"))
        XCTAssertFalse(R2SiriAISpoof.isChinaRegionCode(nil))
    }

    func testSaveRecordsRegionCodeOriginal() throws {
        try R2IdentityBackupStore.save(from: originalExtra(), regionCodeOriginal: "CH", to: fileURL)
        guard case .loaded(let record) = R2IdentityBackupStore.status(at: fileURL) else {
            return XCTFail("A saved backup must load back")
        }
        XCTAssertEqual(record.regionCodeOriginal, "CH",
                       "The region original staged away is readable from the backup")
    }

    func testSaveWithoutRegionStageRecordsNoRegionOriginal() throws {
        try R2IdentityBackupStore.save(from: originalExtra(), to: fileURL)
        guard case .loaded(let record) = R2IdentityBackupStore.status(at: fileURL) else {
            return XCTFail("A saved backup must load back")
        }
        XCTAssertNil(record.regionCodeOriginal)
    }

    func testBackupWrittenBeforeTheRegionRecordStillLoads() throws {
        // A backup file from an older build has no
        // regionCodeOriginal key at all; it must still decode,
        // with the slot reading as empty.
        try R2IdentityBackupStore.save(from: originalExtra(), to: fileURL)
        let data = try Data(contentsOf: fileURL)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "regionCodeOriginal")
        try JSONSerialization.data(withJSONObject: json).write(to: fileURL)
        guard case .loaded(let record) = R2IdentityBackupStore.status(at: fileURL) else {
            return XCTFail("A pre-region-record backup must still load")
        }
        XCTAssertNil(record.regionCodeOriginal)
        XCTAssertEqual(record.detectedProductType, "iPhone15,4")
    }

    func testAttachRegionCodeOriginalFillsOnlyTheEmptySlot() throws {
        try R2IdentityBackupStore.save(from: originalExtra(), to: fileURL)
        guard case .loaded(let before) = R2IdentityBackupStore.status(at: fileURL) else {
            return XCTFail("A saved backup must load back")
        }
        try R2IdentityBackupStore.attachRegionCodeOriginal("CH", to: fileURL)
        guard case .loaded(let filled) = R2IdentityBackupStore.status(at: fileURL) else {
            return XCTFail("A saved backup must load back")
        }
        XCTAssertEqual(filled.regionCodeOriginal, "CH")
        XCTAssertEqual(filled.valuesJSON, before.valuesJSON,
                       "Attaching touches nothing but the region slot")
        XCTAssertEqual(filled.absentKeys, before.absentKeys)
        XCTAssertEqual(filled.detectedProductType, "iPhone15,4")
        // A second attach never replaces the recorded original.
        try R2IdentityBackupStore.attachRegionCodeOriginal("XX", to: fileURL)
        guard case .loaded(let after) = R2IdentityBackupStore.status(at: fileURL) else {
            return XCTFail("A saved backup must load back")
        }
        XCTAssertEqual(after.regionCodeOriginal, "CH")
    }

    func testAttachRegionCodeOriginalRefusesMissingAndUnreadable() throws {
        XCTAssertThrowsError(try R2IdentityBackupStore.attachRegionCodeOriginal("CH", to: fileURL)) { error in
            XCTAssertEqual(error as? R2SiriAISpoof.Failure, .missingOriginalIdentityBackup)
        }
        let garbage = Data("not a backup".utf8)
        try garbage.write(to: fileURL)
        XCTAssertThrowsError(try R2IdentityBackupStore.attachRegionCodeOriginal("CH", to: fileURL)) { error in
            XCTAssertEqual(error as? R2SiriAISpoof.Failure, .backupUnreadable)
        }
        XCTAssertEqual(try Data(contentsOf: fileURL), garbage,
                       "A corrupted backup is preserved, never silently replaced")
    }

    func testRegionCodeIsNotPartOfTheStageTwoRestoreSet() {
        // Stage two restores exactly the identity keys; the
        // region code belongs to the kept set (group flag, Siri
        // mode), so it must never appear in the restore list —
        // and its original lives only in the backup record.
        XCTAssertEqual(Set(R2SiriAISpoof.identityKeys),
                       Set([R2SiriAISpoof.productTypeKey, R2SiriAISpoof.hardwareModelKey,
                            R2SiriAISpoof.cpuModelKey]))
        XCTAssertFalse(R2SiriAISpoof.identityKeys.contains(R2SiriAISpoof.regionCodeKey))
        XCTAssertFalse(R2SiriAISpoof.recordedIdentityKeys.contains(R2SiriAISpoof.regionCodeKey))
        XCTAssertEqual(R2SiriAISpoof.regionCodeKey, GestaltKeys.regionCode)
    }
}

final class R2EligibilityCheckTests: XCTestCase {
    private func item(_ id: String, in items: [R2EligibilityCheckItem]) -> R2EligibilityCheckItem {
        items.first { $0.id == id }!
    }

    func testRegionCodeVerdicts() {
        let china = R2EligibilityCheck.evaluate(regionCode: "CH", deviceLanguage: "en-US", groupFlag: nil)
        XCTAssertEqual(item("regionCode", in: china).verdict, .fail,
                       "A China region code can never pass the eligibility region input")
        XCTAssertEqual(item("regionCode", in: china).valueText, "CH")
        let unlocked = R2EligibilityCheck.evaluate(regionCode: "LL", deviceLanguage: "en-US", groupFlag: nil)
        XCTAssertEqual(item("regionCode", in: unlocked).verdict, .pass)
        XCTAssertEqual(item("regionCode", in: unlocked).valueText, "LL")
        let other = R2EligibilityCheck.evaluate(regionCode: "ZA", deviceLanguage: "en-US", groupFlag: nil)
        XCTAssertEqual(item("regionCode", in: other).verdict, .pass,
                       "Any non-China region passes this input")
    }

    func testDeviceLanguageVerdicts() {
        let us = R2EligibilityCheck.evaluate(regionCode: "LL", deviceLanguage: "en-US", groupFlag: nil)
        XCTAssertEqual(item("deviceLanguage", in: us).verdict, .pass)
        let chinese = R2EligibilityCheck.evaluate(regionCode: "LL", deviceLanguage: "zh-Hans", groupFlag: nil)
        XCTAssertEqual(item("deviceLanguage", in: chinese).verdict, .fail,
                       "A Chinese device language cannot pass the eligibility language input")
        let india = R2EligibilityCheck.evaluate(regionCode: "LL", deviceLanguage: "en-IN", groupFlag: nil)
        XCTAssertEqual(item("deviceLanguage", in: india).verdict, .fail,
                       "en-IN is explicitly rejected by the gate even though it is English")
        let british = R2EligibilityCheck.evaluate(regionCode: "LL", deviceLanguage: "en-GB", groupFlag: nil)
        XCTAssertEqual(item("deviceLanguage", in: british).verdict, .fail,
                       "The gate requires equivalence with en-US, not just English")
    }

    func testGroupFlagShowsValueAndTypeWithoutAVerdict() {
        let boolean = R2EligibilityCheck.evaluate(
            regionCode: "LL", deviceLanguage: "en-US", groupFlag: NSNumber(value: true))
        let flagItem = item("groupFlag", in: boolean)
        XCTAssertEqual(flagItem.verdict, .note,
                       "The flag's type effect is unproven: shown, never judged")
        XCTAssertEqual(flagItem.valueText, "true (Boolean)")

        let integer = R2EligibilityCheck.evaluate(
            regionCode: "LL", deviceLanguage: "en-US", groupFlag: NSNumber(value: 1))
        XCTAssertEqual(item("groupFlag", in: integer).verdict, .note)
        XCTAssertEqual(item("groupFlag", in: integer).valueText, "1 (Integer)")

        let absent = R2EligibilityCheck.evaluate(regionCode: "LL", deviceLanguage: "en-US", groupFlag: nil)
        XCTAssertEqual(item("groupFlag", in: absent).verdict, .note)
        XCTAssertEqual(item("groupFlag", in: absent).valueText, "—")
    }

    func testSiriLanguageIsAlwaysAManualCheckItem() {
        // No reliable in-app read exists: the row must never
        // dress itself up as a measured value or a verdict.
        let items = R2EligibilityCheck.evaluate(regionCode: "CH", deviceLanguage: "zh-Hans", groupFlag: nil)
        let siri = item("siriLanguage", in: items)
        XCTAssertEqual(siri.verdict, .note)
        XCTAssertEqual(siri.valueText, "—")
        XCTAssertTrue(siri.noteEN.contains("English (US)"))
    }

    func testUnreadableInputsClaimNoVerdict() {
        let items = R2EligibilityCheck.evaluate(regionCode: nil, deviceLanguage: nil, groupFlag: nil)
        XCTAssertEqual(items.map(\.id), ["regionCode", "deviceLanguage", "groupFlag", "siriLanguage"],
                       "The self-check always shows the same four rows in order")
        XCTAssertEqual(item("regionCode", in: items).verdict, .note)
        XCTAssertEqual(item("deviceLanguage", in: items).verdict, .note)
    }
}
