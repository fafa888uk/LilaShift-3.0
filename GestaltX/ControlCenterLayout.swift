// SPDX-License-Identifier: GPL-3.0-only
//
//  ControlCenterLayout.swift
//  Control Center layout editor (line H, S-22): preview and
//  reorder the controls on each Control Center page, apply
//  named presets, and toggle legacy modules on/off. The state
//  lives in two SpringBoard-owned plists inside
//  /private/var/mobile/Library/ControlCenter:
//  ControlsIconState.plist (per-page icon lists) and
//  ModuleConfiguration.plist (legacy module identifiers).
//
//  Write discipline (the full triple, no exceptions):
//  * snapshot first — the first apply for a file stores its
//    exact original bytes in the app sandbox, kept until the
//    user restores;
//  * change detection — applying refuses when the file on disk
//    no longer matches the baseline the editor loaded;
//  * verified write — after writing, the file is read back and
//    compared byte-for-byte; a mismatch restores the baseline,
//    and a failed restore is reported as such, never hidden.
//  Restore writes the snapshot back through the same verified
//  path. Layout facts follow the plist shapes documented by
//  Samae (GPL-3.0); this is LilaShift's own implementation over
//  the existing Facet access layer. See THIRD_PARTY_NOTICES.md.
//
import Foundation

struct ControlCenterControl: Identifiable, Equatable, Sendable {
    var id: String
    var kind: String
    var size: String
}

struct ControlCenterPage: Identifiable, Equatable, Sendable {
    var id: String
    var columns: Int
    var controls: [ControlCenterControl]
}

struct ControlCenterLegacyModule: Identifiable, Equatable, Sendable {
    var id: String
    var enabled: Bool
}

enum ControlCenterLayoutError: LocalizedError, Equatable {
    case missing(String)
    case invalid(String)
    case changed
    case verification
    case recoveryFailed

    var errorDescription: String? {
        switch self {
        case .missing(let name):
            return LilaCopy.localized("读不到 \(name)。", "Could not read \(name).")
        case .invalid(let name):
            return LilaCopy.localized("\(name) 格式不受支持。", "Unsupported format in \(name).")
        case .changed:
            return LilaCopy.localized(
                "控制中心在打开编辑器后又被改动过，请重新载入再应用。",
                "Control Center changed since the editor loaded it. Reload before applying.")
        case .verification:
            return LilaCopy.localized(
                "写入后校验失败，已恢复原文件。",
                "Verification after writing failed; the prior file was restored.")
        case .recoveryFailed:
            return LilaCopy.localized(
                "写入失败且原文件恢复失败，请用「恢复备份」找回。",
                "The write failed and the prior file could not be restored. Use Restore Backup to recover.")
        }
    }
}

enum ControlCenterLayout {
    enum File: String, Sendable {
        case layout = "ControlsIconState.plist"
        case modules = "ModuleConfiguration.plist"
    }

    static let directoryPath = "/private/var/mobile/Library/ControlCenter"

    struct Snapshot<Value: Sendable>: Sendable {
        let value: Value
        let baseline: Data
        let hasBackup: Bool
    }

    // MARK: - Pure plist transforms (unit-tested)

    static func pages(in root: [String: Any]) throws -> [ControlCenterPage] {
        guard let lists = root["iconLists"] as? [[[String: Any]]],
              let ids = root["listUniqueIdentifiers"] as? [String],
              ids.count == lists.count, Set(ids).count == ids.count,
              root["listMetadata"] == nil || root["listMetadata"] is [String: Any]
        else { throw ControlCenterLayoutError.invalid(File.layout.rawValue) }
        let metadata = root["listMetadata"] as? [String: Any] ?? [:]
        return try zip(ids, lists).map { pageID, slots in
            let pageMetadata = metadata[pageID] as? [String: Any]
            let columns = min(8, max(2, pageMetadata?["fixedLocationsGridColumns"] as? Int ?? 4))
            var seen = Set<String>()
            let controls = try slots.map { slot in
                guard let id = slot["displayIdentifier"] as? String,
                      !id.isEmpty, seen.insert(id).inserted
                else { throw ControlCenterLayoutError.invalid(File.layout.rawValue) }
                let element = (slot["elements"] as? [[String: Any]])?.first
                let kind = element?["moduleIdentifier"] as? String
                    ?? element?["controlKind"] as? String
                    ?? element?["containerBundleIdentifier"] as? String ?? ""
                return ControlCenterControl(
                    id: id, kind: kind, size: slot["gridSize"] as? String ?? "small")
            }
            return ControlCenterPage(id: pageID, columns: columns, controls: controls)
        }
    }

    /// Reorders each page's slots to `orders` (control IDs per
    /// page). The order must be a permutation of what is on the
    /// page; anything else is refused rather than guessed.
    static func reorderedLayout(_ source: Data, orders: [[String]]) throws -> Data {
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard let root = try? PropertyListSerialization.propertyList(
                from: source, options: [], format: &format) as? [String: Any]
        else { throw ControlCenterLayoutError.invalid(File.layout.rawValue) }
        var root = root
        let pages = try self.pages(in: root)
        guard let lists = root["iconLists"] as? [[[String: Any]]],
              orders.count == pages.count
        else { throw ControlCenterLayoutError.invalid(File.layout.rawValue) }
        var metadata = root["listMetadata"] as? [String: Any] ?? [:]
        root["iconLists"] = try pages.indices.map { index in
            let previous = pages[index].controls.map(\.id)
            let order = orders[index]
            guard order.count == previous.count, Set(order) == Set(previous)
            else { throw ControlCenterLayoutError.invalid(File.layout.rawValue) }
            guard previous != order else { return lists[index] }
            var positions = metadata[pages[index].id] as? [String: Any] ?? [:]
            positions["rotatedOrder"] = order
            positions["fixedLocations"] = [String: Int]()
            positions["rotatedFixedLocations"] = [String: Int]()
            metadata[pages[index].id] = positions
            let slots = Dictionary(uniqueKeysWithValues: zip(previous, lists[index]))
            return order.compactMap { slots[$0] }
        }
        root["listMetadata"] = metadata
        return try PropertyListSerialization.data(
            fromPropertyList: root, format: format, options: 0)
    }

    static func legacyModules(in root: [String: Any]) throws -> [ControlCenterLegacyModule] {
        guard let enabled = root["module-identifiers"] as? [String],
              let disabled = root["disabled-module-identifiers"] as? [String],
              let fixed = root["userenabled-fixed-module-identifiers"] as? [String]
        else { throw ControlCenterLayoutError.invalid(File.modules.rawValue) }
        let hidden = Set(disabled)
        var seen = Set<String>()
        return (enabled + fixed + disabled)
            .filter { seen.insert($0).inserted }
            .map { ControlCenterLegacyModule(id: $0, enabled: !hidden.contains($0)) }
    }

    /// Applies enabled/disabled choices to a ModuleConfiguration
    /// root, preserving the on-disk ordering conventions.
    static func applyingModules(
        _ modules: [ControlCenterLegacyModule], to source: Data
    ) throws -> Data {
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard var root = try? PropertyListSerialization.propertyList(
                from: source, options: [], format: &format) as? [String: Any]
        else { throw ControlCenterLayoutError.invalid(File.modules.rawValue) }
        let previous = try legacyModules(in: root)
        guard previous.map(\.id) == modules.map(\.id)
        else { throw ControlCenterLayoutError.invalid(File.modules.rawValue) }
        let disabledIDs = Set(modules.lazy.filter { !$0.enabled }.map(\.id))
        let existing = (root["disabled-module-identifiers"] as? [String] ?? [])
            .filter { disabledIDs.contains($0) }
        let existingIDs = Set(existing)
        root["disabled-module-identifiers"] = existing + modules.map(\.id).filter {
            disabledIDs.contains($0) && !existingIDs.contains($0)
        }
        let ordered = root["module-identifiers"] as? [String] ?? []
        let fixed = root["userenabled-fixed-module-identifiers"] as? [String] ?? []
        let listed = Set(ordered + fixed)
        root["module-identifiers"] = ordered + modules.filter {
            $0.enabled && !listed.contains($0.id)
        }.map(\.id)
        return try PropertyListSerialization.data(
            fromPropertyList: root, format: format, options: 0)
    }

    // MARK: - Presets (pure)

    /// A named ordering applied to the first page: controls
    /// named by the preset come first in preset order, the rest
    /// keep their relative order. Pure.
    static func presetOrder(
        _ controls: [ControlCenterControl], preset: [String]
    ) -> [ControlCenterControl] {
        let byID = Dictionary(uniqueKeysWithValues: controls.map { ($0.id, $0) })
        var used = Set<String>()
        var out: [ControlCenterControl] = []
        for id in preset {
            if let control = byID[id], used.insert(id).inserted { out.append(control) }
        }
        for control in controls where !used.contains(control.id) { out.append(control) }
        return out
    }

    static let presets: [(nameZH: String, nameEN: String, firstIDs: [String])] = [
        ("常用优先", "Everyday First",
         ["com.apple.control-center.flashlight", "com.apple.control-center.calculator",
          "com.apple.control-center.camera", "com.apple.control-center.timer"]),
        ("连接优先", "Connectivity First",
         ["com.apple.control-center.wifi", "com.apple.control-center.bluetooth",
          "com.apple.control-center.cellular-data", "com.apple.control-center.airplane-mode"]),
        ("媒体优先", "Media First",
         ["com.apple.control-center.music-recognition",
          "com.apple.control-center.now-playing", "com.apple.control-center.volume",
          "com.apple.control-center.brightness"]),
    ]
}

/// File access for the Control Center editor. The directory is
/// injectable so tests can run against a fixture folder; on
/// device it is the SpringBoard ControlCenter directory reached
/// through the existing access layer (direct read first, then
/// the granted read/write helpers).
final class ControlCenterLayoutStore: @unchecked Sendable {
    static let shared = ControlCenterLayoutStore()

    private let directory: URL
    private let backupDirectory: URL
    private let onDevice: Bool

    init(directory: URL = URL(fileURLWithPath: ControlCenterLayout.directoryPath,
                              isDirectory: true),
         backupDirectory: URL = ControlCenterLayoutStore.defaultBackupDirectory,
         onDevice: Bool = true) {
        self.directory = directory
        self.backupDirectory = backupDirectory
        self.onDevice = onDevice
    }

    static var defaultBackupDirectory: URL {
        (FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("ControlCenterBackups", isDirectory: true)
    }

    func layout() throws -> ControlCenterLayout.Snapshot<[ControlCenterPage]> {
        try read(.layout) { root in try ControlCenterLayout.pages(in: root) }
    }

    func modules() throws -> ControlCenterLayout.Snapshot<[ControlCenterLegacyModule]> {
        try read(.modules) { root in try ControlCenterLayout.legacyModules(in: root) }
    }

    @discardableResult
    func applyLayout(
        _ pages: [ControlCenterPage], baseline: Data
    ) throws -> ControlCenterLayout.Snapshot<[ControlCenterPage]> {
        let updated = try ControlCenterLayout.reorderedLayout(
            baseline, orders: pages.map { $0.controls.map(\.id) })
        try commit(updated, baseline: baseline, file: .layout)
        return try layout()
    }

    @discardableResult
    func applyModules(
        _ modules: [ControlCenterLegacyModule], baseline: Data
    ) throws -> ControlCenterLayout.Snapshot<[ControlCenterLegacyModule]> {
        let updated = try ControlCenterLayout.applyingModules(modules, to: baseline)
        try commit(updated, baseline: baseline, file: .modules)
        return try self.modules()
    }

    func restore(_ file: ControlCenterLayout.File) throws {
        let backup = try Data(contentsOf: backupURL(file))
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard let root = try? PropertyListSerialization.propertyList(
                from: backup, options: [], format: &format) as? [String: Any]
        else { throw ControlCenterLayoutError.invalid(file.rawValue) }
        switch file {
        case .layout: _ = try ControlCenterLayout.pages(in: root)
        case .modules: _ = try ControlCenterLayout.legacyModules(in: root)
        }
        let current = try data(file)
        try writeVerified(backup, replacing: current, file: file)
    }

    func hasBackup(_ file: ControlCenterLayout.File) -> Bool {
        FileManager.default.fileExists(atPath: backupURL(file).path)
    }

    // MARK: - Plumbing

    private func read<Value: Sendable>(
        _ file: ControlCenterLayout.File,
        parse: ([String: Any]) throws -> Value
    ) throws -> ControlCenterLayout.Snapshot<Value> {
        let source = try data(file)
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard let root = try? PropertyListSerialization.propertyList(
                from: source, options: [], format: &format) as? [String: Any]
        else { throw ControlCenterLayoutError.invalid(file.rawValue) }
        return .init(value: try parse(root), baseline: source,
                     hasBackup: hasBackup(file))
    }

    private func backupURL(_ file: ControlCenterLayout.File) -> URL {
        backupDirectory.appendingPathComponent(file.rawValue)
    }

    private func data(_ file: ControlCenterLayout.File) throws -> Data {
        let url = directory.appendingPathComponent(file.rawValue)
        if let data = try? Data(contentsOf: url) { return data }
        guard onDevice else {
            throw ControlCenterLayoutError.missing(file.rawValue)
        }
        try? Hotd0g.grant(ControlCenterLayout.directoryPath)
        guard let data = try Hotd0g.readOptional(url.path) else {
            throw ControlCenterLayoutError.missing(file.rawValue)
        }
        return data
    }

    private func write(_ file: ControlCenterLayout.File, _ data: Data) throws {
        let url = directory.appendingPathComponent(file.rawValue)
        if (try? data.write(to: url, options: .atomic)) != nil,
           (try? Data(contentsOf: url)) == data { return }
        guard onDevice else { throw ControlCenterLayoutError.verification }
        try? Hotd0g.grant(ControlCenterLayout.directoryPath)
        try Hotd0g.write(url.path, data)
    }

    private func commit(
        _ updated: Data, baseline: Data, file: ControlCenterLayout.File
    ) throws {
        guard try data(file) == baseline else {
            throw ControlCenterLayoutError.changed
        }
        let backup = backupURL(file)
        if !FileManager.default.fileExists(atPath: backup.path) {
            try FileManager.default.createDirectory(
                at: backup.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try baseline.write(to: backup, options: .atomic)
        }
        try writeVerified(updated, replacing: baseline, file: file)
    }

    private func writeVerified(
        _ updated: Data, replacing previous: Data, file: ControlCenterLayout.File
    ) throws {
        guard updated != previous else { return }
        guard try data(file) == previous else {
            throw ControlCenterLayoutError.changed
        }
        do {
            try write(file, updated)
            guard try data(file) == updated else {
                throw ControlCenterLayoutError.verification
            }
        } catch {
            if (try? data(file)) != previous {
                do {
                    try write(file, previous)
                    guard try data(file) == previous else {
                        throw ControlCenterLayoutError.recoveryFailed
                    }
                } catch {
                    throw ControlCenterLayoutError.recoveryFailed
                }
            }
            throw error
        }
    }
}
