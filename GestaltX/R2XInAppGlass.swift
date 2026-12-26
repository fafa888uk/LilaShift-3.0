// SPDX-License-Identifier: GPL-3.0-only
//
//  R2XInAppGlass.swift
//  Checklist 192: the X app's own in-app Liquid Glass redesign
//  switch. This is a different layer from the container glass
//  entry (checklist 8): that one writes the app's experiment
//  archive keys from the glass catalog, while this one flips the
//  redesign flag inside the app's feature-switch override
//  archive (TFSFeatureSwitches) plus its persisted gate in the
//  app preferences — the switch the app itself consults.
//
//  Targets inside the X data container:
//    Documents/com.twitter.TFSFeatureSwitches.config/
//        app.featureswitches.4.*   (NSKeyedArchiver binary plists)
//    Library/Preferences/com.atebits.Tweetie2.plist (or .1.plist)
//        T1LiquidGlassRedesignPersistedGate
//  The archive edit is UID-graph surgery on the parsed archive:
//  the override dictionary gains a TFSFeatureSwitchesValue entry
//  for `ios_liquid_glass_redesign_enabled`. Every write is backed
//  up into this app's Application Support first and rolled back
//  on any failure; the patched bytes are re-parsed and the flag
//  re-read before they are accepted.

import Combine
import SwiftUI
import Foundation

enum R2XGlassError: LocalizedError {
    case failed(String)
    var errorDescription: String? {
        switch self {
        case .failed(let message): return message
        }
    }
}

private final class R2XArchive {
    typealias TypeFn = @convention(c) () -> UInt
    typealias ValueFn = @convention(c) (UnsafeRawPointer) -> UInt32
    typealias CreateFn = @convention(c) (UnsafeRawPointer?, UInt32) -> UnsafeRawPointer?

    let uidType: TypeFn
    let uidValue: ValueFn
    let uidCreate: CreateFn
    let archive: NSMutableDictionary
    let objects: NSMutableArray
    let root: NSMutableDictionary
    var overrideValues: NSMutableDictionary?
    private(set) var parsedAccount = ""

    static let mainKey = "ios_liquid_glass_redesign_enabled"

    init(data: Data) throws {
        guard !data.isEmpty, data.count <= 32 * 1024 * 1024,
              let handle = dlopen(nil, RTLD_LAZY),
              let type = dlsym(handle, "_CFKeyedArchiverUIDGetTypeID"),
              let value = dlsym(handle, "_CFKeyedArchiverUIDGetValue"),
              let create = dlsym(handle, "_CFKeyedArchiverUIDCreate") else {
            throw R2XGlassError.failed(LilaCopy.localized(
                "系统归档接口不可用。", "The system archiver API is unavailable."))
        }
        uidType = unsafeBitCast(type, to: TypeFn.self)
        uidValue = unsafeBitCast(value, to: ValueFn.self)
        uidCreate = unsafeBitCast(create, to: CreateFn.self)
        guard let doc = try PropertyListSerialization.propertyList(
            from: data, options: [.mutableContainersAndLeaves], format: nil) as? NSMutableDictionary,
              doc["$archiver"] as? String == "NSKeyedArchiver",
              let table = doc["$objects"] as? NSMutableArray,
              let top = doc["$top"] as? NSDictionary,
              let rootRef = top["root"],
              table.count > 0, table.count <= 500_000 else {
            throw R2XGlassError.failed(LilaCopy.localized(
                "不支持的 X 归档格式。", "Unsupported X archive format."))
        }
        archive = doc
        objects = table
        guard CFGetTypeID(rootRef as CFTypeRef) == uidType() else {
            throw R2XGlassError.failed(LilaCopy.localized(
                "X 归档根引用结构不兼容。", "X archive root reference is incompatible."))
        }
        let rootIndex = Int(uidValue(Unmanaged.passUnretained(rootRef as AnyObject).toOpaque()))
        guard rootIndex >= 0, rootIndex < table.count,
              let rootDictionary = table[rootIndex] as? NSMutableDictionary else {
            throw R2XGlassError.failed(LilaCopy.localized(
                "X 归档根对象结构不兼容。", "X archive root object is incompatible."))
        }
        root = rootDictionary
        guard ["TFSFeatureSwitches", "TFSFeatureSwitchesPersistable"].contains(
            try Self.className(of: root, objects: table, value: uidValue, type: uidType)) else {
            throw R2XGlassError.failed(LilaCopy.localized(
                "X 归档根类不兼容。", "X archive root class is incompatible."))
        }
        guard let accountRef = root["accountID"],
              let accountID = try Self.resolve(accountRef, objects: table, value: uidValue, type: uidType) as? String,
              !accountID.isEmpty else {
            throw R2XGlassError.failed(LilaCopy.localized(
                "X 归档缺少账号信息。", "X archive account is missing."))
        }
        parsedAccount = accountID
        guard let configRef = root["config"],
              let config = try Self.resolve(configRef, objects: table, value: uidValue, type: uidType) as? NSDictionary,
              try Self.className(of: config, objects: table, value: uidValue, type: uidType) == "TFSFeatureSwitchesConfig",
              let values = config["values"] else {
            throw R2XGlassError.failed(LilaCopy.localized(
                "X 主配置结构不兼容。", "X main config structure is incompatible."))
        }
        _ = try Self.dictionary(values, objects: table, value: uidValue, type: uidType)
        if let overrideRef = root["overrideConfig"],
           let override = try Self.resolve(overrideRef, objects: table, value: uidValue, type: uidType) as? NSDictionary,
           try Self.className(of: override, objects: table, value: uidValue, type: uidType) == "TFSFeatureSwitchesConfig",
           let overrideDictValues = override["values"] {
            overrideValues = try Self.dictionary(overrideDictValues, objects: table, value: uidValue, type: uidType)
        }
    }

    private static func resolve(_ reference: Any, objects: NSArray, value: ValueFn, type: TypeFn) throws -> Any {
        guard CFGetTypeID(reference as CFTypeRef) == type() else {
            throw R2XGlassError.failed(LilaCopy.localized(
                "X 对象引用不是 UID。", "X object reference is not a UID."))
        }
        let index = Int(value(Unmanaged.passUnretained(reference as AnyObject).toOpaque()))
        guard index >= 0, index < objects.count else {
            throw R2XGlassError.failed(LilaCopy.localized(
                "X 对象引用越界。", "X object reference is out of range."))
        }
        return objects[index]
    }

    private func resolve(_ reference: Any) throws -> Any {
        try Self.resolve(reference, objects: objects, value: uidValue, type: uidType)
    }

    private static func className(of object: NSDictionary, objects: NSArray, value: ValueFn, type: TypeFn) throws -> String {
        guard let ref = object["$class"],
              let cls = try resolve(ref, objects: objects, value: value, type: type) as? NSDictionary,
              let name = cls["$classname"] as? String else {
            throw R2XGlassError.failed(LilaCopy.localized(
                "X 对象缺少归档类信息。", "X object is missing its archive class."))
        }
        return name
    }

    private static func dictionary(_ reference: Any, objects: NSArray, value: ValueFn, type: TypeFn) throws -> NSMutableDictionary {
        guard let object = try resolve(reference, objects: objects, value: value, type: type) as? NSDictionary,
              ["NSDictionary", "NSMutableDictionary"].contains(
                try className(of: object, objects: objects, value: value, type: type)),
              let keys = object["NS.keys"] as? NSArray,
              let values = object["NS.objects"] as? NSArray,
              keys.count == values.count else {
            throw R2XGlassError.failed(LilaCopy.localized(
                "X 配置字典结构不兼容。", "X config dictionary structure is incompatible."))
        }
        let result = NSMutableDictionary()
        for i in 0..<keys.count {
            guard let key = try resolve(keys[i], objects: objects, value: value, type: type) as? String else {
                throw R2XGlassError.failed(LilaCopy.localized(
                    "X 配置字典键无效。", "X config dictionary key is invalid."))
            }
            result[key] = values[i]
        }
        return result
    }

    private func add(_ value: Any) throws -> AnyObject {
        guard objects.count < Int(UInt32.max), let ptr = uidCreate(nil, UInt32(objects.count)) else {
            throw R2XGlassError.failed(LilaCopy.localized(
                "创建归档 UID 失败。", "Failed to create an archive UID."))
        }
        let ref = Unmanaged<AnyObject>.fromOpaque(ptr).takeRetainedValue()
        objects.add(value)
        return ref
    }

    private func classReference(_ name: String) throws -> AnyObject {
        try add(["$classname": name, "$classes": [name, "NSObject"]])
    }

    private func dictionaryReference(_ dict: NSDictionary) throws -> AnyObject {
        let keys = dict.allKeys.compactMap { $0 as? String }.sorted()
        guard keys.count == dict.count else {
            throw R2XGlassError.failed(LilaCopy.localized(
                "X 字典键类型异常。", "X dictionary key type is unexpected."))
        }
        let refs = try keys.map { try add($0) }
        let vals = try keys.map { key -> Any in
            guard let value = dict[key] else {
                throw R2XGlassError.failed(LilaCopy.localized(
                    "X 字典值缺失。", "X dictionary value is missing."))
            }
            return value
        }
        return try add(["$class": try classReference("NSDictionary"), "NS.keys": refs, "NS.objects": vals])
    }

    func mainOverrideValue() throws -> Bool? {
        guard let overrides = overrideValues, let ref = overrides[Self.mainKey] else { return nil }
        guard let object = try resolve(ref) as? NSDictionary,
              try Self.className(of: object, objects: objects, value: uidValue, type: uidType) == "TFSFeatureSwitchesValue",
              let valueRef = object["value"],
              let value = try resolve(valueRef) as? NSNumber else { return nil }
        return value.boolValue
    }

    func patch(enabled: Bool) throws -> Data {
        let overrides = overrideValues ?? NSMutableDictionary()
        let valueClass = try classReference("TFSFeatureSwitchesValue")
        let valueRef = try add(NSNumber(value: enabled))
        let entryRef = try add(["$class": valueClass, "value": valueRef])
        overrides[Self.mainKey] = entryRef
        let configClass = try classReference("TFSFeatureSwitchesConfig")
        root["overrideConfig"] = try add(["$class": configClass, "values": try dictionaryReference(overrides)])
        guard let output = try? PropertyListSerialization.data(
            fromPropertyList: archive, format: .binary, options: 0) else {
            throw R2XGlassError.failed(LilaCopy.localized(
                "X 归档序列化失败。", "X archive serialization failed."))
        }
        let check = try R2XArchive(data: output)
        guard check.parsedAccount == parsedAccount, try check.mainOverrideValue() == enabled else {
            throw R2XGlassError.failed(LilaCopy.localized(
                "X 归档写后校验失败。", "X archive post-write verification failed."))
        }
        return output
    }
}

enum R2XInAppGlassStore {
    static let bundleID = "com.atebits.Tweetie2"
    static let gateKey = "T1LiquidGlassRedesignPersistedGate"

    struct Container {
        let root: String
        let prefsPath: String
        let archivePaths: [String]
    }

    static func containers() -> [Container] {
        var result: [Container] = []
        for root in ContainerInventory.containers(for: bundleID) {
            try? Hotd0g.grant(root)
            let configDir = root + "/Documents/com.twitter.TFSFeatureSwitches.config"
            let prefsDir = root + "/Library/Preferences"
            let base = prefsDir + "/com.atebits.Tweetie2.plist"
            let dotOne = prefsDir + "/com.atebits.Tweetie2.1.plist"
            let prefsPath = Hotd0g.fileExists(base) ? base : (Hotd0g.fileExists(dotOne) ? dotOne : nil)
            guard let prefsPath else { continue }
            let prefix = "app.featureswitches.4."
            let archives = Hotd0g.listDirectory(configDir)
                .filter { $0.hasPrefix(prefix) && $0 != prefix + "- guest -" }
                .map { configDir + "/" + $0 }
            if archives.isEmpty { continue }
            result.append(Container(root: root, prefsPath: prefsPath, archivePaths: archives))
        }
        return result
    }

    /// (available, enabled) read back from the archives and the gate.
    static func probe() -> (available: Bool, enabled: Bool) {
        let found = containers()
        guard !found.isEmpty else { return (false, false) }
        var anyValid = false
        var allEnabled = true
        for container in found {
            for path in container.archivePaths {
                guard let data = (try? Hotd0g.readOptional(path)) ?? nil,
                      let archive = try? R2XArchive(data: data) else { continue }
                anyValid = true
                let on = (try? archive.mainOverrideValue()) ?? nil ?? false
                if !on { allEnabled = false }
            }
            if let data = (try? Hotd0g.readOptional(container.prefsPath)) ?? nil,
               let prefs = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any],
               let gate = prefs[gateKey] as? NSNumber, !gate.boolValue {
                allEnabled = false
            }
        }
        return (anyValid, anyValid && allEnabled)
    }

    private static var backupDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LilaShift/XInAppGlassBackups", isDirectory: true)
    }

    static func setEnabled(_ enabled: Bool) throws {
        let found = containers()
        guard !found.isEmpty else {
            throw R2XGlassError.failed(LilaCopy.localized(
                "找不到 X 的账号配置，未做任何改动。", "X account config not found; nothing was changed."))
        }
        try FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
        var backups: [(path: String, data: Data)] = []
        do {
            for container in found {
                for path in container.archivePaths {
                    guard let data = try Hotd0g.readOptional(path),
                          let archive = try? R2XArchive(data: data) else { continue }
                    let patched = try archive.patch(enabled: enabled)
                    let backupName = (path as NSString).lastPathComponent + "."
                        + String(abs(path.hashValue))
                    try data.write(to: backupDir.appendingPathComponent(backupName), options: .atomic)
                    try Hotd0g.write(path, patched)
                    backups.append((path, data))
                }
                guard let prefsData = try Hotd0g.readOptional(container.prefsPath) else { continue }
                var format = PropertyListSerialization.PropertyListFormat.binary
                guard let prefs = try? PropertyListSerialization.propertyList(
                    from: prefsData, options: [.mutableContainersAndLeaves], format: &format) as? NSMutableDictionary else {
                    throw R2XGlassError.failed(LilaCopy.localized(
                        "X 偏好文件无法读取。", "X preference file could not be read."))
                }
                prefs[gateKey] = NSNumber(value: enabled)
                guard let out = try? PropertyListSerialization.data(
                    fromPropertyList: prefs, format: format, options: 0) else {
                    throw R2XGlassError.failed(LilaCopy.localized(
                        "X 偏好文件重新编码失败。", "X preference file re-encode failed."))
                }
                try Hotd0g.write(container.prefsPath, out)
                backups.append((container.prefsPath, prefsData))
            }
        } catch {
            for backup in backups { try? Hotd0g.write(backup.path, backup.data) }
            throw error
        }
        let state = probe()
        guard state.available, state.enabled == enabled else {
            for backup in backups { try? Hotd0g.write(backup.path, backup.data) }
            throw R2XGlassError.failed(LilaCopy.localized(
                "写入后回读不一致，已回滚。", "Read-back mismatch after writing; rolled back."))
        }
    }
}

@MainActor
final class R2XInAppGlassModel: ObservableObject {
    @Published var available = false
    @Published var enabled = false
    @Published var busy = false
    @Published var status: String?

    func load() {
        let state = R2XInAppGlassStore.probe()
        available = state.available
        enabled = state.enabled
    }

    func setEnabled(_ value: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            let result = await WorkDeadline.run(
                stage: LilaCopy.localized("X 应用内玻璃", "X In-App Glass"), seconds: 45) {
                try R2XInAppGlassStore.setEnabled(value)
                return R2XInAppGlassStore.probe()
            }
            busy = false
            switch result {
            case .success(let state):
                available = state.available
                enabled = state.enabled
                status = LilaCopy.localized("已写入并回读确认，冷启动 X 后查看。",
                                             "Written and verified by read-back. Cold-start X to see it.")
            case .failure(let error):
                status = error.localizedDescription
                load()
            }
        }
    }
}

struct R2XInAppGlassView: View {
    @StateObject private var model = R2XInAppGlassModel()

    var body: some View {
        List {
            if let status = model.status {
                Section { Text(status).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                Toggle(isOn: Binding(
                    get: { model.enabled },
                    set: { model.setEnabled($0) }
                )) {
                    Text(LilaCopy.localized("应用内液态玻璃重构", "In-App Liquid Glass Redesign"))
                }
                .disabled(model.busy || !model.available)
            } footer: {
                Text(LilaCopy.localized(
                    "这一项改的是 X 应用内部的功能开关归档与持久化门闩，是 App 自己咨询的开关；与玻璃目录里写实验归档键的 X 容器玻璃是不同层，两者分开注册、互不替代。找不到账号配置时如实显示不可用。",
                    "This flips the feature-switch override archive and persisted gate inside the X app itself — the switch the app consults. It is a different layer from the X container glass in the glass catalog, which writes experiment archive keys; the two are registered separately and neither replaces the other. When no account config is found, the page says so."))
            }
            if !model.available {
                Section {
                    Text(LilaCopy.localized("未找到 X 的账号配置（需要先登录并运行过 X）。",
                                             "No X account config found (sign in and run X first)."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(LilaCopy.localized("X 应用内玻璃", "X In-App Glass"))
        .task { model.load() }
        .overlay { if model.busy { ProgressView() } }
    }
}
