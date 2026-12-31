// SPDX-License-Identifier: GPL-3.0-only
// W8 live monitoring charts (LilaShift 5.0.0, Wave 2 W8): the data
// behind the real-time charts page. Sampling reuses the merged
// W8ResourceMetrics collectors (own-process resident memory,
// DispatchSource memory-pressure events, URLSession traffic
// totals); this file only keeps the sampled series and the
// app-launch instant. It never reads another app.
import Combine
import Foundation
import SwiftUI

/// One own-memory sample: seconds since monitoring started and
/// the resident size in MiB.
struct W8LiveChartsMemorySample: Equatable, Identifiable, Sendable {
    let id = UUID()
    let offsetSeconds: Double
    let mebibytes: Double
    var segment: Int = 0
}

/// One memory-pressure sample: seconds since monitoring started
/// and the level as 0 (normal), 1 (warning), 2 (critical).
struct W8LiveChartsPressureSample: Equatable, Identifiable, Sendable {
    let id = UUID()
    let offsetSeconds: Double
    let levelValue: Int
}

/// One cumulative-traffic sample: seconds since monitoring
/// started and the URLSession totals since app launch.
struct W8LiveChartsTrafficSample: Equatable, Identifiable, Sendable {
    let id = UUID()
    let offsetSeconds: Double
    let sentBytes: UInt64
    let receivedBytes: UInt64
    var segment: Int = 0
}

/// The sampled series behind the charts page. A plain value type
/// on purpose: every rule (window trimming, stats, level
/// mapping) is unit-testable without a timer or a view.
struct W8LiveChartsHistory: Equatable, Sendable {
    /// Samples are taken about every 2 seconds, so 120 points
    /// cover about 4 minutes of monitoring.
    static let maxPoints = 120

    private(set) var memory: [W8LiveChartsMemorySample] = []
    private(set) var pressure: [W8LiveChartsPressureSample] = []
    private(set) var traffic: [W8LiveChartsTrafficSample] = []

    private struct MemoryStats: Equatable, Sendable {
        var min: Double
        var max: Double
        var mean: Double
    }
    private var memoryStats: MemoryStats?
    private(set) var segment = 0

    mutating func beginSegment() { segment &+= 1 }

    mutating func recordMemory(offsetSeconds: Double, mebibytes: Double) {
        memory.append(.init(offsetSeconds: offsetSeconds, mebibytes: mebibytes, segment: segment))
        Self.trim(&memory)
        // The chart can redraw for unrelated traffic, pressure and runtime
        // changes. Calculate the summary once per actual memory sample.
        var minValue = memory[0].mebibytes
        var maxValue = minValue
        var sum = 0.0
        for sample in memory {
            minValue = min(minValue, sample.mebibytes)
            maxValue = max(maxValue, sample.mebibytes)
            sum += sample.mebibytes
        }
        memoryStats = MemoryStats(min: minValue, max: maxValue, mean: sum / Double(memory.count))
    }

    mutating func recordPressure(offsetSeconds: Double, level: W8PressureLevel) {
        pressure.append(.init(offsetSeconds: offsetSeconds, levelValue: Self.levelValue(level)))
        Self.trim(&pressure)
    }

    /// Only appends when both totals were actually measured; an
    /// unmeasured (nil) total is never recorded as zero.
    mutating func recordTraffic(offsetSeconds: Double, totals: W8NetworkTotals) {
        guard let sent = totals.sent, let received = totals.received else { return }
        traffic.append(.init(offsetSeconds: offsetSeconds, sentBytes: sent, receivedBytes: received, segment: segment))
        Self.trim(&traffic)
    }

    private static func trim<Element>(_ points: inout [Element]) {
        if points.count > Self.maxPoints {
            points.removeFirst(points.count - Self.maxPoints)
        }
    }

    var currentMemoryMiB: Double? { memory.last?.mebibytes }
    var lowestMemoryMiB: Double? { memoryStats?.min }
    var highestMemoryMiB: Double? { memoryStats?.max }
    var averageMemoryMiB: Double? { memoryStats?.mean }

    var pressureEventCounts: (normal: Int, warning: Int, critical: Int) {
        var normal = 0
        var warning = 0
        var critical = 0
        for point in pressure {
            switch point.levelValue {
            case 0: normal += 1
            case 1: warning += 1
            default: critical += 1
            }
        }
        return (normal, warning, critical)
    }

    var latestPressureLevel: W8PressureLevel? {
        guard let value = pressure.last?.levelValue else { return nil }
        return Self.level(for: value)
    }

    var latestTraffic: W8LiveChartsTrafficSample? { traffic.last }

    static func levelValue(_ level: W8PressureLevel) -> Int {
        switch level {
        case .normal: return 0
        case .warning: return 1
        case .critical: return 2
        }
    }

    static func level(for value: Int) -> W8PressureLevel? {
        switch value {
        case 0: return .normal
        case 1: return .warning
        case 2: return .critical
        default: return nil
        }
    }
}

/// Pure text formatting for the charts page. Kept free of
/// localization so the rules are unit-testable; the view adds
/// the localized labels around these values.
enum W8LiveChartsFormatting {
    /// "01:23:45" for 5025 seconds; hours grow past 99 without wrapping.
    static func runtimeText(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, secs)
    }

    /// One decimal place in a fixed locale, e.g. "123.4 MiB".
    static func mebibytesText(_ mebibytes: Double) -> String {
        String(format: "%.1f MiB", locale: Locale(identifier: "en_US_POSIX"), mebibytes)
    }
}

private struct W8LiveChartsStoreKey: EnvironmentKey {
    static let defaultValue: W8LiveChartsStore? = nil
}

extension EnvironmentValues {
    var w8LiveChartsStore: W8LiveChartsStore? {
        get { self[W8LiveChartsStoreKey.self] }
        set { self[W8LiveChartsStoreKey.self] = newValue }
    }
}

/// The live-charts session, created once with the app so
/// `launchedAt` is the app-launch instant (within app-start
/// time) and `runtimeSeconds` is the app runtime, not system
/// uptime. The view drives sampling; the store only holds state
/// and turns samples into series.
@MainActor
final class W8LiveChartsStore: ObservableObject {
    /// Captured when the app creates the store at launch.
    let launchedAt: Date

    @Published private(set) var history = W8LiveChartsHistory()
    @Published private(set) var runtimeSeconds: Int = 0
    @Published private(set) var monitoringStartedAt: Date?

    init(launchedAt: Date = Date()) {
        self.launchedAt = launchedAt
    }

    func tickRuntime(now: Date = Date()) {
        let seconds = max(0, Int(now.timeIntervalSince(launchedAt)))
        if seconds != runtimeSeconds { runtimeSeconds = seconds }
    }

    /// Marks the start of the sampling window (first call wins)
    /// and returns the offset of `now` within it.
    @discardableResult
    func offsetSeconds(now: Date = Date()) -> Double {
        if monitoringStartedAt == nil { monitoringStartedAt = now }
        guard let start = monitoringStartedAt else { return 0 }
        return max(0, now.timeIntervalSince(start))
    }

    func beginSegment() { history.beginSegment() }

    func recordMemory(bytes: UInt64?, now: Date = Date()) {
        guard let bytes else { return }
        let offset = offsetSeconds(now: now)
        history.recordMemory(offsetSeconds: offset, mebibytes: Double(bytes) / 1_048_576)
    }

    func recordPressure(level: W8PressureLevel, now: Date = Date()) {
        let offset = offsetSeconds(now: now)
        history.recordPressure(offsetSeconds: offset, level: level)
    }

    func recordTraffic(totals: W8NetworkTotals, now: Date = Date()) {
        guard totals.sent != nil, totals.received != nil else { return }
        let offset = offsetSeconds(now: now)
        history.recordTraffic(offsetSeconds: offset, totals: totals)
    }
}
