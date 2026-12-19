// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI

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
    static let thermalPath = "/var/db/com.apple.xpc.launchd/disabled.plist"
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

    private static func readPlist(_ path: String) -> [String: Any]? {
        Hotd0g.consumeSavedTokens()
        try? Hotd0g.grant((path as NSString).deletingLastPathComponent)
        guard let data = (try? Hotd0g.readOptional(path)) ?? nil,
              let plist = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any]
        else { return nil }
        return plist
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

    static var thermalDisabled: Bool? {
        guard let plist = readPlist(thermalPath) else { return nil }
        return (plist[thermalKey] as? Bool) == true
    }

    static func setThermalDisabled(_ disabled: Bool) throws {
        try apply(
            path: thermalPath, backupName: "thermal.plist",
            changes: [thermalKey: disabled ? true : nil],
            unwritableHint: "disabled.plist 属于 root，本机 App 可能写不进。温控未被修改，不要相信任何“已成功”提示；可改用电脑端 Nugget 写入。")
    }

    static var otaDisabled: Bool? {
        let plists = otaPaths.compactMap(readPlist)
        guard let plist = plists.first else { return nil }
        return otaKeys.allSatisfy { key, value in
            switch (value, plist[key]) {
            case let (expected as String, actual as String): return expected == actual
            case let (expected as Bool, actual as Bool): return expected == actual
            default: return false
            }
        }
    }

    static func setOTADisabled(_ disabled: Bool) throws {
        var changes: [String: Any?] = [:]
        for (key, value) in otaKeys {
            changes[key] = disabled ? Optional(value) : nil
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
    }
}

struct SystemTweaksView: View {
    @State private var thermal: Bool?
    @State private var ota: Bool?
    @State private var message: String?
    @State private var busy = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                card(
                    title: LilaCopy.localized("移除温控（高风险）", "Disable Thermal Throttling (High Risk)"),
                    symbol: "thermometer.sun.fill",
                    state: thermal,
                    body: LilaCopy.localized(
                        "只在原 disabled.plist 字典合并 com.apple.thermalmonitord=true，保留全部原厂键，绝不清空文件；重启后生效，重启后请回来复查开关状态，关闭只删该键还原。警告：可能写不进（文件属 root，失败明确报错、绝不假装成功）；长期不降频加速电池与主板老化、可能出现电池未知部件提示、过热关机，A15 及以后机型不保证完全解除限频。",
                        "Disables the thermalmonitord daemon; takes effect after reboot. Turning off removes the key. Warning: sustained no-throttle use accelerates battery and board aging. The file is root-owned and may not be writable from this app; failures are reported, never faked."),
                    toggle: { setThermal($0) })
                card(
                    title: LilaCopy.localized("禁止系统升级", "Block System Updates"),
                    symbol: "arrow.down.circle.dotted",
                    state: ota,
                    body: LilaCopy.localized(
                        "把 MobileAsset 更新源指向 tvOS 种子通道（共 7 个键），软件更新将不再列出新版本；关闭开关全部删除还原。验证：设置 → 通用 → 软件更新，不再出现新版本即生效。写入前备份原键、回读校验、失败回滚。",
                        "Points MobileAsset update sources at the tvOS seed channel (7 keys) so Software Update lists nothing; turning off removes all keys. Verify in Settings → General → Software Update. Original keys are backed up, read back, and rolled back on failure."),
                    toggle: { setOTA($0) })
                if let message {
                    Text(message)
                        .font(LilaTypography.body)
                        .foregroundStyle(LilaColors.error)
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
                      body: String, toggle: @escaping (Bool) -> Void) -> some View {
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
                        .disabled(busy || state == nil)
                }
                Text(state == nil
                     ? LilaCopy.localized("当前状态未读取到（文件不可读或不存在），开关已禁用，避免盲写。",
                                          "Current state could not be read; the switch is disabled to avoid blind writes.")
                     : body)
                    .font(LilaTypography.body)
                    .foregroundStyle(LilaColors.muted)
            }
        }
    }

    private func refresh() {
        thermal = SystemTweaksStore.thermalDisabled
        ota = SystemTweaksStore.otaDisabled
    }

    private func setThermal(_ value: Bool) {
        run { try SystemTweaksStore.setThermalDisabled(value) }
    }

    private func setOTA(_ value: Bool) {
        run { try SystemTweaksStore.setOTADisabled(value) }
    }

    private func run(_ operation: @escaping () throws -> Void) {
        busy = true
        message = nil
        Task.detached(priority: .userInitiated) {
            do {
                try operation()
                await MainActor.run { busy = false; refresh() }
            } catch {
                await MainActor.run {
                    busy = false
                    message = error.localizedDescription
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
