// SPDX-License-Identifier: GPL-3.0-only
import LocalAuthentication
import SwiftUI

struct NetworkHubProtectedRoot: View {
    var rootRequest = 0
    var isSelected = true
    var showsCatalog = true
    @State private var path: NavigationPath
    @AppStorage("LilaShift.NetworkHub.path.v1") private var storedPath = Data()
    @State private var model = NetworkHubModel()
    @State private var hasOpened = false
    @AppStorage(LilaUsageStore.recentKey) private var recentRaw = ""
    @AppStorage("LilaShift.NetworkHub.LockEnabled") private var required = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var authenticated = false
    @State private var authentication: LAContext?
    @State private var error: String?

    init(rootRequest: Int = 0, isSelected: Bool = true, showsCatalog: Bool = true) {
        self.rootRequest = rootRequest
        self.isSelected = isSelected
        self.showsCatalog = showsCatalog
        // Restore the child page across a process relaunch (for example a
        // passive share URL) so navigation is preserved, not reset.
        let data: Data = UserDefaults.standard.data(forKey: "LilaShift.NetworkHub.path.v1") ?? Data()
        var restored = NavigationPath()
        if let representation = try? JSONDecoder().decode(
            NavigationPath.CodableRepresentation.self, from: data) {
            restored = NavigationPath(representation)
        }
        _path = State(initialValue: restored)
    }

    var body: some View {
        // The network Tab owns exactly one navigation container.
        // A lock clears all child routes before replacing the root content.
        NavigationStack(path: $path) {
            Group {
                if required && !authenticated {
                    ContentUnavailableView {
                        Label(hubText("网络中心已锁定", "Network Hub is locked"), systemImage: "lock.shield")
                    } description: {
                        Text(error ?? hubText("使用设备认证解锁。", "Use device authentication to unlock."))
                    } actions: {
                        Button(hubText("解锁", "Unlock")) { Task { await unlock() } }
                            .buttonStyle(.borderedProminent)
                            .disabled(authentication != nil)
                    }
                    .navigationTitle(hubText("网络中心", "Network Hub"))
                    .background(LilaAuroraBackground())
                    .toolbar {
                        if showsCatalog {
                            ToolbarItem(placement: .topBarTrailing) {
                                NavigationLink(value: NetworkHubCatalogPage.tools) {
                                    Label(AL("Network Tools Catalog"), systemImage: "square.grid.2x2")
                                }
                            }
                        }
                    }
                } else if isSelected || hasOpened {
                    NetworkHubView(model: model, isSelected: isSelected, showsCatalog: showsCatalog)
                } else {
                    Color.clear
                }
            }
            .navigationDestination(for: NetworkHubCatalogPage.self) { _ in
                if showsCatalog { AuroraToolsView(networkOnly: true) }
            }
        }
        .contentMargins(.bottom, LilaSpacing.large, for: .scrollContent)
        .onChange(of: path) { newPath in
            storedPath = (try? JSONEncoder().encode(newPath.codableRepresentation)) ?? Data()
        }
        .onChange(of: rootRequest) { _, _ in popToRoot() }
        .onChange(of: required) { _, _ in lock(clearPath: true) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { lock(clearPath: required) }
        }
        .onChange(of: isSelected, initial: true) { _, selected in
            guard selected else { return }
            hasOpened = true
            let updated = LilaUsageStore.recordingUse(of: ExternalNetworkRoute.featureID, in: recentRaw)
            if updated != recentRaw { recentRaw = updated }
        }
    }

    private func popToRoot() {
        guard !path.isEmpty else { return }
        path = NavigationPath()
    }

    private func unlock() async {
        guard authentication == nil else { return }
        let context = LAContext()
        authentication = context
        defer { if authentication === context { authentication = nil } }
        error = nil
        do {
            let valid = try await context.evaluatePolicy(.deviceOwnerAuthentication,
                localizedReason: hubText("解锁紫序网络中心", "Unlock LilaShift Network Hub"))
            if valid && authentication === context && scenePhase != .background { authenticated = true }
        } catch {
            if authentication === context {
                self.error = hubText("设备认证未完成。", "Device authentication did not complete.")
            }
        }
    }

    private func lock(clearPath: Bool) {
        if clearPath {
            popToRoot()
            model.discardBackupPreview()
        }
        model.cancel()
        authentication?.invalidate()
        authentication = nil
        authenticated = false
        error = nil
    }
}

struct NetworkHubProtectionToggle: View {
    @AppStorage("LilaShift.NetworkHub.LockEnabled") private var protected = false
    @State private var authenticating = false
    @State private var failed = false

    var body: some View {
        Toggle(hubText("使用设备认证锁定网络中心", "Require device authentication"), isOn: Binding(
            get: { protected }, set: { value in Task { await change(value) } }
        )).disabled(authenticating)
        if failed {
            Text(hubText("需要可用的 Face ID、Touch ID 或设备密码。", "Face ID, Touch ID, or the device passcode is required."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func change(_ value: Bool) async {
        guard !authenticating else { return }
        authenticating = true
        failed = false
        defer { authenticating = false }
        let context = LAContext()
        do {
            if try await context.evaluatePolicy(.deviceOwnerAuthentication,
                localizedReason: hubText("更改紫序网络中心锁定设置", "Change the LilaShift Network Hub lock")) {
                protected = value
            }
        } catch {
            failed = true
        }
    }
}
