// SPDX-License-Identifier: GPL-3.0-only
// Session keep-alive + disconnect detection (M13).
//
// THE RULE (audit §5.1 M13)
// -------------------------
// The moment the DVT connection drops, iOS resets the location
// immediately. The library does NOT reconnect on its own.
// Recovery is a full rebuild from M6 (pair-verify), with a
// `clear` before the new `set` — never a silent resume, and
// never a claim that the old simulated coordinate is still the
// current location.
//
// HOW IT WORKS
// ------------
// A beat re-sends the same `set` every `keepAliveInterval`
// (5 s, the most conservative public precedent — see
// `DVTTimeouts.keepAliveInterval`). Two consecutive beat
// failures (about 10 s, `keepAliveMissTolerance`) declare the
// session disconnected and invoke `onDisconnect`; the session
// then rebuilds once from M6 (see `DVTSession`).
//
// A single failed beat is NOT a disconnect: transient stalls
// happen, and tearing the session down on every hiccup would
// thrash the rebuild path. But the failure is counted, and the
// count resets on the first successful beat.
import Foundation

/// Drives the keep-alive beat loop for one live DVT session.
/// One instance per session; `stop()` is idempotent.
final class DVTKeepAlive: @unchecked Sendable {
    private let interval: TimeInterval
    private let maxConsecutiveFailures: Int
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    /// - Parameters:
    ///   - interval: seconds between beats (default 5 s).
    ///   - maxConsecutiveFailures: beats that may fail in a row
    ///     before the session is declared disconnected
    ///     (default 2, i.e. about 10 s of missed beats).
    init(
        interval: TimeInterval = DVTTimeouts.keepAliveInterval,
        maxConsecutiveFailures: Int = 2
    ) {
        self.interval = interval
        self.maxConsecutiveFailures = max(1, maxConsecutiveFailures)
    }

    /// Starts the loop. `beat` is the re-set call; `onDisconnect`
    /// fires exactly once, with the last beat error, when the
    /// failure budget is spent. Both closures are invoked off
    /// the main actor; `onDisconnect` must hop back to the
    /// session itself.
    func start(
        beat: @escaping @Sendable () async throws -> Void,
        onDisconnect: @escaping @Sendable (Error) -> Void
    ) {
        stop()
        let interval = self.interval
        let maxFailures = self.maxConsecutiveFailures
        let task = Task {
            var consecutiveFailures = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                if Task.isCancelled { break }
                do {
                    try await beat()
                    consecutiveFailures = 0
                } catch {
                    consecutiveFailures += 1
                    if consecutiveFailures >= maxFailures {
                        onDisconnect(error)
                        break
                    }
                    // One missed beat: keep going; the next beat
                    // is the retry inside the tolerance window.
                }
            }
        }
        lock.withLock { self.task = task }
    }

    func stop() {
        lock.withLock {
            task?.cancel()
            task = nil
        }
    }
}
