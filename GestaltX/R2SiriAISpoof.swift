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

enum R2SiriAISpoof {
    static let groupFlagKey = "A62OafQ85EJAiiqKn4agtg"
    static let productTypeKey = GestaltKeys.productType
    static let hardwareModelKey = GestaltKeys.hardwareModel
    static let cpuModelKey = GestaltKeys.cpu
    static let modelNumberKey = GestaltKeys.modelNumber
    static let siriModeKey = GestaltKeys.siriMode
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
            }
        }
    }

    /// The device's real product type: the read-only detection
    /// key when present, otherwise the identity key itself.
    static func detectedProductType(in extra: [String: Any]?) -> String? {
        guard let extra else { return nil }
        if let detected = extra[detectedProductTypeKey] as? String, !detected.isEmpty { return detected }
        return extra[productTypeKey] as? String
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

// MARK: - Identity backup store

struct R2IdentityBackup: Codable {
    let purpose: String
    let savedAt: Date
    let detectedProductType: String
    /// Present identity values at backup time (plist-safe values
    /// encoded as JSON-compatible structures).
    let valuesJSON: [String: String]
    let absentKeys: [String]
}

enum R2IdentityBackupStore {
    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LilaShift", isDirectory: true)
            .appendingPathComponent("SiriAIIdentityBackup.json")
    }

    static func load() -> R2IdentityBackup? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(R2IdentityBackup.self, from: data)
    }

    static func save(from extra: [String: Any]) throws {
        guard let detected = R2SiriAISpoof.detectedProductType(in: extra) else {
            throw R2SiriAISpoof.Failure.noDocument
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
            detectedProductType: detected, valuesJSON: values, absentKeys: absent)
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(record)
        try data.write(to: fileURL, options: [.atomic])
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

// MARK: - View

struct R2SiriAISpoofView: View {
    @EnvironmentObject private var gestalt: GestaltManager
    @State private var target: R2SpoofTarget = .iphone15Pro
    @State private var status: String?
    @State private var busy = false
    @State private var confirmsSpoof = false

    private var extra: [String: Any]? { gestalt.preview?.extra }
    private var detected: String? { R2SiriAISpoof.detectedProductType(in: extra) }
    private var support: R2SupportedDevice? { detected.flatMap { R2DeviceSupportTable.entry(forProductType: $0) } }
    private var spoofed: Bool { R2SiriAISpoof.isSpoofed(in: extra) }
    private var backup: R2IdentityBackup? { R2IdentityBackupStore.load() }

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
                LabeledContent(LilaCopy.localized("检测到的机型", "Detected model")) {
                    Text(detected ?? "—").font(.callout.monospaced())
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
                    Text(spoofed
                         ? LilaCopy.localized("已伪装", "Spoofed")
                         : LilaCopy.localized("原始身份", "Original identity"))
                        .font(.callout)
                }
                LabeledContent(LilaCopy.localized("原始身份备份", "Original identity backup")) {
                    Text(backup == nil
                         ? LilaCopy.localized("无", "None")
                         : LilaCopy.localized("已保存", "Saved"))
                        .font(.callout)
                }
            } header: {
                Text(LilaCopy.localized("设备状态", "Device State"))
            }

            Section {
                Picker(LilaCopy.localized("伪装目标", "Spoof target"), selection: $target) {
                    ForEach(R2SpoofTarget.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }
                if target == .ipadMiniA17Pro {
                    Text(LilaCopy.localized(
                        "强警告：iPad 身份没有手机号注册路径。在 iPhone 上选它，iMessage 必然无法用手机号激活，信息与电话类功能也会异常。老机型强开请用 iPhone 身份或 AI 页的「老机型 AI 实验开启」。",
                        "Strong warning: an iPad identity has no phone-number registration path. Choosing it on an iPhone makes iMessage impossible to activate with the phone number, and Messages/telephony features will misbehave. For an older iPhone, use the iPhone identity or the AI page's Legacy-Device AI Experiment."))
                        .font(.footnote).foregroundStyle(.red)
                }
                Button(LilaCopy.localized("暂存伪装（第一阶段）", "Stage Spoof (Stage One)")) {
                    confirmsSpoof = true
                }
                .disabled(busy || !gestalt.hasDocument || spoofed)
                Button(LilaCopy.localized("恢复原始身份（第二阶段）", "Restore Original Identity (Stage Two)")) {
                    restoreIdentity()
                }
                .disabled(busy || !gestalt.hasDocument || backup == nil)
            } header: {
                Text(LilaCopy.localized("两阶段身份", "Two-Stage Identity"))
            } footer: {
                Text(LilaCopy.localized(
                    "第一阶段写入伪装组键与 Siri 模式；第二阶段只还原三条身份键，保留伪装组开关与 Siri 模式。改动先暂存，点下方「应用」才写入。",
                    "Stage one writes the spoof group keys and the Siri mode. Stage two restores only the three identity keys and keeps the group flag and Siri mode. Changes are staged first; Apply below writes them."))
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
        .confirmationDialog(
            LilaCopy.localized("确认暂存设备身份伪装？", "Stage the device identity spoof?"),
            isPresented: $confirmsSpoof, titleVisibility: .visible
        ) {
            Button(LilaCopy.localized("暂存伪装", "Stage Spoof")) { stageSpoof() }
            Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(target == .ipadMiniA17Pro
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
            if spoofed && backup == nil {
                throw R2SiriAISpoof.Failure.missingOriginalIdentityBackup
            }
            if backup == nil {
                try R2IdentityBackupStore.save(from: extra)
            }
            // The AI group flag is a Boolean in the main preset and
            // in every readback: stage a real Boolean `true`, never
            // the integer 1 this page used before (type discipline,
            // AI-KEYS-REPORT §2.2 — fixed 2026-12-26).
            try stage(key: R2SiriAISpoof.groupFlagKey, kind: .boolean, text: "true", in: extra)
            try stage(key: R2SiriAISpoof.productTypeKey, kind: .string, text: target.productType, in: extra)
            try stage(key: R2SiriAISpoof.hardwareModelKey, kind: .string, text: target.hardwareModel, in: extra)
            try stage(key: R2SiriAISpoof.cpuModelKey, kind: .string, text: target.cpuModel, in: extra)
            try stage(key: R2SiriAISpoof.siriModeKey, kind: .integer, text: "2", in: extra)
            status = LilaCopy.localized(
                "伪装已暂存（原始身份已备份）。点「应用」写入并重启，等待模型下载完成后再回来恢复身份。",
                "Spoof staged (original identity backed up). Apply, restart, let the models download, then come back and restore the identity.")
        } catch {
            status = error.localizedDescription
        }
    }

    private func restoreIdentity() {
        busy = true
        defer { busy = false }
        do {
            guard let extra else { throw R2SiriAISpoof.Failure.noDocument }
            guard let backup else {
                if spoofed { throw R2SiriAISpoof.Failure.missingOriginalIdentityBackup }
                status = LilaCopy.localized("没有可恢复的身份备份。", "No identity backup to restore.")
                return
            }
            guard let detected, detected == backup.detectedProductType else {
                throw R2SiriAISpoof.Failure.wrongDeviceBackup
            }
            for key in R2SiriAISpoof.identityKeys {
                if backup.absentKeys.contains(key) {
                    gestalt.removeField(key)
                } else if let value = backup.valuesJSON[key] {
                    try stage(key: key, kind: .string, text: value, in: extra)
                }
            }
            status = LilaCopy.localized(
                "原始身份已暂存（只还原三条身份键）。点「应用」写入并重启后生效。",
                "Original identity staged (only the three identity keys). Apply and restart to take effect.")
        } catch {
            status = error.localizedDescription
        }
    }

    private func stage(key: String, kind: PlistValueKind, text: String, in extra: [String: Any]) throws {
        let draft = FieldDraft(
            originalKey: key, key: key, kind: kind, text: text,
            originalValue: extra[key])
        try gestalt.stage(draft)
    }
}
