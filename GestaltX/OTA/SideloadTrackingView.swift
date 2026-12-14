// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

struct SideloadTrackingView: View {
    @ObservedObject private var center = SideloadCenter.shared
    @State private var id = ""
    @State private var source = ""
    @State private var channel = UpdateChannel.stable
    @State private var confirmed: AvailableUpdate?

    var body: some View {
        Form {
            Section {
                TextField(AL("tracker.id"), text: $id)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField(AL("tracker.source"), text: $source)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                Picker(AL("tracker.channel"), selection: $channel) {
                    Text(AL("tracker.stable")).tag(UpdateChannel.stable)
                    Text(AL("tracker.beta")).tag(UpdateChannel.beta)
                }.pickerStyle(.segmented)
                Button(AL("tracker.add")) {
                    do {
                        let key = id.trimmingCharacters(in: .whitespacesAndNewlines)
                        try center.add(id: key, source: source, channel: channel)
                        id = ""
                        source = ""
                        Task { await center.refresh(only: key) }
                    } catch { center.issue = error.localizedDescription }
                }.disabled(id.isEmpty || source.isEmpty || center.busy)
            } footer: { Text(AL("tracker.scope")) }
            Section {
                Toggle(AL("tracker.alerts"), isOn: Binding(get: { center.alerts },
                    set: { value in Task { await center.setAlerts(value) } }))
                if center.busy { ProgressView() }
                Button(AL("tracker.refresh")) { Task { await center.refresh() } }
                    .disabled(center.busy || center.apps.isEmpty)
                if center.alerts, !center.schedulingIssue.isEmpty { Text(center.schedulingIssue).font(.footnote) }
                if !center.issue.isEmpty { Text(center.issue).font(.footnote) }
            } footer: { Text(AL("tracker.frequency")) }
            ForEach(center.apps) { app in
                Section {
                    Text(app.name).font(.headline)
                    Text(app.githubRepo ?? app.altStoreSourceURL?.absoluteString ?? "").font(.caption)
                    LabeledContent(AL("tracker.channel"), value: AL(app.channel == .stable ? "tracker.stable" : "tracker.beta"))
                    if !app.installedVersion.isEmpty {
                        LabeledContent(AL("tracker.installed"), value: app.installedVersion)
                    }
                    if let verified = center.verifiedAt[app.id] {
                        LabeledContent(AL("tracker.checked"), value: verified.formatted(date: .abbreviated, time: .shortened))
                    }
                    Text(center.status[app.id] ?? AL("doctor.untested"))
                    if let update = center.results[app.id] {
                        if let notes = update.releaseNotes {
                            Text(String(notes.prefix(1200))).font(.footnote).textSelection(.enabled)
                        }
                        if update.downloadURL != nil {
                            Button(AL("tracker.sign")) { confirmed = update }.disabled(center.busy)
                        } else { Text(AL("tracker.noIPA")).font(.footnote) }
                    }
                    Button(AL("tracker.remove"), role: .destructive) { center.remove(app.id) }
                        .disabled(center.busy)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaColors.lightBackground)
        .navigationTitle(AL("tracker.title"))
        .confirmationDialog(AL("tracker.sign"), isPresented: Binding(get: { confirmed != nil },
            set: { if !$0 { confirmed = nil } }), presenting: confirmed) { item in
            Button(AL("tracker.download")) { Task { await center.importForSigning(item) } }
        } message: { item in Text(Self.confirmationMessage(item)) }
    }
}

extension SideloadTrackingView {
    /// 确认弹窗文案先拼成显式 String，避免在 ViewBuilder 里做多段拼接推断。
    fileprivate static func confirmationMessage(_ item: AvailableUpdate) -> String {
        let appID: String = item.appID
        let version: String = item.version
        let host: String = item.downloadURL?.host ?? ""
        return "\(appID) · \(version)\n\(host)"
    }
}

struct UpdateNavigation: ViewModifier {
    @ObservedObject private var center = SideloadCenter.shared
    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $center.showTracking) {
                NavigationStack {
                    SideloadTrackingView().toolbar {
                        Button(AL("tracker.done")) { center.showTracking = false }
                    }
                }
            }
            .sheet(isPresented: $center.showSigning) {
                NavigationStack {
                    SigningView().toolbar {
                        Button(AL("tracker.done")) { center.showSigning = false }
                    }
                }
            }
            .confirmationDialog(AL("tracker.sign"), isPresented: Binding(get: { center.incoming != nil },
                set: { if !$0 { center.incoming = nil } }), presenting: center.incoming) { item in
                Button(AL("tracker.download")) {
                    Task {
                        await center.importForSigning(item)
                        if !center.showSigning { center.showTracking = true }
                    }
                }
            } message: { item in Text(SideloadTrackingView.confirmationMessage(item)) }
    }
}
