// SPDX-License-Identifier: GPL-3.0-only
// System Adjust page (2026-12-21): status-bar / animation /
// wallpaper system switches, grouped like the reference tool's
// 系统调整 page. Only switches with a known writable preference
// key are live toggles (written through FunSwitches/PlistStore:
// original value backed up before first write, read-back verified,
// restore returns to the pre-edit state). Items with no real
// write path on iOS 27 (springboard-domain keys are not writable
// even through the token channel, and no reliable public
// key exists for the rest) are removed outright, never shown as
// disabled fake switches.
import SwiftUI

private func saText(_ chinese: String, _ english: String) -> String {
    LilaCopy.localized(chinese, english)
}

enum SystemAdjustCatalog {
    /// Live switches, grouped. Keys already catalogued in
    /// SBCatalog (build number, clock second hand) are surfaced
    /// here directly; the parallax switch writes the Accessibility
    /// Reduce Motion preference, which is what actually stops the
    /// wallpaper parallax (it also reduces other motion, and the
    /// detail line says so).
    static let statusBar: [FunSwitch] = [
        .init(key: "UIStatusBarShowBuildVersion", domain: .globalPreferences,
              titleZH: "状态栏显示构建号", titleEN: "Show build number in status bar",
              detailZH: "把状态栏时钟位置换成系统构建号。重启生效。",
              detailEN: "Replaces the status-bar clock with the system build number. Reboot to apply."),
        .init(key: "SBDisableClockIconSecondsHand", domain: .globalPreferences,
              titleZH: "停住时钟图标秒针", titleEN: "Freeze Clock icon second hand",
              detailZH: "让时钟 App 图标上的秒针停止走动。重启生效。",
              detailEN: "Stops the live second hand on the Clock app icon. Reboot to apply."),
    ]

    static let animation: [FunSwitch] = [
        .init(key: "ReduceMotionEnabled", domain: .accessibility,
              titleZH: "关闭壁纸视差", titleEN: "Disable wallpaper parallax",
              detailZH: "通过辅助功能「减弱动态效果」关闭壁纸视差，同时会减弱其他界面动画。重启生效。",
              detailEN: "Turns off wallpaper parallax via Accessibility Reduce Motion; other interface motion is reduced too. Reboot to apply."),
    ]

    static var liveSwitches: [FunSwitch] { statusBar + animation }

    static var liveDomains: [PlistDomain] {
        Array(Set(liveSwitches.map(\.domain))).sorted { $0.rawValue < $1.rawValue }
    }

    /// Validate all domains before restoring the first. Never pass a whole
    /// domain (or even unrecorded catalog keys) to the restore operation.
    static func restoreTargets(
        read: (PlistDomain, Set<String>) throws -> Set<String> = { domain, keys in
            let saved = try PlistStore.shared.originalValues(for: domain, keys: keys, owner: .systemAdjust)
            return Set(saved.keys)
        }
    ) throws -> [(domain: PlistDomain, keys: Set<String>)] {
        var targets: [(domain: PlistDomain, keys: Set<String>)] = []
        for domain in liveDomains {
            let scope = FunSwitches.keys(for: liveSwitches, in: domain)
            let tracked = try read(domain, scope).intersection(scope)
            if !tracked.isEmpty { targets.append((domain, tracked)) }
        }
        return targets
    }

}

struct SystemAdjustView: View {
    @State private var states: [String: Bool] = [:]
    @State private var unknownKeys: Set<String> = []
    @State private var busy = false
    @State private var status = ""
    @State private var confirmsRestore = false
    @State private var canRestore = false

    var body: some View {
        List {
            switchSection(title: saText("状态栏", "Status Bar"),
                          items: SystemAdjustCatalog.statusBar)
            switchSection(title: saText("动画与壁纸", "Animation & Wallpaper"),
                          items: SystemAdjustCatalog.animation)
            Section {
                Button(role: .destructive) { confirmsRestore = true } label: {
                    Label(saText("还原原始状态", "Restore original state"),
                          systemImage: "arrow.uturn.backward")
                }
                .disabled(busy || !canRestore)
                if !status.isEmpty {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(saText("系统调整", "System Adjust"))
        .navigationBarTitleDisplayMode(.inline)
        .task { reload() }
        .confirmationDialog(saText("还原原始状态？", "Restore original state?"),
                            isPresented: $confirmsRestore, titleVisibility: .visible) {
            Button(saText("确认还原", "Restore"), role: .destructive) { restore() }
            Button(saText("取消", "Cancel"), role: .cancel) {}
        }
    }

    private func switchSection(title: String, items: [FunSwitch]) -> some View {
        Section(title) {
            ForEach(items) { item in
                Toggle(isOn: Binding(
                    get: { states[item.key] ?? false },
                    set: { toggle(item, on: $0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                        if unknownKeys.contains(item.key) {
                            Text(saText("状态未确认：偏好文件读不到，已停用此开关。",
                                        "State unconfirmed: the preference file cannot be read, so this switch is disabled."))
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                .disabled(busy || unknownKeys.contains(item.key))
            }
        }
    }

    private func reload() {
        let items = SystemAdjustCatalog.liveSwitches
        canRestore = false
        run({
            var values: [String: Bool] = [:]
            var unknown: Set<String> = []
            for item in items {
                switch FunSwitches.state(of: item) {
                case .on: values[item.key] = true
                case .off: values[item.key] = false
                case .unknown: unknown.insert(item.key)
                }
            }
            let targets = try SystemAdjustCatalog.restoreTargets()
            return (values, !targets.isEmpty, unknown)
        }, reloadOnFailure: false) {
            states = $0.0
            canRestore = $0.1
            unknownKeys = $0.2
        }
    }

    private func toggle(_ item: FunSwitch, on: Bool) {
        let previous = states[item.key] ?? false
        states[item.key] = on
        run({ try FunSwitches.set(item, on: on, owner: .systemAdjust); return on },
            reloadOnFailure: false) { value in
            states[item.key] = value
            canRestore = true
            status = saText("已写入并回读校验：\(item.title) \(value ? "开" : "关")。重启手机生效。",
                            "Written and verified: \(item.title) \(value ? "on" : "off"). Reboot to apply.")
        } onFailure: { _ in
            // Roll back to the pre-tap state; a reload here
            // would read false whenever the grant itself is
            // what failed, hiding a switch that is really on.
            states[item.key] = previous
        }
    }

    private func restore() {
        run({
            var restored = 0
            for target in try SystemAdjustCatalog.restoreTargets() {
                if try PlistStore.shared.restore(target.domain, keys: target.keys, owner: .systemAdjust,
                                                 requireAll: true, log: { _ in }) {
                    restored += 1
                }
            }
            return restored
        }) { count in
            status = count > 0
                ? saText("已还原原始偏好，重启手机生效。", "Original preferences restored; reboot to apply.")
                : saText("没有可还原的原始状态备份。", "No original-state backup to restore.")
            reload()
        }
    }

    private func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T,
                                  reloadOnFailure: Bool = true,
                                  done: @escaping @MainActor (T) -> Void,
                                  onFailure: (@MainActor (Error) -> Void)? = nil) {
        busy = true
        Task.detached(priority: .userInitiated) {
            let result = Result { try work() }
            await MainActor.run {
                busy = false
                switch result {
                case .success(let value): done(value)
                case .failure(let error):
                    status = (error as? LocalizedError)?.errorDescription
                        ?? error.localizedDescription
                    onFailure?(error)
                    if reloadOnFailure { reload() }
                }
            }
        }
    }
}
