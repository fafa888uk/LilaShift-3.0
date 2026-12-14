// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI

@MainActor
struct NetworkCheckView: View {
    @EnvironmentObject private var operationLog: UnifiedOperationLog
    @State private var requestID: UUID?
    @State private var publicIP: String?
    @State private var issue: String?

    var body: some View {
        List {
            DoctorSection()
            Section {
                Button(L("network.check"), systemImage: "network") {
                    publicIP = nil
                    issue = nil
                    requestID = UUID()
                }
                .disabled(requestID != nil)
                if requestID != nil { ProgressView() }
                if let publicIP { LabeledContent(L("network.result"), value: publicIP) }
                if let issue { Text(issue).foregroundStyle(.secondary) }
            } footer: {
                Text(L("network.scope"))
            }
        }
        .navigationTitle(L("network.title"))
        .task(id: requestID) {
            guard let id = requestID else { return }
            defer { if requestID == id { requestID = nil } }
            do {
                let value = try await W5RIPEstatClient().publicIP()
                if !Task.isCancelled {
                    publicIP = value
                    operationLog.record(.network, .info, LilaCopy.localized("网络出口查询完成", "Network egress check completed"))
                }
            } catch {
                if !Task.isCancelled {
                    issue = L("network.failed")
                    operationLog.record(.network, .warning, LilaCopy.localized("网络出口查询未完成", "Network egress check did not complete"))
                }
            }
        }
    }

}

struct DoctorSection: View {
    @State private var service = DoctorService.project
    @State private var requestID: UUID?
    @State private var report: DoctorReport?
    @State private var issue: String?

    var body: some View {
        Section {
            Picker(AL("doctor.service"), selection: $service) {
                ForEach(DoctorService.allCases) { site in Text(site.rawValue).tag(site) }
            }
            .disabled(requestID != nil)
            .onChange(of: service) { _, _ in report = nil; issue = nil }
            Button {
                if requestID != nil { requestID = nil }
                else { issue = nil; report = nil; requestID = UUID() }
            } label: {
                HStack {
                    Label(AL(requestID == nil ? "doctor.start" : "doctor.cancel"), systemImage: "waveform.path.ecg")
                    Spacer()
                    if requestID != nil { ProgressView() }
                }
            }
            if let issue { Text(issue).font(.footnote) }
            if let report {
                Text(AL(report.verdict.titleKey)).font(.headline)
                Text(AL(report.verdict.adviceKey)).font(.footnote)
                ForEach(report.rows.indices, id: \.self) { index in
                    let row = report.rows[index]
                    LabeledContent(row.0, value: result(row.1)).font(.footnote.monospacedDigit())
                }
                if !report.evidence.resolvedIPs.isEmpty {
                    Text("DNS · " + report.evidence.resolvedIPs.joined(separator: ", ")).font(.caption)
                }
                if !report.reference.isEmpty {
                    Text("DoH · " + report.reference.joined(separator: ", ")).font(.caption)
                }
            }
        } footer: { Text(AL("doctor.scope")) }
        .task(id: requestID) {
            guard let id = requestID else { return }
            defer { if id == requestID { requestID = nil } }
            do {
                let result = try await DoctorRunner.run(service)
                if !Task.isCancelled, requestID == id {
                    report = result
                    let status: LilaFeatureStatus = result.verdict == .healthy ? .enabled :
                        (result.verdict == .inconclusive ? .needsVerification : .failed)
                    FeatureReadings.shared.record("page.networkCheck", service.rawValue + " · " + AL(result.verdict.titleKey), status)
                }
            } catch {
                if !Task.isCancelled, requestID == id { issue = error.localizedDescription }
            }
        }
    }

    private func result(_ value: ProbeOutcome) -> String {
        switch value {
        case .notRun: return AL("doctor.untested")
        case .ok(let milliseconds): return String(format: "%.0f ms", milliseconds)
        case .failed(let reason): return reason
        }
    }
}
