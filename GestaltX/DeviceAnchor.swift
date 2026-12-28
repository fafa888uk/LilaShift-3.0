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
/// synchronised, and every operation is best-effort — a
/// Keychain failure must never break the feature that called
/// it, so callers get optionals, never errors.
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

    private static func storeRecord(_ record: Record) {
        guard let data = try? JSONEncoder().encode(record) else { return }
        var add = baseQuery
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecValueData] = data
        if SecItemAdd(add as CFDictionary, nil) == errSecDuplicateItem {
            let update: [CFString: Any] = [kSecValueData: data]
            SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
        }
    }

    private static func mutate(_ change: (inout Record) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var record = loadRecordUnlocked()
            ?? Record(installID: UUID().uuidString, createdAt: Date(), identityBackup: nil)
        change(&record)
        storeRecord(record)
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
        if let record = loadRecord() { return record.installID }
        var id = ""
        mutate { record in id = record.installID }
        return id
    }

    static func mirrorIdentityBackup(_ backup: R2IdentityBackup) {
        mutate { $0.identityBackup = backup }
    }

    static func mirroredIdentityBackup() -> R2IdentityBackup? {
        loadRecord()?.identityBackup
    }

    static func clearIdentityMirror() {
        mutate { $0.identityBackup = nil }
    }

    static func setBackupManifest(_ entries: [ManifestEntry]) {
        mutate { $0.backupManifest = entries }
    }

    static func backupManifest() -> [ManifestEntry] {
        loadRecord()?.backupManifest ?? []
    }
}
