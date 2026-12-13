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

    func identity() throws -> SigningIdentity {
        try SigningIdentity(archive: archive, password: password)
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

    static func save(_ material: SigningMaterial) throws {
        try prepare()
        let bytes = try PropertyListEncoder().encode(material)
        let sealed = try AES.GCM.seal(bytes, using: key(create: true), authenticating: Data(service.utf8))
        guard let combined = sealed.combined else { throw SigningLocalError.storage }
        try combined.write(to: folder.appendingPathComponent("material.bin"),
                           options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func load() throws -> SigningMaterial {
        let sealed = try AES.GCM.SealedBox(combined: Data(contentsOf: folder.appendingPathComponent("material.bin")))
        let bytes = try AES.GCM.open(sealed, using: key(create: false), authenticating: Data(service.utf8))
        return try PropertyListDecoder().decode(SigningMaterial.self, from: bytes)
    }

    static func erase() throws {
        let result = SecItemDelete(keyQuery as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw SigningLocalError.keychain(result) }
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }
}

enum SigningLocalError: Error {
    case keychain(OSStatus), storage, importLimit, invalidArchive, useRenewal, installUnverified
    case wrongTeam, notificationPermission, reminderMissing, renewalPending, missingAccountOrProfiles
}
