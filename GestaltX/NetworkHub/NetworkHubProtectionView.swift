// SPDX-License-Identifier: GPL-3.0-only
import LocalAuthentication
import SwiftUI

/// A shortcut is an explicit request to focus the root. Passive returns to
/// a tab must not replay it or replace the user's current child page.
struct NetworkHubEntry: Equatable {
    let selected: Bool
    let request: Int
    let resume: Bool
    enum Action { case root, restore, keep }

    func action(after consumed: Int) -> Action {
        guard selected else { return .keep }
        if request != consumed { return .root }
        return resume ? .restore : .keep
    }
}

/// The one Network Hub model + tunnel controller pair for the
/// whole app. The network tab's root used to own them privately;
/// the unlock wizard (on another tab) needs the same pair, so a
/// connection the wizard starts is the connection the hub page
/// shows, and vice versa.
@MainActor
final class NetworkHubSession {
    static let shared = NetworkHubSession()
    let model = NetworkHubModel()
    let tunnel = NetworkHubTunnelController()
    private init() {}
}

struct NetworkHubProtectedRoot: View {
    var rootRequest = 0
    var isSelected = true
    var showsCatalog = true
    @State private var path: [NetworkHubPage] = []
    @AppStorage("LilaShift.NetworkHub.path.v2") private var storedPath = ""
    @AppStorage("LilaShift.NetworkHub.pendingRestore.v1") private var pendingRestore = false
    @State private var pathTouched = false
    @State private var consumedRequest = 0
    private var model: NetworkHubModel { NetworkHubSession.shared.model }
    private var tunnel: NetworkHubTunnelController { NetworkHubSession.shared.tunnel }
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
        // If the last session ended on the network tab (for example a
        // share relaunch), restore its child route at first frame.
        let defaults = UserDefaults.standard
        if rootRequest == 0, defaults.string(forKey: "LilaShift.aurora.selectedTab.v1") == LilaCategory.network.rawValue {
            let stored = defaults.string(forKey: "LilaShift.NetworkHub.path.v2") ?? ""
            _path = State(initialValue: stored.split(separator: ",")
                .compactMap { NetworkHubPage(rawValue: String($0)) })
            _pathTouched = State(initialValue: true)
        }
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
                            .tint(NativeDesign.prominentFill)
                            .disabled(authentication != nil)
                    }
                    .navigationTitle(hubText("网络中心", "Network Hub"))
                    .background(LilaAuroraBackground())
                    .toolbar {
                        if showsCatalog {
                            ToolbarItem(placement: .topBarTrailing) {
                                NavigationLink(value: NetworkHubPage.tools) {
                                    Label(AL("Network Tools Catalog"), systemImage: "square.grid.2x2")
                                }
                            }
                        }
                    }
                } else if isSelected || hasOpened {
                    NetworkHubView(model: model, isSelected: isSelected, showsCatalog: showsCatalog, tunnel: tunnel)
                } else {
                    Color.clear
                }
            }
            .navigationDestination(for: NetworkHubPage.self) { page in
                Group {
                    switch page {
                    case .subscriptions: NetworkHubSubscriptionsView(model: model)
                    case .nodes: NetworkHubNodesView(model: model)
                    case .services: NetworkHubServicesView(model: model)
                    case .ip: NetworkHubIPView(model: model)
                    case .dns: NetworkHubDNSView()
                    case .events: NetworkHubEventView(model: model)
                    case .backup: NetworkHubBackupView(model: model, stopTunnel: tunnel.stop)
                    case .tunnel: NetworkHubTunnelView(model: model, tunnel: tunnel)
                    case .bandwidth: NetworkHubBandwidthView()
                    case .tools:
                        if showsCatalog { AuroraToolsView(networkOnly: true) }
                    }
                }
                .lilaContentWidth()
                .scrollContentBackground(.hidden)
                .background(LilaAuroraBackground())
            }
        }
        .contentMargins(.bottom, LilaSpacing.large, for: .scrollContent)
        .onChange(of: NetworkHubEntry(selected: isSelected, request: rootRequest, resume: pendingRestore),
                  initial: true) { _, entry in
            switch entry.action(after: consumedRequest) {
            case .root:
                consumedRequest = entry.request
                pendingRestore = false
                pathTouched = true
                if !storedPath.isEmpty { storedPath = "" }
                popToRoot()
            case .restore:
                restorePathIfPending()
            case .keep:
                break
            }
        }
        .onChange(of: path, initial: true) { _, current in
            // Only commit the current path, never a late task from an older tab.
            guard current == path, !pendingRestore, consumedRequest == rootRequest else { return }
            if !current.isEmpty { pathTouched = true }
            guard pathTouched else { return }
            let serialized = current.map(\.rawValue).joined(separator: ",")
            if serialized != storedPath { storedPath = serialized }
        }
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

    /// Restore the saved child route only after a passive share reentry;
    /// ordinary cold launches start at the network root.
    private func restorePathIfPending() {
        guard pendingRestore else { return }
        pendingRestore = false
        pathTouched = true
        path = storedPath.split(separator: ",")
            .compactMap { NetworkHubPage(rawValue: String($0)) }
    }

    private func popToRoot() {
        guard !path.isEmpty else { return }
        path = []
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
