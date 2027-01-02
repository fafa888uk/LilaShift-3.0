// SPDX-License-Identifier: GPL-3.0-only
//
//  CloudBackup.swift
//  6.4: cloud backup — the sandbox backup library, encrypted on
//  this device with AES-256-GCM (CryptoKit) and stored as
//  ciphertext on the install site, so deleting and reinstalling
//  the app no longer loses the records a restore depends on.
//
//  Trust shape, stated plainly because the page copy repeats it:
//  - The encryption key is generated on device and lives only
//    in the Keychain (iCloud-Keychain-synchronizable, so the
//    user's other devices on the same Apple ID can hold it too).
//    The server never sees the key or any plaintext. Lose the
//    key and the cloud copies are undecryptable — by design.
//  - The server side recognises devices through the install
//    site's existing registry: a one-time binding code is issued
//    only from an already-recognised device page, and exchanges
//    for a per-device Bearer token kept in this Keychain
//    (ThisDeviceOnly). Backups are bound to that device record;
//    another device cannot claim them without the recognised
//    page issuing a fresh code.
//  - Signing shapes differ honestly: the official install
//    (dedicated ID) keeps its Keychain group across reinstalls,
//    so key and token survive. Other signing can land in a
//    different Keychain group after a reinstall, making the key
//    unreadable; the page detects "cloud backup exists but no
//    key" and routes the user to the export-file path instead of
//    pretending restore will work.
//  - The manual route is the same envelope in a file: export the
//    encrypted backup (and, separately, the key file) and import
//    both after a reinstall. One format, two transports.

import CryptoKit
import Foundation
import Security
import ZIPFoundation

enum CloudBackupError: Equatable, LocalizedError {
    case keyUnavailable
    case unbindPending
    case transferBusy
    case uploadUnverified
    case pendingNotOnServer
    case exportUnverified
    case encryptionFailed
    case decryptionFailed
    case invalidPackage
    case notBound
    case unauthorized
    case changedSelection
    case noContent
    case scopeChanged
    case bindingChanged
    case bindCodeExpired
    case bindCodeInvalid
    case autoBindUnavailable
    case bindingKeyConflict
    case bindingProofRequired
    case server(status: Int)

    var errorDescription: String? {
        switch self {
        case .keyUnavailable:
            return L("The cloud backup key is not available in this device's Keychain.")
        case .noContent:
            return LilaCopy.localized("所选范围暂无内容。请先创建本机配置备份，或勾选紫序偏好。", "Nothing to back up. Save a local configuration or include LilaShift preferences.")
        case .scopeChanged:
            return LilaCopy.localized("备份范围已更改，请核对后重新备份。", "Backup scope changed. Review it and try again.")
        case .transferBusy:
            return LilaCopy.localized("正在处理另一项备份操作，请稍后再试。", "Another backup operation is in progress. Try again shortly.")
        case .uploadUnverified:
            return LilaCopy.localized("云端备份尚未回读核实。请先保留本机备份，本次未记为成功。",
                                      "Cloud readback is unconfirmed. Keep your local backup. This upload is not marked as verified.")
        case .pendingNotOnServer:
            return LilaCopy.localized("上次上传没有到达云端，已清除待核实记录，请重新备份。",
                                      "The last upload never reached the cloud. Its pending record was cleared — please back up again.")
        case .exportUnverified:
            return LilaCopy.localized("导出文件回读未通过，请检查可用空间后重试。",
                                      "The exported file did not verify. Check free space and retry.")
        case .unbindPending:
            return LilaCopy.localized("云端已解绑，本机凭据清理失败，请解锁设备再试。",
                                      "Cloud unbound, but local credential removal failed. Unlock and retry.")
        case .encryptionFailed:
            return LilaCopy.localized("备份加密失败，未上传。", "Encryption failed. Nothing was uploaded.")
        case .decryptionFailed:
            return L("The backup could not be decrypted. No changes were made.")
        case .invalidPackage:
            return L("The selected file is not a valid cloud backup, or an item failed its SHA-256 check.")
        case .notBound:
            return L("This device is not bound for cloud backup yet.")
        case .unauthorized:
            return L("The server did not accept this device's cloud backup token. Bind the device again.")
        case .bindingChanged:
            return LilaCopy.localized("云备份绑定已变化，请刷新并重新确认操作。",
                                      "The cloud binding changed. Refresh and confirm again.")
        case .changedSelection:
            return LilaCopy.localized("绑定或备份记录已变化。请刷新列表后重新选择。", "The binding or version changed. Refresh and choose a backup again.")
        case .bindCodeExpired:
            return LilaCopy.localized("绑定码已过期（30 分钟有效）。回设备页重新生成一个，再回来输入。",
                                      "The binding code has expired (valid for 30 minutes). Generate a new one on your device page, then enter it here.")
        case .bindCodeInvalid:
            return LilaCopy.localized("绑定码不正确或已被使用。请核对后重试，或回设备页重新生成。",
                                      "The binding code is incorrect or has already been used. Check it and try again, or generate a new one on your device page.")
        case .server(let status):
            return String(format: L("The cloud backup server returned an error (%d)."), status)
        case .autoBindUnavailable:
            return LilaCopy.localized("本机设备未在紫序签名服务登记，无法自动绑定。证书签名安装的用户会自动完成绑定；其他情况请用安装页的绑定码。",
                                      "This device is not registered with the LilaShift signing service, so auto-binding is unavailable. Certificate-signed installs bind automatically; otherwise use a binding code from the install page.")
        case .bindingKeyConflict:
            return LilaCopy.localized("这台设备的云备份已绑定另一把设备密钥。换机或重装系统后如需恢复，请先在原设备解绑，或用安装页绑定码重新绑定。",
                                      "This device's cloud backup is bound to a different device key. Unbind on the original device first, or bind again with a code from the install page.")
        case .bindingProofRequired:
            return LilaCopy.localized("已有绑定需要先出示现行凭据才能补钉设备密钥，请重新打开本页后再试。",
                                      "The existing binding must present its current credential before a device key can be pinned. Reopen this page and try again.")
        }
    }

    /// The reason shown for a failed cloud step, on the backup
    /// page and in the automatic pass's persistent failure slot
    /// alike. A transport timeout is not a failed backup — the
    /// network path stalled and the outcome is simply unconfirmed
    /// (the backup may well have landed) — so it gets its own
    /// copy instead of the raw URLError text. Every other error
    /// keeps the established description.
    static func failureReason(for error: Error) -> String {
        if let transport = error as? URLError, transport.code == .timedOut {
            return LilaCopy.localized("网络响应慢，本次结果未确认，请稍后刷新查看。",
                                      "The network was slow to respond, so this result is unconfirmed. Refresh in a moment to check.")
        }
        return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

// MARK: - Keychain (key + device token)

enum CloudBackupKeyStore {
    private static let service = "com.fafa.lilashift.aurora.cloud-backup"
    private static let keyAccount = "encryption-key-v1"
    private static let tokenAccount = "backup-token-v1"
    private static let lock = NSLock()

    private static func baseQuery(account: String, synchronizable: Bool) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
         kSecAttrAccount: account, kSecAttrSynchronizable: synchronizable,
         kSecUseDataProtectionKeychain: true]
    }

    private static func read(account: String, synchronizable: Bool) -> Data? {
        var query = baseQuery(account: account, synchronizable: synchronizable)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
              let data = found as? Data else { return nil }
        return data
    }

    /// Writes and proves the write by reading it back (DeviceAnchor
    /// discipline): a caller promising "this survives" must know
    /// when it did not land.
    @discardableResult
    private static func write(account: String, synchronizable: Bool,
                              accessible: CFString, data: Data) -> Bool {
        var add = baseQuery(account: account, synchronizable: synchronizable)
        add[kSecAttrAccessible] = accessible
        add[kSecValueData] = data
        // A concurrent new binding must never be overwritten by an old window.
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return false }
        return read(account: account, synchronizable: synchronizable) == data
    }

    // A locked or unavailable Keychain is not evidence of absence.
    private static func confirmedMissing(account: String, synchronizable: Bool) -> Bool {
        var query = baseQuery(account: account, synchronizable: synchronizable)
        query[kSecMatchLimit] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecItemNotFound
    }

    private static func remove(account: String, synchronizable: Bool) -> Bool {
        let status = SecItemDelete(baseQuery(account: account, synchronizable: synchronizable) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { return false }
        return confirmedMissing(account: account, synchronizable: synchronizable)
    }

    // MARK: Encryption key (synchronizable: iCloud Keychain carries
    // it to the same Apple ID's devices and back after a reinstall)

    /// Unlocked reader for the key item; callers hold `lock`.
    private static func readKeyUnlocked() -> SymmetricKey? {
        guard let data = read(account: keyAccount, synchronizable: true),
              data.count == 32 else { return nil }
        return SymmetricKey(data: data)
    }

    static func loadKey() -> SymmetricKey? {
        lock.lock(); defer { lock.unlock() }
        return readKeyUnlocked()
    }

    /// Loads the key, creating and storing one on first use.
    /// Returns nil when the Keychain refuses the write — the
    /// caller must surface that, never report a backup as safe.
    static func ensureKey() -> SymmetricKey? {
        if let key = loadKey() { return key }
        lock.lock(); defer { lock.unlock() }
        if let key = readKeyUnlocked() { return key }
        guard confirmedMissing(account: keyAccount, synchronizable: true) else { return nil }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        // Creation is add-only. A locked or unavailable Keychain
        // must not cause a key replacement, even during iCloud sync.
        var add = baseQuery(account: keyAccount, synchronizable: true)
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        add[kSecValueData] = data
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem { return readKeyUnlocked() }
        guard status == errSecSuccess,
              read(account: keyAccount, synchronizable: true) == data else { return nil }
        return key
    }

    static func keyData() -> Data? {
        lock.lock(); defer { lock.unlock() }
        return read(account: keyAccount, synchronizable: true)
    }

    /// Imports a key exported from another install. 32 raw bytes.
    @discardableResult
    static func importKey(data: Data, replacing expectedDigest: String? = nil) -> Bool {
        guard data.count == 32 else { return false }
        lock.lock(); defer { lock.unlock() }
        if let old = read(account: keyAccount, synchronizable: true) {
            if old == data { return true }
            // A key that changed while the confirmation dialog was visible
            // has never been approved for replacement.
            guard expectedDigest == BackupEngine.sha256Hex(of: old) else { return false }
            let change: [CFString: Any] = [kSecValueData: data]
            let query = baseQuery(account: keyAccount, synchronizable: true)
            guard SecItemUpdate(query as CFDictionary, change as CFDictionary) == errSecSuccess else { return false }
        } else {
            guard expectedDigest == nil, confirmedMissing(account: keyAccount, synchronizable: true) else {
                return false
            }
            // Do not replace a synchronised item which just arrived.
            var add = baseQuery(account: keyAccount, synchronizable: true)
            add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
            add[kSecValueData] = data
            guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return false }
        }
        guard read(account: keyAccount, synchronizable: true) == data else { return false }
        return CloudBackupAuto.clearEvidence()
    }

    // MARK: Device token (ThisDeviceOnly: bound to this device's
    // install-site record; a reinstall that loses it rebinds via a
    // fresh one-time code from the recognised device page)

    private struct TokenRecord: Codable {
        let token: String
        let deviceTail: String
    }

    static func canBindNewToken() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return confirmedMissing(account: tokenAccount, synchronizable: false)
    }

    static func loadToken() -> (token: String, deviceTail: String)? {
        lock.lock(); defer { lock.unlock() }
        guard let data = read(account: tokenAccount, synchronizable: false),
              let record = try? JSONDecoder().decode(TokenRecord.self, from: data) else { return nil }
        return (record.token, record.deviceTail)
    }

    @discardableResult
    static func storeToken(_ token: String, deviceTail: String) -> Bool {
        guard let data = try? JSONEncoder().encode(TokenRecord(token: token, deviceTail: deviceTail)) else { return false }
        lock.lock(); defer { lock.unlock() }
        guard confirmedMissing(account: tokenAccount, synchronizable: false),
              write(account: tokenAccount, synchronizable: false,
                    accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, data: data) else { return false }
        return CloudBackupAuto.clearEvidence()
    }

    // MARK: Binding kind (auto-bind proof + consent)

    private static let proofRequiredKey = "cloudBackup.proofRequired"
    private static let autoBindConsentKey = "cloudBackup.autoBindConsented"

    /// True when the current binding is pinned to the device key
    /// and every request must carry a device signature. Set by
    /// auto-bind; cleared when a token is removed.
    static var proofRequired: Bool {
        get { UserDefaults.standard.bool(forKey: proofRequiredKey) }
        set { UserDefaults.standard.set(newValue, forKey: proofRequiredKey) }
    }

    /// The user's explicit opt-in for automatic binding (the
    /// backup page's auto-bind switch). Auto-bind never runs
    /// without it: binding uploads personal data, so the first
    /// enable is a deliberate act, not a default.
    static var autoBindConsented: Bool {
        get { UserDefaults.standard.bool(forKey: autoBindConsentKey) }
        set { UserDefaults.standard.set(newValue, forKey: autoBindConsentKey) }
    }

    @discardableResult static func clearToken(matching expected: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let data = read(account: tokenAccount, synchronizable: false),
              let record = try? JSONDecoder().decode(TokenRecord.self, from: data),
              record.token == expected,
              remove(account: tokenAccount, synchronizable: false) else { return false }
        proofRequired = false
        return CloudBackupAuto.clearEvidence()
    }
}

// MARK: - Envelope crypto

enum CloudBackupCrypto {
    static let formatID = "lilashift.cloud-backup"

    struct Envelope: Codable {
        let format: String
        let formatVersion: Int
        let algorithm: String
        let createdAt: String
        let appVersion: String?
        let ciphertext: String
    }

    static func seal(_ plaintext: Data, key: SymmetricKey) throws -> Data {
        guard !plaintext.isEmpty, plaintext.count <= CloudBackupPackage.maxPayloadBytes else {
            throw CloudBackupError.invalidPackage
        }
        let box = try AES.GCM.seal(plaintext, using: key)
        guard let combined = box.combined else { throw CloudBackupError.encryptionFailed }
        let envelope = Envelope(
            format: formatID, formatVersion: 1, algorithm: "AES-256-GCM",
            createdAt: ISO8601DateFormatter().string(from: Date()),
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
            ciphertext: combined.base64EncodedString())
        return try JSONEncoder().encode(envelope)
    }

    /// A wrong key or damaged ciphertext throws `decryptionFailed`
    /// before anything is written anywhere — a failed open never
    /// touches local state.
    static func open(_ envelopeData: Data, key: SymmetricKey) throws -> Data {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: envelopeData),
              envelope.format == formatID, envelope.formatVersion == 1,
              envelope.algorithm == "AES-256-GCM",
              let combined = Data(base64Encoded: envelope.ciphertext),
              combined.count > 28, combined.count <= CloudBackupPackage.maxPayloadBytes + 28 else {
            throw CloudBackupError.invalidPackage
        }
        do {
            return try AES.GCM.open(try AES.GCM.SealedBox(combined: combined), using: key)
        } catch {
            throw CloudBackupError.decryptionFailed
        }
    }
}

// MARK: - Payload package (same collection as the local backups)

/// Personal choices stay on this installation. The device backup library is
/// always included; optional sections apply to future encrypted packages only.
struct CloudBackupScope: OptionSet, Equatable, Sendable {
    let rawValue: Int
    static let preferences = Self(rawValue: 1)
    static let recovery = Self(rawValue: 2)
    static let layoutIndex = Self(rawValue: 4)
    static let all: Self = [.preferences, .recovery, .layoutIndex]
    static let defaultsKey = "cloudBackup.optionalSections.v1"
    static func current(in defaults: UserDefaults = .standard) -> Self {
        guard let stored = defaults.object(forKey: defaultsKey) else { return .all }
        guard let mask = stored as? Int else { return [] }
        return mask >= 0 ? Self(rawValue: mask).intersection(.all) : []
    }
}

enum CloudBackupPackage {
    static let libraryRevisionKey = "cloudBackup.libraryRevision"
    static let formatID = "lilashift.cloud-backup-payload"
    static let maxPayloadBytes = 25 * 1024 * 1024

    struct Item: Codable, Equatable, Sendable {
        let path: String
        let byteCount: Int
        let sha256: String
        let kind: String
    }

    struct Manifest: Codable, Equatable, Sendable {
        let format: String
        let formatVersion: Int
        let createdAt: Date
        let appVersion: String?
        let items: [Item]
    }

    struct ApplyReport: Equatable, Sendable {
        var installedBackups: Int = 0
        var skippedLibraryFiles: Int = 0
        var originalValuesInstalled: Bool = false
        var preferencesApplied: Bool = false
        var preferencesAlreadyMatched = false
        var journalPending = false
        var identityRestored: Bool = false
        var identityUnconfirmed = false
        var preferenceRestoreIncomplete = false
        var recognitionUnconfirmed = false
    }

    /// Builds the payload from the same collection the local
    /// backup surfaces use — Gestalt backup records with their
    /// sidecars and the original-values snapshot (via
    /// GestaltFileStore), the portable preferences snapshot, the
    /// Siri identity backup and the Home Screen layout index —
    /// then verifies the finished archive by re-reading it
    /// (FullBackupPackage discipline).
    static func buildPayload() async throws -> Data {
        let scope = CloudBackupScope.current()
        var items: [Item] = []
        var payloads: [(path: String, data: Data)] = []
        func add(_ path: String, _ data: Data, _ kind: String) {
            items.append(Item(path: path, byteCount: data.count,
                              sha256: BackupEngine.sha256Hex(of: data), kind: kind))
            payloads.append((path, data))
        }
        let store = GestaltFileStore.live()
        for file in try await store.cloudBackupLibraryFiles() {
            let kind = file.filename == "OriginalValues.plist" ? "original-values"
                : file.filename.hasSuffix(".json") ? "gestalt-record" : "gestalt-backup"
            add("gestalt/" + file.filename, file.data, kind)
        }
        if scope.contains(.preferences) {
            let preferences = LilaPreferenceStore.shared
            let exported = try await preferences.files.export(try preferences.snapshot())
            add("preferences.json", exported, "preferences")
        }
        if scope.contains(.recovery), let identity = R2IdentityBackupStore.load() {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            add("identity.json", try encoder.encode(identity), "identity-backup")
        }
        if scope.contains(.layoutIndex), let slots = try? HomeLayoutStore.listSlots(), !slots.isEmpty {
            let index = slots.map { slot in
                ["id": slot.id.uuidString, "name": slot.manifest.name,
                 "createdAt": ISO8601DateFormatter().string(from: slot.manifest.createdAt)]
            }
            if let data = try? JSONSerialization.data(withJSONObject: index, options: [.sortedKeys]) {
                add("layout/index.json", data, "layout-index")
            }
        }
        try Task.checkCancellation()
        guard items.contains(where: { $0.kind != "layout-index" }) else { throw CloudBackupError.noContent }
        let manifest = Manifest(format: formatID, formatVersion: 1, createdAt: Date(),
                                appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                                items: items)
        let manifestData = try JSONEncoder().encode(manifest)
        var remaining = maxPayloadBytes - manifestData.count
        guard remaining >= 0 else { throw CloudBackupError.invalidPackage }
        for payload in payloads {
            guard payload.data.count <= remaining else { throw CloudBackupError.invalidPackage }
            remaining -= payload.data.count
        }
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: staging) }
        let archive = try Archive(url: staging, accessMode: .create)
        func addEntry(_ path: String, _ data: Data) throws {
            try archive.addEntry(with: path, type: .file,
                                 uncompressedSize: Int64(data.count),
                                 compressionMethod: .deflate) { offset, count in
                let start = Int(offset)
                let end = min(start + count, data.count)
                guard start < end else { return Data() }
                return data.subdata(in: start..<end)
            }
        }
        try addEntry("manifest.json", manifestData)
        for payload in payloads {
            try Task.checkCancellation()
            try addEntry(payload.path, payload.data)
        }
        guard scope == CloudBackupScope.current() else { throw CloudBackupError.scopeChanged }
        let data = try Data(contentsOf: staging)
        _ = try verify(data)
        return data
    }

    /// Validates a payload: manifest shape, every item's byte
    /// count and SHA-256, and a GestaltDocument parse of each
    /// Gestalt backup payload. Throws before anything is applied.
    static func verify(_ zipData: Data) throws -> Manifest {
        try verifiedManifest(in: extract(zipData))
    }

    private static func verifiedManifest(in files: [String: Data]) throws -> Manifest {
        guard let manifestData = files["manifest.json"],
              let manifest = try? JSONDecoder().decode(Manifest.self, from: manifestData),
              manifest.format == formatID, manifest.formatVersion == 1,
              !manifest.items.isEmpty,
              Set(manifest.items.map(\.path)) == Set(files.keys).subtracting(["manifest.json"])
        else { throw CloudBackupError.invalidPackage }
        for item in manifest.items {
            let expected: String
            switch item.path {
            case "identity.json": expected = "identity-backup"
            case "layout/index.json": expected = "layout-index"
            case "preferences.json": expected = "preferences"
            case "gestalt/OriginalValues.plist": expected = "original-values"
            default:
                let filename = String(item.path.dropFirst("gestalt/".count))
                guard item.path.hasPrefix("gestalt/"), !filename.contains("/"), !filename.contains("\\"),
                      filename.hasSuffix(".plist") || filename.hasSuffix(".json")
                else { throw CloudBackupError.invalidPackage }
                expected = filename.hasSuffix(".json") ? "gestalt-record" : "gestalt-backup"
            }
            guard item.kind == expected, let data = files[item.path], data.count == item.byteCount,
                  BackupEngine.sha256Hex(of: data) == item.sha256 else {
                throw CloudBackupError.invalidPackage
            }
            if item.kind == "gestalt-backup" {
                guard (try? GestaltDocument(data: data)) != nil else {
                    throw CloudBackupError.invalidPackage
                }
            }
        }
        guard files.count == manifest.items.count + 1 else {
            throw CloudBackupError.invalidPackage
        }
        return manifest
    }

    private static func extract(_ zipData: Data) throws -> [String: Data] {
        guard zipData.count <= maxPayloadBytes else { throw CloudBackupError.invalidPackage }
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: staging) }
        try zipData.write(to: staging, options: [.atomic])
        let archive = try Archive(url: staging, accessMode: .read)
        var files: [String: Data] = [:]
        var remaining = maxPayloadBytes
        for entry in archive {
            try Task.checkCancellation()
            guard files.count < 4096, entry.path.utf8.count <= 255,
                  entry.type == .file, files[entry.path] == nil,
                  entry.uncompressedSize <= UInt64(remaining) else { throw CloudBackupError.invalidPackage }
            var bytes = Data()
            _ = try archive.extract(entry, bufferSize: 64 * 1024) { chunk in
                guard chunk.count <= remaining else {
                    throw CloudBackupError.invalidPackage
                }
                remaining -= chunk.count
                bytes.append(chunk)
            }
            guard UInt64(bytes.count) == entry.uncompressedSize else { throw CloudBackupError.invalidPackage }
            files[entry.path] = bytes
        }
        return files
    }

    /// Content identity for auto-backup change detection: the
    /// item digests, not the zip bytes (zip metadata and the
    /// manifest timestamp change on every build).
    static func contentDigest(_ zipData: Data) -> String? {
        guard let files = try? extract(zipData),
              let manifest = try? verifiedManifest(in: files) else { return nil }
        // Use the verified content, not the wall-clock time embedded in
        // preferences.json or the order of the file-system enumeration.
        var rows: [[String]] = []
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        for item in manifest.items.sorted(by: { $0.path < $1.path }) {
            var digest = item.sha256
            if item.path == "preferences.json" {
                guard let data = files[item.path],
                      let preferences = try? LilaPreferenceBackup.decode(data),
                      let stable = try? encoder.encode(preferences.payload.entries) else { return nil }
                digest = BackupEngine.sha256Hex(of: stable)
            }
            rows.append([item.path, item.kind, digest])
        }
        guard let data = try? encoder.encode(rows) else { return nil }
        return BackupEngine.sha256Hex(of: data)
    }

    /// Applies a verified payload through the existing owners:
    /// Gestalt records land in the backup library (the Backups
    /// page's verified restore pipeline takes it from there — the
    /// live cache is never written here), preferences go through
    /// LilaPreferenceStore's preview/restore, and the identity
    /// backup returns through its Keychain mirror, only when no
    /// local identity backup exists (never overwritten).
    static func apply(_ zipData: Data) async throws -> ApplyReport {
        let files = try extract(zipData)
        let manifest = try verifiedManifest(in: files)
        // Preflight optional sections before installing library records.
        var preferences: LilaPreferencePreview?
        if let data = files["preferences.json"] {
            preferences = try await LilaPreferenceStore.shared.preview(data)
        }
        let identity = try files["identity.json"].map { try JSONDecoder().decode(R2IdentityBackup.self, from: $0) }
        try Task.checkCancellation()
        var report = ApplyReport()
        let gestaltFiles: [(filename: String, data: Data)] = manifest.items
            .filter { $0.path.hasPrefix("gestalt/") }
            .compactMap { item in
                files[item.path].map { (String(item.path.dropFirst("gestalt/".count)), $0) }
            }
        if !gestaltFiles.isEmpty {
            let result = try await GestaltFileStore.live()
                .installCloudBackupLibraryFiles(gestaltFiles)
            report.installedBackups = result.installed
                .filter { $0.hasSuffix(".plist") && $0 != "OriginalValues.plist" }.count
            report.originalValuesInstalled = result.installed.contains("OriginalValues.plist")
            report.skippedLibraryFiles = result.skipped.count
            if !result.installed.isEmpty {
                UserDefaults.standard.set(UUID().uuidString, forKey: libraryRevisionKey)
            }
        }
        if let preferences {
            do {
                switch try await LilaPreferenceStore.shared.restore(preferences) {
                case .applied: report.preferencesApplied = true
                case .alreadyMatching: report.preferencesAlreadyMatched = true
                case .alreadyMatchingJournalPending:
                    report.preferencesAlreadyMatched = true
                    report.journalPending = true
                }
            } catch {
                // These library files have already been read back and committed.
                // Never present that as a clean failure with no changes, nor
                // continue into identity restore after a failed preference write.
                guard report.installedBackups > 0 || report.originalValuesInstalled else { throw error }
                report.preferenceRestoreIncomplete = true
            }
        }
        if let record = identity, !report.preferenceRestoreIncomplete,
           case .missing = R2IdentityBackupStore.status() {
            report.identityRestored = DeviceAnchor.preserveOrInsertMirror(record)
                && R2IdentityBackupStore.recoverMirrorIfNeeded()
                && R2IdentityBackupStore.load() == record
            report.identityUnconfirmed = !report.identityRestored
        }
        if let records = try? await GestaltFileStore.live().backups() {
            let entries = records.map { DeviceAnchor.ManifestEntry(name: $0.reason, savedAt: $0.date) }
            if !entries.isEmpty {
                let stored = DeviceAnchor.updateBackupManifest(entries)
                let confirmed = Set(DeviceAnchor.backupManifest())
                report.recognitionUnconfirmed = !stored || !entries.allSatisfy { confirmed.contains($0) }
            }
        } else {
            report.recognitionUnconfirmed = true
        }
        return report
    }
}

// MARK: - Server (install site, ciphertext only)

/// A request may reach storage even if its response never reaches this phone.
/// Journal only locally derived digests and length *before* sending any bytes.
/// A lost response is resolved by GET, never by a blind second upload.
struct CloudUploadIntent: Codable, Equatable, Sendable {
    let size: Int
    let envelopeDigest: String
    let contentDigest: String
    private let binding: String

    init(envelope: Data, contentDigest: String, token: String) throws {
        guard !token.isEmpty, !contentDigest.isEmpty, !envelope.isEmpty,
              envelope.count <= CloudBackupPackage.maxPayloadBytes * 2 else {
            throw CloudBackupError.uploadUnverified
        }
        self.size = envelope.count
        self.envelopeDigest = BackupEngine.sha256Hex(of: envelope)
        self.contentDigest = contentDigest
        self.binding = BackupEngine.sha256Hex(of: Data(token.utf8))
    }

    func belongs(to token: String) -> Bool {
        !token.isEmpty && binding == BackupEngine.sha256Hex(of: Data(token.utf8))
    }

    func stage(in defaults: UserDefaults) throws -> Data {
        let data = try JSONEncoder().encode(self)
        defaults.set(data, forKey: CloudBackupAuto.pendingUploadKey)
        guard defaults.data(forKey: CloudBackupAuto.pendingUploadKey) == data else {
            throw CloudBackupError.uploadUnverified
        }
        return data
    }

    func matches(_ downloaded: Data, token: String) -> Bool {
        belongs(to: token) && size > 0 && downloaded.count == size
            && BackupEngine.sha256Hex(of: downloaded) == envelopeDigest
    }

    /// Only outcomes known not to have sent the body may clear the intent.
    /// A timeout or cancellation is ambiguous, even if no response was received.
    /// Local failures raised by `send` before it reaches the network call
    /// (missing key, changed or missing binding, unbuildable request) are
    /// just as certain: the request was never put on the wire, so keeping
    /// the intent would journal a ghost upload that can never be confirmed.
    static func definitelyUnsent(_ error: Error) -> Bool {
        if let failure = error as? CloudBackupError {
            switch failure {
            case .keyUnavailable, .bindingChanged, .notBound, .invalidPackage:
                return true
            default:
                return false
            }
        }
        guard let transport = error as? URLError else { return false }
        switch transport.code {
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .notConnectedToInternet:
            return true
        default:
            return false
        }
    }

    static func undoUnsent(_ pending: Data, previous: Data?, in defaults: UserDefaults) throws {
        let name = CloudBackupAuto.pendingUploadKey
        guard defaults.data(forKey: name) == pending else { throw CloudBackupError.uploadUnverified }
        if let previous { defaults.set(previous, forKey: name) }
        else { defaults.removeObject(forKey: name) }
        guard defaults.data(forKey: name) == previous else { throw CloudBackupError.uploadUnverified }
    }
}

/// No token, key, device identity or backup content is kept in this receipt.
/// Only a GET of the exact version, never "latest" or a size-only response,
/// is allowed to advance the verified upload and change-detection markers.
struct CloudUploadReceipt: Codable, Equatable, Sendable {
    let version: Int
    private let intent: CloudUploadIntent
    var contentDigest: String { intent.contentDigest }

    init(version: Int, size: Int, intent: CloudUploadIntent) throws {
        guard version > 0, size > 0, size == intent.size else {
            throw CloudBackupError.uploadUnverified
        }
        self.version = version
        self.intent = intent
    }

    func belongs(to token: String) -> Bool {
        version > 0 && intent.size > 0 && intent.size <= CloudBackupPackage.maxPayloadBytes * 2
            && !intent.contentDigest.isEmpty && intent.belongs(to: token)
    }

    /// The list-row counterpart of `CloudUploadIntent.matches`: a listed
    /// version counts as this receipt's upload only when the version
    /// number, the envelope size and the binding all agree, and — when
    /// the server reports the stored envelope's SHA-256 — that digest
    /// agrees too. A row that matches on version alone (or on size
    /// alone) is not evidence this upload is still on the server.
    func matchesListedVersion(_ row: CloudBackupService.RemoteVersion, token: String) -> Bool {
        row.version == version && row.size == intent.size && row.belongs(to: token)
            && (row.sha256.map { $0.lowercased() == intent.envelopeDigest.lowercased() } ?? true)
    }

    func stage(in defaults: UserDefaults) throws {
        let bytes = try JSONEncoder().encode(self)
        defaults.set(bytes, forKey: CloudBackupAuto.pendingUploadKey)
        guard defaults.data(forKey: CloudBackupAuto.pendingUploadKey) == bytes else {
            throw CloudBackupError.uploadUnverified
        }
    }

    /// Both a normal response and a lost response must prove the same thing:
    /// the exact bytes are readable with the *current* key and describe the
    /// intended files. Never apply the payload just to verify a receipt.
    func confirm(_ downloaded: Data, token: String, key: SymmetricKey, in defaults: UserDefaults,
                 recovering original: Data? = nil, isCurrent: () -> Bool) throws {
        try Task.checkCancellation()
        guard belongs(to: token), intent.matches(downloaded, token: token),
              let pending = defaults.data(forKey: CloudBackupAuto.pendingUploadKey) else {
            throw CloudBackupError.uploadUnverified
        }
        if let original {
            guard original == pending,
                  (try? JSONDecoder().decode(CloudUploadIntent.self, from: pending)) == intent else {
                throw CloudBackupError.uploadUnverified
            }
        } else {
            guard (try? JSONDecoder().decode(Self.self, from: pending)) == self else {
                throw CloudBackupError.uploadUnverified
            }
        }
        let payload = try CloudBackupCrypto.open(downloaded, key: key)
        guard CloudBackupPackage.contentDigest(payload) == intent.contentDigest else {
            throw CloudBackupError.uploadUnverified
        }
        try Task.checkCancellation()
        guard isCurrent(), defaults.data(forKey: CloudBackupAuto.pendingUploadKey) == pending else {
            throw CloudBackupError.uploadUnverified
        }
        let time = Date().timeIntervalSince1970
        defaults.set(contentDigest, forKey: CloudBackupAuto.digestDefaultsKey)
        defaults.set(time, forKey: CloudBackupAuto.confirmedUploadKey)
        defaults.set(version, forKey: CloudBackupAuto.confirmedVersionKey)
        guard defaults.integer(forKey: CloudBackupAuto.confirmedVersionKey) == version,
              defaults.string(forKey: CloudBackupAuto.digestDefaultsKey) == contentDigest,
              defaults.double(forKey: CloudBackupAuto.confirmedUploadKey) == time else {
            throw CloudBackupError.uploadUnverified
        }
        defaults.removeObject(forKey: CloudBackupAuto.pendingUploadKey)
        guard defaults.object(forKey: CloudBackupAuto.pendingUploadKey) == nil else {
            throw CloudBackupError.uploadUnverified
        }
    }
}

enum CloudBackupService {
    /// Confirm against the binding that supplied the visible version list.
    static func identity(_ token: String) -> String {
        BackupEngine.sha256Hex(of: Data(token.utf8))
    }

    static func verifyBinding(_ expected: String?, currentToken: String?) throws {
        guard let currentToken, !currentToken.isEmpty else { throw CloudBackupError.notBound }
        guard let expected, expected == identity(currentToken) else { throw CloudBackupError.bindingChanged }
    }

    static func confirmedToken(_ expected: String, currentToken: String?) throws -> String {
        guard let currentToken, !currentToken.isEmpty else { throw CloudBackupError.notBound }
        try verifyBinding(expected, currentToken: currentToken)
        return currentToken
    }

    struct RemoteVersion: Codable, Equatable, Identifiable, Sendable {
        let version: Int
        let createdAt: Double
        let size: Int
        let appVersion: String
        /// SHA-256 of the stored ciphertext envelope, as reported
        /// by the server; nil for servers that predate the field.
        let sha256: String?
        // Local-only selection evidence. Never decoded from the server or sent back.
        private(set) var bindingID: String? = nil

        func scoped(to token: String) -> Self {
            var copy = self
            copy.bindingID = CloudBackupService.identity(token)
            return copy
        }

        func belongs(to token: String) -> Bool {
            !token.isEmpty && bindingID == CloudBackupService.identity(token)
        }

        var id: Int { version }
        var date: Date { Date(timeIntervalSince1970: createdAt) }

        enum CodingKeys: String, CodingKey {
            case version, size, sha256
            case createdAt = "created_at"
            case appVersion = "app_version"
        }
    }

    private struct ListResponse: Codable { let versions: [RemoteVersion] }
    private struct BindResponse: Codable { let token: String; let deviceTail: String
        enum CodingKeys: String, CodingKey { case token; case deviceTail = "device_tail" } }
    private struct UploadResponse: Codable { let version: Int; let size: Int
        let id: Int?; let sha256: String?
        enum CodingKeys: String, CodingKey { case version, size, id, sha256 } }
    private struct AutoBindResponse: Codable { let token: String; let deviceTail: String
        let proofRequired: Bool?
        enum CodingKeys: String, CodingKey { case token; case deviceTail = "device_tail"
            case proofRequired = "proof_required" } }

    static let baseURL = URL(string: "https://install.fafa888.uk")!

    private static func send(_ path: String, method: String,
                             body: Data? = nil, expectedToken: String,
                             timeout: TimeInterval = 60) async throws -> (Data, Int) {
        try await send(url: baseURL.appendingPathComponent(path),
                       method: method, body: body, expectedToken: expectedToken,
                       timeout: timeout)
    }

    private static func send(url: URL, method: String,
                             body: Data? = nil, expectedToken: String,
                             timeout: TimeInterval = 60) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        try Task.checkCancellation()
        guard let stored = CloudBackupKeyStore.loadToken() else { throw CloudBackupError.notBound }
        let requestBinding = identity(expectedToken)
        try verifyBinding(requestBinding, currentToken: stored.token)
        request.setValue("Bearer \(stored.token)", forHTTPHeaderField: "Authorization")
        // Key-bound bindings (auto-bind) must prove the device key
        // on every call: the server rejects a Bearer-only request
        // for such a binding. The signed string is
        // "METHOD\nPATH\nTIMESTAMP" with the query included.
        if CloudBackupKeyStore.proofRequired {
            let timestamp = Int(Date().timeIntervalSince1970)
            let path = url.path + (url.query.map { "?\($0)" } ?? "")
            guard let signature = CloudBackupDeviceKey.proofSignature(
                method: method, path: path, timestamp: timestamp) else {
                throw CloudBackupError.keyUnavailable
            }
            request.setValue(String(timestamp), forHTTPHeaderField: "X-Device-Timestamp")
            request.setValue(signature, forHTTPHeaderField: "X-Device-Signature")
        }
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = timeout
        if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
           let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
            request.setValue("\(version) (\(build))", forHTTPHeaderField: "X-App-Version")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        try verifyBinding(requestBinding, currentToken: CloudBackupKeyStore.loadToken()?.token)
        if status == 401 { throw CloudBackupError.unauthorized }
        if status == 409 { throw CloudBackupError.invalidPackage }
        guard (200..<300).contains(status) else { throw CloudBackupError.server(status: status) }
        return (data, status)
    }

    /// The install site's code page displays the code grouped
    /// with a hyphen (XXXX-XXXX), while the server hashes the
    /// bare code. Normalise exactly the way the server's
    /// exchange does — drop every whitespace and hyphen,
    /// uppercase — so a code entered as displayed binds.
    static func normalizedBindCode(_ raw: String) -> String {
        raw.precomposedStringWithCompatibilityMapping
            .filter { !$0.isWhitespace && !"-‐‑‒–—−".contains($0) }.uppercased()
    }

    static func isValidBindCode(_ code: String) -> Bool {
        let value = normalizedBindCode(code)
        return value.utf8.count == 8 && value.utf8.allSatisfy {
            (65...90).contains($0) || (48...57).contains($0)
        }
    }

    private struct BindErrorResponse: Codable { let error: String? }

    /// Maps a failed bind response to the specific failure the
    /// page must state. The server names the two code failures
    /// (BIND_CODE_EXPIRED / BIND_CODE_INVALID); anything else
    /// keeps the previous status-only mapping.
    static func bindFailure(status: Int, data: Data) -> CloudBackupError {
        if let code = (try? JSONDecoder().decode(BindErrorResponse.self, from: data))?.error {
            switch code {
            case "BIND_CODE_EXPIRED": return .bindCodeExpired
            case "BIND_CODE_INVALID": return .bindCodeInvalid
            default: break
            }
        }
        return status == 401 ? .unauthorized : .server(status: status)
    }

    /// Exchanges a one-time binding code (issued only from this
    /// device's recognised page on the install site) for the
    /// per-device backup token, and stores the token.
    @discardableResult
    static func bind(code: String) async throws -> String {
        guard CloudBackupAuto.uploadGate.begin() else { throw CloudBackupError.transferBusy }
        defer { CloudBackupAuto.uploadGate.end() }
        guard CloudBackupKeyStore.loadToken() == nil else { throw CloudBackupError.bindingChanged }
        guard CloudBackupKeyStore.canBindNewToken() else { throw CloudBackupError.keyUnavailable }
        try Task.checkCancellation()
        var request = URLRequest(url: baseURL.appendingPathComponent("api/cloud-backup/bind"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let normalized = normalizedBindCode(code)
        guard isValidBindCode(normalized) else { throw CloudBackupError.bindCodeInvalid }
        request.httpBody = try JSONEncoder().encode(["code": normalized])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let decoded = try? JSONDecoder().decode(BindResponse.self, from: data) else {
            throw bindFailure(status: status, data: data)
        }
        // The server owns token format and length. Reject blank or unsafe header values
        // without turning a particular deployment's serialization into a client requirement.
        guard !decoded.token.isEmpty, decoded.token.utf8.allSatisfy({ (33...126).contains($0) }),
              !decoded.deviceTail.isEmpty, decoded.deviceTail.utf8.count <= 4,
              decoded.deviceTail.allSatisfy({ $0.isHexDigit })
        else { throw CloudBackupError.invalidPackage }
        // A new binding does not inherit the last account's automatic-upload choice.
        CloudBackupAuto.isEnabled = false
        guard CloudBackupKeyStore.storeToken(decoded.token, deviceTail: decoded.deviceTail) else {
            throw CloudBackupError.keyUnavailable
        }
        CloudBackupKeyStore.proofRequired = false
        return decoded.deviceTail
    }

    private struct AutoBindErrorResponse: Codable { let error: String? }

    /// Auto-binding for certificate-signed installs: the device
    /// identifies itself with the UDID read through the app's
    /// device channel and pins its device public key; the server
    /// only serves devices registered in its own signed registry,
    /// and afterwards every request must carry the device key's
    /// signature. When a token already exists (a code binding),
    /// it is presented so the key can be pinned onto it.
    @discardableResult
    static func autoBind(udid: String) async throws -> String {
        guard CloudBackupAuto.uploadGate.begin() else { throw CloudBackupError.transferBusy }
        defer { CloudBackupAuto.uploadGate.end() }
        // Fresh binding needs an empty token store; pinning a key
        // onto an existing binding presents that binding's token.
        let existing = CloudBackupKeyStore.loadToken()
        if existing == nil {
            guard CloudBackupKeyStore.canBindNewToken() else { throw CloudBackupError.keyUnavailable }
        }
        guard let pubkey = CloudBackupDeviceKey.publicKeyBase64() else {
            throw CloudBackupError.keyUnavailable
        }
        try Task.checkCancellation()
        var request = URLRequest(url: baseURL.appendingPathComponent("api/cloud-backup/auto-bind"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let existing {
            request.setValue("Bearer \(existing.token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(["udid": udid, "pubkey": pubkey])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let decoded = try? JSONDecoder().decode(AutoBindResponse.self, from: data) else {
            let code = (try? JSONDecoder().decode(AutoBindErrorResponse.self, from: data))?.error
            switch code {
            case "AUTO_BIND_UNAVAILABLE": throw CloudBackupError.autoBindUnavailable
            case "BINDING_KEY_CONFLICT": throw CloudBackupError.bindingKeyConflict
            case "BINDING_PROOF_REQUIRED": throw CloudBackupError.bindingProofRequired
            default: throw CloudBackupError.server(status: status)
            }
        }
        guard !decoded.token.isEmpty, decoded.token.utf8.allSatisfy({ (33...126).contains($0) }),
              !decoded.deviceTail.isEmpty, decoded.deviceTail.utf8.count <= 4,
              decoded.deviceTail.allSatisfy({ $0.isHexDigit })
        else { throw CloudBackupError.invalidPackage }
        if let existing {
            // Pinning onto an existing binding: the server rotated
            // the token, so swap the stored one for the new one.
            _ = CloudBackupKeyStore.clearToken(matching: existing.token)
        }
        guard CloudBackupKeyStore.storeToken(decoded.token, deviceTail: decoded.deviceTail) else {
            throw CloudBackupError.keyUnavailable
        }
        CloudBackupKeyStore.proofRequired = decoded.proofRequired ?? true
        return decoded.deviceTail
    }

    /// The version list is an idempotent GET, so one transport
    /// timeout — a stalled network path, not a server refusal —
    /// earns a single retry after a short pause before the caller
    /// hears about it. Without this, one slow pre-flight list
    /// killed a whole backup before its upload even started, and
    /// the raw timeout read as if the backup itself had failed.
    /// The upload POST is never retried, here or anywhere: it is
    /// confirmed by readback instead.
    static func list() async throws -> [RemoteVersion] {
        do {
            return try await listOnce()
        } catch let transport as URLError where transport.code == .timedOut {
            try await Task.sleep(nanoseconds: 3_000_000_000)
            return try await listOnce()
        }
    }

    private static func listOnce() async throws -> [RemoteVersion] {
        guard let token = CloudBackupKeyStore.loadToken()?.token else { throw CloudBackupError.notBound }
        // The list is a small idempotent read on the critical
        // path of every backup and confirmation; it gets a
        // shorter leash than uploads so the one allowed retry
        // still resolves inside about a minute (30s + 3s + 30s)
        // instead of two full 60-second stalls.
        let (data, _) = try await send("api/cloud-backup/list", method: "GET", expectedToken: token, timeout: 30)
        let versions = try JSONDecoder().decode(ListResponse.self, from: data).versions
        guard versions.allSatisfy({ $0.version > 0 && $0.size > 0 && $0.size <= CloudBackupPackage.maxPayloadBytes * 2 && $0.createdAt.isFinite }),
              Set(versions.map(\.version)).count == versions.count else { throw CloudBackupError.invalidPackage }
        return versions.sorted { $0.version < $1.version }.map { $0.scoped(to: token) }
    }

    @discardableResult
    static func upload(envelope: Data, contentDigest: String, token: String, key: SymmetricKey) async throws -> Int {
        try Task.checkCancellation()
        guard CloudBackupKeyStore.loadKey() == key else { throw CloudBackupError.keyUnavailable }
        guard CloudBackupKeyStore.loadToken()?.token == token else { throw CloudBackupError.notBound }
        let intent = try CloudUploadIntent(envelope: envelope, contentDigest: contentDigest, token: token)
        let previous = UserDefaults.standard.data(forKey: CloudBackupAuto.pendingUploadKey)
        let pending = try intent.stage(in: .standard)
        let data: Data
        do {
            let response = try await send("api/cloud-backup/upload", method: "POST",
                                          body: envelope, expectedToken: token)
            data = response.0
        } catch {
            // Cancellation is not an unverified upload: the
            // caller stopped on purpose, and folding it into
            // uploadUnverified would both misreport the outcome
            // and invite a retry loop against a cancelled task.
            if error is CancellationError { throw error }
            if let transport = error as? URLError, transport.code == .cancelled { throw error }
            if CloudUploadIntent.definitelyUnsent(error) {
                try CloudUploadIntent.undoUnsent(pending, previous: previous, in: .standard)
                throw error
            }
            if let failure = error as? CloudBackupError, failure == .unauthorized { throw failure }
            throw CloudBackupError.uploadUnverified
        }
        guard UserDefaults.standard.data(forKey: CloudBackupAuto.pendingUploadKey) == pending,
              let result = try? JSONDecoder().decode(UploadResponse.self, from: data) else {
            throw CloudBackupError.uploadUnverified
        }
        // The receipt must name the bytes the server actually
        // stored: when it carries the SHA-256, it has to equal the
        // envelope's own hash before any success is recorded. The
        // read-back confirmation below remains the second gate.
        if let receiptHash = result.sha256 {
            let envelopeHash = BackupEngine.sha256Hex(of: envelope)
            guard receiptHash.lowercased() == envelopeHash,
                  result.id == nil || result.id == result.version else {
                throw CloudBackupError.uploadUnverified
            }
        }
        guard let receipt = try? CloudUploadReceipt(version: result.version, size: result.size,
                                                    intent: intent) else {
            throw CloudBackupError.uploadUnverified
        }
        try receipt.stage(in: .standard)
        try await confirm(receipt, token: token, key: key)
        return receipt.version
    }

    /// A valid receipt names its version directly. For an interrupted POST,
    /// correlate by encrypted bytes within this binding, not by "latest",
    /// file size, local time, or version number alone.
    static func confirm(pending: Data, token: String, key: SymmetricKey) async throws -> CloudUploadReceipt {
        if let prior = try? JSONDecoder().decode(CloudUploadReceipt.self, from: pending) {
            try await confirm(prior, token: token, key: key)
            return prior
        }
        guard let intent = try? JSONDecoder().decode(CloudUploadIntent.self, from: pending),
              intent.belongs(to: token), intent.size > 0,
              intent.size <= CloudBackupPackage.maxPayloadBytes * 2,
              CloudBackupKeyStore.loadToken()?.token == token,
              CloudBackupKeyStore.loadKey() == key else { throw CloudBackupError.uploadUnverified }
        let versions = try await list()
        var budget = CloudBackupPackage.maxPayloadBytes * 4
        for row in versions.reversed() where row.size == intent.size && row.belongs(to: token) {
            try Task.checkCancellation()
            guard budget >= row.size else { break }
            budget -= row.size
            let downloaded = try await download(version: row.version, expectedToken: token)
            guard intent.matches(downloaded, token: token) else { continue }
            // Leave the pre-send intent intact until the bytes, current key,
            // binding and content all agree. No second POST or extra GET.
            let prior = try CloudUploadReceipt(version: row.version, size: row.size, intent: intent)
            try prior.confirm(downloaded, token: token, key: key, in: .standard, recovering: pending) {
                CloudBackupKeyStore.loadToken()?.token == token && CloudBackupKeyStore.loadKey() == key
            }
            return prior
        }
        // The server's own list is authoritative: no listed version carries
        // this intent's bytes, so there is nothing left to verify against.
        // Callers may drop the pending record and upload afresh instead of
        // wedging every retry on an upload that never landed.
        throw CloudBackupError.pendingNotOnServer
    }

    static func confirm(_ receipt: CloudUploadReceipt, token: String, key: SymmetricKey) async throws {
        guard receipt.belongs(to: token), CloudBackupKeyStore.loadKey() == key else {
            throw CloudBackupError.uploadUnverified
        }
        let remote: Data
        do {
            remote = try await download(version: receipt.version, expectedToken: token)
        } catch {
            // The exact version can no longer be read back. That alone
            // does not prove it is gone — a transient read failure must
            // stay unverified — so ask the server's own list, the same
            // authority the intent path trusts: only a list that holds
            // no row matching this receipt (version, size, binding and,
            // when reported, the envelope digest) proves the version
            // was removed, and only then may callers clear the pending
            // record and upload afresh instead of wedging every retry.
            let versions: [RemoteVersion]
            do {
                versions = try await list()
            } catch {
                if error is CancellationError { throw error }
                if let transport = error as? URLError, transport.code == .cancelled { throw error }
                // The list check itself failed, so absence is unproven:
                // never treat "could not check" as "not on the server".
                throw CloudBackupError.uploadUnverified
            }
            guard !versions.contains(where: { receipt.matchesListedVersion($0, token: token) }) else {
                throw CloudBackupError.uploadUnverified
            }
            throw CloudBackupError.pendingNotOnServer
        }
        do {
            try receipt.confirm(remote, token: token, key: key, in: .standard) {
                CloudBackupKeyStore.loadToken()?.token == token && CloudBackupKeyStore.loadKey() == key
            }
        } catch {
            // A failed readback must not trigger a fresh POST on each foreground.
            // The copy for this path is uploadUnverified's own
            // ("outcome unconfirmed, check later") by design:
            // the receipt exists, so the failure slot must not
            // describe it with any other error's wording.
            throw CloudBackupError.uploadUnverified
        }
    }

    static func download(version: Int?, expectedToken: String) async throws -> Data {
        var components = URLComponents(url: baseURL.appendingPathComponent("api/cloud-backup/download"),
                                       resolvingAgainstBaseURL: false)
        if let version {
            guard version > 0 else { throw CloudBackupError.invalidPackage }
            components?.queryItems = [URLQueryItem(name: "v", value: String(version))]
        }
        guard let url = components?.url else { throw CloudBackupError.invalidPackage }
        let (data, _) = try await send(url: url, method: "GET", expectedToken: expectedToken)
        guard !data.isEmpty, data.count <= CloudBackupPackage.maxPayloadBytes * 2 else {
            throw CloudBackupError.invalidPackage
        }
        return data
    }

    static func revoke(expectedBindingID: String) async throws {
        guard CloudBackupAuto.uploadGate.begin() else { throw CloudBackupError.transferBusy }
        defer { CloudBackupAuto.uploadGate.end() }
        let token = try confirmedToken(expectedBindingID, currentToken: CloudBackupKeyStore.loadToken()?.token)
        try Task.checkCancellation()
        do {
            _ = try await send("api/cloud-backup/revoke", method: "POST", expectedToken: token)
        } catch CloudBackupError.unauthorized {
            // A retry after revocation can find the token already invalid.
        }
        guard CloudBackupKeyStore.clearToken(matching: token) else { throw CloudBackupError.unbindPending }
    }

    /// Full round trip used by the page's "Back up now": build,
    /// encrypt, upload; records the content digest so the
    /// automatic pass does not immediately re-upload the same set.
    @discardableResult
    static func backUpNow(expectedBindingID: String, allowNewVersion: Bool = false) async throws -> Int {
        guard CloudBackupAuto.uploadGate.begin() else { throw CloudBackupError.transferBusy }
        defer { CloudBackupAuto.uploadGate.end() }
        let token = try confirmedToken(expectedBindingID, currentToken: CloudBackupKeyStore.loadToken()?.token)
        try Task.checkCancellation()
        if CloudBackupKeyStore.loadKey() == nil {
            let existing = try await list()
            guard existing.isEmpty else { throw CloudBackupError.keyUnavailable }
        }
        guard let key = CloudBackupKeyStore.ensureKey() else { throw CloudBackupError.keyUnavailable }
        let selectedScope = CloudBackupScope.current()
        let payload = try await CloudBackupPackage.buildPayload()
        guard let digest = CloudBackupPackage.contentDigest(payload) else { throw CloudBackupError.invalidPackage }
        if !allowNewVersion, let data = UserDefaults.standard.data(forKey: CloudBackupAuto.pendingUploadKey) {
            do {
                let prior = try await confirm(pending: data, token: token, key: key)
                if prior.contentDigest == digest { return prior.version }
            } catch CloudBackupError.pendingNotOnServer {
                // The pending upload is provably absent from the server,
                // so there is nothing to verify. Drop only that record
                // and continue with this backup instead of failing every
                // retry at the same gate.
                guard CloudBackupAuto.clearPending() else { throw CloudBackupError.uploadUnverified }
            }
        }
        try Task.checkCancellation()
        try verifyBinding(expectedBindingID, currentToken: CloudBackupKeyStore.loadToken()?.token)
        guard CloudBackupKeyStore.loadKey() == key else { throw CloudBackupError.keyUnavailable }
        let envelope = try CloudBackupCrypto.seal(payload, key: key)
        guard CloudBackupScope.current() == selectedScope else { throw CloudBackupError.scopeChanged }
        return try await upload(envelope: envelope, contentDigest: digest, token: token, key: key)
    }

    /// Outcome of the backup page's manual pending-record action.
    /// The two cases carry different copy on purpose: a record the
    /// server check proved present is verified, never discarded,
    /// and a record the server proved absent is the only one that
    /// may be cleared before a fresh backup.
    enum PendingDiscardOutcome: Equatable, Sendable {
        case verifiedOnServer(version: Int)
        case discardedAndBackedUp(version: Int)
    }

    /// The page's "discard the pending record" path, made honest:
    /// the whole sequence runs inside the same upload gate as
    /// `backUpNow`, and the server is asked first. Only a
    /// `pendingNotOnServer` verdict — the cloud list holds no
    /// version carrying this pending upload's bytes — permits
    /// clearing the record, and the fresh backup that follows
    /// stays inside the same gate acquisition instead of calling
    /// the gated `backUpNow`. A record that turns out to be on
    /// the server is confirmed through the normal receipt path
    /// and nothing is re-uploaded. Every other failure (network,
    /// readback mismatch, changed binding or key) propagates with
    /// the pending record untouched: still unconfirmed is not
    /// proof of absence.
    @discardableResult
    static func discardPendingAfterServerCheck(expectedBindingID: String) async throws -> PendingDiscardOutcome {
        guard CloudBackupAuto.uploadGate.begin() else { throw CloudBackupError.transferBusy }
        defer { CloudBackupAuto.uploadGate.end() }
        let token = try confirmedToken(expectedBindingID, currentToken: CloudBackupKeyStore.loadToken()?.token)
        try Task.checkCancellation()
        guard let pending = UserDefaults.standard.data(forKey: CloudBackupAuto.pendingUploadKey) else {
            throw CloudBackupError.uploadUnverified
        }
        guard let key = CloudBackupKeyStore.loadKey() else { throw CloudBackupError.keyUnavailable }
        do {
            let prior = try await confirm(pending: pending, token: token, key: key)
            return .verifiedOnServer(version: prior.version)
        } catch CloudBackupError.pendingNotOnServer {
            guard CloudBackupAuto.clearPending() else { throw CloudBackupError.uploadUnverified }
        }
        // Server-proven absence only: mirror backUpNow's post-pending
        // tail (scope snapshot, payload, binding/key recheck, seal,
        // upload) because the gate is already held here.
        let selectedScope = CloudBackupScope.current()
        let payload = try await CloudBackupPackage.buildPayload()
        guard let digest = CloudBackupPackage.contentDigest(payload) else { throw CloudBackupError.invalidPackage }
        try Task.checkCancellation()
        try verifyBinding(expectedBindingID, currentToken: CloudBackupKeyStore.loadToken()?.token)
        guard CloudBackupKeyStore.loadKey() == key else { throw CloudBackupError.keyUnavailable }
        let envelope = try CloudBackupCrypto.seal(payload, key: key)
        guard CloudBackupScope.current() == selectedScope else { throw CloudBackupError.scopeChanged }
        let version = try await upload(envelope: envelope, contentDigest: digest, token: token, key: key)
        return .discardedAndBackedUp(version: version)
    }

    /// Downloads and decrypts a cloud version and applies it.
    /// Decryption happens before any local write, so a wrong key
    /// leaves local state untouched.
    @discardableResult
    static func restore(version selected: RemoteVersion) async throws -> CloudBackupPackage.ApplyReport {
        guard CloudBackupAuto.uploadGate.begin() else { throw CloudBackupError.transferBusy }
        defer { CloudBackupAuto.uploadGate.end() }
        guard let token = CloudBackupKeyStore.loadToken()?.token else { throw CloudBackupError.notBound }
        guard let key = CloudBackupKeyStore.loadKey() else { throw CloudBackupError.keyUnavailable }
        guard selected.belongs(to: token) else { throw CloudBackupError.changedSelection }
        // A version number alone is not an identity across a rebind or a stale sheet.
        let current = try await list()
        guard current.contains(selected) else { throw CloudBackupError.changedSelection }
        try Task.checkCancellation()
        let envelope = try await download(version: selected.version, expectedToken: token)
        guard envelope.count == selected.size else { throw CloudBackupError.changedSelection }
        let payload = try CloudBackupCrypto.open(envelope, key: key)
        try Task.checkCancellation()
        guard CloudBackupKeyStore.loadToken()?.token == token,
              CloudBackupKeyStore.loadKey() == key else { throw CloudBackupError.keyUnavailable }
        return try await CloudBackupPackage.apply(payload)
    }

    /// Keep only ciphertext in the confirmation sheet.
    static func restoreLocal(_ envelope: Data) async throws -> CloudBackupPackage.ApplyReport {
        guard CloudBackupAuto.uploadGate.begin() else { throw CloudBackupError.transferBusy }
        defer { CloudBackupAuto.uploadGate.end() }
        try Task.checkCancellation()
        guard let key = CloudBackupKeyStore.loadKey() else { throw CloudBackupError.keyUnavailable }
        let payload = try CloudBackupCrypto.open(envelope, key: key)
        try Task.checkCancellation()
        guard CloudBackupKeyStore.loadKey() == key else { throw CloudBackupError.keyUnavailable }
        return try await CloudBackupPackage.apply(payload)
    }

    static func localExport() async throws -> Data {
        guard CloudBackupAuto.uploadGate.begin() else { throw CloudBackupError.transferBusy }
        defer { CloudBackupAuto.uploadGate.end() }
        try Task.checkCancellation()
        let start = CloudBackupKeyStore.loadToken()?.token
        if CloudBackupKeyStore.loadKey() == nil {
            if start != nil {
                let existing = try await list()
                guard existing.isEmpty else { throw CloudBackupError.keyUnavailable }
            } else if !CloudBackupKeyStore.canBindNewToken() {
                throw CloudBackupError.keyUnavailable
            }
        }
        try Task.checkCancellation()
        guard CloudBackupKeyStore.loadToken()?.token == start else { throw CloudBackupError.bindingChanged }
        guard let key = CloudBackupKeyStore.ensureKey() else { throw CloudBackupError.keyUnavailable }
        let payload = try await CloudBackupPackage.buildPayload()
        try Task.checkCancellation()
        let envelope = try CloudBackupCrypto.seal(payload, key: key)
        try Task.checkCancellation()
        guard CloudBackupKeyStore.loadToken()?.token == start else { throw CloudBackupError.bindingChanged }
        guard CloudBackupKeyStore.loadKey() == key else { throw CloudBackupError.keyUnavailable }
        return envelope
    }
}

// MARK: - Automatic backup & reinstall detection

enum CloudBackupAuto {
    static let digestDefaultsKey = "cloudBackup.lastUploadedDigest"
    static let confirmedUploadKey = "cloudBackup.confirmedUploadTime"
    static let confirmedVersionKey = "cloudBackup.confirmedVersion"
    static let pendingUploadKey = "cloudBackup.awaitingReadback"
    private static let enabledDefaultsKey = "cloudBackup.autoEnabled"

    static func clearEvidence(in defaults: UserDefaults = .standard) -> Bool {
        let keys = [digestDefaultsKey, confirmedUploadKey, confirmedVersionKey, pendingUploadKey]
        for key in keys { defaults.removeObject(forKey: key) }
        return keys.allSatisfy { defaults.object(forKey: $0) == nil }
    }

    /// Clears only the pending-upload record. The verified-upload markers
    /// and the binding stay untouched: this is the escape hatch for a
    /// pending upload the server proves it never received.
    @discardableResult
    static func clearPending(in defaults: UserDefaults = .standard) -> Bool {
        defaults.removeObject(forKey: pendingUploadKey)
        return defaults.object(forKey: pendingUploadKey) == nil
    }

    /// Existing bindings keep their previous setting. New bindings
    /// explicitly start off until the owner enables automatic backup.
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledDefaultsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledDefaultsKey) }
    }

    /// Foreground pass: when bound and the key is present, upload
    /// only if the backup collection actually changed since the
    /// last successful upload. Failures are silent here (the page
    /// shows state); nothing is ever uploaded unencrypted.
    final class UploadGate: @unchecked Sendable {
        private let lock = NSLock()
        private var running = false
        func begin() -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard !running else { return false }
            running = true
            return true
        }
        func end() { lock.lock(); running = false; lock.unlock() }
    }
    static let uploadGate = UploadGate()

    enum Outcome: Equatable, Sendable {
        case localOnly, busy, firstBackup, reviewRemote, unchanged, uploaded(Int), unconfirmed, foreignBinding
    }

    static func needsCloudReview(in defaults: UserDefaults) -> Bool {
        // A fresh installation can already have a first-read backup. Local
        // non-emptiness is not evidence that it has seen the cloud library.
        defaults.string(forKey: digestDefaultsKey)?.isEmpty != false ||
            defaults.double(forKey: confirmedUploadKey) <= 0
    }

    /// Set by the backup page, which owns the GestaltManager that
    /// reads the identity document. Returns the full UDID when
    /// the device channel can read it, nil otherwise (free-sign
    /// packages and unreadable channels fall back to the manual
    /// binding-code flow on the page).
    static var identityProvider: (@Sendable () -> String?)?

    /// The most recent automatic-binding failure, kept so the
    /// backup page can state it: an automatic step must never
    /// fail silently.
    static var lastAutoBindError: String? {
        get { UserDefaults.standard.string(forKey: "cloudBackup.lastAutoBindError") }
        set { UserDefaults.standard.set(newValue, forKey: "cloudBackup.lastAutoBindError") }
    }

    /// The most recent automatic-backup failure, kept so the
    /// backup page can state why the last foreground pass did
    /// not upload: an automatic step must never fail silently.
    /// Cleared by the next pass that succeeds or finds nothing
    /// changed.
    static var lastFailureReason: String? {
        get { UserDefaults.standard.string(forKey: "cloudBackup.lastFailureReason") }
        set { UserDefaults.standard.set(newValue, forKey: "cloudBackup.lastFailureReason") }
    }

    @discardableResult
    static func uploadIfChanged() async -> Outcome {
        guard isEnabled, !Task.isCancelled else { return .localOnly }
        // Scope rule (2027-01-01): cloud upload serves only our
        // own certificate-signed installs; any other signature
        // keeps everything local, whatever is stored.
        guard CloudBackupSigningScope.isOurs else { return .localOnly }
        if CloudBackupKeyStore.loadToken() == nil {
            // Auto-bind: only with the user's explicit consent,
            // a readable device identity, and our signing scope.
            guard CloudBackupKeyStore.autoBindConsented,
                  let udid = identityProvider?(), !udid.isEmpty else { return .localOnly }
            do {
                try await CloudBackupService.autoBind(udid: udid)
                lastAutoBindError = nil
            } catch {
                // Same mapping as every other cloud failure slot:
                // a transport timeout must not surface as a raw
                // URLError sentence that reads like a failed bind.
                lastAutoBindError = CloudBackupError.failureReason(for: error)
                return .localOnly
            }
        }
        guard let binding = CloudBackupKeyStore.loadToken() else { return .localOnly }
        // A binding the backup page proved belongs to another device
        // must never receive this device's uploads, on any path.
        guard !CloudBackupDeviceCheck.isFlaggedForeign(bindingIdentity: CloudBackupService.identity(binding.token)) else { return .foreignBinding }
        guard uploadGate.begin() else { return .busy }
        defer { uploadGate.end() }
        guard let key = CloudBackupKeyStore.loadKey() else { return .firstBackup }
        if let pending = UserDefaults.standard.data(forKey: pendingUploadKey) {
            do {
                _ = try await CloudBackupService.confirm(pending: pending, token: binding.token, key: key)
            } catch CloudBackupError.pendingNotOnServer {
                // Same wedge as the manual path: the server proves the
                // pending upload never landed, so clear it and let this
                // pass upload normally instead of returning .unconfirmed
                // forever.
                guard CloudBackupAuto.clearPending() else { return .unconfirmed }
            } catch {
                // A cancelled pass records no failure: the slot
                // is only for outcomes the user should act on.
                if !Task.isCancelled {
                    lastFailureReason = CloudBackupError.failureReason(for: error)
                }
                return .unconfirmed
            }
        }
        do {
            if needsCloudReview(in: .standard) {
                let existing = try await CloudBackupService.list()
                guard existing.isEmpty else { return .reviewRemote }
            }
            try Task.checkCancellation()
            let scope = CloudBackupScope.current()
            let payload = try await CloudBackupPackage.buildPayload()
            guard let digest = CloudBackupPackage.contentDigest(payload) else { return .unconfirmed }
            guard digest != UserDefaults.standard.string(forKey: digestDefaultsKey) else {
                lastFailureReason = nil
                return .unchanged
            }
            let envelope = try CloudBackupCrypto.seal(payload, key: key)
            guard isEnabled, !Task.isCancelled, CloudBackupKeyStore.loadToken()?.token == binding.token,
                  CloudBackupKeyStore.loadKey() == key, scope == CloudBackupScope.current() else { return .unconfirmed }
            let version = try await CloudBackupService.upload(envelope: envelope, contentDigest: digest,
                                                               token: binding.token, key: key)
            lastFailureReason = nil
            return .uploaded(version)
        } catch {
            if !Task.isCancelled {
                lastFailureReason = CloudBackupError.failureReason(for: error)
            }
            return .unconfirmed
        }
    }

    /// The root offers a restore only for a truly empty library. The backup
    /// screen can independently show a newer cloud version alongside local copies.
    static func availableRestore() async -> CloudBackupService.RemoteVersion? {
        guard CloudBackupKeyStore.loadToken() != nil,
              CloudBackupKeyStore.loadKey() != nil,
              let records = try? await GestaltFileStore.live().backups(),
              records.isEmpty,
              let versions = try? await CloudBackupService.list(),
              let active = CloudBackupKeyStore.loadToken(),
              let latest = versions.last, latest.belongs(to: active.token),
              !Task.isCancelled else { return nil }
        return latest
    }

    /// "Cloud holds backups but this install cannot read the
    /// key" — the degraded signing-shape state the page must name
    /// instead of offering a restore that cannot work.
    static func cloudBackupsExistWithoutKey() async -> Bool {
        guard CloudBackupKeyStore.loadToken() != nil,
              CloudBackupKeyStore.loadKey() == nil,
              let versions = try? await CloudBackupService.list() else { return false }
        return !versions.isEmpty
    }
}

// MARK: - Device binding check

/// Judges whether the stored cloud binding belongs to this device,
/// comparing the UDID tail the server issued with the token against
/// the tail of the UDID read from this device's own identity
/// document. Only the last four hex characters — the same tail the
/// binding flow already displays — ever take part; the full UDID
/// is never stored or sent for this check.
enum CloudBackupDeviceCheck {
    enum Verdict: Equatable, Sendable {
        case matches, mismatch, unknown
    }

    static func tail(ofUDID udid: String?) -> String? {
        guard let udid else { return nil }
        let cleaned = udid.filter { $0.isHexDigit }
        guard cleaned.count >= 4 else { return nil }
        return String(cleaned.suffix(4)).uppercased()
    }

    static func verdict(boundTail: String?, localUDID: String?) -> Verdict {
        guard let boundTail, let local = tail(ofUDID: localUDID) else { return .unknown }
        return boundTail.uppercased() == local ? .matches : .mismatch
    }

    // A mismatch found on the backup page is remembered against the
    // binding identity, so the automatic upload path — which has no
    // identity document at hand — also refuses to upload this
    // device's data into another device's library. The flag is keyed
    // by the binding identity, so rebinding clears it by itself.
    private static let foreignFlagKey = "cloudBackupForeignBindingIdentity"

    static func noteMismatch(forBindingIdentity identity: String) {
        UserDefaults.standard.set(identity, forKey: foreignFlagKey)
    }

    static func clearMismatch() {
        UserDefaults.standard.removeObject(forKey: foreignFlagKey)
    }

    static func isFlaggedForeign(bindingIdentity: String) -> Bool {
        UserDefaults.standard.string(forKey: foreignFlagKey) == bindingIdentity
    }
}
