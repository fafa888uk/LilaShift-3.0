// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI

private struct W8NetworkCounterKey: EnvironmentKey {
    static let defaultValue: W8NetworkCounter? = nil
}

extension EnvironmentValues {
    var w8NetworkCounter: W8NetworkCounter? {
        get { self[W8NetworkCounterKey.self] }
        set { self[W8NetworkCounterKey.self] = newValue }
    }
}

@MainActor
struct W8ResourceMonitorView: View {
    @Environment(\.w8LiveChartsStore) private var injectedStore
    @State private var fallbackStore = W8LiveChartsStore()
    let startOnTrends: Bool

    init(startOnTrends: Bool = false) { self.startOnTrends = startOnTrends }

    static var title: String { LilaLanguage.localized("Resource Monitor", table: "W8Monitoring") }

    var body: some View {
        W8ResourceDashboard(store: injectedStore ?? fallbackStore, startOnTrends: startOnTrends)
            .navigationTitle(Self.title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
private struct W8ResourceDashboard: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.w8NetworkCounter) private var counter
    @ObservedObject var store: W8LiveChartsStore
    @State private var trends: Bool
    @State private var paused = false
    @State private var network = W8NetworkTotals()
    @State private var resident: UInt64?
    @State private var cpu: Double?
    @State private var temperature = ProcessInfo.processInfo.thermalState
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var lastEvent: W8PressureLevel?
    @State private var updated: Date?
    @State private var opened = ContinuousClock.now
    @State private var elapsed: Int64 = 0
    private var sampling: Bool { phase == .active && !paused }
    private var cadence: Int { W8ResourceMetrics.interval(lowPower: lowPower, thermal: temperature) }

    init(store: W8LiveChartsStore, startOnTrends: Bool) {
        self.store = store
        _trends = State(initialValue: startOnTrends)
    }

    var body: some View {
        List {
            Section {
                LilaSignatureBanner(
                    title: sampling ? LilaCopy.localized("紫序 · 常驻内存", "LilaShift · Resident memory")
                                    : LilaCopy.localized("已暂停 · 上次采样", "Paused · Last sample"),
                    value: formatMemory(resident.map { Double($0) / 1_048_576 }), detail: advice, symbol: "memorychip")
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            Section {
                Picker(LilaCopy.localized("监控视图", "Monitor view"), selection: $trends) {
                    Text(LilaCopy.localized("概览", "Overview")).tag(false)
                    Text(LilaCopy.localized("趋势", "Trends")).tag(true)
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                .listRowBackground(Color.clear)
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(sampling ? LilaCopy.localized("每 \(cadence) 秒采样", "Every \(cadence)s")
                                      : LilaCopy.localized("已暂停", "Paused"))
                        if let updated {
                            Text(updated, style: .time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button {
                        paused.toggle()
                    } label: {
                        Label(paused ? LilaCopy.localized("继续", "Resume") : LilaCopy.localized("暂停", "Pause"),
                              systemImage: paused ? "play.fill" : "pause.fill")
                    }.buttonStyle(.bordered)
                }
            }
            if trends {
                W8TrendSections(store: store, network: network)
            } else {
                processSection
                W8ScrollCadenceSection()
                memorySection
                trafficSection
            }
        }
        .lilaRefreshRateHint()
        .lilaPageBackground()
        .task(id: sampling) {
            guard sampling else { return }
            store.beginSegment()
            await sample()
        }
        .task(id: sampling) {
            guard sampling else { return }
            lastEvent = nil
            for await event in W8ResourceMetrics.pressureEvents() {
                guard !Task.isCancelled, sampling else { return }
                lastEvent = event
                store.recordPressure(level: event)
            }
        }
    }

    private var advice: String {
        if !sampling { return LilaCopy.localized("下方显示上一次记录，不是实时状态。", "These are the last readings, not live data.") }
        if temperature == .serious || temperature == .critical {
            return LilaCopy.localized("系统热负载偏高，已放慢采样。建议暂缓批量操作。", "High thermal load. Sampling slowed. Consider pausing batch work.")
        }
        if lastEvent == .critical || lastEvent == .warning {
            return LilaCopy.localized("本次收到内存压力提醒，建议先保存工作。", "Memory pressure reported. Save your work first.")
        }
        if lowPower { return LilaCopy.localized("低电量模式，已降低采样频率。", "Low Power Mode. Sampling less often.") }
        return LilaCopy.localized("只统计紫序主进程，不含隧道、小组件或其他应用。",
                                  "Main app process only. Excludes the VPN extension, widgets and other apps.")
    }

    private var processSection: some View {
        Section {
            LabeledContent(LilaCopy.localized("应用 CPU", "App CPU"),
                           value: cpu.map { String(format: "%.1f%%", $0) } ?? text("Not measured"))
            LabeledContent(LilaCopy.localized("系统热负载", "Thermal state"), value: thermalLabel)
            LabeledContent(LilaCopy.localized("低电量模式", "Low Power Mode"),
                           value: lowPower ? LilaCopy.localized("开启", "On") : LilaCopy.localized("关闭", "Off"))
            LabeledContent(LilaCopy.localized("打开至采样时长", "Page age at sample"), value: secondsText(elapsed))
        } header: { Text(LilaCopy.localized("运行状态", "Activity")) }
        footer: {
            Text(LilaCopy.localized("CPU 需连续两次采样；单核满载为 100%，多核可超过 100%。系统热负载是系统报告的等级，不是温度读数，也不代表由某个开关引起。",
                                    "CPU needs two samples. 100% is one core; multiple cores can exceed it. Thermal state is a system level, not a temperature or the effect of one setting."))
        }
    }

    private var memorySection: some View {
        Section {
            LabeledContent(LilaCopy.localized("近期峰值", "Recent peak"), value: formatMemory(store.history.highestMemoryMiB))
            LabeledContent(LilaCopy.localized("近期平均", "Recent mean"), value: formatMemory(store.history.averageMemoryMiB))
            LabeledContent(LilaCopy.localized("本段内存压力事件", "Last event in this segment"),
                           value: lastEvent.map(pressureText) ?? LilaCopy.localized("未观察到", "None observed"))
            if !store.history.pressure.isEmpty {
                DisclosureGroup(text("Memory pressure events")) {
                    ForEach(store.history.pressure.suffix(12).reversed()) { event in
                        if let pressure = W8LiveChartsHistory.level(for: event.levelValue) {
                            LabeledContent(pressureText(pressure), value: "+" + secondsText(Int64(event.offsetSeconds)))
                                .font(.footnote)
                        }
                    }
                }
            }
        } header: { Text(text("App memory")) }
        footer: {
            Text(LilaCopy.localized("近期统计来自趋势中的最近 \(store.history.memory.count) 个样本。压力记录按首次监控后的秒数显示；没有事件不代表内存充足。",
                                    "Based on the last \(store.history.memory.count) samples. Event offsets start at first monitoring; no event is not proof of ample memory."))
        }
    }

    private var trafficSection: some View {
        Section {
            LabeledContent(text("Sent"), value: byteText(network.sent))
            LabeledContent(text("Received"), value: byteText(network.received))
        } header: { Text(LilaCopy.localized("出口诊断流量", "Egress diagnostics traffic")) }
        footer: {
            Text(LilaCopy.localized("仅统计本次启动以来的出口信息查询请求与响应，不是 VPN 或手机总流量。没有计量数据时不显示为 0。",
                                    "Only measured egress lookups since app launch, not VPN or device traffic. Unmeasured is not zero."))
        }
    }

    private var thermalLabel: String {
        switch temperature {
        case .nominal: return LilaCopy.localized("正常", "Nominal")
        case .fair: return LilaCopy.localized("略高", "Fair")
        case .serious: return LilaCopy.localized("偏高", "Serious")
        case .critical: return LilaCopy.localized("很高", "Critical")
        @unknown default: return text("Not measured")
        }
    }

    private func formatMemory(_ mib: Double?) -> String {
        guard let mib else { return text("Not measured") }
        return W8LiveChartsFormatting.mebibytesText(mib)
    }

    private func sample() async {
        let clock = ContinuousClock()
        var priorCPU: Double?
        var priorTick = clock.now
        cpu = nil
        while !Task.isCancelled && sampling {
            // Constant-time process counters only. No enumeration of tasks or threads.
            let currentCPU = W8ResourceMetrics.processSeconds()
            let tick = clock.now
            let gap = priorTick.duration(to: tick).components
            cpu = W8ResourceMetrics.cpuPercent(previous: priorCPU, current: currentCPU,
                                                elapsed: Double(gap.seconds) + Double(gap.attoseconds) / 1e18)
            priorCPU = currentCPU
            priorTick = tick
            let now = Date()
            let process = ProcessInfo.processInfo
            temperature = process.thermalState
            lowPower = process.isLowPowerModeEnabled
            resident = W8ResourceMetrics.residentBytes()
            network = counter?.snapshot() ?? W8NetworkTotals()
            elapsed = opened.duration(to: tick).components.seconds
            updated = now
            store.tickRuntime(now: now)
            store.recordMemory(bytes: resident, now: now)
            store.recordTraffic(totals: network, now: now)
            do { try await clock.sleep(for: .seconds(cadence)) }
            catch { return }
        }
    }

    private func byteText(_ bytes: UInt64?) -> String {
        guard let bytes else { return text("Not measured") }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .binary)
    }

    private func secondsText(_ seconds: Int64) -> String {
        seconds.formatted(.number) + " " + text("sec")
    }

    private func pressureText(_ level: W8PressureLevel) -> String {
        switch level {
        case .normal: text("Normal")
        case .warning: text("Warning")
        case .critical: text("Critical")
        }
    }

    private func text(_ key: String) -> String {
        LilaLanguage.localized(key, table: "W8Monitoring")
    }
}
