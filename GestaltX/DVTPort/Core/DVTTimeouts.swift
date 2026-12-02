// SPDX-License-Identifier: GPL-3.0-only
// DVT call-layer timeouts (audit §5.3).
//
// WHY THIS FILE EXISTS
// -------------------
// The idevice Rust core has almost no timeouts on the pairing /
// DVT paths: reads wait forever, and only TCP connects are wrapped
// in `run_global_timeout` (default 5 s, set by
// `idevice_set_global_timeout`). So every "waiting" state must be
// bounded on the Swift side, or "stuck" becomes a silent failure.
// A Swift-level timeout unblocks the *waiter*; it cannot cancel
// the underlying blocking FFI call (the FFI thread runs to
// completion and its handles are freed afterwards; a late result
// is discarded, never applied).
//
// VALUES
// ------
// - Values marked "audit" come from the audit / upstream docs.
// - Values marked "chosen" are this implementer's choice, with
//   the basis stated; none of them has been validated on
//   iOS 27.0.1 and the UI must never present them as measured.
import Foundation

/// One step of the DVT chain. Timeouts and error mapping are
/// per-stage: the same FFI error means different things before
/// the tunnel exists (VPN unreachable) and after it (session lost).
enum DVTStage: String, Sendable, CaseIterable {
    case pairVerify
    case tunnelCreate
    case rsdHandshake
    case dtxHandshake
    case openChannel
    case setLocation
    case clearLocation
    case pairingAccept
    case loopbackProbe
    case confirmation

    /// The call-layer timeout for this stage, in seconds.
    var timeout: TimeInterval {
        switch self {
        case .pairVerify: return DVTTimeouts.pairVerify
        case .tunnelCreate: return DVTTimeouts.tunnelCreate
        case .rsdHandshake: return DVTTimeouts.rsdHandshake
        case .dtxHandshake: return DVTTimeouts.dtxHandshake
        case .openChannel: return DVTTimeouts.openChannel
        case .setLocation: return DVTTimeouts.setLocation
        case .clearLocation: return DVTTimeouts.clearLocation
        case .pairingAccept: return DVTTimeouts.pairingAcceptHardBackstop
        case .loopbackProbe: return DVTTimeouts.loopbackProbe
        case .confirmation: return DVTTimeouts.confirmation
        }
    }
}

/// Call-layer timeouts and keep-alive / countdown constants.
/// All values in seconds unless noted.
enum DVTTimeouts {
    /// FFI-side TCP-connect timeout (`idevice_set_global_timeout`).
    /// Audit §5.3: the only timeout the library itself applies.
    static let ffiGlobalTCPConnect: UInt64 = 5

    /// RSD handshake (peer_info, 10 s in pymobiledevice3).
    /// Audit §2.2.
    static let rsdHandshake: TimeInterval = 10

    /// DTX capability handshake (15 s in pymobiledevice3).
    /// Audit §2.2. Covers `remote_server_connect_rsd`, whose
    /// internal `read_message(0)` is unbounded in the FFI.
    static let dtxHandshake: TimeInterval = 15

    /// Opening the LocationSimulation channel
    /// (`location_simulation_new` / `make_channel`). Chosen:
    /// same order as the DTX handshake it follows.
    static let openChannel: TimeInterval = 15

    /// Standalone pair-verify (`rppairing_pair_network`, M6).
    /// Chosen: same order as the RSD handshake.
    static let pairVerify: TimeInterval = 10

    /// Whole `tunnel_create_rppairing` call (TCP connect +
    /// pair-verify/setup + TLS-PSK listener + RSD handshake).
    /// Chosen: sum of its stages with headroom. The FFI call is
    /// atomic from Swift's side, so per-stage timeouts inside it
    /// are impossible; this is the total bound.
    static let tunnelCreate: TimeInterval = 30

    /// `location_simulation_set`. Chosen: same order as RSD.
    static let setLocation: TimeInterval = 10

    /// `location_simulation_clear`. Chosen: same order as set.
    /// Clear runs best-effort on teardown: a timeout still frees
    /// the handles, because dropping the connection resets the
    /// location anyway (M13).
    static let clearLocation: TimeInterval = 10

    /// TCP probe of the loopback RemotePairing port
    /// (`10.7.0.1:49152`, implementer two's Layer B). Chosen:
    /// matches the FFI TCP-connect timeout.
    static let loopbackProbe: TimeInterval = 5

    /// Pairing-code countdown shown to the user (M7/M8).
    /// Audit §5.1: "UI 层必须加倒计时（如 120 秒）+ 取消按钮".
    /// At zero the accept is cancelled via the FFI cancel token.
    static let pairingCountdown: TimeInterval = 120

    /// Hard backstop for the whole `pairable_host_accept` call.
    /// Chosen: countdown + 60 s for the FFI to unwind after the
    /// cancel signal. If this fires, the accept is abandoned and
    /// the session reports a timeout; the late FFI result is
    /// discarded.
    static let pairingAcceptHardBackstop: TimeInterval = 180

    /// Grace after the pairing countdown before the backstop
    /// abandons the waiter. The backstop budget is
    /// `pairingCountdown + pairingAcceptGrace` (= 180 s, the
    /// `pairingAcceptHardBackstop` above). The split accept
    /// (fix14) has no FFI cancel token, so this grace is the
    /// only bound on an accept already in flight when the
    /// countdown expires: the listener is closed at zero, and
    /// the waiter is abandoned when the grace runs out.
    static let pairingAcceptGrace: TimeInterval = 60

    /// How long a connected device may stay silent (no PIN
    /// callback) before the pairing UI says so (fix14, F state
    /// 3). Chosen: long enough for the handshake + M1 round
    /// trip on a local network, short enough that "connected
    /// but nothing happens" is named instead of spinning.
    static let pairingHandshakeSilenceThreshold: TimeInterval = 15

    /// How long the Bonjour publication may take to answer
    /// (fix14, B). `NetService` publish is delegate-driven; a
    /// publish that never answers is a failure, not a hang.
    /// Chosen: local mDNS publication answers in well under a
    /// second when the network is up.
    static let pairingPublish: TimeInterval = 10

    /// Session-level effectiveness confirmation
    /// (own CoreLocation read-back). Chosen: long enough for one
    /// `requestLocation` round-trip, short enough to fail visibly.
    static let confirmation: TimeInterval = 15

    /// Keep-alive re-set interval (M13). Chosen: 5 s, the most
    /// conservative public precedent (LocSim / idevice CLI
    /// re-send `set` every 5 s; GeoPort uses an 8 s RSD
    /// heartbeat). The real iOS 27.0.1 reset window is
    /// UNVERIFIED; this value must be re-tuned from real-device
    /// behaviour, never presented as measured.
    static let keepAliveInterval: TimeInterval = 5

    /// How long a missed keep-alive beat is tolerated before the
    /// session is declared disconnected. Chosen: two missed
    /// beats (one re-set retry inside the window).
    static let keepAliveMissTolerance: TimeInterval = 10
}

/// Runs `operation` with a call-layer timeout. On timeout the
/// waiter throws `DVTError.timedOut(stage:after:)`; the operation
/// itself keeps running to completion on its own task (an FFI
/// call in flight cannot be cancelled) and its result is
/// discarded. Callers must therefore treat a timeout as
/// "outcome unknown, session unusable" and tear the session
/// down, never as "the call did not happen".
///
/// MECHANISM (Tests #564): the timeout is a dispatch timer
/// that resumes the continuation itself. A task-group race
/// against a sleep task does NOT bound this call — a task
/// group waits for its stuck child even after `cancelAll()`,
/// so a hung FFI call would hang the waiter forever (the
/// same flaw that hung the loopback probe for 48 minutes in
/// #564). Cancelling the waiter does not propagate into the
/// operation task; an FFI call ignores cancellation anyway.
func withDVTTimeout<T: Sendable>(
    stage: DVTStage,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withDVTTimeoutBudget(
        seconds: stage.timeout, stage: stage, operation: operation)
}

/// Same mechanism as `withDVTTimeout`, but with an explicit
/// budget instead of the stage default. The pairing accept
/// (fix14) uses it with `countdown + grace`: the countdown
/// (120 s) is the user-visible budget and the grace (60 s) is
/// the unwind allowance, so the waiter is abandoned at the
/// same 180 s the old stage budget gave — but the budget is
/// now a testable parameter instead of a fixed stage value.
func withDVTTimeoutBudget<T: Sendable>(
    seconds: TimeInterval,
    stage: DVTStage,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    return try await withCheckedThrowingContinuation { continuation in
        let once = DVTResumeGuard()
        let task = Task {
            do {
                let value = try await operation()
                if once.take() { continuation.resume(returning: value) }
            } catch {
                if once.take() { continuation.resume(throwing: error) }
            }
        }
        let timer = DispatchWorkItem {
            if once.take() {
                task.cancel()
                continuation.resume(
                    throwing: DVTError.timedOut(stage: stage, after: seconds))
            }
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(
            deadline: .now() + seconds, execute: timer)
    }
}

/// Exactly-once resume flag for continuations raced against
/// a timeout. The timeout and the completion path both call
/// `take()`; only the first caller owns the resume, so a late
/// timer (or a late callback) can never resume twice. Used by
/// `withDVTTimeout`, `DVTLoopbackProbe`, and the CoreLocation
/// one-shot read — every place where a timeout must force a
/// continuation to complete (see Tests #564).
final class DVTResumeGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false

    /// Returns true exactly once: the first caller owns the resume.
    func take() -> Bool {
        lock.withLock {
            guard !resumed else { return false }
            resumed = true
            return true
        }
    }
}

/// A user-visible countdown (pairing code, M7/M8): ticks once a
/// second, fires `onExpire` at zero, and can be cancelled.
/// The countdown is the mechanism that turns "no device ever
/// connects" (the FFI accept has no timeout of its own) into an
/// explicit timeout state instead of a silent wait.
final class DVTCountdown: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var remaining: TimeInterval

    /// Seconds left. Read from any thread.
    var secondsRemaining: TimeInterval {
        lock.withLock { remaining }
    }

    init(duration: TimeInterval) {
        self.remaining = duration
    }

    /// Starts ticking. `onTick` receives the seconds remaining
    /// (including the starting value, immediately); `onExpire`
    /// runs once at zero. Both are invoked on the main actor.
    func start(
        onTick: @escaping @MainActor (TimeInterval) -> Void,
        onExpire: @escaping @MainActor () -> Void
    ) {
        lock.withLock { self.task?.cancel() }
        let duration = remaining
        let task = Task { @MainActor in
            var left = duration
            await onTick(left)
            while left > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                left -= 1
                await onTick(left)
            }
            await onExpire()
        }
        lock.withLock { self.task = task }
    }

    func cancel() {
        lock.withLock {
            task?.cancel()
            task = nil
        }
    }
}
