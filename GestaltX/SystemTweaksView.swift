// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// 温控与升级 (2026-12-20): two high-risk system switches aligned
/// with Nugget (leminlimez, GPL-3.0; key facts cross-checked,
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
            if !Hotd0g.fileExists(path) { return .missing }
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
        let original = readPlist(path)
        if original == nil, Hotd0g.fileExists(path) {
            throw TweakError.zh(
                "目标文件格式未知，已停止写入以免破坏系统配置。",
                "Target file format is unknown; nothing was written.")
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

    /// (value, note): value nil means unreadable, note explains
    /// why; missing stock file reads as not-disabled with a note
    /// and creating it from scratch is refused (stock keys must
    /// be preserved, never write a one-key replacement).
    private static func thermalRead() -> (path: String, result: PlistRead) {
        for path in thermalPaths {
            let result = readPlistResult(path)
            if case .loaded = result { return (path, result) }
        }
        return (thermalPath, readPlistResult(thermalPath))
    }

    static var thermalState: (Bool?, String?) {
        switch thermalRead().result {
        case .loaded(let plist):
            return ((plist[thermalKey] as? Bool) == true, nil)
        case .missing:
            return (false, LilaCopy.localized(
                "未找到 disabled.plist：多半是访问通道未授权（令牌失效或签名包名不一致），不是文件不存在。请先在签名体检确认容器权限、重新导入令牌，或连接 LocalDevVPN 后再试；找不到原厂文件不会盲写。",
                "disabled.plist not found; enabling re-checks first and never blind-writes."))
        case .unreadable(let reason):
            return (nil, LilaCopy.localized(
                "状态读取失败（\(reason)）。可点开关尝试写入，写入前会再次读取校验，失败会说明原因。",
                "State read failed (\(reason)). Toggling retries with verification."))
        }
    }

    static func setThermalDisabled(_ disabled: Bool) throws {
        let (path, result) = thermalRead()
        if case .missing = result {
            throw TweakError.zh(
                "未找到原厂 disabled.plist，已停止：不能只写一个键的新文件覆盖系统配置。多半是访问通道未授权，请确认签名包名与证书一致、重新导入令牌，或连接 LocalDevVPN 后重试。",
                "Stock disabled.plist not found; refusing to create a one-key replacement. Check token/signing or connect LocalDevVPN.")
        }
        try apply(
            path: path, backupName: "thermal.plist",
            changes: [thermalKey: disabled ? true : nil],
            unwritableHint: "disabled.plist 属于 root，本机 App 可能写不进。温控未被修改，不要相信任何“已成功”提示；可改用电脑端 Nugget 写入。")
    }

    static var otaState: (Bool?, String?) {
        var unreadable: [String] = []
        var sawLoadedOrMissing = false
        for path in otaPaths {
            switch readPlistResult(path) {
            case .loaded(let plist):
                sawLoadedOrMissing = true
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
            case .missing:
                sawLoadedOrMissing = true
            case .unreadable(let reason):
                unreadable.append(reason)
            }
        }
        if !sawLoadedOrMissing {
            return (nil, LilaCopy.localized(
                "两处 MobileAsset 文件都读取失败。可点开关尝试写入，至少一处可写即生效并回读校验。",
                "Both MobileAsset files unreadable. Toggling tries both paths; one writable path is enough."))
        }
        return (false, LilaCopy.localized(
            "未检测到禁止升级配置，开启时将写入并回读校验。",
            "No update-block config found; enabling writes and verifies."))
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
}

struct SystemTweaksView: View {
    @State private var thermal: Bool?
    @State private var thermalNote: String?
    @State private var ota: Bool?
    @State private var otaNote: String?
    @State private var message: String?
    @State private var messageIsError = true
    @State private var busy = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                card(
                    title: LilaCopy.localized("移除温控（高风险）", "Disable Thermal Throttling (High Risk)"),
                    symbol: "thermometer.sun.fill",
                    state: thermal, note: thermalNote,
                    body: LilaCopy.localized(
                        "只在原 disabled.plist 字典合并 com.apple.thermalmonitord=true，保留全部原厂键，绝不清空文件；重启后生效，重启后请回来复查开关状态，关闭只删该键还原。警告：可能写不进（文件属 root，失败明确报错、绝不假装成功）；长期不降频加速电池与主板老化、可能出现电池未知部件提示、过热关机，A15 及以后机型不保证完全解除限频。",
                        "Disables the thermalmonitord daemon; takes effect after reboot. Turning off removes the key. Warning: sustained no-throttle use accelerates battery and board aging. The file is root-owned and may not be writable from this app; failures are reported, never faked."),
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
                    Text(message)
                        .font(LilaTypography.body)
                        .foregroundStyle(messageIsError ? LilaColors.error : LilaColors.success)
                        .fixedSize(horizontal: false, vertical: true)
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
                Text(note.map { $0 + "\n" + body } ?? body)
                    .font(LilaTypography.body)
                    .foregroundStyle(LilaColors.muted)
            }
        }
    }

    private func refresh() {
        Task.detached(priority: .userInitiated) {
            let thermal = SystemTweaksStore.thermalState
            let ota = SystemTweaksStore.otaState
            await MainActor.run {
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
/// source and no closed module is copied): does the signing
/// identity match this Bundle ID, is it wildcard, and are the
/// Siri / mobile-container entitlements present, with plain
/// failure reasons instead of a bare pass/fail.
struct SigningHealthView: View {
    @State private var rows: [(String, String, Bool?)] = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                LilaGlassCard {
                    VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                        ForEach(rows, id: \.0) { row in
                            HStack(alignment: .top, spacing: LilaSpacing.medium) {
                                Image(systemName: row.2 == nil ? "questionmark.circle"
                                      : (row.2! ? "checkmark.circle.fill" : "xmark.circle.fill"))
                                    .foregroundStyle(row.2 == nil ? LilaColors.muted
                                                     : (row.2! ? LilaColors.success : LilaColors.error))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.0).font(LilaTypography.body.bold())
                                    Text(row.1)
                                        .font(.subheadline)
                                        .foregroundStyle(LilaColors.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
                Text(LilaCopy.localized(
                    "失败原因对照：Bundle ID 不一致多为随机包名证书未改包名；缺 Siri 权限时 blobswap 令牌助手无法生成；缺容器权限时跨容器写入会被拒。容器自检文案统一区分未安装、找不到容器、取权失败、写入被拒、回读不一致。",
                    "Reading failures: a Bundle ID mismatch usually means a random-bundle certificate was not renamed; missing Siri entitlement blocks the blobswap helper; missing container entitlement rejects cross-container writes."))
                    .font(.subheadline)
                    .foregroundStyle(LilaColors.muted)
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .background(LilaAuroraBackground())
        .navigationTitle(LilaCopy.localized("签名体检", "Signing Health Check"))
        .navigationBarTitleDisplayMode(.inline)
        .task { rows = Self.check() }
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
        let signedBundle = appID.flatMap { value -> String? in
            guard let dot = value.firstIndex(of: ".") else { return nil }
            return String(value[value.index(after: dot)...])
        }
        let wildcard = signedBundle?.contains("*") ?? false
        let matches = signedBundle.map { $0 == bundleID || wildcard }
        let siri = entitlements?["com.apple.developer.siri"] as? Bool
        let mcm = entitlements?.keys.contains {
            $0.contains("mobile-container") || $0.contains("MobileContainer")
        }
        func zh(_ chinese: String, _ english: String) -> String {
            LilaCopy.localized(chinese, english)
        }
        return [
            (zh("当前 Bundle ID", "Current Bundle ID"), bundleID, true),
            (zh("签名身份", "Signing identity"),
             appID ?? zh("未读取到签名 application-identifier（未签名或解析失败）",
                         "No application-identifier read (unsigned or parse failure)"),
             appID == nil ? nil : true),
            (zh("Bundle ID 是否一致", "Bundle ID match"),
             matches == nil ? zh("无法判断", "Unknown")
                 : (matches! ? zh("一致", "Matches")
                    : zh("不一致：签名属于 \(signedBundle ?? "—")，请按证书绑定包名重新签名",
                         "Mismatch: signed for \(signedBundle ?? "—"); re-sign with the certificate's bundle ID")),
             matches),
            (zh("是否通配证书", "Wildcard certificate"),
             entitlements == nil ? zh("无法判断", "Unknown")
                 : (wildcard ? zh("通配，可直接使用 Facet", "Wildcard; Facet works directly")
                    : zh("非通配，随机包名需 blobswap 令牌", "Not wildcard; random bundle IDs need a blobswap token")),
             entitlements == nil ? nil : wildcard),
            (zh("Siri 权限", "Siri entitlement"),
             siri == nil ? zh("未读取到", "Not read")
                 : (siri! ? zh("已包含 com.apple.developer.siri", "com.apple.developer.siri present")
                    : zh("缺失：令牌助手无法生成 blobswap 令牌", "Missing: the helper cannot mint a blobswap token")),
             siri),
            (zh("容器权限 (MCM)", "Container entitlement (MCM)"),
             mcm == nil ? zh("未读取到", "Not read")
                 : (mcm! ? zh("已包含容器相关权限", "Container entitlement present")
                    : zh("未发现容器权限，跨容器写入可能被拒", "No container entitlement found; cross-container writes may be rejected")),
             mcm),
            (zh("团队标识", "Team identifier"), team ?? zh("未读取到", "Not read"),
             team == nil ? nil : true),
            (zh("通道签名摘要", "Channel signing summary"),
             Hotd0g.signingSummary(), !Hotd0g.bundleMismatch()),
        ]
    }
}

/// 配对文件通道：导入配对文件（存入钥匙串，与虚拟定位
/// 同一存储）、LocalDevVPN 本地开发通道连接检测。深层
/// 写入的可靠路径需要配对通道 + 备份还原，通道未通时
/// 明确给出简体原因，绝不假装已连接。
struct PairingChannelCard: View {
    @State private var hasPairing: Bool?
    @State private var status: String?
    @State private var statusIsError = false
    @State private var probing = false
    @State private var importing = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                Label(LilaCopy.localized("配对文件通道", "Pairing File Channel"),
                      systemImage: "link.badge.plus")
                    .font(LilaTypography.cardTitle)
                Text(LilaCopy.localized(
                    "温控、禁止升级等深层写入的可靠路径是配对文件 + LocalDevVPN 本地开发通道。导入配对文件后点「测试连接」：先打开 LocalDevVPN 并连接，再回紫序测试。iOS 27 自配对：在虚拟定位页按引导生成配对（设置里确认配对码），或用电脑 idevicepair 生成配对文件后导入。通道只证明本地开发服务可达，深层写入仍需备份还原流程，未打通前不会假装成功。",
                    "Deep writes need the pairing file plus LocalDevVPN channel. Import a pairing file, connect LocalDevVPN, then test. On iOS 27 use the self-pairing guide on the Virtual Location page or import a file generated by idevicepair."))
                    .font(LilaTypography.body)
                    .foregroundStyle(LilaColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(pairingStateText)
                    .font(LilaTypography.body)
                HStack(spacing: LilaSpacing.medium) {
                    Button(LilaCopy.localized("导入配对文件", "Import Pairing File")) {
                        importing = true
                    }
                    Button(LilaCopy.localized("打开 LocalDevVPN", "Open LocalDevVPN")) {
                        if let url = URL(string: "localdevvpn://enable?scheme=gestaltx") {
                            openURL(url)
                        }
                    }
                }
                Button(probing
                       ? LilaCopy.localized("测试中…", "Testing…")
                       : LilaCopy.localized("测试连接", "Test Connection")) {
                    testConnection()
                }
                .disabled(probing)
                if let status {
                    Text(status)
                        .font(LilaTypography.body)
                        .foregroundStyle(statusIsError ? LilaColors.error : LilaColors.success)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { refreshPairingState() }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [.data, .propertyList]) { result in
            importPairing(result)
        }
    }

    private var pairingStateText: String {
        switch hasPairing {
        case .some(true):
            return LilaCopy.localized("配对文件：已导入（钥匙串保存）",
                                      "Pairing file: imported")
        case .some(false):
            return LilaCopy.localized("配对文件：未导入",
                                      "Pairing file: not imported")
        case .none:
            return LilaCopy.localized("配对文件：读取中…",
                                      "Pairing file: checking…")
        }
    }

    private func refreshPairingState() {
        hasPairing = (try? DVTPairingStore().hasPairingFile()) ?? false
    }

    private func importPairing(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            status = LilaCopy.localized("导入失败：", "Import failed: ")
                + error.localizedDescription
            statusIsError = true
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                guard !data.isEmpty, data.count < 1_000_000 else {
                    status = LilaCopy.localized(
                        "导入失败：文件为空或过大，不是有效的配对文件。",
                        "Import failed: empty or oversized file.")
                    statusIsError = true
                    return
                }
                let bytes = DVTSecureBytes(data)
                try DVTPairingStore().savePairingFile(bytes)
                bytes.wipe()
                refreshPairingState()
                status = LilaCopy.localized(
                    "配对文件已导入并存入钥匙串。打开 LocalDevVPN 连接后点「测试连接」验证通道。",
                    "Pairing file imported. Connect LocalDevVPN, then test.")
                statusIsError = false
            } catch {
                status = LilaCopy.localized("导入失败：", "Import failed: ")
                    + error.localizedDescription
                statusIsError = true
            }
        }
    }

    private func testConnection() {
        probing = true
        status = nil
        Task {
            let reachable = await DVTLoopbackProbe.probe()
            probing = false
            if reachable {
                status = LilaCopy.localized(
                    "通道可达：LocalDevVPN 本地开发服务已响应（10.7.0.1 配对端口）。",
                    "Channel reachable: LocalDevVPN service answered.")
                statusIsError = false
            } else {
                status = LilaCopy.localized(
                    "通道未通：LocalDevVPN 未连接或未安装。请先打开 LocalDevVPN 并点连接，确认状态为已连接后回紫序再测；仍不通请重新导入配对文件或按虚拟定位页引导重新配对。",
                    "Channel unreachable: connect LocalDevVPN first, then test again.")
                statusIsError = true
            }
        }
    }
}
