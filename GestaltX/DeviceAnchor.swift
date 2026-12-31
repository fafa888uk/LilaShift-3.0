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
    struct ManifestEntry: Codable, Hashable, Sendable {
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

    enum Lookup: Equatable {
        case absent
        case unavailable
        case found(Record)
    }

    /// A locked, malformed or inaccessible anchor is NOT first use. Only
    /// the Keychain's explicit not-found status permits an insert.
    static func interpret(status: OSStatus, data: Data?) -> Lookup {
        if status == errSecItemNotFound { return .absent }
        guard status == errSecSuccess, let data,
              let record = try? JSONDecoder().decode(Record.self, from: data),
              !record.installID.isEmpty else { return .unavailable }
        return .found(record)
    }

    static func loadRecord() -> Record? {
        lock.lock(); defer { lock.unlock() }
        guard case .found(let record) = lookupUnlocked() else { return nil }
        return record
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
    private static func storeRecord(_ record: Record, inserting: Bool) -> Bool {
        guard let data = try? JSONEncoder().encode(record) else { return false }
        let status: OSStatus
        if inserting {
            var add = baseQuery
            add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            add[kSecValueData] = data
            status = SecItemAdd(add as CFDictionary, nil)
        } else {
            let update: [CFString: Any] = [kSecValueData: data]
            status = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
        }
        guard status == errSecSuccess else { return false }
        return lookupUnlocked() == .found(record)
    }

    /// Applies a change and stores the result, returning whether
    /// the store verifiably landed (see `storeRecord`).
    @discardableResult
    private static func mutate(_ change: (inout Record) -> Void) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let current = lookupUnlocked()
        var record: Record
        switch current {
        case .unavailable: return false
        case .absent: record = Record(installID: UUID().uuidString, createdAt: Date(), identityBackup: nil)
        case .found(let saved): record = saved
        }
        change(&record)
        if current == .found(record) { return true }
        return storeRecord(record, inserting: current == .absent)
    }

    private static func lookupUnlocked() -> Lookup {
        var query = baseQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        return interpret(status: status, data: found as? Data)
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
        let current = lookupUnlocked()
        if case .found(let record) = current { return record.installID }
        var record = Record(installID: UUID().uuidString, createdAt: Date(), identityBackup: nil)
        if let seed, !seed.isEmpty { record.installID = seed }
        if current == .absent, !storeRecord(record, inserting: true),
           case .found(let winner) = lookupUnlocked() { return winner.installID }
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

    /// Cloud restore can fill an empty mirror, but cannot replace a different
    /// device's existing local record, even if the sandbox file has gone.
    static func preserveOrInsertMirror(_ backup: R2IdentityBackup) -> Bool {
        guard mutate({ current in
            if current.identityBackup == nil { current.identityBackup = backup }
        }) else { return false }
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
        var known = Set(existing)
        for entry in adding where known.insert(entry).inserted {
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
        return lookupUnlocked() == .absent
    }
}
