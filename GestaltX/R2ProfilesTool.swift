// SPDX-License-Identifier: GPL-3.0-only
//
//  R2ProfilesTool.swift
//  Checklist 179 + 201: configuration-profile restriction switches
//  and the Lock Screen footnote.
//
//  Both editable files live in the configuration-profiles
//  SystemGroup container and are reached through the hotd0g channel:
//    UserSettings.plist               — `restrictedBool` dictionary of
//                                       {value: Bool} restriction entries
//    CloudConfigurationDetails.plist  — top-level Boolean supervision flags
//    SharedDeviceConfiguration.plist  — `LockScreenFootnote` string
//  Writes are read-modify-write: every other key is preserved and the
//  file is re-encoded in its original format. The original bytes (or
//  an "originally absent" marker for the footnote file) are backed
//  up into this app's Documents before the first edit, and restore
//  writes those bytes back. UserSettings changes need a restart to
//  take effect; the page says so next to that section.

import Combine
import SwiftUI
import Foundation
import CoreFoundation

enum R2ProfileFile: String, CaseIterable, Identifiable {
    case userSettings = "UserSettings.plist"
    case cloudConfig = "CloudConfigurationDetails.plist"
    var id: String { rawValue }
    var needsReboot: Bool { self == .userSettings }
}

struct R2ProfileOption: Identifiable, Hashable {
    let key: String
    var value: Bool
    var id: String { key }
}

enum R2ProfilesStore {
    static let directory =
        "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.configurationprofiles/Library/ConfigurationProfiles"
    static let sharedConfigName = "SharedDeviceConfiguration.plist"
    static let footnoteKey = "LockScreenFootnote"
    static var sharedConfigPath: String { directory + "/" + sharedConfigName }

    static func path(_ file: R2ProfileFile) -> String { directory + "/" + file.rawValue }

    private static var backupDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LilaShift/ProfileBackups", isDirectory: true)
    }
    private static func backupURL(_ name: String) -> URL { backupDir.appendingPathComponent(name) }
    private static var footnoteAbsentMarker: URL { backupDir.appendingPathComponent(sharedConfigName + ".was-absent") }
    private static var footnoteBackup: URL { backupURL(sharedConfigName) }

    static func hasBackup(_ file: R2ProfileFile) -> Bool {
        FileManager.default.fileExists(atPath: backupURL(file.rawValue).path)
    }
    static var hasFootnoteBackup: Bool {
        FileManager.default.fileExists(atPath: footnoteBackup.path)
            || FileManager.default.fileExists(atPath: footnoteAbsentMarker.path)
    }

    private static func isBoolean(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    private static func rawData(_ file: R2ProfileFile) throws -> Data {
        try Hotd0g.grant(directory)
        guard let data = try Hotd0g.readOptional(path(file)) else {
            throw Hotd0gError.io(LilaCopy.localized(
                "设备上找不到 \(file.rawValue)。", "\(file.rawValue) was not found on this device."))
        }
        return data
    }

    /// The editable Boolean switches in one file, sorted by key.
    static func options(_ file: R2ProfileFile) throws -> [R2ProfileOption] {
        let data = try rawData(file)
        guard let root = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil) as? [String: Any] else {
            throw Hotd0gError.io(LilaCopy.localized(
                "\(file.rawValue) 无法读取。", "\(file.rawValue) could not be read."))
        }
        var options: [R2ProfileOption] = []
        switch file {
        case .userSettings:
            guard let restricted = root["restrictedBool"] as? [String: Any] else {
                throw Hotd0gError.io(LilaCopy.localized(
                    "UserSettings.plist 里没有 restrictedBool 字典。",
                    "UserSettings.plist has no restrictedBool dictionary."))
            }
            for (key, entry) in restricted {
                guard let dict = entry as? [String: Any],
                      let value = dict["value"], isBoolean(value) else { continue }
                options.append(R2ProfileOption(key: key, value: (value as? NSNumber)?.boolValue ?? false))
            }
        case .cloudConfig:
            for (key, value) in root where isBoolean(value) {
                options.append(R2ProfileOption(key: key, value: (value as? NSNumber)?.boolValue ?? false))
            }
        }
        return options.sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
    }

    /// One read-modify-write for all changed switches of a file.
    /// Other keys are preserved and the original plist format is kept.
    static func apply(_ file: R2ProfileFile, changes: [String: Bool]) throws {
        guard !changes.isEmpty else { return }
        let data = try rawData(file)
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let root = try? PropertyListSerialization.propertyList(
            from: data, options: [.mutableContainersAndLeaves], format: &format) as? NSMutableDictionary else {
            throw Hotd0gError.io(LilaCopy.localized(
                "\(file.rawValue) 无法读取。", "\(file.rawValue) could not be read."))
        }
        try backupIfNeeded(file, data: data)
        switch file {
        case .userSettings:
            guard let restricted = root["restrictedBool"] as? NSMutableDictionary else {
                throw Hotd0gError.io(LilaCopy.localized(
                    "UserSettings.plist 里没有 restrictedBool 字典。",
                    "UserSettings.plist has no restrictedBool dictionary."))
            }
            for (key, value) in changes {
                let entry = (restricted[key] as? NSMutableDictionary) ?? NSMutableDictionary()
                entry["value"] = NSNumber(value: value)
                restricted[key] = entry
            }
        case .cloudConfig:
            // Line I1 / T-05: supervision guard. Enabling
            // `IsSupervised` on a device whose current file shows
            // no genuine MDM enrollment is refused before any
            // write (retail devices hard-blocked; see
            // SupervisionGuard). Disabling is always allowed.
            if changes["IsSupervised"] == true,
               !SupervisionGuard.allows(isSupervised: true, currentRoot: root) {
                throw Hotd0gError.io(LilaCopy.localized(
                    "已拦截：本机没有真实的 MDM 注册记录，禁止开启监督模式，以免 OTA 后卡在设置助理 403 循环。关闭监督不受此限制。",
                    "Blocked: this device has no genuine MDM enrollment, so supervision cannot be switched on (it can loop Setup Assistant on a 403 after an OTA update). Switching supervision off is never blocked."))
            }
            for (key, value) in changes { root[key] = NSNumber(value: value) }
        }
        guard let out = try? PropertyListSerialization.data(
            fromPropertyList: root, format: format, options: 0) else {
            throw Hotd0gError.io(LilaCopy.localized(
                "重新编码 \(file.rawValue) 失败。", "Re-encoding \(file.rawValue) failed."))
        }
        try Hotd0g.writeVerified(path(file), out, creating: false)
    }

    private static func backupIfNeeded(_ file: R2ProfileFile, data: Data) throws {
        let dest = backupURL(file.rawValue)
        guard !FileManager.default.fileExists(atPath: dest.path) else { return }
        try FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
        try data.write(to: dest, options: .atomic)
    }

    static func restore(_ file: R2ProfileFile) throws {
        guard let data = try? Data(contentsOf: backupURL(file.rawValue)) else {
            throw Hotd0gError.io(LilaCopy.localized(
                "没有 \(file.rawValue) 的备份。", "No backup of \(file.rawValue) exists."))
        }
        try Hotd0g.grant(directory)
        try Hotd0g.writeVerified(path(file), data, creating: false)
    }

    // MARK: - Lock Screen footnote (checklist 201)

    private static func readSharedConfig() -> Data? {
        try? Hotd0g.grant(directory)
        return (try? Hotd0g.readOptional(sharedConfigPath)) ?? nil
    }

    static func lockScreenFootnote() -> String {
        guard let data = readSharedConfig(),
              let root = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any] else { return "" }
        return root[footnoteKey] as? String ?? ""
    }

    /// Sets the footnote, or clears it when the text is empty. The
    /// file is created when missing; the pre-edit state (file bytes
    /// or an absent marker) is backed up before the first edit.
    static func setLockScreenFootnote(_ text: String) throws {
        try Hotd0g.grant(directory)
        let existing = readSharedConfig()
        if !hasFootnoteBackup {
            try FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
            if let existing {
                try existing.write(to: footnoteBackup, options: .atomic)
            } else {
                try Data().write(to: footnoteAbsentMarker, options: .atomic)
            }
        }
        var format = PropertyListSerialization.PropertyListFormat.binary
        let root: NSMutableDictionary
        if let existing,
           let dict = try? PropertyListSerialization.propertyList(
            from: existing, options: [.mutableContainersAndLeaves], format: &format) as? NSMutableDictionary {
            root = dict
        } else {
            root = NSMutableDictionary()
            format = .binary
        }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { root.removeObject(forKey: footnoteKey) } else { root[footnoteKey] = value }
        guard let out = try? PropertyListSerialization.data(
            fromPropertyList: root, format: format, options: 0) else {
            throw Hotd0gError.io(LilaCopy.localized(
                "重新编码 \(sharedConfigName) 失败。", "Re-encoding \(sharedConfigName) failed."))
        }
        try Hotd0g.writeVerified(sharedConfigPath, out, creating: true)
        guard lockScreenFootnote() == value else {
            throw Hotd0gError.io(LilaCopy.localized(
                "写入后回读不一致，脚注未确认生效。", "Read-back mismatch; the footnote was not confirmed."))
        }
    }

    static func restoreFootnote() throws {
        try Hotd0g.grant(directory)
        if FileManager.default.fileExists(atPath: footnoteAbsentMarker.path) {
            try Hotd0g.remove(sharedConfigPath)
            try? FileManager.default.removeItem(at: footnoteAbsentMarker)
            return
        }
        guard let data = try? Data(contentsOf: footnoteBackup) else {
            throw Hotd0gError.io(LilaCopy.localized(
                "没有脚注文件的备份。", "No footnote backup exists."))
        }
        try Hotd0g.writeVerified(sharedConfigPath, data, creating: true)
        try? FileManager.default.removeItem(at: footnoteBackup)
    }
}

@MainActor
final class R2ProfilesModel: ObservableObject {
    @Published var options: [R2ProfileFile: [R2ProfileOption]] = [:]
    @Published var footnote = ""
    @Published var busy = false
    @Published var status: String?
    @Published var loaded = false

    func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let result = await WorkDeadline.run(stage: LilaCopy.localized("描述文件开关", "Profile Switches"), seconds: 30) {
            var map: [R2ProfileFile: [R2ProfileOption]] = [:]
            for file in R2ProfileFile.allCases {
                map[file] = (try? R2ProfilesStore.options(file)) ?? []
            }
            return (map, R2ProfilesStore.lockScreenFootnote())
        }
        if case .success(let value) = result {
            options = value.0
            footnote = value.1
            loaded = true
        } else if case .failure(let error) = result {
            status = error.localizedDescription
        }
    }

    func setOption(_ file: R2ProfileFile, key: String, value: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            let result = await WorkDeadline.run(stage: key, seconds: 30) {
                try R2ProfilesStore.apply(file, changes: [key: value])
                return try R2ProfilesStore.options(file)
            }
            busy = false
            switch result {
            case .success(let fresh):
                options[file] = fresh
                status = LilaCopy.localized("已写入并回读确认。", "Written and verified by read-back.")
            case .failure(let error):
                status = error.localizedDescription
            }
        }
    }

    func restore(_ file: R2ProfileFile) {
        guard !busy else { return }
        busy = true
        Task {
            let result = await WorkDeadline.run(stage: file.rawValue, seconds: 30) {
                try R2ProfilesStore.restore(file)
                return (try? R2ProfilesStore.options(file)) ?? []
            }
            busy = false
            if case .success(let fresh) = result { options[file] = fresh }
            status = result.errorText
        }
    }

    func saveFootnote() {
        guard !busy else { return }
        busy = true
        let text = footnote
        Task {
            let result = await WorkDeadline.run(stage: R2ProfilesStore.footnoteKey, seconds: 30) {
                try R2ProfilesStore.setLockScreenFootnote(text)
                return R2ProfilesStore.lockScreenFootnote()
            }
            busy = false
            if case .success(let fresh) = result { footnote = fresh }
            status = result.errorText ?? LilaCopy.localized("脚注已保存并回读确认。", "Footnote saved and verified by read-back.")
        }
    }

    func restoreFootnote() {
        guard !busy else { return }
        busy = true
        Task {
            let result = await WorkDeadline.run(stage: R2ProfilesStore.footnoteKey, seconds: 30) {
                try R2ProfilesStore.restoreFootnote()
                return R2ProfilesStore.lockScreenFootnote()
            }
            busy = false
            if case .success(let fresh) = result { footnote = fresh }
            status = result.errorText
        }
    }
}

extension Result {
    var errorText: String? {
        if case .failure(let error) = self { return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        return nil
    }
}

struct R2ProfilesView: View {
    @StateObject private var model = R2ProfilesModel()
    @State private var footnoteDraft = ""

    var body: some View {
        List {
            if let status = model.status {
                Section { Text(status).font(.footnote).foregroundStyle(.secondary) }
            }
            ForEach(R2ProfileFile.allCases) { file in
                Section {
                    ForEach(model.options[file] ?? []) { option in
                        Toggle(isOn: Binding(
                            get: { option.value },
                            set: { model.setOption(file, key: option.key, value: $0) }
                        )) {
                            Text(option.key).font(.system(.subheadline, design: .monospaced)).lineLimit(2)
                        }
                        .disabled(model.busy)
                    }
                    if R2ProfilesStore.hasBackup(file) {
                        Button(LilaCopy.localized("恢复原文件", "Restore Original File")) {
                            model.restore(file)
                        }
                        .disabled(model.busy)
                    }
                } header: {
                    Text(file.rawValue)
                } footer: {
                    if file.needsReboot {
                        Text(LilaCopy.localized("此文件的改动需要重启设备后生效。",
                                                "Changes in this file take effect after a restart."))
                    }
                }
            }
            Section {
                TextField(LilaCopy.localized("锁屏脚注文字", "Lock Screen footnote text"), text: $footnoteDraft)
                    .disabled(model.busy)
                Button(LilaCopy.localized("保存脚注", "Save Footnote")) {
                    model.footnote = footnoteDraft
                    model.saveFootnote()
                }
                .disabled(model.busy)
                if R2ProfilesStore.hasFootnoteBackup {
                    Button(LilaCopy.localized("恢复脚注文件", "Restore Footnote File")) {
                        model.restoreFootnote()
                    }
                    .disabled(model.busy)
                }
            } header: {
                Text(LilaCopy.localized("锁屏脚注", "Lock Screen Footnote"))
            } footer: {
                Text(LilaCopy.localized("脚注显示在锁屏底部；清空文字并保存即清除脚注。",
                                        "The footnote appears at the bottom of the Lock Screen. Save empty text to clear it."))
            }
        }
        .navigationTitle(LilaCopy.localized("描述文件开关", "Profile Switches"))
        .task {
            await model.load()
            footnoteDraft = model.footnote
        }
        .overlay { if model.busy { ProgressView() } }
    }
}
