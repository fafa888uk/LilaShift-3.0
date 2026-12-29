// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import XCTest
@testable import GestaltX

/// Regression tests for the Stage Manager "cannot turn it off"
/// fix: the Disable staging path and the Restore path now share
/// one restore resolution — recorded originals first, verified
/// factory state for users who enabled before originals were
/// kept — instead of resolving against the live (enabled)
/// values, which made both paths write the enabled state back
/// onto itself. Manager-layer paths complement
/// `MedusaIPadOSTests`, which covers the document layer only.
/// The CacheData fixture is the Medusa one: a planted capture
/// puts the device-class marker at byte 816, iPhone class ("1")
/// before enabling.
final class StageManagerRestoreFixTests: XCTestCase {
    struct Failure: Error { let message: String }

    private func stageManagerCapability() throws -> Capability {
        try XCTUnwrap(Capability.all.first { $0.id == "stageManager" })
    }

    // MARK: - Fixtures

    /// The pre-enable document: seven Medusa keys absent, marker
    /// at the iPhone class, product type as given.
    private func preEnableDocument(productType: String = "iPhone18,1") throws -> GestaltDocument {
        let layout = MobileGestaltCacheLayout.originalProfile
        var cache = Data(count: layout.byteCount)
        cache[816] = 0x01   // left point: hex 1633 = "1"
        cache[850] = 0x12   // capture "1234" at hex 1700..<1704
        cache[851] = 0x34
        cache[856] = 0x01   // right point: hex 1713 = "1"
        return try GestaltDocument(data: PropertyListSerialization.data(fromPropertyList: [
            "CacheVersion": "24C5037i", "CacheUUID": layout.uuid,
            "CacheData": cache,
            "CacheExtra": [GestaltKeys.productType: productType, GestaltKeys.regionCode: "CH"],
        ], format: .binary, options: 0))
    }

    /// The enabled document: the seven keys at the preset values
    /// and the marker patched to the iPad class.
    private func enabledDocument(from pre: GestaltDocument) throws -> GestaltDocument {
        let before = DocumentSnapshot(data: try pre.encoded(), document: pre, source: .local, name: "fixture")
        var enabled = pre
        try stageManagerCapability().apply(.enable, to: &enabled, restoringFrom: before)
        try enabled.applyMedusaIPadOSPatch()
        return enabled
    }

    /// The snapshot a device is in after enabling through the
    /// app: the enabled document plus the originals the commit
    /// recorded for it (the seven keys' pre-enable absence and
    /// the marker's iPhone class).
    private func enabledSnapshot(from pre: GestaltDocument) throws -> DocumentSnapshot {
        let enabled = try enabledDocument(from: pre)
        let before = DocumentSnapshot(data: try pre.encoded(), document: pre, source: .local, name: "fixture")
        let recorded = before.recordingOriginals(to: enabled)
        XCTAssertEqual(recorded.medusaMarker?.wasIPad, false,
                       "Enabling records the marker's iPhone-class original")
        return DocumentSnapshot(data: try enabled.encoded(), document: enabled, source: .local, name: "fixture",
                                originals: recorded.fields, cachedOptionsOriginal: recorded.cachedOptions,
                                wapiOriginal: recorded.wapi, advAISlotOriginals: recorded.advAISlots,
                                medusaMarkerOriginal: recorded.medusaMarker)
    }

    /// The legacy snapshot: enabled by a version that kept no
    /// originals — the enabled document with an empty record.
    private func legacyEnabledSnapshot(from pre: GestaltDocument) throws -> DocumentSnapshot {
        let enabled = try enabledDocument(from: pre)
        return DocumentSnapshot(data: try enabled.encoded(), document: enabled, source: .local, name: "fixture")
    }

    @MainActor
    private func makeManager() throws -> (model: GestaltManager, root: URL) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = root.appendingPathComponent("library")
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        let device = root.appendingPathComponent("fixture.plist")
        let store = GestaltFileStore(deviceURL: device, backupDirectory: library, deviceID: "fixture",
                                     acquire: { 1 }, release: { _ in }, mirrorsSystemVault: false,
                                     writeData: { data, url in try data.write(to: url) })
        let model = GestaltManager(deviceStore: store, library: library, installation: "fixture",
                                   restoreBuild: { "24C5037i" })
        return (model, root)
    }

    private func assertRestoredToPreEnable(_ document: GestaltDocument, pre: GestaltDocument,
                                           file: StaticString = #filePath, line: UInt = #line) {
        for key in MedusaIPadOS.capabilityKeys {
            XCTAssertNil(document.extra[key], "Key \(key) must be absent again", file: file, line: line)
        }
        XCTAssertEqual(document.medusaMarkerValue(), false,
                       "Marker must read iPhone class again", file: file, line: line)
        XCTAssertEqual(document.cacheData, pre.cacheData,
                       "CacheData must be byte-identical to the pre-enable bytes", file: file, line: line)
    }

    @MainActor
    private func logContains(_ model: GestaltManager, anyOf phrases: [String]) -> Bool {
        phrases.contains { phrase in model.logs.contains { $0.contains(phrase) } }
    }

    // MARK: - 1. Disable path (staged choice → preview)

    @MainActor
    func testDisablePathRestoresAllEightItems() throws {
        let pre = try preEnableDocument()
        let model = GestaltManager()
        model.loadSnapshotForTests(try enabledSnapshot(from: pre))
        XCTAssertTrue(model.canRestore(try stageManagerCapability()),
                      "Restore is offered while the enabled state differs from the originals")

        model.stageIPadOSMode(.disable)
        XCTAssertEqual(model.choices["stageManager"], .disable,
                       "A restorable marker lets the Disable choice be recorded")
        let preview = try XCTUnwrap(model.preview)
        assertRestoredToPreEnable(preview, pre: pre)
    }

    @MainActor
    func testDisablePathRestoresLegacyUserWithoutRecords() throws {
        // The reported failure exactly: enabled with no recorded
        // originals, Disable used to stage the live (enabled)
        // values back, so the preview changed nothing.
        let pre = try preEnableDocument()
        let model = GestaltManager()
        model.loadSnapshotForTests(try legacyEnabledSnapshot(from: pre))
        model.stageIPadOSMode(.disable)
        XCTAssertEqual(model.choices["stageManager"], .disable)
        let preview = try XCTUnwrap(model.preview)
        assertRestoredToPreEnable(preview, pre: pre)
    }

    // MARK: - 2. Restore path (restoreCapability)

    @MainActor
    func testRestorePathRestoresAllEightItems() async throws {
        let pre = try preEnableDocument()
        let (model, root) = try makeManager()
        defer { try? FileManager.default.removeItem(at: root) }
        model.loadSnapshotForTests(try enabledSnapshot(from: pre))

        await model.restoreCapability(try stageManagerCapability())

        let restored = try XCTUnwrap(model.snapshot?.document)
        assertRestoredToPreEnable(restored, pre: pre)
        XCTAssertTrue(logContains(model, anyOf: ["Original values restored.", "已还原原值。"]),
                      "A recorded-original restore reports the original-value wording")
        XCTAssertFalse(logContains(model, anyOf: ["Factory default values restored.", "已还原为出厂默认值。"]),
                       "A recorded-original restore never claims factory defaults")
    }

    // MARK: - 3. Legacy user: factory restore, Restore not greyed out

    @MainActor
    func testLegacyUserFactoryRestore() async throws {
        let pre = try preEnableDocument()
        let (model, root) = try makeManager()
        defer { try? FileManager.default.removeItem(at: root) }
        model.loadSnapshotForTests(try legacyEnabledSnapshot(from: pre))

        XCTAssertTrue(model.canRestore(try stageManagerCapability()),
                      "No recorded originals must not grey out Restore while the live state is enabled")

        await model.restoreCapability(try stageManagerCapability())

        let restored = try XCTUnwrap(model.snapshot?.document)
        assertRestoredToPreEnable(restored, pre: pre)
        XCTAssertTrue(logContains(model, anyOf: ["Factory default values restored.", "已还原为出厂默认值。"]),
                      "A no-record restore reports the factory-default wording")
        XCTAssertFalse(logContains(model, anyOf: ["Original values restored.", "已还原原值。"]),
                       "A no-record restore never claims recorded originals")
    }

    @MainActor
    func testCanRestoreStaysOffAtFactoryState() throws {
        // Nothing enabled, nothing recorded: Restore must not
        // light up for a device already at the factory state.
        let pre = try preEnableDocument()
        let model = GestaltManager()
        model.loadSnapshotForTests(DocumentSnapshot(data: try pre.encoded(), document: pre,
                                                    source: .local, name: "fixture"))
        XCTAssertFalse(model.canRestore(try stageManagerCapability()))
    }

    // MARK: - 4. Unverifiable marker: explicit failure, no fake success

    @MainActor
    func testRestoreFailsOpenlyWhenMarkerUnlocatable() async throws {
        // CacheData exists but holds no locatable marker, while
        // the seven keys sit at their enabled values: the keys
        // alone cannot prove the marker half, so the restore
        // must fail openly and leave the snapshot untouched.
        let layout = MobileGestaltCacheLayout.originalProfile
        var extra: [String: Any] = [GestaltKeys.productType: "iPhone18,1", GestaltKeys.regionCode: "CH"]
        for (key, value) in MedusaIPadOS.capabilityValues { extra[key] = value }
        let document = try GestaltDocument(data: PropertyListSerialization.data(fromPropertyList: [
            "CacheVersion": "24C5037i", "CacheUUID": layout.uuid,
            "CacheData": Data(count: layout.byteCount),
            "CacheExtra": extra,
        ], format: .binary, options: 0))
        let snapshot = DocumentSnapshot(data: try document.encoded(), document: document,
                                        source: .local, name: "fixture")
        let (model, root) = try makeManager()
        defer { try? FileManager.default.removeItem(at: root) }
        model.loadSnapshotForTests(snapshot)
        XCTAssertTrue(model.canRestore(try stageManagerCapability()),
                      "Enabled keys alone offer the restore")

        await model.restoreCapability(try stageManagerCapability())

        XCTAssertEqual(model.snapshot?.data, snapshot.data,
                       "A failed restore leaves the snapshot untouched")
        for key in MedusaIPadOS.capabilityKeys {
            XCTAssertNotNil(model.snapshot?.document.extra[key],
                            "A failed restore must not delete \(key) on its way to failing")
        }
        let message = model.message ?? ""
        XCTAssertTrue(message.contains("could not be located") || message.contains("无法定位设备类别标记"),
                      "The failure names the unlocatable marker, got: \(message)")
    }

    @MainActor
    func testRestoreFailsOpenlyForIPadClassDevice() async throws {
        // A real iPad's marker is natively iPad class: with no
        // recorded original the factory iPhone class must not be
        // assumed for it.
        let pre = try preEnableDocument(productType: "iPad16,1")
        let (model, root) = try makeManager()
        defer { try? FileManager.default.removeItem(at: root) }
        let snapshot = try legacyEnabledSnapshot(from: pre)
        model.loadSnapshotForTests(snapshot)

        await model.restoreCapability(try stageManagerCapability())

        XCTAssertEqual(model.snapshot?.data, snapshot.data,
                       "A refused factory restore leaves the snapshot untouched")
        let message = model.message ?? ""
        XCTAssertTrue(message.contains("not an iPhone") || message.contains("不是 iPhone"),
                      "The failure names the device class, got: \(message)")
    }

    // MARK: - Resolution pins (snapshot / apply level)

    func testRestoredValueResolution() throws {
        let pre = try preEnableDocument()
        var live = pre
        live.set(NSNumber(value: 1), for: MedusaIPadOS.stageManagerKey)
        live.set([1, 2], for: MedusaIPadOS.iPadAppsKey)
        let snapshot = DocumentSnapshot(
            data: try live.encoded(), document: live, source: .local, name: "fixture",
            originals: [MedusaIPadOS.stageManagerKey: OriginalField(value: NSNumber(value: 0)),
                        MedusaIPadOS.pipKey: OriginalField(value: nil)])
        // A recorded value resolves to the value; a recorded
        // absence and an unrecorded key both resolve to absence.
        XCTAssertTrue(GestaltDocument.valuesEqual(
            try XCTUnwrap(snapshot.stageManagerRestoredValue(for: MedusaIPadOS.stageManagerKey)),
            NSNumber(value: 0)))
        XCTAssertNil(snapshot.stageManagerRestoredValue(for: MedusaIPadOS.pipKey))
        XCTAssertNil(snapshot.stageManagerRestoredValue(for: MedusaIPadOS.iPadAppsKey))
        // The shared fallback itself is untouched: `originalValue`
        // still resolves an unrecorded key to the live value for
        // every other consumer.
        XCTAssertEqual(snapshot.originalValue(for: MedusaIPadOS.iPadAppsKey) as? [Int], [1, 2])
    }

    func testDisableApplyRestoresRecordedNonNilValue() throws {
        // One Medusa key existed before enabling, with a value of
        // its own: Disable must write that value back, not delete
        // the key, while the six added keys are removed.
        var pre = try preEnableDocument()
        pre.set(NSNumber(value: 0), for: MedusaIPadOS.stageManagerKey)
        let snapshot = try enabledSnapshot(from: pre)
        var restored = snapshot.document
        try stageManagerCapability().apply(.disable, to: &restored, restoringFrom: snapshot)
        XCTAssertTrue(GestaltDocument.valuesEqual(
            try XCTUnwrap(restored.extra[MedusaIPadOS.stageManagerKey]), NSNumber(value: 0)),
                      "A recorded non-nil original is written back")
        for key in MedusaIPadOS.capabilityKeys where key != MedusaIPadOS.stageManagerKey {
            XCTAssertNil(restored.extra[key], "Added key \(key) is removed")
        }
        XCTAssertEqual(restored.cacheData, snapshot.document.cacheData,
                       "The key half of a restore never touches CacheData")
    }

    func testOtherCapabilityDisableKeepsLiveFallback() throws {
        // The fix is scoped to Stage Manager: another capability's
        // Disable with no recorded originals still resolves
        // through `originalValue`'s live-value fallback.
        let aod = try XCTUnwrap(Capability.all.first { $0.id == "aod" })
        let key = aod.keys[0]
        var document = try preEnableDocument()
        document.set(true, for: key)
        let snapshot = DocumentSnapshot(data: try document.encoded(), document: document,
                                        source: .local, name: "fixture")
        var restored = document
        aod.apply(.disable, to: &restored, restoringFrom: snapshot)
        XCTAssertTrue(GestaltDocument.valuesEqual(try XCTUnwrap(restored.extra[key]), true),
                      "Other capabilities keep the existing fallback semantics")
    }

    func testMarkerRestoreRecordedPathReportsNoFactory() throws {
        let pre = try preEnableDocument()
        let snapshot = try enabledSnapshot(from: pre)
        var target = snapshot.document
        let usedFactory = try snapshot.restoreStageManagerMarker(in: &target)
        XCTAssertFalse(usedFactory, "A recorded restore is not a factory restore")
        XCTAssertEqual(target.medusaMarkerValue(), false)
        XCTAssertEqual(target.cacheData, pre.cacheData)
    }

    func testMarkerRestoreDriftedRecordThrows() throws {
        let pre = try preEnableDocument()
        let snapshot = try enabledSnapshot(from: pre)
        let record = try XCTUnwrap(snapshot.medusaMarkerOriginal)
        let drifted = DocumentSnapshot(
            data: snapshot.data, document: snapshot.document, source: .local, name: "fixture",
            originals: snapshot.originals,
            medusaMarkerOriginal: MedusaMarkerOriginal(layoutUUID: record.layoutUUID,
                                                       byteOffset: record.byteOffset + 8,
                                                       wasIPad: record.wasIPad))
        var target = snapshot.document
        XCTAssertThrowsError(try drifted.restoreStageManagerMarker(in: &target),
                             "A record whose offset no longer matches must refuse, not write blind")
        XCTAssertEqual(target.cacheData, snapshot.document.cacheData,
                       "A refused marker restore leaves CacheData untouched")
    }

    func testMarkerRestoreFactoryEdgeCases() throws {
        let pre = try preEnableDocument()
        // Already at the factory class: satisfied, no factory
        // write, no error.
        let idle = DocumentSnapshot(data: try pre.encoded(), document: pre, source: .local, name: "fixture")
        var idleTarget = pre
        XCTAssertFalse(try idle.restoreStageManagerMarker(in: &idleTarget))
        XCTAssertEqual(idleTarget.cacheData, pre.cacheData)
        // No CacheData at all: no marker exists to restore.
        let bare = try GestaltDocument(data: PropertyListSerialization.data(fromPropertyList: [
            "CacheExtra": [GestaltKeys.productType: "iPhone18,1"],
        ], format: .binary, options: 0))
        let bareSnapshot = DocumentSnapshot(data: try bare.encoded(), document: bare,
                                            source: .local, name: "fixture")
        var bareTarget = bare
        XCTAssertFalse(try bareSnapshot.restoreStageManagerMarker(in: &bareTarget))
    }
}
