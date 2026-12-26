// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Smart pick over the nodes that already carry probe samples: the
/// recommendation behind the node list's "recommended node" card.
/// Only measured evidence counts — a node with no successful sample
/// is never recommended, and a node whose recent history mostly
/// failed is skipped while any steadier node exists. Ranking is by
/// median TCP connect time (robust against one lucky sample), then
/// the latest latency, then display name for a stable answer.
public struct HubNodeRecommendation: Sendable {
    public let node: HubNode
    public let medianMilliseconds: Double
    public let latestMilliseconds: Double
    public let successRate: Double
    public let lastTestedAt: Date?

    /// Nodes below this success rate are only recommended when no
    /// node clears it: half of the recorded attempts failing is not
    /// a healthy recommendation while an alternative exists.
    public static let preferredSuccessRate = 0.5

    public static func recommend(nodes: [HubNode]) -> Self? {
        var scored: [(node: HubNode, stability: HubStability, median: Double, latest: Double, rate: Double)] = []
        for node in nodes {
            let stability = HubStability(samples: node.samples)
            guard let median = stability.median, let latest = node.currentTCPLatency,
                  let rate = stability.successRate else { continue }
            scored.append((node, stability, median, latest, rate))
        }
        guard !scored.isEmpty else { return nil }
        let preferred = scored.filter { $0.rate >= preferredSuccessRate }
        let pool = preferred.isEmpty ? scored : preferred
        let best = pool.min { lhs, rhs in
            if lhs.median != rhs.median { return lhs.median < rhs.median }
            if lhs.latest != rhs.latest { return lhs.latest < rhs.latest }
            if lhs.rate != rhs.rate { return lhs.rate > rhs.rate }
            return lhs.node.displayName.localizedStandardCompare(rhs.node.displayName) == .orderedAscending
        }
        guard let best else { return nil }
        return Self(node: best.node, medianMilliseconds: best.median,
                    latestMilliseconds: best.latest, successRate: best.rate,
                    lastTestedAt: best.stability.lastTestedAt)
    }
}
