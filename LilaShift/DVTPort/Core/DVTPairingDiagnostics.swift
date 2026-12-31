// SPDX-License-Identifier: GPL-3.0-only
// DVT pairing diagnostics (fix14, 5.1.1, §7 D).
//
// THE GAP (diagnosis §4.2)
// ------------------------
// The 5.1.0 pairing path logged nothing: no bind address/port
// (the FFI never returned the port), no "device connected"
// signal (no callback), and the PIN callback — the one event
// Swift could have logged — had zero calls. `DVTLogger` only
// had `error()` and a DEBUG-only `debug()`; the Rust `debug!`
// sites are suppressed in production (and must stay that way:
// one of them prints the Ed25519 private key). And `NSLog`
// alone is not retrievable: At has no Mac, so a log nobody can
// read is no log at all.
//
// WHAT THIS FILE IS
// -----------------
// An in-memory, capped ring buffer of pairing events, written
// through `DVTLogger.info` (so the events also land in the
// device log) and readable in-app (see `DVTPairingView`'s
// diagnostics section) and exportable as a text file for
// sharing back (see `DVTLocationViewModel.exportDiagnostics`).
// Entries carry a timestamp, the attempt generation, the event
// kind, and non-secret metadata only: a port, a peer
// `IP:port`, a reason code. They NEVER carry a PIN, a key, a
// pairing byte, or a full identifier — the API takes a plain
// `detail` string, so the discipline is at each call site; a
// review must be able to grep the call sites and find no code
// value passed in.
//
// LIFETIME
// --------
// Entries live for the process only (never persisted, never
// uploaded). `clear()` is called when the pairing sheet's
// diagnostics are exported or dismissed with no attempt live.
import Foundation

/// One pairing-diagnostic event kind (fix14 D1–D5 + E/F).
/// The raw value is shown in the in-app diagnostics list; it
/// is a developer-facing label, not localised copy.
enum DVTPairingDiagnosticKind: String, Sendable, CaseIterable {
    /// A pairing attempt started (generation N).
    case attemptStarted
    /// D5: the background keep-alive task was submitted.
    case backgroundTaskSubmitted
    /// D5: submitting the background task failed (the attempt
    /// continues on the `beginBackgroundTask` fallback only).
    case backgroundTaskSubmitFailed
    /// D5: the system expired the background task.
    case backgroundTaskExpired
    /// D5: the background task was ended by the attempt.
    case backgroundTaskEnded
    /// C: notification authorization was refused; the banner
    /// channel is unavailable for this attempt.
    case notificationAuthorizationDenied
    /// C: the preset code was set on the FFI handle.
    case presetCodeSet
    /// D1: the Swift listener bound successfully.
    /// Detail is the port.
    case bindSucceeded
    /// The Bonjour service was published. Detail is the
    /// service instance name.
    case servicePublished
    /// Publishing the Bonjour service failed.
    /// Detail carries raw numeric system domain/code or an app-side reason.
    case servicePublishFailed
    /// D2: a device connected to the listener.
    /// Detail is the peer `IP:port`, nothing more.
    case connectionAccepted
    /// D3: the PIN callback fired. Detail is empty on purpose:
    /// only "it fired" is recorded, never the code, and never
    /// whether it matched the preset in value terms.
    case pinCallbackFired
    /// The PIN callback fired with a code different from the
    /// preset. Detail is empty: the two values are never
    /// logged; the callback code wins (it is what the device
    /// expects) and the display is updated to it.
    case presetMismatch
    /// F state 3: a connected device stayed silent past the
    /// handshake-silence threshold with no PIN callback.
    case handshakeSilenceNoted
    /// D4: the accept returned. Detail is the reason:
    /// `success`, `cancelled`, `timedOut`, or an error code.
    case acceptReturned
    /// The attempt failed before the accept started (prepare,
    /// bind, or publish). Detail names the step (`prepare`,
    /// `bind`); publish failures use `servicePublishFailed`.
    case attemptFailed
    /// The attempt was cancelled (user or countdown).
    case attemptCancelled
    /// E: a late result (PIN callback or accept return) from an
    /// already-finished attempt was discarded.
    case lateResultDiscarded
    /// E: a retry was refused because the previous accept has
    /// not returned yet.
    case retryRefused
}

/// One recorded pairing-diagnostic event.
struct DVTPairingDiagnosticEvent: Sendable, Identifiable {
    let id: UUID
    let timestamp: Date
    /// The attempt generation (see `DVTPairableHost`): lets a
    /// late event be told apart from the current attempt's.
    let generation: Int
    let kind: DVTPairingDiagnosticKind
    /// Non-secret metadata only (a port, a peer `IP:port`, a
    /// reason code). NEVER a PIN, key, pairing byte, or full
    /// identifier.
    let detail: String
}

/// The pairing-diagnostics store: one app-wide instance
/// (`shared`), read by the pairing sheet and written by the
/// pairing engine. Thread-safe; capped so a long session
/// cannot grow the log without bound.
final class DVTPairingDiagnostics: @unchecked Sendable {
    static let shared = DVTPairingDiagnostics()

    /// Maximum retained events; older entries drop off.
    static let maxEvents = 200

    private let lock = NSLock()
    private var events: [DVTPairingDiagnosticEvent] = []

    init() {}

    /// Records one event and mirrors it to the device log.
    /// `detail` must never contain secret material.
    func record(
        _ kind: DVTPairingDiagnosticKind,
        generation: Int,
        detail: String = ""
    ) {
        let event = DVTPairingDiagnosticEvent(
            id: UUID(), timestamp: Date(), generation: generation,
            kind: kind, detail: detail)
        lock.withLock {
            events.append(event)
            if events.count > Self.maxEvents {
                events.removeFirst(events.count - Self.maxEvents)
            }
        }
        if detail.isEmpty {
            DVTLogger.info(
                "pairing gen=\(generation) \(kind.rawValue)")
        } else {
            DVTLogger.info(
                "pairing gen=\(generation) \(kind.rawValue) \(detail)")
        }
    }

    /// A snapshot of the retained events, oldest first.
    var entries: [DVTPairingDiagnosticEvent] {
        lock.withLock { events }
    }

    /// The export text (one line per event, oldest first).
    /// Contains no secret material by construction.
    func exportText() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return lock.withLock {
            events.map { event in
                let time = formatter.string(from: event.timestamp)
                if event.detail.isEmpty {
                    return "\(time) [gen \(event.generation)] \(event.kind.rawValue)"
                }
                return "\(time) [gen \(event.generation)] \(event.kind.rawValue) \(event.detail)"
            }.joined(separator: "\n")
        }
    }

    func clear() {
        lock.withLock { events.removeAll() }
    }
}
