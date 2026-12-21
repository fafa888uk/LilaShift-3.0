// SPDX-License-Identifier: GPL-3.0-only
//
//  PlistStore.swift
//  Direct preference edits with per-key snapshots. Never replace the entire
//  domain with a backup: other settings may have changed in the meantime.

import Foundation

enum PlistDomain: String, CaseIterable {
    case springboard = "com.apple.springboard"
    case globalPreferences = ".GlobalPreferences"
    case camera = "com.apple.camera"
    case coreAnimation = "com.apple.coreanimation"
    case pasteboard = "com.apple.Pasteboard"
    case accessibility = "com.apple.Accessibility"
    case safari = "com.apple.mobilesafari"

    var fileName: String { rawValue + ".plist" }
}

enum PlistStoreError: LocalizedError {
    case io(String)
    var errorDescription: String? {
        switch self {
        case .io(let s): return L("Read/write failed:") + " " + s
        }
    }
}

final class PlistStore {
    static let shared = PlistStore()

    let accessMethod = "hotd0g · Library/Preferences"
    private let recordKey = "Facet.prefs.written.v1"
    private let inPlaceBackupDir = "/private/var/mobile/Library/SpringBoard/.facet-prefs"

    // MARK: - Keys Facet has written (for restore)

    private func recordedKeys(_ domain: PlistDomain) -> [String] {
        let map = UserDefaults.standard.dictionary(forKey: recordKey) as? [String: [String]] ?? [:]
        return map[domain.rawValue] ?? []
    }

    private func legacySnapshotURL(_ domain: PlistDomain) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Facet/PreferenceBackups")
            .appendingPathComponent(domain.fileName)
    }

    private func snapshotPath(_ domain: PlistDomain) -> String {
        inPlaceBackupDir + "/" + domain.rawValue + ".snapshot.plist"
    }

    private func migrateLegacyIfNeeded(_ domain: PlistDomain) {
        let legacy = legacySnapshotURL(domain)
        guard FileManager.default.fileExists(atPath: legacy.path),
              let data = try? Data(contentsOf: legacy) else { return }
        let dest = snapshotPath(domain)
        if !Hotd0g.fileExists(dest) {
            try? Hotd0g.ensureDirectory(inPlaceBackupDir)
            try? Hotd0g.writeCreating(dest, data)
        }
        if Hotd0g.fileExists(dest) {
            try? FileManager.default.removeItem(at: legacy)
        }
    }

    /// An empty array records an originally absent key. A single element preserves
    /// its exact plist value, including an explicit false or an empty collection.
    private func originals(_ domain: PlistDomain) throws -> [String: [Any]] {
        migrateLegacyIfNeeded(domain)
        let path = snapshotPath(domain)
        let url = URL(fileURLWithPath: path)
        guard let data = try Hotd0g.readOptional(path) else {
            return [:]
        }
        guard let values = try StoredFile.dictionary(data, at: url) as? [String: [Any]],
              !values.isEmpty, values.values.allSatisfy({ $0.count <= 1 }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return values
    }

    private func snapshot(_ domain: PlistDomain, keys: [String], current: [String: Any]) throws {
        var saved = (try? originals(domain)) ?? [:]
        let legacy = Set(recordedKeys(domain))
        for key in legacy where saved[key] == nil {
            saved[key] = []
        }
        for key in keys where saved[key] == nil {
            saved[key] = current[key].map { [$0] } ?? []
        }
        guard !saved.isEmpty else {
            return
        }
        try Hotd0g.ensureDirectory(inPlaceBackupDir)
        let bytes = try PropertyListSerialization.data(fromPropertyList: saved, format: .binary, options: 0)
        try Hotd0g.writeCreating(snapshotPath(domain), bytes)
    }

    func backupDate(_ domain: PlistDomain) -> Date? {
        migrateLegacyIfNeeded(domain)
        return Hotd0g.modificationDate(snapshotPath(domain))
    }

    /// Original values captured before the first write of each key,
    /// scoped to `keys` so one tool can restore only its own keys
    /// without touching other tools sharing the domain. A present
    /// entry with an empty array means the key was originally
    /// absent; a missing entry means it was never backed up.
    func originalValues(for domain: PlistDomain,
                        keys: [String]) -> [String: [Any]] {
        let saved = (try? originals(domain)) ?? [:]
        return saved.filter { keys.contains($0.key) }
    }

    private func clearRecorded(_ domain: PlistDomain) {
        var map = UserDefaults.standard.dictionary(forKey: recordKey) as? [String: [String]] ?? [:]
        map.removeValue(forKey: domain.rawValue)
        UserDefaults.standard.set(map, forKey: recordKey)
    }

    // MARK: - Direct system plist I/O via hotd0g

    /// Reads the real system preference file under `/private/var/mobile/Library/Preferences/`.
    /// We must NOT use `CFPreferencesCopyAppValue` / `CFPreferencesSetAppValue` for
    /// `com.apple.springboard`, because iOS redirects sandboxed app-domain calls to
    /// the app's own container plist where SpringBoard never reads them.
    func value(forKey key: String, domain: PlistDomain) -> Any? {
        readDiskDictionary(domain)?[key]
    }

    /// Reads the entire preference dictionary once (avoids repeated hotd0g grants during load).
    func dictionary(for domain: PlistDomain) -> [String: Any] {
        readDiskDictionary(domain) ?? [:]
    }

    func allKeys(_ domain: PlistDomain) -> [String] {
        Array(dictionary(for: domain).keys).sorted()
    }

    private func readDiskDictionary(_ domain: PlistDomain) -> [String: Any]? {
        guard (try? Hotd0g.grant("/private/var/mobile/Library")) != nil else { return nil }
        let path = "/private/var/mobile/Library/Preferences/" + domain.fileName
        // Read through Hotd0g's open() path, not FileManager:
        // the consumed sandbox extension covers plain syscalls,
        // and Foundation may route through services the
        // extension does not cover.
        guard let data = (try? Hotd0g.readOptional(path)) ?? nil,
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let parsed = obj as? [String: Any] else { return nil }
        return parsed
    }

    func hasBackup(_ domain: PlistDomain) -> Bool {
        migrateLegacyIfNeeded(domain)
        return !recordedKeys(domain).isEmpty || Hotd0g.fileExists(snapshotPath(domain))
    }

    // MARK: - Write

    /// Applies `changes` directly to `/private/var/mobile/Library/Preferences/<domain>.plist`.
    /// Always returns `true` (direct-file write) because `cfprefsd` caches preferences in memory
    /// and requires a full device reboot to reload disk edits.
    @discardableResult
    func write(_ domain: PlistDomain, changes: [String: Any?], log: (String) -> Void) throws -> Bool {
        guard !changes.isEmpty else { return false }
        for (key, value) in changes {
            FacetLog.shared.append("[prefs] set \(key) = \(value.map { "\($0)" } ?? "<remove>") in \(domain.fileName)")
        }
        try writeFileFallback(domain, changes: changes, captureOriginals: true, log: log)
        return true
    }

    /// Writes the plist file directly after granting `/private/var/mobile/Library`.
    private func writeFileFallback(_ domain: PlistDomain, changes: [String: Any?],
                                   captureOriginals: Bool, log: (String) -> Void) throws {
        do {
            try Hotd0g.grant("/private/var/mobile/Library")
        } catch {
            // Name the stage and the likely cause instead of a
            // bare kernel string: with a pasted token this means
            // the token does not cover Library (or went stale at
            // the last reboot); without one, the shim channel
            // itself was refused.
            throw PlistStoreError.io(
                LilaCopy.localized(
                    "获取 Library 访问权限失败（授权阶段）：\(error.localizedDescription)。若已贴沙盒令牌，请确认令牌覆盖 Library 且为本次开机后生成；否则重新生成令牌再贴一次。",
                    "Library access grant failed (grant stage): \(error.localizedDescription). With a pasted token, confirm it covers Library and was minted after the last reboot; otherwise regenerate and paste it again."))
        }
        let path = "/private/var/mobile/Library/Preferences/" + domain.fileName
        let url = URL(fileURLWithPath: path)
        let existing = try StoredFile.readIfPresent(url)
        var dict = try existing.map { try StoredFile.dictionary($0, at: url) } ?? [:]
        if captureOriginals {
            do {
                try snapshot(domain, keys: Array(changes.keys), current: dict)
            } catch {
                throw PlistStoreError.io(
                    LilaCopy.localized(
                        "备份原值失败（备份阶段，未写入）：\(error.localizedDescription)",
                        "Backing up original values failed (backup stage, nothing written): \(error.localizedDescription)"))
            }
        }
        for (key, value) in changes {
            if let value {
                dict[key] = value
            } else {
                dict.removeValue(forKey: key)
            }
        }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0) else {
            throw PlistStoreError.io("could not encode \(domain.fileName)")
        }
        // Write in place through Hotd0g (open O_WRONLY|O_TRUNC):
        // Foundation's write may go through a temp file + rename
        // the sandbox extension does not cover. Unlock first if
        // the plist carries the immutable flag, restore after.
        let wasLocked = Hotd0g.isLocked(path) == true
        if wasLocked {
            do { try Hotd0g.setLocked(path, false) } catch {
                throw PlistStoreError.io(
                    LilaCopy.localized(
                        "解除 \(domain.fileName) 锁定失败（解锁阶段）：\(error.localizedDescription)",
                        "Unlocking \(domain.fileName) failed (unlock stage): \(error.localizedDescription)"))
            }
        }
        defer { if wasLocked { try? Hotd0g.setLocked(path, true) } }
        do {
            if existing != nil {
                try Hotd0g.write(path, data)
            } else {
                try Hotd0g.writeCreating(path, data)
            }
        } catch {
            throw PlistStoreError.io(
                LilaCopy.localized(
                    "写入 \(domain.fileName) 失败（写入阶段）：\(error.localizedDescription)",
                    "Writing \(domain.fileName) failed (write stage): \(error.localizedDescription)"))
        }
        // Semantic read-back: cfprefsd may normalize the file,
        // so byte equality is the wrong check. Every changed
        // key must read back with the intended value (or be
        // absent when removed).
        let readBack = readDiskDictionary(domain) ?? [:]
        for (key, value) in changes {
            let matches: Bool
            if let value {
                matches = (readBack[key] as? NSObject)?.isEqual(value as? NSObject) ?? false
            } else {
                matches = readBack[key] == nil
            }
            guard matches else {
                throw PlistStoreError.io(
                    LilaCopy.localized(
                        "写入后回读不一致（校验阶段）：\(key) 未确认落盘，请重启后再看或用还原恢复。",
                        "Read-back mismatch (verify stage): \(key) not confirmed on disk; reboot and check, or restore."))
            }
        }
        FacetLog.shared.append("[prefs] wrote \(changes.count) key(s) directly to \(domain.fileName) — reboot required")
        log("wrote \(changes.count) key(s) directly to \(domain.fileName) (reboot required)")
    }

    // MARK: - Restore

    /// Legacy installations recorded key names only. Preserve their removal
    /// behavior and restore exact pre-edit values for newly tracked keys.
    @discardableResult
    func restore(_ domain: PlistDomain, log: (String) -> Void) throws -> Bool {
        let saved = try originals(domain)
        var changes: [String: Any?] = [:]
        for key in recordedKeys(domain) {
            changes.updateValue(nil, forKey: key)
        }
        for (key, values) in saved {
            changes.updateValue(values.first, forKey: key)
        }
        guard !changes.isEmpty else {
            return false
        }
        try writeFileFallback(domain, changes: changes, captureOriginals: false, log: log)
        if !saved.isEmpty {
            try? Hotd0g.remove(snapshotPath(domain))
        }
        clearRecorded(domain)
        return true
    }

    // MARK: - Diagnostics

    func diagnostics() -> String {
        var lines: [String] = ["access: \(accessMethod)"]
        for domain in PlistDomain.allCases {
            let saved = (try? originals(domain)) ?? [:]
            let recorded = Set(recordedKeys(domain)).union(saved.keys).sorted()
            lines.append("\(domain.rawValue): written=\(recorded.count)")
            var sample: [String] = []
            for key in recorded.prefix(6) {
                if let v = value(forKey: key, domain: domain) { sample.append("\(key)=\(v)") }
            }
            if !sample.isEmpty { lines.append("   " + sample.joined(separator: ", ")) }
        }
        return lines.joined(separator: "\n")
    }
}
