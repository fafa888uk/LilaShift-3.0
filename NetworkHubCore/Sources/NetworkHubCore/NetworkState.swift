// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The one VPN state vocabulary shared by the home screen, auto
/// restore and the network hub. Every surface resolves the same
/// inputs through `resolve` so they cannot disagree: an unreadable
/// configuration is never reported as "not configured", a missing
/// tunnel extension (Free/degraded package) is never reported as
/// "not configured" either, and an unrecognized system status is
/// reported as unknown rather than guessed as disconnected.
public enum HubVPNState: String, Equatable, Sendable {
    /// No tunnel extension in this package (Free / degraded build).
    case unsupported
    /// Extension present, but no VPN configuration has been saved.
    case notConfigured
    /// Configuration exists and the tunnel is down.
    case disconnected
    case connecting
    case connected
    /// System is re-establishing the tunnel (NEVPNStatus.reasserting).
    case reasserting
    case disconnecting
    /// The latest user-initiated attempt failed and the tunnel is down.
    case failed
    /// VPN preferences could not be read; the real state is unknown.
    case unreadable
    /// The system reported a status this build does not know.
    case unknown

    /// Raw NEVPNStatus values, mirrored so the core stays free of
    /// NetworkExtension and the mapping is unit-testable.
    public enum RawStatus: Int, Sendable {
        case invalid = 0
        case disconnected = 1
        case connecting = 2
        case connected = 3
        case reasserting = 4
        case disconnecting = 5
    }

    /// - Parameters:
    ///   - extensionEmbedded: the packet-tunnel extension is in the bundle.
    ///   - loadFailed: reading VPN preferences threw.
    ///   - managerPresent: a saved configuration for our provider
    ///     exists; nil when preferences have not been read yet.
    ///   - rawStatus: `NEVPNStatus.rawValue`, nil when unread.
    ///   - lastAttemptFailed: the latest connect attempt ended in
    ///     failure and no newer attempt or manual disconnect cleared it.
    public static func resolve(
        extensionEmbedded: Bool,
        loadFailed: Bool = false,
        managerPresent: Bool?,
        rawStatus: Int?,
        lastAttemptFailed: Bool = false
    ) -> HubVPNState {
        guard extensionEmbedded else { return .unsupported }
        if loadFailed { return .unreadable }
        guard let managerPresent else { return .unreadable }
        guard managerPresent else { return .notConfigured }
        guard let rawStatus, let status = RawStatus(rawValue: rawStatus) else {
            return .unknown
        }
        switch status {
        case .invalid:
            // A saved manager reporting invalid is not a usable
            // configuration; call it not configured, not disconnected.
            return lastAttemptFailed ? .failed : .notConfigured
        case .disconnected:
            return lastAttemptFailed ? .failed : .disconnected
        case .connecting: return .connecting
        case .connected: return .connected
        case .reasserting: return .reasserting
        case .disconnecting: return .disconnecting
        }
    }

    /// Only an explicit second tap after resolving setup may start the tunnel.
    public enum SetupAction: Equatable, Sendable { case refreshStatus, importNodes, chooseNodes }

    public func setupAction(
        idle: Bool, networkEnabled: Bool, libraryReady: Bool, requiresNode: Bool,
        automatic: Bool, nodeCount: Int, validSelection: Bool
    ) -> SetupAction? {
        guard idle else { return nil }
        switch self {
        case .unknown, .unreadable: return .refreshStatus
        case .failed, .notConfigured, .disconnected:
            guard networkEnabled, libraryReady, requiresNode, !validSelection else { return nil }
            return nodeCount < (automatic ? 2 : 1) ? .importNodes : .chooseNodes
        case .unsupported, .connecting, .connected, .reasserting, .disconnecting: return nil
        }
    }

    /// Failed reads and unconfirmed saves must not be displayed as Off.
    public func confirmedOnDemand(_ enabled: Bool, unconfirmed: Bool) -> Bool? {
        guard !unconfirmed else { return nil }
        switch self {
        case .unknown, .unreadable, .unsupported: return nil
        case .notConfigured: return false
        case .connected, .connecting, .reasserting, .disconnected, .disconnecting, .failed: return enabled
        }
    }

    public var isActiveOrTransitioning: Bool {
        switch self {
        case .connecting, .connected, .reasserting, .disconnecting: true
        case .unsupported, .notConfigured, .disconnected, .failed,
             .unreadable, .unknown: false
        }
    }
}

/// The system can briefly publish a stopped manager while it replaces a
/// configuration. Only the start observer uses this window. User stops
/// and errors thrown synchronously by startTunnel bypass it entirely.
public struct HubStartWindow: Sendable {
    private var stoppedSince: TimeInterval?
    public init() {}

    public mutating func confirmedFailure(rawStatus: Int, elapsed: TimeInterval) -> Bool {
        guard elapsed.isFinite, elapsed >= 0,
              let status = HubVPNState.RawStatus(rawValue: rawStatus),
              status == .disconnected || status == .invalid else {
            stoppedSince = nil
            return false
        }
        guard let start = stoppedSince, elapsed >= start else {
            stoppedSince = elapsed
            return false
        }
        // Require both an initial launch allowance and a continuous series
        // of negative readings. A real connection is accepted immediately.
        return elapsed >= 3 && elapsed - start >= 1
    }
}

/// Generation tracking for one environment check (service reachability,
/// public IP, bandwidth, Tor list, proxy measurement).
///
/// A check captures the token from `begin`; results are only accepted
/// while that token is still current. A network-path or VPN change
/// calls `invalidate`, which marks any displayed result historical
/// (`isStale`) and makes an in-flight run's late result unacceptable,
/// so an old task can never overwrite a newer state. The last
/// successful completion time is kept separately from the latest
/// attempt, so a failure never masquerades as a fresh success.
public struct HubCheckTracker: Equatable, Sendable {
    public private(set) var generation = 0
    public private(set) var isRunning = false
    public private(set) var completedCount = 0
    public private(set) var totalCount = 0
    public private(set) var startedAt: Date?
    public private(set) var lastSuccessAt: Date?
    public private(set) var lastFinishedAt: Date?
    public private(set) var lastOutcomeFailed = false
    /// A result is on screen but the network changed after it was
    /// measured; it must be labelled historical, not current.
    public private(set) var isStale = false
    public private(set) var hasResult = false

    public init() {}

    public var progressText: String? {
        guard isRunning, totalCount > 0 else { return nil }
        return "\(completedCount) / \(totalCount)"
    }

    @discardableResult
    public mutating func begin(total: Int, at date: Date = Date()) -> Int {
        generation += 1
        isRunning = true
        completedCount = 0
        totalCount = max(0, total)
        startedAt = date
        return generation
    }

    public func isCurrent(_ token: Int) -> Bool {
        token == generation && isRunning
    }

    /// Record one finished item; false when the run was superseded.
    @discardableResult
    public mutating func advance(_ token: Int) -> Bool {
        guard isCurrent(token) else { return false }
        completedCount = min(totalCount, completedCount + 1)
        return true
    }

    /// Finish a run. `succeeded` means usable results were produced;
    /// only then does the last-success time move and staleness clear.
    @discardableResult
    public mutating func finish(
        _ token: Int, succeeded: Bool, at date: Date = Date()
    ) -> Bool {
        guard isCurrent(token) else { return false }
        isRunning = false
        lastFinishedAt = date
        lastOutcomeFailed = !succeeded
        if succeeded {
            lastSuccessAt = date
            hasResult = true
            isStale = false
        } else if hasResult {
            // The previous result stays visible as history.
            isStale = true
        }
        return true
    }

    /// Cancel the in-flight run without touching displayed results.
    public mutating func cancel() {
        generation += 1
        isRunning = false
    }

    /// The network path or VPN state changed: any in-flight run is
    /// measuring a network that no longer exists, and any displayed
    /// result is historical from now on.
    public mutating func invalidateForNetworkChange() {
        generation += 1
        isRunning = false
        if hasResult { isStale = true }
    }

    public mutating func reset() {
        generation += 1
        isRunning = false
        completedCount = 0
        totalCount = 0
        startedAt = nil
        lastSuccessAt = nil
        lastFinishedAt = nil
        lastOutcomeFailed = false
        isStale = false
        hasResult = false
    }
}
