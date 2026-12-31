// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import Combine

@MainActor
final class SystemSettingsModel: ObservableObject {
    @Published private(set) var snapshot: SystemSettingsSnapshot?
    @Published private(set) var isBusy = false
    @Published private(set) var staged: [SystemSetting: SystemSettingAction] = [:]
    @Published private(set) var lockScreenText = ""
    @Published var message: String?
    private let store: SystemSettingsStore
    /// The device's iOS build string, injected for tests. Kept
    /// for the initializer's test seam; availability is no
    /// longer gated on it (60000011) — the store's own access
    /// attempt is the verdict, like every other measured page.
    private let osBuild: String?

    init(osBuild: String? = SystemDeviceIdentitySource().osBuild) {
        self.osBuild = osBuild
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GestaltX/SystemSettings", isDirectory: true)
        let deviceID = UIDevice.current.identifierForVendor?.uuidString
            ?? UserDefaults.standard.string(forKey: "GestaltX.installationID") ?? "local"
        store = SystemSettingsStore(storage: directory, deviceID: deviceID, acquire: { path in
            #if targetEnvironment(simulator)
            throw GestaltFailure("Device access unavailable")
            #else
            // The production lease (60000011). This model used
            // to ship with a placeholder acquire that always
            // threw, so the page could not read or write on
            // ANY iOS version — and the version-sentinel gate
            // in load() masked the stub behind build guidance
            // on 27.3+. The real door is the same one the
            // container tools use: GXCustomizationAccess's
            // four-way route dispatch for the file's parent
            // directory. The token sentinel handle
            // (GXSandboxTokenLeaseHandle, INT64_MAX) means a
            // saved token already covers the path — access is
            // granted and there is no lease to release.
            let handle = GXCustomizationAccess.acquirePath(path)
            if handle == Int64.max { return handle }
            guard handle >= 0 else {
                throw GestaltFailure("Device access unavailable")
            }
            return handle
            #endif
        }, release: { handle in
            if handle >= 0, handle != Int64.max {
                DeviceAccessProvider.releaseLiveAccess(handle)
            }
        }, event: { _ in })
    }
    var hasChanges: Bool { !staged.isEmpty }
    func stageText(_ text: String) {
        guard !isBusy, snapshot?.values[.lockScreenText] != nil else { return }
        lockScreenText = text
        if (try? SystemPreferenceValue(text)) == snapshot?.values[.lockScreenText] {
            staged.removeValue(forKey: .lockScreenText)
        } else { staged[.lockScreenText] = .text(text) }
    }
    private func accept(_ value: SystemSettingsSnapshot, clearing settings: Set<SystemSetting>) {
        snapshot = value
        for setting in settings { staged.removeValue(forKey: setting) }
        if staged[.lockScreenText] == nil {
            lockScreenText = ((try? value.values[.lockScreenText]?.decoded()) as? String) ?? ""
        }
    }
    func load() async {
        guard !isBusy, !hasChanges else { return }
        // No version-sentinel pre-block (60000011). The Stage 13
        // gate refused every gated build before the store could
        // try — on the premise that the only route was the
        // legacy mechanism and the acquire error would mislead.
        // The acquire is now the real GX route dispatch, whose
        // failures name the actual channel state, and the
        // footnote's System Group target is reachable on iOS
        // 27 (see SystemSetting.file). The store's attempt is
        // the measurement: per-file errors render in the view.
        isBusy = true; defer { isBusy = false }
        do { accept(try await store.load(), clearing: []) }
        catch { message = error.localizedDescription }
    }
    func discard() {
        guard !isBusy, let snapshot else { return }
        accept(snapshot, clearing: Set(staged.keys))
    }
    func canRestore(_ setting: SystemSetting) -> Bool {
        guard !isBusy, let snapshot, let current = snapshot.values[setting] else { return false }
        if staged[setting] != nil { return true }
        guard let original = snapshot.originals[setting] else { return false }
        return original != current
    }
    private func apply(_ changes: [SystemSetting: SystemSettingAction]) async {
        guard !isBusy, !changes.isEmpty, let before = snapshot else { return }
        isBusy = true; defer { isBusy = false }
        do {
            let updated = try await store.apply(changes, expected: before)
            accept(updated, clearing: Set(changes.keys))
            message = L("Lock screen text updated.")
        } catch {
            message = error.localizedDescription
            if let updated = try? await store.load() { snapshot = updated }
        }
    }
    func applyChanges() async { await apply(staged) }
    func restore(_ setting: SystemSetting) async {
        guard canRestore(setting) else { return }
        if snapshot?.originals[setting] == nil || snapshot?.originals[setting] == snapshot?.values[setting] {
            staged.removeValue(forKey: setting)
            if setting == .lockScreenText, let snapshot { accept(snapshot, clearing: []) }
        } else { await apply([setting: .restore]) }
    }
}

struct SystemSettingsView: View {
    @ObservedObject var model: SystemSettingsModel
    @State private var asksApply = false
    @State private var asksRestore = false

    var body: some View {
        List {
            LineI2SettingsSection()
            OTASettingsSections()
            Section {
                ForEach(SystemSetting.allCases) { setting in
                    VStack(alignment: .leading, spacing: 8) {
                        if let value = model.snapshot?.values[setting] {
                            Text(L(setting.title))
                            TextField(L("Your lock screen text"), text: Binding(get: { model.lockScreenText }, set: model.stageText))
                                .accessibilityIdentifier("system-lock-screen-text")
                            Text(L(setting.detail)).font(.caption).foregroundStyle(.secondary)
                            Text(L("Current Value") + ": " + value.display)
                                .lineLimit(3).font(.caption).foregroundStyle(.secondary)
                        } else {
                            LabeledContent(L(setting.title), value: L(model.snapshot == nil ? "Not Loaded" : "Unavailable"))
                            if let error = model.snapshot?.errors[setting.file] {
                                Text(error).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 3)
                }
            } footer: {
                // Independent restore (stage 7, §8.8): the lock
                // screen text has its own restore here, from the
                // value recorded before LilaShift changed it. The
                // Backups page never covers it, so the page must
                // say so instead of letting the user assume a
                // full restore brings the text back.
                Text(L("Restore the original lock screen text here, from the value recorded before LilaShift changed it. The Backups page does not cover lock screen text."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button { asksApply = true } label: {
                    Label(L("Apply Changes"), systemImage: "checkmark")
                }.disabled(!model.hasChanges)
                Button(L("Discard Changes"), role: .destructive) { model.discard() }.disabled(!model.hasChanges)
                Button { asksRestore = true } label: {
                    Label(L("Restore Original"), systemImage: "arrow.uturn.backward")
                }.disabled(!model.canRestore(.lockScreenText))
                Button { Task { await model.load() } } label: {
                    Label(L("Read Again"), systemImage: "arrow.clockwise")
                }.disabled(model.hasChanges)
            }
        }
        .disabled(model.isBusy)
        .navigationTitle(L("System Settings"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { if model.isBusy { ProgressView() } } }
        .task { if model.snapshot == nil { await model.load() } }
        .alert(L("Apply these changes?"), isPresented: $asksApply) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Apply")) { Task { await model.applyChanges() } }
        } message: { Text(L("A backup is created before each write.")) }
        .alert(L("Restore Original"), isPresented: $asksRestore) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Restore"), role: .destructive) { Task { await model.restore(.lockScreenText) } }
        } message: { Text(L("Restore the original lock screen text here, from the value recorded before LilaShift changed it. The Backups page does not cover lock screen text.")) }
        .lilaMessageToast(message: $model.message)
    }
}
