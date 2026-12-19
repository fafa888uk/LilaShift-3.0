// SPDX-License-Identifier: GPL-3.0-only
//
//  AppGlassStore.swift
//  Cross-container file access for App Liquid Glass, reusing
//  LilaShift's existing Facet hotd0g channel (including blobswap
//  sandbox tokens consumed by Hotd0g). Nothing here adds a new
//  escape: when the channel is unavailable every operation fails
//  with the concrete grant error and the UI offers token import.
//
//  Safety rules, mirroring the Facet tools:
//  - container identity is verified from the container metadata
//    plist (MCMMetadataIdentifier) or, for WeChat only, its marker
//    directories; an unverified container is never written;
//  - the original state is snapshotted into this app's Documents
//    before the first write, and restore puts that exact state
//    back (never a whole-file overwrite of a live config that may
//    have changed since, except the QQ preference keys we own);
//  - writes are verified by read-back; a mismatch rolls back;
//  - WeChat's cache lock (UF_IMMUTABLE) is opt-in, default off:
//    locking can make WeChat fail to open the cache and ignore
//    the switch. Disable/restore always unlock.
//

import Foundation

enum AppGlassError: LocalizedError {
    case containerNotFound(String)
    case cacheNotFound(String)
    case noAccountKey(String)
    case noBackup(String)
    case verificationFailed(String)
    case underlying(String)

    var errorDescription: String? {
        switch self {
        case .containerNotFound(let app):
            return L("Could not find the data container for") + " " + app + ". "
                + L("Make sure the app is installed and has been opened and signed in at least once.")
        case .cacheNotFound(let app):
            return L("Could not find the experiment cache for") + " " + app + ". "
                + L("Open the app, sign in, fully quit it, then try again.")
        case .noAccountKey(let app):
            return L("No signed-in account switch was found for") + " " + app + ". "
                + L("Open the app, sign in, fully quit it, then try again.")
        case .noBackup(let app):
            return L("No original-state backup exists for") + " " + app + "."
        case .verificationFailed(let detail):
            return L("Read-back verification failed; the original files were restored.") + " " + detail
        case .underlying(let detail):
            return detail
        }
    }
}

struct AppGlassAccountStatus: Identifiable, Equatable, Sendable {
    /// Opaque per-account tag (hash of the cache directory), never
    /// the raw account identifier.
    let id: String
    let isOn: Bool
    let value: String?
    let locked: Bool
    let hasBackup: Bool
}

struct AppGlassStatus: Equatable, Sendable {
    var accounts: [AppGlassAccountStatus]
    var anyOn: Bool { accounts.contains { $0.isOn } }
}

enum AppGlassStore {
    private static let containersRoot = "/private/var/mobile/Containers/Data/Application"

    // MARK: - Container discovery

    /// All data containers whose metadata identifies them as
    /// `bundleID`. Grants the Containers root through hotd0g first;
    /// a blobswap token covering that path satisfies the grant.
    static func containers(for bundleID: String) throws -> [String] {
        Hotd0g.consumeSavedTokens()
        do {
            try Hotd0g.grant(containersRoot)
        } catch {
            // Token coverage / unsandboxed builds may still list.
            if !Hotd0g.hasTokenCoverage(for: containersRoot) && !Hotd0g.isUnsandboxed {
                throw AppGlassError.underlying(error.localizedDescription)
            }
        }
        var found: [String] = []
        for entry in Hotd0g.listDirectory(containersRoot) {
            let container = containersRoot + "/" + entry
            if metadataIdentifier(of: container) == bundleID {
                found.append(container)
            } else if bundleID == AppGlassCatalog.wechat.bundleID,
                      metadataIdentifier(of: container) == nil,
                      isWeChatMarkerContainer(container) {
                // Metadata of other apps' containers is sometimes
                // unreadable even when listing works; WeChat's own
                // marker directories identify it (same fallback the
                // upstream tools use). Only WeChat gets this path,
                // and the mmexpt structure is re-verified before
                // any write.
                found.append(container)
            }
        }
        return found.sorted()
    }

    private static func metadataIdentifier(of container: String) -> String? {
        for name in [".com.apple.mobile_container_manager.metadata.plist",
                     "com.apple.mobile_container_manager.metadata.plist"] {
            guard let data = (try? Hotd0g.readOptional(container + "/" + name)) ?? nil,
                  let plist = try? PropertyListSerialization.propertyList(
                    from: data, options: [], format: nil) as? [String: Any],
                  let id = plist["MCMMetadataIdentifier"] as? String,
                  !id.isEmpty else { continue }
            return id
        }
        return nil
    }

    private static func isWeChatMarkerContainer(_ container: String) -> Bool {
        Hotd0g.fileExists(container + "/Library/WechatPrivate")
            || Hotd0g.fileExists(container + "/Documents/mmdatastorage")
    }

    // MARK: - Backup location (this app's Documents)

    private static func backupDirectory(appID: String, tag: String) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AppGlassBackups")
            .appendingPathComponent(appID)
            .appendingPathComponent(tag)
    }

    /// Stable opaque tag for a cache directory / container path.
    static func tag(for path: String) -> String {
        // FNV-1a; only used to name backup folders, not for security.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in path.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(format: "%012llx", hash & 0xFFFF_FFFF_FFFF)
    }

    // MARK: - WeChat

    /// mmexpt directories across all WeChat containers/accounts.
    static func weChatExptDirectories() throws -> [String] {
        let containers = try containers(for: AppGlassCatalog.wechat.bundleID)
        guard !containers.isEmpty else {
            throw AppGlassError.containerNotFound(L("WeChat"))
        }
        var dirs: [String] = []
        for container in containers {
            for base in ["Library/WechatPrivate", "Library/Caches"] {
                let root = container + "/" + base
                for account in Hotd0g.listDirectory(root) {
                    let dir = root + "/" + account + "/mmexpt"
                    if Hotd0g.fileExists(dir + "/" + WeChatExptEngine.keyCacheName)
                        || Hotd0g.fileExists(dir + "/" + WeChatExptEngine.fallbackKeyCacheName) {
                        dirs.append(dir)
                    }
                }
            }
        }
        let unique = Array(Set(dirs)).sorted()
        guard !unique.isEmpty else {
            throw AppGlassError.cacheNotFound(L("WeChat"))
        }
        return unique
    }

    private struct WeChatCacheFiles {
        var keyPath: String
        var itemPath: String
        var keyData: Data
        var itemData: Data
    }

    private static func readWeChatCache(dir: String) throws -> WeChatCacheFiles {
        for (keyName, itemName) in [
            (WeChatExptEngine.keyCacheName, WeChatExptEngine.itemCacheName),
            (WeChatExptEngine.fallbackKeyCacheName, WeChatExptEngine.fallbackItemCacheName),
        ] {
            let keyPath = dir + "/" + keyName
            let itemPath = dir + "/" + itemName
            if let keyData = try Hotd0g.readOptional(keyPath),
               let itemData = try Hotd0g.readOptional(itemPath) {
                return WeChatCacheFiles(keyPath: keyPath, itemPath: itemPath,
                                        keyData: keyData, itemData: itemData)
            }
        }
        throw AppGlassError.cacheNotFound(L("WeChat"))
    }

    private static func weChatLocked(dir: String) -> Bool {
        [WeChatExptEngine.keyCacheName, WeChatExptEngine.itemCacheName]
            .contains { Hotd0g.isLocked(dir + "/" + $0) == true }
    }

    private static func setWeChatLocked(dir: String, locked: Bool) {
        for name in [WeChatExptEngine.keyCacheName, WeChatExptEngine.itemCacheName,
                     WeChatExptEngine.fallbackKeyCacheName,
                     WeChatExptEngine.fallbackItemCacheName] {
            let path = dir + "/" + name
            if Hotd0g.fileExists(path) {
                try? Hotd0g.setLocked(path, locked)
            }
        }
    }

    static func weChatStatus() throws -> AppGlassStatus {
        var accounts: [AppGlassAccountStatus] = []
        for dir in try weChatExptDirectories() {
            let cache = try readWeChatCache(dir: dir)
            let state = try WeChatExptEngine.state(
                key: WeChatExptEngine.liquidGlassKey,
                keyData: cache.keyData, itemData: cache.itemData)
            let backup = backupDirectory(appID: "wechat", tag: tag(for: dir))
                .appendingPathComponent("state.plist")
            accounts.append(AppGlassAccountStatus(
                id: tag(for: dir), isOn: state.isOn, value: state.value,
                locked: weChatLocked(dir: dir),
                hasBackup: FileManager.default.fileExists(atPath: backup.path)))
        }
        return AppGlassStatus(accounts: accounts)
    }

    /// Snapshot the pre-edit state once; later enables keep the
    /// first snapshot so restore returns to the true original.
    private static func snapshotWeChatIfNeeded(dir: String, cache: WeChatCacheFiles) throws {
        let folder = backupDirectory(appID: "wechat", tag: tag(for: dir))
        let stateURL = folder.appendingPathComponent("state.plist")
        guard !FileManager.default.fileExists(atPath: stateURL.path) else { return }
        let state = try WeChatExptEngine.state(
            key: WeChatExptEngine.liquidGlassKey,
            keyData: cache.keyData, itemData: cache.itemData)
        var record: [String: Any] = ["exists": state.exists, "dir": dir]
        if let exptId = state.exptId { record["exptId"] = exptId }
        if let itemBytes = state.itemBytes { record["itemBytes"] = itemBytes }
        if let value = state.value { record["value"] = value }
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(
            fromPropertyList: record, format: .binary, options: 0)
        try data.write(to: stateURL, options: .atomic)
        // Full-file copies as a second line of defence.
        try cache.keyData.write(
            to: folder.appendingPathComponent(WeChatExptEngine.keyCacheName),
            options: .atomic)
        try cache.itemData.write(
            to: folder.appendingPathComponent(WeChatExptEngine.itemCacheName),
            options: .atomic)
    }

    /// Write both cache files (item first, so the key table never
    /// points at a missing item), verify by read-back, roll back on
    /// any mismatch.
    private static func writeWeChatCache(dir: String, cache: WeChatCacheFiles,
                                         outcome: WeChatExptWriteOutcome) throws {
        do {
            try Hotd0g.write(cache.itemPath, outcome.itemData)
            guard try Hotd0g.readOptional(cache.itemPath) == outcome.itemData else {
                throw AppGlassError.verificationFailed(WeChatExptEngine.itemCacheName)
            }
            try Hotd0g.write(cache.keyPath, outcome.keyData)
            guard try Hotd0g.readOptional(cache.keyPath) == outcome.keyData else {
                throw AppGlassError.verificationFailed(WeChatExptEngine.keyCacheName)
            }
        } catch {
            try? Hotd0g.write(cache.keyPath, cache.keyData)
            try? Hotd0g.write(cache.itemPath, cache.itemData)
            throw error
        }
    }

    static func setWeChatEnabled(_ enabled: Bool, lockAfterEnable: Bool = false) throws -> AppGlassStatus {
        var failures: [String] = []
        for dir in try weChatExptDirectories() {
            do {
                let cache = try readWeChatCache(dir: dir)
                if enabled {
                    try snapshotWeChatIfNeeded(dir: dir, cache: cache)
                    setWeChatLocked(dir: dir, locked: false)
                    let outcome = try WeChatExptEngine.write(
                        key: WeChatExptEngine.liquidGlassKey, value: "1",
                        keyData: cache.keyData, itemData: cache.itemData)
                    try writeWeChatCache(dir: dir, cache: cache, outcome: outcome)
                    // Locking is opt-in (default off): an immutable
                    // cache can make WeChat fail to open it and
                    // ignore the switch. Only lock when asked.
                    if lockAfterEnable {
                        setWeChatLocked(dir: dir, locked: true)
                    }
                } else {
                    try restoreWeChat(dir: dir, cache: cache, removeSnapshot: true)
                }
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        if !failures.isEmpty {
            throw AppGlassError.underlying(failures.joined(separator: "\n"))
        }
        return try weChatStatus()
    }

    static func restoreWeChat() throws -> AppGlassStatus {
        var restored = 0
        var failures: [String] = []
        for dir in try weChatExptDirectories() {
            let stateURL = backupDirectory(appID: "wechat", tag: tag(for: dir))
                .appendingPathComponent("state.plist")
            guard FileManager.default.fileExists(atPath: stateURL.path) else { continue }
            do {
                let cache = try readWeChatCache(dir: dir)
                try restoreWeChat(dir: dir, cache: cache, removeSnapshot: true)
                restored += 1
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        if restored == 0 && failures.isEmpty {
            throw AppGlassError.noBackup(L("WeChat"))
        }
        if !failures.isEmpty {
            throw AppGlassError.underlying(failures.joined(separator: "\n"))
        }
        return try weChatStatus()
    }

    private static func restoreWeChat(dir: String, cache: WeChatCacheFiles,
                                      removeSnapshot: Bool) throws {
        setWeChatLocked(dir: dir, locked: false)
        let folder = backupDirectory(appID: "wechat", tag: tag(for: dir))
        let stateURL = folder.appendingPathComponent("state.plist")
        let outcome: WeChatExptWriteOutcome
        if let data = try? Data(contentsOf: stateURL),
           let record = try? PropertyListSerialization.propertyList(
               from: data, options: [], format: nil) as? [String: Any] {
            let existed = record["exists"] as? Bool ?? false
            if existed, let itemBytes = record["itemBytes"] as? Data,
               let exptId = record["exptId"] as? String {
                outcome = try WeChatExptEngine.restore(
                    key: WeChatExptEngine.liquidGlassKey, exptId: exptId,
                    itemBytes: itemBytes, keyData: cache.keyData, itemData: cache.itemData)
            } else if !existed {
                outcome = try WeChatExptEngine.restore(
                    key: WeChatExptEngine.liquidGlassKey, exptId: nil,
                    itemBytes: nil, keyData: cache.keyData, itemData: cache.itemData)
            } else {
                outcome = try WeChatExptEngine.write(
                    key: WeChatExptEngine.liquidGlassKey, value: "0",
                    keyData: cache.keyData, itemData: cache.itemData)
            }
        } else {
            // No snapshot: turning off means removing a synthetic
            // key we may have created, or writing "0" over a
            // server-issued one.
            let state = try WeChatExptEngine.state(
                key: WeChatExptEngine.liquidGlassKey,
                keyData: cache.keyData, itemData: cache.itemData)
            if !state.exists {
                setWeChatLocked(dir: dir, locked: false)
                return
            }
            if let exptId = state.exptId, let numeric = UInt32(exptId),
               numeric >= WeChatExptEngine.syntheticExptIdBase {
                outcome = try WeChatExptEngine.restore(
                    key: WeChatExptEngine.liquidGlassKey, exptId: nil,
                    itemBytes: nil, keyData: cache.keyData, itemData: cache.itemData)
            } else {
                outcome = try WeChatExptEngine.write(
                    key: WeChatExptEngine.liquidGlassKey, value: "0",
                    keyData: cache.keyData, itemData: cache.itemData)
            }
        }
        try writeWeChatCache(dir: dir, cache: cache, outcome: outcome)
        setWeChatLocked(dir: dir, locked: false)
        if removeSnapshot {
            try? FileManager.default.removeItem(at: stateURL)
        }
    }

    // MARK: - QQ (preference plist)

    private static let qqKeyPrefix = "qq_liquid_glass_enabled_"

    private struct QQPlist {
        var container: String
        var path: String
        var data: Data
        var dict: [String: Any]
        var accountKeys: [String] {
            dict.keys.filter { $0.hasPrefix(qqKeyPrefix) }.sorted()
        }
    }

    private static func readQQ() throws -> [QQPlist] {
        let containers = try containers(for: AppGlassCatalog.qq.bundleID)
        guard !containers.isEmpty else {
            throw AppGlassError.containerNotFound("QQ")
        }
        var result: [QQPlist] = []
        for container in containers {
            let path = container + "/Library/Preferences/com.tencent.mqq.plist"
            guard let data = try Hotd0g.readOptional(path),
                  let dict = try? PropertyListSerialization.propertyList(
                      from: data, options: [], format: nil) as? [String: Any]
            else { continue }
            result.append(QQPlist(container: container, path: path,
                                  data: data, dict: dict))
        }
        guard !result.isEmpty else {
            throw AppGlassError.cacheNotFound("QQ")
        }
        return result
    }

    static func qqStatus() throws -> AppGlassStatus {
        var accounts: [AppGlassAccountStatus] = []
        for plist in try readQQ() {
            let backup = backupDirectory(appID: "qq", tag: tag(for: plist.container))
                .appendingPathComponent("state.plist")
            let hasBackup = FileManager.default.fileExists(atPath: backup.path)
            if plist.accountKeys.isEmpty {
                accounts.append(AppGlassAccountStatus(
                    id: tag(for: plist.container), isOn: false, value: nil,
                    locked: false, hasBackup: hasBackup))
            }
            for key in plist.accountKeys {
                let on = (plist.dict[key] as? NSNumber)?.boolValue ?? false
                accounts.append(AppGlassAccountStatus(
                    id: tag(for: plist.container + key), isOn: on,
                    value: on ? "1" : "0", locked: false, hasBackup: hasBackup))
            }
        }
        return AppGlassStatus(accounts: accounts)
    }

    static func setQQEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        var changed = 0
        for var plist in try readQQ() {
            guard !plist.accountKeys.isEmpty else { continue }
            // Snapshot original values once, before the first write.
            let folder = backupDirectory(appID: "qq", tag: tag(for: plist.container))
            let stateURL = folder.appendingPathComponent("state.plist")
            if !FileManager.default.fileExists(atPath: stateURL.path) {
                var record: [String: Any] = [:]
                for key in plist.accountKeys {
                    record[key] = plist.dict[key] ?? NSNull()
                }
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true)
                let data = try PropertyListSerialization.data(
                    fromPropertyList: record, format: .binary, options: 0)
                try data.write(to: stateURL, options: .atomic)
            }
            for key in plist.accountKeys {
                plist.dict[key] = NSNumber(value: enabled)
            }
            try writeQQ(plist)
            changed += 1
        }
        guard changed > 0 else { throw AppGlassError.noAccountKey("QQ") }
        return try qqStatus()
    }

    static func restoreQQ() throws -> AppGlassStatus {
        var restored = 0
        for var plist in try readQQ() {
            let stateURL = backupDirectory(appID: "qq", tag: tag(for: plist.container))
                .appendingPathComponent("state.plist")
            guard let data = try? Data(contentsOf: stateURL),
                  let record = try? PropertyListSerialization.propertyList(
                      from: data, options: [], format: nil) as? [String: Any]
            else { continue }
            for (key, value) in record {
                if value is NSNull {
                    plist.dict.removeValue(forKey: key)
                } else {
                    plist.dict[key] = value
                }
            }
            try writeQQ(plist)
            try? FileManager.default.removeItem(at: stateURL)
            restored += 1
        }
        guard restored > 0 else { throw AppGlassError.noBackup("QQ") }
        return try qqStatus()
    }

    private static func writeQQ(_ plist: QQPlist) throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: plist.dict, format: .binary, options: 0)
        do {
            try Hotd0g.write(plist.path, data)
            guard try Hotd0g.readOptional(plist.path) == data else {
                throw AppGlassError.verificationFailed("com.tencent.mqq.plist")
            }
        } catch {
            try? Hotd0g.write(plist.path, plist.data)
            throw error
        }
    }

    // MARK: - Douyin probe (read-only)

    /// Read-only probe for Douyin Liquid Glass. Upstream writers
    /// cover TikTok (com.zhiliaoapp.musically), not Douyin, so no
    /// key is written until this probe confirms the storage and
    /// key names on a real device. Reports what exists and which
    /// glass-related strings are present; never writes.
    static func probeDouyin() throws -> String {
        let containers = try containers(for: AppGlassCatalog.douyin.bundleID)
        guard !containers.isEmpty else {
            throw AppGlassError.containerNotFound(L("Douyin"))
        }
        var lines: [String] = []
        for container in containers {
            let storage = container + "/Library/AWEStorage"
            lines.append("container: " + (container.split(separator: "/").last.map(String.init) ?? container))
            let names = Hotd0g.listDirectory(storage)
            lines.append(names.isEmpty
                ? "Library/AWEStorage: not readable / empty"
                : "Library/AWEStorage: " + names.prefix(20).joined(separator: ", "))
            let dbPath = storage + "/UnifyStorage.sqlite"
            if let data = try Hotd0g.readOptional(dbPath) {
                lines.append("UnifyStorage.sqlite: \(data.count) bytes")
                let text = String(decoding: data, as: UTF8.self).lowercased()
                for needle in ["liquid_glass", "liquidglass", "glass_tab", "ios26", "redesign"] {
                    lines.append("\(needle): " + (text.contains(needle) ? "found" : "absent"))
                }
            } else {
                lines.append("UnifyStorage.sqlite: not found")
            }
        }
        return lines.joined(separator: "\n")
    }
}
