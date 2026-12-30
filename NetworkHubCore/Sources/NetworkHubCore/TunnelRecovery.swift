// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Pure decisions shared with the packet extension. A responding runtime,
/// a working upstream and a functioning IP lookup service are not synonymous.
struct TunnelRecovery {
    enum Probe: Equatable {
        case healthy, direct, lookupFailed, upstreamFailure, coreFailure

        static func decode(_ result: String) -> Self {
            guard let reply = try? JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any]
            else { return .coreFailure }
            if let error = reply["error"] as? String {
                switch error {
                case "no_proxy": return .direct
                case "not_running": return .coreFailure
                case "http_status", "bad_response": return .lookupFailed
                default: return .upstreamFailure
                }
            }
            return (reply["address"] as? String)?.isEmpty == false ? .healthy : .coreFailure
        }
    }

    enum Action: Equatable { case recovered, retry, reset, restart, stop }

    private var coreFailures = 0
    private var upstreamFailures = 0
    private var resetForUpstream = false
    private(set) var retryAt: TimeInterval?

    mutating func recovered() {
        self = Self()
    }

    /// A network error, even repeated, never kills the extension. One reset
    /// per outage is allowed only with user traffic and no proxy replies.
    mutating func observe(_ probe: Probe, now: TimeInterval, demand: Bool) -> Action {
        switch probe {
        case .healthy, .direct, .lookupFailed:
            recovered()
            return .recovered
        case .upstreamFailure:
            coreFailures = 0
            upstreamFailures += 1
            retryAt = now + (upstreamFailures == 1 ? 10 : 45)
            if demand && upstreamFailures >= 2 && !resetForUpstream {
                resetForUpstream = true
                return .reset
            }
            return .retry
        case .coreFailure:
            upstreamFailures = 0
            coreFailures += 1
            retryAt = now + 15
            switch coreFailures {
            case 1: return .retry
            case 2: return .reset
            case 3: return .restart
            default: return .stop
            }
        }
    }
}
