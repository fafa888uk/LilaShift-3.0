// SPDX-License-Identifier: GPL-3.0-only
// Line I2 settings & governance pieces:
// - T-20: full-screen red long-press (1.2 s) confirmation, the
//   unified shape for the highest-risk write sets.
// - T-21: TempSpaceRegistry — tmp lease registration + retention sweep.
// - S-28: reset app data on next launch (keep backups or wipe all),
//   with the honest note that changes already applied to the system
//   are NOT rolled back.
// - 2-19: auto-respring after a successful Apply (global, default off).
import SwiftUI

// MARK: - T-20 Full-screen red long-press confirmation

struct DangerLongPressConfirmView: View {
    let title: String
    let detail: String
    let actionLabel: String
    let onConfirm: () -> Void
    let onCancel: () -> Void
    @State private var progress: Double = 0
    @State private var pressing = false

    static let holdSeconds: Double = 1.2

    var body: some View {
        ZStack {
            Color.red.ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 44)).foregroundStyle(.white)
                Text(title).font(.title2.bold()).foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                ZStack {
                    Circle().stroke(.white.opacity(0.35), lineWidth: 8)
                    Circle().trim(from: 0, to: progress)
                        .stroke(.white, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(actionLabel).font(.headline).foregroundStyle(.white)
                        .multilineTextAlignment(.center).padding(18)
                }
                .frame(width: 168, height: 168)
                .contentShape(Circle())
                .gesture(
                    LongPressGesture(minimumDuration: Self.holdSeconds)
                        .onChanged { _ in
                            pressing = true
                            withAnimation(.linear(duration: Self.holdSeconds)) { progress = 1 }
                        }
                        .onEnded { _ in
                            pressing = false
                            if progress >= 0.99 { onConfirm() }
                            progress = 0
                        }
                )
                .onChange(of: pressing) { _, isPressing in
                    if !isPressing { withAnimation(.easeOut(duration: 0.15)) { progress = 0 } }
                }
                Text(LilaCopy.localized("长按 1.2 秒确认。", "Press and hold for 1.2 seconds to confirm."))
                    .font(.caption).foregroundStyle(.white.opacity(0.8))
                Button(L("Cancel"), role: .cancel) { onCancel() }
                    .buttonStyle(.bordered).tint(.white)
            }
            .padding(32)
        }
    }
}

// MARK: - T-21 Temp space registry

/// Lease registry for temporary files: every TemporaryExport
/// registers its directory here with a retention deadline, and a
/// sweep removes leases whose retention has expired (e.g. exports
/// whose share sheet was dismissed without cleanup, or leftovers
/// from a crashed session).
enum TempSpaceRegistry {
    struct Lease: Codable {
        var path: String
        var expiresAt: Date
    }
    static let storageKey = "lila.tempSpaceRegistry.v1"
    static let defaultRetention: TimeInterval = 24 * 3600

    static func leases() -> [Lease] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let leases = try? JSONDecoder().decode([Lease].self, from: data) else { return [] }
        return leases
    }
    private static func save(_ leases: [Lease]) {
        if let data = try? JSONEncoder().encode(leases) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
    static func register(_ url: URL, retention: TimeInterval = defaultRetention, now: Date = Date()) {
        var all = leases()
        all.removeAll { $0.path == url.path }
        all.append(Lease(path: url.path, expiresAt: now.addingTimeInterval(retention)))
        save(all)
    }
    static func unregister(_ url: URL) {
        save(leases().filter { $0.path != url.path })
    }
    /// Removes every expired lease directory. Returns removed paths.
    @discardableResult
    static func sweepExpired(now: Date = Date()) -> [String] {
        let all = leases()
        let expired = all.filter { $0.expiresAt <= now }
        for lease in expired {
            try? FileManager.default.removeItem(atPath: lease.path)
        }
        save(all.filter { $0.expiresAt > now })
        return expired.map(\.path)
    }
}

// MARK: - 2-19 Auto-respring after apply

enum AutoRespringGate {
    static let key = "lila.autoRespringAfterApply"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: key) }
}

// MARK: - S-28 Reset app data on next launch

enum AppDataReset {
    static let pendingKey = "lila.resetAppData.pending"
    static let keepBackupsKey = "lila.resetAppData.keepBackups"

    static var isPending: Bool { UserDefaults.standard.bool(forKey: pendingKey) }
    static var keepBackups: Bool { UserDefaults.standard.bool(forKey: keepBackupsKey) }

    static func schedule(keepBackups: Bool) {
        UserDefaults.standard.set(true, forKey: pendingKey)
        UserDefaults.standard.set(keepBackups, forKey: keepBackupsKey)
    }
    static func cancel() {
        UserDefaults.standard.set(false, forKey: pendingKey)
    }

    /// Runs at launch when scheduled. Clears the app's own local
    /// data (Documents + Library + preferences). When keepBackups
    /// is set, backup directories survive. Changes already applied
    /// to the SYSTEM are not touched and not rolled back — this is
    /// a local reset only, as the settings copy states.
    static func performIfScheduled() {
        guard isPending else { return }
        let fm = FileManager.default
        let keep = keepBackups
        let preservedNames: Set<String> = keep
            ? ["Backups", "GestaltBackups", "Facet"] : []
        for base in [fm.urls(for: .documentDirectory, in: .userDomainMask).first,
                     fm.urls(for: .libraryDirectory, in: .userDomainMask).first].compactMap({ $0 }) {
            for item in (try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? [] {
                if preservedNames.contains(item.lastPathComponent) { continue }
                try? fm.removeItem(at: item)
            }
        }
        // Clear preferences last, then re-mark the reset as done by
        // removing the pending flag itself (the domain wipe removes
        // it too; this is belt-and-braces for the group defaults).
        if let bundleID = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
        }
        UserDefaults.standard.set(false, forKey: pendingKey)
        FacetLog.shared.append("[reset] local app data reset performed (keepBackups=\(keep))")
    }
}

// MARK: - Settings section (S-28 + 2-19)

struct LineI2SettingsSection: View {
    @AppStorage(AutoRespringGate.key) private var autoRespring = false
    @AppStorage(AppDataReset.pendingKey) private var resetPending = false
    @State private var keepBackups = true
    @State private var confirmingReset = false

    var body: some View {
        Section {
            Toggle(LilaCopy.localized("应用成功后自动刷新 SpringBoard", "Auto-refresh SpringBoard after a successful apply"), isOn: $autoRespring)
        } header: { Text(L("Apply")) } footer: {
            Text(LilaCopy.localized("默认关闭。开启后，设备应用成功会自动刷新 SpringBoard（NeoSpring），不再询问。", "Off by default. When on, a successful device apply automatically refreshes SpringBoard (NeoSpring) instead of asking."))
        }
        Section {
            Toggle(LilaCopy.localized("保留备份", "Keep backups"), isOn: $keepBackups)
            if resetPending {
                LabeledContent(LilaCopy.localized("下次启动执行重置", "Reset on next launch"), value: LilaCopy.localized("已排定", "Scheduled"))
                Button(LilaCopy.localized("取消已排定的重置", "Cancel Scheduled Reset"), role: .destructive) { AppDataReset.cancel() }
            } else {
                Button(LilaCopy.localized("下次启动重置应用数据", "Reset App Data on Next Launch"), role: .destructive) { confirmingReset = true }
            }
        } header: { Text(LilaCopy.localized("重置应用数据", "Reset App Data")) } footer: {
            Text(LilaCopy.localized("下次启动时删除本应用的本地数据，可选择保留备份。此重置不会回滚已应用到系统的改动。", "Deletes this app's local data at the next launch, optionally keeping backups. Changes already applied to the system are NOT rolled back by this reset."))
        }
        .fullScreenCover(isPresented: $confirmingReset) {
            DangerLongPressConfirmView(
                title: LilaCopy.localized("重置应用数据？", "Reset App Data?"),
                detail: LilaCopy.localized("下次启动时将删除本应用的本地数据。已应用到系统的改动不会回滚。", "At the next launch this app's local data will be deleted. Changes already applied to the system are NOT rolled back."),
                actionLabel: LilaCopy.localized("长按排定重置", "Hold to Schedule Reset"),
                onConfirm: {
                    AppDataReset.schedule(keepBackups: keepBackups)
                    confirmingReset = false
                },
                onCancel: { confirmingReset = false })
        }
    }
}
