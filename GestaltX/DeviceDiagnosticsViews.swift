// SPDX-License-Identifier: GPL-3.0-only
// Shared by the device page and the diagnostics list. The host owns scrolling.
import Foundation
import SwiftUI
import UIKit

struct DeviceDiagnosticsCard: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var screen: UIScreen?
    @State private var report: DeviceDiagnosticsReport?
    @State private var refreshID = 0
    @State private var refreshing = false

    @State private var elapsedMilliseconds: Int?
    @State private var showingRecent = false
    private var identity: LilaDeviceIdentity { .current }
    private var unavailable: String { AL("Unavailable") }

    var body: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            systemSection
            if let report {
                capacitySection(report)
                screenSection(report)
                statusSection(report)
            } else {
                ProgressView(LilaCopy.localized("正在读取设备信息", "Reading device information"))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, LilaSpacing.large)
            }
        }
        .background {
            LilaWindowScreenObserver { current in
                // ObserverView already filters duplicate layouts. A rotation
                // can change bounds without changing UIScreen identity.
                if current !== screen {
                    report = nil
                    showingRecent = false
                }
                screen = current
                refreshID += 1
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshID += 1 }
        }
        .task(id: refreshID) {
            if screen == nil { await Task.yield() }
            guard !Task.isCancelled else { return }
            let id = refreshID
            let started = ProcessInfo.processInfo.systemUptime
            refreshing = true
            defer { if id == refreshID { refreshing = false } }
            if report == nil, let recent = DeviceDiagnosticsReader.recentReport(for: screen) {
                report = recent
                showingRecent = true
            }
            let result = await DeviceDiagnosticsReader.read(screen: screen)
            guard !Task.isCancelled, id == refreshID else { return }
            elapsedMilliseconds = Int(max(0, (ProcessInfo.processInfo.systemUptime - started) * 1000).rounded())
            showingRecent = false
            report = result
            if result.diskCapacity.totalBytes != nil && result.physicalMemoryBytes != nil {
                FeatureReadings.shared.record("page.deviceDiagnostics",
                    LilaCopy.localized("已读取内存与存储", "Memory and storage read"), .enabled)
            } else {
                FeatureReadings.shared.record("page.deviceDiagnostics",
                    LilaCopy.localized("读数不完整", "Partial readings"), .needsVerification)
            }
        }
    }

    private var systemSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                HStack(spacing: LilaSpacing.small) {
                    heading(LilaCopy.localized("设备与系统", "Device and system"), icon: "cpu")
                    Spacer(minLength: 0)
                    Button {
                        refreshID += 1
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.headline)
                            .frame(width: LilaSpacing.minTapTarget, height: LilaSpacing.minTapTarget)
                            .contentShape(Rectangle())
                    }
                    .tint(LilaColors.brand)
                    .disabled(refreshing)
                    .accessibilityLabel(L("Refresh"))
                    .accessibilityIdentifier("device.diagnostics.refresh")
                }
                if identity.isSimulator {
                    Label(LilaCopy.localized("模拟器环境", "Simulator environment"), systemImage: "macwindow")
                        .font(LilaTypography.sectionTitle)
                        .foregroundStyle(LilaColors.brand)
                    note(LilaCopy.localized(
                        "型号来自模拟器配置。架构、内存和存储反映当前运行环境。",
                        "The model comes from the simulator profile. Architecture, memory and storage describe the runtime."))
                }
                row(L("Model"), identity.marketingName)
                row(AL("Hardware ID"), identity.hardwareIdentifier)
                row(LilaCopy.localized("CPU 架构（当前进程）", "CPU architecture (process)"), identity.architecture)
                Divider()
                row(AL("System Version"), identity.systemVersion)
                row(AL("System Build"), identity.systemBuild)
                if let report {
                    note(L("Measured") + " " + report.measuredAt.formatted(date: .abbreviated, time: .standard))
                    if refreshing || showingRecent {
                        Label(LilaCopy.localized("上次读数 · 正在刷新", "Previous reading · Refreshing"), systemImage: "clock.arrow.circlepath")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if let elapsedMilliseconds {
                        Label(LilaCopy.localized("本次诊断读取 ", "Diagnostic read ") + String(elapsedMilliseconds) + " ms",
                              systemImage: "stopwatch").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func capacitySection(_ report: DeviceDiagnosticsReport) -> some View {
        let disk = report.diskCapacity
        let memory = report.physicalMemoryBytes.flatMap { Int64(exactly: $0) }
        return section(LilaCopy.localized("内存与存储", "Memory and storage"), icon: "internaldrive") {
            row(identity.isSimulator
                ? LilaCopy.localized("运行环境内存", "Runtime memory")
                : LilaCopy.localized("物理内存（RAM）", "Physical memory (RAM)"),
                bytes(memory, style: .memory))
            Divider()
            row(LilaCopy.localized("可用存储空间", "Free storage"), bytes(disk.availableBytes))
            row(LilaCopy.localized("存储卷总容量", "Volume capacity"), bytes(disk.totalBytes))
            if disk.unavailableReason != nil {
                note(LilaCopy.localized("无法读取应用所在卷的容量。", "The app volume could not be read."))
            } else {
                note(LilaCopy.localized("存储数据来自应用所在的磁盘卷。", "Storage refers to the volume containing the app."))
                DisclosureGroup(LilaCopy.localized("系统写入空间估算", "System write estimates")) {
                    VStack(alignment: .leading, spacing: LilaSpacing.small) {
                        row(L("Available (important)"), bytes(disk.importantBytes))
                        row(L("Available (opportunistic)"), bytes(disk.opportunisticBytes))
                        note(LilaCopy.localized(
                            "两项分别按写入优先级估算，可能包含系统可回收的空间，不能相加。",
                            "Estimates depend on write priority and may include reclaimable space. They overlap."))
                    }
                    .padding(.top, LilaSpacing.small)
                }
                .tint(LilaColors.brand)
            }
        }
    }

    private func screenSection(_ report: DeviceDiagnosticsReport) -> some View {
        let metrics = report.screenMetrics
        let title = identity.isSimulator
            ? LilaCopy.localized("模拟器屏幕", "Simulator display")
            : LilaCopy.localized("当前屏幕", "Current display")
        return section(title, icon: "display") {
            row(L("Resolution"), metrics.nativeResolution ?? unavailable)
            row(L("Points"), metrics.pointSize ?? unavailable)
            row(LilaCopy.localized("渲染倍率", "Render scale"), scale(metrics.scale))
            row(LilaCopy.localized("原生倍率", "Native scale"), scale(metrics.nativeScale))
            row(LilaCopy.localized("最高帧率", "Maximum frame rate"),
                report.maximumRefreshRate.map { "\($0) fps" } ?? unavailable)
            row(L("Brightness"), report.brightness.percent.map { "\($0)%" } ?? unavailable)
            row(LilaCopy.localized("显示缩放（推测）", "Display Zoom (estimated)"),
                metrics.zoomEstimate.map { $0 ? L("Zoomed") : L("Standard") } ?? unavailable)
            DisclosureGroup(LilaCopy.localized("机型屏幕参考规格", "Model display specifications")) {
                VStack(alignment: .leading, spacing: LilaSpacing.small) {
                    if let spec = metrics.spec {
                        row(L("Screen size"), spec.diagonalInches.formatted(.number.precision(.fractionLength(1))) + "″")
                        row("PPI", String(spec.pixelsPerInch))
                        row(L("Aspect ratio"), spec.aspectRatioText)
                        note(LilaCopy.localized("规格来自机型表，实际显示以当前屏幕读数为准。",
                                                "These are model references. The current display is measured separately."))
                    } else if let reason = metrics.unmappedIdentifierReason {
                        note(reason)
                    }
                }
                .padding(.top, LilaSpacing.small)
            }
            .tint(LilaColors.brand)
        }
    }

    private func statusSection(_ report: DeviceDiagnosticsReport) -> some View {
        section(LilaCopy.localized("运行状态", "System status"), icon: "waveform.path.ecg") {
            row(AL("System Uptime"), uptime(report.systemUptime))
            row(L("Low Power Mode"), report.isLowPowerModeEnabled ? L("On") : L("Off"))
            Divider()
            row(L("Biometrics"), report.biometrics.kind.title)
            row(LilaCopy.localized("验证状态", "Authentication"),
                report.biometrics.canEvaluate ? L("Available") : unavailable)
            if let detail = report.biometrics.detail { note(detail) }
        }
    }

    private func section<Content: View>(_ title: String, icon: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                heading(title, icon: icon)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func heading(_ title: String, icon: String) -> some View {
        Label {
            Text(title).foregroundStyle(LilaColors.ink)
        } icon: {
            Image(systemName: icon).foregroundStyle(LilaColors.brand)
        }
        .font(LilaTypography.sectionTitle)
        .accessibilityAddTraits(.isHeader)
    }

    private func note(_ message: String) -> some View {
        Text(message)
            .font(LilaTypography.caption)
            .foregroundStyle(LilaColors.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ label: String, _ value: String) -> some View {
        let name = Text(label).foregroundStyle(LilaColors.muted)
        let reading = Text(value).monospacedDigit().foregroundStyle(LilaColors.ink)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                name.fixedSize()
                Spacer(minLength: LilaSpacing.medium)
                reading.fixedSize()
            }
            VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                name
                reading
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(LilaTypography.body)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func bytes(_ count: Int64?, style: ByteCountFormatter.CountStyle = .file) -> String {
        guard let count else { return unavailable }
        return ByteCountFormatter.string(fromByteCount: count, countStyle: style)
    }

    private func scale(_ factor: Double) -> String {
        guard factor.isFinite, factor > 0 else { return unavailable }
        return factor.formatted(.number.precision(.fractionLength(0...3))) + "×"
    }

    private func uptime(_ seconds: TimeInterval?) -> String {
        guard let seconds else { return unavailable }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute, .second]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter.string(from: seconds) ?? unavailable
    }
}

/// Observe the actual window instead of assuming that the first scene or
/// the main screen hosts this view. Report attachment and rotation once.
struct LilaWindowScreenObserver: UIViewRepresentable {
    let onChange: (UIScreen) -> Void

    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: ObserverView, context: Context) {
        view.onChange = onChange
    }

    final class ObserverView: UIView {
        var onChange: ((UIScreen) -> Void)?
        private weak var lastScreen: UIScreen?
        private var lastBounds = CGRect.null

        override func didMoveToWindow() {
            super.didMoveToWindow()
            updateScreen()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            updateScreen()
        }

        private func updateScreen() {
            guard let screen = window?.windowScene?.screen,
                  lastScreen !== screen || lastBounds != screen.bounds else { return }
            lastScreen = screen
            lastBounds = screen.bounds
            Task { @MainActor [weak self] in
                guard let self, self.window?.windowScene?.screen === screen else { return }
                self.onChange?(screen)
            }
        }
    }
}
