// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// Only adjacent display-link callbacks in the same active scroll count.
/// Interactions, animation and deceleration can form one continuous segment.
/// Idle time, screen changes and the first callback are not frame durations.
struct W8ScrollCadence {
    static let capacity = 8_192
    struct Report: Equatable {
        let count: Int
        let duration: TimeInterval
        let longGaps: Int
        let p95: TimeInterval
        let longest: TimeInterval
        var callbacksPerSecond: Double { Double(count) / duration }
    }
    private var previous: TimeInterval?
    private var intervals: [TimeInterval] = []

    init() { intervals.reserveCapacity(Self.capacity) }

    mutating func split() { previous = nil }

    mutating func record(_ timestamp: TimeInterval) {
        guard timestamp.isFinite, timestamp >= 0 else { split(); return }
        defer { previous = timestamp }
        guard let previous, intervals.count < Self.capacity else { return }
        let elapsed = timestamp - previous
        guard elapsed.isFinite, elapsed > 0 else { return }
        intervals.append(elapsed)
    }

    /// Sort only after the user stops the session, never per frame.
    func report() -> Report? {
        guard !intervals.isEmpty else { return nil }
        let duration = intervals.reduce(0, +)
        guard duration.isFinite, duration > 0 else { return nil }
        let sorted = intervals.sorted()
        return Report(count: sorted.count, duration: duration,
                      longGaps: sorted.filter { $0 > 0.020_001 }.count,
                      p95: sorted[(sorted.count * 95 - 1) / 100],
                      longest: sorted[sorted.count - 1])
    }
}

/// A tab transition can briefly leave two pages visible. The departing
/// page must never invalidate the incoming page's display link.
struct ScrollHintOwners {
    private var owners: Set<UUID> = []
    var isEmpty: Bool { owners.isEmpty }
    mutating func activate(_ id: UUID) { owners.insert(id) }
    mutating func release(_ id: UUID) { owners.remove(id) }
    mutating func clear() { owners.removeAll() }
}

struct W8ScrollCadenceSection: View {
    @ObservedObject private var monitor = RefreshRateHint.shared

    var body: some View {
        Section {
            if monitor.recording {
                Label(LilaCopy.localized("采样中 · 可切到首页或其他列表滚动", "Recording · scroll Home or other lists"),
                      systemImage: "waveform.path.ecg")
                    .font(.subheadline)
            } else if let result = monitor.lastReport {
                LabeledContent(LilaCopy.localized("平均回调频率", "Mean callback rate"),
                               value: String(format: "%.1f Hz", result.callbacksPerSecond))
                LabeledContent(LilaCopy.localized("第 95 百分位间隔", "95th percentile gap"),
                               value: milliseconds(result.p95))
                LabeledContent(LilaCopy.localized("最长间隔", "Longest gap"), value: milliseconds(result.longest))
                LabeledContent(LilaCopy.localized("超过 20 ms", "Over 20 ms"),
                               value: "\(result.longGaps) / \(result.count)")
                LabeledContent(LilaCopy.localized("有效滚动时间", "Measured scroll time"),
                               value: String(format: "%.2f s", result.duration))
            }
            if !monitor.recording, let reason = monitor.lastStop {
                if reason == .limited {
                    Text(LilaCopy.localized("低电量模式或设备温度限制了采样。", "Sampling limited by Low Power Mode or device temperature."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else if reason == .inactive {
                    Text(LilaCopy.localized("应用离开前台，已停止采样。", "Sampling stopped when the app became inactive."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else if monitor.lastReport == nil {
                    Text(LilaCopy.localized("未采到连续滚动间隔。请开始后上下滑动列表。", "No consecutive samples. Start again and scroll a list."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Button {
                if monitor.recording { monitor.finishCapture(.manual) }
                else { monitor.startCapture() }
            } label: {
                Label(monitor.recording
                      ? LilaCopy.localized("停止采样", "Stop sampling")
                      : LilaCopy.localized("开始 30 秒采样", "Sample for 30 seconds"),
                      systemImage: monitor.recording ? "stop.circle" : "play.circle")
            }
            .accessibilityIdentifier("resource-scroll-sample")
        } header: {
            Text(LilaCopy.localized("滚动流畅度", "Scroll responsiveness"))
        } footer: {
            Text(LilaCopy.localized(
                "仅在紫序已接入的页面滚动时统计主线程显示回调间隔，停留时间不计入。结果仅保留在内存中，不等于实际渲染帧率。",
                "Counts main-thread display-link intervals while scrolling supported LilaShift pages, excluding idle time. In memory only. This is not rendered FPS."))
        }
    }

    private func milliseconds(_ value: TimeInterval) -> String {
        String(format: "%.1f ms", value * 1_000)
    }
}
