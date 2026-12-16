// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Network inputs captured before the request, without a copy of each node list.
public struct HubRefreshInput: Sendable {
    public let id: UUID
    public let url: URL
    public let userAgent: String?
    public let validators: HubHTTPValidators?

    public init?(_ source: HubSubscription) {
        guard source.enabled, let url = source.source else { return nil }
        self.id = source.id
        self.url = url
        self.userAgent = source.userAgent
        self.validators = source.validators
    }
}

public struct HubSubscriptionResponse: Sendable {
    public let parsed: HubParsedSubscription?
    public let quota: HubQuota?
    public let validators: HubHTTPValidators?

    public init(parsed: HubParsedSubscription?, quota: HubQuota?, validators: HubHTTPValidators?) {
        self.parsed = parsed
        self.quota = quota
        self.validators = validators
    }
}

extension HubLibrary {
    /// Apply one finished request to the current vault value. The owner wraps
    /// these mutations in an atomic transaction; `nil` means a failed request,
    /// not a 304. No raw transport errors or URLs are written to history.
    ///
    /// Returns `false` when the subscription was edited, disabled or
    /// deleted while the request was in flight: the stale result is
    /// dropped instead of overwriting the newer state, and the rest of
    /// the batch still commits rather than failing as a whole.
    @discardableResult
    public mutating func applyRefresh(
        _ input: HubRefreshInput, at started: Date, response: HubSubscriptionResponse?
    ) -> Bool {
        guard let index = subscriptions.firstIndex(where: { $0.id == input.id }),
              subscriptions[index].enabled, subscriptions[index].source == input.url,
              subscriptions[index].userAgent == input.userAgent,
              subscriptions[index].validators == input.validators else { return false }
        guard let response else {
            subscriptions[index].lastAttempt = started
            record(.refreshFailed)
            return true
        }
        subscriptions[index].validators = response.validators
        if let parsed = response.parsed {
            subscriptions[index].apply(parsed, quota: response.quota ?? HubQuota(header: nil), at: started)
            record(.refreshed, count: parsed.nodes.count)
            if parsed.rejected > 0 { record(.importsRejected, count: parsed.rejected) }
            if parsed.invalidReality > 0 { record(.invalidReality, count: parsed.invalidReality) }
        } else {
            subscriptions[index].updated = started
            subscriptions[index].lastAttempt = started
            if let quota = response.quota { subscriptions[index].quota = quota }
            record(.refreshed)
        }
        return true
    }
}
