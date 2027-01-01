// SPDX-License-Identifier: GPL-3.0-only
// DVT transport: the seam between the session state machine
// and the idevice FFI (audit §2.2 protocol chain).
//
// The `DVTTransport` protocol is the test seam: unit tests run
// the session against `DVTTransportFake` (in the test file),
// never against the FFI. `DVTFFITransport` is the only
// production implementation, and the only type (besides
// `DVTPairableHost`) that calls the FFI.
//
// PROTOCOL CHAIN (one `DVTSession` run)
// -------------------------------------
//   verifyPairing()            M6  pair-verify (standalone)
//   createTunnel()             M9  TLS-PSK tunnel + RSD handshake
//   checkDVTServiceAvailable() M10 dtservicehub in the table
//   openLocationSimulation()   M11 remote server + channel
//   setLocation(_:) / clearLocation()
//                              M11 set / clear
//   close()                    free handles, reverse order
//
// `tunnel_create_rppairing` bundles M6+M9+M10's transport into
// one atomic FFI call; the standalone `verifyPairing` exists
// so the LocalDevVPN return gate (M12) can re-check pairing
// without rebuilding the whole tunnel.
import Foundation
import Network
import IDevice

/// The result of a standalone pair-verify (M6).
struct DVTPairingVerification: Sendable {
    /// True when a pair-setup ran inside this call (i.e. the
    /// record was created or refreshed) — the caller must then
    /// re-persist the pairing file bytes.
    let didRunPairSetup: Bool
    /// The peer device identity, only set when a pair-setup ran.
    let peerDevice: DVTFFIPeerDevice?
}

/// The DVT transport contract. All methods are async and throw
/// `DVTError`; every wait is bounded by the stage timeout in
/// `DVTTimeouts` (the FFI itself has no read timeouts).
protocol DVTTransport: Sendable {
    /// M6 standalone re-check against 10.7.0.1:49152.
    func verifyPairing() async throws -> DVTPairingVerification
    /// M9+M10 transport: builds the TLS-PSK tunnel and runs the
    /// RSD handshake. Returns the RSD handshake UUID the device
    /// sent, for the store's record (gap G-2).
    func createTunnel() async throws -> UUID
    /// M10: is `com.apple.instruments.dtservicehub` in the RSD
    /// service table?
    func checkDVTServiceAvailable() async throws -> Bool
    /// M11: remote server + LocationSimulation channel.
    func openLocationSimulation() async throws
    /// M11 set: `simulateLocationWithLatitude:longitude:`.
    func setLocation(latitude: Double, longitude: Double) async throws
    /// M11 clear: `stopLocationSimulation`.
    func clearLocation() async throws
    /// Frees all handles (idempotent, best-effort: a clear
    /// failure never blocks freeing).
    func close() async
    /// Re-persists the pairing file bytes if any FFI call
    /// updated them in place. Called by the session after
    /// verify/tunnel, and after every rebuild.
    func persistPairingFileIfNeeded() async throws
}

/// The production transport over the idevice FFI. Not an actor:
/// its mutable state (handles) is confined to the FFI serial
/// queue and to `async` methods that never run concurrently —
/// the session drives it strictly in chain order. Marked
/// `@unchecked Sendable` for that confinement; the compiler
/// cannot prove it.
final class DVTFFITransport: DVTTransport, @unchecked Sendable {
    private let pairingStore: DVTPairingStore
    private let lock = NSLock()
    private var pairingFile: DVTFFIPairingFile?
    private var adapter: DVTFFIAdapter?
    private var handshake: DVTFFIRSDHandshake?
    private var remoteServer: DVTFFIRemoteServer?
    private var locationSimulation: DVTFFILocationSimulation?
    private var pairingFileDirty = false

    init(pairingStore: DVTPairingStore) {
        self.pairingStore = pairingStore
        DVTFFIBridge.configure()
    }

    // MARK: - M6 standalone pair-verify

    func verifyPairing() async throws -> DVTPairingVerification {
        // Log the endpoint actually dialled and, on failure,
        // the mapped error with its raw FFI codes: a bare TCP
        // probe can pass while this call still dies at the
        // socket layer, and without the codes that failure is
        // indistinguishable from a dead tunnel.
        DVTLogger.info("pair-verify: dialing \(DVTLoopbackEndpoint.host):\(DVTLoopbackEndpoint.effectivePort)")
        do {
            let file = try loadPairingFileHandle()
            return try await withDVTTimeout(stage: .pairVerify) {
                try await DVTFFIRunner.run {
                    var peerPointer: UnsafeMutablePointer<RpPairingPeerDeviceC>?
                    let err = dvtWithLoopbackSockaddr { sock, len in
                        rppairing_pair_network(
                            sock, len,
                            DVTLoopbackEndpoint.hostname,
                            file.raw,
                            nil, nil,
                            &peerPointer)
                    }
                    try dvtThrowIfFFIError(err, stage: .pairVerify)
                    let peer = DVTFFIPeerDevice.fromFFI(peerPointer)
                    if peer != nil {
                        self.lock.withLock { self.pairingFileDirty = true }
                    }
                    return DVTPairingVerification(
                        didRunPairSetup: peer != nil, peerDevice: peer)
                }
            }
        } catch let error as DVTError {
            DVTLogger.error("pair-verify failed", detail: error.diagnosticLabel)
            throw error
        }
    }

    // MARK: - M9 + M10 tunnel + RSD handshake

    func createTunnel() async throws -> UUID {
        let file = try loadPairingFileHandle()
        let uuidString = try await withDVTTimeout(stage: .tunnelCreate) {
            try await DVTFFIRunner.run { () throws -> String in
                var adapter: OpaquePointer?
                var handshake: OpaquePointer?
                let err = dvtWithLoopbackSockaddr { sock, len in
                    tunnel_create_rppairing(
                        sock, len,
                        DVTLoopbackEndpoint.hostname,
                        file.raw,
                        nil, nil,
                        &adapter, &handshake)
                }
                try dvtThrowIfFFIError(err, stage: .tunnelCreate)
                guard let adapter, let handshake else {
                    throw DVTError.invalidArgument
                }
                self.lock.withLock {
                    self.adapter = DVTFFIAdapter(raw: adapter)
                    self.handshake = DVTFFIRSDHandshake(raw: handshake)
                    self.pairingFileDirty = true
                }
                // Read the handshake UUID back for the store's
                // record (gap G-2: the FFI picks the UUID).
                var uuidCString: UnsafeMutablePointer<CChar>?
                let uuidErr = rsd_get_uuid(handshake, &uuidCString)
                try dvtThrowIfFFIError(uuidErr, stage: .rsdHandshake)
                guard let uuidCString else { throw DVTError.invalidArgument }
                defer { rsd_free_string(uuidCString) }
                return String(cString: uuidCString)
            }
        }
        guard let uuid = UUID(uuidString: uuidString) else {
            throw DVTError.underlying(
                code: 0, subCode: 0,
                message: "RSD handshake returned a malformed UUID")
        }
        return uuid
    }

    // MARK: - M10 service-table check

    func checkDVTServiceAvailable() async throws -> Bool {
        try await checkServiceAvailable(named: "com.apple.instruments.dtservicehub")
    }

    // MARK: - Install pipeline handles (task 20261210-1537)

    /// Borrows the live tunnel's adapter + RSD handshake
    /// wrappers for an install run. The wrappers are returned
    /// (not raw pointers) so the caller keeps them alive for
    /// the duration of the operation; ownership and teardown
    /// stay with this transport. Nil when no tunnel is live.
    func liveInstallHandles() -> (adapter: DVTFFIAdapter, handshake: DVTFFIRSDHandshake)? {
        lock.withLock {
            guard let adapter, let handshake else { return nil }
            return (adapter, handshake)
        }
    }

    /// Builds the production install transport on top of this
    /// transport's tunnel (see `DVTInstallTransport.swift`).
    func makeInstallTransport() -> DVTFFIInstallTransport {
        DVTFFIInstallTransport(handlesProvider: { [weak self] in
            self?.liveInstallHandles()
        })
    }

    /// M10 generalised: is an arbitrary named service present in
    /// the RSD service table of the live tunnel? Used by the
    /// notification-sound capture probe for
    /// `com.apple.os_trace_relay`. Presence in the table only
    /// proves the device offers the service — this FFI exposes
    /// no function to open a data channel to an arbitrary RSD
    /// service (see the header of NotificationSoundCapture.swift
    /// for the full capability audit).
    func checkServiceAvailable(named serviceName: String) async throws -> Bool {
        guard let handshake = lock.withLock({ self.handshake }) else {
            throw DVTError.invalidArgument
        }
        return try await withDVTTimeout(stage: .rsdHandshake) {
            try await DVTFFIRunner.run {
                var available = false
                let err = serviceName.withCString { name in
                    rsd_service_available(handshake.raw, name, &available)
                }
                try dvtThrowIfFFIError(err, stage: .rsdHandshake)
                return available
            }
        }
    }

    // MARK: - M11 remote server + channel

    func openLocationSimulation() async throws {
        let (adapter, handshake) = lock.withLock {
            (self.adapter, self.handshake)
        }
        guard let adapter, let handshake else {
            throw DVTError.invalidArgument
        }
        try await withDVTTimeout(stage: .dtxHandshake) {
            try await DVTFFIRunner.run {
                var server: OpaquePointer?
                let err = remote_server_connect_rsd(
                    adapter.raw, handshake.raw, &server)
                try dvtThrowIfFFIError(err, stage: .dtxHandshake)
                guard let server else { throw DVTError.invalidArgument }
                self.lock.withLock {
                    self.remoteServer = DVTFFIRemoteServer(raw: server)
                }
            }
        }
        guard let server = lock.withLock({ self.remoteServer }) else {
            throw DVTError.invalidArgument
        }
        try await withDVTTimeout(stage: .openChannel) {
            try await DVTFFIRunner.run {
                var channel: OpaquePointer?
                let err = location_simulation_new(server.raw, &channel)
                try dvtThrowIfFFIError(err, stage: .openChannel)
                guard let channel else { throw DVTError.invalidArgument }
                self.lock.withLock {
                    self.locationSimulation = DVTFFILocationSimulation(raw: channel)
                }
            }
        }
    }

    // MARK: - M11 set / clear

    func setLocation(latitude: Double, longitude: Double) async throws {
        guard let channel = lock.withLock({ self.locationSimulation }) else {
            throw DVTError.invalidArgument
        }
        try await withDVTTimeout(stage: .setLocation) {
            try await DVTFFIRunner.run {
                let err = location_simulation_set(channel.raw, latitude, longitude)
                try dvtThrowIfFFIError(err, stage: .setLocation)
            }
        }
    }

    func clearLocation() async throws {
        guard let channel = lock.withLock({ self.locationSimulation }) else {
            // No channel: nothing to clear. Dropping the
            // connection resets the location anyway (M13).
            return
        }
        try await withDVTTimeout(stage: .clearLocation) {
            try await DVTFFIRunner.run {
                let err = location_simulation_clear(channel.raw)
                try dvtThrowIfFFIError(err, stage: .clearLocation)
            }
        }
    }

    // MARK: - Teardown + re-persist

    func close() async {
        // Best-effort: free in reverse creation order. Each
        // wrapper's deinit frees its handle exactly once.
        lock.withLock {
            locationSimulation = nil
            remoteServer = nil
            handshake = nil
            adapter = nil
            pairingFile = nil
            pairingFileDirty = false
        }
    }

    func persistPairingFileIfNeeded() async throws {
        let dirty = lock.withLock { pairingFileDirty }
        guard dirty else { return }
        guard let file = lock.withLock({ pairingFile }) else { return }
        let bytes = try await DVTFFIRunner.run {
            try file.toSecureBytes()
        }
        defer { bytes.wipe() }
        try pairingStore.savePairingFile(bytes)
        lock.withLock { pairingFileDirty = false }
    }

    // MARK: - Private

    private func loadPairingFileHandle() throws -> DVTFFIPairingFile {
        if let file = lock.withLock({ pairingFile }) { return file }
        guard let bytes = try pairingStore.loadPairingFile() else {
            throw DVTError.noPairingRecord
        }
        defer { bytes.wipe() }
        let file = try DVTFFIPairingFile.fromBytes(bytes)
        lock.withLock { pairingFile = file }
        return file
    }
}

// MARK: - Loopback probe (implementer two's Layer B, reusable)

/// Probes whether the RemotePairing port answers on the
/// LocalDevVPN loopback (TCP connect to 10.7.0.1:49152, 5 s
/// bound). A success proves "something answers on the
/// loopback pairing port" — it does NOT prove the tunnel is
/// fully up (that needs pair-verify) and does NOT prove
/// simulation works (that needs the session confirmation).
/// A failure is `vpnUnreachable`, never "pairing invalid".
///
/// BOUND (Tests #564): the timeout is a dispatch timer inside
/// `connectOnce` that resumes the continuation itself. The
/// old shape raced a sleep task in a task group, which does
/// NOT bound this call — a checked continuation ignores
/// cancellation, and a task group waits for its stuck child
/// even after `cancelAll()`, so the probe hung for 48 minutes
/// when the connection never reached a terminal state
/// (simulator: listener socket creation failed, connect
/// refused, then reset with a failed SO_LINGER, then silence).
enum DVTLoopbackProbe {
    static func probe(
        host: String = DVTLoopbackEndpoint.host,
        port: UInt16 = DVTLoopbackEndpoint.effectivePort,
        timeout: TimeInterval = DVTTimeouts.loopbackProbe
    ) async -> Bool {
        await Self.connectOnce(host: host, port: port, timeout: timeout)
    }

    private static func connectOnce(
        host: String, port: UInt16, timeout: TimeInterval
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            let connection = NWConnection(
                host: NWEndpoint.Host(host),
                port: NWEndpoint.Port(rawValue: port)!,
                using: .tcp)
            // Guarded by a lock: the state handler can fire on
            // the connection queue, and the continuation must be
            // resumed exactly once.
            let state = DVTResumeGuard()
            // The timer fires on a dispatch queue regardless of
            // task cancellation, cancels the connection, and
            // resumes with false; the guard makes the timeout
            // and the state handler mutually exclusive.
            let timer = DispatchWorkItem {
                if state.take() {
                    connection.cancel()
                    continuation.resume(returning: false)
                }
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(
                deadline: .now() + timeout, execute: timer)
            connection.stateUpdateHandler = { update in
                switch update {
                case .ready:
                    if state.take() {
                        timer.cancel()
                        connection.cancel()
                        continuation.resume(returning: true)
                    }
                case .failed, .cancelled:
                    if state.take() {
                        timer.cancel()
                        continuation.resume(returning: false)
                    }
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
        }
    }
}
