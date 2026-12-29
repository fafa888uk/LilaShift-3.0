// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import GestaltX
import NetworkHubCore

/// Audit batch 3 (2026-12-29): wizard settings preservation
/// and origin marking, DVT Info.plist bounds, OTA housekeeping
/// pure logic, PosterBoard extraction budget. Only the pure
/// layers are covered here; the UI and NetworkExtension sides
/// are verified by reading, like the rest of the audit fixes.
final class AuditBatch3Tests: XCTestCase {

    // MARK: - P2-5: the wizard must not reset saved settings

    func testReplacingModeAndNodePreservesSavedChoices() {
        let node = UUID()
        let saved = HubTunnelSessionSettings(
            mode: .proxy, nodeID: UUID(), dns: .tls,
            directDNS: .dnsPod, proxyDNS: .quad9,
            automatic: true, candidateIDs: [UUID(), UUID()],
            ruleSources: "https://example.com/rules.list")
        let wizard = saved.replacingModeAndNode(.rules, node)
        XCTAssertEqual(wizard.mode, .rules)
        XCTAssertEqual(wizard.nodeID, node)
        XCTAssertFalse(wizard.automatic)
        XCTAssertTrue(wizard.candidateIDs.isEmpty)
        // The saved choices survive untouched.
        XCTAssertEqual(wizard.dns, .tls)
        XCTAssertEqual(wizard.directDNS, .dnsPod)
        XCTAssertEqual(wizard.proxyDNS, .quad9)
        XCTAssertEqual(wizard.ruleSources, "https://example.com/rules.list")
        // The receiver is a value type: the saved settings the
        // hub holds are not mutated either.
        XCTAssertEqual(saved.mode, .proxy)
        XCTAssertTrue(saved.automatic)
    }

    // MARK: - P2-6: origin marking

    func testConnectionOriginReadBack() {
        XCTAssertEqual(
            HubConnectionOrigin.read(from: ["LilaShift.connectionOrigin": "unlockWizard"]),
            .unlockWizard)
        XCTAssertEqual(
            HubConnectionOrigin.read(from: ["LilaShift.connectionOrigin": "networkHub"]),
            .networkHub)
        // Absent or unrecognized: the network hub's own profile.
        XCTAssertEqual(HubConnectionOrigin.read(from: [:]), .networkHub)
        XCTAssertEqual(
            HubConnectionOrigin.read(from: ["LilaShift.connectionOrigin": "bogus"]),
            .networkHub)
        XCTAssertEqual(
            HubConnectionOrigin.read(from: ["LilaShift.connectionOrigin": 42]),
            .networkHub)
        XCTAssertEqual(HubConnectionOrigin.unlockWizard.rawValue, "unlockWizard")
    }

    // MARK: - Stability #3: DVT Info.plist bounded read

    func testAppendBoundedAccumulatesUpToLimit() throws {
        // appendBounded accumulates into the buffer in place
        // (inout, throws): under the limit the chunk lands,
        // crossing it throws and leaves the buffer untouched.
        var accumulated = Data("ab".utf8)
        try DVTIPAPackageInspector.appendBounded(&accumulated, Data("cd".utf8), limit: 10)
        XCTAssertEqual(accumulated, Data("abcd".utf8))

        var atLimit = Data("ab".utf8)
        try DVTIPAPackageInspector.appendBounded(&atLimit, Data("cd".utf8), limit: 4)
        XCTAssertEqual(atLimit, Data("abcd".utf8))

        var overLimit = Data("ab".utf8)
        XCTAssertThrowsError(
            try DVTIPAPackageInspector.appendBounded(&overLimit, Data("cd".utf8), limit: 3))
        XCTAssertEqual(overLimit, Data("ab".utf8),
                       "A refused chunk leaves the buffer untouched")
        var overByOne = Data("ab".utf8)
        XCTAssertThrowsError(
            try DVTIPAPackageInspector.appendBounded(&overByOne, Data("c".utf8), limit: 2))
        XCTAssertEqual(overByOne, Data("ab".utf8),
                       "A refused chunk leaves the buffer untouched")

        var empty = Data()
        try DVTIPAPackageInspector.appendBounded(&empty, Data(), limit: 0)
        XCTAssertEqual(empty, Data())
    }

    // MARK: - Stability #5: orphan sweep decisions

    func testOrphanedPendingDetection() {
        let cutoff = Date(timeIntervalSince1970: 1_000_000)
        let old = cutoff.addingTimeInterval(-60)
        let fresh = cutoff.addingTimeInterval(60)
        let pending = "/tmp/LilaShiftOTA/pending-abc.ipa"
        XCTAssertTrue(OTAStore.isOrphanedPending(
            path: pending, modified: old, referencedPaths: [], cutoff: cutoff))
        // Referenced by a checkpoint: kept at any age.
        XCTAssertFalse(OTAStore.isOrphanedPending(
            path: pending, modified: old, referencedPaths: [pending], cutoff: cutoff))
        // Younger than the cutoff: kept (may be mid-download).
        XCTAssertFalse(OTAStore.isOrphanedPending(
            path: pending, modified: fresh, referencedPaths: [], cutoff: cutoff))
        // Not a pending download at all: never the sweep's business.
        XCTAssertFalse(OTAStore.isOrphanedPending(
            path: "/tmp/LilaShiftOTA/LilaShift-6.2.2-60000036-full.ipa",
            modified: old, referencedPaths: [], cutoff: cutoff))
        XCTAssertFalse(OTAStore.isOrphanedPending(
            path: "/tmp/LilaShiftOTA/resume.dat",
            modified: old, referencedPaths: [], cutoff: cutoff))
    }

    func testVerifiedDirectoryLivesUnderInjectedBase() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("AuditBatch3-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = OTAStore(baseDirectory: base)
        XCTAssertEqual(store.verifiedDirectory, base.appendingPathComponent("Verified"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.verifiedDirectory.path))
    }

    // MARK: - Stability #10: PosterBoard extraction budget

    func testExtractionBudgetCountsEntriesAndBytes() {
        var budget = PosterBoardStore.ExtractionBudget(maxFiles: 2, maxBytes: 10)
        XCTAssertTrue(budget.beginEntry())
        XCTAssertTrue(budget.beginEntry())
        XCTAssertFalse(budget.beginEntry())
        XCTAssertEqual(budget.files, 3)

        var bytes = PosterBoardStore.ExtractionBudget(maxFiles: 100, maxBytes: 10)
        XCTAssertTrue(bytes.addBytes(6))
        XCTAssertTrue(bytes.addBytes(4))
        XCTAssertEqual(bytes.bytes, 10)
        XCTAssertFalse(bytes.addBytes(1))
    }
}
