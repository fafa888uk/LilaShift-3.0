import Foundation
import XCTest
@testable import GestaltX

/// Offline tests for 「老机型 AI 实验开启」 (the legacy-device AI
/// identity experiment) and the iMessage fix batch (2026-12-26):
///
/// - the default write set is exactly region `LL` + the seven AI
///   keys + the target's three identity fields — the regulatory
///   model number, the sales suffix, `siriOnDevice`, the eSIM
///   flags and the CacheData slots are never in it;
/// - the identity transaction is narrow: a device commit carrying
///   it lands exactly the declared fields at exactly the declared
///   values, and rejects an undeclared identity change, a declared
///   field landing on a different value, a serial change, and any
///   transaction that tries to declare a non-identity key — while
///   the same write set without the transaction is rejected like
///   any other identity edit;
/// - the flow record captures typed pre-flow values (Boolean and
///   integer stay distinct), the rollback plan covers only the
///   flow's own fields, and the joint check against the standard
///   backup accepts the pre-flow document and rejects the spoofed
///   one;
/// - the Full US model number is its own switch, default off;
/// - the grouped restores decide the suffix/model restore by
///   snapshot diff, not by the region mode selected at restore
///   time (the restore trap).
///
/// No device or signing is needed: the store runs against a
/// temporary directory, and the manager tests use local snapshots.
final class LegacyAIExperimentTests: XCTestCase {
    static let oldProduct = "iPhone15,4"
    static let oldBoard = "D37AP"
    static let oldCPU = "t8120"
    static let oldModel = "A2846"

    /// An older-device document on the shared fixture cache:
    /// iPhone 15 identity, region CH with CH/A suffixes, one AI key
    /// pre-existing as an INTEGER 1 (the type the flow must record
    /// faithfully and overwrite with a Boolean), a device-specific
    /// `siriOnDevice` value, and the serial/UDID/chip identity keys
    /// the guards protect.
    static func oldDeviceDocument() throws -> GestaltDocument {
        let layout = MobileGestaltCacheLayout.originalProfile
        var cache = Data(count: layout.byteCount)
        cache[layout.greenTeaOffset] = 1
        cache[layout.notGreenTeaOffset] = 0
        cache[layout.validityOffset(for: layout.greenTeaIndex)] = 1
        cache[layout.validityOffset(for: layout.notGreenTeaIndex)] = 1
        let extra: [String: Any] = [
            GestaltKeys.productType: oldProduct,
            GestaltKeys.hardwareModel: oldBoard,
            GestaltKeys.cpu: oldCPU,
            GestaltKeys.modelNumber: oldModel,
            GestaltKeys.regionCode: "CH",
            GestaltKeys.regionInfo: "CH/A",
            GestaltKeys.legacyRegionInfo: "CH/A",
            "SerialNumber": "SERIAL-OLD-FIXTURE",
            "UniqueDeviceID": "fixture-udid-old",
            "UniqueChipID": NSNumber(value: 6789),
            "rb2tKZxlj0Gm2tBmUQSLqQ": NSNumber(value: 1),
            "K/R1GfGfCkXvEhaPS2Vrng": NSNumber(value: 2),
        ]
        return try GestaltDocument(data: PropertyListSerialization.data(fromPropertyList: [
            "CacheVersion": "24C5037i", "CacheUUID": layout.uuid,
            "CacheData": cache, "CacheExtra": extra,
        ], format: .binary, options: 0))
    }

    static func storeWithDocument(_ initial: GestaltDocument) throws -> (GestaltFileStore, URL, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let deviceURL = directory.appendingPathComponent("com.apple.MobileGestalt.plist")
        try initial.encoded().write(to: deviceURL)
        let store = GestaltFileStore(deviceURL: deviceURL,
                                     backupDirectory: directory.appendingPathComponent("backups"),
                                     deviceID: "legacy-ai-fixture", acquire: { 1 }, release: { _ in })
        return (store, directory, deviceURL)
    }

    static func liveSnapshot(_ document: GestaltDocument, at deviceURL: URL) throws -> DocumentSnapshot {
        let data = try document.encoded()
        try data.write(to: deviceURL)
        return DocumentSnapshot(data: data, document: document, source: .device, name: "device")
    }

    // MARK: - Target & transaction shape

    func testTargetIsIPhone15ProOnly() {
        XCTAssert(LegacyAIExperimentTarget.productType == "iPhone16,1")
        XCTAssert(LegacyAIExperimentTarget.hardwareModel == "D83AP")
        XCTAssert(LegacyAIExperimentTarget.cpu == "t8130")
        XCTAssert(LegacyAIExperimentTarget.transaction.kind == .legacyAIIdentityExperiment)
        XCTAssert(LegacyAIExperimentTarget.transaction.declaredKeys
                    == [GestaltKeys.productType, GestaltKeys.hardwareModel, GestaltKeys.cpu],
                  "The transaction declares exactly the three identity fields")
        XCTAssert(!LegacyAIExperimentTarget.transaction.declaredKeys.contains(GestaltKeys.modelNumber),
                  "The regulatory model number is never declared — the default write set does not write it")
        XCTAssert(LegacyAIExperimentTarget.transaction.declaresOnlyHardwareIdentity)
    }

    func testTransactionDeclaringNonIdentityKeyIsInvalid() {
        let borrowed = IdentityWriteTransaction(kind: .legacyAIIdentityExperiment,
                                                declaredValues: [GestaltKeys.regionCode: "LL"])
        XCTAssert(!borrowed.declaresOnlyHardwareIdentity,
                  "A transaction may never declare an ordinary key")
        let serial = IdentityWriteTransaction(kind: .legacyAIIdentityExperiment,
                                              declaredValues: ["SerialNumber": "X"])
        XCTAssert(!serial.declaresOnlyHardwareIdentity,
                  "A transaction may never declare an untouchable device-identity key")
        let empty = IdentityWriteTransaction(kind: .legacyAIIdentityExperiment, declaredValues: [:])
        XCTAssert(!empty.declaresOnlyHardwareIdentity, "An empty transaction authorizes nothing")
    }

    // MARK: - Default write set

    func testDefaultWriteSetContents() throws {
        let original = try Self.oldDeviceDocument()
        var staged = original
        LegacyAIExperiment.stageWriteSet(on: &staged)

        XCTAssert(staged.extra[GestaltKeys.regionCode] as? String == "LL", "Region code is LL")
        // Six Boolean-true keys, with real Boolean type.
        for key in ["A62OafQ85EJAiiqKn4agtg", "rb2tKZxlj0Gm2tBmUQSLqQ", "M1n2sAqf33NAOgZRGxQYBA",
                    "XNCjqOupLM/S8fNyxRNQTA", "YgYIIViDt1kgzyIsIV61vA", "TusANsf9Lfe3P/9fIXXSrQ"] {
            let value = staged.extra[key]
            XCTAssert(value != nil && PlistValueKind.detect(value!) == .boolean
                        && (value as? NSNumber)?.boolValue == true,
                      "\(key) is Boolean true, not integer 1")
        }
        // SiriMode is the one integer.
        let siriMode = staged.extra[GestaltKeys.siriMode]
        XCTAssert(siriMode != nil && PlistValueKind.detect(siriMode!) == .integer
                    && (siriMode as? NSNumber)?.intValue == 2, "SiriMode is integer 2")
        // Identity at target.
        XCTAssert(staged.extra[GestaltKeys.productType] as? String == "iPhone16,1")
        XCTAssert(staged.extra[GestaltKeys.hardwareModel] as? String == "D83AP")
        XCTAssert(staged.extra[GestaltKeys.cpu] as? String == "t8130")
        // Never written by the default set.
        XCTAssert(staged.extra[GestaltKeys.modelNumber] as? String == Self.oldModel,
                  "The regulatory model number is untouched")
        XCTAssert(staged.extra[GestaltKeys.regionInfo] as? String == "CH/A", "The sales suffix is untouched")
        XCTAssert(staged.extra[GestaltKeys.legacyRegionInfo] as? String == "CH/A", "The legacy sales suffix is untouched")
        XCTAssert((staged.extra["K/R1GfGfCkXvEhaPS2Vrng"] as? NSNumber)?.intValue == 2,
                  "siriOnDevice keeps its device-specific value")
        XCTAssert(staged.cacheData == original.cacheData,
                  "No CacheData byte changes: no eSIM flags, no AdvAI slots")
        // The changed-key set is exactly the declared write set.
        XCTAssert(SecurityEngine.changedKeys(from: original.extra, to: staged.extra)
                    == LegacyAIExperimentRecord.writeSetKeys,
                  "The staged diff is exactly the write set — nothing rides along")
        XCTAssert(!LegacyAIExperimentRecord.writeSetKeys.contains(GestaltKeys.modelNumber))
        XCTAssert(LegacyAIExperiment.readsAsApplied(in: staged))
        XCTAssert(!LegacyAIExperiment.readsAsApplied(in: original))
    }

    // MARK: - Commit gate

    func testTransactionCommitLandsDeclaredFieldsOnly() async throws {
        let original = try Self.oldDeviceDocument()
        let (store, directory, deviceURL) = try Self.storeWithDocument(original)
        defer { try? FileManager.default.removeItem(at: directory) }
        let expected = try Self.liveSnapshot(original, at: deviceURL)
        var staged = original
        LegacyAIExperiment.stageWriteSet(on: &staged)
        let result = try await store.commit(staged, expected: expected,
                                            identityTransaction: LegacyAIExperimentTarget.transaction)
        XCTAssert(result.document.extra[GestaltKeys.productType] as? String == "iPhone16,1")
        XCTAssert(result.document.extra[GestaltKeys.hardwareModel] as? String == "D83AP")
        XCTAssert(result.document.extra[GestaltKeys.cpu] as? String == "t8130")
        XCTAssert(result.document.extra[GestaltKeys.modelNumber] as? String == Self.oldModel,
                  "The model number was not written even under the transaction")
        XCTAssert(result.document.extra[GestaltKeys.regionCode] as? String == "LL")
        let onDisk = try GestaltDocument(data: Data(contentsOf: deviceURL))
        XCTAssert(onDisk.matches(result.document), "The readback on disk matches the committed document")
    }

    func testSameWriteSetWithoutTransactionIsRejected() async throws {
        let original = try Self.oldDeviceDocument()
        let (store, directory, deviceURL) = try Self.storeWithDocument(original)
        defer { try? FileManager.default.removeItem(at: directory) }
        let expected = try Self.liveSnapshot(original, at: deviceURL)
        var staged = original
        LegacyAIExperiment.stageWriteSet(on: &staged)
        await XCTAssertThrowsGestaltFailure {
            try await store.commit(staged, expected: expected)
        }
        XCTAssert(try Data(contentsOf: deviceURL) == expected.data, "A rejected commit writes nothing")
    }

    func testTransactionRejectsUndeclaredModelChange() async throws {
        let original = try Self.oldDeviceDocument()
        let (store, directory, deviceURL) = try Self.storeWithDocument(original)
        defer { try? FileManager.default.removeItem(at: directory) }
        let expected = try Self.liveSnapshot(original, at: deviceURL)
        var staged = original
        LegacyAIExperiment.stageWriteSet(on: &staged)
        staged.set("A2848", for: GestaltKeys.modelNumber)
        await XCTAssertThrowsGestaltFailure {
            try await store.commit(staged, expected: expected,
                                   identityTransaction: LegacyAIExperimentTarget.transaction)
        }
        XCTAssert(try Data(contentsOf: deviceURL) == expected.data)
    }

    func testTransactionRejectsWrongDeclaredValue() async throws {
        let original = try Self.oldDeviceDocument()
        let (store, directory, deviceURL) = try Self.storeWithDocument(original)
        defer { try? FileManager.default.removeItem(at: directory) }
        let expected = try Self.liveSnapshot(original, at: deviceURL)
        var staged = original
        LegacyAIExperiment.stageWriteSet(on: &staged)
        staged.set("iPhone16,2", for: GestaltKeys.productType)
        await XCTAssertThrowsGestaltFailure {
            try await store.commit(staged, expected: expected,
                                   identityTransaction: LegacyAIExperimentTarget.transaction)
        }
        XCTAssert(try Data(contentsOf: deviceURL) == expected.data)
    }

    func testTransactionRejectsSerialChange() async throws {
        let original = try Self.oldDeviceDocument()
        let (store, directory, deviceURL) = try Self.storeWithDocument(original)
        defer { try? FileManager.default.removeItem(at: directory) }
        let expected = try Self.liveSnapshot(original, at: deviceURL)
        var staged = original
        LegacyAIExperiment.stageWriteSet(on: &staged)
        staged.set("OTHER-SERIAL", for: "SerialNumber")
        await XCTAssertThrowsGestaltFailure {
            try await store.commit(staged, expected: expected,
                                   identityTransaction: LegacyAIExperimentTarget.transaction)
        }
        XCTAssert(try Data(contentsOf: deviceURL) == expected.data)
    }

    func testAuthorizeWriteTransactionScope() throws {
        let original = try Self.oldDeviceDocument()
        var staged = original
        LegacyAIExperiment.stageWriteSet(on: &staged)
        XCTAssertNoThrow(try SecurityEngine.authorizeWrite(from: original, to: staged,
                                                           identityTransaction: LegacyAIExperimentTarget.transaction))
        XCTAssertThrowsError(try SecurityEngine.authorizeWrite(from: original, to: staged),
                             "Without the transaction the identity fields are not allowlisted")
        let borrowed = IdentityWriteTransaction(kind: .legacyAIIdentityExperiment,
                                                declaredValues: [GestaltKeys.regionCode: "LL"])
        XCTAssertThrowsError(try SecurityEngine.authorizeWrite(from: original, to: staged,
                                                               identityTransaction: borrowed),
                             "A transaction declaring an ordinary key is refused by the gate")
    }

    // MARK: - Record, rollback plan, joint check

    func testTypedValueKeepsBooleanAndIntegerDistinct() {
        XCTAssert(LegacyAITypedValue.capture(NSNumber(value: true)) == .boolean(true))
        XCTAssert(LegacyAITypedValue.capture(NSNumber(value: 1)) == .integer(1))
        XCTAssert(LegacyAITypedValue.capture(NSNumber(value: true)) != LegacyAITypedValue.capture(NSNumber(value: 1)))
        XCTAssert(LegacyAITypedValue.boolean(true).matches(NSNumber(value: true)))
        XCTAssert(!LegacyAITypedValue.boolean(true).matches(NSNumber(value: 1)),
                  "A stored Boolean never matches a stored integer")
        XCTAssert(LegacyAITypedValue.capture(["a": 1]) == nil, "Non-scalars are never captured")
        XCTAssert(LegacyAITypedValue.capture(nil) == nil)
    }

    func testCaptureAndRollbackPlan() throws {
        let original = try Self.oldDeviceDocument()
        let record = try XCTUnwrap(LegacyAIExperimentRecord.capture(
            from: original, physicalProductType: Self.oldProduct, physicalBoard: Self.oldBoard,
            preWriteBackupID: "backup-id"))
        XCTAssert(record.identityBefore.count == 4, "The record covers all four identity fields")
        XCTAssert(record.identityBefore[GestaltKeys.productType] == .string(Self.oldProduct))
        XCTAssert(record.identityBefore[GestaltKeys.modelNumber] == .string(Self.oldModel))
        XCTAssert(record.regionCodeBefore == .string("CH"))
        XCTAssert(record.aiKeysBefore.count == 7, "The record covers the seven AI keys")
        XCTAssert(record.aiKeysBefore["rb2tKZxlj0Gm2tBmUQSLqQ"] == .integer(1),
                  "The pre-existing integer 1 is recorded as an integer, faithfully")
        XCTAssert(record.aiKeysBefore.keys.contains("A62OafQ85EJAiiqKn4agtg"))
        XCTAssertEqual(record.aiKeysBefore["A62OafQ85EJAiiqKn4agtg"], .some(nil),
                       "An absent AI key is recorded as an explicit absent entry (a present key with a nil value, so rollback cannot skip it)")

        // The rollback plan covers region + the seven AI keys only.
        let plan = record.nonIdentityRollbackValues
        XCTAssert(Set(plan.keys) == Set([GestaltKeys.regionCode]
                                        + ChinaUnlock.aiCapabilities.flatMap(\.keys)),
                  "The non-identity rollback covers exactly region + seven AI keys")
        for key in GestaltKeys.hardwareIdentity {
            XCTAssert(!plan.keys.contains(key), "Identity fields are not in the staged rollback plan")
        }
        XCTAssert(!plan.keys.contains(GestaltKeys.regionInfo), "The sales suffix is outside the flow's scope")
        XCTAssert(!plan.keys.contains("K/R1GfGfCkXvEhaPS2Vrng"), "siriOnDevice is outside the flow's scope")

        // Applying the plan to the spoofed document restores the
        // non-identity fields and leaves the identity spoof alone
        // (identity goes back through the hardware-restore engine).
        var spoofed = original
        LegacyAIExperiment.stageWriteSet(on: &spoofed)
        var rolledBack = spoofed
        for (key, before) in plan { rolledBack.set(before?.plistValue, for: key) }
        XCTAssert(rolledBack.extra[GestaltKeys.regionCode] as? String == "CH")
        XCTAssert(rolledBack.extra["A62OafQ85EJAiiqKn4agtg"] == nil, "An added AI key is removed again")
        let audio = rolledBack.extra["rb2tKZxlj0Gm2tBmUQSLqQ"]
        XCTAssert(audio != nil && PlistValueKind.detect(audio!) == .integer
                    && (audio as? NSNumber)?.intValue == 1,
                  "The pre-existing AI key returns with its original integer type")
        XCTAssert(rolledBack.extra[GestaltKeys.productType] as? String == "iPhone16,1",
                  "The staged rollback does not touch the identity fields")

        // Joint check: the pre-flow document verifies; the spoofed
        // one does not.
        XCTAssert(record.matchesPreFlowBackup(original))
        XCTAssert(!record.matchesPreFlowBackup(spoofed))
    }

    func testRecordStoreRoundTrip() throws {
        let original = try Self.oldDeviceDocument()
        let record = try XCTUnwrap(LegacyAIExperimentRecord.capture(
            from: original, physicalProductType: Self.oldProduct, physicalBoard: Self.oldBoard,
            preWriteBackupID: "backup-id"))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("record.json")
        try LegacyAIExperimentStore.save(record, to: url)
        XCTAssert(LegacyAIExperimentStore.load(from: url) == record)
    }

    // MARK: - Full US model switch

    @MainActor
    func testFullUSModelNumberIsOptIn() throws {
        // iPhone Air fixture: its verified US model (A3260) exists
        // in the model preset table, so staging can write it when —
        // and only when — the switch is on.
        let layout = MobileGestaltCacheLayout.originalProfile
        var cache = Data(count: layout.byteCount)
        cache[layout.greenTeaOffset] = 1
        cache[layout.notGreenTeaOffset] = 0
        cache[layout.validityOffset(for: layout.greenTeaIndex)] = 1
        cache[layout.validityOffset(for: layout.notGreenTeaIndex)] = 1
        let extra: [String: Any] = [
            GestaltKeys.productType: "iPhone18,4",
            GestaltKeys.regionCode: "CH",
            GestaltKeys.regionInfo: "CH/A",
            GestaltKeys.legacyRegionInfo: "CH/A",
            GestaltKeys.modelNumber: "A3518",
        ]
        let document = try GestaltDocument(data: PropertyListSerialization.data(fromPropertyList: [
            "CacheVersion": "24C5037i", "CacheUUID": layout.uuid,
            "CacheData": cache, "CacheExtra": extra,
        ], format: .binary, options: 0))
        let snapshot = DocumentSnapshot(data: try document.encoded(), document: document,
                                        source: .local, name: "air fixture")
        let manager = GestaltManager()
        manager.loadSnapshotForTests(snapshot)
        manager.setChinaUnlockRegionMode(.fullUS)
        XCTAssert(manager.chinaUnlockUSModelPreset?.id == "A3260", "Fixture device has a verified US model")

        manager.setChinaUnlockIncludesUSModel(false)
        XCTAssert(manager.stageChinaUnlock())
        XCTAssert(manager.modelID == "keep", "Switch off (the default): Full US stages no model number")
        XCTAssert(manager.preview?.extra[GestaltKeys.modelNumber] as? String == "A3518",
                  "Switch off: the preview keeps the device's own model number")

        manager.clearStaged()
        manager.setChinaUnlockIncludesUSModel(true)
        XCTAssert(manager.stageChinaUnlock())
        XCTAssert(manager.modelID == "A3260", "Switch on: Full US stages the verified US model")
        XCTAssert(manager.preview?.extra[GestaltKeys.modelNumber] as? String == "A3260")

        // Leave the persisted settings at their defaults for other tests.
        manager.setChinaUnlockIncludesUSModel(false)
        manager.setChinaUnlockRegionMode(.regionCodeOnly)
    }

    // MARK: - Restore trap

    /// The applied-under-Full-US state: suffixes LL/A and the US
    /// model in the document, with the pre-unlock values recorded
    /// as originals.
    static func appliedFullUSSnapshot() throws -> DocumentSnapshot {
        let layout = MobileGestaltCacheLayout.originalProfile
        var cache = Data(count: layout.byteCount)
        cache[layout.greenTeaOffset] = 0
        cache[layout.notGreenTeaOffset] = 1
        cache[layout.validityOffset(for: layout.greenTeaIndex)] = 1
        cache[layout.validityOffset(for: layout.notGreenTeaIndex)] = 1
        let extra: [String: Any] = [
            GestaltKeys.productType: "iPhone18,4",
            GestaltKeys.regionCode: "LL",
            GestaltKeys.regionInfo: "LL/A",
            GestaltKeys.legacyRegionInfo: "LL/A",
            GestaltKeys.modelNumber: "A3260",
        ]
        let document = try GestaltDocument(data: PropertyListSerialization.data(fromPropertyList: [
            "CacheVersion": "24C5037i", "CacheUUID": layout.uuid,
            "CacheData": cache, "CacheExtra": extra,
        ], format: .binary, options: 0))
        var snapshot = DocumentSnapshot(data: try document.encoded(), document: document,
                                        source: .local, name: "applied full-US fixture")
        snapshot.originals = [
            GestaltKeys.regionCode: OriginalField(value: "CH"),
            GestaltKeys.regionInfo: OriginalField(value: "CH/A"),
            GestaltKeys.legacyRegionInfo: OriginalField(value: "CH/A"),
            GestaltKeys.modelNumber: OriginalField(value: "A3518"),
        ]
        return snapshot
    }

    @MainActor
    func testGroupedRestoresUseSnapshotDiffNotCurrentMode() throws {
        // The trap: the unlock was applied under Full US, the user
        // has since switched the mode back to region-code-only, and
        // now restores. The suffixes and the model number must
        // still be restored — the decision follows the snapshot
        // diff, not the mode selected now.
        for restore in ["esimRegion", "unlock"] {
            let manager = GestaltManager()
            manager.loadSnapshotForTests(try Self.appliedFullUSSnapshot())
            manager.setChinaUnlockRegionMode(.regionCodeOnly)
            let staged = restore == "esimRegion" ? manager.restoreChinaESIMRegion()
                                                 : manager.restoreChinaUnlock()
            XCTAssert(staged, "\(restore): restore stages")
            let preview = try XCTUnwrap(manager.preview)
            XCTAssert(preview.extra[GestaltKeys.regionInfo] as? String == "CH/A",
                      "\(restore): the sales suffix is restored despite region-code-only being selected now")
            XCTAssert(preview.extra[GestaltKeys.legacyRegionInfo] as? String == "CH/A",
                      "\(restore): the legacy sales suffix is restored")
            XCTAssert(preview.extra[GestaltKeys.modelNumber] as? String == "A3518",
                      "\(restore): the model number is restored despite region-code-only being selected now")
            XCTAssert(manager.modelID == "keep", "\(restore): any staged model selection is withdrawn")
        }
    }
}

/// Store-layer tests for the typed record read and the guarded
/// save (LS-AUDIT-0011/0012, Batch 3A). Before the fix, `load`
/// folded every failure — bad JSON, a missing or unknown phase,
/// a zero-byte or truncated file, a wrongly typed field, an
/// out-of-range number, a non-finite number, and EVERY format
/// version — into the same nil as "no record exists", and `save`
/// overwrote whatever was on disk, including a corrupted record
/// (AI-042). Each test below pins one of those cases to its
/// distinct typed outcome.
final class LegacyAIExperimentStoreReadTests: XCTestCase {
    private var directory: URL!
    private var fileURL: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("legacy-ai-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("LegacyAIExperiment.json")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A structurally valid record built directly (the store
    /// layer does not care how the record was produced).
    private func sampleRecord(phase: LegacyAIExperimentRecord.Phase = .prepared,
                              createdAt: Date = Date(timeIntervalSinceReferenceDate: 700_000_000),
                              preWriteBackupID: String = "backup-id") -> LegacyAIExperimentRecord {
        LegacyAIExperimentRecord(
            phase: phase, createdAt: createdAt, updatedAt: createdAt,
            physicalProductType: "iPhone15,4", physicalBoard: "D37AP",
            targetProductType: "iPhone16,1", targetHardwareModel: "D83AP", targetCPU: "t8130",
            identityBefore: [GestaltKeys.productType: .string("iPhone15,4")],
            regionCodeBefore: .string("CH"),
            aiKeysBefore: [:],
            preWriteBackupID: preWriteBackupID)
    }

    /// A hand-written record JSON text, so version / phase /
    /// timestamp tokens can be given shapes the encoder would
    /// never emit (1.0 as a version, 1e999 as a timestamp, …).
    /// `phaseToken` is the raw JSON token for the phase field;
    /// nil omits the field entirely.
    private func recordJSON(version: String = "1",
                            phaseToken: String? = "\"prepared\"",
                            createdAt: String = "700000000",
                            updatedAt: String = "700000000",
                            includeCreatedAt: Bool = true,
                            extraField: String? = nil) -> String {
        var fields = [
            "\"version\":\(version)",
            "\"createdAt\":\(createdAt)",
            "\"updatedAt\":\(updatedAt)",
            "\"physicalProductType\":\"iPhone15,4\"",
            "\"physicalBoard\":\"D37AP\"",
            "\"targetProductType\":\"iPhone16,1\"",
            "\"targetHardwareModel\":\"D83AP\"",
            "\"targetCPU\":\"t8130\"",
            "\"identityBefore\":{}",
            "\"aiKeysBefore\":{}",
            "\"preWriteBackupID\":\"backup-id\"",
        ]
        if let phaseToken { fields.insert("\"phase\":\(phaseToken)", at: 1) }
        if !includeCreatedAt { fields.removeAll { $0.hasPrefix("\"createdAt\"") } }
        if let extraField { fields.append(extraField) }
        return "{" + fields.joined(separator: ",") + "}"
    }

    private func write(_ text: String) throws {
        try Data(text.utf8).write(to: fileURL)
    }

    private func assertExplicitFailure(_ result: LegacyAIExperimentReadResult,
                                       file: StaticString = #filePath, line: UInt = #line) {
        switch result {
        case .missing, .valid:
            XCTFail("Expected an explicit failure state, got \(result)", file: file, line: line)
        case .corrupted, .unreadable, .unsupportedVersion, .unsupportedPhase, .invalidStructure:
            XCTAssert(result.requiresReview, "A non-valid record state must require review",
                      file: file, line: line)
        }
    }

    // MARK: - Missing vs valid

    func testReadOfMissingFileIsMissing() {
        let result = LegacyAIExperimentStore.read(from: fileURL)
        XCTAssert(result == .missing)
        XCTAssert(!result.requiresReview)
        XCTAssert(LegacyAIExperimentStore.load(from: fileURL) == nil)
    }

    func testReadOfValidRecordIsValidAndPure() throws {
        let record = sampleRecord()
        try LegacyAIExperimentStore.save(record, to: fileURL)
        let bytesBefore = try Data(contentsOf: fileURL)
        for _ in 0..<3 {
            XCTAssert(LegacyAIExperimentStore.read(from: fileURL) == .valid(record),
                      "Repeated reads are stable and never mutate the file")
        }
        XCTAssert(try Data(contentsOf: fileURL) == bytesBefore, "Reading never rewrites the file")
        XCTAssert(LegacyAIExperimentStore.load(from: fileURL) == record)
    }

    // MARK: - AI-004 / AI-043 / AI-044: damaged files are not "no record"

    func testBadJSONIsCorruptedNotMissing() throws {
        try write("{ this is not json")
        let result = LegacyAIExperimentStore.read(from: fileURL)
        guard case .corrupted = result else {
            XCTFail("Bad JSON must be .corrupted, got \(result)"); return
        }
        XCTAssert(result.requiresReview)
        XCTAssert(LegacyAIExperimentStore.load(from: fileURL) == nil,
                  "The compatibility load still answers nil — which is why safety paths must use read()")
    }

    func testEmptyFileIsCorruptedNotMissing() throws {
        try Data().write(to: fileURL)
        let result = LegacyAIExperimentStore.read(from: fileURL)
        guard case .corrupted = result else {
            XCTFail("A zero-byte record file must be .corrupted (AI-043), got \(result)"); return
        }
    }

    func testTruncatedFileIsCorruptedNotMissing() throws {
        try LegacyAIExperimentStore.save(sampleRecord(), to: fileURL)
        let full = try Data(contentsOf: fileURL)
        try full.prefix(full.count / 2).write(to: fileURL)
        let result = LegacyAIExperimentStore.read(from: fileURL)
        guard case .corrupted = result else {
            XCTFail("A truncated record file must be .corrupted (AI-044), got \(result)"); return
        }
    }

    func testDirectoryAtRecordPathIsUnreadable() throws {
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: false)
        let result = LegacyAIExperimentStore.read(from: fileURL)
        guard case .unreadable = result else {
            XCTFail("A directory at the record path must be .unreadable, got \(result)"); return
        }
    }

    // MARK: - AI-006 / AI-041 / AI-018 / AI-049: structure failures are explicit

    func testMissingPhaseIsInvalidStructure() throws {
        try write(recordJSON(phaseToken: nil))
        let result = LegacyAIExperimentStore.read(from: fileURL)
        guard case .invalidStructure = result else {
            XCTFail("A record without a phase must be .invalidStructure (AI-006), got \(result)"); return
        }
    }

    func testUnknownPhaseIsUnsupportedPhase() throws {
        try write(recordJSON(phaseToken: "\"exploded\""))
        let result = LegacyAIExperimentStore.read(from: fileURL)
        guard case .unsupportedPhase(let phase) = result else {
            XCTFail("An unknown phase must be .unsupportedPhase (AI-041), got \(result)"); return
        }
        XCTAssert(phase == "exploded")
    }

    func testPhaseWithWrongTypeIsInvalidStructure() throws {
        try write(recordJSON(phaseToken: "42"))
        let result = LegacyAIExperimentStore.read(from: fileURL)
        guard case .invalidStructure = result else {
            XCTFail("A numeric phase must be .invalidStructure (AI-018), got \(result)"); return
        }
    }

    func testScalarFieldWithWrongTypeIsInvalidStructure() throws {
        try write(recordJSON().replacingOccurrences(of: "\"physicalProductType\":\"iPhone15,4\"",
                                                    with: "\"physicalProductType\":42"))
        let result = LegacyAIExperimentStore.read(from: fileURL)
        guard case .invalidStructure = result else {
            XCTFail("A wrongly typed required field must be .invalidStructure (AI-018), got \(result)"); return
        }
    }

    func testMissingTimestampIsInvalidStructure() throws {
        try write(recordJSON(includeCreatedAt: false))
        let result = LegacyAIExperimentStore.read(from: fileURL)
        guard case .invalidStructure = result else {
            XCTFail("A record without a timestamp must be .invalidStructure (AI-049), got \(result)"); return
        }
    }

    // MARK: - AI-005: versions are checked, strictly

    func testUnsupportedVersionsAreReportedAndPreserved() throws {
        for (token, expected) in [("0", Int64(0)), ("2", Int64(2)), ("999", Int64(999)), ("-1", Int64(-1))] {
            try write(recordJSON(version: token))
            let bytesBefore = try Data(contentsOf: fileURL)
            let result = LegacyAIExperimentStore.read(from: fileURL)
            guard case .unsupportedVersion(let found, let supported) = result else {
                XCTFail("Version \(token) must be .unsupportedVersion (AI-005), got \(result)"); continue
            }
            XCTAssert(found == expected)
            XCTAssert(supported == [LegacyAIExperimentRecord.currentVersion])
            XCTAssert(try Data(contentsOf: fileURL) == bytesBefore,
                      "An unsupported-version record is preserved read-only")
            // And it must not be overwritable either.
            XCTAssertThrowsError(try LegacyAIExperimentStore.save(sampleRecord(), to: fileURL)) { error in
                XCTAssert(error as? LegacyAIExperimentStoreError
                            == .wouldOverwriteUnresolvedRecord("unsupported version \(expected)"))
            }
            XCTAssert(try Data(contentsOf: fileURL) == bytesBefore)
        }
    }

    func testVersionMustBeAStrictInteger() throws {
        // 1.0 is not 1, and true is not 1: the version field obeys
        // the same strict type discipline as the typed values.
        for token in ["1.0", "true", "\"1\""] {
            try write(recordJSON(version: token))
            let result = LegacyAIExperimentStore.read(from: fileURL)
            guard case .invalidStructure = result else {
                XCTFail("Version \(token) must be .invalidStructure, got \(result)"); continue
            }
        }
    }

    // MARK: - AI-065 / AI-066: unrepresentable and non-finite numbers

    func testVersionBeyondInt64IsRejected() throws {
        try write(recordJSON(version: "99999999999999999999999999"))
        assertExplicitFailure(LegacyAIExperimentStore.read(from: fileURL))
        XCTAssert(LegacyAIExperimentStore.load(from: fileURL) == nil)
    }

    func testTypedValueBeyondInt64IsRejected() throws {
        var record = sampleRecord()
        record.identityBefore = ["UniqueChipID": .integer(424242)]
        try LegacyAIExperimentStore.save(record, to: fileURL)
        let text = try String(contentsOf: fileURL, encoding: .utf8)
        let mutated = text.replacingOccurrences(of: "\"_0\":424242",
                                                 with: "\"_0\":99999999999999999999999999")
        XCTAssert(mutated != text, "The fixture must contain the integer payload to mutate")
        try write(mutated)
        assertExplicitFailure(LegacyAIExperimentStore.read(from: fileURL))
        XCTAssert(LegacyAIExperimentStore.load(from: fileURL) == nil)
    }

    func testNonFiniteTimestampIsRejected() throws {
        try write(recordJSON(createdAt: "1e999"))
        assertExplicitFailure(LegacyAIExperimentStore.read(from: fileURL))
        XCTAssert(LegacyAIExperimentStore.load(from: fileURL) == nil)
    }

    func testInvertedTimestampsAreToleratedByTheStore() throws {
        // Contract decision (Batch 3A): the AI-049 "inverted
        // timestamps" sub-case is a consumer-level sanity concern,
        // not a storage-layer rejection — the third-round audit
        // itself classified it as contract-dependent. The store
        // reads the record; flagging clock weirdness is a
        // consumer's job. (A MISSING timestamp is different: that
        // is invalid structure, pinned above.)
        try write(recordJSON(createdAt: "700000100", updatedAt: "700000000"))
        let result = LegacyAIExperimentStore.read(from: fileURL)
        guard case .valid = result else {
            XCTFail("Inverted timestamps must stay readable at the storage layer, got \(result)"); return
        }
    }

    // MARK: - Forward compatibility contract

    func testUnknownExtraFieldsAreTolerated() throws {
        try write(recordJSON(extraField: "\"futureField\":{\"nested\":[1,2,3]}"))
        let result = LegacyAIExperimentStore.read(from: fileURL)
        guard case .valid(let record) = result else {
            XCTFail("Unknown extra fields must be tolerated (forward compatibility), got \(result)"); return
        }
        XCTAssert(record.phase == .prepared)
        XCTAssert(record.regionCodeBefore == nil, "An absent optional field decodes as absent")
    }

    // MARK: - AI-042 and the overwrite guard

    func testSaveOverCorruptedRecordIsRefused() throws {
        try write("garbage{{{")
        let bytesBefore = try Data(contentsOf: fileURL)
        XCTAssertThrowsError(try LegacyAIExperimentStore.save(sampleRecord(), to: fileURL)) { error in
            guard let storeError = error as? LegacyAIExperimentStoreError,
                  case .wouldOverwriteUnresolvedRecord = storeError else {
                XCTFail("Expected wouldOverwriteUnresolvedRecord, got \(error)"); return
            }
        }
        XCTAssert(try Data(contentsOf: fileURL) == bytesBefore,
                  "A corrupted record is never treated as an empty slot (AI-042)")
    }

    func testSaveOverActiveExperimentOfAnotherRunIsRefused() throws {
        let active = sampleRecord(phase: .applied)
        try LegacyAIExperimentStore.save(active, to: fileURL)
        let intruder = sampleRecord(phase: .prepared,
                                    createdAt: Date(timeIntervalSinceReferenceDate: 800_000_000),
                                    preWriteBackupID: "other-backup")
        XCTAssertThrowsError(try LegacyAIExperimentStore.save(intruder, to: fileURL)) { error in
            XCTAssert(error as? LegacyAIExperimentStoreError
                        == .wouldOverwriteActiveExperiment(phase: .applied))
        }
        XCTAssert(LegacyAIExperimentStore.read(from: fileURL) == .valid(active),
                  "The active experiment's record survives the refused save")
    }

    func testSaveOverPreparedRecordOfAnotherRunIsRefused() throws {
        // A prepared record means the write may or may not have
        // landed; a new run must not silently replace it.
        let prepared = sampleRecord(phase: .prepared)
        try LegacyAIExperimentStore.save(prepared, to: fileURL)
        let intruder = sampleRecord(phase: .prepared,
                                    createdAt: Date(timeIntervalSinceReferenceDate: 800_000_000),
                                    preWriteBackupID: "other-backup")
        XCTAssertThrowsError(try LegacyAIExperimentStore.save(intruder, to: fileURL)) { error in
            XCTAssert(error as? LegacyAIExperimentStoreError
                        == .wouldOverwriteActiveExperiment(phase: .prepared))
        }
        XCTAssert(LegacyAIExperimentStore.read(from: fileURL) == .valid(prepared))
    }

    func testSameExperimentPhaseTransitionSaveIsAllowed() throws {
        let prepared = sampleRecord(phase: .prepared)
        try LegacyAIExperimentStore.save(prepared, to: fileURL)
        var applied = prepared
        applied.phase = .applied
        applied.updatedAt = Date(timeIntervalSinceReferenceDate: 700_000_100)
        try LegacyAIExperimentStore.save(applied, to: fileURL)
        XCTAssert(LegacyAIExperimentStore.read(from: fileURL) == .valid(applied))
    }

    func testSaveOverRolledBackRecordStartsANewRun() throws {
        let finished = sampleRecord(phase: .rolledBack)
        try LegacyAIExperimentStore.save(finished, to: fileURL)
        let next = sampleRecord(phase: .prepared,
                                createdAt: Date(timeIntervalSinceReferenceDate: 800_000_000),
                                preWriteBackupID: "next-backup")
        try LegacyAIExperimentStore.save(next, to: fileURL)
        XCTAssert(LegacyAIExperimentStore.read(from: fileURL) == .valid(next),
                  "A new run replaces a finished record, never an unfinished one")
    }

    // MARK: - Backup check and delete

    func testBackupCheckDistinguishesMissingFromMismatch() throws {
        let original = try LegacyAIExperimentTests.oldDeviceDocument()
        let record = try XCTUnwrap(LegacyAIExperimentRecord.capture(
            from: original, physicalProductType: LegacyAIExperimentTests.oldProduct,
            physicalBoard: LegacyAIExperimentTests.oldBoard, preWriteBackupID: "backup-id"))
        XCTAssert(record.backupCheck(against: nil) == .backupMissing)
        XCTAssert(record.backupCheck(against: original) == .match)
        var spoofed = original
        LegacyAIExperiment.stageWriteSet(on: &spoofed)
        guard case .backupMismatch = record.backupCheck(against: spoofed) else {
            XCTFail("The spoofed document must be a backup mismatch"); return
        }
        XCTAssert(record.matchesPreFlowBackup(original))
        XCTAssert(!record.matchesPreFlowBackup(spoofed))
    }

    func testDeleteRecordThrowsAndIsIdempotent() throws {
        try LegacyAIExperimentStore.save(sampleRecord(), to: fileURL)
        try LegacyAIExperimentStore.deleteRecord(from: fileURL)
        XCTAssert(LegacyAIExperimentStore.read(from: fileURL) == .missing)
        try LegacyAIExperimentStore.deleteRecord(from: fileURL)
        XCTAssert(LegacyAIExperimentStore.read(from: fileURL) == .missing,
                  "Deleting an absent record is a success, not an error")
    }
}

/// Async throw-expectation helper (XCTest's `XCTAssertThrowsError`
/// does not take async closures).
private func XCTAssertThrowsGestaltFailure(_ expression: () async throws -> Void,
                                           file: StaticString = #filePath, line: UInt = #line) async {
    do {
        try await expression()
        XCTFail("Expected a GestaltFailure, but the expression succeeded", file: file, line: line)
    } catch is GestaltFailure {
        // Expected.
    } catch {
        XCTFail("Expected a GestaltFailure, got \(error)", file: file, line: line)
    }
}
