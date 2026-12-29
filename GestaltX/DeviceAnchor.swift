// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Security

/// A small record kept in the device Keychain, which survives
/// deleting the app (same signing team / access group), so a
/// reinstalled LilaShift can recognise the device and recover
/// the records that must never be lost with the sandbox.
///
/// Holds:
/// - a stable install ID, created once and kept across
///   reinstalls — the recognition token;
/// - a mirror of the Siri AI identity backup: small, and the
///   one record whose loss would leave a spoofed device with
///   no way back to its real identity;
/// - a manifest of the user's named backups (names and dates
///   only — the backup bodies stay in the sandbox in this
///   version; the manifest is what recognition can report).
///
/// Same Keychain discipline as `DeviceBoundPlist`:
/// data-protection keychain, ThisDeviceOnly, never
/// synchronised. A Keychain failure never breaks the feature
/// that called it (no throws), but writes report whether they
/// verifiably landed: a caller whose promise is "this record
/// survives a reinstall" must be able to say when it did not.
enum DeviceAnchor {
    struct ManifestEntry: Codable, Equatable {
        var name: String
        var savedAt: Date
    }

    struct Record: Codable, Equatable {
        var installID: String
        var createdAt: Date
        var identityBackup: R2IdentityBackup?
        var backupManifest: [ManifestEntry] = []
    }

    private static let service = "com.fafa.lilashift.aurora.device-anchor"
    private static let account = "anchor-v1"
    private static let lock = NSLock()

    // MARK: Keychain plumbing

    private static var baseQuery: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
         kSecAttrAccount: account, kSecAttrSynchronizable: false,
         kSecUseDataProtectionKeychain: true]
    }

    static func loadRecord() -> Record? {
        lock.lock(); defer { lock.unlock() }
        var query = baseQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
              let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    /// Writes the record and proves the write landed by reading
    /// it back. Returns false on any failure — encode, add,
    /// update, or a read-back that does not match — so callers
    /// whose whole value proposition is "this record survives"
    /// (the identity mirror above all) can say so honestly
    /// instead of reporting a save that never happened. Must be
    /// called with `lock` held (it reads back through the
    /// unlocked loader).
    @discardableResult
    private static func storeRecord(_ record: Record) -> Bool {
        guard let data = try? JSONEncoder().encode(record) else { return false }
        var add = baseQuery
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecValueData] = data
        var status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let update: [CFString: Any] = [kSecValueData: data]
            status = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
        }
        guard status == errSecSuccess else { return false }
        return loadRecordUnlocked() == record
    }

    /// Applies a change and stores the result, returning whether
    /// the store verifiably landed (see `storeRecord`).
    @discardableResult
    private static func mutate(_ change: (inout Record) -> Void) -> Bool {
        lock.lock(); defer { lock.unlock() }
        var record = loadRecordUnlocked()
            ?? Record(installID: UUID().uuidString, createdAt: Date(), identityBackup: nil)
        change(&record)
        return storeRecord(record)
    }

    private static func loadRecordUnlocked() -> Record? {
        var query = baseQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
              let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    // MARK: Public API

    /// True when an anchor from a previous install is present —
    /// i.e. this device ran LilaShift before, even if the app
    /// was deleted in between.
    static var hasPreviousInstall: Bool { loadRecord() != nil }

    /// The stable install ID, creating the anchor on first use.
    static func ensureInstallID() -> String {
        ensureInstallID(seedingWith: nil)
    }

    /// The stable install ID, creating the anchor on first
    /// use. When no anchor exists yet, a non-empty `seed`
    /// becomes the anchor's ID instead of a fresh UUID: the
    /// OTA store seeds it with the install ID it previously
    /// kept in UserDefaults, so the rollout identity does not
    /// rotate across the migration (audit stability #7) and
    /// the two stores stop disagreeing about whether this is
    /// the same device. An existing anchor always wins — the
    /// seed only ever applies to a first creation, under the
    /// lock, so a concurrent creator cannot be overwritten.
    /// Returns the would-be ID even when the Keychain write
    /// itself fails, matching the previous behaviour; the
    /// record simply is not there to survive a reinstall then.
    static func ensureInstallID(seedingWith seed: String?) -> String {
        lock.lock(); defer { lock.unlock() }
        if let record = loadRecordUnlocked() { return record.installID }
        var record = Record(installID: UUID().uuidString, createdAt: Date(), identityBackup: nil)
        if let seed, !seed.isEmpty { record.installID = seed }
        _ = storeRecord(record)
        return record.installID
    }

    /// Mirrors the identity backup into the anchor and verifies
    /// the mirror is actually there afterwards. False means the
    /// Keychain write failed (locked, access-group mismatch, …):
    /// the sandbox copy may be fine, but a reinstall would NOT
    /// recover it, and the caller must say exactly that instead
    /// of showing the backup as safely saved.
    @discardableResult
    static func mirrorIdentityBackup(_ backup: R2IdentityBackup) -> Bool {
        guard mutate({ $0.identityBackup = backup }) else { return false }
        return mirroredIdentityBackup() == backup
    }

    static func mirroredIdentityBackup() -> R2IdentityBackup? {
        loadRecord()?.identityBackup
    }

    @discardableResult
    static func clearIdentityMirror() -> Bool {
        mutate { $0.identityBackup = nil }
    }

    /// Merges freshly read backup entries into the anchor
    /// manifest. The manifest's only job is recognising a device
    /// after a reinstall, so it must never shrink as a side
    /// effect of a refresh: a reinstall's first launch reads an
    /// EMPTY sandbox backup list, and writing that empty list
    /// over the anchor would erase the very names recognition
    /// exists to report (the self-wipe this merge replaces).
    /// Entries are unioned by (name, savedAt); an empty update
    /// leaves the stored manifest untouched. The manifest only
    /// ever shrinks through the explicit `deleteAll()` below.
    @discardableResult
    static func updateBackupManifest(_ entries: [ManifestEntry]) -> Bool {
        guard !entries.isEmpty else { return loadRecord() != nil }
        return mutate { record in
            record.backupManifest = mergedManifest(existing: record.backupManifest, adding: entries)
        }
    }

    /// The manifest merge rule, kept pure so the anti-self-wipe
    /// property is testable without a Keychain: union by entry
    /// identity (name + savedAt), sorted by date — and an empty
    /// `adding` (a fresh reinstall's first refresh) returns the
    /// existing list completely unchanged.
    static func mergedManifest(existing: [ManifestEntry], adding: [ManifestEntry]) -> [ManifestEntry] {
        guard !adding.isEmpty else { return existing }
        var merged = existing
        for entry in adding where !merged.contains(entry) {
            merged.append(entry)
        }
        return merged.sorted { $0.savedAt < $1.savedAt }
    }

    static func backupManifest() -> [ManifestEntry] {
        loadRecord()?.backupManifest ?? []
    }

    /// Deletes the whole anchor record — install ID, identity
    /// mirror and backup manifest. This is the ONLY way the
    /// recognition record is cleared, and it exists for the
    /// explicit user action on the Backups page; nothing calls
    /// it implicitly. True when the record is gone afterwards
    /// (including "was never there").
    @discardableResult
    static func deleteAll() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { return false }
        return loadRecordUnlocked() == nil
    }
}
