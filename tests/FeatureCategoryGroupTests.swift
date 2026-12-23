// SPDX-License-Identifier: GPL-3.0-only
// Tests for the seven first-level feature groups (LilaShift
// 5.1.2 stages 3-5, task book §4.2): the groups partition the
// 128 catalog items exactly once, with the per-group counts the
// task book lists, and group G holds the seven help entries with
// honest (not faked) availability.
import XCTest

@testable import GestaltX

final class FeatureCategoryGroupTests: XCTestCase {

    // MARK: - Partition

    func testGroupsPartitionEveryCatalogItemExactlyOnce() {
        let all = FeatureCatalog.allItems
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
        XCTAssertEqual(FeatureCategoryGroup.locationDevice.items().count, 1)
        XCTAssertEqual(FeatureCategoryGroup.systemManagement.items().count, 36)
        XCTAssertEqual(FeatureCategoryGroup.personalization.items().count, 47)
        XCTAssertEqual(FeatureCategoryGroup.diagnosticsMonitoring.items().count, 21)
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
        XCTAssertEqual(group(of: "page.ipaAudit"), .dataSecurity)
        XCTAssertEqual(group(of: "page.fileBrowser"), .dataSecurity)
        XCTAssertEqual(group(of: "page.plistWorkspace"), .dataSecurity)
        XCTAssertEqual(group(of: "page.personalization"), .systemManagement)
        XCTAssertEqual(group(of: "page.sessionLog"), .diagnosticsMonitoring)
    }

    func testNoRelocItemExistsInAnyGroup() {
        // The MFi route retired in stage 2: no catalog item may
        // mention Reloc, and group B must hold DVT only.
        XCTAssertFalse(
            FeatureCatalog.allItems.contains { $0.id.lowercased().contains("reloc") })
        XCTAssertEqual(
            Set(FeatureCategoryGroup.locationDevice.items().map(\.id)),
            ["page.dvtLocation"])
    }

    // MARK: - Help entries (group G)

    func testHelpEntriesAreTheFiveEntriesInOrder() {
        // help.tutorial was removed with the in-app tutorials
        // (item 8): the only tutorial entry left in the app is
        // Profile -> website tutorial. help.faq was removed with
        // the question-mark icon purge: it had no destination and
        // only ever showed "Not implemented".
        XCTAssertEqual(
            HelpEntry.all.map(\.id),
            ["help.compatibility",
             "help.openSource", "help.licenses", "help.updates",
             "help.feedback"])
        for entry in HelpEntry.all {
            XCTAssertFalse(entry.title.isEmpty, "Missing title for \(entry.id)")
            XCTAssertFalse(entry.symbol.isEmpty, "Missing symbol for \(entry.id)")
        }
        XCTAssertEqual(Set(HelpEntry.all.map(\.id)).count, HelpEntry.all.count)
    }

    func testNoHelpEntryIsUnimplemented() {
        // The one destination-less entry (FAQ) was removed, so
        // every remaining help entry navigates somewhere real.
        for entry in HelpEntry.all {
            XCTAssertNotNil(entry.destination, "\(entry.id) must have a destination")
            XCTAssertEqual(entry.status, .available, "\(entry.id) must be available")
        }
    }

    func testImplementedHelpEntriesNavigateAndAreAvailable() {
        for entry in HelpEntry.all where entry.destination != nil {
            XCTAssertEqual(entry.status, .available, "\(entry.id) must be available")
        }
        XCTAssertEqual(HelpEntry.all[0].destination, .compatibility)
        XCTAssertEqual(HelpEntry.all[1].destination, .about)
        XCTAssertEqual(HelpEntry.all[2].destination, .license)
        XCTAssertEqual(HelpEntry.all[3].destination, .updatesChannel)
        XCTAssertEqual(HelpEntry.all[4].destination, .updatesChannel)
    }
}
