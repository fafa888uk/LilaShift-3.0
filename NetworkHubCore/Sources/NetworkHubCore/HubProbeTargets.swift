// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A plain TCP latency sample only depends on host and port. Group the
/// transport work, not the nodes: each member keeps its own sample history.
public struct HubProbeTarget: Equatable, Sendable {
    public let host: String
    public let port: UInt16
    public private(set) var nodeIDs: [UUID]

    private struct Endpoint: Hashable {
        let host: String
        let port: UInt16
    }

    public static func group(_ nodes: [HubNode]) -> [Self] {
        var seen = Set<UUID>()
        var positions: [Endpoint: Int] = [:]
        var targets: [Self] = []
        for node in nodes where seen.insert(node.id).inserted {
            let endpoint = Endpoint(host: node.host.lowercased(), port: node.port)
            if let position = positions[endpoint] {
                targets[position].nodeIDs.append(node.id)
            } else {
                positions[endpoint] = targets.count
                // Keep the original transport hostname; only use the
                // lowercased spelling to recognize equivalent targets.
                targets.append(Self(host: node.host, port: node.port, nodeIDs: [node.id]))
            }
        }
        return targets
    }
}
