// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI

@MainActor
struct NetworkCheckView: View {
    @EnvironmentObject private var operationLog: UnifiedOperationLog
    @State private var requestID: UUID?
    @State private var publicIP: String?
    @State private var issue: LocalizedStringKey?

    var body: some View {
        List {
            Section {
                Button("network.check", systemImage: "network") {
                    publicIP = nil
                    issue = nil
                    requestID = UUID()
                }
                .disabled(requestID != nil)
                if requestID != nil { ProgressView() }
                if let publicIP { LabeledContent("network.result", value: publicIP) }
                if let issue { Text(issue).foregroundStyle(.secondary) }
            } footer: {
                Text("network.scope")
            }
        }
        .navigationTitle("network.title")
        .task(id: requestID) {
            guard let id = requestID else { return }
            defer { if requestID == id { requestID = nil } }
            do {
                let value = try await W5RIPEstatClient().publicIP()
                if !Task.isCancelled {
                    publicIP = value
                    operationLog.record(.network, .info, "网络出口查询完成")
                }
            } catch {
                if !Task.isCancelled {
                    issue = "network.failed"
                    operationLog.record(.network, .warning, "网络出口查询未完成")
                }
            }
        }
    }

}
