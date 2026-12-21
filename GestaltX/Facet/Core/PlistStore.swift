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
    private let transaction = NSLock()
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

    private func ownerKey(_ domain: PlistDomain) -> String {
        "Facet.prefs.owners.v1." + domain.rawValue
    }

    // Caller holds transaction. Only retire a legacy file after checking
    // the new copy, never just because a destination exists.
    private func backup(_ domain: PlistDomain) throws -> PreferenceBackup {
        let metadata = UserDefaults.standard.object(forKey: ownerKey(domain))
        guard metadata == nil || metadata is [String: String] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let legacyURL = legacySnapshotURL(domain)
        let legacy = try StoredFile.readIfPresent(legacyURL)
        let current = try Hotd0g.readOptional(snapshotPath(domain))
        var saved = try PreferenceBackup(read: { current ?? legacy },
                                         owners: metadata as? [String: String] ?? [:])
        if let legacy {
            if let current, current != legacy { throw CocoaError(.fileReadCorruptFile) }
            if current == nil { try saveBytes(legacy, domain: domain) }
            try FileManager.default.removeItem(at: legacyURL)
        }
        saved.includeLegacyKeys(recordedKeys(domain))
        return saved
    }

    private func saveBytes(_ data: Data, domain: PlistDomain) throws {
        try Hotd0g.ensureDirectory(inPlaceBackupDir)
        let path = snapshotPath(domain)
        // A partial restore must not truncate another page's history.
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        guard try Hotd0g.readOptional(path) == data else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    private func persist(_ backup: PreferenceBackup, domain: PlistDomain) throws {
        if let data = try backup.encoded() {
            try saveBytes(data, domain: domain)
        } else if try Hotd0g.readOptional(snapshotPath(domain)) != nil {
            try Hotd0g.remove(snapshotPath(domain))
        }
        UserDefaults.standard.set(backup.owners, forKey: ownerKey(domain))
        // Any remaining legacy names are in the persisted snapshot now.
        clearRecorded(domain)
    }

    private func snapshot(_ domain: PlistDomain, keys: Set<String>, current: [String: Any],
                          owner: PreferenceBackup.Owner) throws {
        var saved = try backup(domain)
        do {
            try saved.capture(keys, current: current, owner: owner)
        } catch is PreferenceBackup.Conflict {
            throw PlistStoreError.io(LilaCopy.localized(
                "此设置已有其他页面的备份。请先在原页面还原。",
                "Another page owns this backup. Restore it there first."))
        }
        try persist(saved, domain: domain)
    }

    func backupDate(_ domain: PlistDomain) -> Date? {
        Hotd0g.modificationDate(snapshotPath(domain))
            ?? (try? legacySnapshotURL(domain).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    func originalValues(for domain: PlistDomain, keys: Set<String>,
                        owner: PreferenceBackup.Owner) throws -> [String: [Any]] {
        transaction.lock()
        defer { transaction.unlock() }
        return try backup(domain).scoped(keys, owner: owner)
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

    /// Verification must distinguish a failed read from a genuinely empty plist.
    func verifiedDictionary(for domain: PlistDomain) throws -> [String: Any] {
        guard let dictionary = readDiskDictionary(domain) else {
            throw CocoaError(.fileReadUnknown)
        }
        return dictionary
    }

    func allKeys(_ domain: PlistDomain) -> [String] {
        Array(dictionary(for: domain).keys).sorted()
    }

    private func readDiskDictionary(_ domain: PlistDomain) -> [String: Any]? {
        guard (try? Hotd0g.grant("/private/var/mobile/Library")) != nil else { return nil }
        let path = "/private/var/mobile/Library/Preferences/" + domain.fileName
        guard let data = FileManager.default.contents(atPath: path),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let parsed = obj as? [String: Any] else { return nil }
        return parsed
    }

    func hasBackup(_ domain: PlistDomain) -> Bool {
        !recordedKeys(domain).isEmpty || Hotd0g.fileExists(snapshotPath(domain))
            || FileManager.default.fileExists(atPath: legacySnapshotURL(domain).path)
    }

    // MARK: - Write

    /// Applies `changes` directly to `/private/var/mobile/Library/Preferences/<domain>.plist`.
    /// Always returns `true` (direct-file write) because `cfprefsd` caches preferences in memory
    /// and requires a full device reboot to reload disk edits.
    @discardableResult
    func write(_ domain: PlistDomain, changes: [String: Any?], owner: PreferenceBackup.Owner,
               log: (String) -> Void) throws -> Bool {
        guard !changes.isEmpty else { return false }
        transaction.lock()
        defer { transaction.unlock() }
        for (key, value) in changes {
            FacetLog.shared.append("[prefs] set \(key) = \(value.map { "\($0)" } ?? "<remove>") in \(domain.fileName)")
        }
        try writeFileFallback(domain, changes: changes, captureFor: owner, log: log)
        return true
    }

    /// Writes the plist file directly after granting `/private/var/mobile/Library`.
    private func writeFileFallback(_ domain: PlistDomain, changes: [String: Any?],
                                   captureFor owner: PreferenceBackup.Owner?, log: (String) -> Void) throws {
        do {
            try Hotd0g.grant("/private/var/mobile/Library")
        } catch {
            throw PlistStoreError.io("Library grant failed: \(error.localizedDescription)")
        }
        let path = "/private/var/mobile/Library/Preferences/" + domain.fileName
        let url = URL(fileURLWithPath: path)
        let existing = try StoredFile.readIfPresent(url)
        var dict = try existing.map { try StoredFile.dictionary($0, at: url) } ?? [:]
        if let owner {
            try snapshot(domain, keys: Set(changes.keys), current: dict, owner: owner)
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
        do {
            try data.write(to: url)
        } catch {
            throw PlistStoreError.io("\(domain.fileName) is not writable: \(error.localizedDescription)")
        }
        guard try Data(contentsOf: url) == data else {
            throw PlistStoreError.io("verification failed: \(domain.fileName)")
        }
        FacetLog.shared.append("[prefs] wrote \(changes.count) key(s) directly to \(domain.fileName) — reboot required")
        log("wrote \(changes.count) key(s) directly to \(domain.fileName) (reboot required)")
    }

    // MARK: - Restore

    /// Re-read under lock. A page's cached plan alone must never authorize
    /// resetting a key or dropping its backup.
    @discardableResult
    func restore(_ domain: PlistDomain, keys: Set<String>, owner: PreferenceBackup.Owner,
                 requireAll: Bool = false,
                 verify: (([String: Any]) throws -> Void)? = nil,
                 log: (String) -> Void) throws -> Bool {
        guard !keys.isEmpty else { return false }
        transaction.lock()
        defer { transaction.unlock() }
        var saved = try backup(domain)
        let restored = try saved.restore(keys, owner: owner) { changes in
            guard !requireAll || changes.count == keys.count else {
                throw PlistStoreError.io(LilaCopy.localized(
                    "备份已变化，请重新读取。", "Backup changed; reload the page."))
            }
            try writeFileFallback(domain, changes: changes, captureFor: nil, log: log)
            if let verify { try verify(verifiedDictionary(for: domain)) }
        }
        if restored { try persist(saved, domain: domain) }
        return restored
    }

    // MARK: - Diagnostics

    func diagnostics() -> String {
        transaction.lock()
        defer { transaction.unlock() }
        var lines: [String] = ["access: \(accessMethod)"]
        for domain in PlistDomain.allCases {
            guard let saved = try? backup(domain) else {
                lines.append("\(domain.rawValue): backup read failed")
                continue
            }
            let recorded = saved.originals.keys.sorted()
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
