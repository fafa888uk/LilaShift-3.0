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
        try Task.checkCancellation()
        var rows: [HubNode] = []
        var groups = Set<String>()
        var seen = Set<UUID>()
        // Avoid growing a table repeatedly during a full refresh. Filtered results
        // can be small, so do not reserve the full library for every keystroke.
        var capacity = 0
        for item in subscriptions where item.enabled {
            try Task.checkCancellation()
            capacity += min(item.nodes.count, HubLibrary.maxStoredNodes - capacity)
            if capacity == HubLibrary.maxStoredNodes { break }
        }
        seen.reserveCapacity(capacity)
        if query.text.isEmpty && query.group.isEmpty && !query.favoritesOnly && !query.reachableOnly {
            rows.reserveCapacity(capacity)
        }
        for source in subscriptions where source.enabled {
            for node in source.nodes {
                try Task.checkCancellation()
                // Valid libraries already require unique IDs. Preserve the first row (also
                // the one found by node detail) if an in-memory snapshot contains duplicates.
                guard seen.insert(node.id).inserted else { continue }
                if let group = node.group, !group.isEmpty { groups.insert(group) }
                guard !query.favoritesOnly || node.favorite,
                      !query.reachableOnly || node.currentTCPLatency != nil,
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
                let left = lhs.currentTCPLatency ?? .infinity
                let right = rhs.currentTCPLatency ?? .infinity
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
        let orderedGroups = groups.sorted()
        try Task.checkCancellation()
        return Self(nodes: rows, groups: orderedGroups)
    }
}

extension HubNode {
    /// Invalid in-memory samples are treated as unavailable without changing stored history.
    public var currentTCPLatency: Double? {
        guard let sample = samples.last, sample.failure == nil,
              let value = sample.milliseconds, value.isFinite, value >= 0 else { return nil }
        return value
    }
}

/// Publication state for one list presentation. Task identity selects the snapshot;
/// the ticket distinguishes successive executions even when their identities match.
public struct HubNodeProjectionSession: Sendable {
    public struct Identity: Hashable, Sendable {
        public let query: HubNodeQuery
        public let revision: UInt64

        public init(query: HubNodeQuery, revision: UInt64) {
            self.query = query
            self.revision = revision
        }
    }

    public struct Ticket: Equatable, Sendable {
        fileprivate let identity: Identity
        fileprivate let nonce: UUID
    }

    public enum Phase: Sendable {
        case loading, ready(HubNodeListProjection), failed
    }

    private var active: Ticket?
    private var published: (identity: Identity, phase: Phase)?

    public init() {}

    public mutating func begin(_ identity: Identity) -> Ticket {
        let ticket = Ticket(identity: identity, nonce: UUID())
        active = ticket
        published = nil
        return ticket
    }

    @discardableResult
    public mutating func finish(_ result: Phase, ticket: Ticket, current: Identity) -> Bool {
        guard !Task.isCancelled, active == ticket, ticket.identity == current else { return false }
        active = nil
        published = (current, result)
        return true
    }

    public func phase(for identity: Identity) -> Phase {
        guard let published, published.identity == identity else { return .loading }
        return published.phase
    }

    public mutating func invalidate() {
        active = nil
        published = nil
    }
}
