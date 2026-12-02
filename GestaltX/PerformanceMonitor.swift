// SPDX-License-Identifier: GPL-3.0-only
// Real performance measurement (Stage 3, ADR-2-12).
//
// Records real durations, nothing else: no estimated FPS, no
// improvement percentages, no invented numbers. Stage 3 is only the
// stake — the monitor and its tests — wiring it into views is Stage 9,
// where the numbers it reports are the evidence for the audit's
// TO-MEASURE items. There is no shared singleton (ADR-2-04 allows
// only SharedApplicationInventory.shared); callers own an instance.
import Foundation

actor PerformanceMonitor {
    /// Maximum samples kept per label (5.1.3, ported to Aurora from
    /// PR #28 / ca3372a). Long-running sessions must not grow the
    /// sample arrays without bound: once a label is full, the oldest
    /// samples are dropped first, so `samples(for:)` always returns
    /// the most recent measurements in recording order.
    static let maxSamplesPerLabel = 512

    private var recorded: [String: [TimeInterval]] = [:]

    /// Runs the work and records how long it took, in seconds.
    func measure<T>(label: String, work: () throws -> T) rethrows -> T {
        let start = DispatchTime.now().uptimeNanoseconds
        let result = try work()
        record(label: label, duration: durationSince(start))
        return result
    }

    /// Async variant of `measure(label:work:)`.
    func measure<T>(label: String, work: () async throws -> T) async rethrows -> T {
        let start = DispatchTime.now().uptimeNanoseconds
        let result = try await work()
        record(label: label, duration: durationSince(start))
        return result
    }

    /// Records one observed duration, in seconds. Keeps at most
    /// `maxSamplesPerLabel` samples per label, dropping the oldest.
    func record(label: String, duration: TimeInterval) {
        var samples = recorded[label, default: []]
        samples.append(duration)
        if samples.count > Self.maxSamplesPerLabel {
            samples.removeFirst(samples.count - Self.maxSamplesPerLabel)
        }
        recorded[label] = samples
    }

    /// The recorded durations for a label, in recording order.
    func samples(for label: String) -> [TimeInterval] {
        recorded[label] ?? []
    }

    /// The labels with at least one recorded sample, sorted.
    func labels() -> [String] {
        recorded.keys.sorted()
    }

    /// Drops the samples for one label, or all labels when nil.
    func reset(label: String? = nil) {
        if let label { recorded[label] = nil } else { recorded.removeAll() }
    }

    private func durationSince(_ start: UInt64) -> TimeInterval {
        TimeInterval(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
    }
}
