// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The full set of choices behind one tunnel connection. Persisting this
/// (instead of view-local state) is what lets a node switch change only
/// the node while keeping mode, DNS, rule sources and automatic
/// selection, and lets the screen show the real configuration after
/// leaving and re-entering or relaunching while still connected.
/// Custom rules and DNS filter lists persist separately as before.
public struct HubTunnelSessionSettings: Codable, Equatable, Sendable {
    public var mode: HubTunnelMode
    public var nodeID: UUID?
    public var dns: HubTunnelDNS
    public var directDNS: HubTunnelDNSProvider
    public var proxyDNS: HubTunnelDNSProvider
    public var automatic: Bool
    public var candidateIDs: [UUID]
    public var ruleSources: String

    public init(
        mode: HubTunnelMode = .rules, nodeID: UUID? = nil, dns: HubTunnelDNS = .https,
        directDNS: HubTunnelDNSProvider = .ali, proxyDNS: HubTunnelDNSProvider = .cloudflare,
        automatic: Bool = false, candidateIDs: [UUID] = [], ruleSources: String = ""
    ) {
        self.mode = mode
        self.nodeID = nodeID
        self.dns = dns
        self.directDNS = directDNS
        self.proxyDNS = proxyDNS
        self.automatic = automatic
        self.candidateIDs = candidateIDs
        self.ruleSources = ruleSources
    }

    /// Global direct has no node to switch; offering a node switch there
    /// would reconnect with a configuration that ignores the choice.
    public var allowsNodeSwitch: Bool { mode != .direct }

    public var hasValidSelection: Bool {
        if mode == .direct { return true }
        if automatic {
            return (2...8).contains(candidateIDs.count)
                && Set(candidateIDs).count == candidateIDs.count
        }
        return nodeID != nil
    }

    /// Switch to one node, preserving every other connection choice.
    public func replacingNode(_ id: UUID) -> Self {
        var copy = self
        copy.nodeID = id
        copy.automatic = false
        copy.candidateIDs = []
        return copy
    }

    /// Switch mode and node, preserving every other connection
    /// choice — DNS transport, direct/proxy DNS providers and
    /// rule sources included. The unlock wizard connects through
    /// this: it needs rules mode on one chosen node, but it must
    /// never reset what the user saved on the Network page back
    /// to defaults, which is what building a fresh settings
    /// value did (audit P2-5). `start` remembers the settings it
    /// connects with, so a default-built value silently became
    /// the user's saved configuration.
    public func replacingModeAndNode(_ mode: HubTunnelMode, _ nodeID: UUID?) -> Self {
        var copy = self
        copy.mode = mode
        copy.nodeID = nodeID
        copy.automatic = false
        copy.candidateIDs = []
        return copy
    }

    /// Switch the automatic candidate set, preserving every other
    /// connection choice including automatic selection itself.
    public func replacingCandidates(_ ids: [UUID]) -> Self {
        var copy = self
        copy.candidateIDs = ids
        copy.automatic = true
        return copy
    }

    /// The form persisted in UserDefaults. Rule-set source URLs
    /// can carry tokens, so they never ride along here: the app
    /// stores them in the Keychain (same protection level as the
    /// vault key) and reattaches them on load.
    public var persistedForm: Self {
        var copy = self
        copy.ruleSources = ""
        return copy
    }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }

    public static func decoded(from data: Data?) -> Self? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

/// Generation token for one in-flight connection attempt. Starting a
/// connect/switch takes a token; pressing Disconnect invalidates it, so
/// the attempt must abandon at its next checkpoint instead of starting
/// the tunnel after the user's final action said stop. A newer attempt
/// likewise supersedes an older one, which prevents duplicate taps from
/// running parallel starts.
public struct HubOperationGate: Equatable, Sendable {
    private var generation = 0

    public init() {}

    public mutating func begin() -> Int {
        generation += 1
        return generation
    }

    public mutating func invalidate() { generation += 1 }

    public func isCurrent(_ token: Int) -> Bool { token == generation }
}
