// SPDX-License-Identifier: GPL-3.0-only
// Status bar named presets + portable settings transfer (line I2,
// Facet S-27同题). Presets are app-local JSON; applying a preset only
// replaces the editor's current config — the device write still goes
// through StatusBarStore's verified path when the user taps Apply.
import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct StatusBarPreset: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var config: StatusBarConfig
    init(id: UUID = UUID(), name: String, config: StatusBarConfig) {
        self.id = id; self.name = name; self.config = config
    }
}

enum StatusBarPresetStore {
    static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Facet/statusBar-presets.json")
    }
    static func load() -> [StatusBarPreset] {
        guard let data = try? Data(contentsOf: fileURL),
              let presets = try? JSONDecoder().decode([StatusBarPreset].self, from: data) else { return [] }
        return presets
    }
    static func save(_ presets: [StatusBarPreset]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(presets)
        try data.write(to: fileURL, options: [.atomic])
    }
    static func add(name: String, config: StatusBarConfig) throws -> [StatusBarPreset] {
        var presets = load()
        presets.removeAll { $0.name == name }
        presets.append(StatusBarPreset(name: name, config: config))
        try save(presets)
        return presets
    }
    static func delete(id: UUID) throws -> [StatusBarPreset] {
        var presets = load()
        presets.removeAll { $0.id == id }
        try save(presets)
        return presets
    }
}

// MARK: - Portable settings transfer

struct PortableSettings: Codable, Equatable {
    static let currentFormatVersion = 1
    static let maxBytes = 2 * 1024 * 1024
    var formatVersion: Int
    var statusBar: StatusBarConfig
    var presets: [StatusBarPreset]
    /// Tweak on/off preferences keyed by SBTweak key.
    var tweakPreferences: [String: Bool]
}

enum PortableSettingsError: LocalizedError {
    case tooLarge, badVersion, unknownTweakKey(String), emptyPresetName, undecodable
    var errorDescription: String? {
        switch self {
        case .tooLarge: return LilaCopy.localized("设置文件超过 2 MB。", "The settings file is larger than 2 MB.")
        case .badVersion: return LilaCopy.localized("不支持的设置格式版本。", "Unsupported settings format version.")
        case .unknownTweakKey(let key): return String(format: LilaCopy.localized("设置文件中有未知微调键：%@", "Unknown tweak key in settings file: %@"), key)
        case .emptyPresetName: return LilaCopy.localized("设置文件中有预设没有名称。", "A preset in the settings file has no name.")
        case .undecodable: return LilaCopy.localized("设置文件无法读取。", "The settings file could not be read.")
        }
    }
}

enum PortableSettingsCodec {
    /// Whole-bundle validation: size, version, preset names and every
    /// tweak key must be known BEFORE anything is written to disk.
    static func validate(_ data: Data) throws -> PortableSettings {
        guard data.count <= PortableSettings.maxBytes else { throw PortableSettingsError.tooLarge }
        guard let bundle = try? JSONDecoder().decode(PortableSettings.self, from: data) else {
            throw PortableSettingsError.undecodable
        }
        guard bundle.formatVersion == PortableSettings.currentFormatVersion else { throw PortableSettingsError.badVersion }
        for preset in bundle.presets where preset.name.trimmingCharacters(in: .whitespaces).isEmpty {
            throw PortableSettingsError.emptyPresetName
        }
        let known = Set(SBCatalog.tweaks.map(\.key))
        for key in bundle.tweakPreferences.keys where !known.contains(key) {
            throw PortableSettingsError.unknownTweakKey(key)
        }
        return bundle
    }

    static func exportData(statusBar: StatusBarConfig, presets: [StatusBarPreset]) throws -> Data {
        let bundle = PortableSettings(
            formatVersion: PortableSettings.currentFormatVersion,
            statusBar: statusBar, presets: presets,
            tweakPreferences: currentTweakPreferences())
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(bundle)
    }

    static func currentTweakPreferences() -> [String: Bool] {
        var result: [String: Bool] = [:]
        for tweak in SBCatalog.availableTweaks {
            if let value = PlistStore.shared.value(forKey: tweak.key, domain: tweak.domain) as? Bool {
                result[tweak.key] = value
            } else if let number = PlistStore.shared.value(forKey: tweak.key, domain: tweak.domain) as? NSNumber {
                result[tweak.key] = number.boolValue
            }
        }
        return result
    }

    /// Applies tweak preferences domain by domain through PlistStore
    /// (which snapshots originals before writing). Call only with a
    /// bundle that passed `validate`.
    static func applyTweakPreferences(_ preferences: [String: Bool]) throws {
        var byDomain: [PlistDomain: [String: Any?]] = [:]
        for tweak in SBCatalog.tweaks where preferences[tweak.key] != nil {
            byDomain[tweak.domain, default: [:]][tweak.key] = NSNumber(value: preferences[tweak.key]!)
        }
        for (domain, changes) in byDomain {
            _ = try PlistStore.shared.write(domain, changes: changes, owner: .springBoard) { _ in }
        }
    }
}

struct PortableSettingsDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    static var writableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
