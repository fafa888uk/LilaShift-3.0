// SPDX-License-Identifier: GPL-3.0-only
//
//  CloudBackupDeviceKey.swift
//  Device identity for cloud backup auto-binding. On first use
//  the app generates a P-256 signing keypair in the device
//  keychain (ThisDeviceOnly, never synchronised, never exported);
//  the public key is what the server pins to the device's backup
//  binding, and uploads / downloads / restores on such a binding
//  must carry a fresh signature from the private key. A UDID on
//  its own proves nothing — it is a claim, the key is the proof —
//  so a binding can never be collected by someone who merely
//  knows another device's UDID.
//

import CryptoKit
import Foundation
import Security

enum CloudBackupDeviceKey {
    private static let service = "com.fafa.lilashift.aurora.cloud-backup"
    private static let account = "device-signing-key-v1"

    private static func baseQuery() -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
         kSecAttrAccount: account, kSecAttrSynchronizable: false,
         kSecUseDataProtectionKeychain: true]
    }

    /// Loads the device signing key, creating and storing it on
    /// first use. Returns nil when the keychain is unavailable
    /// (locked / restricted): callers must treat that as "cannot
    /// prove this device", never as "no key needed".
    static func loadOrCreate() -> P256.Signing.PrivateKey? {
        var query = baseQuery()
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
           let data = found as? Data,
           let key = try? P256.Signing.PrivateKey(rawRepresentation: data) {
            return key
        }
        let key = P256.Signing.PrivateKey()
        var add = baseQuery()
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecValueData] = key.rawRepresentation
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return nil }
        return key
    }

    /// Base64 of the x9.63 uncompressed public key point — the
    /// form the server pins at auto-bind time.
    static func publicKeyBase64() -> String? {
        loadOrCreate()?.publicKey.x963Representation.base64EncodedString()
    }

    /// Signs the canonical proof string ("METHOD\nPATH\nTIMESTAMP")
    /// and returns the raw (r||s) signature as base64, matching the
    /// server's verifier. Nil when no key can be produced.
    static func proofSignature(method: String, path: String, timestamp: Int) -> String? {
        guard let key = loadOrCreate() else { return nil }
        let message = Data("\(method)\n\(path)\n\(timestamp)".utf8)
        guard let signature = try? key.signature(for: message) else { return nil }
        return signature.rawRepresentation.base64EncodedString()
    }
}

/// Whether this install may use cloud backup at all. Cloud backup
/// serves LilaShift's own certificate-signed customers only
/// (scope rule, 2027-01-01): the direct-install line and the
/// partner line both sign with profiles that carry this app's own
/// App Group, so its presence in the effective signature is the
/// client-side source classification. Anything else — a foreign
/// certificate, a free personal-team sign, an unreadable
/// signature — keeps cloud upload off entirely (local backup is
/// unaffected), and the server independently refuses bindings for
/// devices outside its own signed registry, so a modified client
/// cannot route around this.
enum CloudBackupSigningScope {
    static let ownGroup = "group.com.fafa.lilashift.aurora"

    static var isOurs: Bool {
        GXEntitlementsReader.signedAppGroups().contains(ownGroup)
    }
}
