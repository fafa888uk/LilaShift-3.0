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
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.w8NetworkCounter) private var counter
    @Environment(\.w8LiveChartsStore) private var injectedStore
    @StateObject private var fallbackStore = W8LiveChartsStore()
    @State private var network = W8NetworkTotals()

    /// The app-level store when the app injected one; a local
    /// store otherwise, so the page still works standalone.
    private var store: W8LiveChartsStore { injectedStore ?? fallbackStore }

    static var title: String { L("Live Monitoring Charts") }

    var body: some View {
        List {
            memorySection
            pressureSection
            trafficSection
            runtimeSection
        }
        .navigationTitle(Self.title)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await sampleLoop()
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await runtimeLoop()
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            for await level in W8ResourceMetrics.pressureEvents() {
                guard !Task.isCancelled else { return }
                store.recordPressure(level: level)
            }
        }
    }

    private var memorySection: some View {
        Section {
            LabeledContent(L("Current memory"), value: mebibytesText(store.history.currentMemoryMiB))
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
                        y: .value(L("Memory in MiB"), point.mebibytes)
                    )
                    .foregroundStyle(Color.accentColor)
                    AreaMark(
                        x: .value(L("Session seconds"), point.offsetSeconds),
                        y: .value(L("Memory in MiB"), point.mebibytes)
                    )
                    .foregroundStyle(Color.accentColor.opacity(0.15))
                }
                .frame(height: 146)
            }
        } header: {
            Text(L("App memory curve"))
        } footer: {
            Text(L("Scope: this app's own resident memory (task_info resident_size), not whole-device RAM. Samples every 2 seconds while this page is open, keeping the latest 120 points (about 4 minutes)."))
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
                    LineMark(
                        x: .value(L("Session seconds"), point.offsetSeconds),
                        y: .value(L("Pressure level"), point.levelValue)
                    )
                    .foregroundStyle(Color.orange)
                    .interpolationMethod(.stepStart)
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
                        y: .value(L("Cumulative MiB"), Double(point.sentBytes) / 1_048_576)
                    )
                    .foregroundStyle(.blue)
                    LineMark(
                        x: .value(L("Session seconds"), point.offsetSeconds),
                        y: .value(L("Cumulative MiB"), Double(point.receivedBytes) / 1_048_576)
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

    private func sampleLoop() async {
        let clock = ContinuousClock()
        while !Task.isCancelled {
            store.tickRuntime()
            network = counter?.snapshot() ?? W8NetworkTotals()
            store.recordMemory(bytes: W8ResourceMetrics.residentBytes())
            store.recordTraffic(totals: network)
            do {
                try await clock.sleep(for: .seconds(2))
            } catch {
                return
            }
        }
    }

    private func runtimeLoop() async {
        let clock = ContinuousClock()
        while !Task.isCancelled {
            store.tickRuntime()
            do {
                try await clock.sleep(for: .seconds(1))
            } catch {
                return
            }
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
