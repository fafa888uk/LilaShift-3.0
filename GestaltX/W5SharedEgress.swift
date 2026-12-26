// SPDX-License-Identifier: GPL-3.0-only
import CFNetwork
import CryptoKit
import Foundation
import Network
import NetworkExtension
import NetworkHubCore
import UIKit

/// Only user-initiated, unauthenticated RIPEstat diagnostics enter this
/// pool. Network Hub subscription URLs, credentials and its different
/// per-family IP providers never enter it.
final class W5SharedEgress: @unchecked Sendable {
    static let shared = W5SharedEgress(observesSystemChanges: true) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        return URLSession(configuration: configuration, delegate: W8NetworkCounter.shared, delegateQueue: nil)
    }

    private enum Query: Hashable, Sendable {
        case publicIP
        case network(String)
        case holder(UInt32)

        var ttl: Duration {
            switch self {
            // A VPN can silently change its upstream without an OS path
            // update. Share an active sample, never replay a completed IP.
            case .publicIP: .zero
            case .network: .seconds(30)
            case .holder: .seconds(120)
            }
        }
    }

    private enum Answer: Sendable {
        case publicIP(String)
        case network(W5NetworkInfo)
        case holder(W5ASOverview)
    }

    private struct Context: Sendable {
        let generation: UInt64
        let transport: W5RIPEstatClient
    }

    private struct Signals: Equatable {
        let proxyDigest: SHA256.Digest?
        let networkLockRequired: Bool

        /// Only the fields that decide how traffic is routed enter the
        /// digest. The full settings dictionary also carries __SCOPED__
        /// per-interface sections, which appear and vanish as tunnel
        /// interfaces come and go; hashing them made every VPN route
        /// flap look like a whole new network context.
        private static let routingKeys = [
            "HTTPEnable", "HTTPProxy", "HTTPPort",
            "HTTPSEnable", "HTTPSProxy", "HTTPSPort",
            "SOCKSEnable", "SOCKSProxy", "SOCKSPort",
            "ProxyAutoConfigEnable", "ProxyAutoConfigURLString",
            "ExceptionsList",
        ]

        static func read() -> Self {
            let digest: SHA256.Digest?
            if let dictionary = CFNetworkCopySystemProxySettings()?.takeRetainedValue()
                as? [String: Any] {
                var routed: [String: Any] = [:]
                for key in routingKeys {
                    if let value = dictionary[key] { routed[key] = value }
                }
                if JSONSerialization.isValidJSONObject(routed),
                   let bytes = try? JSONSerialization.data(withJSONObject: routed, options: [.sortedKeys]) {
                    digest = BackupEngine.sha256Digest(of: bytes)
                } else {
                    digest = nil
                }
            } else {
                digest = nil
            }
            return Self(proxyDigest: digest, networkLockRequired: lockRequired)
        }

        static var lockRequired: Bool {
            UserDefaults.standard.bool(forKey: "LilaShift.NetworkHub.LockEnabled")
        }
    }

    private struct State {
        var generation: UInt64 = 0
        var background = false
        var pathSeen = false
        var pathStatus: Network.NWPath.Status?
        var pathInterfaces: Set<NWInterface.InterfaceType>?
        var pathExpensive: Bool?
        var pathConstrained: Bool?
        var vpnStatus: NEVPNStatus?
        var signals: Signals?
        var session: URLSession?
    }

    private let pool = HubRequestPool<Query, Answer>(capacity: 32, maxInFlight: 8)
    private let lock = NSLock()
    private var state = State()
    private let monitor = NWPathMonitor()
    private let observesSystemChanges: Bool
    private let makeSession: @Sendable () -> URLSession
    private var observers: [NSObjectProtocol] = []

    /// An isolated configuration can use a stub session without subscribing
    /// to system events. Production always observes route/lifecycle changes.
    init(observesSystemChanges: Bool, makeSession: @escaping @Sendable () -> URLSession) {
        self.observesSystemChanges = observesSystemChanges
        self.makeSession = makeSession
        guard observesSystemChanges else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .NEVPNStatusDidChange, object: nil, queue: nil) { [weak self] notification in
                guard let self else { return }
                // The system reposts this notification without any real
                // transition (preference reloads, other apps' tunnels
                // settling). Only a status that actually differs from
                // the last one observed invalidates the pool context.
                let status = (notification.object as? NEVPNConnection)?.status
                self.invalidate(when: { state in
                    defer { state.vpnStatus = status }
                    return state.vpnStatus != status
                })
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in
                self?.invalidate(background: true)
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { [weak self] _ in
                self?.invalidate(background: false)
            },
            center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in
                guard let self else { return }
                let required = Signals.lockRequired
                // Ignore unrelated preference writes.
                self.invalidate(when: { $0.signals.map { $0.networkLockRequired != required } ?? false })
            }
        ]
        monitor.pathUpdateHandler = { [weak self] path in
            self?.pathChanged(to: path)
        }
        monitor.start(queue: DispatchQueue(label: "LilaShift.RIPEstat.Path"))
    }

    /// NWPathMonitor also fires for changes that leave the actual
    /// route untouched (a second tunnel interface appearing, a
    /// capability flag settling). Invalidate only when the route
    /// materially changes: the status gets worse than satisfied, the
    /// interface-type set changes, or the expensive/constrained
    /// traits flip.
    private func pathChanged(to path: Network.NWPath) {
        let interfaces = Set(path.availableInterfaces.map { $0.type })
        invalidate(when: { state in
            defer {
                state.pathSeen = true
                state.pathStatus = path.status
                state.pathInterfaces = interfaces
                state.pathExpensive = path.isExpensive
                state.pathConstrained = path.isConstrained
            }
            guard state.pathSeen else {
                // First observation: only a bad path discards the
                // session created before the monitor started.
                return path.status != .satisfied
            }
            let statusWorsened = state.pathStatus == .satisfied && path.status != .satisfied
            let interfacesChanged = state.pathInterfaces != interfaces
            let traitsChanged = state.pathExpensive != path.isExpensive
                || state.pathConstrained != path.isConstrained
            return statusWorsened || interfacesChanged || traitsChanged
        })
    }

    deinit {
        if observesSystemChanges { monitor.cancel() }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        state.session?.invalidateAndCancel()
    }

    /// Call at an app-owned route/authentication transition which is not
    /// already signaled by NetworkExtension or app lifecycle notifications.
    func invalidate() { invalidate(when: { _ in true }) }

    private func invalidate(background: Bool) {
        invalidate(when: { state in
            guard state.background != background else { return false }
            state.background = background
            return true
        })
    }

    private func invalidate(when predicate: (inout State) -> Bool) {
        let change: (UInt64, URLSession?)? = lock.withLock {
            guard predicate(&state) else { return nil }
            return Self.bump(&state)
        }
        publish(change)
    }

    private static func bump(_ state: inout State) -> (UInt64, URLSession?) {
        state.generation += 1
        let old = state.session
        state.session = nil
        state.signals = nil
        return (state.generation, old)
    }

    private func publish(_ change: (UInt64, URLSession?)?) {
        guard let (generation, old) = change else { return }
        // Do not reuse a connection that was established via the old route.
        old?.invalidateAndCancel()
        Task { [pool] in await pool.invalidate(before: generation) }
    }

    private func context() throws -> Context {
        try Task.checkCancellation()
        let (context, change): (Context?, (UInt64, URLSession?)?) = lock.withLock {
            guard !state.background else { return (nil, nil) }
            let signals = currentSignals()
            let change = state.signals.map { $0 != signals } == true ? Self.bump(&state) : nil
            state.signals = signals
            if state.session == nil { state.session = makeSession() }
            return (state.session.map { Context(generation: state.generation, transport: W5RIPEstatClient(session: $0)) }, change)
        }
        publish(change)
        guard let context else { throw HubRequestPoolError.contextChanged }
        return context
    }

    private func currentSignals() -> Signals {
        observesSystemChanges ? Signals.read() : Signals(proxyDigest: nil, networkLockRequired: false)
    }

    private func assertCurrent(_ context: Context, rereadProxy: Bool = false) throws {
        try Task.checkCancellation()
        if rereadProxy {
            invalidate(when: { state in
                state.generation == context.generation && state.signals != currentSignals()
            })
        }
        guard lock.withLock({ state.generation == context.generation && !state.background }) else {
            throw HubRequestPoolError.contextChanged
        }
    }

    private func query(_ key: Query, context: Context) async throws -> Answer {
        let transport = context.transport
        do {
            let answer = try await pool.value(for: key, generation: context.generation, ttl: key.ttl) {
                switch key {
                case .publicIP: .publicIP(try await transport.publicIP())
                case let .network(ip): .network(try await transport.networkInfo(for: ip))
                case let .holder(asn): .holder(try await transport.asOverview(for: asn))
                }
            }
            try assertCurrent(context)
            return answer
        } catch {
            try assertCurrent(context)
            throw error
        }
    }

    func publicIP() async throws -> String {
        // A context change mid-flight (route flap, VPN settle) is a
        // transient, not an answer: rebuild the context and run the
        // whole query once more before surfacing the failure.
        do {
            return try await publicIPAttempt()
        } catch let error as HubRequestPoolError where error == .contextChanged {
            return try await publicIPAttempt()
        }
    }

    private func publicIPAttempt() async throws -> String {
        let context = try context()
        let result = try await publicIP(context: context)
        try assertCurrent(context, rereadProxy: true)
        return result
    }

    private func publicIP(context: Context) async throws -> String {
        guard case let .publicIP(address) = try await query(.publicIP, context: context) else {
            throw W5NetError.ripeStatMalformed
        }
        return address
    }

    func egressInfo() async throws -> W5EgressInfo {
        // Same one-retry policy as publicIP(): this is the longest
        // pool call in the app, so it is the one most likely to meet
        // a mid-flight context change on a flapping route.
        do {
            return try await egressInfoAttempt()
        } catch let error as HubRequestPoolError where error == .contextChanged {
            return try await egressInfoAttempt()
        }
    }

    private func egressInfoAttempt() async throws -> W5EgressInfo {
        let context = try context()
        return try await W5RIPEstatClient.assembleEgress(
            publicIP: { try await self.publicIP(context: context) },
            networkInfo: { ip in
                guard case let .network(info) = try await query(.network(ip), context: context) else {
                    throw W5NetError.ripeStatMalformed
                }
                return info
            },
            asOverview: { asn in
                guard case let .holder(holder) = try await query(.holder(asn), context: context) else {
                    throw W5NetError.ripeStatMalformed
                }
                return holder
            },
            verifyContext: { try assertCurrent(context, rereadProxy: true) })
    }
}
