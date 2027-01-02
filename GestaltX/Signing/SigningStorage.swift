// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation
import Security
import SigningEngine

struct SigningMaterial: Codable, Sendable {
    var archive: Data
    var password: String
    var profiles: [Data]
    var team: DeveloperTeam?
    /// Device the profiles were checked against at import.
    /// Persisted so the capability page and later imports
    /// judge device coverage by the same UDID after a
    /// restart, instead of losing a manually entered one.
    /// Optional so material saved by older builds decodes.
    var deviceUDID: String? = nil
    // Older records predate identity-source selection. Explicit file imports always
    // take precedence over a saved sign-in; never substitute its certificate.
    var importedIdentity: Bool? = nil
    var allowsAccountRefresh: Bool { importedIdentity != true }

    func identity() throws -> SigningIdentity {
        try SigningIdentity(archive: archive, password: password)
    }
}

/// Apple ID account for free-team signing. The password and anisette
/// state live only in the Keychain (this device, after first unlock);
/// they are never written to files, defaults or logs.
struct AppleIDAccount: Codable, Sendable, Equatable {
    var username: String
    var password: String
    var deviceUDID: String
    var teamID: String
    /// Optional so accounts saved by older builds still decode.
    var teamIsFree: Bool?
    var state: AnisetteState
}

enum SigningStorage {
    private static let service = "com.fafa.lilashift.aurora.signing.v1"

    static var folder: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Signing", isDirectory: true)
    }

    private static var keyQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: "device-key", kSecAttrSynchronizable as String: false]
    }

    static func prepare() throws {
        var directory = folder
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
    }

    private static func key(create: Bool) throws -> SymmetricKey {
        var query = keyQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var output: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &output)
        if status == errSecSuccess, let bytes = output as? Data, bytes.count == 32 {
            return SymmetricKey(data: bytes)
        }
        guard status == errSecItemNotFound && create else { throw SigningLocalError.keychain(status) }
        let newKey = SymmetricKey(size: .bits256)
        var add = keyQuery
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecValueData as String] = newKey.withUnsafeBytes { Data($0) }
        let result = SecItemAdd(add as CFDictionary, nil)
        if result == errSecDuplicateItem { return try key(create: false) }
        guard result == errSecSuccess else { throw SigningLocalError.keychain(result) }
        guard try key(create: false) == newKey else { throw SigningLocalError.readback }
        return newKey
    }

    /// Field-by-field comparison for readback verification.
    /// The team key itself is private to DeveloperTeam, so
    /// its public identifiers stand in for it; a wrong key
    /// under the same identifiers would still fail later at
    /// token signing, never silently succeed.
    static func materialMatches(_ lhs: SigningMaterial, _ rhs: SigningMaterial) -> Bool {
        lhs.archive == rhs.archive && lhs.password == rhs.password
            && lhs.profiles == rhs.profiles
            && lhs.team?.issuer == rhs.team?.issuer
            && lhs.team?.keyID == rhs.team?.keyID
            && lhs.team?.deviceUDID == rhs.team?.deviceUDID
            && lhs.deviceUDID == rhs.deviceUDID
            && lhs.importedIdentity == rhs.importedIdentity
    }

    // Only a missing file means there is nothing to preserve. Locked,
    // unreadable or damaged material must not become an empty rollback.
    static func loadIfPresent() throws -> SigningMaterial? {
        do { return try load() }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    /// Writes, then reads back and compares. A save that
    /// cannot be read back as written is a failure, not a
    /// success the overview later contradicts. Scope note:
    /// the comparison is byte-exact for the archive, the
    /// password and the profiles; for the team key it is
    /// identifier-level (issuer / key ID / device UDID),
    /// because DeveloperTeam keeps the key itself private —
    /// a wrong key under the same identifiers still fails
    /// at token signing, never silently succeeds (see
    /// `materialMatches`).
    static func save(_ material: SigningMaterial) throws {
        try prepare()
        let file = folder.appendingPathComponent("material.bin")
        let prior: Data?
        do { prior = try Data(contentsOf: file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { prior = nil }
        let bytes = try PropertyListEncoder().encode(material)
        let sealed = try AES.GCM.seal(bytes, using: key(create: true), authenticating: Data(service.utf8))
        guard let combined = sealed.combined else { throw SigningLocalError.storage }
        do {
            try combined.write(to: file,
                               options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            guard materialMatches(try load(), material) else {
                throw SigningLocalError.readback
            }
        } catch {
            // A save that cannot be read back exactly must
            // not replace the previous material: switching
            // configuration and failing keeps the old one.
            if let prior {
                try? prior.write(to: file,
                                 options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } else {
                try? FileManager.default.removeItem(at: file)
            }
            throw error
        }
    }

    static func load() throws -> SigningMaterial {
        let sealed = try AES.GCM.SealedBox(combined: Data(contentsOf: folder.appendingPathComponent("material.bin")))
        let bytes = try AES.GCM.open(sealed, using: key(create: false), authenticating: Data(service.utf8))
        return try PropertyListDecoder().decode(SigningMaterial.self, from: bytes)
    }

    private static var accountQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: "apple-id-account", kSecAttrSynchronizable as String: false]
    }

    static func saveAccount(_ account: AppleIDAccount) throws {
        let prior = try loadAccountIfPresent()
        do {
            try writeAccount(account)
        } catch {
            // Same rule as material: a failed switch keeps
            // the previous account record.
            if let prior { try? writeAccount(prior) }
            else { try? eraseAccount() }
            throw error
        }
    }

    private static func writeAccount(_ account: AppleIDAccount) throws {
        let bytes = try PropertyListEncoder().encode(account)
        var query = accountQuery
        query[kSecReturnData as String] = true
        var output: CFTypeRef?
        let existing = SecItemCopyMatching(query as CFDictionary, &output)
        if existing == errSecSuccess {
            let update = [kSecValueData as String: bytes]
            let result = SecItemUpdate(accountQuery as CFDictionary, update as CFDictionary)
            guard result == errSecSuccess else { throw SigningLocalError.keychain(result) }
        } else {
            guard existing == errSecItemNotFound else { throw SigningLocalError.keychain(existing) }
            var add = accountQuery
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            add[kSecValueData as String] = bytes
            let result = SecItemAdd(add as CFDictionary, nil)
            guard result == errSecSuccess else { throw SigningLocalError.keychain(result) }
        }
        // Same readback rule as material: only an account
        // that reads back exactly as written counts as saved.
        guard try loadAccountIfPresent() == account else { throw SigningLocalError.readback }
    }

    /// Summary screens may use a best-effort read. Commits and rollback
    /// snapshots may only treat an explicit not-found status as absence.
    static func loadAccount() -> AppleIDAccount? {
        try? loadAccountIfPresent()
    }

    static func loadAccountIfPresent() throws -> AppleIDAccount? {
        var query = accountQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var output: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &output)
        return try decodeAccount(status: status, bytes: output as? Data)
    }

    static func decodeAccount(status: OSStatus, bytes: Data?) throws -> AppleIDAccount? {
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw SigningLocalError.keychain(status) }
        guard let bytes,
              let account = try? PropertyListDecoder().decode(AppleIDAccount.self, from: bytes)
        else { throw SigningLocalError.readback }
        return account
    }

    /// Removes only the encrypted material file, keeping the
    /// device key and account record. Used to roll back a
    /// half-finished commit when there was no prior material.
    static func removeMaterial() throws {
        let file = folder.appendingPathComponent("material.bin")
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    /// Commits material and account as one unit. Material is
    /// written first and the account last, because the account
    /// record is what the overview treats as "signed in": it
    /// must never appear before the material it belongs to.
    /// Any failure rolls both back to the prior pair (or to
    /// absence), so a failed login or save never leaves a new
    /// username paired with an old team, or new material under
    /// an old account.
    static func commit(material: SigningMaterial, account: AppleIDAccount,
                       priorMaterial: SigningMaterial?, priorAccount: AppleIDAccount?) throws {
        try SigningCommit.run(
            saveMaterial: { try save(material) },
            saveAccount: { try saveAccount(account) },
            rollbackMaterial: {
                if let priorMaterial { try save(priorMaterial) } else { try removeMaterial() }
            },
            rollbackAccount: {
                if let priorAccount { try saveAccount(priorAccount) } else { try eraseAccount() }
            })
    }

    static func eraseAccount() throws {
        let result = SecItemDelete(accountQuery as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else {
            throw SigningLocalError.keychain(result)
        }
        guard try loadAccountIfPresent() == nil else { throw SigningLocalError.readback }
    }

    static func erase() throws {
        try eraseAccount()
        let result = SecItemDelete(keyQuery as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw SigningLocalError.keychain(result) }
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }
}

/// Ordering and rollback for a two-part signing commit,
/// separated from storage so the failure paths are testable.
/// Rollback is best-effort: the original error is what the
/// user sees, and a rollback failure must not mask it.
enum SigningCommit {
    static func run(saveMaterial: () throws -> Void, saveAccount: () throws -> Void,
                    rollbackMaterial: () throws -> Void, rollbackAccount: () throws -> Void) throws {
        do {
            try saveMaterial()
        } catch {
            try? rollbackMaterial()
            throw error
        }
        do {
            try saveAccount()
        } catch {
            try? rollbackAccount()
            try? rollbackMaterial()
            throw error
        }
    }
}

enum SigningLocalError: Error {
    case keychain(OSStatus), storage, importLimit, invalidArchive, useRenewal, installUnverified
    case wrongTeam, notificationPermission, reminderMissing, renewalPending, missingAccountOrProfiles
    case readback, profileTeamMismatch, profileDeviceMismatch, profileDeviceUnknown, staleTask
    case mainAppHostsExtension
    case stripTunnelForbidden
    case renewalSuspended(SignedAppSuspension)
}
