// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeHomePresetStore.swift
//  Whole-home-screen presets: layout + applied icon theme,
//  saved under a name and switched back at any time.
//
//  Product idea follows Samae by Mikasa-san (GPL-3.0,
//  https://github.com/Mikasa-san/Samae), whose preset snapshots
//  IconState.plist + DesiredIconState.plist + the themed-icon
//  records. LilaShift's version additionally snapshots each
//  recorded WebClip's icon.png / Info.plist, because records
//  alone cannot bring a theme back once its clips were removed
//  (restore-all deletes them). Switching first auto-saves the
//  current desktop, writes clips + records + layouts, verifies
//  by read-back, and rolls back to the pre-switch state on any
//  failure. Scope is stated in the UI: layout + custom-icon
//  theme; widgets, empty slots and large-icon mode do not come
//  back with a layout (same limit as the existing layout
//  backup), and passcode / dialer themes are not part of a
//  desktop preset. This is LilaShift's own implementation over
//  the Facet hotd0g / blobswap channel; no Samae source is
//  copied. See THIRD_PARTY_NOTICES.md.
//
import Foundation

struct SamaeHomePreset: Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var createdAt: Date
    /// Saved automatically before a switch / restore-original.
    var automatic: Bool
    var iconCount: Int
    var hasDesiredLayout: Bool
}

struct SamaeHomePresetSwitchReport: Equatable, Sendable {
    var presetName: String
    var automaticBackupName: String
    var restoredIconCount: Int
}

final class SamaeHomePresetStore: @unchecked Sendable {
    static let shared = SamaeHomePresetStore(io: Hotd0gSamaeFileIO())

    private let io: SamaeFileIO
    private let springBoardDirectory: String
    private let webClipsDirectory: String
    private let iconThemeDirectory: String
    private let presetsDirectory: String
    private let lock = NSLock()

    private static let maximumLayoutBytes = 8 * 1_048_576
    private static let maximumClipFileBytes = 4 * 1_048_576
    private static let maximumIcons = 512

    /// Device defaults mirror IconThemeStore's in-place paths.
    /// Tests inject a temporary tree with the same shape.
    init(io: SamaeFileIO,
         springBoardDirectory: String = "/private/var/mobile/Library/SpringBoard",
         webClipsDirectory: String = "/private/var/mobile/Library/WebClips",
         iconThemeDirectory: String = "/private/var/mobile/Library/SpringBoard/.facet-icontheme",
         presetsDirectory: String = "/private/var/mobile/Library/SpringBoard/.samae-presets") {
        self.io = io
        self.springBoardDirectory = springBoardDirectory
        self.webClipsDirectory = webClipsDirectory
        self.iconThemeDirectory = iconThemeDirectory
        self.presetsDirectory = presetsDirectory
    }

    private var iconStatePath: String { springBoardDirectory + "/IconState.plist" }
    private var desiredIconStatePath: String {
        springBoardDirectory + "/DesiredIconState.plist"
    }
    private var recordsPath: String { iconThemeDirectory + "/records.json" }

    // MARK: - Manifest (pure, unit-tested)

    struct Manifest: Codable, Equatable {
        var version: Int
        var id: UUID
        var name: String
        var createdAt: Date
        var automatic: Bool
        /// Relative file path inside the preset folder → SHA-256.
        var files: [String: String]
        var webclipIDs: [String]
    }

    /// Preset names are display strings only; the folder is the
    /// UUID, so a name can never escape the presets directory.
    static func cleanName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60,
              !name.contains("/"), !name.contains("\\"),
              !name.contains("\0") else {
            throw SamaeBeautyError.invalidInput(LilaCopy.localized(
                "预设名不能为空、不超过 60 字，且不能含斜杠。",
                "Preset name must be 1–60 characters without slashes."))
        }
        return name
    }

    static func isValidWebclipID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 128
            && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    private static func hash(_ data: Data) -> String {
        BackupEngine.sha256Hex(of: data)
    }

    private func presetDirectory(_ id: UUID) -> String {
        presetsDirectory + "/" + id.uuidString
    }

    // MARK: - Snapshot of the live desktop

    private struct DesktopState {
        var iconState: Data
        var desiredIconState: Data?
        var records: Data?
        var recordsList: [ThemedIconRecord]
        /// webclipID → (icon.png, Info.plist); either may be nil
        /// only when the clip folder itself is already gone, in
        /// which case the record is dropped from the snapshot.
        var clips: [String: (icon: Data, info: Data)]
    }

    private func readLiveDesktop() throws -> DesktopState {
        try io.prepareAccess()
        guard let iconState = try io.read(iconStatePath),
              iconState.count <= Self.maximumLayoutBytes,
              (try? PropertyListSerialization.propertyList(
                  from: iconState, options: [], format: nil)) is [String: Any]
        else {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "读不到当前桌面布局（IconState.plist），未保存。先确认通道可用（通配/匹配证书或已贴令牌）。",
                "Could not read the current home-screen layout (IconState.plist); nothing saved. Check the access channel first (wildcard/matching certificate or pasted token)."))
        }
        let desired = try io.read(desiredIconStatePath)
        if let desired {
            guard desired.count <= Self.maximumLayoutBytes,
                  (try? PropertyListSerialization.propertyList(
                      from: desired, options: [], format: nil)) is [String: Any]
            else {
                throw SamaeBeautyError.message(LilaCopy.localized(
                    "当前 DesiredIconState.plist 无法解析，未保存，避免存下坏预设。",
                    "The current DesiredIconState.plist does not parse; refusing to save a broken preset."))
            }
        }
        var recordsData = try io.read(recordsPath)
        var recordsList: [ThemedIconRecord] = []
        if let recordsData {
            do {
                recordsList = try JSONDecoder().decode(
                    [ThemedIconRecord].self, from: recordsData)
            } catch {
                throw SamaeBeautyError.message(LilaCopy.localized(
                    "自定义图标记录无法解析，未保存，避免预设与主题对不上。",
                    "Custom-icon records do not parse; refusing to save a preset whose theme would not match."))
            }
            guard recordsList.count <= Self.maximumIcons,
                  recordsList.allSatisfy({ Self.isValidWebclipID($0.webclipID) })
            else {
                throw SamaeBeautyError.message(LilaCopy.localized(
                    "自定义图标记录异常，未保存。",
                    "Custom-icon records look invalid; nothing saved."))
            }
        }
        var clips: [String: (icon: Data, info: Data)] = [:]
        var keptRecords: [ThemedIconRecord] = []
        for record in recordsList {
            let clipDir = webClipsDirectory + "/" + record.webclipID + ".webclip"
            guard let icon = try io.read(clipDir + "/icon.png"),
                  let info = try io.read(clipDir + "/Info.plist"),
                  icon.count <= Self.maximumClipFileBytes,
                  info.count <= Self.maximumClipFileBytes else {
                // The clip is already gone; keeping its record
                // would restore a layout pointing at nothing.
                continue
            }
            clips[record.webclipID] = (icon, info)
            keptRecords.append(record)
        }
        if keptRecords.count != recordsList.count {
            recordsList = keptRecords
            recordsData = try JSONEncoder().encode(keptRecords)
        }
        return DesktopState(iconState: iconState,
                            desiredIconState: desired,
                            records: recordsData,
                            recordsList: recordsList,
                            clips: clips)
    }

    // MARK: - Save / list / delete

    @discardableResult
    func savePreset(name rawName: String, automatic: Bool = false) throws -> SamaeHomePreset {
        lock.lock()
        defer { lock.unlock() }
        return try savePresetLocked(name: rawName, automatic: automatic)
    }

    private func savePresetLocked(name rawName: String,
                                  automatic: Bool) throws -> SamaeHomePreset {
        let name = try Self.cleanName(rawName)
        let state = try readLiveDesktop()
        let id = UUID()
        let directory = presetDirectory(id)
        var files: [String: String] = [:]
        func store(_ relative: String, _ data: Data) throws {
            let parent = (directory + "/" + relative as NSString)
                .deletingLastPathComponent
            try io.makeDirectory(parent)
            try io.writeCreating(directory + "/" + relative, data)
            try io.verify(directory + "/" + relative, equals: data)
            files[relative] = Self.hash(data)
        }
        do {
            try io.makeDirectory(directory)
            try store("IconState.plist", state.iconState)
            if let desired = state.desiredIconState {
                try store("DesiredIconState.plist", desired)
            }
            if let records = state.records {
                try store("records.json", records)
            }
            for (webclipID, clip) in state.clips.sorted(by: { $0.key < $1.key }) {
                try store("WebClips/\(webclipID).webclip/icon.png", clip.icon)
                try store("WebClips/\(webclipID).webclip/Info.plist", clip.info)
            }
            let manifest = Manifest(
                version: 1, id: id, name: name, createdAt: Date(),
                automatic: automatic, files: files,
                webclipIDs: state.clips.keys.sorted())
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(manifest)
            try io.writeCreating(directory + "/manifest.json", data)
            try io.verify(directory + "/manifest.json", equals: data)
            return SamaeHomePreset(
                id: id, name: name, createdAt: manifest.createdAt,
                automatic: automatic, iconCount: state.clips.count,
                hasDesiredLayout: state.desiredIconState != nil)
        } catch {
            io.removeTree(directory)
            throw error
        }
    }

    func listPresets() throws -> [SamaeHomePreset] {
        lock.lock()
        defer { lock.unlock() }
        try io.prepareAccess()
        var presets: [SamaeHomePreset] = []
        for entry in io.list(presetsDirectory) {
            guard let id = UUID(uuidString: entry),
                  let manifest = try? loadManifest(id) else { continue }
            presets.append(SamaeHomePreset(
                id: id, name: manifest.name, createdAt: manifest.createdAt,
                automatic: manifest.automatic,
                iconCount: manifest.webclipIDs.count,
                hasDesiredLayout: manifest.files["DesiredIconState.plist"] != nil))
        }
        return presets.sorted { $0.createdAt > $1.createdAt }
    }

    func deletePreset(_ preset: SamaeHomePreset) throws {
        lock.lock()
        defer { lock.unlock() }
        try io.prepareAccess()
        io.removeTree(presetDirectory(preset.id))
        guard !io.exists(presetDirectory(preset.id)) else {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "预设「\(preset.name)」删除未完成，请重试。",
                "Deleting preset \"\(preset.name)\" did not finish; try again."))
        }
    }

    private func loadManifest(_ id: UUID) throws -> Manifest {
        guard let data = try io.read(presetDirectory(id) + "/manifest.json") else {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "这个桌面预设已不存在或清单丢失，未切换。",
                "That home-screen preset is missing or its manifest is gone; nothing switched."))
        }
        let manifest: Manifest
        do {
            manifest = try JSONDecoder().decode(Manifest.self, from: data)
        } catch {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "桌面预设清单无法解析，未切换。",
                "The preset manifest does not parse; nothing switched."))
        }
        guard manifest.version == 1, manifest.id == id,
              manifest.files["IconState.plist"] != nil,
              manifest.webclipIDs.count <= Self.maximumIcons,
              manifest.webclipIDs.allSatisfy(Self.isValidWebclipID)
        else {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "桌面预设清单校验未通过，未切换。",
                "The preset manifest failed validation; nothing switched."))
        }
        return manifest
    }

    /// Read and hash-verify every file of a preset before any
    /// live file is touched.
    private func loadPresetState(_ id: UUID) throws -> (Manifest, DesktopState) {
        let manifest = try loadManifest(id)
        let directory = presetDirectory(id)
        func load(_ relative: String) throws -> Data {
            guard let expected = manifest.files[relative],
                  let data = try io.read(directory + "/" + relative),
                  Self.hash(data) == expected else {
                throw SamaeBeautyError.message(LilaCopy.localized(
                    "预设文件 \(relative) 缺失或校验不一致，未切换。",
                    "Preset file \(relative) is missing or fails its checksum; nothing switched."))
            }
            return data
        }
        let iconState = try load("IconState.plist")
        guard iconState.count <= Self.maximumLayoutBytes,
              (try? PropertyListSerialization.propertyList(
                  from: iconState, options: [], format: nil)) is [String: Any]
        else {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "预设布局无法解析，未切换。",
                "The preset layout does not parse; nothing switched."))
        }
        var desired: Data?
        if manifest.files["DesiredIconState.plist"] != nil {
            desired = try load("DesiredIconState.plist")
        }
        var recordsData: Data?
        var recordsList: [ThemedIconRecord] = []
        if manifest.files["records.json"] != nil {
            let data = try load("records.json")
            recordsData = data
            recordsList = (try? JSONDecoder().decode(
                [ThemedIconRecord].self, from: data)) ?? []
            guard Set(recordsList.map(\.webclipID)) == Set(manifest.webclipIDs)
            else {
                throw SamaeBeautyError.message(LilaCopy.localized(
                    "预设的图标记录与清单对不上，未切换。",
                    "The preset icon records do not match its manifest; nothing switched."))
            }
        } else {
            guard manifest.webclipIDs.isEmpty else {
                throw SamaeBeautyError.message(LilaCopy.localized(
                    "预设缺图标记录，未切换。",
                    "The preset is missing its icon records; nothing switched."))
            }
        }
        var clips: [String: (icon: Data, info: Data)] = [:]
        for webclipID in manifest.webclipIDs {
            clips[webclipID] = (
                try load("WebClips/\(webclipID).webclip/icon.png"),
                try load("WebClips/\(webclipID).webclip/Info.plist"))
        }
        return (manifest, DesktopState(
            iconState: iconState, desiredIconState: desired,
            records: recordsData, recordsList: recordsList, clips: clips))
    }

    // MARK: - Switch / restore original

    /// Write a desktop state live: clips first, then records,
    /// then both layouts (Desired mirrors IconState when the
    /// state has none, so a stale desired layout cannot win).
    /// Every write is read back. Clips recorded before but not
    /// in the target state are removed only after the layouts
    /// land, so a mid-switch failure can still roll back.
    private func writeLiveDesktop(_ state: DesktopState,
                                  removingStaleClipsFrom previous: DesktopState) throws {
        // WebClips is storage-class (P-05): the Library root
        // grant from prepareAccess() is not enough on its own —
        // take the dedicated storage-class grant before writing
        // any clip back.
        try io.prepareStorageClassAccess()
        try io.makeDirectory(webClipsDirectory)
        for (webclipID, clip) in state.clips.sorted(by: { $0.key < $1.key }) {
            let clipDir = webClipsDirectory + "/" + webclipID + ".webclip"
            try io.makeDirectory(clipDir)
            try io.writeCreating(clipDir + "/icon.png", clip.icon)
            try io.verify(clipDir + "/icon.png", equals: clip.icon)
            try io.writeCreating(clipDir + "/Info.plist", clip.info)
            try io.verify(clipDir + "/Info.plist", equals: clip.info)
        }
        try io.makeDirectory(iconThemeDirectory)
        let recordsData = try state.records
            ?? JSONEncoder().encode([ThemedIconRecord]())
        try io.writeCreating(recordsPath, recordsData)
        try io.verify(recordsPath, equals: recordsData)
        try io.writeCreating(iconStatePath, state.iconState)
        try io.verify(iconStatePath, equals: state.iconState)
        let desired = state.desiredIconState ?? state.iconState
        try io.writeCreating(desiredIconStatePath, desired)
        try io.verify(desiredIconStatePath, equals: desired)
        for webclipID in previous.clips.keys where state.clips[webclipID] == nil {
            io.removeTree(webClipsDirectory + "/" + webclipID + ".webclip")
        }
    }

    /// Switch to a saved preset. The current desktop is
    /// auto-saved first (named, listed, deletable); on failure
    /// the pre-switch desktop is written back and the error is
    /// thrown — a half-switched desktop is never reported.
    @discardableResult
    func switchToPreset(_ preset: SamaeHomePreset) throws -> SamaeHomePresetSwitchReport {
        lock.lock()
        defer { lock.unlock() }
        try io.prepareAccess()
        let (manifest, target) = try loadPresetState(preset.id)
        let before = try readLiveDesktop()
        let stamp = Self.timestamp()
        let automatic = try savePresetLocked(
            name: LilaCopy.localized("切换前自动保存 \(stamp)",
                                     "Auto-saved before switch \(stamp)"),
            automatic: true)
        do {
            try writeLiveDesktop(target, removingStaleClipsFrom: before)
        } catch {
            // Roll back toward the exact pre-switch desktop. The
            // automatic preset also remains as a manual way back.
            try? writeLiveDesktop(before, removingStaleClipsFrom: target)
            throw SamaeBeautyError.message(LilaCopy.localized(
                "切换到「\(manifest.name)」失败，已尝试恢复切换前桌面；自动保存的预设也还在。原因：\(error.localizedDescription)",
                "Switching to \"\(manifest.name)\" failed; the pre-switch desktop was restored as far as possible and the auto-saved preset remains. Cause: \(error.localizedDescription)"))
        }
        return SamaeHomePresetSwitchReport(
            presetName: manifest.name,
            automaticBackupName: automatic.name,
            restoredIconCount: target.clips.count)
    }

    /// Back to the original desktop: the layout saved before
    /// the first custom icon, with all themed clips removed
    /// (IconThemeStore.restoreAll). The current desktop is
    /// auto-saved as a preset first. Throws with the concrete
    /// reason when no original-layout backup exists — that
    /// state cannot be invented.
    @discardableResult
    func restoreOriginalDesktop() throws -> SamaeHomePresetSwitchReport {
        lock.lock()
        defer { lock.unlock() }
        try io.prepareAccess()
        guard IconThemeStore.shared.hasLayoutBackup else {
            throw SamaeBeautyError.noBackup(LilaCopy.localized(
                "没有「首次换图标前」的原布局备份，无法一键恢复原状。可以切换到某个已保存预设，或在自定义图标页逐个恢复。",
                "No pre-theme original-layout backup exists, so one-tap restore-original is not possible. Switch to a saved preset, or restore icons one by one."))
        }
        let stamp = Self.timestamp()
        let automatic = try savePresetLocked(
            name: LilaCopy.localized("恢复原状前自动保存 \(stamp)",
                                     "Auto-saved before restore-original \(stamp)"),
            automatic: true)
        var log: [String] = []
        let restoredCount = try IconThemeStore.shared.restoreAllReturningCount(log: { log.append($0) })
        return SamaeHomePresetSwitchReport(
            presetName: LilaCopy.localized("原状", "Original"),
            automaticBackupName: automatic.name,
            restoredIconCount: restoredCount)
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: Date())
    }
}
