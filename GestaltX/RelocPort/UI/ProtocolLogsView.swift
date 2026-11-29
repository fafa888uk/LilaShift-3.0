// SPDX-License-Identifier: AGPL-3.0-only
// Ported from Reloc v1.0.6 (AGPL-3.0-only, https://github.com/Reukix/Reloc),
// adapted for LilaShift: MapKit only, LilaShift theme (RLTheme),
// reloc.-prefixed L() strings. GCJ-02 correction logic kept as-is.
import SwiftUI
import UIKit

struct ProtocolLogsView: View {
    @ObservedObject var viewModel: RelocViewModel
    @ObservedObject private var monitor: LiveCoreLocationMonitor
    @State private var filterText = ""
    @State private var categoryFilter: LogCategory = .all
    @State private var copiedBanner = false
    @State private var scrollTask: Task<Void, Never>?

    enum LogCategory: String, CaseIterable, Identifiable {
        case all
        case nmea
        case errors
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return L("reloc.logs.category.all")
            case .nmea: return L("reloc.logs.category.nmea")
            case .errors: return L("reloc.logs.category.errors")
            }
        }
    }

    init(viewModel: RelocViewModel) {
        self.viewModel = viewModel
        self._monitor = ObservedObject(wrappedValue: viewModel.coreLocation)
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    private var filteredEvents: [ProtocolEvent] {
        let base: [ProtocolEvent]
        switch categoryFilter {
        case .all:
            base = viewModel.events
        case .nmea:
            base = viewModel.events.filter {
                $0.name.localizedCaseInsensitiveContains("location")
                    || $0.name.localizedCaseInsensitiveContains("nmea")
                    || $0.detail.localizedCaseInsensitiveContains("GP")
                    || $0.detail.localizedCaseInsensitiveContains("FFFA")
                    || $0.detail.localizedCaseInsensitiveContains("FFFB")
            }
        case .errors:
            base = viewModel.events.filter(\.isError)
        }

        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.name.lowercased().contains(q) || $0.detail.lowercased().contains(q)
        }
    }

    private static let bottomAnchorID = "reloc-logs-bottom-anchor"

    var body: some View {
        let events = filteredEvents
        let latestEventID = events.last?.id

        NavigationStack {
            VStack(spacing: 0) {
                telemetryDashboard
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                    .padding(.bottom, 10)

                HStack(spacing: 8) {
                    ForEach(LogCategory.allCases) { cat in
                        let selected = categoryFilter == cat
                        Button {
                            RLTheme.hapticLight()
                            categoryFilter = cat
                        } label: {
                            Text(cat.title)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(selected ? RLTheme.accent : Color.secondary.opacity(0.12), in: Capsule())
                                .foregroundStyle(selected ? .white : .primary)
                        }
                    }
                    Spacer()
                    Text(String(format: L("reloc.logs.events_count"), events.count))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)

                Divider()

                if events.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "waveform.path.ecg.rectangle")
                            .font(.system(size: 40))
                            .foregroundStyle(RLTheme.accent.opacity(0.6))
                        Text(L("reloc.logs.empty.title"))
                            .font(.headline)
                        Text(L("reloc.logs.empty.subtitle"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // Use ScrollView + LazyVStack with a static bottom sentinel and debounced scrolling
                    // instead of List + synchronous withAnimation(scrollTo), avoiding an iOS 16.0 SwiftUI
                    // UICollectionView ListCoreCoordinator Collection.endIndex SIGTRAP crash under bursts.
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 10) {
                                ForEach(events) { event in
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack(spacing: 8) {
                                            Circle()
                                                .fill(event.isError ? RLTheme.crimson : RLTheme.accent)
                                                .frame(width: 6, height: 6)
                                            Text(event.name)
                                                .font(.caption.monospaced().weight(.semibold))
                                                .foregroundStyle(event.isError ? RLTheme.crimson : RLTheme.accent)
                                            Spacer()
                                            Text(Self.timeFormatter.string(from: event.timestamp))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(event.detail)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(event.isError ? RLTheme.crimson : .primary)
                                            .textSelection(.enabled)
                                            .padding(8)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                    .padding(.horizontal, 14)
                                }

                                Color.clear
                                    .frame(height: 1)
                                    .id(Self.bottomAnchorID)
                            }
                            .padding(.vertical, 10)
                        }
                        .background(Color(.systemBackground))
                        .rlOnChange(of: latestEventID) { newID in
                            guard newID != nil else { return }
                            scrollTask?.cancel()
                            scrollTask = Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 80_000_000)
                                guard !Task.isCancelled else { return }
                                proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
                            }
                        }
                        .onDisappear {
                            scrollTask?.cancel()
                            scrollTask = nil
                        }
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(L("reloc.logs.title"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $filterText, prompt: L("reloc.logs.search.prompt"))
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        UIPasteboard.general.string = viewModel.exportedLogsText()
                        RLTheme.hapticLight()
                        copiedBanner = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copiedBanner = false
                        }
                    } label: {
                        Image(systemName: copiedBanner ? "checkmark" : "doc.on.doc")
                    }
                    .disabled(viewModel.events.isEmpty)

                    Button(role: .destructive) {
                        viewModel.clearLogs()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(viewModel.events.isEmpty)
                }
            }
        }
    }

    private var telemetryDashboard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                RLSettingsIconBadge(systemName: "sensor.tag.radiowaves.forward.fill", color: monitor.isMonitoring ? RLTheme.emerald : RLTheme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("reloc.logs.telemetry.title"))
                        .font(.subheadline.weight(.semibold))
                    Text(monitor.isMonitoring ? L("reloc.logs.telemetry.monitoring") : L("reloc.logs.telemetry.idle"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    RLTheme.hapticLight()
                    if monitor.isMonitoring {
                        monitor.stop()
                    } else {
                        monitor.requestAndStart()
                    }
                } label: {
                    Text(monitor.isMonitoring ? L("reloc.common.stop") : L("reloc.logs.telemetry.start"))
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            (monitor.isMonitoring ? RLTheme.crimson : RLTheme.accent).opacity(0.16),
                            in: Capsule()
                        )
                        .foregroundStyle(monitor.isMonitoring ? RLTheme.crimson : RLTheme.accent)
                }
            }

            if let t = monitor.latest {
                HStack(spacing: 8) {
                    telemetryMetric(label: L("reloc.logs.telemetry.coords"), value: String(format: "%.5f, %.5f", t.latitude, t.longitude))
                    telemetryMetric(label: L("reloc.logs.telemetry.acc_alt"), value: String(format: "±%.1fm · %.0fm", t.horizontalAccuracy, t.altitude))
                }

                HStack(spacing: 8) {
                    flagBadge(
                        title: L("reloc.logs.telemetry.simulated"),
                        key: "isSimulatedBySoftware",
                        value: t.isSimulatedBySoftware,
                        goodWhen: false
                    )
                    flagBadge(
                        title: L("reloc.logs.telemetry.accessory"),
                        key: "isProducedByAccessory",
                        value: t.isProducedByAccessory,
                        goodWhen: true
                    )
                }
            } else {
                Text(L("reloc.logs.telemetry.hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.8)
        )
    }

    private func telemetryMetric(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func flagBadge(title: String, key: String, value: Bool?, goodWhen: Bool) -> some View {
        let text = value.map { $0 ? "true" : "false" } ?? "nil"
        let tint: Color = {
            guard let v = value else { return .secondary }
            return (v == goodWhen) ? RLTheme.emerald : RLTheme.crimson
        }()
        return HStack(spacing: 5) {
            Image(systemName: value == goodWhen ? "checkmark.circle.fill" : (value == nil ? "questionmark.circle" : "exclamationmark.triangle.fill"))
                .font(.caption2)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(title): \(text)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                Text(key)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .foregroundStyle(tint)
    }
}
