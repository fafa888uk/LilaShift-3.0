// SPDX-License-Identifier: GPL-3.0-only
//
//  AppGlassWriters.swift
//  Writers for Taobao, Xiaohongshu and Bilibili Liquid Glass,
//  plus the shared MMKV v3 codec QQ's gray switch and
//  Xiaohongshu's config center both need. Key names, file paths
//  and formats cross-checked 2026-12-20 against LiquidGlassHelper
//  (zhosix, GPL-3.0) and GlassForSlabs (VincentGan260, GPL-3.0);
//  implementation here is independent. See THIRD_PARTY_NOTICES.md.
//
//  Safety: originals are snapshotted into this app's Documents
//  before the first write, every write is read back and verified,
//  and a mismatch rolls back to the pre-write bytes. Unknown
//  structures are refused, never guessed.
//

import Foundation

// MARK: - MMKV v3 codec

enum AppGlassMMKV {
    static func crc32(_ data: Data) -> UInt32 {
        var table: [UInt32] = []
        table.reserveCapacity(256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
            }
            table.append(c)
        }
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static func u32(_ data: Data, _ at: Int) -> UInt32 {
        data.withUnsafeBytes { raw in
            UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))
        }
    }

    private static func put32(_ data: inout Data, _ at: Int, _ value: UInt32) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.replaceSubrange(at..<(at + 4), with: $0) }
    }

    private static func varint(_ bytes: [UInt8], _ pos: inout Int) -> UInt32? {
        var result: UInt32 = 0
        for shift in stride(from: 0, through: 28, by: 7) {
            guard pos < bytes.count else { return nil }
            let byte = bytes[pos]
            pos += 1
            if shift == 28 && byte > 15 { return nil }
            result |= UInt32(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
        }
        return nil
    }

    private static func appendVarint(_ data: inout Data, _ value: UInt32) {
        var v = value
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            data.append(byte)
        } while v != 0
    }

    /// Decode an MMKV v3 store. Throws on any inconsistency
    /// (version, size, CRC, structure) instead of guessing.
    static func decode(data: Data, crc: Data) throws -> [String: Data] {
        func fail(_ text: String) -> AppGlassError { .underlying(text) }
        guard data.count >= 8, data.count <= 32 * 1024 * 1024,
              crc.count >= 112, crc.count <= 65_536 else {
            throw fail(LilaCopy.localized("MMKV 文件大小不受支持", "Unsupported MMKV file size"))
        }
        guard u32(crc, 4) == 3 else {
            throw fail(LilaCopy.localized("仅支持已验证的 MMKV v3", "Only verified MMKV v3 is supported"))
        }
        let size = Int(u32(data, 0))
        guard size >= 1, size <= data.count - 4, Int(u32(crc, 28)) == size else {
            throw fail(LilaCopy.localized("MMKV 长度或元数据不一致", "MMKV size/metadata mismatch"))
        }
        let payload = data.subdata(in: 4..<(4 + size))
        guard crc32(payload) == u32(crc, 0) else {
            throw fail(LilaCopy.localized("MMKV CRC 不匹配，请先彻底退出目标应用",
                                          "MMKV CRC mismatch; fully quit the target app first"))
        }
        let bytes = [UInt8](payload)
        var pos = 0
        guard varint(bytes, &pos) != nil else {
            throw fail(LilaCopy.localized("MMKV 容器头无效", "Invalid MMKV container header"))
        }
        var values: [String: Data] = [:]
        var count = 0
        while pos < bytes.count {
            count += 1
            guard count <= 200_000, let keySize = varint(bytes, &pos),
                  keySize > 0, keySize <= 4096, Int(keySize) <= bytes.count - pos,
                  let key = String(bytes: bytes[pos..<(pos + Int(keySize))], encoding: .utf8)
            else { throw fail(LilaCopy.localized("MMKV 结构解析失败，拒绝写入",
                                                 "MMKV structure parse failed; refusing to write")) }
            pos += Int(keySize)
            guard let valueSize = varint(bytes, &pos),
                  Int(valueSize) <= bytes.count - pos else {
                throw fail(LilaCopy.localized("MMKV 结构解析失败，拒绝写入",
                                              "MMKV structure parse failed; refusing to write"))
            }
            if valueSize > 0 {
                values[key] = Data(bytes[pos..<(pos + Int(valueSize))])
            } else {
                values.removeValue(forKey: key)
            }
            pos += Int(valueSize)
        }
        guard pos == bytes.count else {
            throw fail(LilaCopy.localized("MMKV 结构解析失败，拒绝写入",
                                          "MMKV structure parse failed; refusing to write"))
        }
        return values
    }

    /// Re-encode the full map into the same capacity, updating
    /// the .crc metadata (digest, sequence, sizes) like MMKV.
    static func encode(values: [String: Data], oldData: Data, oldCRC: Data) throws -> (Data, Data) {
        _ = try decode(data: oldData, crc: oldCRC)
        guard u32(oldCRC, 8) != UInt32.max else {
            throw AppGlassError.underlying(
                LilaCopy.localized("MMKV 序列号溢出", "MMKV sequence overflow"))
        }
        var payload = Data()
        appendVarint(&payload, 0xFF_FFFF)
        for key in values.keys.sorted() {
            let name = Data(key.utf8)
            let value = values[key] ?? Data()
            guard !name.isEmpty, name.count <= 4096, !value.isEmpty else {
                throw AppGlassError.underlying(
                    LilaCopy.localized("无效的 MMKV 键或数据", "Invalid MMKV key or data"))
            }
            appendVarint(&payload, UInt32(name.count))
            payload.append(name)
            appendVarint(&payload, UInt32(value.count))
            payload.append(value)
        }
        guard payload.count + 4 <= oldData.count else {
            throw AppGlassError.underlying(
                LilaCopy.localized("MMKV 容量不足，拒绝调整原文件容量",
                                   "MMKV capacity insufficient; refusing to resize"))
        }
        var output = Data(count: oldData.count)
        output.replaceSubrange(4..<(4 + payload.count), with: payload)
        put32(&output, 0, UInt32(payload.count))
        var metadata = oldCRC
        let digest = crc32(payload)
        if u32(oldCRC, 104) == u32(oldData, 0), u32(oldCRC, 108) == u32(oldCRC, 0) {
            put32(&metadata, 104, UInt32(payload.count))
            put32(&metadata, 108, digest)
        }
        put32(&metadata, 0, digest)
        put32(&metadata, 8, u32(oldCRC, 8) + 1)
        put32(&metadata, 28, UInt32(payload.count))
        put32(&metadata, 32, UInt32(payload.count))
        put32(&metadata, 36, digest)
        guard try decode(data: output, crc: metadata) == values else {
            throw AppGlassError.underlying(
                LilaCopy.localized("MMKV 写入前往返校验失败", "MMKV round-trip check failed"))
        }
        return (output, metadata)
    }
}

// MARK: - Shared helpers

extension AppGlassStore {
    static func machineModel() -> String? {
        var size = 0
        guard sysctlbyname("hw.machine", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var value = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.machine", &value, &size, nil, 0) == 0 else { return nil }
        return value.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }

    /// Snapshot files (path -> bytes) once, before first write.
    static func snapshotFiles(appID: String, container: String,
                              files: [(String, Data)]) throws {
        let folder = backupDirectory(appID: appID, tag: tag(for: container))
        let manifest = folder.appendingPathComponent("manifest.plist")
        guard !FileManager.default.fileExists(atPath: manifest.path) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var record: [String: String] = [:]
        for (index, file) in files.enumerated() {
            let name = "file-\(index)"
            try file.1.write(to: folder.appendingPathComponent(name), options: .atomic)
            record[name] = file.0
        }
        let data = try PropertyListSerialization.data(
            fromPropertyList: record, format: .binary, options: 0)
        try data.write(to: manifest, options: .atomic)
    }

    static func hasSnapshot(appID: String, container: String) -> Bool {
        FileManager.default.fileExists(atPath: backupDirectory(
            appID: appID, tag: tag(for: container))
            .appendingPathComponent("manifest.plist").path)
    }

    /// Write back a snapshot; returns false when none exists.
    static func restoreSnapshot(appID: String, container: String) throws -> Bool {
        let folder = backupDirectory(appID: appID, tag: tag(for: container))
        let manifest = folder.appendingPathComponent("manifest.plist")
        guard let data = try? Data(contentsOf: manifest),
              let record = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: String]
        else { return false }
        for (name, path) in record.sorted(by: { $0.key < $1.key }) {
            let bytes = try Data(contentsOf: folder.appendingPathComponent(name))
            try Hotd0g.write(path, bytes)
            guard try Hotd0g.readOptional(path) == bytes else {
                throw AppGlassError.verificationFailed(path)
            }
        }
        try? FileManager.default.removeItem(at: manifest)
        return true
    }

    /// Write all files, verify read-back, roll back on mismatch.
    static func writeVerified(_ files: [(String, Data)],
                              originals: [(String, Data)]) throws {
        do {
            for (path, bytes) in files {
                try Hotd0g.write(path, bytes)
                guard try Hotd0g.readOptional(path) == bytes else {
                    throw AppGlassError.verificationFailed(path)
                }
            }
        } catch {
            for (path, bytes) in originals { try? Hotd0g.write(path, bytes) }
            throw error
        }
    }

    static func singleStatus(container: String, isOn: Bool, appID: String) -> AppGlassStatus {
        AppGlassStatus(accounts: [AppGlassAccountStatus(
            id: tag(for: container), isOn: isOn, value: isOn ? "1" : "0",
            locked: false, hasBackup: hasSnapshot(appID: appID, container: container))])
    }

    static func firstContainer(bundleID: String, appName: String) throws -> String {
        let found = try containers(for: bundleID)
        guard let container = found.first else {
            throw AppGlassError.containerNotFound(appName)
        }
        return container
    }
}

// MARK: - Taobao (Orange TBUIKitConfig JSON)

extension AppGlassStore {
    private static var taobaoOn: [String: String] {
        ["DeprecatedSystemTabV2": "false",
         "enableFoldableCustomTabBar": "false",
         "enableIPadCustomTabBar": "false",
         "enableLiquidGlassOverlayTouchPriority": "true",
         "enablePreserveSystemTabbarContainer": "true",
         "enableSystemTabBarStackedLayout": "true"]
    }
    private static var taobaoOff: [String: String] {
        ["DeprecatedSystemTabV2": "true",
         "enableFoldableCustomTabBar": "false",
         "enableIPadCustomTabBar": "true",
         "enableLiquidGlassOverlayTouchPriority": "true",
         "enablePreserveSystemTabbarContainer": "true",
         "enableSystemTabBarStackedLayout": "true"]
    }

    private static func taobaoPairs(orangeDir: String) -> [(String, String)] {
        let names = Hotd0g.listDirectory(orangeDir)
        let regex = try? NSRegularExpression(
            pattern: "^orange_config_([0-9]+)_([0-9]+)_TBUIKitConfig\\.json$")
        var pairs: [(String, String)] = []
        for name in names.sorted() {
            let ns = name as NSString
            guard let match = regex?.firstMatch(
                in: name, range: NSRange(location: 0, length: ns.length)) else { continue }
            let launch = "orange_launch_configs_\(ns.substring(with: match.range(at: 1)))_\(ns.substring(with: match.range(at: 2))).json"
            if names.contains(launch) { pairs.append((name, launch)) }
        }
        return pairs
    }

    private static func taobaoRewrite(_ object: NSMutableDictionary, enabled: Bool) throws {
        guard object["name"] as? String == "TBUIKitConfig",
              let content = object["content"] as? NSMutableDictionary else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "淘宝 TBUIKitConfig 结构不兼容", "Taobao TBUIKitConfig structure incompatible"))
        }
        for (key, value) in enabled ? taobaoOn : taobaoOff {
            if let previous = content[key], !(previous is String) {
                throw AppGlassError.underlying(LilaCopy.localized(
                    "淘宝字段类型不是字符串：\(key)", "Taobao field is not a string: \(key)"))
            }
            content[key] = value
        }
    }

    private static func taobaoVisit(_ object: Any, enabled: Bool,
                                    found: inout Int, depth: Int) throws {
        guard depth < 64 else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "淘宝 Orange 配置嵌套过深", "Taobao Orange config nested too deep"))
        }
        if let dict = object as? NSMutableDictionary {
            if dict["name"] as? String == "TBUIKitConfig" {
                found += 1
                if found > 1 { return }
                try taobaoRewrite(dict, enabled: enabled)
                return
            }
            for key in dict.allKeys {
                if let value = dict[key] {
                    try taobaoVisit(value, enabled: enabled, found: &found, depth: depth + 1)
                }
            }
        } else if let array = object as? NSMutableArray {
            for value in array {
                try taobaoVisit(value, enabled: enabled, found: &found, depth: depth + 1)
            }
        }
    }

    static func taobaoStatus() throws -> AppGlassStatus {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.taobao.bundleID, appName: L("Taobao"))
        let orangeDir = container + "/Documents/orange_storage"
        let pairs = taobaoPairs(orangeDir: orangeDir)
        guard !pairs.isEmpty else { throw AppGlassError.cacheNotFound(L("Taobao")) }
        var enabled = false
        var valid = 0
        for pair in pairs {
            guard let data = try Hotd0g.readOptional(orangeDir + "/" + pair.0),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? NSDictionary,
                  obj["name"] as? String == "TBUIKitConfig",
                  let content = obj["content"] as? NSDictionary else { continue }
            valid += 1
            if content["DeprecatedSystemTabV2"] as? String == "false" { enabled = true }
        }
        guard valid > 0 else { throw AppGlassError.cacheNotFound(L("Taobao")) }
        return singleStatus(container: container, isOn: enabled, appID: "taobao")
    }

    static func setTaobaoEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.taobao.bundleID, appName: L("Taobao"))
        let orangeDir = container + "/Documents/orange_storage"
        let pairs = taobaoPairs(orangeDir: orangeDir)
        guard !pairs.isEmpty else { throw AppGlassError.cacheNotFound(L("Taobao")) }
        var originals: [(String, Data)] = []
        var outputs: [(String, Data)] = []
        var seenLaunch: Set<String> = []
        for pair in pairs {
            let configPath = orangeDir + "/" + pair.0
            let launchPath = orangeDir + "/" + pair.1
            guard let configOriginal = try Hotd0g.readOptional(configPath),
                  let configObj = try JSONSerialization.jsonObject(
                    with: configOriginal, options: [.mutableContainers]) as? NSMutableDictionary,
                  let launchOriginal = try Hotd0g.readOptional(launchPath),
                  let launchObj = try JSONSerialization.jsonObject(
                    with: launchOriginal, options: [.mutableContainers]) as? NSMutableDictionary
            else {
                throw AppGlassError.underlying(LilaCopy.localized(
                    "读取淘宝 Orange 缓存失败", "Could not read Taobao Orange cache"))
            }
            try taobaoRewrite(configObj, enabled: enabled)
            let configData = try JSONSerialization.data(
                withJSONObject: configObj, options: [.sortedKeys])
            var found = 0
            try taobaoVisit(launchObj, enabled: enabled, found: &found, depth: 0)
            guard found == 1 else {
                throw AppGlassError.underlying(LilaCopy.localized(
                    "淘宝启动缓存 TBUIKitConfig 数量异常（\(found)）",
                    "Taobao launch cache TBUIKitConfig count abnormal (\(found))"))
            }
            let launchData = try JSONSerialization.data(
                withJSONObject: launchObj, options: [.sortedKeys])
            originals.append((configPath, configOriginal))
            outputs.append((configPath, configData))
            if seenLaunch.insert(launchPath).inserted {
                originals.append((launchPath, launchOriginal))
                outputs.append((launchPath, launchData))
            }
        }
        if enabled {
            try snapshotFiles(appID: "taobao", container: container, files: originals)
        }
        try writeVerified(outputs, originals: originals)
        return try taobaoStatus()
    }

    static func restoreTaobao() throws -> AppGlassStatus {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.taobao.bundleID, appName: L("Taobao"))
        if try restoreSnapshot(appID: "taobao", container: container) {
            return try taobaoStatus()
        }
        return try setTaobaoEnabled(false)
    }
}

// MARK: - Bilibili (dd_core_data prod_data)

extension AppGlassStore {
    private static let biliEnabledKey = "dd.adaptive_layout.enabled"
    private static let biliModelsKey = "adaptive_layout.ios_models"
    private static let biliPinVersion = 999_999

    private struct BiliProd {
        var plist: NSMutableDictionary
        var json: NSMutableDictionary
        var list: NSMutableArray
    }

    private static func biliReadProd(_ data: Data) -> BiliProd? {
        guard let obj = try? PropertyListSerialization.propertyList(
                from: data, options: [.mutableContainersAndLeaves], format: nil),
              let root = obj as? NSMutableDictionary,
              let prodString = root["prod_data"] as? String,
              let jsonData = prodString.data(using: .utf8),
              let jsonObj = try? JSONSerialization.jsonObject(
                with: jsonData, options: [.mutableContainers]),
              let json = jsonObj as? NSMutableDictionary,
              let list = json["list"] as? NSMutableArray else { return nil }
        return BiliProd(plist: root, json: json, list: list)
    }

    private static func biliState(_ data: Data, model: String) -> (Bool, Bool, Bool) {
        guard let prod = biliReadProd(data) else { return (false, false, false) }
        var enabled = false
        var modelOk = false
        for item in prod.list {
            guard let entry = item as? NSDictionary,
                  let name = entry["n"] as? String,
                  let value = entry["v"] as? String else { continue }
            if name == biliEnabledKey { enabled = value == "true" }
            if name == biliModelsKey, let arrData = value.data(using: .utf8),
               let arr = try? JSONSerialization.jsonObject(with: arrData) as? [String] {
                modelOk = arr.contains(model)
            }
        }
        return (true, enabled, modelOk)
    }

    private static func biliContext() throws -> (String, String, Data) {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.bilibili.bundleID, appName: L("Bilibili"))
        let path = container + "/Library/Preferences/dd_core_data.plist"
        guard let data = try Hotd0g.readOptional(path) else {
            throw AppGlassError.cacheNotFound(L("Bilibili"))
        }
        return (container, path, data)
    }

    static func bilibiliStatus() throws -> AppGlassStatus {
        let (container, _, data) = try biliContext()
        guard let model = machineModel() else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "无法读取机型", "Could not read device model"))
        }
        let state = biliState(data, model: model)
        guard state.0 else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "dd_core_data.plist 缺少 prod_data", "dd_core_data.plist missing prod_data"))
        }
        return singleStatus(container: container, isOn: state.1 && state.2, appID: "bilibili")
    }

    static func setBilibiliEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        let (container, path, original) = try biliContext()
        guard let model = machineModel() else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "无法读取机型", "Could not read device model"))
        }
        if enabled {
            try snapshotFiles(appID: "bilibili", container: container,
                              files: [(path, original)])
        }
        guard let prod = biliReadProd(original) else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "dd_core_data.plist 结构不兼容", "dd_core_data.plist structure incompatible"))
        }
        func entryIndex(_ key: String) -> Int? {
            for (index, item) in prod.list.enumerated() {
                if (item as? NSDictionary)?["n"] as? String == key { return index }
            }
            return nil
        }
        func setEntry(_ key: String, _ value: String) {
            if let index = entryIndex(key),
               let entry = (prod.list[index] as? NSDictionary)?.mutableCopy()
                as? NSMutableDictionary {
                entry["v"] = value
                prod.list[index] = entry
            } else {
                prod.list.add(["n": key, "v": value, "pv": 42469] as NSDictionary)
            }
        }
        if enabled {
            setEntry(biliEnabledKey, "true")
            var models: [String] = ["iPhone19,4"]
            if let index = entryIndex(biliModelsKey),
               let entry = prod.list[index] as? NSDictionary,
               let raw = entry["v"] as? String,
               let arrData = raw.data(using: .utf8) {
                guard let parsed = try? JSONSerialization.jsonObject(with: arrData) as? [String]
                else {
                    throw AppGlassError.underlying(LilaCopy.localized(
                        "adaptive_layout.ios_models 解析失败",
                        "adaptive_layout.ios_models parse failed"))
                }
                models = parsed
            }
            if !models.contains(model) { models.append(model) }
            let modelsData = try JSONSerialization.data(withJSONObject: models)
            setEntry(biliModelsKey, String(decoding: modelsData, as: UTF8.self))
            prod.json["v"] = NSNumber(value: biliPinVersion)
            prod.plist["prod_version"] = "\(biliPinVersion)"
        } else {
            setEntry(biliEnabledKey, "false")
        }
        prod.json["list"] = prod.list
        let jsonData = try JSONSerialization.data(withJSONObject: prod.json)
        prod.plist["prod_data"] = String(decoding: jsonData, as: UTF8.self)
        let out = try PropertyListSerialization.data(
            fromPropertyList: prod.plist, format: .binary, options: 0)
        try writeVerified([(path, out)], originals: [(path, original)])
        let check = biliState(out, model: model)
        guard check.0, check.1 == enabled, !enabled || check.2 else {
            try? Hotd0g.write(path, original)
            throw AppGlassError.verificationFailed("dd_core_data.plist")
        }
        return try bilibiliStatus()
    }

    static func restoreBilibili() throws -> AppGlassStatus {
        let (container, _, _) = try biliContext()
        if try restoreSnapshot(appID: "bilibili", container: container) {
            return try bilibiliStatus()
        }
        return try setBilibiliEnabled(false)
    }
}

// MARK: - Xiaohongshu (config-center JSON + MMKV)

extension AppGlassStore {
    private static let xhsModelKey = "ios_device_foldable_arr"
    private static let xhsCacheKey = "ios_device_foldable_use_once"
    private static let xhsJSONRel =
        "Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/Files/storage.infra.configCenter.representation"
    private static let xhsSpecialRel =
        "Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/KVPairs/specialCharacter"

    /// Profile values cross-checked against LiquidGlassHelper
    /// (zhosix, GPL-3.0); false entries pin known-bad adapters off.
    static let xhsProfile: [String: Bool] = [
        "ios_applet_liquid_glass_adapter": true,
        "ios_base_vc_liquid_glass_adapter_enable": false,
        "ios_bcim_duo_glass_enable": true,
        "ios_board_profile_liquid_glass_adapter_0730": true,
        "ios_cmt_feedback_panel_duo_liquid_glass_enable": false,
        "ios_comment_at_vc_adapt_liquid_glass": false,
        "ios_con_profile_private_notes_liquid_glass_adapter": true,
        "ios_dots_liquid_glass_enabled": true,
        "ios_follow_requests_adapt_liquid_glass": true,
        "ios_hybrid_liquid_glass_adapt_enable": true,
        "ios_im_duo_glass_viewport_reentrancy_fix": true,
        "ios_im_duo_input_glass_enable": true,
        "ios_interact_follow_adapt_liquid_glass": false,
        "ios_like_and_collect_adapt_liquid_glass": false,
        "ios_liquid_glass_enable": true,
        "ios_live_enable_liquid_glass_opt": true,
        "ios_live_liquid_glass_adapt_enable": true,
        "ios_live_push_bottom_glass_duo": true,
        "ios_live_vod_slide_liquid_glass_opt": true,
        "ios_message_box_comment_adapt_liquid_glass": true,
        "ios_message_center_disable_liquid_glass": false,
        "ios_note_duo_layout_v2_enable": false,
        "ios_note_duo_toolbar_background_layout_fix_enable": false,
        "ios_note_duo_toolbar_share_capsule_enable": false,
        "ios_note_liquid_glass_adapter_enable": false,
        "ios_relation_following_batch_manage_adapt_liquid_glass": true,
        "ios_relation_vc_adapt_liquid_glass": true,
        "ios_social_liquid_glass_disable_glass_navbar_button": false,
        "ios_social_liquid_glass_fix_create_group_uiswitch_size": true,
        "ios_social_liquid_glass_fix_transparent_keyboard": true,
        "ios_tabbar_adapt_liquid_glass": true,
        "ios_vf_duo_glass_background_style_enable": false,
        "ios_vf_duo_glass_cancel_exit_fix_enable": false,
        "ios_xyqrcode_adapt_liquid_glass": true,
        "ios_search_duo_adapt_enabled": false,
        "ios_search_pre_resizable_ui_enabled": false,
        "ios_video_feed_foldable_enable": false,
        "ios_video_detail_foldable_enable": false,
        "ios_vf_foldable_enable": false,
        "ios_live_rn_container_duo_adapt_enable": false,
        "ios_live_duo_play_control_adapt_enable": false,
        "ios_live_enable_iphone_duo_gift_opti": false,
        "ios_live_duo_landscape_gift_adapt": false,
        "ios_live_prep_close_btn_duo_size": false,
        "ios_live_prep_duo_trait_change_relayout": false,
        "ios_live_push_share_btn_duo_relayout": false,
        "ios_live_push_close_btn_left_duo": false,
        "ios_live_duo_bottom_bar_item_filter_enable": false,
        "ios_live_duo_bottom_bar_comment_width_adapt_enable": false,
        "ios_live_duo_bottom_bar_spacing_adapt_enable": false,
        "ios_live_shopping_iphone_duo_switch": false,
        "ios_live_enable_fix_top_safe_area": false,
        "ios_live_enable_fix_top_safe_area_v2": false,
        "ios_live_enable_fullscreen_status_bar": false,
        "ios_live_duo_status_bar_safe_area_inset_enable": false,
        "ios_live_duo_loop_banner_status_bar_adapt_enable": false,
        "ios_live_safe_current_window_scene": false,
    ]

    private struct XHSPaths {
        var container: String
        var json: String
        var mmkv: String
        var crc: String
    }

    private static func xhsPaths() throws -> XHSPaths {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.xhs.bundleID, appName: L("Xiaohongshu"))
        let special = container + "/" + xhsSpecialRel
        let known = special + "/c79ecfc23ec6bfdefa17a0faa8d3e7aa"
        var mmkv = known
        if !(Hotd0g.fileExists(known) && Hotd0g.fileExists(known + ".crc")) {
            if let name = Hotd0g.listDirectory(special).sorted().first(where: {
                !$0.hasSuffix(".crc") && Hotd0g.fileExists(special + "/" + $0 + ".crc")
            }) {
                mmkv = special + "/" + name
            }
        }
        return XHSPaths(container: container, json: container + "/" + xhsJSONRel,
                        mmkv: mmkv, crc: mmkv + ".crc")
    }

    static func xhsStatus() throws -> AppGlassStatus {
        let paths = try xhsPaths()
        guard let data = try Hotd0g.readOptional(paths.json),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw AppGlassError.cacheNotFound(L("Xiaohongshu")) }
        let on = (obj["ios_liquid_glass_enable"] as? NSNumber)?.boolValue ?? false
        return singleStatus(container: paths.container, isOn: on, appID: "xhs")
    }

    static func setXHSEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        guard version.majorVersion > 27
                || (version.majorVersion == 27 && version.minorVersion >= 1) else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "官方小红书液态玻璃要求 iOS 27.1 及以上，当前系统无法生效。",
                "Official Xiaohongshu Liquid Glass requires iOS 27.1 or later."))
        }
        let paths = try xhsPaths()
        guard let originalJSON = try Hotd0g.readOptional(paths.json),
              let originalKV = try Hotd0g.readOptional(paths.mmkv),
              let originalCRC = try Hotd0g.readOptional(paths.crc) else {
            throw AppGlassError.cacheNotFound(L("Xiaohongshu"))
        }
        guard var json = try JSONSerialization.jsonObject(with: originalJSON) as? [String: Any]
        else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "小红书配置 JSON 结构异常", "Xiaohongshu config JSON structure abnormal"))
        }
        var map = try AppGlassMMKV.decode(data: originalKV, crc: originalCRC)
        guard let machine = machineModel() else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "无法读取本机硬件型号", "Could not read device model"))
        }
        let jsonModels = (json[xhsModelKey] as? [Any])?.compactMap { $0 as? String } ?? []
        var kvModels: [String] = []
        if let archive = map[xhsModelKey],
           let array = try? NSKeyedUnarchiver.unarchivedObject(
            ofClasses: [NSArray.self, NSMutableArray.self, NSString.self, NSMutableString.self],
            from: archive) as? [String] {
            kvModels = array
        }
        var models: [String] = []
        var seen: Set<String> = []
        for model in jsonModels + kvModels + [machine] where seen.insert(model).inserted {
            models.append(model)
        }
        if !enabled { models.removeAll { $0 == machine } }
        guard models.count <= 64 else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "小红书机型识别名单过长", "Xiaohongshu model list too long"))
        }
        for (key, profileValue) in xhsProfile {
            let on = enabled ? profileValue : false
            json[key] = on
            map[key] = Data([on ? 1 : 0])
        }
        json[xhsModelKey] = models
        json[xhsCacheKey] = enabled
        map[xhsModelKey] = try NSKeyedArchiver.archivedData(
            withRootObject: models, requiringSecureCoding: false)
        map[xhsCacheKey] = Data([enabled ? 1 : 0])
        let outputJSON = try JSONSerialization.data(
            withJSONObject: json, options: [.sortedKeys])
        let (outputKV, outputCRC) = try AppGlassMMKV.encode(
            values: map, oldData: originalKV, oldCRC: originalCRC)
        let originals = [(paths.json, originalJSON), (paths.mmkv, originalKV),
                         (paths.crc, originalCRC)]
        if enabled {
            try snapshotFiles(appID: "xhs", container: paths.container, files: originals)
        }
        // Never lock the JSON: an immutable snapshot stops the
        // config center writing its new hash and it re-fetches
        // remote config over the MMKV switches on next launch.
        try writeVerified([(paths.json, outputJSON), (paths.mmkv, outputKV),
                           (paths.crc, outputCRC)], originals: originals)
        return try xhsStatus()
    }

    static func restoreXHS() throws -> AppGlassStatus {
        let paths = try xhsPaths()
        if try restoreSnapshot(appID: "xhs", container: paths.container) {
            return try xhsStatus()
        }
        return try setXHSEnabled(false)
    }
}
