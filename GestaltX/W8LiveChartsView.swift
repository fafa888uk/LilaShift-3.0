// SPDX-License-Identifier: GPL-3.0-only
// W8 live monitoring charts (LilaShift 5.0.0, Wave 2 W8): the
// real-time charts page on top of the merged W8ResourceMetrics
// collectors. Four blocks, each with its scope stated in its
// footer: own-memory curve, memory-pressure trend, cumulative
// traffic, app runtime. Reads this app only — never another app.
import Charts
import Foundation
import SwiftUI

@MainActor
struct W8LiveChartsView: View {
    static var title: String { L("Live Monitoring Charts") }

    // Existing favorites and deep links open the trends segment directly.
    var body: some View { W8ResourceMonitorView(startOnTrends: true) }
}

@MainActor
struct W8TrendSections: View {
    let store: W8LiveChartsStore
    let network: W8NetworkTotals

    var body: some View {
        memorySection
        pressureSection
        trafficSection
        runtimeSection
    }

    private var memorySection: some View {
        Section {
            LabeledContent(LilaCopy.localized("最近一次采样", "Latest sample"), value: mebibytesText(store.history.currentMemoryMiB))
            LabeledContent(L("Lowest memory"), value: mebibytesText(store.history.lowestMemoryMiB))
            LabeledContent(L("Highest memory"), value: mebibytesText(store.history.highestMemoryMiB))
            LabeledContent(L("Average memory"), value: mebibytesText(store.history.averageMemoryMiB))
            LabeledContent(L("Samples"), value: String(store.history.memory.count))
            if store.history.memory.isEmpty {
                Text(L("No samples yet"))
                    .foregroundStyle(.secondary)
            } else {
                Chart(store.history.memory) { point in
                    LineMark(
                        x: .value(L("Session seconds"), point.offsetSeconds),
                        y: .value(L("Memory in MiB"), point.mebibytes),
                        series: .value("Segment", point.segment)
                    ).foregroundStyle(LilaColors.brand)
                    if point.id == store.history.memory.last?.id {
                        PointMark(
                            x: .value(L("Session seconds"), point.offsetSeconds),
                            y: .value(L("Memory in MiB"), point.mebibytes)
                        ).foregroundStyle(LilaColors.brand)
                    }
                }
                .frame(height: 146)
            }
        } header: {
            Text(L("App memory curve"))
        } footer: {
            Text(LilaCopy.localized(
                "只记录紫序主进程，保留最近 \(W8LiveChartsHistory.maxPoints) 个样本。暂停、离开页面或进入后台不会补点，曲线分段显示。",
                "Only this process, last \(W8LiveChartsHistory.maxPoints) samples. Breaks show pauses or time away from this view."))
        }
    }

    private var pressureSection: some View {
        Section {
            let counts = store.history.pressureEventCounts
            LabeledContent(L("Pressure events"), value: String(store.history.pressure.count))
            LabeledContent(L("Normal"), value: String(counts.normal))
            LabeledContent(L("Warning"), value: String(counts.warning))
            LabeledContent(L("Critical"), value: String(counts.critical))
            if store.history.pressure.isEmpty {
                Text(L("No pressure events observed yet"))
                    .foregroundStyle(.secondary)
            } else {
                Chart(store.history.pressure) { point in
                    PointMark(
                        x: .value(L("Session seconds"), point.offsetSeconds),
                        y: .value(L("Pressure level"), point.levelValue)
                    )
                    .foregroundStyle(Color.orange)
                }
                .chartYScale(domain: 0...2)
                .frame(height: 120)
            }
        } header: {
            Text(L("Memory pressure trend"))
        } footer: {
            Text(L("Scope: system memory-pressure events (DispatchSource memory-pressure source). 0 is normal, 1 is warning, 2 is critical. Only changes observed while this page is open are recorded; no event does not mean normal. Pressure cannot be attributed to one app."))
        }
    }

    private var trafficSection: some View {
        Section {
            LabeledContent(L("Sent"), value: byteText(network.sent))
            LabeledContent(L("Received"), value: byteText(network.received))
            if store.history.traffic.isEmpty {
                Text(L("No samples yet"))
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 16) {
                    legendDot(.blue, label: L("Sent"))
                    legendDot(.green, label: L("Received"))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Chart(store.history.traffic) { point in
                    LineMark(
                        x: .value(L("Session seconds"), point.offsetSeconds),
                        y: .value(L("Cumulative MiB"), Double(point.sentBytes) / 1_048_576),
                        series: .value("Segment", "sent-" + String(point.segment))
                    )
                    .foregroundStyle(.blue)
                    LineMark(
                        x: .value(L("Session seconds"), point.offsetSeconds),
                        y: .value(L("Cumulative MiB"), Double(point.receivedBytes) / 1_048_576),
                        series: .value("Segment", "received-" + String(point.segment))
                    )
                    .foregroundStyle(.green)
                }
                .frame(height: 146)
            }
        } header: {
            Text(L("Cumulative traffic"))
        } footer: {
            Text(L("Scope: RIPEstat HTTPS diagnostic traffic through URLSession since app launch (request and response header plus body bytes). Excludes cache hits, ping, traceroute, and other apps."))
        }
    }

    private var runtimeSection: some View {
        Section {
            LabeledContent(L("App runtime"), value: W8LiveChartsFormatting.runtimeText(seconds: store.runtimeSeconds))
            LabeledContent(L("Started at"), value: store.launchedAt.formatted(date: .abbreviated, time: .shortened))
        } header: {
            Text(L("App runtime"))
        } footer: {
            Text(L("Scope: time since this app launch (the monitor is created with the app). This is not system uptime; the error is within app launch time."))
        }
    }

    private func legendDot(_ color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
        }
    }

    private func mebibytesText(_ mebibytes: Double?) -> String {
        guard let mebibytes else { return L("Not measured") }
        return W8LiveChartsFormatting.mebibytesText(mebibytes)
    }

    private func byteText(_ bytes: UInt64?) -> String {
        guard let bytes else { return L("Not measured") }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .binary)
    }
}
