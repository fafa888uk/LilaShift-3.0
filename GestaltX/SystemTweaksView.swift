// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigningEngine
import SwiftUI
import UniformTypeIdentifiers

/// 温控与升级 (2026-12-20): two high-risk system switches aligned
/// with Nugget (leminlimez, AGPL-3.0; key facts cross-checked,
/// implementation independent — see THIRD_PARTY_NOTICES).
/// - 移除温控： disabled.plist key for thermalmonitord; the file
///   is root-owned, so an on-device write may genuinely fail —
///   that failure is reported plainly, never faked as success.
/// - 禁止系统升级： MobileAsset preferences pointed at the tvOS
///   developer seed (7 keys), so Software Update lists nothing.
/// Both back up original keys first, read back after writing,
/// and roll back on mismatch. Removing the keys restores stock.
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
            if let data = try? PropertyListSerialization.data(
                fromPropertyList: record, format: .binary, options: 0) {
                FileManager.default.createFile(atPath: backup.path, contents: data)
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
                if let original,
                   let restore = try? PropertyListSerialization.data(
                    fromPropertyList: original, format: .binary, options: 0) {
                    try? Hotd0g.write(path, restore)
                }
                throw TweakError.zh(
                    "写入后回读校验不一致，已回滚原文件。",
                    "Read-back verification failed; the original file was restored.")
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

    static var thermalState: (Bool?, String?) {
        switch thermalRead().result {
        case .loaded(let plist):
            return ((plist[thermalKey] as? Bool) == true, nil)
        case .missing:
            return (false, LilaCopy.localized("未找到 disabled.plist：当前未移除温控，开启时会新建该文件并回读校验。", "No disabled.plist yet; turning on creates it and verifies by read-back."))
        case .unreadable(let reason):
            return (nil, LilaCopy.localized("读取温控配置失败（\(reason)），多半是访问通道未授权：请确认签名包名与证书一致、重新导入令牌后重试。", "Thermal read failed; check signing/token and retry."))
        }
    }

    static func setThermalDisabled(_ disabled: Bool) throws {
        let (path, result) = thermalRead()
        if case .unreadable(let reason) = result {
            throw TweakError.zh(
                "disabled.plist 无法读取（\(reason)），已停止写入以免覆盖原厂配置。请确认签名包名与证书一致、重新导入令牌，或连接 LocalDevVPN 后重试。",
                "disabled.plist unreadable; nothing written. Check token/signing or connect LocalDevVPN.")
        }
        // .missing is an explicit ENOENT: no stock file exists to
        // preserve, so apply() creates it with just our key and
        // turning off deletes that key again.
        try apply(
            path: path, backupName: "thermal.plist",
            changes: [thermalKey: disabled ? true : nil],
            unwritableHint: "disabled.plist 属于 root，本机 App 可能写不进。温控未被修改，不要相信任何“已成功”提示；可改用电脑端工具写入。")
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
        if thermalState.0 == true { return true }
        guard let record = backupRecord("thermal.plist"),
              let original = record[thermalKey] as? Bool,
              let current = thermalState.0 else { return false }
        return current != original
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
        guard let record = backupRecord("thermal.plist") else {
            guard thermalState.0 == true else { return .nothingToDo }
            try setThermalDisabled(false)
            return .deletedKeysFallback
        }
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
    @State private var thermal: Bool?
    @State private var thermalNote: String?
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
                    title: LilaCopy.localized("移除温控（高风险）", "Disable Thermal Throttling (High Risk)"),
                    symbol: "thermometer.sun.fill",
                    state: thermal, note: thermalNote,
                    body: LilaCopy.localized(
                        "只在原 disabled.plist 字典合并 com.apple.thermalmonitord=true，保留全部原厂键，绝不清空文件；重启后生效，重启后请回来复查开关状态，关闭只删该键还原。警告：可能写不进（文件属 root，失败明确报错、绝不假装成功）；长期不降频加速电池与主板老化、可能出现电池未知部件提示、过热关机，A15 及以后机型不保证完全解除限频。另请注意：若系统版本已封堵 worse_query 访问通道（如 iOS 27.3），本页读取与写入均不可用，此时重新导入令牌也无效，请勿反复重导令牌。",
                        "Disables the thermalmonitord daemon; takes effect after reboot. Turning off removes the key. Warning: sustained no-throttle use accelerates battery and board aging. The file is root-owned and may not be writable from this app; failures are reported, never faked. Note: if your system version blocks the worse_query access channel (as on iOS 27.3), this page can neither read nor write, and re-importing the token will not help; do not keep re-importing it."),
                    toggle: { setThermal($0) })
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
        .navigationTitle(LilaCopy.localized("温控与升级", "Thermal & Updates"))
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
            let thermal = SystemTweaksStore.thermalState
            let ota = SystemTweaksStore.otaState
            await MainActor.run {
                guard self.statusRequest == request else { return }
                self.statusRequest = nil
                self.thermal = thermal.0
                self.thermalNote = thermal.1
                self.ota = ota.0
                self.otaNote = ota.1
            }
        }
    }

    private func setThermal(_ value: Bool) {
        run(success: value
            ? LilaCopy.localized("移除温控已写入并回读校验通过，重启后生效，请重启后回来复查。",
                                 "Thermal tweak written and verified; reboot to apply.")
            : LilaCopy.localized("温控已还原（键已删除）并回读校验通过，重启后生效。",
                                 "Thermal tweak removed and verified; reboot to apply.")) {
            try SystemTweaksStore.setThermalDisabled(value)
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
    @State private var rows: [(String, String, Bool?)] = []
    @State private var showTokenImport = false
    @State private var verdict: HomeTokenStatus = .unchecked
    @State private var parentGrantNote: String?
    @State private var bundleMismatch = false
    @State private var expiryText: String?
    @State private var expiryResolved = false
    @State private var expiryChecked = false
    @ObservedObject private var facetModule = FacetModuleModel.shared

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                // Overall verdict first (58000062 cleanup): one
                // line that says whether signing works and what it
                // affects, before any per-item detail.
                LilaGlassCard {
                    Label(verdictText, systemImage: verdictSymbol)
                        .font(LilaTypography.cardTitle)
                        .foregroundStyle(verdictColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Parent-grant state (60000003): when the D layer's
                // last attempt recorded canRace == false, the device
                // read failure is a signing-profile problem. Show
                // the same dedicated copy the home device card uses
                // here, where the user is already looking at the
                // signature, instead of a generic "read failed".
                if let parentGrantNote {
                    Text(parentGrantNote)
                        .font(.subheadline)
                        .foregroundStyle(LilaColors.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Bundle-ID mismatch (guidance batch, 2026-12-29):
                // when the signature's application-identifier
                // belongs to another app, the system service
                // refuses the client on the first message and the
                // parent grant behind device reading never lands —
                // a failure that reads exactly like a missing Siri
                // entitlement unless it is named. The expiry
                // footnote further down mentions the mismatch only
                // as an expiry caveat; this block states the cause,
                // the reading consequence and the fix, here where
                // the user is already judging the signature.
                if bundleMismatch {
                    LilaGlassCard {
                        VStack(alignment: .leading, spacing: LilaSpacing.small) {
                            Label(LilaCopy.localized("包名与证书不一致", "Bundle ID does not match the certificate"),
                                  systemImage: "exclamationmark.triangle")
                                .font(LilaTypography.cardTitle)
                                .foregroundStyle(LilaColors.warning)
                            Text(LilaCopy.localized("这个包的包名和证书绑定的包名对不上。系统服务在第一条消息就会拒连，父级授权拿不到，设备读取因此失败——看起来像缺 Siri 授权，其实不是授权的问题。",
                                                      "This package's bundle ID differs from the bundle ID bound to the certificate. The system service refuses the connection on the first message, the parent grant behind device reading never takes effect, and reading fails — it looks like a missing Siri entitlement, but it is not an authorization problem."))
                                .font(.subheadline)
                                .foregroundStyle(LilaColors.muted)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(LilaCopy.localized("下一步：到官网直装页重新安装与证书对应的正规包；或用证书自带的包名重新签名后再装。",
                                                      "Next step: reinstall the matching package from the official install page, or sign again with the certificate's own bundle ID."))
                                .font(.subheadline)
                                .foregroundStyle(LilaColors.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                // Token state + import live here too (2026-12-21
                // group feedback: import was only reachable from
                // the liquid-glass page). Same sheet the Facet
                // pages use; importing updates the version-card
                // section via the persisted-token defaults change.
                LilaGlassCard {
                    VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                        Label(LilaCopy.localized("沙盒令牌", "Sandbox Token"),
                              systemImage: "key.horizontal")
                            .font(LilaTypography.cardTitle)
                        Text(tokenStatusText)
                            .font(.subheadline)
                            .foregroundStyle(LilaColors.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(LilaCopy.localized("导入令牌", "Import Token")) {
                            showTokenImport = true
                        }
                        .buttonStyle(.borderedProminent)
                        .frame(minHeight: LilaSpacing.minTapTarget)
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
                        // Registration requirement (60000003),
                        // aligned with the upstream signing guide:
                        // the parent grant behind device reading
                        // only takes effect when the App ID carries
                        // these capabilities, so say so where the
                        // certificate state is judged.
                        Text(L("Registration requirement: the App ID used for signing must have Siri and App Groups enabled, or parent authorization cannot take effect."))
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
                if expiryChecked, !expiryResolved, Hotd0g.bundleMismatch() {
                    Text(LilaCopy.localized(
                        "证书包名与紫序包名不一致，这个包的到期时间读不到；不影响令牌和其他功能使用。",
                        "The certificate's bundle ID differs from LilaShift's, so this package's expiry cannot be read. Tokens and other features are unaffected."))
                        .font(.subheadline)
                        .foregroundStyle(LilaColors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .background(LilaAuroraBackground())
        .navigationTitle(LilaCopy.localized("签名体检", "Signing Health Check"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            rows = Self.check()
            verdict = Self.currentVerdict()
            parentGrantNote = Self.parentGrantFailureNote()
            bundleMismatch = Hotd0g.bundleMismatch()
            await loadExpiry()
        }
        .sheet(isPresented: $showTokenImport, onDismiss: {
            rows = Self.check()
            verdict = Self.currentVerdict()
            parentGrantNote = Self.parentGrantFailureNote()
            bundleMismatch = Hotd0g.bundleMismatch()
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
    /// hotd0g parent grant took effect: when the grant fails,
    /// canRace stays false and the 27.3+ race never starts, so the
    /// read failure is a signing-profile problem (missing Siri
    /// entitlement or VoiceShortcuts exception), not a generic
    /// denial. Surface the same dedicated copy the home device
    /// card shows (the GestaltManager failure key) when that is
    /// the recorded state. No attempt yet — empty diagnostics —
    /// shows nothing: unknown, never a guessed verdict.
    ///
    /// Guidance batch (2026-12-29): which copy the note carries
    /// follows the recorded failure category — the same
    /// classification the failure mapping and the home banner
    /// use. A bundle mismatch or an active cooldown behind the
    /// failed grant is not a missing Siri entitlement, and this
    /// page must not say it is; with no classified record on file
    /// the bundle check decides, as it did for the expiry
    /// footnote below.
    private static func parentGrantFailureNote() -> String? {
        let diagnostics = GXMGTokenAccess.diagnostics()
        guard let canRace = diagnostics["canRace"] as? Bool, !canRace else { return nil }
        switch DeviceAccessProvider.lastLiveReadFailureCategory {
        case .coolingDown:
            return L("Device reading is paused briefly: the system refused repeated attempts, so the access channel is cooling down. Wait for the countdown to finish, then read again.")
        case .bundleMismatch:
            return L("The installed app's bundle ID does not match the bundle ID bound to the signing certificate, so the system refused the connection. This is not a missing Siri entitlement. Reinstall the matching package from the official install page, or sign again with the certificate's own bundle ID.")
        case .parentGrant:
            return L("Parent authorization is not in effect: the signing profile lacks the Siri entitlement or the VoiceShortcuts exception. Register the App ID with Siri and App Groups enabled, then sign again.")
        default:
            if Hotd0g.bundleMismatch() {
                return L("The installed app's bundle ID does not match the bundle ID bound to the signing certificate, so the system refused the connection. This is not a missing Siri entitlement. Reinstall the matching package from the official install page, or sign again with the certificate's own bundle ID.")
            }
            return L("Parent authorization is not in effect: the signing profile lacks the Siri entitlement or the VoiceShortcuts exception. Register the App ID with Siri and App Groups enabled, then sign again.")
        }
    }

    /// Same consume-then-judge sequence as `tokenStatusText`:
    /// saved tokens are consumed before the verdict so a stale
    /// token reports 已失效 instead of 已导入.
    private static func currentVerdict() -> HomeTokenStatus {
        if !Hotd0g.isUnsandboxed, Hotd0g.activeTokenPaths.isEmpty,
           !Hotd0g.savedTokenStrings.isEmpty {
            Hotd0g.consumeSavedTokens()
        }
        return HomeTokenStatus.verdict(
            unsandboxed: Hotd0g.isUnsandboxed,
            savedCount: Hotd0g.savedTokenStrings.count,
            activeCount: Hotd0g.activeTokenPaths.count,
            libraryCovered: Hotd0g.hasTokenCoverage(
                for: "/private/var/mobile/Library"))
    }

    private var verdictText: String {
        switch verdict {
        case .notNeeded:
            return LilaCopy.localized("签名状态正常，无需令牌，全部功能可直接使用。",
                                      "Signing is healthy: no token needed, every feature works directly.")
        case .notNeededForSigning:
            return LilaCopy.localized("当前签名可直达，无需令牌，全部功能可直接使用。",
                                      "This signing reaches the channel directly: no token needed, every feature works directly.")
        case .usable:
            return LilaCopy.localized("签名状态正常，令牌可用，全部功能可正常使用。",
                                      "Signing is healthy: the token works and every feature is available.")
        case .partial(let coveredCount):
            return LilaCopy.localized("令牌已导入（覆盖 \(coveredCount) 个路径），但缺 /private/var/mobile/Library 路径：需要 Library 的功能暂时用不了，回令牌助手补生成 Library 令牌再导入。",
                                      "Token imported (\(coveredCount) path(s) covered), but /private/var/mobile/Library is not covered: features that need Library stay unavailable until a Library token is minted in the helper and imported.")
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
        defer { expiryChecked = true }
        guard let overview = try? await SigningWorker().overview(),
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
        expiryResolved = true
    }

    /// Real token state: consume saved tokens before judging, so
    /// a stale token says 已失效 instead of 已导入.
    private var tokenStatusText: String {
        if !Hotd0g.isUnsandboxed, Hotd0g.activeTokenPaths.isEmpty,
           !Hotd0g.savedTokenStrings.isEmpty {
            Hotd0g.consumeSavedTokens()
        }
        switch HomeTokenStatus.verdict(
            unsandboxed: Hotd0g.isUnsandboxed,
            savedCount: Hotd0g.savedTokenStrings.count,
            activeCount: Hotd0g.activeTokenPaths.count,
            libraryCovered: Hotd0g.hasTokenCoverage(
                for: "/private/var/mobile/Library")) {
        case .notNeeded:
            return LilaCopy.localized(
                "当前安装无需令牌，系统通道直接可用。",
                "This install needs no token; the system channel works directly.")
        case .notNeededForSigning:
            return LilaCopy.localized(
                "当前签名无需令牌，系统通道直接可用。",
                "The current signing needs no token; the system channel works directly.")
        case .usable:
            return LilaCopy.localized(
                "令牌已导入可用（覆盖 \(Hotd0g.activeTokenPaths.count) 个路径）。复制新令牌回紫序会自动识别导入。",
                "Token imported and usable (\(Hotd0g.activeTokenPaths.count) path(s) covered). Copying a new token back to LilaShift auto-imports it.")
        case .partial(let coveredCount):
            return LilaCopy.localized(
                "令牌已导入（覆盖 \(coveredCount) 个路径），但缺 /private/var/mobile/Library 路径：回令牌助手补生成 Library 令牌，再复制回来导入。",
                "Token imported (\(coveredCount) path(s) covered), but /private/var/mobile/Library is not covered: mint a Library token in the helper and copy it back to import.")
        case .notImported:
            return LilaCopy.localized(
                "尚未导入令牌。随机包名证书需在 令牌助手生成令牌，复制后回紫序自动识别，或点下方导入。",
                "No token imported yet. With a random-bundle certificate, mint a token in the token helper and copy it back (auto-import), or import below.")
        case .stale:
            return LilaCopy.localized(
                "已保存的令牌已被系统拒绝（多为重启后旧令牌失效）。回 令牌助手点 Active 重新生成，再复制新令牌导入。",
                "The saved token is rejected by the system (usually stale after a reboot). Tap Active in the token helper to mint a fresh one, then copy and import it.")
        case .unchecked:
            return LilaCopy.localized("令牌状态未检查。", "Token status not checked.")
        }
    }

    private static func check() -> [(String, String, Bool?)] {
        let bundleID = Bundle.main.bundleIdentifier ?? "—"
        var entitlements: [String: Any]?
        if let executable = Bundle.main.executableURL,
           let data = try? Data(contentsOf: executable) {
            entitlements = GXEntitlementsReader.entitlements(inMachOData: data)
                as? [String: Any]
        }
        let appID = entitlements?["application-identifier"] as? String
        let team = entitlements?["com.apple.developer.team-identifier"] as? String
        let siri = entitlements?["com.apple.developer.siri"] as? Bool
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
                    : zh("缺失：令牌助手无法生成令牌", "Missing: the helper cannot mint a token")),
             siri),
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
        if !interface {
            lastFailure = LilaCopy.localized("未检测到本地连接接口，服务尚未验证。",
                                             "No local interface detected. Service not verified.")
        } else if response == false {
            lastFailure = LilaCopy.localized("接口已出现，但本次未收到服务端口响应。",
                                             "Interface present, but no response from the service port.")
        } else if response == true {
            lastFailure = nil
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
        case selection, read, length, save

        var explanation: String {
            switch self {
            case .selection:
                return LilaCopy.localized("未能选取配对文件。请重试。", "Could not select the pairing file. Retry.")
            case .read:
                return LilaCopy.localized("读取未完成。请确认文件已下载并重新选择。", "Read incomplete. Download the file and select it again.")
            case .length:
                return LilaCopy.localized("文件为空或超过大小限制，未保存。", "Empty or oversized file. Nothing was saved.")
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
    @State private var openFailed = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            LilaGlassCard {
                VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                    Label(LilaCopy.localized("配对文件通道", "Pairing File Channel"),
                          systemImage: "link.badge.plus")
                        .font(LilaTypography.cardTitle)
                    Text(LilaCopy.localized(
                        "配对文件只保存在本机钥匙串。连接检查只确认本地接口与服务端口响应，不验证配对内容或系统操作权限。",
                        "The pairing file stays in the device keychain. The check only observes the local interface and TCP response, not pairing validity or system privileges."))
                        .foregroundStyle(LilaColors.muted)
                    statusRows
                    Button(LilaCopy.localized("导入配对文件", "Import Pairing File")) {
                        importing = true
                    }
                    .disabled(saving || importing)
                    Button(LilaCopy.localized("打开 LocalDevVPN", "Open LocalDevVPN")) {
                        guard let url = URL(string: DVTVPNProbe.enableURLString) else { return }
                        checkOnReturn = true
                        openURL(url) { accepted in openFailed = !accepted }
                    }
                    if openFailed {
                        Text(LilaCopy.localized("系统未确认打开请求。可手动打开后返回检测。",
                                                "Open request unconfirmed. Open manually, then recheck here."))
                            .foregroundStyle(LilaColors.error)
                    }
                    Button(health.checkID == nil
                           ? LilaCopy.localized("重新检测", "Check Again")
                           : LilaCopy.localized("检测中…", "Checking…")) {
                        refresh(probe: true)
                    }
                    .disabled(health.checkID != nil || saving)
                }
                .buttonStyle(.bordered)
                .font(LilaTypography.body)
                .lineLimit(nil)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let importIssue {
                LilaDiagnosticCard(message: importIssue.explanation,
                                   details: "pairing.import=\(importIssue.rawValue)\n\(health.details)",
                                   retry: { importing = true })
                    .disabled(saving || importing)
            }
            if health.reading == .unavailable || health.reading == .empty {
                LilaDiagnosticCard(message: readingText, details: health.details,
                                   retry: { refresh(probe: false) })
                    .disabled(saving || health.checkID != nil)
            }
            if let reason = health.lastFailure {
                LilaDiagnosticCard(message: LilaCopy.localized("上次连接检查未通过：", "Last connection check failed: ") + reason,
                                   details: health.details,
                                   retry: { refresh(probe: true) })
                    .disabled(saving || health.checkID != nil)
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { refresh(probe: checkOnReturn) }
            if phase == .background { cancelCheck() }
        }
        .onDisappear { cancelCheck() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .propertyList]) {
            importPairing($0)
        }
    }

    private var statusRows: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.small) {
            Text(LilaCopy.localized("配对文件：", "Pairing file: ") + savedText)
            Text(LilaCopy.localized("本地读取：", "Local read: ") + readingText)
            Text(LilaCopy.localized("连接接口：", "Connection interface: ") + interfaceText)
            Text(LilaCopy.localized("服务端口：", "Service port: ") + serviceText)
            Text(LilaCopy.localized("上次检查：", "Last check: ")
                 + (health.lastCheck?.formatted(date: .abbreviated, time: .standard) ?? "—"))
                .font(.subheadline)
                .foregroundStyle(LilaColors.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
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

    private var interfaceText: String {
        guard let present = health.interfacePresent else { return LilaCopy.localized("未确认", "Unknown") }
        return present ? LilaCopy.localized("已检测到", "Detected") : LilaCopy.localized("未检测到", "Not detected")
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
        guard !saving, scenePhase == .active else { return }
        cancelCheck()
        checkOnReturn = checkOnReturn || probe
        let id = health.begin()
        refreshTask = Task {
            let (reading, present) = await Task.detached {
                (PairingFileAccess.reading(), DVTVPNProbe.hasLoopbackInterface())
            }.value
            guard !Task.isCancelled, health.checkID == id else { return }
            var response: Bool?
            if probe && present { response = await DVTLoopbackProbe.probe() }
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
