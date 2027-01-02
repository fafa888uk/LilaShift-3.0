// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import NetworkExtension
import SigningEngine
import SwiftUI
import UniformTypeIdentifiers

/// Historical sources: Nugget (leminlimez, AGPL-3.0; key facts cross-checked,
/// implementation independent — see THIRD_PARTY_NOTICES).
/// System update preferences. The retired thermal tool is not a
/// user action; legacy recovery is gated by an existing original.
enum SystemTweaksStore {
    static let thermalPath = "/private/var/db/com.apple.xpc.launchd/disabled.plist"
    static let thermalPaths = [thermalPath,
                               "/var/db/com.apple.xpc.launchd/disabled.plist"]
    static let thermalKey = "com.apple.thermalmonitord"
    /// Two candidate domains: Vellum writes the mobile
    /// preferences path, Nugget the managed-preferences path.
    /// Both are written and read back; cfprefsd may cache, so
    /// acceptance is Software Update listing no new version
    /// (reboot if it still lists one).
    static let otaPaths = [
        "/private/var/mobile/Library/Preferences/com.apple.MobileAsset.plist",
        "/private/var/Managed Preferences/mobile/com.apple.MobileAsset.plist",
    ]
    static let otaSeedURL = "https://mesu.apple.com/assets/tvOS18DeveloperSeed"
    static let otaKeys: [String: Any] = [
        "MobileAssetAssetAudience": "1195a98c-04c7-43cb-90d6-d60267feff10",
        "MobileAssetSUAllowOSVersionChange": false,
        "MobileAssetSUAllowSameVersionFullReplacement": false,
        "MobileAssetServerURL-com.apple.MobileAsset.MobileSoftwareUpdate.UpdateBrain": otaSeedURL,
        "MobileAssetServerURL-com.apple.MobileAsset.RecoveryOSUpdate": otaSeedURL,
        "MobileAssetServerURL-com.apple.MobileAsset.RecoveryOSUpdateBrain": otaSeedURL,
        "MobileAssetServerURL-com.apple.MobileAsset.SoftwareUpdate": otaSeedURL,
    ]

    enum TweakError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            switch self { case .message(let text): return text }
        }
        static func zh(_ chinese: String, _ english: String) -> TweakError {
            .message(LilaCopy.localized(chinese, english))
        }
    }

    private static func backupURL(_ name: String) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SystemTweaksBackups")
            .appendingPathComponent(name)
    }

    enum PlistRead {
        case loaded([String: Any])
        case missing
        case unreadable(String)
    }

    /// Reads through the worse_query channel, granting both the
    /// parent directory and the file itself. Missing and
    /// unreadable are distinct: a missing MobileAsset plist can
    /// be created, an unreadable one must not be blind-written.
    private static func readPlistResult(_ path: String) -> PlistRead {
        Hotd0g.consumeSavedTokens()
        _ = Hotd0g.connect()
        // Grant the file, its folder and ancestors: the launchd
        // folder is root-owned and a grant for the file alone
        // does not always cover traversal.
        var ancestor = path
        for _ in 0..<4 {
            try? Hotd0g.grant(ancestor)
            ancestor = (ancestor as NSString).deletingLastPathComponent
        }
        do {
            guard let data = try Hotd0g.readOptional(path) else {
                return .missing
            }
            guard let plist = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any]
            else {
                return .unreadable(LilaCopy.localized(
                    "文件存在但格式无法解析", "File exists but cannot be parsed"))
            }
            return .loaded(plist)
        } catch {
            // A denied traversal also makes stat fail, so a failed
            // existence probe must not masquerade as "not found":
            // only readOptional's explicit ENOENT above is missing.
            return .unreadable(error.localizedDescription)
        }
    }

    private static func readPlist(_ path: String) -> [String: Any]? {
        if case .loaded(let plist) = readPlistResult(path) { return plist }
        return nil
    }

    /// Apply `changes` (nil value deletes the key) with backup,
    /// read-back verification and rollback. Throws simplified
    /// Chinese errors distinguishing unwritable vs unknown format.
    private static func apply(path: String, backupName: String,
                              changes: [String: Any?],
                              unwritableHint: String) throws {
        let original: [String: Any]?
        switch readPlistResult(path) {
        case .loaded(let plist): original = plist
        case .missing: original = nil
        case .unreadable(let reason):
            throw TweakError.zh(
                "目标文件无法读取（\(reason)），已停止写入以免破坏系统配置。请确认签名包名与证书一致、重新导入令牌后重试。",
                "Target file unreadable; nothing was written. Check signing/token and retry.")
        }
        var dict = original ?? [:]
        // First-write backup of the original keys (or absence).
        let backup = backupURL(backupName)
        if !FileManager.default.fileExists(atPath: backup.path) {
            try? FileManager.default.createDirectory(
                at: backup.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            var record: [String: Any] = ["existed": original != nil]
            for key in changes.keys {
                if let value = dict[key] { record[key] = value }
            }
            // The backup is the only way back; if it cannot
            // be written, the apply stops here instead of
            // modifying the target with no restore point.
            guard let data = try? PropertyListSerialization.data(
                fromPropertyList: record, format: .binary, options: 0),
                  FileManager.default.createFile(atPath: backup.path, contents: data),
                  FileManager.default.fileExists(atPath: backup.path) else {
                throw TweakError.zh(
                    "原值备份写入失败，已停止写入以免改动后无法恢复。",
                    "Backing up the original values failed; nothing was written, so the change stays reversible.")
            }
        }
        for (key, value) in changes {
            if let value { dict[key] = value } else { dict.removeValue(forKey: key) }
        }
        let data = try PropertyListSerialization.data(
            fromPropertyList: dict, format: .binary, options: 0)
        do {
            if original == nil {
                try Hotd0g.writeCreating(path, data)
            } else {
                try Hotd0g.write(path, data)
            }
        } catch {
            throw TweakError.zh(
                "写入失败：\(unwritableHint)",
                "Write failed: the target is not writable from this app.")
        }
        // Read back and verify every changed key.
        let readback = readPlist(path)
        for (key, value) in changes {
            let actual = readback?[key]
            let matches: Bool
            switch (value, actual) {
            case (nil, nil): matches = true
            case let (expected as String, actual as String): matches = expected == actual
            case let (expected as Bool, actual as Bool): matches = expected == actual
            default: matches = false
            }
            guard matches else {
                // Roll back to the pre-write state: restore the
                // original bytes, or — when the file did not
                // exist before — remove what was created. The
                // message only claims a rollback that was
                // verified; a failed rollback says so.
                var rolledBack = false
                if let original,
                   let restore = try? PropertyListSerialization.data(
                    fromPropertyList: original, format: .binary, options: 0) {
                    try? Hotd0g.write(path, restore)
                    rolledBack = ((try? Hotd0g.readOptional(path)) ?? nil) == restore
                } else if original == nil {
                    try? Hotd0g.remove(path)
                    rolledBack = !Hotd0g.fileExists(path)
                }
                if rolledBack {
                    throw TweakError.zh(
                        "写入后回读校验不一致，已回滚原文件。",
                        "Read-back verification failed; the original file was restored.")
                }
                throw TweakError.zh(
                    "写入后回读校验不一致，且回滚未能确认：文件可能处于中间状态，请用本页的恢复功能处理。",
                    "Read-back verification failed and the rollback could not be confirmed: the file may be in an intermediate state — use this page's restore.")
            }
        }
    }

    /// A missing or inaccessible configuration is not evidence of an off state.
    private static func thermalRead() -> (path: String, result: PlistRead) {
        var missing: (String, PlistRead)?
        var unreadable: (String, PlistRead)?
        for path in thermalPaths {
            let result = readPlistResult(path)
            switch result {
            case .loaded: return (path, result)
            case .missing: if missing == nil { missing = (path, result) }
            case .unreadable: if unreadable == nil { unreadable = (path, result) }
            }
        }
        // Explicit ENOENT on either spelling means the stock file
        // really is absent and may be created; a pure access
        // failure stays unreadable and is never written over.
        return missing ?? unreadable ?? (thermalPath, .missing)
    }

    static var otaState: (Bool?, String?) {
        var complete = true
        for path in otaPaths {
            switch readPlistResult(path) {
            case .loaded(let plist):
                let on = otaKeys.allSatisfy { key, value in
                    switch (value, plist[key]) {
                    case let (expected as String, actual as String): return expected == actual
                    case let (expected as Bool, actual as Bool): return expected == actual
                    default: return false
                    }
                }
                // On in either domain counts as on: a partial
                // turn-off must not read back as off.
                if on { return (true, nil) }
            case .missing, .unreadable:
                complete = false
            }
        }
        guard complete else {
            return (nil, LilaCopy.localized("升级配置读取不完整，请在系统设置中确认当前状态。",
                                            "Update settings were only partially readable. Check the current state in Settings."))
        }
        return (false, LilaCopy.localized("未检测到完整的禁止升级配置。", "No complete update-block configuration detected."))
    }

    /// Returns how many of the two paths were written.
    @discardableResult
    static func setOTADisabled(_ disabled: Bool) throws -> Int {
        var changes: [String: Any?] = [:]
        for (key, value) in otaKeys {
            // updateValue, not subscript assignment: assigning
            // nil through the subscript deletes the entry, which
            // made turning off apply zero changes.
            changes.updateValue(disabled ? value : nil, forKey: key)
        }
        var lastError: Error?
        var applied = 0
        for (index, path) in otaPaths.enumerated() {
            do {
                try apply(
                    path: path, backupName: "ota-\(index).plist", changes: changes,
                    unwritableHint: "MobileAsset 偏好文件不可写，禁止升级未生效。请确认访问令牌有效后重试。")
                applied += 1
            } catch { lastError = error }
        }
        if applied == 0, let lastError { throw lastError }
        return applied
    }

    // MARK: - Original-value restore (one-click restore)

    /// How restoring these two switches was carried out, so
    /// callers report the truth instead of a blanket "restored".
    /// apply() captures a first-write backup record per file
    /// (SystemTweaksBackups/<name>) holding each managed key's
    /// original value, or its recorded absence, plus whether the
    /// file itself existed. Restore writes those recorded
    /// originals back through the same verified apply() path.
    /// Deleting the keys is only the fallback for installs whose
    /// backup record is missing, and it is reported as such —
    /// before this, restore called setXDisabled(false) and the
    /// recorded originals were never read by any restore path,
    /// so a key that predated LilaShift with a different value
    /// was deleted instead of restored (full-source audit
    /// 2026-12-26, item 8).
    enum OriginalRestore: Equatable {
        case wroteBackOriginals
        case deletedKeysFallback
        case nothingToDo
    }

    private static func backupRecord(_ name: String) -> [String: Any]? {
        guard let data = try? Data(contentsOf: backupURL(name)),
              let record = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any]
        else { return nil }
        return record
    }

    static var hasThermalOriginal: Bool { backupRecord("thermal.plist") != nil }

    static var hasOTAOriginal: Bool {
        (0..<otaPaths.count).contains { backupRecord("ota-\($0).plist") != nil }
    }

    /// Restore has work to do when the switch is on, or when a
    /// recorded original differs from the current value (the key
    /// may have been deleted on this page after LilaShift wrote
    /// it, which still owes the original value back).
    static var thermalNeedsRestore: Bool {
        // Never probe on a clean installation or change a setting whose
        // recorded origin disabled system protection.
        guard let record = backupRecord("thermal.plist"),
              record[thermalKey] == nil || (record[thermalKey] as? Bool) == false
        else { return false }
        switch thermalRead().result {
        case .loaded(let plist): return (plist[thermalKey] as? Bool) == true
        case .missing: return false
        case .unreadable: return true // report the read error if the user requests recovery
        }
    }

    static var otaNeedsRestore: Bool {
        if otaState.0 == true { return true }
        for index in otaPaths.indices {
            guard let record = backupRecord("ota-\(index).plist"),
                  case .loaded(let plist) = readPlistResult(otaPaths[index])
            else { continue }
            for key in otaKeys.keys {
                switch (record[key], plist[key]) {
                case (nil, nil): continue
                case let (expected as String, actual as String):
                    if expected != actual { return true }
                case let (expected as Bool, actual as Bool):
                    if expected != actual { return true }
                default: return true
                }
            }
        }
        return false
    }

    static func restoreThermalOriginal() throws -> OriginalRestore {
        guard thermalNeedsRestore, let record = backupRecord("thermal.plist"),
              record[thermalKey] == nil || (record[thermalKey] as? Bool) == false
        else { return .nothingToDo }
        let (path, result) = thermalRead()
        if case .unreadable(let reason) = result {
            throw TweakError.zh(
                "disabled.plist 无法读取（\(reason)），已停止还原以免覆盖原厂配置。请确认签名包名与证书一致、重新导入令牌后重试。",
                "disabled.plist unreadable; restore stopped. Check signing/token and retry.")
        }
        let fileExisted = (record["existed"] as? Bool) ?? false
        if !fileExisted {
            // The file itself was created by LilaShift's first
            // write: the true original state is its absence.
            // Remove it when nothing else lives in it now;
            // otherwise just take our key back out.
            if case .loaded(let plist) = result {
                var dict = plist
                dict.removeValue(forKey: thermalKey)
                if dict.isEmpty {
                    try Hotd0g.remove(path)
                    return .wroteBackOriginals
                }
            }
            try apply(
                path: path, backupName: "thermal.plist",
                changes: [thermalKey: nil],
                unwritableHint: "disabled.plist 属于 root，本机 App 可能写不进。温控未被修改，不要相信任何“已成功”提示；可改用电脑端工具写入。")
            return .wroteBackOriginals
        }
        var changes: [String: Any?] = [:]
        // updateValue, not subscript assignment, so a recorded
        // absence lands as an explicit delete entry.
        changes.updateValue(record[thermalKey], forKey: thermalKey)
        try apply(
            path: path, backupName: "thermal.plist", changes: changes,
            unwritableHint: "disabled.plist 属于 root，本机 App 可能写不进。温控未被修改，不要相信任何“已成功”提示；可改用电脑端工具写入。")
        return .wroteBackOriginals
    }

    /// Per-path OTA restore. `restored` counts paths written back
    /// from their backup record, `fallback` counts paths handled
    /// by key deletion (no record), `failed` counts paths that
    /// errored — a partial result is reported as partial, never
    /// as a blanket success (audit item 8: setOTADisabled's
    /// one-of-two-paths success used to read as full success).
    static func restoreOTAOriginal() throws
        -> (restored: Int, fallback: Int, failed: Int) {
        var restored = 0
        var fallback = 0
        var failed = 0
        var lastError: Error?
        for (index, path) in otaPaths.enumerated() {
            let name = "ota-\(index).plist"
            guard let record = backupRecord(name) else {
                // No record for this path: only touch it when a
                // block value is actually present there.
                guard case .loaded(let plist) = readPlistResult(path) else { continue }
                let blockPresent = otaKeys.contains { key, value in
                    switch (value, plist[key]) {
                    case let (expected as String, actual as String): return expected == actual
                    case let (expected as Bool, actual as Bool): return expected == actual
                    default: return false
                    }
                }
                guard blockPresent else { continue }
                do {
                    var changes: [String: Any?] = [:]
                    for key in otaKeys.keys { changes.updateValue(nil, forKey: key) }
                    try apply(
                        path: path, backupName: name, changes: changes,
                        unwritableHint: "MobileAsset 偏好文件不可写，禁止升级未生效。请确认访问令牌有效后重试。")
                    fallback += 1
                } catch {
                    failed += 1
                    lastError = error
                }
                continue
            }
            do {
                var changes: [String: Any?] = [:]
                for key in otaKeys.keys {
                    changes.updateValue(record[key], forKey: key)
                }
                try apply(
                    path: path, backupName: name, changes: changes,
                    unwritableHint: "MobileAsset 偏好文件不可写，禁止升级未生效。请确认访问令牌有效后重试。")
                // A file LilaShift created (recorded as not
                // existing) that is empty again after the
                // write-back goes away entirely.
                if (record["existed"] as? Bool) == false,
                   case .loaded(let after) = readPlistResult(path), after.isEmpty {
                    try? Hotd0g.remove(path)
                }
                restored += 1
            } catch {
                failed += 1
                lastError = error
            }
        }
        if restored + fallback == 0, failed > 0, let lastError {
            throw lastError
        }
        return (restored, fallback, failed)
    }
}

struct SystemTweaksView: View {
    @State private var ota: Bool?
    @State private var otaNote: String?
    @State private var message: String?
    @State private var messageIsError = true
    @State private var busy = false
    @State private var statusRequest: UUID?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                card(
                    title: LilaCopy.localized("禁止系统升级", "Block System Updates"),
                    symbol: "arrow.down.circle.dotted",
                    state: ota, note: otaNote,
                    body: LilaCopy.localized(
                        "把 MobileAsset 更新源指向 tvOS 种子通道（共 7 个键），软件更新将不再列出新版本；关闭开关全部删除还原。验证：设置 → 通用 → 软件更新，不再出现新版本即生效。写入前备份原键、回读校验、失败回滚。",
                        "Points MobileAsset update sources at the tvOS seed channel (7 keys) so Software Update lists nothing; turning off removes all keys. Verify in Settings → General → Software Update. Original keys are backed up, read back, and rolled back on failure."),
                    toggle: { setOTA($0) })
                PairingChannelCard()
                if busy {
                    Label(LilaCopy.localized("正在写入并回读校验…", "Writing and verifying…"),
                          systemImage: "hourglass")
                        .font(LilaTypography.body)
                        .foregroundStyle(LilaColors.muted)
                }
                if let message {
                    if messageIsError {
                        LilaDiagnosticCard(message: message,
                            details: LilaCopy.localized("系统设置 · 操作未完成。重新尝试只会刷新状态。", "System settings · operation incomplete. Retry only refreshes the status."),
                            retry: { refresh() })
                        .disabled(busy)
                    } else {
                        Text(message)
                            .font(LilaTypography.body)
                            .foregroundStyle(LilaColors.success)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .background(LilaAuroraBackground())
        .navigationTitle(LilaCopy.localized("系统更新与配对", "System Updates & Pairing"))
        .navigationBarTitleDisplayMode(.inline)
        .task { refresh() }
    }

    private func card(title: String, symbol: String, state: Bool?,
                      note: String?, body: String,
                      toggle: @escaping (Bool) -> Void) -> some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                HStack {
                    Label(title, systemImage: symbol)
                        .font(LilaTypography.body.bold())
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { state ?? false },
                        set: { toggle($0) }))
                        .labelsHidden()
                        .disabled(busy)
                }
                if state == nil {
                    Text(LilaCopy.localized("当前状态未确认，开关位置不代表已关闭。", "Status unconfirmed. The switch position does not mean off."))
                        .foregroundStyle(LilaColors.muted)
                }
                Text(note.map { $0 + "\n" + body } ?? body)
                    .font(LilaTypography.body)
                    .foregroundStyle(LilaColors.muted)
            }
        }
    }

    private func refresh() {
        guard !busy, statusRequest == nil else { return }
        let request = UUID()
        statusRequest = request
        Task.detached(priority: .userInitiated) {
            let ota = SystemTweaksStore.otaState
            await MainActor.run {
                guard self.statusRequest == request else { return }
                self.statusRequest = nil
                self.ota = ota.0
                self.otaNote = ota.1
            }
        }
    }

    private func setOTA(_ value: Bool) {
        run {
            let applied = try SystemTweaksStore.setOTADisabled(value)
            let partial = applied < SystemTweaksStore.otaPaths.count
            if value {
                return LilaCopy.localized(
                    "禁止系统升级已写入并回读校验通过（\(applied)/\(SystemTweaksStore.otaPaths.count) 处路径）。系统偏好有缓存：请重启手机，再到设置 → 通用 → 软件更新确认不再列出新版本；重启后仍列出说明当前系统不认这组键，请反馈。",
                    "Update block written and verified (\(applied)/\(SystemTweaksStore.otaPaths.count) paths). Reboot, then check Settings → General → Software Update.")
                    + (partial ? LilaCopy.localized(
                        "注意：有一处路径写不进，可能影响生效。",
                        " Note: one path was not writable and may affect it.") : "")
            }
            return LilaCopy.localized(
                "禁止系统升级已关闭，7 个键已删除并回读校验通过（\(applied)/\(SystemTweaksStore.otaPaths.count) 处路径）。重启后软件更新恢复正常检查。",
                "Update block removed and verified (\(applied)/\(SystemTweaksStore.otaPaths.count) paths). Reboot to restore update checks.")
                + (partial ? LilaCopy.localized(
                    "注意：有一处路径没能处理，该路径上的键可能仍在，关闭可能不完全。",
                    " Note: one path could not be processed; its keys may still be present, so the block may not be fully removed.") : "")
        }
    }

    /// Every tap reports back: busy indicator while writing,
    /// then a success line or the concrete failure reason.
    /// Never silent.
    private func run(success: String, _ operation: @escaping () throws -> Void) {
        run { try operation(); return success }
    }

    private func run(_ operation: @escaping () throws -> String) {
        guard !busy else { return }
        statusRequest = nil
        busy = true
        message = nil
        Task.detached(priority: .userInitiated) {
            do {
                let success = try operation()
                await MainActor.run {
                    busy = false
                    message = success
                    messageIsError = false
                    refresh()
                }
            } catch {
                await MainActor.run {
                    busy = false
                    message = LilaCopy.localized("操作失败：", "Failed: ")
                        + error.localizedDescription
                    messageIsError = true
                    refresh()
                }
            }
        }
    }
}

/// 签名体检 (2026-12-20; idea cross-checked against SigCheck,
/// MIT, in hjbbn146/vellum — Vellum itself is not fully open
/// source and no closed module is copied): one overall verdict,
/// then only the readings that change what the user can do —
/// bundle ID, signing identity, the Siri entitlement and the
/// signing expiry. (58000062: the wildcard, container-entitlement
/// and signing-summary rows were removed; for a random-bundle
/// certificate plus token they reported the normal state as
/// failures.)
struct SigningHealthView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var installedAccess = HomeTokenCertStatusModel()
    @State private var rows: [(String, String, Bool?)] = []
    @State private var showTokenImport = false
    @State private var verdict: HomeTokenStatus = .unchecked
    @State private var parentGrantNote: String?
    @State private var installedExpiry: Date?
    @State private var hostExpiry: Date?
    @State private var expiryDetail: String?
    @State private var mismatch = false

    private var healthTitle: String {
        let snapshot = installedAccess.snapshot
        if snapshot.bundleMatches == false { return LilaCopy.localized("包名不一致", "Bundle mismatch") }
        if let installedExpiry { return signingRemainingText(expiry: installedExpiry) }
        if let hostExpiry { return LilaCopy.localized("主程序 · ", "Host · ") + signingRemainingText(expiry: hostExpiry) }
        if let count = snapshot.grants.distinctContainerCount, count > 0 {
            return LilaCopy.localized("\(count) 个共享容器可达", "\(count) accessible groups")
        }
        return expiryChecked ? LilaCopy.localized("未读到有效期", "Expiry unavailable") : AL("Not Checked")
    }
    @State private var expiryRevision = UUID()
    @State private var expiryText: String?
    @State private var expiryResolved = false
    @State private var expiryChecked = false
    @ObservedObject private var facetModule = FacetModuleModel.shared

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                LilaSignatureBanner(
                    title: LilaCopy.localized("签名体检 · 当前安装包", "Signing check · Installed copy"),
                    value: healthTitle,
                    detail: installedAccess.snapshot.grants.summary(matches: installedAccess.snapshot.bundleMatches),
                    symbol: "shield.lefthalf.filled")
                    .accessibilityIdentifier("signing-health-banner")
                // The full picture — installed grants merged
                // with the saved material's measured abilities —
                // lives on the permission overview; both pages
                // read the same verdict core.
                NavigationLink {
                    PermissionOverviewView()
                } label: {
                    LilaGlassCard {
                        HStack(spacing: LilaSpacing.medium) {
                            Image(systemName: "list.bullet.shield")
                                .font(.title3)
                                .foregroundStyle(LilaColors.brand)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(LilaCopy.localized("权限总览", "Permissions overview"))
                                    .font(LilaTypography.cardTitle)
                                    .foregroundStyle(LilaColors.ink)
                                Text(LilaCopy.localized("把本页的安装授予与已导入资料的能力合并成一份判定，逐项说明够不够、影响什么。",
                                                         "This page's installed grants merged with the saved material's abilities into one verdict, item by item."))
                                    .font(.footnote)
                                    .foregroundStyle(LilaColors.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LilaColors.muted)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("signing-health-to-overview")
                // Parent-grant state: when the D layer's last
                // attempt recorded canRace == false, show the same
                // evidence-split copy the home device card uses
                // (GestaltManager's failure key) here, where the
                // user is already looking at the signature, instead
                // of a generic "read failed".
                if let parentGrantNote {
                    Text(parentGrantNote)
                        .font(.subheadline)
                        .foregroundStyle(LilaColors.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                LilaGlassCard {
                    VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                        Label(LilaCopy.localized("当前安装 · 共享容器", "Installed App Groups"),
                              systemImage: "square.stack.3d.up")
                            .font(LilaTypography.cardTitle)
                        if let expiryDetail, installedExpiry == nil {
                            Label(expiryDetail, systemImage: "calendar.badge.exclamationmark")
                                .font(.footnote).foregroundStyle(LilaColors.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        InstalledGroupReadings(grants: installedAccess.snapshot.grants)
                        Text(InstalledGroupReadings.note)
                            .font(.footnote)
                            .foregroundStyle(LilaColors.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                LilaGlassCard {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 12) {
                            Label(verdictText, systemImage: verdictSymbol)
                                .font(.subheadline).foregroundStyle(verdictColor)
                                .fixedSize(horizontal: false, vertical: true)
                            Button(LilaCopy.localized("导入令牌", "Import Token")) { showTokenImport = true }
                                .buttonStyle(.bordered)
                                .frame(minHeight: LilaSpacing.minTapTarget)
                        }.padding(.top, 8)
                    } label: {
                        Label(LilaCopy.localized("高级文件访问（可选）", "Advanced file access (optional)"),
                              systemImage: "folder.badge.gearshape").font(.headline)
                    }
                }
                LilaGlassCard {
                    VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                        ForEach(rows, id: \.0) { row in
                            checkRow(title: row.0, detail: row.1, state: row.2)
                        }
                        if expiryChecked {
                            checkRow(title: LilaCopy.localized("签名到期", "Signing expiry"),
                                     detail: expiryText ?? LilaCopy.localized("未读取到", "Not read"),
                                     state: expiryResolved ? true : nil)
                        }
                        // Registration note (60000049): what the
                        // signing actually decides is bundle-id
                        // consistency — a mismatched application
                        // identifier is refused outright (4097) —
                        // while the iOS 27.3 read itself stays an
                        // intermittent race even with every
                        // capability enabled; iOS 27.3.1 restored
                        // the stable reading route. State those
                        // facts where the certificate state is
                        // judged, instead of presenting the Siri /
                        // App Groups checkboxes as the deciding
                        // requirement (the 60000003 claim, which
                        // sent fully-enabled partner signatures
                        // back to re-register for no reason).
                        Text(L("Registration note: device reading can only start when the signing's application identifier matches the installed bundle id — a mismatch is refused by the system service (error 4097). On iOS 27.3 the read is a race that succeeds only intermittently, even with every App ID capability enabled; iOS 27.3.1 restored the stable reading route."))
                            .font(.subheadline)
                            .foregroundStyle(LilaColors.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                // A Bundle ID mismatch is only worth one plain
                // sentence when it actually costs the user
                // something — here, the expiry read (58000062).
                // Otherwise it is the normal state of a
                // random-bundle certificate and stays unmentioned.
                if expiryChecked, !expiryResolved, mismatch {
                    Text(LilaCopy.localized(
                        "签名包名与当前紫序包名不一致，尚未确认安装包有效期。请核对签名和描述文件。",
                        "The signing bundle ID differs from the installed app. Package validity is unconfirmed. Check the signature and provisioning profile."))
                        .font(.subheadline)
                        .foregroundStyle(LilaColors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .background(LilaBrandCanvas())
        .tint(LilaColors.brand)
        .navigationTitle(LilaCopy.localized("签名体检", "Signing Health Check"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scenePhase) {
            if scenePhase == .active { installedAccess.refreshOnForeground() }
        }
        .refreshable {
            await installedAccess.recheckSignature()
            guard !Task.isCancelled else { return }
            await loadExpiry()
        }
        .onDisappear { installedAccess.stop() }
        .task { await loadExpiry() }
        // The classify snapshot lands asynchronously; when the
        // signing method arrives after the first verdict was
        // computed, recompute so a direct signing is not left
        // showing a token problem it does not have.
        .onChange(of: installedAccess.snapshot.method) { _, method in
            verdict = Self.currentVerdict(
                signingDirect: method.grantsWithoutToken)
        }
        .sheet(isPresented: $showTokenImport, onDismiss: {
            verdict = Self.currentVerdict(
                signingDirect: installedAccess.snapshot.method.grantsWithoutToken)
        }) {
            FacetTokenImportView()
                .environmentObject(facetModule)
        }
    }

    private func checkRow(title: String, detail: String, state: Bool?) -> some View {
        HStack(alignment: .top, spacing: LilaSpacing.medium) {
            Image(systemName: state == nil ? "minus.circle"
                  : (state! ? "checkmark.circle.fill" : "xmark.circle.fill"))
                .foregroundStyle(state == nil ? LilaColors.muted
                                 : (state! ? LilaColors.success : LilaColors.error))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(LilaTypography.body.bold())
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(LilaColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    /// The D layer's last attempt diagnostics say whether the
    /// hotd0g parent grant yielded access: when it does not,
    /// canRace stays false and the race never starts. That
    /// signal does not by itself prove a signing-profile problem —
    /// the grant also fails intermittently under the system limit
    /// on fully-enabled signatures — so, exactly like the home
    /// device card's failure key, the note splits on the one
    /// provable signature defect (a bundle-id mismatch, refused
    /// with 4097) and otherwise splits on the OS band: the
    /// intermittent race on iOS 27.3, a stable-route failure on
    /// iOS 27.3.1, whose release restored the stable route.
    /// No attempt yet — empty diagnostics — shows nothing:
    /// unknown, never a guessed verdict.
    private static func parentGrantFailureNote() -> String? {
        let diagnostics = GXMGTokenAccess.diagnostics()
        guard let canRace = diagnostics["canRace"] as? Bool, !canRace else { return nil }
        if Hotd0g.bundleMismatch() {
            return L("The signing's application identifier belongs to a different bundle id, so the system service refused the connection (error 4097) and device reading cannot start. Reinstall from the official direct-install page so the installed bundle id matches the signing; signing again under another mismatched bundle id fails the same way.")
        }
        if stableRouteRestored {
            return L("Device reading did not get through this time. This system (iOS 27.3.1 or a later 27.3 patch) reads through the stable route that 27.3.1 restored — not the iOS 27.3 race — so this failure is not a signing problem: keep the iPhone unlocked with the screen on and read again. Re-signing, switching certificates or reinstalling will not help.")
        }
        return L("Device reading did not get through this time. On iOS 27.3 it relies on a system parent-authorization race that succeeds only intermittently, so this failure is not a signing problem: keep the iPhone unlocked with the screen on and read again. Re-signing, switching certificates or reinstalling will not help.")
    }

    /// Whether this OS is in the band where the stable reading
    /// route is restored (iOS 27.3.1 within the 27.3 line) — the
    /// same band the manager's route gate
    /// (`DeviceAccessProvider.mgStableRouteRestored`) keys off:
    /// a parent-grant failure there is a stable-route failure,
    /// not the iOS 27.3 race.
    private static var stableRouteRestored: Bool {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return version.majorVersion == 27 && version.minorVersion == 3 && version.patchVersion >= 1
    }

    /// Refresh optional access only on explicit state changes.
    /// `signingDirect` comes from the same classify snapshot the
    /// home card reads (`HomeTokenCertStatusModel`): a signing
    /// that grants by itself must not be reported as a missing
    /// or stale token here either.
    private static func currentVerdict(signingDirect: Bool) -> HomeTokenStatus {
        if !Hotd0g.isUnsandboxed, Hotd0g.activeTokenPaths.isEmpty,
           !Hotd0g.savedTokenStrings.isEmpty {
            Hotd0g.consumeSavedTokens()
        }
        return HomeTokenStatus.verdict(
            unsandboxed: Hotd0g.isUnsandboxed,
            savedCount: Hotd0g.savedTokenStrings.count,
            activeCount: Hotd0g.activeTokenPaths.count,
            libraryCovered: Hotd0g.hasTokenCoverage(
                for: "/private/var/mobile/Library"),
            signingDirect: signingDirect)
    }

    private var verdictText: String {
        switch verdict {
        case .notNeeded:
            return LilaCopy.localized("当前安装无需令牌。扩展权限见下方共享容器。",
                                      "This install needs no token. Check extension access below.")
        case .notNeededForSigning:
            return LilaCopy.localized("当前签名无需令牌。扩展权限需单独核对。",
                                      "This signing needs no token. Extension access is checked separately.")
        case .usable:
            return LilaCopy.localized("令牌可用。扩展权限需单独核对。",
                                      "Token available. Extension access is checked separately.")
        case .partial(let coveredCount):
            return LilaCopy.localized("已识别 \(coveredCount) 项文件访问权限。部分目录尚未授权，不影响签名检查。",
                                      "\(coveredCount) file permissions detected. Some folders are restricted; signing checks are independent.")
        case .notImported:
            return LilaCopy.localized("令牌还没导入，需要令牌的功能暂时用不了，先导入令牌再用。",
                                      "No token imported yet: features that need one stay unavailable until you import it.")
        case .stale:
            return LilaCopy.localized("令牌已失效，需要令牌的功能暂时用不了，重新生成并导入新令牌即可恢复。",
                                      "The token has expired: features that need one stay unavailable until a fresh token is imported.")
        case .unchecked:
            return LilaCopy.localized("签名状态还没有检查完成。",
                                      "Signing status has not been checked yet.")
        }
    }

    private var verdictSymbol: String {
        switch verdict {
        case .notNeeded, .notNeededForSigning, .usable: return "checkmark.shield.fill"
        case .partial, .notImported, .stale: return "exclamationmark.shield"
        case .unchecked: return "shield"
        }
    }

    private var verdictColor: Color {
        switch verdict {
        case .notNeeded, .notNeededForSigning, .usable: return LilaColors.success
        case .partial, .notImported, .stale: return LilaColors.warning
        case .unchecked: return LilaColors.muted
        }
    }

    /// Same fallback chain as the Home version card: installed
    /// package receipt first, then saved certificate/profile
    /// material, labelled so saved material never impersonates
    /// the package expiry.
    private func loadExpiry() async {
        let request = UUID()
        expiryRevision = request
        async let reading = SigningWorker().overview()
        let identityRows = await Task.detached(priority: .userInitiated) { Self.check() }.value
        let refreshed = try? await reading
        guard request == expiryRevision, !Task.isCancelled else { return }
        rows = identityRows
        verdict = Self.currentVerdict(
            signingDirect: installedAccess.snapshot.method.grantsWithoutToken)
        parentGrantNote = Self.parentGrantFailureNote()
        mismatch = Hotd0g.bundleMismatch()
        expiryChecked = true
        installedExpiry = refreshed?.installed?.expiry
        hostExpiry = refreshed?.hostOnlyExpiry
        expiryDetail = refreshed?.expiryExplanation ?? LilaCopy.localized("读取失败，请下拉重试。", "Pull to retry the failed check.")
        expiryText = nil
        expiryResolved = false
        if let hostExpiry, installedExpiry == nil {
            expiryText = LilaCopy.localized("仅主程序 · ", "Host only · ") + signingRemainingText(expiry: hostExpiry)
            expiryResolved = hostExpiry > Date()
            return
        }
        guard let overview = refreshed,
              let resolved = HomeExpirySource.resolve(
                installed: overview.installed?.expiry,
                savedCertificate: overview.certificateExpiry,
                savedProfile: overview.earliestProfileExpiry)
        else { return }
        let remaining = signingRemainingText(expiry: resolved.date)
            + LilaCopy.localized(" · 至 ", " · through ")
            + resolved.date.formatted(date: .abbreviated, time: .omitted)
        switch resolved.source {
        case .installedPackage:
            expiryText = remaining
        case .savedCertificate:
            expiryText = LilaCopy.localized("已保存证书 ", "Saved certificate ") + remaining
        case .savedProfile:
            expiryText = LilaCopy.localized("已保存描述文件 ", "Saved profile ") + remaining
        }
        expiryResolved = resolved.date > Date()
    }

    private nonisolated static func check() -> [(String, String, Bool?)] {
        let bundleID = Bundle.main.bundleIdentifier ?? "—"
        var entitlements: [String: Any]?
        if let executable = Bundle.main.executableURL,
           let data = try? Data(contentsOf: executable, options: .mappedIfSafe) {
            entitlements = GXEntitlementsReader.entitlements(inMachOData: data)
                as? [String: Any]
        }
        let appID = entitlements?["application-identifier"] as? String
        let team = entitlements?["com.apple.developer.team-identifier"] as? String
        let siri = entitlements?["com.apple.developer.siri"] as? Bool
        let wifi = WiFiCurrentNetwork.grant(in: entitlements)
        func zh(_ chinese: String, _ english: String) -> String {
            LilaCopy.localized(chinese, english)
        }
        // Only rows that change what the user can do (58000062
        // cleanup): the wildcard / container-entitlement /
        // signing-summary rows were deleted — for a random-bundle
        // certificate plus token they report the normal state as
        // failures. A bundle mismatch surfaces once, in plain
        // words, only when it actually blocks the expiry read
        // (see the note under the card in `body`).
        return [
            (zh("当前 Bundle ID", "Current Bundle ID"), bundleID, true),
            (zh("签名身份", "Signing identity"),
             appID ?? zh("未读取到签名 application-identifier（未签名或解析失败）",
                         "No application-identifier read (unsigned or parse failure)"),
             appID == nil ? nil : true),
            (zh("Siri 权限", "Siri entitlement"),
             siri == nil ? zh("未读取到", "Not read")
                 : (siri! ? zh("已包含 com.apple.developer.siri", "com.apple.developer.siri present")
                    : zh("未声明 Siri 权限", "Siri not declared")),
             siri),
            (zh("读取 Wi-Fi 名称", "Read Wi-Fi name"),
             wifi == true ? zh("签名包含权限，识别还需系统许可", "Signed; system permission still applies")
                 : (wifi == false ? zh("未包含，可手动填写", "Not included; manual entry available")
                    : zh("未读取到", "Not read")), wifi == true ? true : nil),
            (zh("团队标识", "Team identifier"), team ?? zh("未读取到", "Not read"),
             team == nil ? nil : true),
        ]
    }
}

/// Pairing storage and the two independent connectivity observations.
/// A failed TCP check is not evidence about the saved credential.
struct PairingChannelHealth: Equatable {
    enum Reading: String, Sendable { case unknown, absent, readable, empty, unavailable }
    private(set) var reading: Reading = .unknown
    private(set) var saved: Bool?
    private(set) var interfacePresent: Bool?
    private(set) var serviceAnswered: Bool?
    private(set) var lastCheck: Date?
    private(set) var checkID: UUID?
    private(set) var lastFailure: String?

    mutating func record(_ next: Reading) {
        reading = next
        switch next {
        case .absent: saved = false
        case .readable, .empty: saved = true
        case .unknown, .unavailable: break
        }
    }

    mutating func noteSave() {
        saved = true
        reading = .unknown
        lastCheck = nil
        lastFailure = nil
        invalidate()
    }

    mutating func invalidate() {
        checkID = nil
        interfacePresent = nil
        serviceAnswered = nil
    }

    mutating func begin() -> UUID {
        invalidate()
        let id = UUID()
        checkID = id
        return id
    }

    mutating func finish(id: UUID, reading: Reading, interface: Bool, response: Bool?, probeRequested: Bool,
                         checkedAt: Date = Date()) {
        guard id == checkID else { return }
        checkID = nil
        record(reading)
        interfacePresent = interface
        serviceAnswered = response
        guard probeRequested else { return }
        lastCheck = checkedAt
        if response == true {
            // Interface enumeration can lag a newly connected tunnel.
            lastFailure = nil
        } else if !interface {
            lastFailure = LilaCopy.localized("未检测到本地连接接口，服务尚未验证。",
                                             "No local interface detected. Service not verified.")
        } else if response == false {
            lastFailure = LilaCopy.localized("接口已出现，但本次未收到服务端口响应。",
                                             "Interface present, but no response from the service port.")
        }
    }

    var details: String {
        func flag(_ value: Bool?) -> String {
            guard let value else { return "unknown" }
            return value ? "yes" : "no"
        }
        return [
            "pairing.storage=\(flag(saved))", "pairing.read=\(reading.rawValue)",
            "interface=\(flag(interfacePresent))", "service.tcp=\(flag(serviceAnswered))",
            "checked=\(lastCheck?.ISO8601Format() ?? "—")",
            lastFailure ?? "",
        ].joined(separator: "\n")
    }
}

private enum PairingFileAccess {
    enum Issue: String, Error {
        case selection, read, length, format, save

        var explanation: String {
            switch self {
            case .selection:
                return LilaCopy.localized("未能选取配对文件。请重试。", "Could not select the pairing file. Retry.")
            case .read:
                return LilaCopy.localized("读取未完成。请确认文件已下载并重新选择。", "Read incomplete. Download the file and select it again.")
            case .length:
                return LilaCopy.localized("文件为空或超过大小限制，未保存。", "Empty or oversized file. Nothing was saved.")
            case .format:
                return LilaCopy.localized("配对文件格式不正确，已保留原有记录。", "Invalid pairing file. Existing records are unchanged.")
            case .save:
                return LilaCopy.localized("本次未能保存到钥匙串，请解锁后重试。", "Keychain save failed. Unlock and retry.")
            }
        }
    }

    static func reading() -> PairingChannelHealth.Reading {
        do {
            guard let bytes = try DVTPairingStore().loadPairingFile() else { return .absent }
            defer { bytes.wipe() }
            return bytes.isEmpty ? .empty : .readable
        } catch { return .unavailable }
    }

    static func save(_ url: URL) -> Issue? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            let size = try file.seekToEnd()
            guard size > 0, size < 1_000_000 else { return .length }
            try file.seek(toOffset: 0)
            var data = try file.read(upToCount: Int(size) + 1) ?? Data()
            defer { data.resetBytes(in: 0..<data.count) }
            guard data.count == Int(size) else { return .read }
            let bytes = DVTSecureBytes(data)
            defer { bytes.wipe() }
            do { _ = try DVTFFIPairingFile.fromBytes(bytes) }
            catch { return .format }
            do { try DVTPairingStore().savePairingFile(bytes) }
            catch { return .save }
            return nil
        } catch { return .read }
    }
}

struct PairingChannelCard: View {
    @State private var health = PairingChannelHealth()
    @State private var refreshTask: Task<Void, Never>?
    @State private var checkOnReturn = false
    @State private var importing = false
    @State private var saving = false
    @State private var importIssue: PairingFileAccess.Issue?
    @State private var replacingRecord = false
    private typealias LocalTunnel = DVTLocationViewModel.BuiltInLoopback
    @State private var loopbackTask: Task<Void, Never>?
    @State private var localStatus: NEVPNStatus?
    @State private var operationMessage: String?
    @Environment(\.scenePhase) private var scenePhase

    private var available: Bool { NetworkHubTunnelController.providerIdentifier != nil }
    private var active: Bool { localStatus.map { HubVPNProfiles.running($0) } ?? false }
    private var working: Bool { saving || importing || health.checkID != nil || loopbackTask != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            LilaGlassCard {
                VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                    Label(LilaCopy.localized("配对文件通道", "Pairing File Channel"),
                          systemImage: "link.badge.plus")
                        .font(LilaTypography.cardTitle)
                    Text(LilaCopy.localized(
                        "① 导入本机配对记录或在虚拟定位中完成配对。② 断开日常 VPN 后启动紫序内置回环。③ 核对服务响应。",
                        "1. Import this device’s record or pair in Location. 2. Disconnect regular VPN and start built-in loopback. 3. Check the service response."))
                        .font(.subheadline).foregroundStyle(LilaColors.muted)
                    statusRows
                    if available {
                        Button { switchLoopback(stop: active) } label: {
                            Label(active ? LilaCopy.localized("断开内置回环", "Disconnect loopback") :
                                      LilaCopy.localized("启动紫序内置回环", "Start built-in loopback"),
                                  systemImage: active ? "stop.circle" : "power")
                                .frame(maxWidth: .infinity, minHeight: 34)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.gestaltAccent)
                        .disabled(working)
                        .accessibilityIdentifier("pairing-local-tunnel")
                    } else {
                        Text(LocalTunnel.describe(LocalTunnel.Issue.missingProvider)).font(.footnote)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack { fileActions }.fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading) { fileActions }
                    }.disabled(working)
                    if loopbackTask != nil || health.checkID != nil {
                        ProgressView(LilaCopy.localized("正在确认本机通道…", "Checking local connection…"))
                    }
                    if let operationMessage {
                        Label(operationMessage, systemImage: "info.circle")
                            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    }
                    Text(LilaCopy.localized("记录只保存在本机钥匙串。回环不代理上网。收到服务响应不代表配对已验证，使用时会再次核对。",
                                            "The record stays in this device’s Keychain. Loopback does not proxy traffic. A response is not proof of pairing; pairing is verified when used."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
                .buttonStyle(.bordered)
                .font(LilaTypography.body)
                .lineLimit(nil)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let importIssue {
                LilaDiagnosticCard(message: importIssue.explanation,
                                   details: "pairing.import=\(importIssue.rawValue)\n\(health.details)",
                                   retry: requestImport)
                    .disabled(saving || importing)
            }
            if health.reading == .unavailable || health.reading == .empty {
                LilaDiagnosticCard(message: readingText, details: health.details,
                                   retry: { refresh(probe: false) })
                    .disabled(saving || health.checkID != nil)
            }
            if !working, let reason = health.lastFailure, health.lastCheck != nil {
                LilaDiagnosticCard(message: LilaCopy.localized("上次连接检查未通过：", "Last connection check failed: ") + reason,
                                   details: health.details,
                                   retry: { refresh(probe: true) })
                    .disabled(saving || health.checkID != nil)
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active && loopbackTask == nil { refresh(probe: checkOnReturn) }
            if phase == .background { cancelCheck() }
        }
        .onDisappear { loopbackTask?.cancel(); loopbackTask = nil; cancelCheck() }
        .confirmationDialog(LilaCopy.localized("替换已有配对记录？仅选择本机可信的文件。", "Replace the saved record? Only use a trusted file for this device."),
                            isPresented: $replacingRecord, titleVisibility: .visible) {
            Button(LilaCopy.localized("选择替换文件", "Choose replacement"), role: .destructive) { importing = true }
            Button(L("Cancel"), role: .cancel) {}
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .propertyList]) {
            importPairing($0)
        }
    }

    private func requestImport() {
        guard !working else { return }
        switch health.reading {
        case .readable, .empty: replacingRecord = true
        case .absent: importing = true
        case .unknown, .unavailable: refresh(probe: false)
        }
    }

    @ViewBuilder private var fileActions: some View {
        Button(LilaCopy.localized("导入配对文件", "Import pairing file"), action: requestImport)
        Button(LilaCopy.localized("重新检测", "Check again")) { refresh(probe: true) }
    }

    private var statusRows: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent(LilaCopy.localized("配对文件", "Pairing file"), value: savedText)
            LabeledContent(LilaCopy.localized("本地读取", "Local read"), value: readingText)
            Divider()
            if available {
                LabeledContent(LilaCopy.localized("系统回环", "System loopback"), value: localText)
            }
            LabeledContent(LilaCopy.localized("本机服务", "Service"), value: serviceText)
            if let last = health.lastCheck {
                Text(LilaCopy.localized("上次检测：", "Last check: ") + last.formatted(date: .omitted, time: .standard))
                    .font(.footnote).monospacedDigit().foregroundStyle(LilaColors.muted)
            }
        }
        .padding(14).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var localText: String {
        guard let localStatus else { return LilaCopy.localized("待核对", "Unconfirmed") }
        switch localStatus {
        case .connected: return LilaCopy.localized("已连接", "Connected")
        case .connecting, .reasserting: return LilaCopy.localized("正在连接", "Connecting")
        case .disconnecting: return LilaCopy.localized("正在断开", "Disconnecting")
        default: return LilaCopy.localized("未连接", "Disconnected")
        }
    }

    private func switchLoopback(stop: Bool) {
        guard available, !working, scenePhase == .active else { return }
        cancelCheck()
        operationMessage = nil
        loopbackTask = Task { @MainActor in
            do {
                if stop { try await LocalTunnel.disconnect() }
                else { try await LocalTunnel.activate() }
            } catch {
                guard !Task.isCancelled else { return }
                operationMessage = LocalTunnel.describe(error)
            }
            guard !Task.isCancelled else { return }
            loopbackTask = nil
            checkOnReturn = !stop && operationMessage == nil
            refresh(probe: checkOnReturn)
        }
    }

    private var savedText: String {
        if saving { return LilaCopy.localized("保存中…", "Saving…") }
        guard let saved = health.saved else { return LilaCopy.localized("未确认", "Unknown") }
        if health.reading == .unavailable {
            return saved ? LilaCopy.localized("上次已保存，本次状态待确认", "Previously saved; recheck pending")
                         : LilaCopy.localized("未确认", "Unknown")
        }
        return saved ? LilaCopy.localized("已保存", "Saved") : LilaCopy.localized("未保存", "Not saved")
    }

    private var readingText: String {
        switch health.reading {
        case .unknown: return LilaCopy.localized("待检查", "Unchecked")
        case .absent: return LilaCopy.localized("无本地记录", "No local record")
        case .readable: return LilaCopy.localized("可读取", "Readable")
        case .empty: return LilaCopy.localized("本地记录为空，请检查来源。", "Empty record. Check the source.")
        case .unavailable: return LilaCopy.localized("钥匙串暂时不可读，请解锁后重试。", "Keychain unavailable. Unlock and retry.")
        }
    }

    private var serviceText: String {
        guard let answered = health.serviceAnswered else { return LilaCopy.localized("未验证", "Not verified") }
        return answered ? LilaCopy.localized("已响应", "Responded") : LilaCopy.localized("未响应", "No response")
    }

    private func cancelCheck() {
        refreshTask?.cancel()
        refreshTask = nil
        health.invalidate()
    }

    private func refresh(probe: Bool) {
        guard !saving, loopbackTask == nil, scenePhase == .active else { return }
        cancelCheck()
        checkOnReturn = checkOnReturn || probe
        let id = health.begin()
        refreshTask = Task {
            let (reading, present) = await Task.detached {
                (PairingFileAccess.reading(), DVTVPNProbe.hasLoopbackInterface())
            }.value
            guard !Task.isCancelled, health.checkID == id else { return }
            let state = available ? (try? await LocalTunnel.status()) : nil
            guard !Task.isCancelled, health.checkID == id else { return }
            localStatus = state
            var response: Bool?
            if probe {
                if state == .connected { operationMessage = nil }
                // Reuse the same bounded check as the Location page. A late interface
                // notification must not suppress a real service result.
                response = (await DVTVPNProbe.probeCombined()) == .connected
            }
            guard !Task.isCancelled, health.checkID == id else { return }
            health.finish(id: id, reading: reading, interface: present, response: response, probeRequested: probe)
            refreshTask = nil
        }
    }

    private func importPairing(_ result: Result<URL, Error>) {
        guard !saving else { return }
        switch result {
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled { importIssue = .selection }
        case .success(let url):
            cancelCheck()
            saving = true
            importIssue = nil
            Task {
                let issue = await Task.detached { PairingFileAccess.save(url) }.value
                saving = false
                importIssue = issue
                if issue == nil { health.noteSave() }
                refresh(probe: checkOnReturn)
            }
        }
    }
}
