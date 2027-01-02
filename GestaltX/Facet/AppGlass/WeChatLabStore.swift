// SPDX-License-Identifier: GPL-3.0-only
//
//  WeChatLabStore.swift
//  Per-feature status / enable / restore for WeChat Lab over the
//  same mmexpt cache files and token channel as App Liquid
//  Glass. Before the first write of a feature, every key's
//  original state (existence, exptId, exact item bytes, value)
//  is snapshotted per account directory; restore puts those
//  bytes back. Writes are read-back verified by
//  AppGlassStore.writeWeChatCache and rolled back on mismatch.
//  The liquid-glass feature shares its key with the App Liquid
//  Glass page, so both pages read/write the same switch.

import Foundation

struct WeChatLabFeatureStatus: Equatable, Sendable {
    var featureID: String
    /// Accounts where every key of the feature is at its on value.
    var onAccounts: Int
    var totalAccounts: Int
    var hasBackup: Bool
    var locked: Bool

    var isOn: Bool { totalAccounts > 0 && onAccounts == totalAccounts }
    var isPartial: Bool { onAccounts > 0 && onAccounts < totalAccounts }
}

enum WeChatLabStore {
    private static func backupDirectory(tag: String) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WeChatLabBackups", isDirectory: true)
            .appendingPathComponent(tag, isDirectory: true)
    }

    private static func backupURL(featureID: String, dir: String) -> URL {
        backupDirectory(tag: AppGlassStore.tag(for: dir))
            .appendingPathComponent(featureID + ".plist")
    }

    static func statuses() throws -> [String: WeChatLabFeatureStatus] {
        let dirs = try AppGlassStore.weChatExptDirectories()
        var caches: [(dir: String, cache: AppGlassStore.WeChatCacheFiles)] = []
        for dir in dirs {
            caches.append((dir, try AppGlassStore.readWeChatCache(dir: dir)))
        }
        var result: [String: WeChatLabFeatureStatus] = [:]
        for feature in WeChatLabCatalog.features {
            var on = 0
            var hasBackup = false
            var locked = false
            for (dir, cache) in caches {
                let allOn = try feature.keys.allSatisfy { entry in
                    let state = try WeChatExptEngine.state(
                        key: entry.key, keyData: cache.keyData, itemData: cache.itemData)
                    return state.exists && state.value == entry.value
                }
                if allOn { on += 1 }
                if FileManager.default.fileExists(
                    atPath: backupURL(featureID: feature.id, dir: dir).path) {
                    hasBackup = true
                }
                if AppGlassStore.weChatLocked(dir: dir) { locked = true }
            }
            result[feature.id] = WeChatLabFeatureStatus(
                featureID: feature.id, onAccounts: on,
                totalAccounts: caches.count, hasBackup: hasBackup, locked: locked)
        }
        return result
    }

    /// Snapshot every key's original state once, before first write.
    private static func snapshotIfNeeded(feature: WeChatLabFeature, dir: String,
                                         cache: AppGlassStore.WeChatCacheFiles) throws {
        let url = backupURL(featureID: feature.id, dir: dir)
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        var records: [[String: Any]] = []
        for entry in feature.keys {
            let state = try WeChatExptEngine.state(
                key: entry.key, keyData: cache.keyData, itemData: cache.itemData)
            var record: [String: Any] = ["key": entry.key, "exists": state.exists]
            if let exptId = state.exptId { record["exptId"] = exptId }
            if let itemBytes = state.itemBytes { record["itemBytes"] = itemBytes }
            if let value = state.value { record["value"] = value }
            records.append(record)
        }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["dir": dir, "keys": records], format: .binary, options: 0)
        try data.write(to: url, options: .atomic)
    }

    static func setEnabled(_ feature: WeChatLabFeature, enabled: Bool,
                           lockAfterEnable: Bool = false) throws -> WeChatLabFeatureStatus {
        var failures: [String] = []
        for dir in try AppGlassStore.weChatExptDirectories() {
            do {
                let cache = try AppGlassStore.readWeChatCache(dir: dir)
                AppGlassStore.setWeChatLocked(dir: dir, locked: false)
                var keyData = cache.keyData
                var itemData = cache.itemData
                if enabled {
                    try snapshotIfNeeded(feature: feature, dir: dir, cache: cache)
                    for entry in feature.keys {
                        let outcome = try WeChatExptEngine.write(
                            key: entry.key, value: entry.value,
                            keyData: keyData, itemData: itemData)
                        keyData = outcome.keyData
                        itemData = outcome.itemData
                    }
                } else {
                    // Turning off restores the snapshot when one
                    // exists; without a snapshot the keys are
                    // removed (they were not ours to invent).
                    let restored = try restoreOutcome(feature: feature, dir: dir,
                                                      keyData: keyData, itemData: itemData)
                    keyData = restored.keyData
                    itemData = restored.itemData
                }
                try AppGlassStore.writeWeChatCache(
                    dir: dir, cache: cache,
                    outcome: WeChatExptWriteOutcome(
                        keyData: keyData, itemData: itemData, strategy: "wechat-lab"))
                if enabled && lockAfterEnable {
                    AppGlassStore.setWeChatLocked(dir: dir, locked: true)
                }
                if !enabled {
                    try? FileManager.default.removeItem(
                        at: backupURL(featureID: feature.id, dir: dir))
                }
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        if !failures.isEmpty {
            throw WeChatLabError.message(failures.joined(separator: "\n"))
        }
        guard let status = try statuses()[feature.id] else {
            throw WeChatLabError.message(LilaCopy.localized(
                "写入后无法读取状态。", "Could not read status after writing."))
        }
        return status
    }

    /// Restore every feature that has a snapshot, across accounts.
    /// Returns how many feature/account snapshots were restored.
    static func restoreAll() throws -> Int {
        var restored = 0
        var failures: [String] = []
        for feature in WeChatLabCatalog.features {
            for dir in try AppGlassStore.weChatExptDirectories() {
                let url = backupURL(featureID: feature.id, dir: dir)
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                do {
                    let cache = try AppGlassStore.readWeChatCache(dir: dir)
                    AppGlassStore.setWeChatLocked(dir: dir, locked: false)
                    let outcome = try restoreOutcome(
                        feature: feature, dir: dir,
                        keyData: cache.keyData, itemData: cache.itemData)
                    try AppGlassStore.writeWeChatCache(dir: dir, cache: cache, outcome: outcome)
                    try? FileManager.default.removeItem(at: url)
                    restored += 1
                } catch {
                    failures.append("\(feature.titleZH): \(error.localizedDescription)")
                }
            }
        }
        if !failures.isEmpty {
            throw WeChatLabError.message(failures.joined(separator: "\n"))
        }
        return restored
    }

    private static func restoreOutcome(feature: WeChatLabFeature, dir: String,
                                       keyData: Data, itemData: Data) throws -> WeChatExptWriteOutcome {
        var keyData = keyData
        var itemData = itemData
        let url = backupURL(featureID: feature.id, dir: dir)
        var recordsByKey: [String: [String: Any]] = [:]
        if FileManager.default.fileExists(atPath: url.path) {
            // A backup that exists but cannot be parsed must
            // stop the restore, not degrade into "no key ever
            // existed": restoring from an empty reading would
            // write wrong state and leave the only copy of the
            // real backup orphaned. The file stays in place
            // for a later retry.
            guard let data = try? Data(contentsOf: url),
                  let root = try? PropertyListSerialization.propertyList(
                      from: data, options: [], format: nil) as? [String: Any],
                  let records = root["keys"] as? [[String: Any]] else {
                throw WeChatLabError.message(LilaCopy.localized(
                    "微信实验室的备份文件存在但无法解析，已停止恢复以免写错状态；备份文件已保留，可稍后重试。",
                    "The WeChat Lab backup file exists but cannot be parsed. The restore stopped so it cannot write the wrong state; the backup file was kept for a later retry."))
            }
            for record in records {
                if let key = record["key"] as? String { recordsByKey[key] = record }
            }
        }
        for entry in feature.keys {
            let record = recordsByKey[entry.key]
            let existed = record?["exists"] as? Bool ?? false
            let outcome = try WeChatExptEngine.restore(
                key: entry.key,
                exptId: existed ? record?["exptId"] as? String : nil,
                itemBytes: existed ? record?["itemBytes"] as? Data : nil,
                keyData: keyData, itemData: itemData)
            keyData = outcome.keyData
            itemData = outcome.itemData
        }
        return WeChatExptWriteOutcome(keyData: keyData, itemData: itemData,
                                      strategy: "wechat-lab-restore")
    }

    /// Currently-on feature ids, for config export.
    static func currentConfig() throws -> WeChatLabConfig {
        let all = try statuses()
        return WeChatLabConfig(enabledFeatureIDs: WeChatLabCatalog.features
            .filter { all[$0.id]?.isOn == true }.map(\.id))
    }

    /// Apply an imported config: enable listed known features.
    /// Unknown ids are returned for display, never written.
    static func applyConfig(_ config: WeChatLabConfig) throws -> [String] {
        let (known, unknown) = config.partitioned()
        var failures: [String] = []
        for feature in known {
            do { _ = try setEnabled(feature, enabled: true) }
            catch { failures.append("\(feature.titleZH): \(error.localizedDescription)") }
        }
        if !failures.isEmpty {
            throw WeChatLabError.message(failures.joined(separator: "\n"))
        }
        return unknown
    }
}
