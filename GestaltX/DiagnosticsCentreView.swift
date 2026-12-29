// SPDX-License-Identifier: GPL-3.0-only
// Diagnostics Centre (Stage 6, ADR-2-09): the on-demand,
// authoritative view of the unified diagnostics report.
//
// The report is computed on demand from the manager's input
// builder (events and restore reports included) plus the home
// cache's fingerprint comparison, backup verifications and
// restart-pending set — the full input, not the cached copy.
// Computing is a pure function, so Refresh just recomputes.
// Suggestions never execute anything from here: each finding
// states what to do, and the user acts in the relevant view.
import SwiftUI

struct DiagnosticsCentreView: View {
    let share: (TemporaryExport) -> Void
    @EnvironmentObject private var model: GestaltManager
    @Environment(\.homeDiagnosticsCache) private var diagnostics
    @State private var report: DiagnosticsReport?
    @State private var isComputing = false
    @State private var exportError: String?
    /// Real measured operation durations from this session (Stage 9,
    /// ADR-2-12). Empty until an operation has run — never a
    /// placeholder row.
    @State private var performanceRows: [PerformanceRow] = []

    /// One measured operation: how many runs, the last duration and
    /// the mean, all computed from the monitor's real samples.
    private struct PerformanceRow: Identifiable {
        let label: String
        let count: Int
        let last: TimeInterval
        let mean: TimeInterval
        var id: String { label }
    }

    private var sortedFindings: [DiagnosticsFinding] {
        (report?.findings ?? []).sorted {
            if $0.severity != $1.severity { return $0.severity > $1.severity }
            return $0.code < $1.code
        }
    }

    var body: some View {
        List {
            // Line I2 diagnostics-zone tools.
            Section {
                NavigationLink { AdvancedPathToolView(share: share) } label: {
                    Label(LilaCopy.localized("高级路径工具", "Advanced Path Tool"), systemImage: "folder.badge.gearshape")
                }
                NavigationLink { JailbreakDetectionView() } label: {
                    Label(LilaCopy.localized("越狱环境检测", "Jailbreak Environment Check"), systemImage: "lock.open")
                }
                NavigationLink {
                    DiagnosticReaderView(title: L("Session Log"), text: FacetLog.shared.text, share: share)
                } label: {
                    Label(LilaCopy.localized("诊断阅读器", "Diagnostic Reader"), systemImage: "doc.text.magnifyingglass")
                }
            } header: { Text(L("Tools")) }
            if let report {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(report.summary).font(.headline)
                        Text(report.generatedAt, format: .dateTime.year().month().day().hour().minute().second())
                            .font(.caption).foregroundStyle(.secondary)
                        Text(report.inputSummary).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if report.findings.isEmpty {
                    Section {
                        Label(L("No issues found."), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Color.green)
                    }
                } else {
                    Section {
                        ForEach(sortedFindings) { finding in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Image(systemName: finding.severity.systemImage)
                                        .foregroundStyle(finding.severity.color)
                                    Text(finding.title).font(.subheadline).fontWeight(.medium)
                                    Spacer()
                                    Text(finding.category.label).font(.caption).foregroundStyle(.secondary)
                                }
                                ForEach(finding.evidence, id: \.self) { line in
                                    Text(line).font(.caption).foregroundStyle(.secondary)
                                }
                                Text(finding.fix.kindLabel + ": " + finding.fix.text)
                                    .font(.caption)
                            }.padding(.vertical, 4)
                        }
                    } header: { Text(L("Findings")) }
                }
                Section {
                    Button { exportJSON() } label: { Label(L("Export Report (JSON)"), systemImage: "square.and.arrow.up") }
                    Button { exportText() } label: { Label(L("Export Report (Text)"), systemImage: "square.and.arrow.up") }
                    Button { exportZIP() } label: { Label(LilaCopy.localized("导出诊断（ZIP，已脱敏）", "Export Diagnostics (ZIP, redacted)"), systemImage: "archivebox") }
                } header: { Text(L("Export")) } footer: {
                    Text(L("Exports contain no UDID, serial number or chip ID: the report redacts device identity at construction."))
                }
                Section {
                    if performanceRows.isEmpty {
                        Text(L("No measurements yet. Durations appear here after a backup, restore, monitor refresh or apply."))
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(performanceRows) { row in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.label).font(.subheadline)
                                Text(performanceSummary(for: row))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text(L("Performance")) } footer: {
                    Text(L("Real measured durations of operations on this device. Nothing here is estimated; an operation with no runs has no row."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Text(L("This report covers the iOS version sentinel, the device read state, the Apple Intelligence chain, monitor differences, the slot baseline, backups, restore reports, the device fingerprint, operation events and monitor staleness. Operation events and restore reports come from this session; the fingerprint comparison needs a stored fingerprint."))
                        .font(.caption).foregroundStyle(.secondary)
                } header: { Text(L("What This Report Covers")) }
            } else if isComputing {
                ProgressView(L("Computing diagnostics…"))
            } else {
                ContentUnavailableView(L("Diagnostics Not Available"), systemImage: "stethoscope",
                                       description: Text(L("The report could not be computed.")))
            }
        }
        .navigationTitle(L("Diagnostics Centre"))
        .task { await compute() }
        .refreshable { await compute() }
        .alert(L("Export Failed"), isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button(L("OK"), role: .cancel) { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    /// The one-line performance summary for a row. Built from separate
    /// statements: the single `+` chain of localized fragments and
    /// formatted interpolations it replaced timed out the type checker
    /// (CI #380), the same failure mode as the deletion summary in
    /// AppArchiveViews (CI #372). The durations are formatted with
    /// `.formatted(...)`, not with a `\(value, format:)` interpolation:
    /// the interpolation form does not type-check here (CI #386/#388:
    /// "binary operator '+' cannot be applied to operands of type
    /// 'String' and 'String.Stride'").
    private func performanceSummary(for row: PerformanceRow) -> String {
        let runs = L("Runs") + ": \(row.count)"
        let last = L("Last") + ": " + row.last.formatted(.number.precision(.fractionLength(2))) + "s"
        let mean = L("Mean") + ": " + row.mean.formatted(.number.precision(.fractionLength(2))) + "s"
        return [runs, last, mean].joined(separator: " · ")
    }

    private func compute() async {
        isComputing = true
        defer { isComputing = false }
        report = await model.diagnosticsReport(
            fingerprintComparison: diagnostics?.fingerprintComparison,
            backupVerifications: diagnostics?.backupVerifications ?? [],
            pendingRestartFeatureIDs: diagnostics?.pendingRestartFeatureIDs ?? [])
        // Real measured durations (Stage 9): one row per operation
        // label with at least one sample, from the monitor.
        var rows: [PerformanceRow] = []
        for label in await model.performance.labels() {
            let samples = await model.performance.samples(for: label)
            guard !samples.isEmpty else { continue }
            rows.append(PerformanceRow(
                label: label, count: samples.count, last: samples.last ?? 0,
                mean: samples.reduce(0, +) / Double(samples.count)))
        }
        performanceRows = rows
    }

    private func exportJSON() {
        guard let report else { return }
        do {
            let data = try report.exportJSON()
            share(try TemporaryExport(data: data, name: "LilaShift-Diagnostics.json"))
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func exportText() {
        guard let report else { return }
        do {
            let data = Data(report.exportText().utf8)
            share(try TemporaryExport(data: data, name: "LilaShift-Diagnostics.txt"))
        } catch {
            exportError = error.localizedDescription
        }
    }

    /// ZIP export with probe diagnostics merged in (checklist item
    /// 161): payloads pass the shared redactor first and config
    /// samples stay off by default, matching the existing export
    /// privacy posture of this page.
    private func exportZIP() {
        guard let report else { return }
        do {
            let url = try ProbeDiagnosticsExport.makeExport(
                report: report.exportText(),
                log: FacetLog.shared.text,
                probeSummary: "probe directory entries: \(ProbeCatalog.apps.count); hot-update status: \(ProbeHotUpdateStore.shared.status)")
            share(try TemporaryExport(copying: url, name: "LilaShift-Diagnostics.zip"))
        } catch {
            exportError = error.localizedDescription
        }
    }
}

private extension Severity {
    var systemImage: String {
        switch self {
        case .error: return "xmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .error: return .red
        case .warning: return .orange
        case .info: return .blue
        }
    }

    /// More severe means a smaller `sortOrder` (the single
    /// definition lives on `Severity` in DiagnosticsEngine:
    /// error 0, warning 1, info 2). A second `sortOrder` here
    /// would be an invalid redeclaration — and Stage 6 shipped
    /// one with the opposite ordering; Stage 7 removes it.
    static func > (lhs: Severity, rhs: Severity) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }
}

private extension FindingCategory {
    var label: String {
        switch self {
        case .mgRead: return L("Read")
        case .mgWrite: return L("Write")
        case .compatibility: return L("Compatibility")
        case .conflict: return L("Conflict")
        case .backup: return L("Backup")
        case .restore: return L("Restore")
        case .device: return L("Device")
        case .anomaly: return L("Anomaly")
        }
    }
}
