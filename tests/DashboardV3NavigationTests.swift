// SPDX-License-Identifier: GPL-3.0-only
//
// DashboardV3NavigationTests.swift — navigation / reachability
// tests for the home and the unified feature catalog
// (Phase H, gap 7). A data test: no UI is needed, because
// reachability is a property of the section and catalog tables.
//
// What is proven here (and NOT already covered elsewhere):
//   - Every dashboard destination is reached from the home:
//     by a home section, or — Stage 14 — by one of the four
//     preset-group tiles in the common-features section. The
//     Siri AI Mode and eSIM & region pages have no home section
//     of their own (the home keeps its ten sections); they are
//     reached from their group tiles and from the catalog, so
//     they are not orphans — the test asserts exactly that.
//   - Every one of the 91 catalog items is reachable: it has a
//     non-empty id, names and symbol, and a destination that is
//     a real dashboard destination.
//   - Every dashboard destination is reached by at least one
//     catalog item.
//   - Every preset item's destination matches the staging-page
//     rule for its PresetEntry (`FeatureCatalog.destination`),
//     so the catalog never sends a preset to a page where it
//     cannot be staged.
//   - The home sections, the group tiles and the catalog agree
//     on the destinations: the sections reach nine destinations,
//     the group tiles add the remaining two (Siri AI Mode,
//     eSIM & region), and together with the catalog they reach
//     exactly the ten dashboard destinations, so no
//     destination is reachable from one surface but missing
//     from the other.
import XCTest

@testable import GestaltX

final class DashboardV3NavigationTests: XCTestCase {
    func testNamedCatalogToolsResolveToDistinctAuroraLeaves() {
        for item in FeatureCatalog.pageItems {
            let destination = AuroraDestination.resolve(item.id)
            XCTAssertNotNil(destination, item.id)
            if case .dashboard? = destination { XCTFail("Named tool opens an overview: \(item.id)") }
        }
        let ids = FeatureCatalog.pageItems.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        // The charts shortcut intentionally shares Resource Monitor. Do not
        // silently allow any other pair of named pages to acquire one leaf.
        let groups = Dictionary(grouping: ids) { AuroraDestination.resolve($0)?.identifier ?? "" }
        let shared = groups.values.filter { $0.count > 1 }.map { $0.sorted() }
        XCTAssertEqual(shared, [["page.liveCharts", "page.resourceMonitor"]])
        XCTAssertEqual(AuroraDestination.resolve("page.liveCharts"), .official(.resourceMonitor))
        let canonical = Set(ids.map(LilaFeatureRegistry.canonicalID))
        XCTAssertEqual(canonical.count, ids.count - 1)
        XCTAssertEqual(groups.count, canonical.count)
    }

    @MainActor
    func testAuroraOnlyHandoffRetainsOwnedShareAndFileRoutes() throws {
        let scheme = SharedAppGroups.hostURLScheme
        let identity = SharedAppGroups.hostBundleIdentifier
        let links: [(String, AuroraDocumentURL)] = [
            ("share", .sharedInbox), ("share?from=\(identity)", .sharedInbox),
            ("network-share", .protectedNetwork), ("", .dvtReturn)
        ]
        for (suffix, expected) in links {
            let url = try XCTUnwrap(URL(string: "\(scheme)://\(suffix)"))
            XCTAssertEqual(AuroraDocumentURL.resolve(url), expected)
        }
        XCTAssertEqual(AuroraDocumentURL.resolve(URL(fileURLWithPath: "/tmp/fixture.plist")), .file)
        for suffix in ["somewhere", "share/path", "share?from=unrelated", "network-share?token=fixture"] {
            let url = try XCTUnwrap(URL(string: "\(scheme)://\(suffix)"))
            XCTAssertNil(AuroraDocumentURL.resolve(url), suffix)
        }
    }

    func testExternalNetworkRoutesCannotCarryCredentialsOrBypassTheCanonicalHub() throws {
        let scheme = SharedAppGroups.hostURLScheme
        XCTAssertTrue(ExternalNetworkRoute.recognizesShareURL(try XCTUnwrap(URL(string: "\(scheme)://network-share"))))
        for value in ["https://network-share", "\(scheme)://network-share?token=fixture",
                      "\(scheme)://name@network-share", "\(scheme)://network-share/nodes"] {
            XCTAssertFalse(ExternalNetworkRoute.recognizesShareURL(try XCTUnwrap(URL(string: value))))
        }
        XCTAssertFalse(ExternalNetworkRoute.recognizesShortcut("extra.networkHub"))
        XCTAssertTrue(ExternalNetworkRoute.recognizesShortcut(UUID().uuidString))
        XCTAssertEqual(AuroraDestination.resolve(ExternalNetworkRoute.featureID), .networkHub)
    }

    func testHubEntriesSelectOneRootWithoutPushingOntoOtherTabs() {
        let hub = AuroraCatalogRoute(featureID: ExternalNetworkRoute.featureID)
        let probe = AuroraCatalogRoute(featureID: "page.networkProbe")
        let tools = AuroraCatalogRoute(featureID: "page.ipaAudit")
        var navigation = AuroraProductNavigation()
        navigation.replaceTrail([tools], for: .tools)
        navigation.replaceTrail([probe, hub], for: .network)
        XCTAssertEqual(navigation.trail(for: .network), [])
        navigation.selectedTab = .studio
        navigation.openExternalNetwork(probe)
        XCTAssertEqual(navigation.selectedTab, .studio)
        XCTAssertEqual(navigation.networkRootRequest, 0)
        navigation.openExternalNetwork(hub)
        navigation.openExternalNetwork(.init(featureID: "extra.nodeSubscription"))
        XCTAssertEqual(navigation.selectedTab, .network)
        XCTAssertEqual(navigation.networkRootRequest, 2)
        XCTAssertEqual(navigation.trail(for: .network), [])
        XCTAssertEqual(navigation.trail(for: .tools), [tools])
    }

    func testRapidAliasReentryReturnsToOneExistingPageAndSupportsBack() {
        var navigation = AuroraProductNavigation()
        navigation.selectCategory(.tools)
        let backups = AuroraCatalogRoute(featureID: "page.backups")
        let alias = AuroraCatalogRoute(featureID: "classic.backups")
        let audit = AuroraCatalogRoute(featureID: "page.ipaAudit")
        for _ in 0..<50 {
            navigation.replaceVisibleTrail([alias, backups, audit, audit], for: .tools)
            XCTAssertEqual(navigation.trail(for: .tools), [backups, audit])
            navigation.replaceVisibleTrail([backups, audit, alias], for: .tools)
            XCTAssertEqual(navigation.trail(for: .tools), [backups])
        }
        navigation.replaceVisibleTrail([], for: .tools)
        XCTAssertEqual(navigation.trail(for: .tools), [])
        XCTAssertEqual(navigation.selectedTab, .tools)
        XCTAssertEqual(navigation.networkRootRequest, 0)
    }

    func testDelayedAndInvalidPathWritesCannotPopAnotherTabOrRedirect() {
        var navigation = AuroraProductNavigation()
        let backups = AuroraCatalogRoute(featureID: "page.backups")
        let audit = AuroraCatalogRoute(featureID: "page.ipaAudit")
        let hub = AuroraCatalogRoute(featureID: ExternalNetworkRoute.featureID)
        let unknown = AuroraCatalogRoute(featureID: "invalid.test.route")
        let original = [backups, audit]
        navigation.selectCategory(.tools)
        navigation.replaceVisibleTrail(original, for: .tools)
        for invalid in [unknown, hub, AuroraCatalogRoute(featureID: "extra.nodeSubscription")] {
            navigation.replaceVisibleTrail([invalid], for: .tools)
            navigation.replaceVisibleTrail([backups, invalid], for: .tools)
            XCTAssertEqual(navigation.trail(for: .tools), original)
            XCTAssertEqual(navigation.selectedTab, .tools)
        }
        navigation.openExternalNetwork(hub)
        navigation.replaceVisibleTrail([], for: .tools)
        navigation.replaceVisibleTrail([audit], for: .tools)
        navigation.replaceVisibleTrail([backups], for: .network)
        navigation.openExternalNetwork(unknown)
        XCTAssertEqual(navigation.selectedTab, .network)
        XCTAssertEqual(navigation.networkRootRequest, 1)
        XCTAssertEqual(navigation.trail(for: .network), [])
        XCTAssertEqual(navigation.trail(for: .tools), original)
        navigation.selectCategory(.tools)
        navigation.replaceVisibleTrail([backups], for: .tools)
        XCTAssertEqual(navigation.trail(for: .tools), [backups])
    }

    func testNetworkShortcutReplayDoesNotOverrideALaterTabChoice() throws {
        var delivery = AuroraNetworkShortcutDelivery()
        var navigation = AuroraProductNavigation()
        let token = "1D92C634-7B72-4A06-BA15-144F11119CD7"
        navigation.openExternalNetwork(try XCTUnwrap(delivery.consume(token)))
        XCTAssertEqual(navigation.selectedTab, .network)
        navigation.selectCategory(.studio)
        for duplicate in ["", "extra.networkHub", token, token.lowercased()] {
            if let route = delivery.consume(duplicate) { navigation.openExternalNetwork(route) }
            XCTAssertEqual(navigation.selectedTab, .studio)
            XCTAssertEqual(navigation.networkRootRequest, 1)
        }
        navigation.openExternalNetwork(try XCTUnwrap(delivery.consume(UUID().uuidString)))
        XCTAssertEqual(navigation.selectedTab, .network)
        XCTAssertEqual(navigation.networkRootRequest, 2)
    }

    func testExplicitAllToolsResetsOnlyTheDirectory() {
        var state = AuroraProductNavigation()
        let backup = AuroraCatalogRoute(featureID: "page.backups")
        state.replaceTrail([backup], for: .tools)
        state.replaceTrail([backup], for: .profile)
        state.selectCategory(.tools)
        XCTAssertEqual(state.trail(for: .tools), [backup])
        XCTAssertEqual(state.toolsRootRequest, 0)
        state.selectCategory(.home)
        state.openAllTools()
        XCTAssertEqual(state.selectedTab, .tools)
        XCTAssertEqual(state.toolsRootRequest, 1)
        XCTAssertTrue(state.trail(for: .tools).isEmpty)
        XCTAssertEqual(state.trail(for: .profile), [backup])
        XCTAssertEqual(state.networkRootRequest, 0)
    }

    func testEveryHomeAndToolLinkUsesItsCanonicalStackAndPopsOnce() {
        for tab in [LilaCategory.home, .tools] {
            var navigation = AuroraProductNavigation(selectedTab: tab)
            for feature in LilaFeatureRegistry.all {
                let route = AuroraCatalogRoute(featureID: feature.id)
                let canonical = AuroraCatalogRoute(featureID: LilaFeatureRegistry.canonicalID(feature.id))
                if feature.auroraDestination == .networkHub {
                    navigation.openExternalNetwork(route)
                    XCTAssertEqual(navigation.selectedTab, .network)
                    XCTAssertTrue(navigation.trail(for: .network).isEmpty)
                    navigation.selectCategory(tab)
                } else {
                    navigation.replaceVisibleTrail([route, canonical], for: tab)
                    XCTAssertEqual(navigation.trail(for: tab), [canonical], feature.id)
                    XCTAssertEqual(navigation.selectedTab, tab)
                    navigation.replaceVisibleTrail([], for: tab)
                }
                XCTAssertTrue(navigation.trail(for: tab).isEmpty)
            }
        }
    }

    func testOldDirectoryCallbacksCannotReopenOrPopAfterAllToolsReset() {
        var state = AuroraProductNavigation(selectedTab: .tools)
        let first = state.toolsRootRequest
        let route = AuroraCatalogRoute(featureID: "page.personalization")
        state.replaceVisibleTrail([route], for: .tools, toolsRequest: first)
        state.selectCategory(.home)
        state.openAllTools()
        state.replaceVisibleTrail([route], for: .tools, toolsRequest: first)
        XCTAssertTrue(state.trail(for: .tools).isEmpty)
        let current = state.toolsRootRequest
        state.replaceVisibleTrail([route], for: .tools, toolsRequest: current)
        state.replaceVisibleTrail([], for: .tools, toolsRequest: first)
        XCTAssertEqual(state.trail(for: .tools), [route])
        state.replaceVisibleTrail([], for: .tools, toolsRequest: current)
        XCTAssertTrue(state.trail(for: .tools).isEmpty)
    }

    func testFiftyTabCyclesPreserveSelectionAndSeparateTheCatalogPaths() {
        var navigation = AuroraProductNavigation()
        let tool = AuroraCatalogRoute(featureID: "page.ipaAudit")
        let hub = AuroraCatalogRoute(featureID: ExternalNetworkRoute.featureID)
        navigation.replaceTrail([tool, tool, hub], for: .tools)
        for round in 1...50 {
            navigation.openExternalNetwork(hub)
            XCTAssertEqual(navigation.selectedTab, .network)
            XCTAssertEqual(navigation.networkRootRequest, round)
            for tab in [LilaCategory.home, .tools, .network, .studio, .profile] {
                navigation.selectedTab = tab
                XCTAssertEqual(navigation.selectedTab, tab)
                XCTAssertEqual(navigation.trail(for: tab), tab == .tools ? [tool] : [])
            }
        }
        navigation.replaceTrail([], for: .tools)
        XCTAssertEqual(navigation.trail(for: .tools), [])
    }

    /// The destinations the four preset-group tiles open from the
    /// home's common-features section (the no-favorites tiles, or
    /// the favorites the user chose — either way the tiles navigate
    /// by `FeatureCatalogItem.destination`).
    private var groupTileDestinations: Set<DashboardV3Destination> {
        Set(FeatureCatalog.presetItems
            .filter { PresetCatalog.entry(for: $0.id)?.kind == .group }
            .map(\.destination))
    }

    func testEveryDestinationIsReachedFromTheHome() {
        let sectionDestinations = Set(HomeSectionID.allCases.compactMap(\.destination))
        for destination in DashboardV3Destination.allCases {
            XCTAssertTrue(
                sectionDestinations.contains(destination)
                    || groupTileDestinations.contains(destination),
                "No home section or group tile opens \(destination.rawValue)")
        }
        XCTAssertEqual(
            groupTileDestinations,
            [.unlock, .aiOnly, .siriAIMode, .esimRegion],
            "The four preset-group tiles must open the four unlock-family pages")
    }

    func testEveryCatalogItemIsReachable() {
        for item in FeatureCatalog.allItems {
            XCTAssertFalse(item.id.isEmpty, "Catalog item has an empty id")
            XCTAssertFalse(item.chineseName.isEmpty, "Missing name for \(item.id)")
            XCTAssertFalse(item.englishTitle.isEmpty, "Missing English title for \(item.id)")
            XCTAssertFalse(item.chineseDescription.isEmpty, "Missing description for \(item.id)")
            XCTAssertFalse(item.symbol.isEmpty, "Missing symbol for \(item.id)")
            XCTAssertTrue(
                DashboardV3Destination.allCases.contains(item.destination),
                "\(item.id) points at an unknown destination")
            if item.kind == .preset {
                XCTAssertEqual(item.presetFeatureID, item.id)
                XCTAssertNotNil(item.riskLevel, "Preset item \(item.id) has no risk level")
            } else {
                XCTAssertNil(item.presetFeatureID)
                XCTAssertNil(item.riskLevel, "Page item \(item.id) must not carry a risk level")
            }
        }
        XCTAssertEqual(
            Set(FeatureCatalog.allItems.map(\.id)).count,
            FeatureCatalog.allItems.count,
            "Duplicate catalog ids would make one item unreachable")
    }

    func testEveryDestinationIsReachedByAtLeastOneCatalogItem() {
        for destination in DashboardV3Destination.allCases {
            let items = FeatureCatalog.allItems.filter { $0.destination == destination }
            XCTAssertFalse(
                items.isEmpty,
                "No catalog item opens \(destination.rawValue)")
        }
    }

    func testPresetItemDestinationsMatchTheStagingPageRule() {
        for item in FeatureCatalog.presetItems {
            guard let entry = PresetCatalog.entry(for: item.id) else {
                XCTFail("Preset item \(item.id) has no PresetEntry")
                continue
            }
            XCTAssertEqual(
                item.destination,
                FeatureCatalog.destination(for: entry),
                "\(item.id) points at \(item.destination.rawValue) but its entry stages on \(FeatureCatalog.destination(for: entry).rawValue)")
            XCTAssertEqual(
                item.category,
                FeatureCatalog.category(for: entry),
                "\(item.id) has category \(item.category.rawValue) but its entry maps to \(FeatureCatalog.category(for: entry).rawValue)")
        }
    }

    func testHomeSectionsGroupTilesAndCatalogAgreeOnDestinations() {
        let sectionDestinations = Set(HomeSectionID.allCases.compactMap(\.destination))
        let catalogDestinations = Set(FeatureCatalog.allItems.map(\.destination))
        // Eight destinations have a home section; the other two
        // (Siri AI Mode, eSIM & region) are reached from the group
        // tiles instead — see testEveryDestinationIsReachedFromTheHome.
        // (The former ninth, Reloc .virtualLocation, retired in
        // 5.1.2 stage 2.)
        XCTAssertEqual(
            sectionDestinations,
            [.unlock, .aiOnly, .diagnostics, .restore, .presets, .advanced, .officialTools, .dvtLocation])
        XCTAssertEqual(catalogDestinations, Set(DashboardV3Destination.allCases))
        XCTAssertEqual(sectionDestinations.union(groupTileDestinations), catalogDestinations)
    }
}
