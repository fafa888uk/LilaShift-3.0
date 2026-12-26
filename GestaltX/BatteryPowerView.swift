// SPDX-License-Identifier: GPL-3.0-only
//
//  BatteryPowerView.swift
//  电池功率诊断 page: adapter rating/ceiling and USB-PD profile
//  menu from powerd, cell-side power/health/temperature from
//  the read-only powerlog, and in-page sampling history.
//  Adapter ceiling is labelled as a negotiated limit, never as
//  live input power. No thermal-control claim is made.

import Combine
import SwiftUI

@MainActor
final class BatteryPowerModel: ObservableObject {
    @Published private(set) var reading: BatteryPowerReading?
    @Published private(set) var history = BatteryPowerHistory()
    @Published private(set) var sampling = false
    private var task: Task<Void, Never>?

    private var refreshing = false

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        Task {
            defer { refreshing = false }
            let value = await Task.detached(priority: .userInitiated) {
                BatteryPowerReader.read()
            }.value
            // Percent comes from powerd (or the raw gauge ratio
            // when the registry is readable). UIDevice is NOT
            // used: its level is 5%-granular, so 88% displayed
            // as 90% on device (58000052). powerd can still sit
            // ~2 points above the status bar; the page labels
            // the source instead of pretending they match.
            reading = value
            history.append(value)
            BatteryHealthHistory.record(value)
        }
    }

    func setSampling(_ on: Bool) {
        sampling = on
        task?.cancel()
        task = nil
        guard on else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    deinit { task?.cancel() }
}

struct BatteryPowerView: View {
    @StateObject private var model = BatteryPowerModel()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                header
                if let reading = model.reading {
                    heroCard(reading)
                    stateCard(reading)
                    adapterCard(reading)
                    cellCard(reading)
                    historyCard
                } else {
                    ProgressView()
                }
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .background(LilaAuroraBackground())
        .navigationTitle(LilaCopy.localized("充电速率", "Charging Rate"))
        .navigationBarTitleDisplayMode(.inline)
        .task { model.setSampling(true) }
        .onDisappear { model.setSampling(false) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.small) {
            Text(LilaCopy.localized(
                "适配器功率是协商上限，不是实时输入功率。",
                "Adapter power is a negotiated ceiling, not live input power."))
                .font(.subheadline)
                .foregroundStyle(LilaColors.muted)
            HStack(spacing: LilaSpacing.medium) {
                Button {
                    model.refresh()
                } label: {
                    Label(LilaCopy.localized("刷新", "Refresh"),
                          systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                Toggle(LilaCopy.localized("每秒刷新", "Refresh every second"),
                       isOn: Binding(get: { model.sampling },
                                     set: { model.setSampling($0) }))
                    .font(.subheadline)
            }
        }
    }

    private func row(_ title: String, _ value: String?) -> some View {
        HStack {
            Text(title).font(.subheadline).foregroundStyle(LilaColors.ink)
            Spacer()
            Text(value ?? LilaCopy.localized("未获取", "Unavailable"))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(value == nil ? LilaColors.muted : LilaColors.ink)
        }
    }


    private func heroCard(_ reading: BatteryPowerReading) -> some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                Text(model.sampling ? LilaCopy.localized("当前充电速率", "Current Charging Rate")
                                    : LilaCopy.localized("上次充电速率采样", "Last Charging Rate Sample"))
                    .font(.headline).foregroundStyle(LilaColors.ink)
                switch ChargingRate.source(reading: reading, history: model.history) {
                case .realWatts(let watts):
                    Text(String(format: "%.2f W", watts))
                        .font(.largeTitle.bold().monospacedDigit())
                        .foregroundStyle(LilaColors.ink)
                    if let at = reading.cellSampledAt {
                        Text(LilaCopy.localized("电芯功率采样时间：", "Cell power sampled: ")
                             + at.formatted(date: .abbreviated, time: .standard))
                            .font(.footnote).foregroundStyle(LilaColors.muted)
                    }
                case .estimatePercentPerHour(let rate):
                    Text(String(format: "%+.1f%%/h", rate))
                        .font(.largeTitle.bold().monospacedDigit())
                        .foregroundStyle(LilaColors.ink)
                    Text(LilaCopy.localized("估算值：未读到传感器真瓦数，按电量变化估算每小时百分比，不是实测瓦数。",
                                            "Estimate: no sensor watts read; percent-per-hour from level change, not measured watts."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                case .unavailable:
                    Text(LilaCopy.localized("真瓦数未获取", "Real watts unavailable"))
                        .font(.title2.bold()).foregroundStyle(LilaColors.ink)
                    Text(LilaCopy.localized("未读到传感器数据，且采样时间不足以估算；保持本页打开采样后会显示估算速率。适配器协商上限见下方，不是实时功率。",
                                            "No sensor data and not enough sampling to estimate yet; keep this page open. The adapter ceiling below is not live power."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
            }
        }
    }

    private func stateCard(_ reading: BatteryPowerReading) -> some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                Text(LilaCopy.localized("充电状态", "Charge State"))
                    .font(.headline).foregroundStyle(LilaColors.ink)
                row(LilaCopy.localized("电量", "Level"),
                    reading.percent.map { "\($0)%" })
                if reading.percentSource == "powerd" {
                    Text(LilaCopy.localized(
                        "电量来源：系统 powerd 平滑值，可能与状态栏差约 2%。",
                        "Level source: smoothed powerd value; may differ from the status bar by ~2%."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
                if reading.percentSource == "powerlog", let at = reading.percentSampledAt {
                    row("powerlog", at.formatted(date: .abbreviated, time: .standard))
                }
                row(LilaCopy.localized("状态", "State"), stateText(reading))
                row(LilaCopy.localized("预计剩余时间", "Time remaining"),
                    reading.timeRemainingMinutes.map {
                        LilaCopy.localized("\($0) 分钟", "\($0) min")
                    })
                if reading.lowPowerMode {
                    row(LilaCopy.localized("低电量模式", "Low Power Mode"),
                        LilaCopy.localized("已开启", "On"))
                }
            }
        }
    }

    private func stateText(_ reading: BatteryPowerReading) -> String {
        if reading.fullyCharged && reading.externalConnected {
            return LilaCopy.localized("已充满（接电）", "Full (plugged in)")
        }
        if reading.isCharging {
            return LilaCopy.localized("充电中", "Charging")
        }
        if reading.externalConnected {
            return LilaCopy.localized("已接电，未充电", "Plugged in, not charging")
        }
        return LilaCopy.localized("电池供电", "On battery")
    }

    private func adapterCard(_ reading: BatteryPowerReading) -> some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                Text(LilaCopy.localized("充电器与 USB-PD", "Adapter & USB-PD"))
                    .font(.headline).foregroundStyle(LilaColors.ink)
                row(LilaCopy.localized("充电器", "Adapter"), reading.adapterName)
                row(LilaCopy.localized("制造商", "Manufacturer"),
                    reading.adapterManufacturer)
                row(LilaCopy.localized("标称功率", "Rated power"),
                    reading.adapterRatedWatts.map { String(format: "%.1f W", $0) })
                row(LilaCopy.localized("协商上限（非实时功率）", "Negotiated ceiling (not live)"),
                    reading.adapterCeilingWatts.map { String(format: "%.1f W", $0) })
                row(LilaCopy.localized("协商电压 / 电流", "Negotiated V / A"),
                    negotiatedText(reading))
                if !reading.profiles.isEmpty {
                    Divider()
                    Text(LilaCopy.localized("USB-PD 档位菜单", "USB-PD profile menu"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LilaColors.ink)
                    ForEach(reading.profiles) { profile in
                        HStack {
                            Text(String(format: "%.1f V × %.2f A",
                                        Double(profile.voltageMillivolts) / 1000,
                                        Double(profile.currentMilliamps) / 1000))
                                .font(.subheadline.monospacedDigit())
                            Spacer()
                            Text(String(format: "%.1f W", profile.watts))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(LilaColors.muted)
                            if profile.index == reading.negotiatedProfile?.index {
                                Text(LilaCopy.localized("当前", "Active"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(LilaColors.brand)
                            }
                        }
                    }
                } else if reading.externalConnected {
                    Text(LilaCopy.localized(
                        "未读到 USB-PD 档位菜单（非 PD 充电器或系统未提供）。",
                        "No USB-PD profile menu read (non-PD adapter or not provided)."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
            }
        }
    }

    private func negotiatedText(_ reading: BatteryPowerReading) -> String? {
        guard let voltage = reading.adapterVoltageMillivolts,
              let current = reading.adapterCurrentMilliamps else { return nil }
        return String(format: "%.2f V / %.2f A",
                      Double(voltage) / 1000, Double(current) / 1000)
    }

    private func cellCard(_ reading: BatteryPowerReading) -> some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                Text(LilaCopy.localized("电芯与健康（传感器只读）",
                                        "Cell & Health (sensor, read-only)"))
                    .font(.headline).foregroundStyle(LilaColors.ink)
                row(LilaCopy.localized("入电芯功率", "Cell power"),
                    reading.cellPowerWatts.map { String(format: "%.2f W", $0) })
                row(LilaCopy.localized("电芯电压 / 电流", "Cell V / A"),
                    cellVoltAmpText(reading))
                row(LilaCopy.localized("适配器输入功率（实测）", "Adapter input (measured)"),
                    reading.systemPowerInWatts.map { String(format: "%.2f W", $0) })
                row(LilaCopy.localized("电芯功率来源", "Cell power source"),
                    reading.cellSource.map {
                        switch $0 {
                        case "hid":
                            return LilaCopy.localized("PMU 传感器（HID）", "PMU sensors (HID)")
                        case "registry":
                            return LilaCopy.localized("电池传感器注册表", "Battery sensor registry")
                        default:
                            return "powerlog"
                        }
                    })
                row(LilaCopy.localized("电池温度", "Battery temperature"),
                    reading.cellTemperatureCelsius.map { String(format: "%.1f °C", $0) })
                row(LilaCopy.localized("真实健康度", "True health"),
                    reading.trueHealthPercent.map { String(format: "%.1f%%", $0) })
                row(LilaCopy.localized("实际容量 / 设计容量", "Actual / design capacity"),
                    capacityText(reading))
                row(LilaCopy.localized("循环次数", "Cycle count"),
                    reading.cycleCount.map(String.init))
                healthTrendRows()
                if let message = reading.powerlogMessage {
                    Text(message)
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
                if let diagnostic = reading.diagnostic {
                    Divider()
                    Text(LilaCopy.localized("读取诊断", "Read diagnostic"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LilaColors.ink)
                    Text(diagnostic)
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
            }
        }
    }

    private func capacityText(_ reading: BatteryPowerReading) -> String? {
        guard let actual = reading.fullChargeCapacityMilliampHours else { return nil }
        if let design = reading.designCapacityMilliampHours {
            return "\(actual) / \(design) mAh"
        }
        return "\(actual) mAh"
    }

    /// Recent daily health snapshots, newest last. Only days
    /// with a real sensor reading exist — an empty history
    /// shows a single honest line instead of a fake chart.
    @ViewBuilder
    private func healthTrendRows() -> some View {
        let snapshots = BatteryHealthHistory.load()
        if snapshots.count > 1 {
            Divider()
            Text(LilaCopy.localized("健康趋势（每日一条，仅存本机）", "Health trend (one per day, on-device only)"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LilaColors.ink)
            ForEach(snapshots.suffix(7), id: \.day) { snapshot in
                row(snapshot.day,
                    String(format: "%.1f%%", snapshot.healthPercent)
                        + (snapshot.cycleCount.map { " · \($0) " + LilaCopy.localized("次循环", "cycles") } ?? ""))
            }
        } else if snapshots.count == 1 {
            row(LilaCopy.localized("健康趋势", "Health trend"),
                LilaCopy.localized("已记录第一天，往后每天打开本页自动累积", "First day recorded; it builds up as you revisit this page"))
        }
    }

    private func cellVoltAmpText(_ reading: BatteryPowerReading) -> String? {
        guard let voltage = reading.cellVoltageMillivolts,
              let amperage = reading.cellAmperageMilliamps else { return nil }
        return String(format: "%.2f V / %.2f A",
                      Double(voltage) / 1000, Double(amperage) / 1000)
    }

    private var historyCard: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                Text(LilaCopy.localized("本页采样历史", "Sampling History (this page)"))
                    .font(.headline).foregroundStyle(LilaColors.ink)
                row(LilaCopy.localized("样本数", "Samples"),
                    "\(model.history.samples.count)")
                if let old = model.reading?.historicalPower {
                    row(LilaCopy.localized("历史日志（非当前功率）", "Historical log (not live)"),
                        String(format: "%.2f W", old.watts))
                    row("powerlog", old.at.formatted(date: .abbreviated, time: .standard))
                }
                row(LilaCopy.localized("平均入电芯功率", "Average cell power"),
                    model.history.averageWatts.map { String(format: "%.2f W", $0) })
                row(LilaCopy.localized("峰值入电芯功率", "Peak cell power"),
                    model.history.peakWatts.map { String(format: "%.2f W", $0) })
                row(LilaCopy.localized("采样窗口电量估算", "Window energy estimate"),
                    model.history.energyWattHours.map { String(format: "%.3f Wh", $0) })
            }
        }
    }
}
