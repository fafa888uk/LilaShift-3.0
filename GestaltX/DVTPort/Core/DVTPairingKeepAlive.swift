// SPDX-License-Identifier: GPL-3.0-only
// DVT pairing background keep-alive (fix14, 5.1.1, §7 A).
//
// THE ROOT CAUSE (diagnosis §6)
// -----------------------------
// Pairing requires the user to leave LilaShift for Settings,
// but 5.1.0 held no background keep-alive of any kind on the
// pairing path (no `BGContinuedProcessingTask`, no
// `beginBackgroundTask`, no live background-mode session).
// iOS therefore suspended the app; the accept's whole runtime
// (Rust tokio + Swift countdown/timeout) froze with the
// process; the device connected to the listening port and
// waited for a handshake reply that nobody was left to send.
//
// THE FIX (AltLoad's shape, same stack)
// --------------------------------------
// `BGContinuedProcessingTask` (iOS 17+, built for exactly
// "the user is elsewhere and the app must keep working") is
// submitted when pairing starts and completed when the accept
// returns, is cancelled, or times out. A `beginBackgroundTask`
// is held alongside it as a bridge: it only buys ~30 s, so it
// cannot cover the 120 s pairing window on its own (the
// diagnosis is explicit about that), but it covers the
// foreground-to-background transition until the BG task is
// delivered. If submitting the BG task fails, the attempt
// continues on the bridge alone and the failure is logged
// (D5) — a degraded attempt is reported, never silent.
//
// REGISTRATION
// ------------
// The task identifier must be registered early, before the app
// finishes launching (`GestaltXApp.init` calls
// `registerTaskHandler()`), and listed in
// `BGTaskSchedulerPermittedIdentifiers` in `App-Info.plist`.
// The handler stores the delivered task on the shared instance
// and installs the expiration handler, which logs the expiry
// (D5) and marks the keep-alive inactive; the pairing attempt
// itself is not resumed by the handler — the task only keeps
// the already-running process alive.
//
// TESTING
// -------
// The host depends on `DVTPairingKeepAliveProtocol`, not on
// this class: tests inject a fake that records begin/end and
// simulates expiry. The real `BGTaskScheduler` submission path
// is compile-verified by CI and device-verified by At (the
// simulator cannot reproduce the true background-suspension
// timing); the D5 diagnostic events show which leg held.
import BackgroundTasks
import Foundation
import UIKit

/// The pairing keep-alive contract the engine depends on.
/// `generation` threads the attempt number into the D5 log
/// events so a later attempt's events cannot be confused with
/// an earlier one's.
protocol DVTPairingKeepAliveProtocol: Sendable {
    /// Submits the background task and starts the bridge.
    /// Returns true when the BG task request was submitted
    /// without error (false = bridge only, logged by the host).
    func begin(generation: Int) -> Bool
    /// Completes the BG task (if held) and ends the bridge.
    /// Idempotent.
    func end(generation: Int)
    /// True between a successful `begin` and the matching `end`.
    var isActive: Bool { get }
}

/// The live pairing keep-alive: `BGContinuedProcessingTask`
/// plus a `beginBackgroundTask` bridge. One shared instance
/// serves the app; the task handler registered at launch
/// routes the delivered task to it.
final class DVTPairingKeepAlive: DVTPairingKeepAliveProtocol, @unchecked Sendable {
    /// The BG task identifier (also listed in `App-Info.plist`
    /// under `BGTaskSchedulerPermittedIdentifiers`).
    static let taskIdentifier = LilaBackgroundTaskID.resolve("com.fafa.lilashift.aurora.dvt.pairing-keepalive")

    static let shared = DVTPairingKeepAlive()

    private let lock = NSLock()
    private var backgroundTask: BGContinuedProcessingTask?
    private var bridgeTaskID: UIBackgroundTaskIdentifier = .invalid
    private var active = false
    private var currentGeneration = 0
    private static var handlerRegistered = false
    private static let handlerLock = NSLock()

    init() {}

    /// Registers the BG task handler. Must be called once, early
    /// at launch (see `GestaltXApp.init`). Safe to call
    /// repeatedly; only the first call registers.
    static func registerTaskHandler() {
        handlerLock.withLock {
            guard !handlerRegistered else { return }
            handlerRegistered = true
        }
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: taskIdentifier, using: nil
        ) { task in
            guard let continued = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            let generation = shared.lock.withLock {
                shared.backgroundTask = continued
                return shared.currentGeneration
            }
            continued.expirationHandler = {
                DVTPairingDiagnostics.shared.record(
                    .backgroundTaskExpired, generation: generation)
                shared.lock.withLock {
                    shared.backgroundTask = nil
                    shared.active = false
                }
            }
        }
    }

    func begin(generation: Int) -> Bool {
        lock.withLock {
            currentGeneration = generation
            active = true
        }
        // Bridge first: it is live immediately, while the BG
        // task is only delivered by the system after submission.
        lock.withLock {
            if bridgeTaskID == .invalid {
                bridgeTaskID = UIApplication.shared.beginBackgroundTask(
                    withName: "com.fafa.lilashift.aurora.dvt.pairing"
                ) { [weak self] in
                    self?.endBridgeTask()
                }
            }
        }
        let request = BGContinuedProcessingTaskRequest(
            identifier: Self.taskIdentifier,
            title: L(DVTStrings.Pairing.keepaliveTitle),
            subtitle: L(DVTStrings.Pairing.keepaliveSubtitle))
        do {
            try BGTaskScheduler.shared.submit(request)
            return true
        } catch {
            // The bridge still holds ~30 s; the host logs the
            // submit failure (D5) and the attempt continues.
            return false
        }
    }

    func end(generation: Int) {
        let (task, wasActive) = lock.withLock {
            let held = backgroundTask
            backgroundTask = nil
            let wasActive = active
            active = false
            return (held, wasActive)
        }
        task?.setTaskCompleted(success: true)
        endBridgeTask()
        // Idempotent: a second end (e.g. cancel racing the
        // attempt's defer) logs nothing.
        guard wasActive else { return }
        DVTPairingDiagnostics.shared.record(
            .backgroundTaskEnded, generation: generation)
    }

    var isActive: Bool {
        lock.withLock { active }
    }

    private func endBridgeTask() {
        lock.withLock {
            if bridgeTaskID != .invalid {
                UIApplication.shared.endBackgroundTask(bridgeTaskID)
                bridgeTaskID = .invalid
            }
        }
    }
}
