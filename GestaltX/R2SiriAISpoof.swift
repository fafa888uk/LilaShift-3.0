// SPDX-License-Identifier: GPL-3.0-only
//
//  R2SiriAISpoof.swift
//  Checklist 232 (incremental): supported-device table, two
//  device-identity spoof targets, and the two-stage identity
//  restore for the Siri AI route.
//
//  Data facts (supported product types with their US regulatory
//  models, the two spoof identities, the key set, the restore
//  semantics) follow the checklist's research notes; the code is
//  written for this app's GestaltManager staging path. This is an
//  increment on top of the existing AI presets — it does not
//  replace them, and it does not touch the camera visual
//  intelligence question, which is a system eligibility decision
//  outside anything this page can write.

import SwiftUI

// MARK: - Supported-device table

struct R2SupportedDevice: Equatable, Sendable {
    let productType: String
    let marketingName: String
    let usRegulatoryModel: String
}

enum R2DeviceSupportTable {
    /// Product type -> (marketing name, US regulatory model).
    /// iPhone entries first, then iPad entries.
    static let entries: [R2SupportedDevice] = [
        // iPhone
        .init(productType: "iPhone16,1", marketingName: "iPhone 15 Pro", usRegulatoryModel: "A2848"),
        .init(productType: "iPhone16,2", marketingName: "iPhone 15 Pro Max", usRegulatoryModel: "A2849"),
        .init(productType: "iPhone17,1", marketingName: "iPhone 16 Pro", usRegulatoryModel: "A3083"),
        .init(productType: "iPhone17,2", marketingName: "iPhone 16 Pro Max", usRegulatoryModel: "A3084"),
        .init(productType: "iPhone17,3", marketingName: "iPhone 16", usRegulatoryModel: "A3081"),
        .init(productType: "iPhone17,4", marketingName: "iPhone 16 Plus", usRegulatoryModel: "A3082"),
        .init(productType: "iPhone17,5", marketingName: "iPhone 16e", usRegulatoryModel: "A3212"),
        .init(productType: "iPhone18,1", marketingName: "iPhone 17 Pro", usRegulatoryModel: "A3256"),
        .init(productType: "iPhone18,2", marketingName: "iPhone 17 Pro Max", usRegulatoryModel: "A3257"),
        .init(productType: "iPhone18,3", marketingName: "iPhone 17", usRegulatoryModel: "A3258"),
        .init(productType: "iPhone18,4", marketingName: "iPhone Air", usRegulatoryModel: "A3260"),
        .init(productType: "iPhone18,5", marketingName: "iPhone 17e", usRegulatoryModel: "A3575"),
        .init(productType: "iPhone19,2", marketingName: "iPhone 18 Pro", usRegulatoryModel: "A3472"),
        .init(productType: "iPhone19,3", marketingName: "iPhone 18 Pro Max", usRegulatoryModel: "A3473"),
        .init(productType: "iPhone19,7", marketingName: "iPhone 18 Pro Max", usRegulatoryModel: "A3473"),
        .init(productType: "iPhone19,4", marketingName: "iPhone Duo", usRegulatoryModel: "A3447"),
        // iPad
        .init(productType: "iPad13,4", marketingName: "iPad Pro 11-inch (M1)", usRegulatoryModel: "A2377"),
        .init(productType: "iPad13,5", marketingName: "iPad Pro 11-inch (M1)", usRegulatoryModel: "A2459"),
        .init(productType: "iPad13,6", marketingName: "iPad Pro 11-inch (M1)", usRegulatoryModel: "A2301"),
        .init(productType: "iPad13,7", marketingName: "iPad Pro 11-inch (M1)", usRegulatoryModel: "A2301"),
        .init(productType: "iPad13,8", marketingName: "iPad Pro 12.9-inch (M1)", usRegulatoryModel: "A2378"),
        .init(productType: "iPad13,9", marketingName: "iPad Pro 12.9-inch (M1)", usRegulatoryModel: "A2461"),
        .init(productType: "iPad13,10", marketingName: "iPad Pro 12.9-inch (M1)", usRegulatoryModel: "A2379"),
        .init(productType: "iPad13,11", marketingName: "iPad Pro 12.9-inch (M1)", usRegulatoryModel: "A2379"),
        .init(productType: "iPad13,16", marketingName: "iPad Air (M1)", usRegulatoryModel: "A2588"),
        .init(productType: "iPad13,17", marketingName: "iPad Air (M1)", usRegulatoryModel: "A2589"),
        .init(productType: "iPad14,3", marketingName: "iPad Pro 11-inch (M2)", usRegulatoryModel: "A2759"),
        .init(productType: "iPad14,4", marketingName: "iPad Pro 11-inch (M2)", usRegulatoryModel: "A2435"),
        .init(productType: "iPad14,5", marketingName: "iPad Pro 12.9-inch (M2)", usRegulatoryModel: "A2436"),
        .init(productType: "iPad14,6", marketingName: "iPad Pro 12.9-inch (M2)", usRegulatoryModel: "A2764"),
        .init(productType: "iPad14,8", marketingName: "iPad Air 11-inch (M2)", usRegulatoryModel: "A2902"),
        .init(productType: "iPad14,9", marketingName: "iPad Air 11-inch (M2)", usRegulatoryModel: "A2903"),
        .init(productType: "iPad14,10", marketingName: "iPad Air 13-inch (M2)", usRegulatoryModel: "A2898"),
        .init(productType: "iPad14,11", marketingName: "iPad Air 13-inch (M2)", usRegulatoryModel: "A2899"),
        .init(productType: "iPad15,3", marketingName: "iPad Air 11-inch (M3)", usRegulatoryModel: "A3266"),
        .init(productType: "iPad15,4", marketingName: "iPad Air 11-inch (M3)", usRegulatoryModel: "A3267"),
        .init(productType: "iPad15,5", marketingName: "iPad Air 13-inch (M3)", usRegulatoryModel: "A3268"),
        .init(productType: "iPad15,6", marketingName: "iPad Air 13-inch (M3)", usRegulatoryModel: "A3269"),
        .init(productType: "iPad16,1", marketingName: "iPad mini (A17 Pro)", usRegulatoryModel: "A2993"),
        .init(productType: "iPad16,2", marketingName: "iPad mini (A17 Pro)", usRegulatoryModel: "A2995"),
        .init(productType: "iPad16,3", marketingName: "iPad Pro 11-inch (M4)", usRegulatoryModel: "A2836"),
        .init(productType: "iPad16,4", marketingName: "iPad Pro 11-inch (M4)", usRegulatoryModel: "A2837"),
        .init(productType: "iPad16,5", marketingName: "iPad Pro 13-inch (M4)", usRegulatoryModel: "A2925"),
        .init(productType: "iPad16,6", marketingName: "iPad Pro 13-inch (M4)", usRegulatoryModel: "A2926"),
        .init(productType: "iPad16,8", marketingName: "iPad Air 11-inch (M4)", usRegulatoryModel: "A3459"),
        .init(productType: "iPad16,9", marketingName: "iPad Air 11-inch (M4)", usRegulatoryModel: "A3460"),
        .init(productType: "iPad16,10", marketingName: "iPad Air 13-inch (M4)", usRegulatoryModel: "A3461"),
        .init(productType: "iPad16,11", marketingName: "iPad Air 13-inch (M4)", usRegulatoryModel: "A3462"),
        .init(productType: "iPad17,1", marketingName: "iPad Pro 11-inch (M5)", usRegulatoryModel: "A3357"),
        .init(productType: "iPad17,2", marketingName: "iPad Pro 11-inch (M5)", usRegulatoryModel: "A3358"),
        .init(productType: "iPad17,3", marketingName: "iPad Pro 13-inch (M5)", usRegulatoryModel: "A3360"),
        .init(productType: "iPad17,4", marketingName: "iPad Pro 13-inch (M5)", usRegulatoryModel: "A3361"),
    ]

    static func entry(forProductType productType: String) -> R2SupportedDevice? {
        if let hit = entries.first(where: { $0.productType == productType }) { return hit }
        // A board/configuration suffix ("iPad16,3-A") resolves by
        // the family identifier before the first "-".
        guard let separator = productType.firstIndex(of: "-") else { return nil }
        let base = String(productType[..<separator])
        return entries.first(where: { $0.productType == base })
    }
}

// MARK: - Spoof targets & keys

enum R2SpoofTarget: String, CaseIterable, Identifiable {
    case ipadMiniA17Pro
    case iphone15Pro

    var id: String { rawValue }
    var productType: String { self == .ipadMiniA17Pro ? "iPad16,1" : "iPhone16,1" }
    var hardwareModel: String { self == .ipadMiniA17Pro ? "J410AP" : "D83AP" }
    var cpuModel: String { "t8130" }
    var label: String {
        self == .ipadMiniA17Pro
            ? LilaCopy.localized("iPad 身份（iPad16,1）", "iPad identity (iPad16,1)")
            : LilaCopy.localized("iPhone 身份（iPhone16,1）", "iPhone identity (iPhone16,1)")
    }
    static func target(forProductType productType: String) -> R2SpoofTarget? {
        allCases.first { $0.productType == productType }
    }
}

/// How much of the device identity a stage-one pass rewrites.
/// The customer picks the trade-off; every mode keeps the same
/// group flag and Siri mode, they differ only in identity keys.
enum R2SpoofMode: String, CaseIterable, Identifiable {
    /// Group flag + product type + board + CPU + Siri mode.
    /// The proven route for genuinely unsupported hardware.
    case full
    /// Group flag + product type + Siri mode; board and CPU
    /// stay real. Fewer writes, same class of side effects.
    case identityLight
    /// Group flag + Siri mode only; no identity key is touched,
    /// so Face ID and dictation are unaffected — but hardware
    /// the servers deem unsupported may never get the models.
    case capabilityOnly

    var id: String { rawValue }
    var touchesIdentity: Bool { self != .capabilityOnly }
    var label: String {
        switch self {
        case .full:
            return LilaCopy.localized("完整伪装（机型+主板+CPU）", "Full spoof (model + board + CPU)")
        case .identityLight:
            return LilaCopy.localized("轻伪装（仅机型）", "Light spoof (model only)")
        case .capabilityOnly:
            return LilaCopy.localized("仅能力（不改身份，保面容）", "Capability only (no identity change, keeps Face ID)")
        }
    }
    var note: String {
        switch self {
        case .full:
            return LilaCopy.localized(
                "老机型下载模型的成功率最高；伪装期间面容与听写暂停，模型下完后用第二阶段恢复身份即恢复。",
                "Best chance of downloading the models on old hardware; Face ID and dictation pause while spoofed and return after the stage-two restore.")
        case .identityLight:
            return LilaCopy.localized(
                "只改机型键，主板与 CPU 保持真实。改动更少，但公开记录里只改机型键同样会让面容失效，下载成功率也低于完整伪装。",
                "Changes only the model key; board and CPU stay real. Fewer writes, but published reports show the model key alone also breaks Face ID, and downloads succeed less often than with the full spoof.")
        case .capabilityOnly:
            return LilaCopy.localized(
                "完全不改设备身份，面容与听写不受影响。适合硬件本身够格、只被地区或资格挡住的机器；老机型可能下不动模型。",
                "Leaves the device identity untouched, so Face ID and dictation are unaffected. Suits hardware that is capable but region- or eligibility-locked; old models may never receive the models.")
        }
    }
}

enum R2SiriAISpoof {
    static let groupFlagKey = "A62OafQ85EJAiiqKn4agtg"
    static let productTypeKey = GestaltKeys.productType
    static let hardwareModelKey = GestaltKeys.hardwareModel
    static let cpuModelKey = GestaltKeys.cpu
    static let modelNumberKey = GestaltKeys.modelNumber
    static let siriModeKey = GestaltKeys.siriMode
    static let regionCodeKey = GestaltKeys.regionCode
    /// The region code the China Unlock stages for its US preset
    /// ("LL"), read from the same RegionPreset entry the unlock
    /// uses so this page and the unlock can never drift apart.
    static var unlockRegionCode: String {
        RegionPreset.all.first { $0.id == ChinaUnlock.regionCodeID }?.code ?? "LL"
    }
    /// The identity keys the two-stage restore touches — and the
    /// only keys it touches.
    static let identityKeys = [productTypeKey, hardwareModelKey, cpuModelKey]
    /// The fields the identity backup RECORDS: all four
    /// hardware-identity fields, including the regulatory model
    /// number this page never writes. The four-field record is the
    /// joint check the restores verify against the standard full
    /// backup (the hardware-restore engine restores all four from
    /// that backup); this page's own stage two still restores only
    /// the three keys this page stages.
    static let recordedIdentityKeys = [productTypeKey, hardwareModelKey, cpuModelKey, modelNumberKey]
    /// Read-only product-type detection key (never written here).
    static let detectedProductTypeKey = "0+nc/Udy4WNG8S+Q7a/s1A"
    static let backupPurpose = "SiriAI_RestoreIdentity_AfterModelDownload"

    enum Failure: LocalizedError {
        case wrongDeviceBackup
        case missingOriginalIdentityBackup
        case noDocument
        case localDocument
        case identityUnverifiable
        case backupUnreadable
        case backupAlreadyExists
        case staleBackup
        case inconsistentBackup
        case identityMismatch
        case stagingVerificationFailed

        var errorDescription: String? {
            switch self {
            case .wrongDeviceBackup:
                return LilaCopy.localized(
                    "这份身份备份属于另一台设备，已拒绝恢复。",
                    "This identity backup belongs to a different device; restore refused.")
            case .missingOriginalIdentityBackup:
                return LilaCopy.localized(
                    "设备身份已是伪装状态，但找不到原始身份备份，已拒绝继续。先恢复原始身份再操作。",
                    "The device identity is already spoofed but the original identity backup is missing; refused. Restore the original identity first.")
            case .noDocument:
                return LilaCopy.localized("请先读取设备数据。", "Read the device data first.")
            case .localDocument:
                return LilaCopy.localized(
                    "当前打开的是本地文件，不是实时设备文档。两阶段身份流程只对设备文档生效，已拒绝。",
                    "A local file is open, not the live device document. The two-stage identity flow only applies to the device document; refused.")
            case .identityUnverifiable:
                return LilaCopy.localized(
                    "无法证明记录的是设备原始身份（缺少只读机型检测键，或身份字段与检测结果不一致），已拒绝。",
                    "The identity cannot be proven to be the device's original (the read-only detection key is missing, or the identity fields disagree with it); refused.")
            case .backupUnreadable:
                return LilaCopy.localized(
                    "已有一份原始身份备份，但文件无法读取。它不会被覆盖或删除；请先处理这份备份文件。",
                    "An original identity backup exists but cannot be read. It will not be overwritten or deleted; deal with that file first.")
            case .backupAlreadyExists:
                return LilaCopy.localized(
                    "已有一份原始身份备份，已拒绝覆盖。",
                    "An original identity backup already exists; overwriting refused.")
            case .staleBackup:
                return LilaCopy.localized(
                    "已保存的身份备份与当前身份对不上（记录的是更早的状态），已拒绝继续。",
                    "The saved identity backup does not match the current identity (it records an earlier state); refused.")
            case .inconsistentBackup:
                return LilaCopy.localized(
                    "身份备份记录不完整：有身份键既没有记录值、也没有标记为缺失，已拒绝恢复。",
                    "The identity backup record is incomplete: an identity key has neither a recorded value nor an absent mark; restore refused.")
            case .identityMismatch:
                return LilaCopy.localized(
                    "当前文档的型号代码与身份备份记录对不上，已拒绝恢复。",
                    "The document's model number disagrees with the identity backup; restore refused.")
            case .stagingVerificationFailed:
                return LilaCopy.localized(
                    "暂存后回读核对不一致，已撤销本次暂存。",
                    "Staged values failed read-back verification; the staging was rolled back.")
            }
        }
    }

    /// The device's real product type: the read-only detection
    /// key when present, otherwise the identity key itself.
    /// Display-grade only: the fallback reads a WRITABLE key, so
    /// nothing safety-relevant may anchor on it — see
    /// `verifiedDetectedProductType(in:)`.
    static func detectedProductType(in extra: [String: Any]?) -> String? {
        guard let extra else { return nil }
        if let detected = extra[detectedProductTypeKey] as? String, !detected.isEmpty { return detected }
        return extra[productTypeKey] as? String
    }

    /// The product type proven by the read-only detection key —
    /// the only value allowed to anchor an identity backup or a
    /// restore. Unlike `detectedProductType(in:)` there is no
    /// fallback to the writable identity key: a value the spoof
    /// itself controls can never prove what the real identity is.
    static func verifiedDetectedProductType(in extra: [String: Any]?) -> String? {
        guard let extra,
              let detected = extra[detectedProductTypeKey] as? String,
              !detected.isEmpty else { return nil }
        return detected
    }

    /// Whether a saved identity backup still describes the
    /// identity currently in `extra`: every recorded value must
    /// still be present with the same value, and every key
    /// recorded as absent must still be absent. A backup that
    /// disagrees is stale — it records an earlier state and must
    /// not anchor a new spoof. (While the device is spoofed the
    /// identity fields hold the target's values by design, so
    /// this check is only meaningful on an unspoofed document.)
    static func backup(_ backup: R2IdentityBackup, matchesCurrentIdentityIn extra: [String: Any]) -> Bool {
        for (key, value) in backup.valuesJSON {
            guard let current = extra[key] as? String, current == value else { return false }
        }
        for key in backup.absentKeys where extra[key] != nil { return false }
        return true
    }

    /// Whether a RegionCode value marks a China-region device —
    /// the value GREYMATTER's region input rejects outright
    /// (the unlock's own readiness check treats "LL" as the
    /// eligible counterpart).
    static func isChinaRegionCode(_ value: String?) -> Bool { value == "CH" }

    /// The region-code write stage one performs alongside the
    /// identity keys. GREYMATTER's eligibility answer is computed
    /// from real inputs and a China region code fails it no
    /// matter what the identity keys say — and this page never
    /// used to write the region code at all, so a user who only
    /// walked the spoof flow kept CH and could never become
    /// eligible, with nothing on the page saying why. Identity
    /// modes therefore stage the unlock region code in the same
    /// batch when — and only when — the current value marks a
    /// China device; the original is recorded in the identity
    /// backup (see `R2IdentityBackup.regionCodeOriginal`). Any
    /// other current value (already LL, another region, absent)
    /// leaves the key completely untouched: nothing staged,
    /// nothing recorded. The capability-only mode never stages
    /// it — that route's region story belongs to the China
    /// Unlock. Stage two deliberately does not restore it (see
    /// the backup field's note).
    static func regionStage(currentValue: String?, mode: R2SpoofMode)
        -> (original: String, staged: String)? {
        guard mode.touchesIdentity, isChinaRegionCode(currentValue),
              let currentValue else { return nil }
        return (original: currentValue, staged: unlockRegionCode)
    }

    /// The field-clearing a mode (re)stage must perform first
    /// (audit P2-3): identity keys the chosen mode does NOT
    /// write go back to the backup's recorded originals (or are
    /// removed when originally absent), and the region code
    /// goes back to its recorded original when this stage does
    /// not stage it — with one exception (audit round 2
    /// A-P1-1): a current value that already IS the unlock
    /// region code is never written back. `regionStage`
    /// returns nil for an already-LL document ("nothing
    /// staged"), which used to make this branch read the
    /// situation as "region not staged" and silently stage
    /// the recorded China original back over the LL the F1
    /// fix had staged — undoing the eligibility region input
    /// on every re-stage. Stage two deliberately keeps the
    /// unlock code as well (see the region note in
    /// `stageSpoof`), so clearing must not restore over it
    /// either. Pure and detection-key-free — the diff is
    /// computed against the backup, so it holds even when the
    /// read-only detection key is missing and `isSpoofed`
    /// cannot fire.
    static func stageClearing(backup: R2IdentityBackup, current: [String: Any],
                              writeSet: Set<String>, regionStaged: Bool)
        -> (fields: [(key: String, value: String)], removals: [String]) {
        var fields: [(key: String, value: String)] = []
        var removals: [String] = []
        for key in identityKeys where !writeSet.contains(key) {
            if let original = backup.valuesJSON[key] {
                if (current[key] as? String) != original {
                    fields.append((key: key, value: original))
                }
            } else if backup.absentKeys.contains(key), current[key] != nil {
                removals.append(key)
            }
        }
        if !regionStaged, let regionOriginal = backup.regionCodeOriginal,
           (current[regionCodeKey] as? String) != regionOriginal,
           (current[regionCodeKey] as? String) != unlockRegionCode {
            fields.append((key: regionCodeKey, value: regionOriginal))
        }
        return (fields, removals)
    }

    /// Spoofed = the identity key names a spoof target while the
    /// read-only detection key names a different real device.
    static func isSpoofed(in extra: [String: Any]?) -> Bool {
        guard let extra,
              let identity = extra[productTypeKey] as? String,
              R2SpoofTarget.target(forProductType: identity) != nil,
              let detected = extra[detectedProductTypeKey] as? String else { return false }
        return detected != identity
    }
}

// MARK: - Eligibility self-check (read-only)

/// The verdict one eligibility input gets in the self-check.
enum R2EligibilityVerdict: Equatable, Sendable {
    /// The value as read satisfies the gate.
    case pass
    /// The value as read cannot satisfy the gate.
    case fail
    /// Shown for reference only — no verdict is claimed (the
    /// value cannot be read, or its effect is unproven).
    case note
}

/// One row of the eligibility self-check. All wording is
/// computed by `R2EligibilityCheck.evaluate`, so the evaluation
/// stays a pure, testable function of the current values.
struct R2EligibilityCheckItem: Equatable, Identifiable {
    let id: String
    let verdict: R2EligibilityVerdict
    /// The current value as read, for display ("CH", "en-US",
    /// "true (Boolean)"); "—" when there is nothing to show.
    let valueText: String
    let titleZH: String
    let titleEN: String
    let noteZH: String
    let noteEN: String
    var title: String { LilaCopy.localized(titleZH, titleEN) }
    var note: String { LilaCopy.localized(noteZH, noteEN) }
}

enum R2EligibilityCheck {
    /// The device language the eligibility language input
    /// accepts: it must equal en-US (en-IN and en-SG are
    /// explicitly rejected by the gate).
    static let requiredDeviceLanguage = "en-US"

    /// Pure evaluation of the eligibility inputs, in display
    /// order. The Siri language cannot be read back reliably
    /// from inside the app, so it always comes back as a manual
    /// check item — never as a fabricated reading.
    static func evaluate(regionCode: String?,
                         deviceLanguage: String?,
                         groupFlag: Any?) -> [R2EligibilityCheckItem] {
        var items: [R2EligibilityCheckItem] = []

        // Region code: the gate rejects a China region outright.
        if let regionCode {
            if R2SiriAISpoof.isChinaRegionCode(regionCode) {
                items.append(R2EligibilityCheckItem(
                    id: "regionCode", verdict: .fail, valueText: regionCode,
                    titleZH: "地区码", titleEN: "Region code",
                    noteZH: "地区码是中国区（CH）时，Siri 资格判定必不过。第一阶段暂存伪装时会同批把地区码改成 \(R2SiriAISpoof.unlockRegionCode)；也可以先用一键解锁把地区码改掉。",
                    noteEN: "With a China region code (CH) the Siri eligibility check can never pass. Stage one of the spoof now stages the region code to \(R2SiriAISpoof.unlockRegionCode) in the same batch; the one-tap unlock changes it too."))
            } else {
                items.append(R2EligibilityCheckItem(
                    id: "regionCode", verdict: .pass, valueText: regionCode,
                    titleZH: "地区码", titleEN: "Region code",
                    noteZH: "地区码不是中国区，这一关过。",
                    noteEN: "The region code is not a China region; this gate passes."))
            }
        } else {
            items.append(R2EligibilityCheckItem(
                id: "regionCode", verdict: .note, valueText: "—",
                titleZH: "地区码", titleEN: "Region code",
                noteZH: "没有读到地区码，无法判定。先读取设备数据。",
                noteEN: "No region code could be read, so no verdict is possible. Read the device data first."))
        }

        // Device language: must equal en-US.
        if let deviceLanguage {
            if deviceLanguage == requiredDeviceLanguage {
                items.append(R2EligibilityCheckItem(
                    id: "deviceLanguage", verdict: .pass, valueText: deviceLanguage,
                    titleZH: "设备语言", titleEN: "Device language",
                    noteZH: "设备语言是 English (US)，这一关过。",
                    noteEN: "The device language is English (US); this gate passes."))
            } else {
                items.append(R2EligibilityCheckItem(
                    id: "deviceLanguage", verdict: .fail, valueText: deviceLanguage,
                    titleZH: "设备语言", titleEN: "Device language",
                    noteZH: "资格判定要求设备语言为 English (US)：到系统设置 → 通用 → 语言与地区，把 English (US) 排到第一位。",
                    noteEN: "Eligibility requires the device language to be English (US): in Settings → General → Language & Region, put English (US) first."))
            }
        } else {
            items.append(R2EligibilityCheckItem(
                id: "deviceLanguage", verdict: .note, valueText: "—",
                titleZH: "设备语言", titleEN: "Device language",
                noteZH: "没有读到设备语言，无法判定。",
                noteEN: "No device language could be read, so no verdict is possible."))
        }

        // Group flag: displayed exactly as read — value AND
        // type — but never judged. Published recipes write the
        // integer 1; whether the type matters to any consumer
        // is unproven, so this row is a reference for the
        // comparison, not a verdict.
        if let groupFlag {
            let kind = PlistValueKind.detect(groupFlag)
            items.append(R2EligibilityCheckItem(
                id: "groupFlag", verdict: .note,
                valueText: "\(kind.text(for: groupFlag)) (\(kind.rawValue))",
                titleZH: "AI 组开关", titleEN: "AI group flag",
                noteZH: "公开配方把这个开关写成整数 1（Integer）。这里只如实显示现值与类型供对照：类型对资格有没有影响还没有定论，本页不改它、也不下判定。",
                noteEN: "Published recipes write this flag as the integer 1 (Integer). This row only shows the current value and type as read, for comparison: whether the type affects eligibility is unproven, so this page neither changes it nor judges it."))
        } else {
            items.append(R2EligibilityCheckItem(
                id: "groupFlag", verdict: .note, valueText: "—",
                titleZH: "AI 组开关", titleEN: "AI group flag",
                noteZH: "文档里读不到这个开关（尚未开启，或还没有读取设备数据）。公开配方把它写成整数 1；本页只显示现值与类型供对照，不下判定。",
                noteEN: "This flag could not be read in the document (not enabled yet, or the device data has not been read). Published recipes write it as the integer 1; this row only shows the value and type for comparison and claims no verdict."))
        }

        // Siri language: no reliable in-app read exists, so the
        // row is a manual check with the exact place to verify.
        items.append(R2EligibilityCheckItem(
            id: "siriLanguage", verdict: .note, valueText: "—",
            titleZH: "Siri 语言", titleEN: "Siri language",
            noteZH: "App 读不到 Siri 语言的可靠现值，请自己核对：系统设置 → Apple Intelligence 与 Siri → 语言，必须是 English (US)，否则 Siri 会一直停在「更新中」、说话没反应。",
            noteEN: "The app cannot read the Siri language back reliably — check it yourself: Settings → Apple Intelligence & Siri → Language must be English (US), otherwise Siri stays on Updating and does not answer."))

        return items
    }
}

// MARK: - Identity backup store

struct R2IdentityBackup: Codable, Equatable {
    let purpose: String
    let savedAt: Date
    let detectedProductType: String
    /// Present identity values at backup time (plist-safe values
    /// encoded as JSON-compatible structures).
    let valuesJSON: [String: String]
    let absentKeys: [String]
    /// The RegionCode original recorded when stage one staged
    /// the region code in the same batch (nil when it did not:
    /// the device was not on a China region code, or the backup
    /// predates this record). Stage two deliberately does NOT
    /// restore it — the region code belongs to the kept set,
    /// alongside the group flag and the Siri mode, because
    /// eligibility needs it to keep holding. No restore path
    /// reads this field back today (audit P2-10): the one-click
    /// full-table restore writes back its own first-read
    /// snapshot, which already contains the region code as first
    /// read; when no such snapshot exists, nothing writes this
    /// value back, and the one-click page discloses the kept set
    /// instead of implying otherwise. The field stays on record
    /// as the authoritative note of what the device started
    /// from, for a future consumer or manual recovery.
    let regionCodeOriginal: String?

    /// A copy of this record with the region-code original
    /// attached. Used when a backup written before stage one
    /// staged the region code (or by an older build) anchors a
    /// stage that stages it now; only ever fills the empty slot.
    func recordingRegionCodeOriginal(_ value: String) -> R2IdentityBackup {
        R2IdentityBackup(purpose: purpose, savedAt: savedAt,
                         detectedProductType: detectedProductType,
                         valuesJSON: valuesJSON, absentKeys: absentKeys,
                         regionCodeOriginal: value)
    }
}

/// The three states of the identity backup file. `load()`
/// alone cannot tell "no backup" from "a backup exists but
/// cannot be read" — and the two need opposite handling: a
/// missing backup may be created, an unreadable one must be
/// preserved, never silently replaced.
enum R2IdentityBackupStatus: Equatable {
    case missing
    case loaded(R2IdentityBackup)
    case unreadable
}

enum R2IdentityBackupStore {
    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LilaShift", isDirectory: true)
            .appendingPathComponent("SiriAIIdentityBackup.json")
    }

    static func status() -> R2IdentityBackupStatus { status(at: fileURL) }

    static func status(at url: URL) -> R2IdentityBackupStatus {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(R2IdentityBackup.self, from: data) else {
            return .unreadable
        }
        return .loaded(record)
    }

    static func load() -> R2IdentityBackup? { load(at: fileURL) }

    static func load(at url: URL) -> R2IdentityBackup? {
        guard case .loaded(let record) = status(at: url) else { return nil }
        return record
    }

    static func save(from extra: [String: Any], regionCodeOriginal: String? = nil, to url: URL) throws {
        // The backup anchors every later restore, so it may only
        // be created from a proven original identity, and only
        // where no earlier backup stands: an existing backup —
        // readable or not — is never overwritten. (The old code
        // treated a corrupted backup file as "no backup" and
        // replaced it, destroying the only record of the real
        // identity.)
        switch status(at: url) {
        case .loaded:
            throw R2SiriAISpoof.Failure.backupAlreadyExists
        case .unreadable:
            throw R2SiriAISpoof.Failure.backupUnreadable
        case .missing:
            break
        }
        // Only the read-only detection key proves the identity
        // being recorded is the device's real one. Falling back
        // to the writable identity key could record an already
        // spoofed identity as the "original" — and so could
        // recording identity fields that disagree with the
        // detection key, so both shapes are refused.
        guard let detected = R2SiriAISpoof.verifiedDetectedProductType(in: extra),
              (extra[R2SiriAISpoof.productTypeKey] as? String) == detected else {
            throw R2SiriAISpoof.Failure.identityUnverifiable
        }
        var values: [String: String] = [:]
        var absent: [String] = []
        for key in R2SiriAISpoof.recordedIdentityKeys {
            if let value = extra[key] {
                // Identity values are strings in practice; encode
                // anything else by its description so the record
                // stays JSON-safe and human-auditable.
                values[key] = (value as? String) ?? String(describing: value)
            } else {
                absent.append(key)
            }
        }
        let record = R2IdentityBackup(
            purpose: R2SiriAISpoof.backupPurpose, savedAt: Date(),
            detectedProductType: detected, valuesJSON: values, absentKeys: absent,
            regionCodeOriginal: regionCodeOriginal)
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(record)
        try data.write(to: url, options: [.atomic])
    }

    /// Saves to the app's own backup file and mirrors the
    /// record into the Keychain anchor (the sandbox copy dies
    /// with the app, the mirror survives a reinstall). Returns
    /// whether the mirror verifiably landed: false means the
    /// file is saved but a reinstall would NOT recover it, and
    /// the caller must say so — the page used to report the
    /// backup as saved either way (audit P1-2).
    @discardableResult
    static func save(from extra: [String: Any], regionCodeOriginal: String? = nil) throws -> Bool {
        try save(from: extra, regionCodeOriginal: regionCodeOriginal, to: fileURL)
        guard let record = load() else { return false }
        return DeviceAnchor.mirrorIdentityBackup(record)
    }

    /// Attaches a region-code original to an existing backup
    /// whose record does not carry one yet — a backup written
    /// before stage one staged the region code, or by an older
    /// build, that now anchors a stage which does. The identity
    /// record itself is never altered: this only fills the one
    /// empty slot, an existing regionCodeOriginal is never
    /// replaced, and an unreadable backup is refused and
    /// preserved, exactly like `save`.
    static func attachRegionCodeOriginal(_ value: String, to url: URL) throws {
        switch status(at: url) {
        case .unreadable:
            throw R2SiriAISpoof.Failure.backupUnreadable
        case .missing:
            throw R2SiriAISpoof.Failure.missingOriginalIdentityBackup
        case .loaded(let record):
            guard record.regionCodeOriginal == nil else { return }
            let data = try JSONEncoder().encode(record.recordingRegionCodeOriginal(value))
            try data.write(to: url, options: [.atomic])
        }
    }

    /// Attaches the region-code original to the app's own
    /// backup file and re-mirrors; returns whether the updated
    /// record verifiably landed in the Keychain mirror (see
    /// `save(from:regionCodeOriginal:)`).
    @discardableResult
    static func attachRegionCodeOriginal(_ value: String) throws -> Bool {
        try attachRegionCodeOriginal(value, to: fileURL)
        guard let record = load() else { return false }
        return DeviceAnchor.mirrorIdentityBackup(record)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
        DeviceAnchor.clearIdentityMirror()
    }

    /// After a reinstall the sandbox copy is gone but the
    /// Keychain mirror survives; write it back so every existing
    /// reader (stage gates, stage-two restore) sees the backup
    /// again. Returns true when a mirror was recovered. An
    /// unreadable sandbox file is never overwritten.
    @discardableResult
    static func recoverMirrorIfNeeded() -> Bool {
        guard case .missing = status() else { return false }
        guard let mirror = DeviceAnchor.mirroredIdentityBackup() else { return false }
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(mirror),
              (try? data.write(to: fileURL, options: [.atomic])) != nil else { return false }
        return load() == mirror
    }
}

// MARK: - View

struct R2SiriAISpoofView: View {
    @EnvironmentObject private var gestalt: GestaltManager
    @State private var target: R2SpoofTarget = .iphone15Pro
    @State private var mode: R2SpoofMode = .full
    @State private var modeTouched = false
    @State private var status: String?
    @State private var busy = false
    @State private var confirmsSpoof = false

    private var extra: [String: Any]? { gestalt.preview?.extra }
    private var detected: String? { R2SiriAISpoof.detectedProductType(in: extra) }
    private var provenDetected: String? { R2SiriAISpoof.verifiedDetectedProductType(in: extra) }
    private var support: R2SupportedDevice? { detected.flatMap { R2DeviceSupportTable.entry(forProductType: $0) } }
    /// The mode this device should start from: hardware that is
    /// already on the supported table only needs the capability
    /// keys (Face ID untouched); anything older needs the full
    /// identity spoof to have a real chance at the models. The
    /// light mode is never the recommendation — it stays a manual
    /// choice. Nil until the real model has been read.
    ///
    /// The recommendation anchors ONLY on the read-only-key
    /// product type (`provenDetected`, audit P3-5): the display
    /// fallback reads the WRITABLE identity key, so on an
    /// already-spoofed device it would report the spoof target
    /// as the device's own model and recommend capability-only
    /// with a "this device supports AI natively" claim. When the
    /// read-only key cannot be read, no recommendation is shown
    /// at all rather than one built on a writable value.
    private var recommendedMode: R2SpoofMode? {
        guard let provenDetected else { return nil }
        return R2DeviceSupportTable.entry(forProductType: provenDetected) != nil ? .capabilityOnly : .full
    }
    private var recommendationText: String? {
        guard let recommendedMode, let provenDetected else { return nil }
        switch recommendedMode {
        case .capabilityOnly:
            return LilaCopy.localized(
                "为你推荐：这台 \(provenDetected) 本身就支持 Apple Intelligence，只是被地区或资格挡住，用「仅能力」就行，面容不受影响。已默认停在这一档，你也可以自己改。",
                "Recommended: this \(provenDetected) supports Apple Intelligence natively and is only region- or eligibility-locked, so Capability only is enough and Face ID is unaffected. It is preselected; you can still change it.")
        case .full:
            return LilaCopy.localized(
                "为你推荐：这台 \(provenDetected) 不在原生支持名单内，用「完整伪装」下载模型的成功率最高。已默认停在这一档，你也可以自己改。",
                "Recommended: this \(provenDetected) is not on the native support list, so Full spoof gives the best chance of downloading the models. It is preselected; you can still change it.")
        case .identityLight:
            return nil
        }
    }
    private var modeSelection: Binding<R2SpoofMode> {
        Binding(get: { mode }, set: { mode = $0; modeTouched = true })
    }
    /// Follow the recommendation until the user picks a mode
    /// themselves; after that their choice is never overridden.
    private func applyRecommendation() {
        guard !modeTouched, let recommendedMode else { return }
        mode = recommendedMode
    }
    private var spoofed: Bool { R2SiriAISpoof.isSpoofed(in: extra) }
    private var backupStatus: R2IdentityBackupStatus { R2IdentityBackupStore.status() }
    private var backup: R2IdentityBackup? {
        guard case .loaded(let record) = backupStatus else { return nil }
        return record
    }
    /// The sandbox backup exists but its Keychain mirror does
    /// not (or holds an older record): the mirror write failed
    /// silently at save time in older builds, so this is checked
    /// live instead of assumed. A missing mirror means deleting
    /// the app loses the only recovery copy.
    private var mirrorMissing: Bool {
        guard let backup else { return false }
        return DeviceAnchor.mirroredIdentityBackup() != backup
    }
    /// The read-only eligibility self-check rows, evaluated
    /// from the current document and the device locale.
    private var eligibilityItems: [R2EligibilityCheckItem] {
        R2EligibilityCheck.evaluate(
            regionCode: extra?[R2SiriAISpoof.regionCodeKey] as? String,
            deviceLanguage: Locale.preferredLanguages.first,
            groupFlag: extra?[R2SiriAISpoof.groupFlagKey])
    }
    /// A locally opened file is edited as a file: its contents
    /// are not the device's live state, and the two-stage device
    /// identity flow (including its backup store) must not run
    /// against it.
    private var isLocalDocument: Bool { gestalt.hasDocument && !gestalt.sourceIsDevice }

    /// Why staging must not start, computed up front so a path
    /// that would certainly fail at submit time is blocked in
    /// the UI with its real reason instead.
    private var stageBlocker: String? {
        if isLocalDocument {
            return LilaCopy.localized(
                "当前打开的是本地文件，不是实时设备文档；本页流程只对设备文档生效。",
                "A local file is open, not the live device document; this flow only applies to the device document.")
        }
        // The identity backup only gates modes that touch the
        // identity; the capability-only mode never reads it.
        if mode.touchesIdentity, case .unreadable = backupStatus {
            return R2SiriAISpoof.Failure.backupUnreadable.errorDescription
        }
        if mode.touchesIdentity, !spoofed, gestalt.hasDocument {
            if let backup {
                if !R2SiriAISpoof.backup(backup, matchesCurrentIdentityIn: extra ?? [:]) {
                    return R2SiriAISpoof.Failure.staleBackup.errorDescription
                }
            } else if provenDetected == nil
                        || (extra?[R2SiriAISpoof.productTypeKey] as? String) != provenDetected {
                return R2SiriAISpoof.Failure.identityUnverifiable.errorDescription
            }
        }
        return nil
    }

    /// Why the stage button is inert, for the two cases the
    /// blocker text does not cover: no live document has been
    /// read yet (the button just looks dead — the post-erase
    /// "tap does nothing" report), and the device is already
    /// spoofed (staging again is meaningless by design).
    private var stageHint: String? {
        if !gestalt.hasDocument {
            return LilaCopy.localized(
                "先点页面底部「读取设备数据」，读到实时设备文档后才能暂存伪装。",
                "Read the device data first (the Read Device Data button at the bottom); staging needs the live device document.")
        }
        if spoofed {
            return LilaCopy.localized(
                "设备已是伪装状态。模型下载完成后，用第二阶段恢复原始身份。",
                "The device is already spoofed. After the model download finishes, restore the original identity with stage two.")
        }
        return nil
    }

    /// Why restoring must not start, computed up front on the
    /// same checks `restoreIdentity()` re-runs at submit time.
    private var restoreBlocker: String? {
        if isLocalDocument {
            return LilaCopy.localized(
                "当前打开的是本地文件，不是实时设备文档；本页流程只对设备文档生效。",
                "A local file is open, not the live device document; this flow only applies to the device document.")
        }
        if case .unreadable = backupStatus {
            return R2SiriAISpoof.Failure.backupUnreadable.errorDescription
        }
        guard let backup else { return nil }
        guard let provenDetected else {
            return R2SiriAISpoof.Failure.identityUnverifiable.errorDescription
        }
        if provenDetected != backup.detectedProductType {
            return R2SiriAISpoof.Failure.wrongDeviceBackup.errorDescription
        }
        if let recordedModel = backup.valuesJSON[R2SiriAISpoof.modelNumberKey],
           (extra?[R2SiriAISpoof.modelNumberKey] as? String) != recordedModel {
            return R2SiriAISpoof.Failure.identityMismatch.errorDescription
        }
        return nil
    }

    var body: some View {
        List {
            Section {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(LilaCopy.localized("高风险：设备身份伪装", "High risk: device identity spoofing"))
                        .font(.headline)
                }
                Text(LilaCopy.localized(
                    "伪装期间 Face ID 与听写可能失效，iMessage 与 FaceTime 可能无法激活，恢复原始身份并重启后恢复。不走两阶段流程的改法另有无法启动的风险；本页的两阶段流程先备份原始身份、模型下载完成后再恢复身份，不要长期保持伪装。",
                    "While spoofed, Face ID and dictation may stop working and iMessage and FaceTime may fail to activate; they recover after restoring the original identity and restarting. Changing identity without the two-stage flow additionally risks a device that cannot boot; this page always backs the original identity up first and restores it after the model download — do not stay spoofed long-term."))
                    .font(.footnote).foregroundStyle(.secondary)
            }

            if let status {
                Section { Text(status).font(.footnote).foregroundStyle(.secondary) }
            }

            Section {
                LabeledContent(LilaCopy.localized("文档来源", "Document source")) {
                    if !gestalt.hasDocument {
                        Text("—").font(.callout)
                    } else if isLocalDocument {
                        Text(LilaCopy.localized("本地文件（非设备实时状态）", "Local file (not live device state)"))
                            .font(.callout).foregroundStyle(.orange)
                    } else {
                        Text(LilaCopy.localized("实时设备文档", "Live device document"))
                            .font(.callout)
                    }
                }
                LabeledContent(LilaCopy.localized("检测到的机型", "Detected model")) {
                    if let detected {
                        Text(provenDetected == nil
                             ? detected + LilaCopy.localized("（来自可写字段，未经只读键证明）", " (from a writable field, not proven by the read-only key)")
                             : detected)
                            .font(.callout.monospaced())
                    } else {
                        Text("—").font(.callout.monospaced())
                    }
                }
                LabeledContent(LilaCopy.localized("受支持表", "Support table")) {
                    if let support {
                        Text("\(support.marketingName) · \(support.usRegulatoryModel)")
                            .font(.callout)
                    } else {
                        Text(LilaCopy.localized("不在受支持表内", "Not in the supported table"))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                LabeledContent(LilaCopy.localized("当前状态", "Current state")) {
                    Text((spoofed
                         ? LilaCopy.localized("已伪装", "Spoofed")
                         : LilaCopy.localized("原始身份", "Original identity"))
                         + (gestalt.changeCount > 0
                            ? LilaCopy.localized("（含未应用的暂存改动）", " (includes staged, unapplied changes)")
                            : ""))
                        .font(.callout)
                }
                LabeledContent(LilaCopy.localized("原始身份备份", "Original identity backup")) {
                    switch backupStatus {
                    case .missing:
                        Text(LilaCopy.localized("无", "None")).font(.callout)
                    case .loaded:
                        if mirrorMissing {
                            Text(LilaCopy.localized("已保存（钥匙串镜像缺失）", "Saved (Keychain mirror missing)"))
                                .font(.callout).foregroundStyle(.orange)
                        } else {
                            Text(LilaCopy.localized("已保存", "Saved")).font(.callout)
                        }
                    case .unreadable:
                        Text(LilaCopy.localized("已保存，但无法读取", "Saved, but cannot be read"))
                            .font(.callout).foregroundStyle(.orange)
                    }
                }
                if mirrorMissing, let backup {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(LilaCopy.localized(
                            "这份备份只存在于紫序的文件里，钥匙串镜像不在——删掉紫序重装就再也找不回来。现在补存一份镜像：",
                            "This backup exists only in LilaShift's files; its Keychain mirror is not there, so deleting the app would lose it for good. Save the mirror now:"))
                            .font(.footnote).foregroundStyle(.orange)
                        Button(LilaCopy.localized("补存钥匙串镜像", "Save the Keychain Mirror")) {
                            if DeviceAnchor.mirrorIdentityBackup(backup) {
                                status = LilaCopy.localized("钥匙串镜像已补存并回读确认。", "Keychain mirror saved and verified by read-back.")
                            } else {
                                status = LilaCopy.localized("钥匙串镜像补存失败（钥匙串当前不可用），删掉紫序前请再试。", "Saving the Keychain mirror failed (the Keychain is unavailable right now); retry before deleting LilaShift.")
                            }
                        }
                        .font(.callout)
                    }
                }
            } header: {
                Text(LilaCopy.localized("设备状态", "Device State"))
            }

            Section {
                ForEach(eligibilityItems) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            switch item.verdict {
                            case .pass:
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            case .fail:
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                            case .note:
                                Image(systemName: "info.circle").foregroundStyle(.secondary)
                            }
                            Text(item.title).font(.callout)
                            Spacer()
                            Text(item.valueText).font(.callout.monospaced()).foregroundStyle(.secondary)
                        }
                        Text(item.note).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(LilaCopy.localized("Siri 资格自检（只读）", "Siri Eligibility Self-Check (Read-Only)"))
            } footer: {
                Text(LilaCopy.localized(
                    "资格判定由系统按上面这些真实输入计算，缺一不可。模型下载完成只说明资源到位；资格不过时 Siri 仍会停在「更新中」、说话没反应。",
                    "Eligibility is computed by the system from these real inputs, and every one of them has to hold. A finished model download only means the resources arrived; while eligibility fails, Siri stays on Updating and does not answer."))
            }

            Section {
                if let recommendationText {
                    Label(recommendationText, systemImage: "sparkles")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Picker(LilaCopy.localized("伪装方式", "Spoof mode"), selection: modeSelection) {
                    ForEach(R2SpoofMode.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }
                .onAppear { applyRecommendation() }
                .onChange(of: provenDetected) { _, _ in applyRecommendation() }
                Text(mode.note).font(.footnote).foregroundStyle(.secondary)
                if mode.touchesIdentity {
                    Picker(LilaCopy.localized("伪装目标", "Spoof target"), selection: $target) {
                        ForEach(R2SpoofTarget.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    }
                }
                if mode.touchesIdentity, target == .ipadMiniA17Pro {
                    Text(LilaCopy.localized(
                        "强警告：iPad 身份没有手机号注册路径。在 iPhone 上选它，iMessage 必然无法用手机号激活，信息与电话类功能也会异常。老机型强开请用 iPhone 身份或 AI 页的「老机型 AI 实验开启」。",
                        "Strong warning: an iPad identity has no phone-number registration path. Choosing it on an iPhone makes iMessage impossible to activate with the phone number, and Messages/telephony features will misbehave. For an older iPhone, use the iPhone identity or the AI page's Legacy-Device AI Experiment."))
                        .font(.footnote).foregroundStyle(.red)
                }
                Button(LilaCopy.localized("暂存伪装（第一阶段）", "Stage Spoof (Stage One)")) {
                    confirmsSpoof = true
                }
                .disabled(busy || !gestalt.hasDocument || spoofed || stageBlocker != nil)
                if let stageBlocker {
                    Text(stageBlocker).font(.footnote).foregroundStyle(.secondary)
                }
                if stageBlocker == nil, let stageHint {
                    Text(stageHint).font(.footnote).foregroundStyle(.secondary)
                }
                Button(LilaCopy.localized("恢复原始身份（第二阶段）", "Restore Original Identity (Stage Two)")) {
                    restoreIdentity()
                }
                .disabled(busy || !gestalt.hasDocument || backup == nil || restoreBlocker != nil)
                if backup != nil, let restoreBlocker {
                    Text(restoreBlocker).font(.footnote).foregroundStyle(.secondary)
                }
                if spoofed && backup == nil {
                    // Spoofed with NO identity backup on this page
                    // (sandbox file gone and no Keychain mirror):
                    // stage two has nothing to restore from, and
                    // the page used to leave the user at a dead
                    // disabled button. Point at the one remaining
                    // verified path — the full-table restore from
                    // the first-read original backup, whose
                    // snapshot holds the identity keys as first
                    // read (stability audit #4 supplement).
                    VStack(alignment: .leading, spacing: 4) {
                        Text(LilaCopy.localized(
                            "设备已是伪装状态，但本页的原始身份备份不在（文件丢失、钥匙串也没有镜像），本页恢复不了身份，也不要再暂存新的伪装。还有一条恢复路径：用紫序首次读取时留下的原始备份整表恢复设备参数——身份键就在那份备份里，按它恢复即可回到原始身份。",
                            "The device is spoofed, but this page's original identity backup is gone (no file and no Keychain mirror), so this page cannot restore the identity — and do not stage a new spoof. One recovery path remains: restore the device parameters in full from the first-read original backup. The identity keys are in that backup, and restoring it returns the original identity."))
                            .font(.footnote).foregroundStyle(.orange)
                        NavigationLink {
                            OneClickRestoreView()
                        } label: {
                            Label(LilaCopy.localized("去一键还原（整表恢复设备参数）", "Open One-Click Restore (full device-parameter restore)"),
                                  systemImage: "arrow.uturn.backward.circle")
                        }
                        .font(.callout)
                    }
                }
                if mode == .capabilityOnly {
                    Text(LilaCopy.localized(
                        "「仅能力」模式没有改动身份，无需恢复。",
                        "Capability-only mode never changes the identity, so there is nothing to restore."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text(LilaCopy.localized("两阶段身份", "Two-Stage Identity"))
            }

            Section {
                Text(LilaCopy.localized(
                    "应用伪装并重启后，在系统设置里开启 Apple Intelligence 并等待模型下载。下载建议开 VPN、用数据流量（不要用 Wi-Fi），并保持插电；下载完成前不要恢复身份。长按电源键出现 Siri 光晕但说话没反应，是模型还没下完的正常状态。下载完成后回本页恢复原始身份，面容随之恢复，AI 保留。",
                    "After applying the spoof and restarting, turn on Apple Intelligence in Settings and let the models download. Download over a VPN on cellular data (not Wi-Fi) and stay plugged in; do not restore the identity before the download finishes. The Siri glow appearing while Siri does not answer is normal until the models are ready. Once the download completes, restore the original identity here — Face ID comes back and AI stays."))
                    .font(.footnote).foregroundStyle(.secondary)
                Text(LilaCopy.localized(
                    "如果模型已经下载完成，Siri 却仍显示「更新中」或说话没反应，就不是下载问题了：先看本页上方的「Siri 资格自检」，逐项核对地区码与语言（设备语言和 Siri 语言都要是 English (US)），不要只等下载。",
                    "If the models have finished downloading but Siri still shows Updating or does not answer, it is no longer a download problem: check the Siri Eligibility Self-Check above on this page, item by item — region code and languages (the device language and the Siri language must both be English (US)) — instead of just waiting on the download."))
                    .font(.footnote).foregroundStyle(.secondary)
            } header: {
                Text(LilaCopy.localized("模型下载提示", "Model Download Notes"))
            }

            if gestalt.hasDocument {
                Button(LilaCopy.localized("应用已暂存的改动", "Apply Staged Changes")) {
                    Task { await gestalt.apply() }
                }
                .disabled(busy || gestalt.changeCount == 0)
            } else {
                Button(LilaCopy.localized("读取设备数据", "Read Device Data")) {
                    Task { await gestalt.connectForAuroraIfNeeded(showErrorAlert: true) }
                }
            }
        }
        .navigationTitle(LilaCopy.localized("Siri AI 设备身份", "Siri AI Device Identity"))
        .onAppear {
            // The mirror recovery used to discard its result, so
            // a successful recovery (and a failed one) were both
            // invisible. Report a recovery in the status line;
            // a failure needs no line — the backup row above
            // already shows "None" and the restore path refuses
            // with its reason.
            if R2IdentityBackupStore.recoverMirrorIfNeeded(), status == nil {
                status = LilaCopy.localized(
                    "已从钥匙串镜像恢复原始身份备份（删 App 之前保存的那份），第二阶段恢复可以照常使用。",
                    "Recovered the original identity backup from its Keychain mirror (the copy saved before the app was deleted); stage-two restore works as usual.")
            }
        }
        .confirmationDialog(
            mode == .capabilityOnly
                ? LilaCopy.localized("确认暂存仅能力开启？", "Stage the capability-only enable?")
                : LilaCopy.localized("确认暂存设备身份伪装？", "Stage the device identity spoof?"),
            isPresented: $confirmsSpoof, titleVisibility: .visible
        ) {
            Button(LilaCopy.localized("暂存伪装", "Stage Spoof")) { stageSpoof() }
            Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(mode == .capabilityOnly
                 ? LilaCopy.localized(
                    "仅能力模式只写入 AI 组开关与 Siri 模式，不改设备身份，面容与听写不受影响。硬件不够格的机器可能下不动模型，届时再改用完整伪装。",
                    "Capability-only mode writes just the AI group flag and the Siri mode; the device identity is untouched, so Face ID and dictation are unaffected. Hardware the servers deem unsupported may never receive the models — switch to the full spoof then.")
                 : target == .ipadMiniA17Pro
                 ? LilaCopy.localized(
                    "伪装期间 Face ID 与听写可能失效。iPad 身份没有手机号注册路径，iMessage 必然无法用手机号激活。原始身份会先备份，模型下载完成后用第二阶段恢复。",
                    "Face ID and dictation may stop working while spoofed. An iPad identity has no phone-number registration path, so iMessage cannot activate with the phone number. The original identity is backed up first; restore it with stage two after the model download.")
                 : LilaCopy.localized(
                    "伪装期间 Face ID 与听写可能失效，iMessage 与 FaceTime 可能无法激活。原始身份会先备份，模型下载完成后用第二阶段恢复。",
                    "Face ID and dictation may stop working while spoofed, and iMessage and FaceTime may fail to activate. The original identity is backed up first; restore it with stage two after the model download."))
        }
    }

    private func stageSpoof() {
        busy = true
        defer { busy = false }
        do {
            guard let extra else { throw R2SiriAISpoof.Failure.noDocument }
            // The two-stage flow — and the identity backup store
            // behind it — belongs to the live device document. A
            // locally opened file is edited as a file; running
            // the flow against it would record the FILE's identity
            // into the device flow's backup slot.
            guard gestalt.sourceIsDevice else { throw R2SiriAISpoof.Failure.localDocument }
            // The region-code write that rides along with the
            // identity modes (nil when the key stays untouched):
            // a China region code fails the eligibility region
            // input no matter what the identity keys say.
            let region = R2SiriAISpoof.regionStage(
                currentValue: extra[R2SiriAISpoof.regionCodeKey] as? String, mode: mode)
            // The identity backup exists to make identity writes
            // recoverable; a mode that writes no identity key
            // neither needs nor creates one.
            // Whether the Keychain mirror of the backup verifiably
            // landed; surfaced in the status line when it did not
            // (audit P1-2 — the sandbox file alone does not
            // survive a reinstall, and "saved" must not claim it
            // does).
            var mirrorFailed = false
            if mode.touchesIdentity {
                var existing: R2IdentityBackup?
                switch R2IdentityBackupStore.status() {
                case .unreadable:
                    throw R2SiriAISpoof.Failure.backupUnreadable
                case .loaded(let record):
                    existing = record
                case .missing:
                    existing = nil
                }
                if spoofed && existing == nil {
                    throw R2SiriAISpoof.Failure.missingOriginalIdentityBackup
                }
                if let existing {
                    // A saved backup anchors the spoof only while it
                    // still describes the identity now in the
                    // document. While spoofed, the document holds the
                    // target's values by design, so the comparison
                    // only applies to an unspoofed document.
                    if !spoofed {
                        guard R2SiriAISpoof.backup(existing, matchesCurrentIdentityIn: extra) else {
                            throw R2SiriAISpoof.Failure.staleBackup
                        }
                    }
                    // The backup predates the region write (or was
                    // saved when the region needed none): record
                    // the original this stage is about to replace,
                    // in the one slot reserved for it.
                    if let region, existing.regionCodeOriginal == nil {
                        mirrorFailed = !(try R2IdentityBackupStore.attachRegionCodeOriginal(region.original))
                    }
                } else {
                    mirrorFailed = !(try R2IdentityBackupStore.save(from: extra, regionCodeOriginal: region?.original))
                }
            }
            // Clear the field before staging the chosen mode
            // (audit P2-3): staging used to only ever ADD the
            // selected mode's keys, so staging Full and then
            // switching to Light in the same session left the
            // board/CPU spoof values staged under a status line
            // that claimed a light spoof. Any identity key the
            // chosen mode does not write is first restored to the
            // backup's recorded original (or removed when it was
            // originally absent); the region code likewise goes
            // back to its recorded original when this stage does
            // not stage it — unless it already holds the unlock
            // code, which is never written back (A-P1-1). The
            // diff is computed against the
            // BACKUP, not against `isSpoofed`, so the clearing
            // works even when the read-only detection key is
            // missing and the page's spoofed flag cannot fire —
            // this function does not rely on the page's disabled
            // state for its safety.
            if let anchor = R2IdentityBackupStore.load() {
                let writeSet: Set<String>
                switch mode {
                case .full:
                    writeSet = [R2SiriAISpoof.groupFlagKey, R2SiriAISpoof.productTypeKey,
                                R2SiriAISpoof.hardwareModelKey, R2SiriAISpoof.cpuModelKey,
                                R2SiriAISpoof.siriModeKey]
                case .identityLight:
                    writeSet = [R2SiriAISpoof.groupFlagKey, R2SiriAISpoof.productTypeKey,
                                R2SiriAISpoof.siriModeKey]
                case .capabilityOnly:
                    writeSet = [R2SiriAISpoof.groupFlagKey, R2SiriAISpoof.siriModeKey]
                }
                let clearing = R2SiriAISpoof.stageClearing(
                    backup: anchor, current: extra, writeSet: writeSet, regionStaged: region != nil)
                let clearFields: [(key: String, kind: PlistValueKind, text: String)] =
                    clearing.fields.map { (key: $0.key, kind: .string, text: $0.value) }
                let clearRemovals = clearing.removals
                if !clearFields.isEmpty || !clearRemovals.isEmpty {
                    try stageAtomically(fields: clearFields, removals: clearRemovals) { staged in
                        for field in clearFields {
                            guard (staged[field.key] as? String) == field.text else {
                                throw R2SiriAISpoof.Failure.stagingVerificationFailed
                            }
                        }
                        for key in clearRemovals where staged[key] != nil {
                            throw R2SiriAISpoof.Failure.stagingVerificationFailed
                        }
                    }
                }
            }
            let mirrorNote = mirrorFailed ? " " + LilaCopy.localized(
                "警告：身份备份文件已保存，但钥匙串镜像保存失败——删掉紫序重装将无法找回这份备份，请勿删除紫序。",
                "Warning: the identity backup file is saved, but its Keychain mirror failed to save — deleting LilaShift would lose the only recovery copy. Do not delete the app.") : ""
            // The AI group flag is a Boolean in the main preset and
            // in every readback: stage a real Boolean `true`, never
            // the integer 1 this page used before (type discipline,
            // AI-KEYS-REPORT §2.2 — fixed 2026-12-26).
            let flagField = (key: R2SiriAISpoof.groupFlagKey, kind: PlistValueKind.boolean, text: "true")
            let siriField = (key: R2SiriAISpoof.siriModeKey, kind: PlistValueKind.integer, text: "2")
            // Said once in the status line whenever stage one
            // also staged the region code, so the extra write is
            // never a silent surprise.
            let regionNote = region == nil ? "" : " " + LilaCopy.localized(
                "地区码已一并暂存为 \(R2SiriAISpoof.unlockRegionCode)（原值已记入身份备份）；资格判定要求地区码不是中国区，恢复身份时保留不还原。",
                "The region code was staged to \(R2SiriAISpoof.unlockRegionCode) with it (original recorded in the identity backup); eligibility requires a non-China region code, so restoring the identity keeps it.")
            switch mode {
            case .full:
                var fullFields: [(key: String, kind: PlistValueKind, text: String)] = [
                    flagField,
                    (key: R2SiriAISpoof.productTypeKey, kind: .string, text: target.productType),
                    (key: R2SiriAISpoof.hardwareModelKey, kind: .string, text: target.hardwareModel),
                    (key: R2SiriAISpoof.cpuModelKey, kind: .string, text: target.cpuModel),
                    siriField,
                ]
                if let region {
                    fullFields.append((key: R2SiriAISpoof.regionCodeKey, kind: .string, text: region.staged))
                }
                try stageAtomically(fields: fullFields, removals: []) { staged in
                    // Read-back: the staged preview must actually
                    // carry the target values before the page may
                    // report the spoof as staged.
                    if let region,
                       (staged[R2SiriAISpoof.regionCodeKey] as? String) != region.staged {
                        throw R2SiriAISpoof.Failure.stagingVerificationFailed
                    }
                    guard (staged[R2SiriAISpoof.productTypeKey] as? String) == target.productType,
                          (staged[R2SiriAISpoof.hardwareModelKey] as? String) == target.hardwareModel,
                          (staged[R2SiriAISpoof.cpuModelKey] as? String) == target.cpuModel,
                          (staged[R2SiriAISpoof.groupFlagKey] as? NSNumber)?.boolValue == true,
                          (staged[R2SiriAISpoof.siriModeKey] as? NSNumber)?.int64Value == 2 else {
                        throw R2SiriAISpoof.Failure.stagingVerificationFailed
                    }
                }
                status = LilaCopy.localized(
                    "伪装已暂存（原始身份已备份）。点「应用」写入并重启，等待模型下载完成后再回来恢复身份。",
                    "Spoof staged (original identity backed up). Apply, restart, let the models download, then come back and restore the identity.") + regionNote + mirrorNote
            case .identityLight:
                var lightFields: [(key: String, kind: PlistValueKind, text: String)] = [
                    flagField,
                    (key: R2SiriAISpoof.productTypeKey, kind: .string, text: target.productType),
                    siriField,
                ]
                if let region {
                    lightFields.append((key: R2SiriAISpoof.regionCodeKey, kind: .string, text: region.staged))
                }
                try stageAtomically(fields: lightFields, removals: []) { staged in
                    if let region,
                       (staged[R2SiriAISpoof.regionCodeKey] as? String) != region.staged {
                        throw R2SiriAISpoof.Failure.stagingVerificationFailed
                    }
                    guard (staged[R2SiriAISpoof.productTypeKey] as? String) == target.productType,
                          (staged[R2SiriAISpoof.groupFlagKey] as? NSNumber)?.boolValue == true,
                          (staged[R2SiriAISpoof.siriModeKey] as? NSNumber)?.int64Value == 2 else {
                        throw R2SiriAISpoof.Failure.stagingVerificationFailed
                    }
                }
                status = LilaCopy.localized(
                    "轻伪装已暂存（原始身份已备份）。点「应用」写入并重启，等待模型下载完成后再回来恢复身份。",
                    "Light spoof staged (original identity backed up). Apply, restart, let the models download, then come back and restore the identity.") + regionNote + mirrorNote
            case .capabilityOnly:
                try stageAtomically(fields: [flagField, siriField], removals: []) { staged in
                    guard (staged[R2SiriAISpoof.groupFlagKey] as? NSNumber)?.boolValue == true,
                          (staged[R2SiriAISpoof.siriModeKey] as? NSNumber)?.int64Value == 2 else {
                        throw R2SiriAISpoof.Failure.stagingVerificationFailed
                    }
                }
                status = LilaCopy.localized(
                    "仅能力已暂存（未改动设备身份）。点「应用」写入并重启，然后在系统设置里开启 Apple Intelligence。",
                    "Capability staged (device identity untouched). Apply, restart, then turn on Apple Intelligence in Settings.") + mirrorNote
            }
        } catch {
            status = error.localizedDescription
        }
    }

    private func restoreIdentity() {
        busy = true
        defer { busy = false }
        do {
            guard let extra else { throw R2SiriAISpoof.Failure.noDocument }
            guard gestalt.sourceIsDevice else { throw R2SiriAISpoof.Failure.localDocument }
            let backup: R2IdentityBackup
            switch R2IdentityBackupStore.status() {
            case .missing:
                if spoofed { throw R2SiriAISpoof.Failure.missingOriginalIdentityBackup }
                status = LilaCopy.localized("没有可恢复的身份备份。", "No identity backup to restore.")
                return
            case .unreadable:
                throw R2SiriAISpoof.Failure.backupUnreadable
            case .loaded(let record):
                backup = record
            }
            // Same-device proof uses the read-only detection key
            // only — never the writable identity key's fallback.
            guard let detected = R2SiriAISpoof.verifiedDetectedProductType(in: extra) else {
                throw R2SiriAISpoof.Failure.identityUnverifiable
            }
            guard detected == backup.detectedProductType else {
                throw R2SiriAISpoof.Failure.wrongDeviceBackup
            }
            // The model number is recorded in the backup and
            // never written by this page, so it must still agree.
            // A shared product type alone does not prove this is
            // the device the backup came from — two devices of
            // the same model share one.
            if let recordedModel = backup.valuesJSON[R2SiriAISpoof.modelNumberKey],
               (extra[R2SiriAISpoof.modelNumberKey] as? String) != recordedModel {
                throw R2SiriAISpoof.Failure.identityMismatch
            }
            // The region code is deliberately NOT part of this
            // restore: like the group flag and the Siri mode it
            // belongs to the kept set, because eligibility needs
            // it to keep holding after the identity comes back.
            // Its original is only recorded in the backup
            // (regionCodeOriginal) for the full-document and
            // one-click restore paths.
            // Pre-validate the whole restore before staging any
            // of it: every identity key must be accounted for —
            // a key with neither a recorded value nor an absent
            // mark would otherwise be silently skipped while the
            // page reported the identity as restored.
            var fields: [(key: String, kind: PlistValueKind, text: String)] = []
            var removals: [String] = []
            for key in R2SiriAISpoof.identityKeys {
                if let value = backup.valuesJSON[key] {
                    fields.append((key: key, kind: .string, text: value))
                } else if backup.absentKeys.contains(key) {
                    removals.append(key)
                } else {
                    throw R2SiriAISpoof.Failure.inconsistentBackup
                }
            }
            try stageAtomically(fields: fields, removals: removals) { staged in
                for key in R2SiriAISpoof.identityKeys {
                    if let value = backup.valuesJSON[key] {
                        guard (staged[key] as? String) == value else {
                            throw R2SiriAISpoof.Failure.stagingVerificationFailed
                        }
                    } else if staged[key] != nil {
                        throw R2SiriAISpoof.Failure.stagingVerificationFailed
                    }
                }
            }
            status = LilaCopy.localized(
                "原始身份已暂存（只还原三条身份键）。点「应用」写入并重启后生效。",
                "Original identity staged (only the three identity keys). Apply and restart to take effect.")
        } catch {
            status = error.localizedDescription
        }
    }

    /// Stages a multi-field edit all-or-nothing: on any failure
    /// — including the caller's read-back verification — every
    /// touched key is put back to its pre-operation preview
    /// value (or removed if it was absent), so a failed edit
    /// never leaves a half-staged identity behind.
    private func stageAtomically(fields: [(key: String, kind: PlistValueKind, text: String)],
                                 removals: [String],
                                 verify: ([String: Any]) throws -> Void) throws {
        let before = gestalt.preview?.extra ?? [:]
        var touched: [String] = []
        do {
            for field in fields {
                try stage(key: field.key, kind: field.kind, text: field.text)
                touched.append(field.key)
            }
            for key in removals {
                gestalt.removeField(key)
                touched.append(key)
            }
            try verify(gestalt.preview?.extra ?? [:])
        } catch {
            for key in touched.reversed() {
                if let old = before[key] {
                    let kind = PlistValueKind.detect(old)
                    try? stage(key: key, kind: kind, text: kind.text(for: old))
                } else {
                    gestalt.removeField(key)
                }
            }
            throw error
        }
    }

    private func stage(key: String, kind: PlistValueKind, text: String) throws {
        // No originalValue on purpose: FieldDraft's contract is
        // "text starts as the original value's text, and an
        // unchanged text returns the original object". Building
        // the draft with the current value AND new text made
        // parsedValue() hand back the CURRENT value for every
        // existing key of the same kind — the three identity
        // keys and the Siri mode staged as silent no-ops while
        // the page reported the spoof as staged. These drafts
        // always carry a new value, so they are built without
        // an original value and the new text is parsed.
        let draft = FieldDraft(originalKey: key, key: key, kind: kind, text: text)
        try gestalt.stage(draft)
    }
}
