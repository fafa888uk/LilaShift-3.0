// SPDX-License-Identifier: GPL-3.0-only
// Tests for Post-Modification Auto-Acceptance (修改后自动验收):
// reverted-field listing (the known region case), accepted fields,
// file-vs-live distinction, unreadable fields, and no claims
// without a post-restart re-read.
import Foundation
import XCTest
@testable import GestaltX

final class PostModificationAcceptanceTests: XCTestCase {
    /// No post-restart document: every item is not re-read, nothing
    /// is claimed accepted, and no record is a restart-verified
    /// candidate.
    func testNoPostRestartDocumentMeansNotReRead() {
        let records = [regionRecord(), esimGreenTeaRecord()]
        let report = PostModificationAcceptance.accept(records: records, current: nil)
        XCTAssertEqual(report.notReReadCount, 2)
        XCTAssertEqual(report.acceptedCount, 0)
        XCTAssertTrue(report.restartVerifiedCandidateIDs.isEmpty)
        XCTAssertTrue(report.items.allSatisfy { $0.outcome == .notReRead })
    }

    /// Region staged CH → LL and still LL after the restart: accepted.
    func testAcceptedRegionChange() throws {
        let record = regionRecord()
        let current = try CoreModuleFixtures.document(extra: [GestaltKeys.regionCode: "LL"])
        let report = PostModificationAcceptance.accept(
            records: [record], current: current, restartConfirmed: true)
        XCTAssertEqual(report.acceptedCount, 1)
        XCTAssertEqual(report.items.first?.outcome, .accepted)
        XCTAssertEqual(report.restartVerifiedCandidateIDs, [record.id])
    }

    /// The known region case: region staged CH → LL, but the
    /// post-restart file reads CH again — reverted, and the key is
    /// listed in `revertedKeys`.
    func testRevertedRegionChange() throws {
        let record = regionRecord()
        let current = try CoreModuleFixtures.document()
        let report = PostModificationAcceptance.accept(
            records: [record], current: current, restartConfirmed: true)
        XCTAssertEqual(report.revertedCount, 1)
        XCTAssertEqual(report.items.first?.outcome, .reverted)
        XCTAssertEqual(report.revertedKeys, [GestaltKeys.regionCode])
        XCTAssertTrue(report.restartVerifiedCandidateIDs.isEmpty,
                      "A reverted record is never a restart-verified candidate")
    }

    /// A field that holds a third value — neither the target nor the
    /// original — is reported as changed, not accepted or reverted.
    func testChangedToSomethingElse() throws {
        let record = regionRecord()
        let current = try CoreModuleFixtures.document(extra: [GestaltKeys.regionCode: "JP"])
        let report = PostModificationAcceptance.accept(records: [record], current: current)
        XCTAssertEqual(report.changedCount, 1)
        XCTAssertEqual(report.items.first?.outcome, .changed)
    }

    /// The eSIM pair staged and still staged after the restart:
    /// both slots accepted.
    func testESIMPairAccepted() throws {
        let greenTea = esimGreenTeaRecord()
        let notGreenTea = RecordedChange(
            id: UUID(), date: Date(timeIntervalSince1970: 0), deviceID: "test",
            osBuild: "23A344", featureID: "esim", key: DeviceCacheOptions.notGreenTeaKey,
            layer: .cacheData, original: .bool(false), new: .bool(true),
            backupProvenance: .preModification, verified: true)
        let current = try CoreModuleFixtures.document(greenTea: false, notGreenTea: true)
        let report = PostModificationAcceptance.accept(
            records: [greenTea, notGreenTea], current: current, restartConfirmed: true)
        XCTAssertEqual(report.acceptedCount, 2)
        XCTAssertEqual(Set(report.restartVerifiedCandidateIDs), [greenTea.id, notGreenTea.id])
    }

    /// A post-restart document whose layout cannot resolve leaves
    /// CacheData items unreadable, while CacheExtra items are still
    /// read — the report never guesses a slot value.
    func testUnreadableCacheDataWithoutLayout() throws {
        let records = [regionRecord(), esimGreenTeaRecord()]
        let current = try documentWithUnknownLayout()
        let report = PostModificationAcceptance.accept(records: records, current: current)
        let region = report.items.first { $0.key == GestaltKeys.regionCode }
        let greenTea = report.items.first { $0.key == DeviceCacheOptions.greenTeaKey }
        XCTAssertEqual(region?.outcome, .reverted,
                       "The region key still reads from CacheExtra")
        XCTAssertEqual(greenTea?.outcome, .unreadable,
                       "The eSIM slot cannot be read without a layout")
        XCTAssertEqual(report.unreadableCount, 1)
    }

    /// File vs live: the file holds the staged LL, but the live
    /// probe reports CH — the item is file-accepted and the live
    /// disagreement is reported, never hidden.
    func testFileVsLiveDistinction() throws {
        let record = regionRecord()
        let current = try CoreModuleFixtures.document(extra: [GestaltKeys.regionCode: "LL"])
        let disagreeing = PostModificationAcceptance.accept(
            records: [record], current: current,
            liveValues: [GestaltKeys.regionCode: .string("CH")])
        XCTAssertEqual(disagreeing.items.first?.outcome, .accepted,
                       "The file holds the staged value")
        XCTAssertEqual(disagreeing.items.first?.liveAgrees, false,
                       "The live probe disagrees with the staged value")
        let agreeing = PostModificationAcceptance.accept(
            records: [record], current: current,
            liveValues: [GestaltKeys.regionCode: .string("LL")])
        XCTAssertEqual(agreeing.items.first?.liveAgrees, true)
    }

    /// The summary says plainly when the device was not confirmed
    /// restarted: file values alone say nothing about whether the
    /// system took the change.
    func testRestartConfirmedAffectsSummary() throws {
        let record = regionRecord()
        let current = try CoreModuleFixtures.document(extra: [GestaltKeys.regionCode: "LL"])
        let unconfirmed = PostModificationAcceptance.accept(
            records: [record], current: current, restartConfirmed: false)
        let confirmed = PostModificationAcceptance.accept(
            records: [record], current: current, restartConfirmed: true)
        XCTAssertTrue(unconfirmed.summary.contains("not confirmed restarted"),
                      "Without a confirmed restart the summary must say so, got: \(unconfirmed.summary)")
        XCTAssertFalse(confirmed.summary.contains("not confirmed restarted"))
        XCTAssertEqual(unconfirmed.acceptedCount, confirmed.acceptedCount,
                       "The counts are the same; only the claim differs")
    }

    // MARK: - Live values from the probe

    /// A fake live-answers source: answers only what the test says,
    /// nothing else.
    private struct FakeLiveAnswers: LiveAnswersSource {
        let bools: [String: Bool]
        let strings: [String: String]
        func boolAnswer(for key: String) -> Bool? { bools[key] }
        func stringAnswer(for key: String) -> String? { strings[key] }
    }

    /// Bool targets ask for a bool answer, string targets for a
    /// string answer, and both are mapped to the matching
    /// `ChangeValue`.
    func testLiveValuesMapsBoolAndStringTargets() throws {
        let aiKey = try XCTUnwrap(Capability.all.first(where: { $0.id == "ai" })?.keys.first)
        let aiRecord = RecordedChange(
            id: UUID(), date: Date(timeIntervalSince1970: 0), deviceID: "test",
            osBuild: "23A344", featureID: "ai", key: aiKey,
            layer: .cacheExtra, original: .absent, new: .bool(true),
            backupProvenance: .preModification, verified: true)
        let fake = FakeLiveAnswers(
            bools: [aiKey: true],
            strings: [GestaltKeys.regionCode: "LL"])
        let values = PostModificationAcceptance.liveValues(
            for: [regionRecord(), aiRecord], using: fake)
        XCTAssertEqual(values[GestaltKeys.regionCode], .string("LL"))
        XCTAssertEqual(values[aiKey], .bool(true))
    }

    /// CacheData keys get no live value: the slots have no live
    /// probe, so the file value is the only evidence for them.
    func testLiveValuesSkipsCacheDataKeys() {
        let fake = FakeLiveAnswers(
            bools: [DeviceCacheOptions.greenTeaKey: false], strings: [:])
        let values = PostModificationAcceptance.liveValues(
            for: [esimGreenTeaRecord()], using: fake)
        XCTAssertTrue(values.isEmpty, "A CacheData key must never get a live-probe value")
    }

    /// A key the probe cannot answer gets no entry — never a guessed
    /// value.
    func testLiveValuesSkipsUnansweredKeys() {
        let values = PostModificationAcceptance.liveValues(
            for: [regionRecord()], using: FakeLiveAnswers(bools: [:], strings: [:]))
        XCTAssertTrue(values.isEmpty)
    }

    /// An integer target is not probed at all: asking a bool question
    /// about an integer key would misread it.
    func testLiveValuesSkipsIntTargets() {
        let intRecord = RecordedChange(
            id: UUID(), date: Date(timeIntervalSince1970: 0), deviceID: "test",
            osBuild: "23A344", featureID: "test", key: "test-int-key",
            layer: .cacheExtra, original: .int(1), new: .int(2),
            backupProvenance: .preModification, verified: true)
        let fake = FakeLiveAnswers(bools: ["test-int-key": true], strings: [:])
        let values = PostModificationAcceptance.liveValues(for: [intRecord], using: fake)
        XCTAssertTrue(values.isEmpty, "An integer-valued key must not be read as a bool")
    }

    // MARK: - Helpers

    /// Region staged CH → LL.
    func testCommitJournalRecordsDeviceDeltasNotUnknownValuesOrDocuments() throws {
        let original = CoreModuleFixtures.snapshot(document: try CoreModuleFixtures.document())
        let current = try CoreModuleFixtures.document(extra: [
            GestaltKeys.regionCode: "LL", "unrelated": "not a setting",
            GestaltKeys.artwork: ["ArtworkDeviceSubType": 42]
        ], greenTea: false, notGreenTea: true)
        let applied = CoreModuleFixtures.snapshot(document: current)
        let records = PostModificationAcceptance.committed(from: original, to: applied, installation: "test", osBuild: "test")
        XCTAssertEqual(Set(records.map(\.key)), [GestaltKeys.regionCode, "ArtworkDeviceSubType",
                                               DeviceCacheOptions.greenTeaKey, DeviceCacheOptions.notGreenTeaKey])
        XCTAssertTrue(records.allSatisfy { $0.verified && !$0.restartVerified && $0.backupProvenance == .preModification })
        XCTAssertEqual(PostModificationAcceptance.accept(records: records, current: current).acceptedCount, 4)
        let local = DocumentSnapshot(data: Data(), document: current, source: .local, name: "Imported")
        XCTAssertTrue(PostModificationAcceptance.committed(from: original, to: local, installation: "test", osBuild: "").isEmpty)
        XCTAssertTrue(PostModificationAcceptance.committed(from: applied, to: applied, installation: "test", osBuild: "").isEmpty)
        XCTAssertNil(PostModificationAcceptance.readback(snapshot: applied, successfulRead: applied.openedAt,
                                                         lastReadFailed: false, records: records))
        XCTAssertNil(PostModificationAcceptance.readback(snapshot: local, successfulRead: local.openedAt,
                                                         lastReadFailed: false, records: []))
    }

    func testPreviousVersionsShowRecordedOriginalsWithoutFabricatingATarget() throws {
        let current = try CoreModuleFixtures.document(extra: [GestaltKeys.regionCode: "LL"])
        let device = CoreModuleFixtures.snapshot(document: current, originals: [GestaltKeys.regionCode: OriginalField(value: "CH")])
        XCTAssertEqual(PostModificationAcceptance.unjournaled(device, records: []).map(\.key), [GestaltKeys.regionCode])
        XCTAssertTrue(PostModificationAcceptance.unjournaled(device, records: [regionRecord()]).isEmpty)
        XCTAssertNil(PostModificationAcceptance.readback(snapshot: device, successfulRead: device.openedAt,
                                                         lastReadFailed: true, records: []))
        XCTAssertNotNil(PostModificationAcceptance.readback(snapshot: device, successfulRead: device.openedAt,
                                                            lastReadFailed: false, records: [regionRecord()]))
    }

    func testRebootAndLiveConflictGatePersistenceEvenWhenFileMatches() throws {
        let record = regionRecord()
        let read = Date(timeIntervalSince1970: 10)
        XCTAssertTrue(PostModificationAcceptance.confirmedBoot(5, before: read, records: [record]))
        XCTAssertFalse(PostModificationAcceptance.confirmedBoot(0, before: read, records: [record]))
        XCTAssertFalse(PostModificationAcceptance.confirmedBoot(15, before: read, records: [record]))
        let current = try CoreModuleFixtures.document(extra: [GestaltKeys.regionCode: "LL"])
        XCTAssertTrue(PostModificationAcceptance.accept(records: [record], current: current).restartVerifiedCandidateIDs.isEmpty)
        let conflict = PostModificationAcceptance.accept(records: [record], current: current,
            liveValues: [GestaltKeys.regionCode: .string("CH")], restartConfirmed: true)
        XCTAssertTrue(conflict.restartVerifiedCandidateIDs.isEmpty)
    }

    func testRestartSaveMergesNewRecordsAndRejectsStaleSelections() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ChangeRecordStore(directory: directory, deviceID: "test")
        let first = regionRecord(), independent = esimGreenTeaRecord()
        try store.append(first)
        try store.append(independent)
        try store.markRestartVerified([first.id])
        let merged = try store.load()
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged.first?.restartVerified, true)
        XCTAssertEqual(merged.last, independent)
        let newer = regionRecord()
        try store.append(newer)
        XCTAssertThrowsError(try store.markRestartVerified([first.id]))
        XCTAssertEqual(PostModificationAcceptance.latest(try store.load(), installation: "test").map(\.id),
                       [newer.id, independent.id])
        XCTAssertTrue(PostModificationAcceptance.latest(merged, installation: "other").isEmpty)
    }

    private func regionRecord() -> RecordedChange {
        RecordedChange(
            id: UUID(), date: Date(timeIntervalSince1970: 0), deviceID: "test",
            osBuild: "23A344", featureID: "regionCode", key: GestaltKeys.regionCode,
            layer: .cacheExtra, original: .string("CH"), new: .string("LL"),
            backupProvenance: .preModification, verified: true)
    }

    /// eSIM green-tea staged true → false.
    private func esimGreenTeaRecord() -> RecordedChange {
        RecordedChange(
            id: UUID(), date: Date(timeIntervalSince1970: 0), deviceID: "test",
            osBuild: "23A344", featureID: "esim", key: DeviceCacheOptions.greenTeaKey,
            layer: .cacheData, original: .bool(true), new: .bool(false),
            backupProvenance: .preModification, verified: true)
    }

    /// A document with a CacheUUID no known layout matches, so the
    /// layout cannot resolve.
    private func documentWithUnknownLayout() throws -> GestaltDocument {
        try GestaltDocument(data: PropertyListSerialization.data(fromPropertyList: [
            "CacheUUID": "00000000-0000-0000-0000-000000000000",
            "CacheData": CoreModuleFixtures.cacheData(greenTea: true, notGreenTea: false, wapi: true),
            "CacheExtra": [GestaltKeys.regionCode: "CH"],
        ], format: .binary, options: 0))
    }
}
