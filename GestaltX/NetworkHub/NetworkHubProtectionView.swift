// SPDX-License-Identifier: GPL-3.0-only
import LocalAuthentication
import SwiftUI

struct NetworkHubProtectedRoot: View {
    @AppStorage("LilaShift.NetworkHub.LockEnabled") private var required = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var authenticated = false
    @State private var authentication: LAContext?
    @State private var error: String?

    var body: some View {
        if required && !authenticated {
            NavigationStack {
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
            }
            .onChange(of: scenePhase) { _, phase in if phase == .background { lock() } }
        } else {
            NavigationStack { NetworkHubView() }
                .onChange(of: scenePhase) { _, phase in if phase == .background { lock() } }
        }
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

    private func lock() {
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
