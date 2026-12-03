// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Value paths for the five Aurora tabs. The route ID remains the only
/// input to the existing destination renderer; no authorization lives here.
struct AuroraProductNavigation {
    var selectedTab: LilaCategory = .home
    private var trails: [LilaCategory: [AuroraCatalogRoute]] = [:]

    func trail(for tab: LilaCategory) -> [AuroraCatalogRoute] { trails[tab] ?? [] }

    mutating func replaceTrail(_ trail: [AuroraCatalogRoute], for tab: LilaCategory) {
        var canonical: [AuroraCatalogRoute] = []
        for route in trail {
            guard let feature = LilaFeatureRegistry.feature(id: route.featureID) else { break }
            let normalized = AuroraCatalogRoute(featureID: feature.id)
            if canonical.last != normalized { canonical.append(normalized) }
        }
        guard canonical != self.trail(for: tab) else { return }
        trails[tab] = canonical
    }

    /// External intake is deliberately limited to the existing protected
    /// hub. Reopen an existing route rather than using path length (which
    /// cannot distinguish a later visit to a different tool at that depth).
    mutating func openExternalNetwork(_ route: AuroraCatalogRoute) {
        guard LilaFeatureRegistry.canonicalID(route.featureID) == ExternalNetworkRoute.featureID else { return }
        selectedTab = .network
        let hub = AuroraCatalogRoute(featureID: ExternalNetworkRoute.featureID)
        var network = trail(for: .network)
        if let index = network.firstIndex(of: hub) {
            network = Array(network[...index])
        } else {
            network.append(hub)
        }
        replaceTrail(network, for: .network)
    }
}
