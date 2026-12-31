// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum HubProbeFailure: String, Codable, Sendable {
    case timeout, dns, refused, unreachable, tls, other
}

public struct HubProbeSample: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var date = Date()
    public let milliseconds: Double?
    public let failure: HubProbeFailure?

    public init(milliseconds: Double?, failure: HubProbeFailure?) {
        self.milliseconds = milliseconds
        self.failure = failure
    }
}

public struct HubHTTPValidators: Codable, Equatable, Sendable {
    public let etag: String?
    public let lastModified: String?

    public init?(etag: String?, lastModified: String?) {
        self.etag = Self.safeHeader(etag)
        self.lastModified = Self.safeHeader(lastModified)
        guard self.etag != nil || self.lastModified != nil else { return nil }
    }

    private static func safeHeader(_ value: String?) -> String? {
        guard let value, (1...512).contains(value.utf8.count),
              value.utf8.allSatisfy({ (32...126).contains($0) }) else { return nil }
        return value
    }

    public var validated: Self? { Self(etag: etag, lastModified: lastModified) }
}

public struct HubSubscription: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var source: URL?
    /// Provenance stamp for the built-in free subscription: set only
    /// when the app itself seeded the record (or migrated a stored
    /// library written before the stamp existed). Optional so
    /// libraries written by older builds still decode; a missing
    /// stamp means "not proven". The TLS insecure exception keys
    /// off this stamp, never off the stored source string alone —
    /// an imported subscription that merely points at the same
    /// address is user-provided (audit R2-04).
    public var presetProvenance: Bool?
    public var hasPresetProvenance: Bool { presetProvenance == true }
    public var userAgent: String?
    public var enabled = true
    public var autoRefreshHours: Int?
    public var updated: Date?
    public var lastAttempt: Date?
    public var validators: HubHTTPValidators?
    public var quota = HubQuota(header: nil)
    public var nodes: [HubNode]

    public init(name: String, source: URL?, userAgent: String? = nil, nodes: [HubNode]) {
        self.name = name
        self.source = source
        self.userAgent = userAgent
        self.nodes = nodes
    }

    public mutating func apply(_ parsed: HubParsedSubscription, quota: HubQuota, at now: Date) {
        let previous = Dictionary(nodes.map { ($0.identity, $0) }, uniquingKeysWith: { first, _ in first })
        // Keep a provider's stable identity local to this subscription. Refresh
        // the configuration, not just its label, when a credential rotates.
        var byProvider: [UUID: HubNode] = [:]
        for node in nodes {
            if let uuid = node.sip008ServerID { byProvider[uuid] = node }
        }
        nodes = parsed.nodes.map { incoming in
            guard let uuid = incoming.sip008ServerID else {
                if let old = previous[incoming.identity], old.sip008ServerID == nil { return old }
                return incoming
            }
            guard let old = byProvider[uuid], old.scheme == incoming.scheme,
                  old.host.caseInsensitiveCompare(incoming.host) == .orderedSame,
                  old.port == incoming.port else { return incoming }
            var refreshed = incoming
            refreshed.id = old.id
            refreshed.customName = old.customName
            refreshed.group = old.group
            refreshed.favorite = old.favorite
            if incoming.configuration == old.configuration { refreshed.samples = old.samples }
            return refreshed
        }
        self.quota = quota
        updated = now
        lastAttempt = now
        // The built-in free subscription presents its nodes under the
        // uniform preset names on every fetch, whichever entry point
        // (refresh, edit-and-refetch, first seed) delivered them.
        if isPresetFreeSubscription { applyPresetDisplayNames() }
    }

    public func isDue(at now: Date) -> Bool {
        guard source != nil, enabled, let hours = autoRefreshHours, (1...168).contains(hours) else { return false }
        if let lastAttempt {
            if now.timeIntervalSince(lastAttempt) < 15 * 60 { return false }
            if updated.map({ $0 < lastAttempt }) == true { return true }
        }
        guard let updated else { return true }
        return now.timeIntervalSince(updated) >= Double(hours) * 3600
    }
}

public struct HubEvent: Codable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case imported, refreshed, refreshFailed, importsRejected, invalidReality, probeFinished, storageRestored
    }
    public var id = UUID()
    public var date = Date()
    public let kind: Kind
    public let count: Int?

    public init(_ kind: Kind, count: Int? = nil) {
        self.kind = kind
        self.count = count
    }
}

public struct HubLibrary: Codable, Sendable {
    public static let currentVersion = 1
    public static let maxSubscriptions = 100
    public static let maxStoredNodes = 15_000
    public static let maxStoredBytes = 32 * 1024 * 1024
    public var version = currentVersion
    public var subscriptions: [HubSubscription] = []
    public var events: [HubEvent] = []

    public init() {}

    public mutating func record(_ kind: HubEvent.Kind, count: Int? = nil) {
        events.append(HubEvent(kind, count: count))
        if events.count > 200 { events.removeFirst(events.count - 200) }
    }

    /// Reject malformed and oversized backups before publishing their state.
    public func validated() throws -> Self {
        guard version == Self.currentVersion else { throw HubError.unsupportedVersion }
        guard subscriptions.count <= Self.maxSubscriptions, events.count <= 200,
              subscriptions.reduce(0, { $0 + $1.nodes.count }) <= Self.maxStoredNodes else { throw HubError.tooLarge }
        guard Set(subscriptions.map(\.id)).count == subscriptions.count else { throw HubError.invalidBackup }
        var nodeIDs = Set<UUID>()
        var sources = Set<URL>()
        for subscription in subscriptions {
            guard subscription.name.count <= 100,
                  subscription.autoRefreshHours.map({ (1...168).contains($0) }) ?? true,
                  subscription.userAgent.map(Self.validUserAgent) ?? true,
                  subscription.validators.map({ $0.validated == $0 }) ?? true else { throw HubError.invalidBackup }
            if let url = subscription.source {
                guard try HubSubscriptionParser.subscriptionURL(url.absoluteString) == url,
                      sources.insert(url).inserted else { throw HubError.invalidBackup }
            }
            for node in subscription.nodes {
                guard nodeIDs.insert(node.id).inserted, node.port > 0,
                      HubSubscriptionParser.validHost(node.host), HubSubscriptionParser.schemes.contains(node.scheme),
                      node.name.count <= 180, (node.customName?.count ?? 0) <= 100, (node.group?.count ?? 0) <= 100,
                      node.configuration.utf8.count <= HubSubscriptionParser.byteLimit, node.samples.count <= 24,
                      node.samples.allSatisfy({ sample in
                          if let value = sample.milliseconds { return value.isFinite && value >= 0 && sample.failure == nil }
                          return sample.failure != nil
                      }) else { throw HubError.invalidBackup }
            }
        }
        return self
    }

    public static func validUserAgent(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 200 && text.utf8.allSatisfy { (32...126).contains($0) }
    }
}

public struct HubStability: Sendable {
    public let attempts: Int
    public let successRate: Double?
    public let median: Double?
    public let jitter: Double?

    public init(samples: [HubProbeSample]) {
        attempts = samples.count
        let values = samples.compactMap(\.milliseconds)
        successRate = samples.isEmpty ? nil : Double(values.count) / Double(samples.count)
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.isEmpty {
            median = nil
        } else if sorted.count.isMultiple(of: 2) {
            median = (sorted[middle - 1] + sorted[middle]) / 2
        } else {
            median = sorted[middle]
        }
        let deltas = zip(values, values.dropFirst()).map { abs($0 - $1) }
        jitter = deltas.isEmpty ? nil : deltas.reduce(0, +) / Double(deltas.count)
    }
}
