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

    /// 分类的简体中文显示名。
    var displayName: String {
        switch self {
        case .networkRules: return "网络规则"
        case .dnsTemplates: return "DNS 模板"
        case .adRules: return "广告过滤规则"
        case .wallpapers: return "壁纸"
        case .deviceDatabase: return "设备数据库"
        case .mgKeys: return "MG 键值库"
        case .compatibility: return "兼容性数据"
        case .tutorials: return "教程"
        case .faq: return "常见问题"
        case .announcements: return "公告"
        case .localization: return "本地化文案"
        case .featureFlags: return "功能开关"
        case .themes: return "主题"
        case .diagnosticsRules: return "诊断规则"
        case .recommendations: return "推荐内容"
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
        guard let data = try? Data(contentsOf: recordURL(for: id)) else { return nil }
        return try? JSONDecoder().decode(OTAResourceSyncRecord.self, from: data)
    }

    /// 某资源当前生效文件的地址；current.json 不存在时返回 nil。
    func localFileURL(for id: String) -> URL? {
        let url = currentURL(for: id)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// 判断条目是否需要更新：客户端版本低于条目要求时永不更新；
    /// 无本地记录时需要更新；版本号更高或摘要不同时需要更新。
    func needsUpdate(_ entry: OTAResourceEntry, clientVersion: OTASemanticVersion) -> Bool {
        if let minimum = OTASemanticVersion(entry.minimumClientVersion), clientVersion < minimum {
            return false
        }
        guard let existing = record(for: entry.id) else { return true }
        return entry.version > existing.version || entry.sha256.lowercased() != existing.sha256.lowercased()
    }

    /// 按索引同步全部资源：仅处理需要更新的条目，逐个下载、
    /// 校验大小与摘要后应用；单条失败不影响其他条目。
    /// 返回每条被处理条目的结果（条目、是否成功、简体中文说明）。
    func sync(index: OTAResourceIndex,
              clientVersion: OTASemanticVersion) async -> [(entry: OTAResourceEntry, success: Bool, message: String)] {
        var results: [(entry: OTAResourceEntry, success: Bool, message: String)] = []
        for entry in index.resources where needsUpdate(entry, clientVersion: clientVersion) {
            guard let url = URL(string: entry.url) else {
                results.append((entry, false, "资源地址无效"))
                continue
            }
            do {
                let data = try await client.fetchData(url)
                if Int64(data.count) != entry.fileSize {
                    results.append((entry, false, "资源大小与索引不一致"))
                    continue
                }
                if OTASHA256.hexDigest(data) != entry.sha256.lowercased() {
                    results.append((entry, false, "资源校验值不一致"))
                    continue
                }
                try apply(entry: entry, data: data)
                results.append((entry, true, "已更新到版本 \(entry.version)"))
            } catch {
                results.append((entry, false, "同步失败：\(error.localizedDescription)"))
            }
        }
        return results
    }

    /// 应用一份已下载的资源数据（内部会再次校验摘要）：
    /// 先写临时文件，若已有 current.json 则连同其记录一并转存为 previous，
    /// 再把临时文件原子替换为 current.json，最后写新记录并追加同步历史。
    func apply(entry: OTAResourceEntry, data: Data) throws {
        guard OTASHA256.hexDigest(data) == entry.sha256.lowercased() else {
            throw OTAError.resourceCorrupted("资源 \(entry.id) 校验值不一致")
        }
        let manager = FileManager.default
        let directory = directory(for: entry.id)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw OTAError.io("创建资源目录失败：\(error.localizedDescription)")
        }
        let staging = directory.appendingPathComponent("staging-\(UUID().uuidString).json")
        do {
            try data.write(to: staging, options: [.atomic])
        } catch {
            throw OTAError.io("写入资源临时文件失败：\(error.localizedDescription)")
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
                throw OTAError.io("备份旧资源失败：\(error.localizedDescription)")
            }
            if let oldRecord = try? Data(contentsOf: recordURL(for: entry.id)) {
                try? oldRecord.write(to: previousRecordURL(for: entry.id), options: [.atomic])
            }
        }
        do {
            try manager.moveItem(at: staging, to: current)
        } catch {
            throw OTAError.io("替换资源文件失败：\(error.localizedDescription)")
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
        let manager = FileManager.default
        let previous = previousURL(for: id)
        guard manager.fileExists(atPath: previous.path) else {
            throw OTAError.resourceCorrupted("资源 \(id) 没有可回滚的旧版本")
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
            throw OTAError.io("回滚资源失败：\(error.localizedDescription)")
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
        let manager = FileManager.default
        let directory = directory(for: id)
        let current = currentURL(for: id)
        if let bundled = Bundle.main.url(forResource: id, withExtension: "json", subdirectory: "OTADefaults") {
            do {
                try manager.createDirectory(at: directory, withIntermediateDirectories: true)
                try? manager.removeItem(at: current)
                try manager.copyItem(at: bundled, to: current)
            } catch {
                throw OTAError.io("恢复默认资源失败：\(error.localizedDescription)")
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
            throw OTAError.io("写入资源同步记录失败：\(error.localizedDescription)")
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
