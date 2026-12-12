// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Value paths for the five Aurora tabs. The route ID remains the only
/// input to the existing destination renderer; no authorization lives here.
struct AuroraProductNavigation {
    var selectedTab: LilaCategory = .home
    private(set) var networkRootRequest = 0
    private var trails: [LilaCategory: [AuroraCatalogRoute]] = [:]

    mutating func selectCategory(_ category: LilaCategory) {
        guard selectedTab != category else { return }
        selectedTab = category
    }

    func trail(for tab: LilaCategory) -> [AuroraCatalogRoute] { trails[tab] ?? [] }

    mutating func replaceTrail(_ trail: [AuroraCatalogRoute], for tab: LilaCategory) {
        guard tab != .network else { return } // The network tab owns its own native path.
        var canonical: [AuroraCatalogRoute] = []
        for route in trail {
            guard let feature = LilaFeatureRegistry.feature(id: route.featureID) else { break }
            guard feature.auroraDestination != .networkHub else { break }
            let normalized = AuroraCatalogRoute(featureID: feature.id)
            if canonical.last != normalized { canonical.append(normalized) }
        }
        guard canonical != self.trail(for: tab) else { return }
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
