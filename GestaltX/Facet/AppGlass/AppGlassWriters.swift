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
import os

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

    /// An MMKV store written with a crypt key carries a random
    /// AES IV in the meta file (bytes 12..<28 of the .crc sidecar,
    /// between the sequence counter and the payload size); a plain
    /// store leaves that field zeroed. Encrypted payloads cannot be
    /// safely rewritten, so they are detected and refused outright
    /// instead of failing later as a generic parse error.
    static func isEncrypted(crc: Data) -> Bool {
        guard crc.count >= 28 else { return false }
        return crc[12..<28].contains { $0 != 0 }
    }

    /// Decode an MMKV v3 store. Throws on any inconsistency
    /// (version, size, CRC, structure) instead of guessing.
    static func decode(data: Data, crc: Data) throws -> [String: Data] {
        func fail(_ text: String) -> AppGlassError { .underlying(text) }
        guard data.count >= 8, data.count <= 32 * 1024 * 1024,
              crc.count >= 112, crc.count <= 65_536 else {
            throw fail(LilaCopy.localized("MMKV 文件大小不受支持", "Unsupported MMKV file size"))
        }
        guard !isEncrypted(crc: crc) else {
            throw fail(LilaCopy.localized(
                "MMKV 已加密，拒绝修改（加密格式无法安全改写）",
                "MMKV store is encrypted; refusing to modify an encrypted store"))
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

    /// Read one file's snapshot bytes WITHOUT consuming the
    /// snapshot (restoreSnapshot deletes the manifest). Used by
    /// writers that need a single recorded field — e.g. the
    /// Bilibili prod_version un-pin on disable — while leaving
    /// the full restore available afterwards.
    static func snapshotPeek(appID: String, container: String, path: String) -> Data? {
        let folder = backupDirectory(appID: appID, tag: tag(for: container))
        let manifest = folder.appendingPathComponent("manifest.plist")
        guard let data = try? Data(contentsOf: manifest),
              let record = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: String],
              let name = record.first(where: { $0.value == path })?.key
        else { return nil }
        return try? Data(contentsOf: folder.appendingPathComponent(name))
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
            throw rollbackOutcomeError(error, originals: originals, context: "writeVerified")
        }
    }

    /// The note appended to an error when its compensating
    /// rollback could not be confirmed (audit P2-15).
    static var rollbackUnconfirmedNote: String {
        LilaCopy.localized(
            "回滚未确认：原文件可能未完全恢复，文件可能处于中间状态。请重新打开目标应用检查，或在本页执行「恢复」。",
            "Rollback unconfirmed: the original files may not have been fully restored and may be in an intermediate state. Reopen the target app to check, or run Restore on this page.")
    }

    /// Write originals back after a failed apply, returning
    /// whether every file landed. A rollback write that fails
    /// is logged with its context (audit P2-15): the target
    /// file may be left in an intermediate state, which must
    /// never stay silent.
    @discardableResult
    static func rollbackOriginals(_ originals: [(String, Data)], context: String) -> Bool {
        var allLanded = true
        for (path, bytes) in originals {
            do {
                try Hotd0g.write(path, bytes)
                // A rollback counts as landed only when the
                // bytes read back match the originals — the
                // same standard restoreSnapshot holds itself
                // to. A write call that returns while the file
                // holds something else is not a rollback.
                guard try Hotd0g.readOptional(path) == bytes else {
                    allLanded = false
                    LilaLog.io.error("appglass rollback read-back mismatch context=\(context, privacy: .public) path=\(path, privacy: .public)")
                    continue
                }
            } catch {
                allLanded = false
                LilaLog.io.error("appglass rollback failed context=\(context, privacy: .public) error=\(error.localizedDescription, privacy: .public)")
            }
        }
        return allLanded
    }

    /// The error to throw for a failed operation whose rollback
    /// was attempted: the original error when the rollback
    /// landed; otherwise an error whose text keeps the original
    /// reason and adds the unconfirmed-rollback note.
    static func rollbackOutcomeError(_ error: Error, originals: [(String, Data)],
                                     context: String) -> Error {
        guard !rollbackOriginals(originals, context: context) else { return error }
        return AppGlassError.underlying(
            error.localizedDescription + "\n" + rollbackUnconfirmedNote)
    }

    /// The error for a read-back verification failure: the
    /// standard verification error when the rollback landed;
    /// when it did not, a text that does NOT claim the
    /// originals were restored.
    static func verificationError(detail: String, originals: [(String, Data)],
                                  context: String) -> Error {
        guard !rollbackOriginals(originals, context: context) else {
            return AppGlassError.verificationFailed(detail)
        }
        return AppGlassError.underlying(LilaCopy.localized(
            "回读校验不一致，且\(rollbackUnconfirmedNote)（\(detail)）",
            "Read-back verification did not match, and the rollback is unconfirmed: the original files may not have been fully restored and may be in an intermediate state (\(detail)). Reopen the target app to check, or run Restore on this page."))
    }

    static func singleStatus(container: String, isOn: Bool, appID: String,
                             stateNote: String? = nil) -> AppGlassStatus {
        AppGlassStatus(accounts: [AppGlassAccountStatus(
            id: tag(for: container), isOn: isOn, value: isOn ? "1" : "0",
            locked: false, hasBackup: hasSnapshot(appID: appID, container: container),
            stateNote: stateNote)])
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
        // Taobao badge fix (formal 60000030, device-verified):
        // under the upstream key set the message badge renders as
        // a blank white disc, displaced from the message tab.
        // 60000033 narrows the deviation from upstream to ONE key
        // — the preserved container stays "false" (it owns the
        // badge fix, isolated by the 60000031 single-key build),
        // while the stacked layout returns to the stock "true"
        // (the both-false 60000030 set left the selected home
        // tab's icon unrendered). The OFF set keeps the stock
        // values untouched.
        ["DeprecatedSystemTabV2": "false",
         "enableFoldableCustomTabBar": "false",
         "enableIPadCustomTabBar": "false",
         "enableLiquidGlassOverlayTouchPriority": "true",
         "enablePreserveSystemTabbarContainer": "false",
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
        // Some pairs unreadable: the state comes from the
        // readable subset only and must say so (60000026)
        // instead of presenting a partial census as complete.
        let note = valid < pairs.count
            ? LilaCopy.localized(
                "共 \(pairs.count) 份配置，只读到 \(valid) 份，状态可能不完整。",
                "\(valid) of \(pairs.count) configs could be read; the state may be incomplete.")
            : nil
        return singleStatus(container: container, isOn: enabled,
                            appID: "taobao", stateNote: note)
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

    /// Parameterised by target (2026-12-26, checklist items 5/6):
    /// the domestic and international editions share the
    /// dd_core_data write path but are separate catalog entries
    /// with separate containers, snapshots and acceptance.
    private static func biliContext(bundleID: String, appName: String)
        throws -> (String, String, Data) {
        let container = try firstContainer(bundleID: bundleID, appName: appName)
        let path = container + "/Library/Preferences/dd_core_data.plist"
        guard let data = try Hotd0g.readOptional(path) else {
            throw AppGlassError.cacheNotFound(appName)
        }
        return (container, path, data)
    }

    private static func biliStatus(appID: String, bundleID: String,
                                   appName: String) throws -> AppGlassStatus {
        let (container, _, data) = try biliContext(bundleID: bundleID, appName: appName)
        guard let model = machineModel() else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "无法读取机型", "Could not read device model"))
        }
        let state = biliState(data, model: model)
        guard state.0 else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "dd_core_data.plist 缺少 prod_data", "dd_core_data.plist missing prod_data"))
        }
        return singleStatus(container: container, isOn: state.1 && state.2, appID: appID)
    }

    static func bilibiliStatus() throws -> AppGlassStatus {
        try biliStatus(appID: "bilibili", bundleID: AppGlassCatalog.bilibili.bundleID,
                       appName: L("Bilibili"))
    }

    static func bilibiliIntlStatus() throws -> AppGlassStatus {
        try biliStatus(appID: "bilibiliIntl",
                       bundleID: AppGlassCatalog.bilibiliIntl.bundleID,
                       appName: L("Bilibili International"))
    }

    private static func setBiliEnabled(_ enabled: Bool, appID: String,
                                       bundleID: String, appName: String)
        throws -> AppGlassStatus {
        let (container, path, original) = try biliContext(bundleID: bundleID, appName: appName)
        guard let model = machineModel() else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "无法读取机型", "Could not read device model"))
        }
        if enabled {
            try snapshotFiles(appID: appID, container: container,
                              files: [(path, original)])
        }
        guard let prod = biliReadProd(original) else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "dd_core_data.plist 结构不兼容", "dd_core_data.plist structure incompatible"))
        }
        // GA duplicate-entry rejection (checklist item 5): a
        // prod list carrying the same managed key twice has no
        // unambiguous write target — refuse instead of patching
        // the first match and leaving a stale twin behind.
        for key in [biliEnabledKey, biliModelsKey] {
            let occurrences = prod.list.filter {
                ($0 as? NSDictionary)?["n"] as? String == key
            }.count
            guard occurrences <= 1 else {
                throw AppGlassError.underlying(LilaCopy.localized(
                    "prod_data 存在重复条目（\(key)），已拒绝写入",
                    "prod_data has duplicate entries (\(key)); write refused"))
            }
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
            // prod_version residue fix (checklist item 5):
            // enabling pinned prod_version / json v to 999999 and
            // disabling used to leave the pin behind forever.
            // When a first-write snapshot exists, put the version
            // fields back to the snapshot's values; without one
            // the original version is unknowable and the pin is
            // left (the snapshot-based Restore still covers it).
            if let snapshot = snapshotPeek(appID: appID, container: container, path: path),
               let originalProd = biliReadProd(snapshot) {
                if let version = originalProd.plist["prod_version"] {
                    prod.plist["prod_version"] = version
                } else {
                    prod.plist.removeObject(forKey: "prod_version")
                }
                if let v = originalProd.json["v"] {
                    prod.json["v"] = v
                } else {
                    prod.json.removeObject(forKey: "v")
                }
            }
        }
        prod.json["list"] = prod.list
        let jsonData = try JSONSerialization.data(withJSONObject: prod.json)
        prod.plist["prod_data"] = String(decoding: jsonData, as: UTF8.self)
        let out = try PropertyListSerialization.data(
            fromPropertyList: prod.plist, format: .binary, options: 0)
        try writeVerified([(path, out)], originals: [(path, original)])
        let check = biliState(out, model: model)
        guard check.0, check.1 == enabled, !enabled || check.2 else {
            throw verificationError(detail: "dd_core_data.plist",
                                    originals: [(path, original)], context: "bilibili")
        }
        return try biliStatus(appID: appID, bundleID: bundleID, appName: appName)
    }

    static func setBilibiliEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        try setBiliEnabled(enabled, appID: "bilibili",
                           bundleID: AppGlassCatalog.bilibili.bundleID,
                           appName: L("Bilibili"))
    }

    static func setBilibiliIntlEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        try setBiliEnabled(enabled, appID: "bilibiliIntl",
                           bundleID: AppGlassCatalog.bilibiliIntl.bundleID,
                           appName: L("Bilibili International"))
    }

    private static func restoreBili(appID: String, bundleID: String,
                                    appName: String) throws -> AppGlassStatus {
        let (container, _, _) = try biliContext(bundleID: bundleID, appName: appName)
        if try restoreSnapshot(appID: appID, container: container) {
            return try biliStatus(appID: appID, bundleID: bundleID, appName: appName)
        }
        return try setBiliEnabled(false, appID: appID, bundleID: bundleID, appName: appName)
    }

    static func restoreBilibili() throws -> AppGlassStatus {
        try restoreBili(appID: "bilibili", bundleID: AppGlassCatalog.bilibili.bundleID,
                        appName: L("Bilibili"))
    }

    static func restoreBilibiliIntl() throws -> AppGlassStatus {
        try restoreBili(appID: "bilibiliIntl",
                        bundleID: AppGlassCatalog.bilibiliIntl.bundleID,
                        appName: L("Bilibili International"))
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

    /// The boolean profile this writer applies lives in exactly
    /// one place: XHSGlassProfiles.slabBooleans (57 keys, verified
    /// key-by-key against the recorded slab profile; false entries
    /// pin known-bad adapters off). This writer used to carry a
    /// second literal copy of the table; it now goes through the
    /// shared transforms in XHSGlassProfiles so the tables cannot
    /// drift apart.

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

    // MARK: XHS upstream routing (ported GlassForSlabs writer)

    /// The ported writer (Upstream/ZBXHSStore) evaluates the
    /// real state across both stores (JSON main switch + model
    /// match, MMKV main switch + model match) instead of the
    /// legacy JSON-only read, and writes the family-prefix
    /// model match the app actually honours. It is
    /// authoritative whenever its inspection can read the
    /// config; the legacy Swift writer remains for containers
    /// it cannot reach, mirroring the QQ / Douyin routing.
    /// The toggle maps to upstream mode 1 (phone-profile):
    /// LilaShift's own profile already disabled the Duo-layout
    /// keys, so mode 1 preserves the shipped behaviour.
    private static func xhsUpstreamInspect() -> ZBResult {
        let log = NSMutableString()
        let r = ZBXHSStore.inspect(withLog: log)
        FacetLog.shared.append("[xhs-writer] inspect\n\(log)")
        return r
    }

    static func xhsStatus() throws -> AppGlassStatus {
        let r = xhsUpstreamInspect()
        if r.ok, let container = r.info["container"] as? String {
            let on = (r.info["enabled"] as? NSNumber)?.boolValue ?? false
            let canRestore = (r.info["canRestore"] as? NSNumber)?.boolValue ?? false
            let legacyBackup = singleStatus(container: container, isOn: on, appID: "xhs")
                .accounts.first?.hasBackup ?? false
            return AppGlassStatus(accounts: [AppGlassAccountStatus(
                id: tag(for: container), isOn: on, value: on ? "1" : "0",
                locked: false, hasBackup: canRestore || legacyBackup)])
        }
        return try xhsStatusLegacy()
    }

    private static func xhsStatusLegacy() throws -> AppGlassStatus {
        let paths = try xhsPaths()
        guard let data = try Hotd0g.readOptional(paths.json),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw AppGlassError.cacheNotFound(L("Xiaohongshu")) }
        let on = (obj["ios_liquid_glass_enable"] as? NSNumber)?.boolValue ?? false
        return singleStatus(container: paths.container, isOn: on, appID: "xhs")
    }

    /// Positive-detection-only encryption guard for the write
    /// paths routed through the upstream writer: when the
    /// config-center MMKV sidecar can be read from here and proves
    /// the store is encrypted, refuse with a clear message before
    /// any writer runs. When the store cannot be located from
    /// here, each writer's own format checks still apply.
    private static func xhsRefuseIfEncrypted() throws {
        guard let paths = try? xhsPaths(),
              let crc = (try? Hotd0g.readOptional(paths.crc)) ?? nil,
              AppGlassMMKV.isEncrypted(crc: crc) else { return }
        throw AppGlassError.underlying(LilaCopy.localized(
            "小红书配置已加密，拒绝修改（加密格式无法安全改写）",
            "Xiaohongshu config is encrypted; refusing to modify an encrypted store"))
    }

    static func setXHSEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        if !enabled {
            // Closing restores the recorded pre-enable state
            // exactly (baseline / snapshot bytes), never a
            // synthetic off-value rewrite: keys the server had set
            // before the user enabled glass must come back as they
            // were. restoreXHS already falls back to the off-value
            // write when no baseline or snapshot exists, and
            // restoring stays available below iOS 27.1.
            return try restoreXHS()
        }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        guard version.majorVersion > 27
                || (version.majorVersion == 27 && version.minorVersion >= 1) else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "官方小红书液态玻璃要求 iOS 27.1 及以上，当前系统无法生效。",
                "Official Xiaohongshu Liquid Glass requires iOS 27.1 or later."))
        }
        try xhsRefuseIfEncrypted()
        if xhsUpstreamInspect().ok {
            let log = NSMutableString()
            let r = ZBXHSStore.applyMode(1, log: log)
            FacetLog.shared.append("[xhs-writer] setEnabled(true)\n\(log)")
            guard r.ok else {
                throw AppGlassError.writeStageFailed(
                    app: L("Xiaohongshu"), stage: "writer",
                    detail: r.message)
            }
            return try xhsStatus()
        }
        return try setXHSEnabledLegacy(enabled)
    }

    /// Global-profile variant (checklist item 4a): mode 0 writes the
    /// 34-key global profile, mode 1 the 57-key slab profile. The
    /// version check inside the upstream writer (recent-launch
    /// verification and anti-rewrite validation, item 4b) runs before
    /// any write. The transaction journal records the first baseline
    /// and repairs an unfinished transaction before a new write.
    static func setXHSProfileMode(_ mode: Int) throws -> AppGlassStatus {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        guard version.majorVersion > 27
                || (version.majorVersion == 27 && version.minorVersion >= 1) else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "官方小红书液态玻璃要求 iOS 27.1 及以上，当前系统无法生效。",
                "Official Xiaohongshu Liquid Glass requires iOS 27.1 or later."))
        }
        try xhsRefuseIfEncrypted()
        _ = XHSTransactionStore.repairUnfinishedTransaction()
        XHSTransactionStore.beginTransaction(summary: "xhs profile mode \(mode)")
        defer { XHSTransactionStore.finishTransaction() }
        let log = NSMutableString()
        let r = ZBXHSStore.applyMode(mode, log: log)
        FacetLog.shared.append("[xhs-writer] setProfileMode(\(mode))\n\(log)")
        guard r.ok else {
            throw AppGlassError.writeStageFailed(
                app: L("Xiaohongshu"), stage: "writer",
                detail: r.message)
        }
        return try xhsStatus()
    }

    /// Plugin-marker recognition only (item 4c): reports which marker
    /// preference files exist in the container. No plugin code is
    /// loaded or executed.
    static func xhsPluginMarkers() -> [String] {
        guard let containers = try? AppGlassStore.containers(for: XHSGlassProfiles.bundleID),
              let container = containers.first else { return [] }
        return XHSPluginMarker.recognize(container: container)
    }

    private static func setXHSEnabledLegacy(_ enabled: Bool) throws -> AppGlassStatus {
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
        // The foldable check prefix-matches the device model
        // name, so the family prefix ("iPhone" / "iPad" / "iPod")
        // is the entry that matches this device and every model
        // in its family; the hardware identifier rides alongside
        // it. Both are added on enable and removed again on the
        // fallback disable. Exact marketing names are never
        // written (decided strategy in XHSGlassProfiles).
        let family = XHSGlassProfiles.familyPrefix(forMachineModel: machine)
        var additions: [String] = []
        if let family { additions.append(family) }
        additions.append(machine)
        var models: [String] = []
        var seen: Set<String> = []
        for model in jsonModels + kvModels + additions where seen.insert(model).inserted {
            models.append(model)
        }
        if !enabled { models.removeAll { additions.contains($0) } }
        guard models.count <= 64 else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "小红书机型识别名单过长", "Xiaohongshu model list too long"))
        }
        json = XHSGlassProfiles.jsonByApplying(json, enabled: enabled, models: models)
        map = try XHSGlassProfiles.kvByApplying(map, enabled: enabled, models: models)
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
        let log = NSMutableString()
        let r = ZBXHSStore.restoreLog(log)
        FacetLog.shared.append("[xhs-writer] restore\n\(log)")
        if r.ok { return try xhsStatus() }
        return try restoreXHSLegacy()
    }

    private static func restoreXHSLegacy() throws -> AppGlassStatus {
        let paths = try xhsPaths()
        if try restoreSnapshot(appID: "xhs", container: paths.container) {
            return try xhsStatus()
        }
        return try setXHSEnabledLegacy(false)
    }
}

// MARK: - Weibo (WBAB2 experiment plists)

extension AppGlassStore {
    private static let weiboCoreKeys = [
        "p_current_liquidGlass_tab_enable",
        "feature_use_liquidGlass_tab_disable",
    ]
    private static let weiboLegacyKeys = [
        "p_feed_detail_dyna_bottom_bar_glass_search_enable",
        "p_enable_feed_detail_glass_height",
    ]
    private static let weiboDictKeys = [
        "WBAB2ServerABDictionaryConfiguration",
        "WBAB2PushPlistFileName",
        "1612010_WBAB2DataRescue",
        "1612010_WBAB2DataManual",
    ]

    private struct WeiboContext {
        var container: String
        var prefs: String
        var files: [(path: String, name: String, data: Data, root: NSMutableDictionary)]
        var activeName: String
        var mainPath: String
        var mainData: Data?
    }

    private static func weiboBool(_ value: Any?) -> Bool {
        if let string = value as? String { return !string.isEmpty && (string as NSString).boolValue }
        if let number = value as? NSNumber { return number.boolValue }
        return false
    }

    private static func weiboContext() throws -> WeiboContext {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.weibo.bundleID, appName: L("Weibo"))
        let prefs = container + "/Library/Preferences"
        let mainPath = prefs + "/com.sina.weibo.plist"
        let mainData = try Hotd0g.readOptional(mainPath)
        var uid: String?
        if let mainData,
           let main = try? PropertyListSerialization.propertyList(
               from: mainData, options: [], format: nil) as? [String: Any] {
            if let string = main["WBLatestAccountUserID"] as? String, !string.isEmpty {
                uid = string
            } else if let number = main["WBLatestAccountUserID"] as? NSNumber {
                uid = number.stringValue
            }
        }
        let activeName = uid.map { "\($0)_WBAB2Configuration.plist" }
            ?? "WBAB2GlobalConfiguration.plist"
        var names = ["WBAB2GlobalConfiguration.plist"]
        for name in Hotd0g.listDirectory(prefs).sorted()
        where name.hasSuffix("_WBAB2Configuration.plist") && !names.contains(name) {
            names.append(name)
        }
        var files: [(String, String, Data, NSMutableDictionary)] = []
        for name in names {
            let path = prefs + "/" + name
            guard let data = try Hotd0g.readOptional(path) else { continue }
            guard let root = try? PropertyListSerialization.propertyList(
                from: data, options: [.mutableContainersAndLeaves], format: nil)
                as? NSMutableDictionary else {
                throw AppGlassError.unknownFormat(L("Weibo"))
            }
            for dictKey in weiboDictKeys + ["WBAB2ServerValidVersionConfiguration"] {
                if let value = root[dictKey], !(value is NSDictionary) {
                    throw AppGlassError.unknownFormat(L("Weibo"))
                }
            }
            files.append((path, name, data, root))
        }
        guard files.contains(where: { $0.1 == activeName }) else {
            throw AppGlassError.cacheNotFound(L("Weibo"))
        }
        return WeiboContext(container: container, prefs: prefs, files: files,
                            activeName: activeName, mainPath: mainPath, mainData: mainData)
    }

    private static func weiboEffective(_ context: WeiboContext, key: String) -> Bool {
        guard let file = context.files.first(where: { $0.name == context.activeName })
        else { return false }
        if let valid = file.root["WBAB2ServerValidVersionConfiguration"] as? NSDictionary,
           let version = valid[key] as? String, !version.isEmpty,
           "GC1".compare(version) == .orderedAscending {
            return false
        }
        var merged: [String: Any] = [:]
        for dictKey in weiboDictKeys {
            if let dict = file.root[dictKey] as? NSDictionary {
                for (k, v) in dict { if let k = k as? String { merged[k] = v } }
            }
        }
        return weiboBool(merged[key])
    }

    static func weiboStatus() throws -> AppGlassStatus {
        let context = try weiboContext()
        let on = weiboEffective(context, key: weiboCoreKeys[0])
            && !weiboEffective(context, key: weiboCoreKeys[1])
        let activePath = context.prefs + "/" + context.activeName
        return AppGlassStatus(accounts: [AppGlassAccountStatus(
            id: tag(for: context.container), isOn: on, value: on ? "1" : "0",
            locked: Hotd0g.isLocked(activePath) ?? false,
            hasBackup: hasSnapshot(appID: "weibo", container: context.container))])
    }

    static func setWeiboEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        let context = try weiboContext()
        var originals: [(String, Data)] = context.files.map { ($0.path, $0.data) }
        if let mainData = context.mainData { originals.append((context.mainPath, mainData)) }
        if enabled {
            try snapshotFiles(appID: "weibo", container: context.container, files: originals)
        }
        // Unlock before writing; re-lock after a successful enable
        // so Weibo does not overwrite the experiment cache on launch.
        for file in context.files { try? Hotd0g.setLocked(file.path, false) }
        var outputs: [(String, Data)] = []
        for file in context.files {
            let root = file.root
            func subDict(_ dictKey: String) -> NSMutableDictionary {
                if let dict = root[dictKey] as? NSMutableDictionary { return dict }
                let dict = NSMutableDictionary()
                root[dictKey] = dict
                return dict
            }
            let server = subDict(weiboDictKeys[0])
            let manual = subDict(weiboDictKeys[3])
            let present = weiboDictKeys.contains { dictKey in
                (root[dictKey] as? NSDictionary)?[weiboLegacyKeys[0]] != nil
                    || (root[dictKey] as? NSDictionary)?[weiboLegacyKeys[1]] != nil
            }
            for key in weiboCoreKeys {
                let value = (key == weiboCoreKeys[1]) ? (enabled ? "false" : "true")
                    : (enabled ? "true" : "false")
                server[key] = value
                manual[key] = value
            }
            if present {
                for key in weiboLegacyKeys {
                    server[key] = enabled ? "true" : "false"
                    manual[key] = enabled ? "true" : "false"
                }
            }
            if let valid = root["WBAB2ServerValidVersionConfiguration"]
                as? NSMutableDictionary {
                for key in weiboCoreKeys { valid.removeObject(forKey: key) }
            }
            outputs.append((file.path, try PropertyListSerialization.data(
                fromPropertyList: root, format: .binary, options: 0)))
        }
        // Legacy Alchemy entries in the main prefs: update only
        // entries that already exist, preserving their value type.
        if let mainData = context.mainData,
           let main = try? PropertyListSerialization.propertyList(
               from: mainData, options: [.mutableContainersAndLeaves], format: nil)
               as? NSMutableDictionary {
            var touched = false
            for key in main.allKeys.compactMap({ $0 as? String })
            where key.hasPrefix("com.mobileconfig.alchemy.session-user-") {
                guard let session = main[key] as? NSMutableDictionary,
                      let datas = session["datas"] as? NSMutableArray else { continue }
                for item in datas {
                    guard let entry = item as? NSMutableDictionary,
                          let name = entry["name"] as? String,
                          weiboCoreKeys.contains(name) else { continue }
                    let on = name == weiboCoreKeys[1] ? !enabled : enabled
                    if entry["values"] is String {
                        entry["values"] = on ? "true" : "false"
                    } else {
                        entry["values"] = NSNumber(value: on)
                    }
                    touched = true
                }
            }
            if touched {
                outputs.append((context.mainPath, try PropertyListSerialization.data(
                    fromPropertyList: main, format: .binary, options: 0)))
            }
        }
        try writeVerified(outputs, originals: originals)
        let status = try weiboStatus()
        guard status.anyOn == enabled else {
            throw verificationError(detail: "WBAB2Configuration",
                                    originals: originals, context: "weibo")
        }
        if enabled {
            for file in context.files { try? Hotd0g.setLocked(file.path, true) }
        }
        return try weiboStatus()
    }

    static func restoreWeibo() throws -> AppGlassStatus {
        let context = try weiboContext()
        for file in context.files { try? Hotd0g.setLocked(file.path, false) }
        if try restoreSnapshot(appID: "weibo", container: context.container) {
            return try weiboStatus()
        }
        return try setWeiboEnabled(false)
    }
}

// MARK: - X (TFSFeatureSwitches archive overrideConfig)

extension AppGlassStore {
    private static func xContext() throws
        -> (container: String, files: [(path: String, data: Data)],
            gatePath: String, gateData: Data?) {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.x.bundleID, appName: "X")
        let dir = container + "/Documents/com.twitter.TFSFeatureSwitches.config"
        var files: [(String, Data)] = []
        for name in Hotd0g.listDirectory(dir).sorted()
        where name.hasPrefix("app.featureswitches.4.") {
            let path = dir + "/" + name
            if let data = try Hotd0g.readOptional(path) { files.append((path, data)) }
        }
        guard !files.isEmpty else { throw AppGlassError.cacheNotFound("X") }
        let gatePath = container + "/Library/Preferences/com.atebits.Tweetie2.plist"
        return (container, files, gatePath, try Hotd0g.readOptional(gatePath))
    }

    static func xStatus() throws -> AppGlassStatus {
        let context = try xContext()
        var accounts: [AppGlassAccountStatus] = []
        for file in context.files {
            var main = ObjCBool(false)
            var companion = ObjCBool(false)
            guard GXAppGlassXArchiveState(file.data, &main, &companion) else {
                throw AppGlassError.unknownFormat("X")
            }
            let on = main.boolValue && companion.boolValue
            accounts.append(AppGlassAccountStatus(
                id: tag(for: file.path), isOn: on, value: on ? "1" : "0",
                locked: false,
                hasBackup: hasSnapshot(appID: "x", container: context.container),
                label: LilaCopy.localized("账号", "Account")))
        }
        return AppGlassStatus(accounts: accounts)
    }

    static func setXEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        let context = try xContext()
        var originals: [(String, Data)] = context.files
        if let gateData = context.gateData { originals.append((context.gatePath, gateData)) }
        var outputs: [(String, Data)] = []
        for file in context.files {
            guard let patched = GXAppGlassXPatchArchive(file.data, enabled) else {
                throw AppGlassError.unknownFormat("X")
            }
            outputs.append((file.path, patched))
        }
        // Legacy preference gate (X 12.51 and earlier); only when
        // the prefs file already exists and parses as a dictionary.
        // The highlights preference rides along (checklist item
        // 8): the archive's two highlights gates open the entry,
        // this preference is what actually turns highlights on.
        if let gateData = context.gateData,
           let gate = try? PropertyListSerialization.propertyList(
               from: gateData, options: [.mutableContainersAndLeaves], format: nil)
               as? NSMutableDictionary {
            gate["T1LiquidGlassRedesignPersistedGate"] = NSNumber(value: enabled)
            gate["LiquidGlassTabBarHighlightsEnabled"] = NSNumber(value: enabled)
            outputs.append((context.gatePath, try PropertyListSerialization.data(
                fromPropertyList: gate, format: .binary, options: 0)))
        }
        if enabled {
            try snapshotFiles(appID: "x", container: context.container, files: originals)
        }
        try writeVerified(outputs, originals: originals)
        let status = try xStatus()
        guard status.accounts.allSatisfy({ $0.isOn == enabled }) else {
            throw verificationError(detail: "TFSFeatureSwitches",
                                    originals: originals, context: "x")
        }
        return status
    }

    static func restoreX() throws -> AppGlassStatus {
        let context = try xContext()
        if try restoreSnapshot(appID: "x", container: context.container) {
            return try xStatus()
        }
        return try setXEnabled(false)
    }
}

// MARK: - WeCom (MemoryMappedKV append-only int32)

/// Pure byte codec for WeCom's MemoryMappedKV store
/// (`Documents/MMappedKV/mmkv.default` + its `.crc` sidecar).
///
/// The store is an append-only log: entries are
/// `[varint keySize][key][varint valueSize][value]` starting at
/// offset 8, later entries win, and the sidecar carries the
/// CRC32 of `data[4 ..< 4 + actualSize]` plus the actual size
/// at 0x20. Setting the switch therefore APPENDS one entry for
/// `WWKLegacyUIKitAppearanceForceEnabled` (-1 = on, 1 = off);
/// no earlier byte is ever rewritten — including entries WeCom
/// itself appended after our write — and restoring appends the
/// off value the same way instead of rolling the file back to
/// a snapshot. Kept free of file IO so the append/restore
/// invariants are unit-testable in memory.
enum AppGlassWeComKV {
    static let forceKey = "WWKLegacyUIKitAppearanceForceEnabled"
    static let onValue: Int32 = -1
    static let offValue: Int32 = 1

    struct Parsed: Equatable {
        var actualSize: Int
        var forceValue: Int32?
    }

    private static func fail() -> AppGlassError {
        .unknownFormat(L("WeCom"))
    }

    private static func u32(_ bytes: Data, _ at: Int) -> UInt32 {
        bytes.withUnsafeBytes {
            UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt32.self))
        }
    }

    private static func u64(_ bytes: Data, _ at: Int) -> UInt64 {
        bytes.withUnsafeBytes {
            UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt64.self))
        }
    }

    /// Validate the file pair and read the effective switch
    /// value (the last entry for the key wins). Throws on any
    /// inconsistency so an unrecognised store is never written.
    static func parse(data: Data, meta: Data) throws -> Parsed {
        guard data.count >= 8, data.count <= 64 * 1024 * 1024, meta.count >= 128 else {
            throw fail()
        }
        guard u32(data, 4) == 0x07FF_FFFF else { throw fail() }
        let actual = u64(meta, 0x20)
        guard actual >= 4, actual <= UInt64(data.count - 4) else { throw fail() }
        let blob = data.subdata(in: 4..<(4 + Int(actual)))
        guard AppGlassMMKV.crc32(blob) == u32(meta, 0) else { throw fail() }
        // Entries from offset 8: [varint key][key][varint value][value],
        // later entries win (append-only log).
        let bytes = [UInt8](data)
        let end = 4 + Int(actual)
        var pos = 8
        var force: Int32?
        func varint() -> UInt64? {
            var result: UInt64 = 0
            var shift = 0
            while pos < end, shift < 70 {
                let byte = bytes[pos]
                pos += 1
                if shift < 64 { result |= UInt64(byte & 0x7F) << shift }
                if byte & 0x80 == 0 { return result }
                shift += 7
            }
            return nil
        }
        var count = 0
        while pos < end {
            count += 1
            guard count <= 200_000, let keySize = varint(),
                  keySize > 0, keySize <= 8192, Int(keySize) <= end - pos,
                  let key = String(bytes: bytes[pos..<(pos + Int(keySize))],
                                   encoding: .utf8) else { throw fail() }
            pos += Int(keySize)
            guard let valueSize = varint(), valueSize <= 1_048_576,
                  Int(valueSize) <= end - pos else { throw fail() }
            if key == forceKey, valueSize > 0,
               valueSize <= 10 {
                var value: UInt64 = 0
                var shift = 0
                var ok = true
                for index in pos..<(pos + Int(valueSize)) {
                    let byte = bytes[index]
                    if shift < 64 { value |= UInt64(byte & 0x7F) << shift }
                    shift += 7
                    if byte & 0x80 == 0, index != pos + Int(valueSize) - 1 { ok = false }
                }
                if ok { force = Int32(bitPattern: UInt32(truncatingIfNeeded: value)) }
            }
            pos += Int(valueSize)
        }
        guard pos == end else { throw fail() }
        return Parsed(actualSize: Int(actual), forceValue: force)
    }

    /// Append one switch entry and return the new file pair.
    /// Every byte before the append point is copied through
    /// unchanged and the file length never grows — the entry
    /// lands in the store's preallocated tail — so this throws
    /// when the remaining capacity cannot hold it, before
    /// anything is written.
    static func appending(data: Data, meta: Data, actualSize: Int,
                          forceValue: Int32) throws -> (data: Data, meta: Data) {
        var entry = Data()
        func appendVarint(_ value: UInt32) {
            var v = value
            repeat {
                var byte = UInt8(v & 0x7F)
                v >>= 7
                if v != 0 { byte |= 0x80 }
                entry.append(byte)
            } while v != 0
        }
        let key = Data(forceKey.utf8)
        var value = Data()
        var raw: UInt32 = UInt32(bitPattern: forceValue)
        repeat {
            var byte = UInt8(raw & 0x7F)
            raw >>= 7
            if raw != 0 { byte |= 0x80 }
            value.append(byte)
        } while raw != 0
        appendVarint(UInt32(key.count))
        entry.append(key)
        appendVarint(UInt32(value.count))
        entry.append(value)
        let newActual = actualSize + entry.count
        guard 4 + newActual <= data.count else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "企业微信配置空间不足，本次未写入",
                "WeCom config has no room for the switch; nothing was written"))
        }
        var newData = data
        newData.replaceSubrange((4 + actualSize)..<(4 + newActual), with: entry)
        var newMeta = meta
        let digest = AppGlassMMKV.crc32(newData.subdata(in: 4..<(4 + newActual)))
        var digestLE = digest.littleEndian
        withUnsafeBytes(of: &digestLE) { newMeta.replaceSubrange(0..<4, with: $0) }
        var actualLE = UInt64(newActual).littleEndian
        withUnsafeBytes(of: &actualLE) { newMeta.replaceSubrange(0x20..<0x28, with: $0) }
        return (newData, newMeta)
    }
}

extension AppGlassStore {
    private struct WeComKV {
        var container: String
        var dataPath: String
        var metaPath: String
        var data: Data
        var meta: Data
        var actualSize: Int
        var forceValue: Int32?
    }

    private static func weComLoad() throws -> WeComKV {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.wecom.bundleID, appName: L("WeCom"))
        let dataPath = container + "/Documents/MMappedKV/mmkv.default"
        let metaPath = dataPath + ".crc"
        guard let data = try Hotd0g.readOptional(dataPath),
              let meta = try Hotd0g.readOptional(metaPath) else {
            throw AppGlassError.cacheNotFound(L("WeCom"))
        }
        let parsed = try AppGlassWeComKV.parse(data: data, meta: meta)
        return WeComKV(container: container, dataPath: dataPath, metaPath: metaPath,
                       data: data, meta: meta, actualSize: parsed.actualSize,
                       forceValue: parsed.forceValue)
    }

    static func weComStatus() throws -> AppGlassStatus {
        let kv = try weComLoad()
        return singleStatus(container: kv.container, isOn: kv.forceValue == -1,
                            appID: "wecom")
    }

    /// Append-only: enabling appends ForceEnabled=-1 (legacy
    /// appearance fallback off), disabling/restoring appends 1.
    /// Later entries WeCom itself appended are never overwritten.
    static func setWeComEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        let kv = try weComLoad()
        let target: Int32 = enabled ? AppGlassWeComKV.onValue : AppGlassWeComKV.offValue
        if kv.forceValue == target { return try weComStatus() }
        try snapshotFiles(appID: "wecom", container: kv.container,
                          files: [(kv.dataPath, kv.data), (kv.metaPath, kv.meta)])
        let appended = try AppGlassWeComKV.appending(
            data: kv.data, meta: kv.meta,
            actualSize: kv.actualSize, forceValue: target)
        try writeVerified([(kv.dataPath, appended.data), (kv.metaPath, appended.meta)],
                          originals: [(kv.dataPath, kv.data), (kv.metaPath, kv.meta)])
        let status = try weComStatus()
        guard status.anyOn == enabled else {
            throw verificationError(detail: "mmkv.default",
                                    originals: [(kv.dataPath, kv.data), (kv.metaPath, kv.meta)],
                                    context: "wecom")
        }
        return status
    }

    static func restoreWeCom() throws -> AppGlassStatus {
        // Append-only restore: write the off value, preserving any
        // entries WeCom appended after our snapshot.
        return try setWeComEnabled(false)
    }
}
