// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct HubNodeQuery: Equatable, Hashable, Sendable {
    public enum Sort: String, Hashable, Sendable {
        case name, latency
        case protocolName = "protocol"
    }

    public let text: String
    public let favoritesOnly: Bool
    public let reachableOnly: Bool
    public let group: String
    public let sort: Sort

    public init(text: String = "", favoritesOnly: Bool = false, reachableOnly: Bool = false,
                group: String = "", sort: Sort = .name) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.favoritesOnly = favoritesOnly
        self.reachableOnly = reachableOnly
        self.group = group
        self.sort = sort
    }
}

/// View-independent input/output contract for the Network Hub node list.
public struct HubNodeListProjection: Sendable {
    public let nodes: [HubNode]
    public let groups: [String]

    public static func build(subscriptions: [HubSubscription], query: HubNodeQuery) throws -> Self {
        var rows: [HubNode] = []
        var groups = Set<String>()
        for source in subscriptions where source.enabled {
            for node in source.nodes {
                try Task.checkCancellation()
                if let group = node.group { groups.insert(group) }
                guard !query.favoritesOnly || node.favorite,
                      !query.reachableOnly || node.samples.last?.milliseconds != nil,
                      query.group.isEmpty || query.group == node.group,
                      query.text.isEmpty || node.displayName.localizedCaseInsensitiveContains(query.text)
                        || node.scheme.localizedCaseInsensitiveContains(query.text)
                        || node.host.localizedCaseInsensitiveContains(query.text) else { continue }
                rows.append(node)
            }
        }
        try rows.sort { lhs, rhs in
            try Task.checkCancellation()
            switch query.sort {
            case .latency:
                let left = lhs.samples.last?.milliseconds ?? .infinity
                let right = rhs.samples.last?.milliseconds ?? .infinity
                if left != right { return left < right }
            case .protocolName:
                if lhs.scheme != rhs.scheme { return lhs.scheme < rhs.scheme }
            case .name:
                break
            }
            let order = lhs.displayName.localizedStandardCompare(rhs.displayName)
            // Swift's sort is stable; equal names keep library order.
            return order == .orderedAscending
        }
        return Self(nodes: rows, groups: groups.sorted())
    }
}
