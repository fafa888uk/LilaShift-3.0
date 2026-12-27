// SPDX-License-Identifier: GPL-3.0-only
// OTA 资源热更新引擎：规则、模板、数据库等小文件资源的索引同步、
// 校验、原子应用、回滚与恢复默认。每个资源独立目录保存
// current.json / previous.json / record.json / previous-record.json。

import Foundation

// MARK: - 资源分类

/// 可热更新的资源分类。
enum OTAResourceCategory: String, Codable, CaseIterable {
    case networkRules = "network-rules"
    case dnsTemplates = "dns-templates"
    case adRules = "ad-rules"
    case wallpapers
    case deviceDatabase = "device-database"
    case mgKeys = "mg-keys"
    case compatibility
    case tutorials
    case faq
    case announcements
    case localization
    case featureFlags = "feature-flags"
    case themes
    case diagnosticsRules = "diagnostics-rules"
    case recommendations

    /// Category display name in the selected language.
    var displayName: String {
        switch self {
        case .networkRules: return LilaCopy.localized("网络规则", "Network Rules")
        case .dnsTemplates: return LilaCopy.localized("DNS 模板", "DNS Templates")
        case .adRules: return LilaCopy.localized("广告过滤规则", "Ad-Blocking Rules")
        case .wallpapers: return LilaCopy.localized("壁纸", "Wallpapers")
        case .deviceDatabase: return LilaCopy.localized("设备数据库", "Device Database")
        case .mgKeys: return LilaCopy.localized("MG 键值库", "MG Key Database")
        case .compatibility: return LilaCopy.localized("兼容性数据", "Compatibility Data")
        case .tutorials: return LilaCopy.localized("教程", "Tutorials")
        case .faq: return LilaCopy.localized("常见问题", "FAQ")
        case .announcements: return LilaCopy.localized("公告", "Announcements")
        case .localization: return LilaCopy.localized("本地化文案", "Localization Copy")
        case .featureFlags: return LilaCopy.localized("功能开关", "Feature Flags")
        case .themes: return LilaCopy.localized("主题", "Themes")
        case .diagnosticsRules: return LilaCopy.localized("诊断规则", "Diagnostics Rules")
        case .recommendations: return LilaCopy.localized("推荐内容", "Recommendations")
        }
    }
}

// MARK: - 资源模型

/// 资源索引中的单个资源条目。
struct OTAResourceEntry: Codable, Equatable, Identifiable {
    var id: String
    var category: OTAResourceCategory
    var version: Int
    var updatedAt: String
    var fileSize: Int64
    var sha256: String
    var url: String
    var minimumClientVersion: String
}

/// 资源索引文档。
struct OTAResourceIndex: Codable, Equatable {
    var schemaVersion: Int
    var sequence: Int64
    var generatedAt: String
    var resources: [OTAResourceEntry]
}

/// 单个资源的本地同步记录。
struct OTAResourceSyncRecord: Codable, Equatable {
    var id: String
    var version: Int
    var sha256: String
    var appliedAt: String
}

// MARK: - 同步引擎

/// 资源同步引擎（actor）：下载、校验与文件替换串行执行，
/// 保证同一资源不会被并发写坏。
actor OTAResourceEngine {
    private let store: OTAStore
    private let client: OTAClient

    init(store: OTAStore, client: OTAClient) {
        self.store = store
        self.client = client
    }

    /// 某资源的专属目录。
    // Legacy resources remain in their own namespace and never become Live UI data.
    private func accepts(_ id: String) -> Bool { OTAResourceCategory(rawValue: id) != nil }

    private func directory(for id: String) -> URL {
        store.resourcesDirectory.appendingPathComponent(id, isDirectory: true)
    }

    private func currentURL(for id: String) -> URL { directory(for: id).appendingPathComponent("current.json") }
    private func previousURL(for id: String) -> URL { directory(for: id).appendingPathComponent("previous.json") }
    private func recordURL(for id: String) -> URL { directory(for: id).appendingPathComponent("record.json") }
    private func previousRecordURL(for id: String) -> URL { directory(for: id).appendingPathComponent("previous-record.json") }
    private var historyURL: URL { store.resourcesDirectory.appendingPathComponent("sync-history.json") }

    /// 读取某资源当前的同步记录，无记录或损坏时返回 nil。
    func record(for id: String) -> OTAResourceSyncRecord? {
        guard accepts(id), let data = try? Data(contentsOf: recordURL(for: id)) else { return nil }
        return try? JSONDecoder().decode(OTAResourceSyncRecord.self, from: data)
    }

    /// 某资源当前生效文件的地址；current.json 不存在时返回 nil。
    func localFileURL(for id: String) -> URL? {
        guard accepts(id) else { return nil }
        let url = currentURL(for: id)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// 判断条目是否需要更新：客户端版本低于条目要求时永不更新；
    /// 无本地记录时需要更新；版本号更高或摘要不同时需要更新。
    func needsUpdate(_ entry: OTAResourceEntry, clientVersion: OTASemanticVersion) -> Bool {
        guard entry.id == entry.category.rawValue, entry.version > 0,
              let minimum = OTASemanticVersion(entry.minimumClientVersion), clientVersion >= minimum
        else { return false }
        guard let existing = record(for: entry.id) else { return true }
        return entry.version > existing.version
    }

    /// 按索引同步全部资源：仅处理需要更新的条目，逐个下载、
    /// 校验大小与摘要后应用；单条失败不影响其他条目。
    /// 返回每条被处理条目的结果（条目、是否成功、简体中文说明）。
    func sync(index: OTAResourceIndex,
              clientVersion: OTASemanticVersion) async -> [(entry: OTAResourceEntry, success: Bool, message: String)] {
        var results: [(entry: OTAResourceEntry, success: Bool, message: String)] = []
        for entry in index.resources where needsUpdate(entry, clientVersion: clientVersion) {
            let expected = OTAConfig.baseURL.appending(path: "resources/" + entry.category.rawValue + ".json")
            guard entry.url == expected.absoluteString, let url = URL(string: entry.url),
                  (1...Int64(LiveContract.maxBytes)).contains(entry.fileSize) else {
                results.append((entry, false, LilaCopy.localized("资源地址无效", "Invalid resource URL")))
                continue
            }
            do {
                try Task.checkCancellation()
                let response = try await LiveTransport.fetch(url, limit: Int(entry.fileSize), cached: nil,
                    wifiOnly: store.wifiOnlyDownloads) { _ in }
                let data = response.data
                guard (try JSONSerialization.jsonObject(with: data)) is [String: Any] else { throw LiveFailure.invalid }
                if Int64(data.count) != entry.fileSize {
                    results.append((entry, false, LilaCopy.localized("资源大小与索引不一致", "Resource size does not match the index")))
                    continue
                }
                if OTASHA256.hexDigest(data) != entry.sha256.lowercased() {
                    results.append((entry, false, LilaCopy.localized("资源校验值不一致", "Resource checksum mismatch")))
                    continue
                }
                try apply(entry: entry, data: data)
                results.append((entry, true, LilaCopy.localized("已更新到版本 ", "Updated to version ") + "\(entry.version)"))
            } catch {
                results.append((entry, false, LilaCopy.localized("同步失败：", "Sync failed: ") + error.localizedDescription))
            }
        }
        return results
    }

    /// 应用一份已下载的资源数据（内部会再次校验摘要）：
    /// 先写临时文件，若已有 current.json 则连同其记录一并转存为 previous，
    /// 再把临时文件原子替换为 current.json，最后写新记录并追加同步历史。
    func apply(entry: OTAResourceEntry, data: Data) throws {
        guard entry.id == entry.category.rawValue, Int64(data.count) == entry.fileSize,
              OTASHA256.hexDigest(data) == entry.sha256.lowercased() else {
            throw OTAError.resourceCorrupted(LilaCopy.localized("资源 ", "Resource ") + entry.id + LilaCopy.localized(" 校验值不一致", " checksum mismatch"))
        }
        let manager = FileManager.default
        let directory = directory(for: entry.id)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw OTAError.io(LilaCopy.localized("创建资源目录失败：", "Failed to create the resource directory: ") + error.localizedDescription)
        }
        let staging = directory.appendingPathComponent("staging-\(UUID().uuidString).json")
        do {
            try data.write(to: staging, options: [.atomic])
        } catch {
            throw OTAError.io(LilaCopy.localized("写入资源临时文件失败：", "Failed to write the resource temp file: ") + error.localizedDescription)
        }
        // 旧版本转存为 previous，供回滚使用。
        let current = currentURL(for: entry.id)
        let previous = previousURL(for: entry.id)
        if manager.fileExists(atPath: current.path) {
            try? manager.removeItem(at: previous)
            do {
                try manager.moveItem(at: current, to: previous)
            } catch {
                try? manager.removeItem(at: staging)
                throw OTAError.io(LilaCopy.localized("备份旧资源失败：", "Failed to back up the old resource: ") + error.localizedDescription)
            }
            if let oldRecord = try? Data(contentsOf: recordURL(for: entry.id)) {
                try? oldRecord.write(to: previousRecordURL(for: entry.id), options: [.atomic])
            }
        }
        do {
            try manager.moveItem(at: staging, to: current)
        } catch {
            throw OTAError.io(LilaCopy.localized("替换资源文件失败：", "Failed to replace the resource file: ") + error.localizedDescription)
        }
        let record = OTAResourceSyncRecord(id: entry.id,
                                           version: entry.version,
                                           sha256: entry.sha256,
                                           appliedAt: ISO8601DateFormatter().string(from: Date()))
        try writeRecord(record, to: recordURL(for: entry.id))
        appendHistory(record)
    }

    /// 回滚某资源：把 previous.json 与其记录恢复为当前版本。
    func rollback(id: String) throws {
        guard accepts(id) else { throw LiveFailure.invalid }
        let manager = FileManager.default
        let previous = previousURL(for: id)
        guard manager.fileExists(atPath: previous.path) else {
            throw OTAError.resourceCorrupted(LilaCopy.localized("资源 ", "Resource ") + id + LilaCopy.localized(" 没有可回滚的旧版本", " has no previous version to roll back to"))
        }
        let current = currentURL(for: id)
        let temp = directory(for: id).appendingPathComponent("rollback-\(UUID().uuidString).json")
        do {
            // 先把当前文件挪走，再把旧版本移回当前，避免中间态丢失双份。
            if manager.fileExists(atPath: current.path) {
                try manager.moveItem(at: current, to: temp)
            }
            try manager.moveItem(at: previous, to: current)
            try? manager.removeItem(at: temp)
        } catch {
            throw OTAError.io(LilaCopy.localized("回滚资源失败：", "Failed to roll back the resource: ") + error.localizedDescription)
        }
        if let previousRecord = try? Data(contentsOf: previousRecordURL(for: id)) {
            try? previousRecord.write(to: recordURL(for: id), options: [.atomic])
            try? manager.removeItem(at: previousRecordURL(for: id))
        } else {
            try? manager.removeItem(at: recordURL(for: id))
        }
    }

    /// 恢复某资源的出厂默认：若应用包内 OTADefaults/<id>.json 存在，
    /// 复制为当前文件并清除同步记录；否则删除当前文件与记录，
    /// 表示回退到代码内置默认内容。
    func restoreDefault(id: String) throws {
        guard accepts(id) else { throw LiveFailure.invalid }
        let manager = FileManager.default
        let directory = directory(for: id)
        let current = currentURL(for: id)
        if let bundled = Bundle.main.url(forResource: id, withExtension: "json", subdirectory: "OTADefaults") {
            do {
                try manager.createDirectory(at: directory, withIntermediateDirectories: true)
                try? manager.removeItem(at: current)
                try manager.copyItem(at: bundled, to: current)
            } catch {
                throw OTAError.io(LilaCopy.localized("恢复默认资源失败：", "Failed to restore the default resource: ") + error.localizedDescription)
            }
        } else {
            try? manager.removeItem(at: current)
        }
        try? manager.removeItem(at: recordURL(for: id))
        try? manager.removeItem(at: previousURL(for: id))
        try? manager.removeItem(at: previousRecordURL(for: id))
    }

    /// 读取全部资源的同步历史（按应用时间顺序）。
    func history() -> [OTAResourceSyncRecord] {
        guard let data = try? Data(contentsOf: historyURL) else { return [] }
        return (try? JSONDecoder().decode([OTAResourceSyncRecord].self, from: data)) ?? []
    }

    // MARK: - 内部辅助

    private func writeRecord(_ record: OTAResourceSyncRecord, to url: URL) throws {
        do {
            let data = try JSONEncoder().encode(record)
            try data.write(to: url, options: [.atomic])
        } catch {
            throw OTAError.io(LilaCopy.localized("写入资源同步记录失败：", "Failed to write the resource sync record: ") + error.localizedDescription)
        }
    }

    /// 把一条同步记录追加到全局历史文件；失败时静默（历史仅供展示）。
    private func appendHistory(_ record: OTAResourceSyncRecord) {
        var records = history()
        records.append(record)
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: historyURL, options: [.atomic])
        }
    }
}
