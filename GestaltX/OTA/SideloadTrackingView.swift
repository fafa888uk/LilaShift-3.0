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
                }.disabled(id.isEmpty || source.isEmpty)
            } footer: { Text(AL("tracker.scope")) }
            Section {
                Toggle(AL("tracker.alerts"), isOn: Binding(get: { center.alerts },
                    set: { value in Task { await center.setAlerts(value) } }))
                if center.busy || !center.checking.isEmpty { ProgressView() }
                Button(AL("tracker.refresh")) { Task { await center.refresh() } }
                    .disabled(center.apps.isEmpty)
                if center.alerts, !center.schedulingIssue.isEmpty { Text(center.schedulingIssue).font(.footnote) }
                if !center.issue.isEmpty { Text(center.issue).font(.footnote) }
            } footer: { Text(AL("tracker.frequency")) }
            ForEach(center.apps) { app in
                appSection(app)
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

    @ViewBuilder
    private func appSection(_ app: TrackedApp) -> some View {
        let state = center.states[app.id] ?? SideloadCheckState()
        Section {
            Text(app.name).font(.headline)
            Text(app.githubRepo ?? app.altStoreSourceURL?.absoluteString ?? "").font(.caption)
            LabeledContent(AL("tracker.channel"),
                           value: AL(app.channel == .stable ? "tracker.stable" : "tracker.beta"))
            if !app.installedVersion.isEmpty {
                LabeledContent(AL("tracker.installed"), value: app.installedVersion)
            }
            if let attempt = state.lastAttemptAt {
                LabeledContent(AL("tracker.attempt"),
                               value: attempt.formatted(date: .abbreviated, time: .shortened))
            }
            if let success = state.lastSuccessAt {
                LabeledContent(AL("tracker.checked"),
                               value: success.formatted(date: .abbreviated, time: .shortened))
            }
            if center.alerts, let next = state.nextEligibleAt, next > Date() {
                LabeledContent(AL("tracker.next"),
                               value: next.formatted(date: .abbreviated, time: .shortened))
            }
            if center.checking.contains(app.id) {
                HStack { ProgressView(); Text(AL("tracker.checking")) }
            } else if let error = state.lastError {
                Text(AL("tracker.failed")).font(.headline)
                Text(error).font(.footnote)
                if state.lastSuccessAt != nil {
                    // Cached history stays visible, labelled as such,
                    // including a cached "already current" result.
                    Text(AL("tracker.previous")).font(.footnote).foregroundStyle(.secondary)
                    if state.lastUpdate == nil {
                        Text(AL("tracker.current")).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } else if state.lastSuccessAt == nil {
                Text(AL("doctor.untested"))
            } else if state.lastUpdate == nil {
                Text(AL("tracker.current"))
            }
            if let update = state.visibleUpdate {
                updateRows(update)
            } else if let update = state.lastUpdate, state.isIgnored(update.version) {
                LabeledContent(AL("tracker.ignored"), value: update.version)
                Button(AL("tracker.resume")) { Task { await center.resume(id: app.id) } }
            }
            HStack {
                if center.checking.contains(app.id) {
                    Button(LilaCopy.localized("取消检查", "Cancel check")) {
                        center.cancelCheck(id: app.id)
                    }
                } else {
                    Button(state.lastError == nil
                           ? AL("tracker.refresh")
                           : LilaCopy.localized("重试", "Retry")) {
                        Task { await center.refresh(only: app.id) }
                    }
                }
                Spacer()
                Button(AL("tracker.remove"), role: .destructive) { center.remove(app.id) }
            }
        }
    }

    @ViewBuilder
    private func updateRows(_ update: AvailableUpdate) -> some View {
        Text(update.version).font(.headline)
        if let notes = update.releaseNotes {
            Text(String(notes.prefix(1200))).font(.footnote).textSelection(.enabled)
        }
        if update.downloadURL != nil {
            Button(AL("tracker.sign")) { confirmed = update }.disabled(center.busy)
        } else if update.downloadAmbiguous == true {
            Text(LilaCopy.localized("有多个 IPA，无法确定哪一个属于该应用，未自动选择。",
                                    "Several IPAs are attached and none could be identified as this app's, so none was chosen."))
                .font(.footnote)
        } else {
            Text(AL("tracker.noIPA")).font(.footnote)
        }
        Button(AL("tracker.ignore")) { center.ignore(id: update.appID) }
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
