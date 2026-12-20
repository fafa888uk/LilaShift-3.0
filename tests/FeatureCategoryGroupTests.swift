// SPDX-License-Identifier: GPL-3.0-only
// Tests for the seven first-level feature groups (LilaShift
// 5.1.2 stages 3-5, task book §4.2): the groups partition the
// 91 catalog items exactly once, with the per-group counts the
// task book lists, and group G holds the seven help entries with
// honest (not faked) availability.
import XCTest

@testable import GestaltX

final class FeatureCategoryGroupTests: XCTestCase {

    // MARK: - Partition

    func testGroupsPartitionEveryCatalogItemExactlyOnce() {
        let all = FeatureCatalog.allItems
        XCTAssertEqual(all.count, 119)
        var seen: [String: FeatureCategoryGroup] = [:]
        for item in all {
            let group = FeatureCategoryGroup.group(for: item)
            XCTAssertNil(seen[item.id], "\(item.id) lands in two groups")
            seen[item.id] = group
        }
        XCTAssertEqual(seen.count, all.count)
        XCTAssertEqual(
            FeatureCategoryGroup.allCases.map { $0.items().count }.reduce(0, +),
            all.count,
            "The group counts must sum to the catalog size")
    }

    func testGroupCountsMatchTaskBook() {
        XCTAssertEqual(FeatureCategoryGroup.smartEnhancement.items().count, 14)
        XCTAssertEqual(FeatureCategoryGroup.locationDevice.items().count, 3)
        XCTAssertEqual(FeatureCategoryGroup.systemManagement.items().count, 31)
        XCTAssertEqual(FeatureCategoryGroup.personalization.items().count, 40)
        XCTAssertEqual(FeatureCategoryGroup.diagnosticsMonitoring.items().count, 20)
        XCTAssertEqual(FeatureCategoryGroup.dataSecurity.items().count, 9)
        XCTAssertEqual(FeatureCategoryGroup.aboutHelp.items().count, 0)
    }

    func testGroupsHaveLettersTitlesAndSymbols() {
        XCTAssertEqual(FeatureCategoryGroup.allCases.count, 7)
        XCTAssertEqual(
            Set(FeatureCategoryGroup.allCases.map(\.letter)),
            ["A", "B", "C", "D", "E", "F", "G"])
        for group in FeatureCategoryGroup.allCases {
            XCTAssertFalse(group.title.isEmpty, "Missing title for \(group)")
            XCTAssertFalse(group.symbol.isEmpty, "Missing symbol for \(group)")
        }
    }

    // MARK: - Per-id overrides

    private func group(of id: String) -> FeatureCategoryGroup? {
        guard let item = FeatureCatalog.allItems.first(where: { $0.id == id }) else {
            return nil
        }
        return FeatureCategoryGroup.group(for: item)
    }

    func testPerIdOverridesLandInTheirTaskBookGroups() {
        for id in ["regionCode", "wapi", "preset.esimRegion"] {
            guard let item = FeatureCatalog.allItems.first(where: { $0.id == id }) else {
                XCTFail("Missing catalog entry: \(id)")
                continue
            }
            let group: FeatureCategoryGroup = id == "preset.esimRegion" ? .smartEnhancement : .systemManagement
            XCTAssertEqual(FeatureCategoryGroup.group(for: item), group, id)
        }
        XCTAssertEqual(group(of: "page.deviceFingerprint"), .smartEnhancement)
        XCTAssertEqual(group(of: "page.dvtLocation"), .locationDevice)
        XCTAssertEqual(group(of: "page.devicePairingGuide"), .locationDevice)
        XCTAssertEqual(group(of: "modelNumber"), .locationDevice)
        XCTAssertEqual(group(of: "page.ipaAudit"), .dataSecurity)
        XCTAssertEqual(group(of: "page.fileBrowser"), .dataSecurity)
        XCTAssertEqual(group(of: "page.plistWorkspace"), .dataSecurity)
        XCTAssertEqual(group(of: "page.pairingFile"), .dataSecurity)
        XCTAssertEqual(group(of: "page.personalization"), .systemManagement)
        XCTAssertEqual(group(of: "page.sessionLog"), .diagnosticsMonitoring)
        XCTAssertEqual(group(of: "page.notificationSoundCaptureGuide"), .diagnosticsMonitoring)
        XCTAssertEqual(group(of: "page.walletCardSkin"), .personalization)
    }

    func testNoRelocItemExistsInAnyGroup() {
        // The MFi route retired in stage 2: no catalog item may
        // mention Reloc, and group B must hold DVT only.
        XCTAssertFalse(
            FeatureCatalog.allItems.contains { $0.id.lowercased().contains("reloc") })
        XCTAssertEqual(
            Set(FeatureCategoryGroup.locationDevice.items().map(\.id)),
            ["page.dvtLocation", "page.devicePairingGuide", "modelNumber"])
    }

    // MARK: - Help entries (group G)

    func testHelpEntriesAreTheSevenTaskBookEntriesInOrder() {
        XCTAssertEqual(
            HelpEntry.all.map(\.id),
            ["help.tutorial", "help.compatibility", "help.faq",
             "help.openSource", "help.licenses", "help.updates",
             "help.feedback"])
        for entry in HelpEntry.all {
            XCTAssertFalse(entry.title.isEmpty, "Missing title for \(entry.id)")
            XCTAssertFalse(entry.symbol.isEmpty, "Missing symbol for \(entry.id)")
        }
        XCTAssertEqual(Set(HelpEntry.all.map(\.id)).count, HelpEntry.all.count)
    }

    func testUnimplementedHelpEntriesDoNotNavigate() {
        // Tutorial and FAQ have no page: they show "Not
        // implemented" and must not navigate anywhere unrelated.
        let tutorial = HelpEntry.all[0]
        let faq = HelpEntry.all[2]
        XCTAssertNil(tutorial.destination)
        XCTAssertNil(faq.destination)
        XCTAssertEqual(tutorial.status, .notImplemented)
        XCTAssertEqual(faq.status, .notImplemented)
    }

    func testImplementedHelpEntriesNavigateAndAreAvailable() {
        for entry in HelpEntry.all where entry.destination != nil {
            XCTAssertEqual(entry.status, .available, "\(entry.id) must be available")
        }
        XCTAssertEqual(HelpEntry.all[1].destination, .compatibility)
        XCTAssertEqual(HelpEntry.all[3].destination, .about)
        XCTAssertEqual(HelpEntry.all[4].destination, .license)
        XCTAssertEqual(HelpEntry.all[5].destination, .updatesChannel)
        XCTAssertEqual(HelpEntry.all[6].destination, .updatesChannel)
    }
}
