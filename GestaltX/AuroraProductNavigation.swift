// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Value paths for the five Aurora tabs. The route ID remains the only
/// input to the existing destination renderer; no authorization lives here.
struct AuroraProductNavigation {
    var selectedTab: LilaCategory = .home
    private(set) var networkRootRequest = 0
    private(set) var toolsRootRequest = 0
    private var trails: [LilaCategory: [AuroraCatalogRoute]] = [:]

    init(selectedTab: LilaCategory = .home) {
        self.selectedTab = selectedTab
    }

    mutating func selectCategory(_ category: LilaCategory) {
        guard selectedTab != category else { return }
        selectedTab = category
    }

    /// The explicit All Tools button is different from a normal tab switch:
    /// open a clean directory, without losing any other tab's navigation.
    mutating func openAllTools() {
        trails[.tools] = []
        toolsRootRequest &+= 1
        selectedTab = .tools
    }

    func trail(for tab: LilaCategory) -> [AuroraCatalogRoute] { trails[tab] ?? [] }

    /// A disappearing stack may finish after a tab switch. A reset also
    /// invalidates the old Tools stack even if Tools is selected again.
    mutating func replaceVisibleTrail(_ trail: [AuroraCatalogRoute], for tab: LilaCategory,
                                      toolsRequest: Int? = nil) {
        guard selectedTab == tab else { return }
        if tab == .tools, let toolsRequest, toolsRequest != toolsRootRequest { return }
        replaceTrail(trail, for: tab)
    }

    mutating func replaceTrail(_ trail: [AuroraCatalogRoute], for tab: LilaCategory) {
        guard tab != .network else { return } // The network tab owns its own native path.
        let current = self.trail(for: tab)
        var canonical: [AuroraCatalogRoute] = []
        for route in trail {
            guard let feature = LilaFeatureRegistry.feature(id: route.featureID),
                  feature.auroraDestination != .networkHub else {
                // An invalid entry cannot implicitly pop an existing trail.
                // A real back gesture still supplies a valid shorter path.
                guard canonical.starts(with: current) else { return }
                break
            }
            let normalized = AuroraCatalogRoute(featureID: feature.id,
                presetQuery: feature.id == "dash.presets" ? route.presetQuery : "")
            if let index = canonical.firstIndex(where: { $0.featureID == normalized.featureID }) {
                // Reopening an ancestor (including via an alias) returns
                // to the existing page instead of stacking a second copy.
                canonical.removeSubrange((index + 1)..<canonical.endIndex)
            } else {
                canonical.append(normalized)
            }
        }
        guard canonical != current else { return }
        trails[tab] = canonical
    }

    /// Valid Hub entries focus the same protected tab. A request is
    /// a pop-to-root signal, not a destination on a catalog stack.
    mutating func openExternalNetwork(_ route: AuroraCatalogRoute) {
        guard LilaFeatureRegistry.canonicalID(route.featureID) == ExternalNetworkRoute.featureID else { return }
        selectedTab = .network
        networkRootRequest &+= 1
    }
}
