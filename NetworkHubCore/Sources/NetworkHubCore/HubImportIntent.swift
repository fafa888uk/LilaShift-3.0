// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// What a piece of imported text most plausibly is, before the user
/// confirms. A single-line `https://` value is genuinely ambiguous: it
/// can be a subscription URL to fetch, or an HTTPS proxy node to store
/// locally. Guessing wrong either fetches a node address as if it were
/// a subscription (and fails on its embedded credentials) or stores a
/// subscription URL as a dead node and never fetches it, so callers
/// must ask the user instead of silently picking one.
public enum HubImportIntent: Equatable, Sendable {
    /// Fetch this address as a remote subscription.
    case remoteSubscription
    /// Parse this text locally; no remote request is made.
    case localText
    /// A single-line HTTPS value that could be either. Ask the user.
    case ambiguousHTTPS
}

public enum HubImportClassifier {
    public static func classify(_ text: String) -> HubImportIntent {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .localText }
        // Multi-line content is a node list or a configuration document,
        // never a single subscription address.
        guard !trimmed.contains(where: { $0.isNewline }) else { return .localText }
        let lowered = trimmed.lowercased()
        if lowered.hasPrefix("sub://") { return .remoteSubscription }
        if HubSubscriptionParser.isOneClickLink(trimmed) { return .remoteSubscription }
        guard lowered.hasPrefix("https://") else { return .localText }
        // Embedded credentials or a display-name fragment can only be an
        // HTTPS proxy node: subscription URLs reject both, so there is
        // nothing ambiguous left to ask about.
        if let components = URLComponents(string: trimmed),
           components.user != nil || components.password != nil || components.fragment != nil {
            return .localText
        }
        return .ambiguousHTTPS
    }
}

extension HubLibrary {
    /// Whether importing these nodes as a new local collection would
    /// exactly duplicate one that already exists. Comparison uses the
    /// same node identity as refresh de-duplication, so re-importing
    /// the same file, QR code or pasted text is caught even under a
    /// different collection name. Remote subscriptions are excluded:
    /// they de-duplicate on their source URL instead.
    public func containsEquivalentLocalImport(_ nodes: [HubNode]) -> Bool {
        guard !nodes.isEmpty else { return false }
        let incoming = Set(nodes.map(\.identity))
        // Duplicate identities on either side are a different
        // collection, not an equivalent one: counts must match
        // before sets are compared.
        guard incoming.count == nodes.count else { return false }
        return subscriptions.contains { subscription in
            subscription.source == nil
                && subscription.nodes.count == incoming.count
                && Set(subscription.nodes.map(\.identity)) == incoming
        }
    }
}
