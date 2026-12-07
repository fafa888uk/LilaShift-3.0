// SPDX-License-Identifier: GPL-3.0-only
// LilaShift landing page ordering and compatibility migration tests.
import XCTest
@testable import GestaltX

final class DashboardV3Tests: XCTestCase {
    func testDefaultOrderingIncludesAllSections() {
        XCTAssertEqual(DashboardV3Destination.resolvedOrder(""), DashboardV3Destination.allCases)
    }

    func testRestoreDestinationIsNotTitledBackups() {
        // The restore hub and the configuration Backups page are
        // different pages; sharing the "Backups" title put two
        // identically named rows on the profile page. "Backups"
        // belongs to the backups page alone, and the restore hub
        // takes its own name (its subtitle: "Restore pre-unlock
        // state"). The "Restore" key already exists in
        // Localizable.xcstrings and is reused as-is.
        XCTAssertEqual(DashboardV3Destination.restore.title, L("Restore"))
        XCTAssertNotEqual(DashboardV3Destination.restore.title, L("Backups"))
    }

    func testCustomOrderingSurvivesReload() {
        // Merge (LilaShift 5.0.0): nine destinations; Reloc
        // port: ten; DVT port (5.1.0): eleven — then the Reloc
        // MFi route retired (5.1.2 stage 2), back to ten. The
        // stored order must cover all of them for the
        // round-trip to be exact.
        let desired: [DashboardV3Destination] = [
            .esimRegion, .unlock, .aiOnly, .advanced,
            .siriAIMode, .diagnostics, .restore, .presets,
            .officialTools, .dvtLocation,
        ]
        XCTAssertEqual(desired.count, DashboardV3Destination.allCases.count)
        let stored = desired.map(\.rawValue).joined(separator: ",")
        XCTAssertEqual(DashboardV3Destination.resolvedOrder(stored), desired)
    }

    func testUnknownAndDuplicateIdentifiersAreIgnored() {
        let order = DashboardV3Destination.resolvedOrder("restore,invalid,restore,unlock")
        XCTAssertEqual(order.count, DashboardV3Destination.allCases.count)
        XCTAssertEqual(Array(order.prefix(2)), [.restore, .unlock])
        XCTAssertEqual(Set(order).count, order.count)
    }

    func testOlderOrderAutomaticallyReceivesNewSections() {
        let order = DashboardV3Destination.resolvedOrder("unlock,diagnostics")
        XCTAssertEqual(order.count, DashboardV3Destination.allCases.count)
        XCTAssertEqual(Array(order.prefix(2)), [.unlock, .diagnostics])
    }

    func testRelocEntryIsRetired() {
        // 5.1.2 stage 2: the Reloc MFi route is gone. A stored
        // order from an older build that still names it must
        // resolve to nothing (unknown raw values are ignored),
        // the catalog must hold no Reloc page, and DVT must
        // remain the only virtual-location destination.
        XCTAssertNil(DashboardV3Destination(rawValue: "virtualLocation"))
        let order = DashboardV3Destination.resolvedOrder("unlock,virtualLocation,dvtLocation")
        // fix26: resolvedOrder returns the FULL destination list —
        // unknown raw values are dropped and the destinations the
        // stored order omits are appended (its contract, see
        // testCustomOrderingSurvivesReload and
        // testUnknownAndDuplicateIdentifiersAreIgnored) — so the
        // order is ten long, not two. What this test owns is the
        // head: virtualLocation ignored, unlock then dvtLocation.
        XCTAssertEqual(order.count, DashboardV3Destination.allCases.count)
        XCTAssertEqual(Array(order.prefix(2)), [.unlock, .dvtLocation])
        XCTAssertFalse(FeatureCatalog.allItems.contains { $0.id == "page.virtualLocation" })
        XCTAssertTrue(FeatureCatalog.allItems.contains { $0.id == "page.dvtLocation" })
        XCTAssertFalse(HomeSectionID.allCases.contains { $0.rawValue == "virtualLocation" })
        XCTAssertEqual(HomeSectionID.dvtLocation.destination, .dvtLocation)
    }
}
