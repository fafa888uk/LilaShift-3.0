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
    var note: String?
    var id: String {
        get throws { try identity().fingerprint }
    }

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
    var certificateID: String?
    var state: AnisetteState
}

/// The directory, not a fallible index, is the source of membership.
/// Every file is authenticated under its own name. Selection is independent
/// of membership; losing it must never silently change a renewal identity.
final class SigningVault: @unchecked Sendable {
    private let root: URL
    private let key: (Bool) throws -> SymmetricKey
    private let namespace: String
    private let identify: (SigningMaterial) throws -> String
    private let lock = NSRecursiveLock()
    private let fm = FileManager.default
    private var selector: URL { root.appendingPathComponent("default.bin") }
    private var legacy: URL { root.appendingPathComponent("material.bin") }
    private let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]

    init(root: URL, namespace: String, identify: @escaping (SigningMaterial) throws -> String = { try $0.id },
         key: @escaping (Bool) throws -> SymmetricKey) {
        self.identify = identify
        self.root = root
        self.namespace = namespace
        self.key = key
    }

    private func file(_ id: String) throws -> URL {
        guard id.utf8.count == 64, id.allSatisfy({ $0.isHexDigit }) else {
            throw SigningLocalError.storage
        }
        return root.appendingPathComponent(id + ".identity")
    }

    private func raw(_ url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    private func open(_ url: URL, legacyFormat: Bool = false) throws -> Data {
        guard let data = try raw(url) else { throw SigningLocalError.certificateMissing }
        let secret = try key(false)
        let aad = legacyFormat ? namespace : namespace + "/" + url.lastPathComponent
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: secret,
                                    authenticating: Data(aad.utf8))
        } catch { throw SigningLocalError.damagedMaterial }
    }

    private func restore(_ old: Data?, _ url: URL) throws {
        if let old { try old.write(to: url, options: options) }
        else if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
    }

    private func put(_ bytes: Data, _ url: URL) throws {
        let old = try raw(url)
        let first = try ids().isEmpty && old == nil && !fm.fileExists(atPath: legacy.path)
        let aad = Data((namespace + "/" + url.lastPathComponent).utf8)
        guard let sealed = try AES.GCM.seal(bytes, using: key(first), authenticating: aad).combined
        else { throw SigningLocalError.storage }
        try sealed.write(to: url, options: options)
        do {
            guard try open(url) == bytes else { throw SigningLocalError.readback }
        } catch {
            try restore(old, url)
            throw error
        }
    }

    private func ids() throws -> [String] {
        try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "identity" }
            .map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }

    func migrate() throws {
        lock.lock(); defer { lock.unlock() }
        guard fm.fileExists(atPath: legacy.path) else { return }
        let old = try PropertyListDecoder().decode(SigningMaterial.self, from: open(legacy, legacyFormat: true))
        let id = try identify(old)
        if let existing = try raw(file(id)), !existing.isEmpty {
            guard try SigningStorage.materialMatches(load(id), old) else { throw SigningLocalError.readback }
            try select(id)
        } else {
            try save(old, id: id, makeDefault: true)
        }
        try fm.removeItem(at: legacy)
    }

    func inventory() throws -> (ids: [String], selected: String?) {
        lock.lock(); defer { lock.unlock() }
        try migrate()
        let all = try ids()
        let selected: String?
        do { selected = String(data: try open(selector), encoding: .utf8) }
        catch SigningLocalError.certificateMissing { selected = nil }
        catch SigningLocalError.damagedMaterial { selected = nil }
        return (all, selected.flatMap { all.contains($0) ? $0 : nil })
    }

    func load(_ id: String) throws -> SigningMaterial {
        lock.lock(); defer { lock.unlock() }
        return try PropertyListDecoder().decode(SigningMaterial.self, from: open(file(id)))
    }

    func select(_ id: String) throws {
        lock.lock(); defer { lock.unlock() }
        _ = try load(id)
        try put(Data(id.utf8), selector)
    }

    func save(_ value: SigningMaterial, id: String, makeDefault: Bool,
              commit: () throws -> Void = {}) throws {
        lock.lock(); defer { lock.unlock() }
        guard try identify(value) == id else { throw SigningLocalError.damagedMaterial }
        let url = try file(id)
        let before = try raw(url), prior = try raw(selector)
        try put(PropertyListEncoder().encode(value), url)
        do {
            guard try SigningStorage.materialMatches(load(id), value) else { throw SigningLocalError.readback }
            if makeDefault { try select(id) }
            try commit()
        } catch {
            try restore(before, url)
            if makeDefault { try restore(prior, selector) }
            throw error
        }
    }

    func remove(_ id: String, commit: () throws -> Void = {}) throws {
        lock.lock(); defer { lock.unlock() }
        let url = try file(id)
        let current = try inventory().selected
        let prior = try raw(selector)
        guard let original = try raw(url) else { throw SigningLocalError.certificateMissing }
        if current == id { try fm.removeItem(at: selector) }
        do {
            try fm.removeItem(at: url)
            try commit()
        } catch {
            if !fm.fileExists(atPath: url.path) { try restore(original, url) }
            if current == id { try restore(prior, selector) }
            throw error
        }
    }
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
            && lhs.deviceUDID == rhs.deviceUDID && lhs.note == rhs.note
    }

    static let vault = SigningVault(root: folder, namespace: service, key: { try key(create: $0) })

    static func save(_ material: SigningMaterial, makeDefault: Bool = true) throws {
        try prepare()
        try vault.migrate()
        try vault.save(material, id: material.id, makeDefault: makeDefault)
    }

    static func load(_ id: String? = nil) throws -> SigningMaterial {
        try prepare()
        let inventory = try vault.inventory()
        guard let selected = id ?? inventory.selected else { throw SigningLocalError.certificateMissing }
        return try vault.load(selected)
    }

    private static var accountQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: "apple-id-account", kSecAttrSynchronizable as String: false]
    }

    static func saveAccount(_ account: AppleIDAccount) throws {
        let prior = try readAccount()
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
        guard loadAccount() == account else { throw SigningLocalError.readback }
    }

    static func loadAccount() -> AppleIDAccount? { try? readAccount() }

    private static func readAccount() throws -> AppleIDAccount? {
        var query = accountQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var output: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &output)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = output as? Data else {
            throw SigningLocalError.keychain(status)
        }
        return try PropertyListDecoder().decode(AppleIDAccount.self, from: bytes)
    }

    static func commit(material: SigningMaterial, account: AppleIDAccount,
                       priorMaterial: SigningMaterial?, priorAccount: AppleIDAccount?,
                       makeDefault: Bool = true) throws {
        try prepare()
        try vault.migrate()
        var bound = account
        bound.certificateID = try material.id
        try vault.save(material, id: material.id, makeDefault: makeDefault) {
            try saveAccount(bound)
        }
    }

    static func removeCertificate(_ id: String) throws {
        try vault.remove(id) {
            if try readAccount()?.certificateID == id { try eraseAccount() }
        }
    }

    static func eraseAccount() throws {
        let result = SecItemDelete(accountQuery as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else {
            throw SigningLocalError.keychain(result)
        }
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
    case certificateMissing, damagedMaterial
    case renewalSuspended(SignedAppSuspension)
}
