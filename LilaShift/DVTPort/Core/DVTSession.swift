// SPDX-License-Identifier: GPL-3.0-only
// DVT session state machine (audit §2.2 protocol chain, §5 M1–M16).
//
// CHAIN (run by `start`, in order; any step may throw and the
// session lands in `.failed` with the mapped error)
// -------------------------------------------------------
//   1. verify pairing (M6) — standalone, so a stale record is
//      caught before any tunnel exists.
//   2. re-persist pairing bytes if a setup updated them.
//   3. create tunnel (M9) + RSD handshake; record the handshake
//      UUID for the store (gap G-2).
//   4. check `com.apple.instruments.dtservicehub` (M10).
//   5. open the DVT remote server + LocationSimulation channel
//      (M11: DTX handshake 15 s, channel open 15 s).
//   6. `set` (M11). From here the session is live.
//   7. keep-alive (M13, 5 s re-set) + session confirmation
//      (U-14, own CoreLocation read-back) run concurrently;
//      neither blocks `start`'s return.
//
// DISCONNECT (M13)
// ----------------
// A keep-alive failure declares the session disconnected. The
// session then rebuilds ONCE, automatically, from M6 — with a
// `clear` before the new `set`, so no stale state survives.
// If the rebuild fails, the session lands in `.failed` and the
// UI offers a manual retry. There is exactly one automatic
// rebuild per disconnect: an unbounded rebuild loop would
// hammer a dead tunnel and hide the real failure. The last
// known coordinate is kept in `lastKnownCoordinate` (set when a
// session starts simulating, cleared on `stop`), so a rebuild
// never has to re-derive it from a state that already changed.
//
// STOP
// ----
// `stop` clears (best-effort: a clear failure still frees the
// handles, because dropping the connection resets the location
// anyway) and closes the transport. The session never claims a
// coordinate is still active after `stop` returns.
//
// The session never invents a state: `.simulating` with
// confirmation `.pending`/`.unconfirmed` is reported exactly
// as that — the UI must not render it as "the map has moved".
import Foundation

/// The result of a successful `start`: the session is live and
/// simulating. `confirmation` starts `.pending` and is updated
/// in the session state by the confirmation task; read it back
/// with `currentConfirmation()` or `waitForConfirmation()`.
struct DVTSessionStartResult: Sendable {
    let latitude: Double
    let longitude: Double
    let confirmation: DVTSession.ConfirmationState
}

/// The DVT session: one live simulated location. An actor, so
/// every transition is serialised and the state can never be
/// observed mid-chain. The transport is injected (fake in
/// tests); the confirmation provider is injected the same way.
actor DVTSession {
    /// The session state. `.failed` and `.disconnected` carry
    /// the mapped error so the UI can render the mechanism
    /// status (`DVTError.status()`).
    enum State: Sendable {
        case idle
        case pairing
        case verifying
        case connecting
        case handshaking
        case openingChannel
        case simulating(SimulatedLocation)
        case clearing
        case disconnected(DVTError)
        case failed(DVTError)
    }

    struct SimulatedLocation: Sendable {
        let latitude: Double
        let longitude: Double
        let startedAt: Date
        var confirmation: ConfirmationState
        var confirmedAt: Date? = nil
    }

    /// Confirmation as tracked on the live session.
    enum ConfirmationState: Sendable, Equatable {
        case pending
        case confirmed
        case unconfirmed(DVTConfirmationFailure)
    }

    private let transport: any DVTTransport
    private let pairingStore: DVTPairingStore
    private let confirmationProvider: any DVTLocationReadingProvider
    private let keepAlive: DVTKeepAlive

    private(set) var state: State = .idle
    private var lastKnownCoordinate: (latitude: Double, longitude: Double)?
    private var writingLocation = false
    private var writeWaiters: [CheckedContinuation<Void, Never>] = []
    private var generation = UUID()
    private var confirmationTask: Task<DVTConfirmation, Never>?
    private var confirmationApplyTask: Task<Void, Never>?

    init(
        transport: any DVTTransport,
        pairingStore: DVTPairingStore,
        confirmationProvider: any DVTLocationReadingProvider = DVTCoreLocationReadingProvider(),
        keepAlive: DVTKeepAlive = DVTKeepAlive()
    ) {
        self.transport = transport
        self.pairingStore = pairingStore
        self.confirmationProvider = confirmationProvider
        self.keepAlive = keepAlive
    }

    // MARK: - M12 standalone pair-verify (VPN return gate)

    /// M6 re-check without building a tunnel. Implementer two
    /// calls this after the VPN return probe (Layer A + B):
    /// probe OK + verify OK means "developer services are
    /// reachable"; a `.pairVerifyFailed` here means "re-pair",
    /// and a `.vpnUnreachable` means "VPN not connected" —
    /// the two are never confused (M12).
    func verifyPairing() async throws -> DVTPairingVerification {
        let verification = try await transport.verifyPairing()
        try await transport.persistPairingFileIfNeeded()
        return verification
    }

    // MARK: - Start / stop

    /// Runs the full chain and starts simulating at the given
    /// coordinate. Throws the mapped `DVTError` on any step;
    /// the state is `.failed` with the same error. Throws
    /// `.invalidArgument` for out-of-range coordinates or when
    /// a session is already live (call `stop` first). A retry
    /// after `.failed` / `.disconnected` is allowed and runs
    /// the full chain again.
    func start(latitude: Double, longitude: Double) async throws -> DVTSessionStartResult {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else {
            throw DVTError.invalidArgument
        }
        switch state {
        case .idle, .failed, .disconnected:
            break
        default:
            throw DVTError.invalidArgument
        }
        do {
            try await buildChain(latitude: latitude, longitude: longitude)
        } catch {
            let mapped = error as? DVTError ?? .underlying(
                code: 0, subCode: 0, message: String(describing: error))
            state = .failed(mapped)
            await closeTransport()
            throw mapped
        }
        enterSimulating(latitude: latitude, longitude: longitude)
        return DVTSessionStartResult(
            latitude: latitude, longitude: longitude, confirmation: .pending)
    }

    /// Stops the session: cancels keep-alive + confirmation,
    /// clears the simulated location (best-effort), frees the
    /// handles. Never throws. After it returns, no coordinate
    /// is active.
    private func waitForWriter() async {
        while writingLocation {
            await withCheckedContinuation { writeWaiters.append($0) }
        }
    }

    private func finishWrite() {
        writingLocation = false
        let waiters = writeWaiters
        writeWaiters = []
        waiters.forEach { $0.resume() }
    }

    /// Reuse the current device channel. A failed call cannot advance the
    /// heartbeat, the recovery point, or the displayed position.
    func move(latitude: Double, longitude: Double) async throws {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude)
        else { throw DVTError.invalidArgument }
        let token = generation
        await waitForWriter()
        try Task.checkCancellation()
        guard token == generation, case .simulating(let last) = state else { throw DVTError.sessionLost }
        writingLocation = true
        defer { finishWrite() }
        try await transport.setLocation(latitude: latitude, longitude: longitude)
        guard token == generation, case .simulating = state else { throw DVTError.sessionLost }
        lastKnownCoordinate = (latitude, longitude)
        confirmationApplyTask?.cancel()
        confirmationTask?.cancel()
        confirmationTask = nil
        confirmationApplyTask = nil
        state = .simulating(SimulatedLocation(latitude: latitude, longitude: longitude,
            startedAt: last.startedAt, confirmation: .pending))
    }

    private func heartbeat() async throws {
        guard !writingLocation, case .simulating = state, let point = lastKnownCoordinate else { return }
        writingLocation = true
        defer { finishWrite() }
        try await transport.setLocation(latitude: point.latitude, longitude: point.longitude)
    }

    @discardableResult
    func stop() async -> DVTError? {
        generation = UUID()
        var failure: DVTError?
        keepAlive.stop()
        confirmationTask?.cancel()
        confirmationTask = nil
        confirmationApplyTask?.cancel()
        confirmationApplyTask = nil
        if case .simulating = state {
            state = .clearing
            await waitForWriter()
            do {
                try await transport.clearLocation()
            } catch {
                failure = error as? DVTError ?? .sessionLost
                DVTLogger.error("DVT clear was not acknowledged", detail: String(describing: error))
            }
        }
        await closeTransport()
        lastKnownCoordinate = nil
        state = .idle
        return failure
    }

    /// Manual rebuild from M6 (UI retry button). Only valid
    /// from `.disconnected` or `.failed` with a known
    /// coordinate; otherwise throws `.invalidArgument`. When
    /// no coordinate is known (a start never simulated), it
    /// only re-verifies pairing and returns `nil`.
    func rebuild() async throws -> DVTSessionStartResult? {
        switch state {
        case .disconnected, .failed:
            break
        default:
            throw DVTError.invalidArgument
        }
        guard let coordinate = lastKnownCoordinate else {
            _ = try await verifyPairing()
            return nil
        }
        do {
            try await buildChain(
                latitude: coordinate.latitude,
                longitude: coordinate.longitude,
                clearFirst: true)
        } catch {
            let mapped = error as? DVTError ?? .underlying(
                code: 0, subCode: 0, message: String(describing: error))
            state = .failed(mapped)
            await closeTransport()
            throw mapped
        }
        enterSimulating(latitude: coordinate.latitude, longitude: coordinate.longitude)
        return DVTSessionStartResult(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            confirmation: .pending)
    }

    // MARK: - Observation

    /// The confirmation state of the live session, or `nil`
    /// when no session is simulating.
    func currentConfirmation() -> ConfirmationState? {
        guard case let .simulating(location) = state else { return nil }
        return location.confirmation
    }

    /// Waits for the confirmation task of the current session
    /// (up to the confirmation timeout). Returns `.pending`
    /// when no session is simulating.
    func waitForConfirmation() async -> ConfirmationState {
        guard let task = confirmationTask else { return .pending }
        switch await task.value {
        case .confirmed: return .confirmed
        case let .unconfirmed(failure): return .unconfirmed(failure)
        }
    }

    // MARK: - Chain

    /// Steps 1–6 of the chain. `clearFirst` is set on rebuilds
    /// (M13: clear before the new set, so no stale state
    /// survives a disconnect).
    private func buildChain(
        latitude: Double, longitude: Double, clearFirst: Bool = false
    ) async throws {
        state = .verifying
        _ = try await transport.verifyPairing()
        try await transport.persistPairingFileIfNeeded()

        state = .connecting
        let handshakeUUID = try await transport.createTunnel()
        // Best-effort record: a Keychain failure here must not
        // fail the session (the UUID is for future use, gap G-2).
        do {
            try pairingStore.recordHandshakeUUID(handshakeUUID)
        } catch {
            DVTLogger.error(
                "DVT handshake UUID could not be recorded; continuing",
                detail: String(describing: error))
        }
        try await transport.persistPairingFileIfNeeded()

        state = .handshaking
        let available = try await transport.checkDVTServiceAvailable()
        guard available else {
            throw DVTError.dvtServiceNotFound
        }

        state = .openingChannel
        try await transport.openLocationSimulation()
        if clearFirst {
            // Best-effort: a fresh channel has nothing to clear,
            // but the M13 rule is explicit — clear, ignore failure.
            try? await transport.clearLocation()
        }
        try await transport.setLocation(latitude: latitude, longitude: longitude)
    }

    /// Enters `.simulating` after a successful chain, records
    /// the coordinate for rebuilds, and starts keep-alive +
    /// confirmation.
    private func enterSimulating(latitude: Double, longitude: Double) {
        lastKnownCoordinate = (latitude: latitude, longitude: longitude)
        state = .simulating(SimulatedLocation(
            latitude: latitude, longitude: longitude,
            startedAt: Date(), confirmation: .pending))
        startKeepAlive()
        startConfirmation(latitude: latitude, longitude: longitude)
    }

    private func startKeepAlive() {
        keepAlive.stop()
        let token = generation
        keepAlive.start(
            beat: { [weak self] in try await self?.heartbeat() },
            onDisconnect: { [weak self] error in
                guard let self else { return }
                Task { await self.handleDisconnect(error, token: token) }
            })
    }

    private func handleDisconnect(_ error: Error, token: UUID) async {
        await waitForWriter()
        guard token == generation else { return }
        // Only a live session can disconnect; a stop that raced
        // the beat leaves the state non-simulating and there is
        // nothing to rebuild.
        guard case .simulating = state,
              let coordinate = lastKnownCoordinate else { return }
        keepAlive.stop()
        confirmationTask?.cancel()
        confirmationTask = nil
        confirmationApplyTask?.cancel()
        confirmationApplyTask = nil
        let mapped = error as? DVTError ?? .sessionLost
        DVTLogger.error(
            "DVT session disconnected; rebuilding once from M6",
            detail: String(describing: mapped))
        state = .disconnected(mapped)
        await closeTransport()
        guard token == generation else { return }
        // Exactly one automatic rebuild. If it fails, the
        // session is `.failed` and the UI offers a manual retry.
        do {
            try await buildChain(
                latitude: coordinate.latitude,
                longitude: coordinate.longitude,
                clearFirst: true)
        } catch {
            guard token == generation else { return }
            let rebuildError = error as? DVTError ?? .sessionLost
            state = .failed(rebuildError)
            await closeTransport()
            return
        }
        guard token == generation else {
            try? await transport.clearLocation()
            await closeTransport()
            state = .idle
            return
        }
        enterSimulating(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    func recheckLocation() {
        guard case var .simulating(location) = state, (location.confirmation != .pending || confirmationTask == nil) else { return }
        location.confirmation = .pending
        state = .simulating(location)
        startConfirmation(latitude: location.latitude, longitude: location.longitude)
    }

    private func startConfirmation(latitude: Double, longitude: Double) {
        confirmationTask?.cancel()
        confirmationApplyTask?.cancel()
        let provider = confirmationProvider
        let task = Task { () -> DVTConfirmation in
            await DVTSessionConfirmation.confirm(
                requestedLatitude: latitude,
                requestedLongitude: longitude,
                provider: provider)
        }
        confirmationTask = task
        confirmationApplyTask = Task {
            let result = await task.value
            guard !Task.isCancelled else { return }
            self.applyConfirmation(result)
        }
    }

    private func applyConfirmation(_ result: DVTConfirmation) {
        guard !Task.isCancelled, case var .simulating(location) = state else { return }
        switch result {
        case .confirmed:
            location.confirmation = .confirmed
            location.confirmedAt = Date()
        case let .unconfirmed(failure):
            location.confirmation = .unconfirmed(failure)
        }
        state = .simulating(location)
    }

    private func closeTransport() async {
        await transport.close()
    }
}
