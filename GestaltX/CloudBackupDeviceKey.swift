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
/// (scope rule, 2027-01-01), so the effective signature's App
/// Groups are the client-side source classification. Anything else
/// — a foreign certificate, a free personal-team sign, an
/// unreadable signature — keeps cloud upload off entirely (local
/// backup is unaffected), and the server independently refuses
/// bindings for devices outside its own signed registry, so a
/// modified client cannot route around this.
///
/// The two house lines grant different groups, both measured
/// against production artifacts (2027-01-01):
/// - The direct-install line grants the team group
///   `group.com.yifansun.aurora`. The previous check looked only
///   for the app-declared group below, which that line never
///   grants, so direct-install customers were wrongly classified
///   as foreign and cloud backup stayed off for them.
/// - The partner line grants five groups of the shape
///   `group.<16 hex>.<1...5>` that share one random prefix per
///   issued certificate (measured across the partner-signed
///   builds in the install archive). The prefix differs per
///   certificate, so those groups cannot be enumerated in a set;
///   they are matched by shape instead.
enum CloudBackupSigningScope {
    /// Groups granted by name: the app-declared group and the
    /// direct-install line's team group.
    static let ownGroups: Set<String> = [
        "group.com.fafa.lilashift.aurora",
        "group.com.yifansun.aurora",
    ]

    /// One partner-line group family measured end to end on a
    /// real partner-signed install (all four components carried
    /// the same five groups). Other partner certificates use
    /// different random prefixes, which the shape check below
    /// covers; this family is pinned explicitly because it is
    /// the measured ground truth for the current fleet.
    static let measuredPartnerFamily: Set<String> = [
        "group.3f16bf4124bff8d5.1",
        "group.3f16bf4124bff8d5.2",
        "group.3f16bf4124bff8d5.3",
        "group.3f16bf4124bff8d5.4",
        "group.3f16bf4124bff8d5.5",
    ]

    static var isOurs: Bool {
        isOurs(signedGroups: GXEntitlementsReader.signedAppGroups())
    }

    static func isOurs(signedGroups: [String]) -> Bool {
        if signedGroups.contains(where: { ownGroups.contains($0) }) {
            return true
        }
        // The measured install carried all five on the main
        // app; accept the family at the same 4-of-5 threshold
        // the shape check uses.
        if measuredPartnerFamily.intersection(signedGroups).count >= 4 {
            return true
        }
        return matchesPartnerGroupShape(signedGroups)
    }

    /// Partner-line shape: at least four of the five slots
    /// `group.<same 16-hex prefix>.<1...5>` present. One shared
    /// prefix across that many slots does not occur in ordinary
    /// profiles, which carry the app's declared groups instead.
    static func matchesPartnerGroupShape(_ signedGroups: [String]) -> Bool {
        partnerFamilyPrefix(signedGroups: signedGroups) != nil
    }

    /// The shared prefix of a recognized partner group family
    /// (at least four of its five slots granted), or nil. The
    /// permission overview uses this to judge a device against
    /// its own signing line's family instead of demanding one
    /// fixed group name from every line.
    static func partnerFamilyPrefix(signedGroups: [String]) -> String? {
        var slotsByPrefix: [String: Set<Int>] = [:]
        for group in signedGroups {
            guard group.hasPrefix("group.") else { continue }
            let body = group.dropFirst("group.".count)
            let parts = body.split(separator: ".")
            guard parts.count == 2,
                  parts[0].count == 16,
                  parts[0].allSatisfy({ $0.isHexDigit && !$0.isUppercase }),
                  let slot = Int(parts[1]), (1...5).contains(slot)
            else { continue }
            slotsByPrefix[String(parts[0]), default: []].insert(slot)
        }
        return slotsByPrefix.first(where: { $0.value.count >= 4 })?.key
    }
}
