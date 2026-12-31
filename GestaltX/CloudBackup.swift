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
    case encryptionFailed
    case decryptionFailed
    case invalidPackage
    case notBound
    case bindingChanged
    case unauthorized
    case bindCodeExpired
    case bindCodeInvalid
    case server(status: Int)

    var errorDescription: String? {
        switch self {
        case .keyUnavailable:
            return L("The cloud backup key is not available in this device's Keychain.")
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
        case .bindingChanged:
            return LilaCopy.localized("云备份绑定已变化，请刷新并重新确认操作。",
                                      "The cloud binding changed. Refresh and confirm again.")
        case .unauthorized:
            return L("The server did not accept this device's cloud backup token. Bind the device again.")
        case .bindCodeExpired:
            return LilaCopy.localized("绑定码已过期（30 分钟有效）。回设备页重新生成一个，再回来输入。",
                                      "The binding code has expired (valid for 30 minutes). Generate a new one on your device page, then enter it here.")
        case .bindCodeInvalid:
            return LilaCopy.localized("绑定码不正确或已被使用。请核对后重试，或回设备页重新生成。",
                                      "The binding code is incorrect or has already been used. Check it and try again, or generate a new one on your device page.")
        case .server(let status):
            return String(format: L("The cloud backup server returned an error (%d)."), status)
        }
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
        var status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let update: [CFString: Any] = [kSecValueData: data]
            status = SecItemUpdate(baseQuery(account: account, synchronizable: synchronizable) as CFDictionary,
                                   update as CFDictionary)
        }
        guard status == errSecSuccess else { return false }
        return read(account: account, synchronizable: synchronizable) == data
    }

    private static func remove(account: String, synchronizable: Bool) -> Bool {
        let status = SecItemDelete(baseQuery(account: account, synchronizable: synchronizable) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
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
    static func importKey(data: Data) -> Bool {
        guard data.count == 32 else { return false }
        lock.lock(); defer { lock.unlock() }
        return write(account: keyAccount, synchronizable: true,
                     accessible: kSecAttrAccessibleAfterFirstUnlock, data: data)
    }

    // MARK: Device token (ThisDeviceOnly: bound to this device's
    // install-site record; a reinstall that loses it rebinds via a
    // fresh one-time code from the recognised device page)

    private struct TokenRecord: Codable {
        let token: String
        let deviceTail: String
    }

    static func loadToken() -> (token: String, deviceTail: String)? {
        lock.lock(); defer { lock.unlock() }
        return readBindingUnlocked()
    }

    private static func readBindingUnlocked() -> (token: String, deviceTail: String)? {
        guard let data = read(account: tokenAccount, synchronizable: false),
              let record = try? JSONDecoder().decode(TokenRecord.self, from: data) else { return nil }
        return (record.token, record.deviceTail)
    }

    @discardableResult
    static func storeToken(_ token: String, deviceTail: String) -> Bool {
        guard let data = try? JSONEncoder().encode(TokenRecord(token: token, deviceTail: deviceTail)) else { return false }
        lock.lock(); defer { lock.unlock() }
        return write(account: tokenAccount, synchronizable: false,
                     accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, data: data)
    }

    // Keep comparison and removal under the same lock as storeToken.
    // A rebind in another window must win over a stale confirmation.
    static func clearToken(expectedBindingID: String) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        try CloudBackupService.verifyBinding(expectedBindingID, currentToken: readBindingUnlocked()?.token)
        return remove(account: tokenAccount, synchronizable: false)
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

enum CloudBackupPackage {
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
        var originalValuesInstalled: Bool = false
        var preferencesApplied: Bool = false
        var preferencesAlreadyMatched = false
        var journalPending = false
        var identityRestored: Bool = false
    }

    /// Builds the payload from the same collection the local
    /// backup surfaces use — Gestalt backup records with their
    /// sidecars and the original-values snapshot (via
    /// GestaltFileStore), the portable preferences snapshot, the
    /// Siri identity backup and the Home Screen layout index —
    /// then verifies the finished archive by re-reading it
    /// (FullBackupPackage discipline).
    static func buildPayload() async throws -> Data {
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
        let preferences = LilaPreferenceStore.shared
        let exported = try await preferences.files.export(try preferences.snapshot())
        add("preferences.json", exported, "preferences")
        if let identity = R2IdentityBackupStore.load() {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            add("identity.json", try encoder.encode(identity), "identity-backup")
        }
        if let slots = try? HomeLayoutStore.listSlots() {
            let index = slots.map { slot in
                ["id": slot.id.uuidString, "name": slot.manifest.name,
                 "createdAt": ISO8601DateFormatter().string(from: slot.manifest.createdAt)]
            }
            if let data = try? JSONSerialization.data(withJSONObject: index, options: [.sortedKeys]) {
                add("layout/index.json", data, "layout-index")
            }
        }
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
        for payload in payloads { try addEntry(payload.path, payload.data) }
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
        }
        if let preferences {
            switch try await LilaPreferenceStore.shared.restore(preferences) {
            case .applied: report.preferencesApplied = true
            case .alreadyMatching: report.preferencesAlreadyMatched = true
            case .alreadyMatchingJournalPending:
                report.preferencesAlreadyMatched = true
                report.journalPending = true
            }
        }
        if let record = identity,
           case .missing = R2IdentityBackupStore.status(),
           DeviceAnchor.mirrorIdentityBackup(record) {
            report.identityRestored = R2IdentityBackupStore.recoverMirrorIfNeeded()
        }
        if let records = try? await GestaltFileStore.live().backups() {
            DeviceAnchor.updateBackupManifest(
                records.map { DeviceAnchor.ManifestEntry(name: $0.reason, savedAt: $0.date) })
        }
        return report
    }
}

// MARK: - Server (install site, ciphertext only)

enum CloudBackupService {
    // Opaque, in-memory identity of the binding that supplied the version
    // list. A version number or device suffix alone is not an account ID.
    static func identity(_ token: String) -> String {
        BackupEngine.sha256Hex(of: Data(token.utf8))
    }

    static func verifyBinding(_ expected: String?, currentToken: String?) throws {
        guard let currentToken, !currentToken.isEmpty else { throw CloudBackupError.notBound }
        guard let expected, expected == identity(currentToken) else { throw CloudBackupError.bindingChanged }
    }

    struct RemoteVersion: Codable, Equatable, Identifiable, Sendable {
        let version: Int
        let createdAt: Double
        let size: Int
        let appVersion: String
        // Intentionally excluded from CodingKeys: neither a file nor a
        // server response is allowed to supply the current local identity.
        var bindingID: String? = nil
        var id: Int { version }
        var date: Date { Date(timeIntervalSince1970: createdAt) }

        enum CodingKeys: String, CodingKey {
            case version, size
            case createdAt = "created_at"
            case appVersion = "app_version"
        }
    }

    private struct ListResponse: Codable { let versions: [RemoteVersion] }
    private struct BindResponse: Codable { let token: String; let deviceTail: String
        enum CodingKeys: String, CodingKey { case token; case deviceTail = "device_tail" } }
    private struct UploadResponse: Codable { let version: Int; let size: Int
        enum CodingKeys: String, CodingKey { case version, size } }

    static let baseURL = URL(string: "https://install.fafa888.uk")!

    private static func send(_ path: String, method: String, expectedBindingID: String,
                             body: Data? = nil) async throws -> (Data, Int) {
        try await send(url: baseURL.appendingPathComponent(path),
                       method: method, expectedBindingID: expectedBindingID, body: body)
    }

    private static func send(url: URL, method: String, expectedBindingID: String,
                             body: Data? = nil) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        guard let stored = CloudBackupKeyStore.loadToken() else { throw CloudBackupError.notBound }
        try verifyBinding(expectedBindingID, currentToken: stored.token)
        try Task.checkCancellation()
        request.setValue("Bearer \(stored.token)", forHTTPHeaderField: "Authorization")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 60
        if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
           let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
            request.setValue("\(version) (\(build))", forHTTPHeaderField: "X-App-Version")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        try verifyBinding(expectedBindingID, currentToken: CloudBackupKeyStore.loadToken()?.token)
        if status == 401 { throw CloudBackupError.unauthorized }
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
        var request = URLRequest(url: baseURL.appendingPathComponent("api/cloud-backup/bind"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let normalized = normalizedBindCode(code)
        guard normalized.utf8.count == 8, normalized.utf8.allSatisfy({
            (65...90).contains($0) || (48...57).contains($0)
        }) else { throw CloudBackupError.bindCodeInvalid }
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
        guard CloudBackupKeyStore.storeToken(decoded.token, deviceTail: decoded.deviceTail) else {
            throw CloudBackupError.keyUnavailable
        }
        UserDefaults.standard.removeObject(forKey: CloudBackupAuto.digestDefaultsKey)
        UserDefaults.standard.removeObject(forKey: CloudBackupAuto.confirmedUploadKey)
        return decoded.deviceTail
    }

    static func list() async throws -> [RemoteVersion] {
        guard let binding = CloudBackupKeyStore.loadToken() else { throw CloudBackupError.notBound }
        let requested = identity(binding.token)
        let (data, _) = try await send("api/cloud-backup/list", method: "GET", expectedBindingID: requested)
        let versions = try JSONDecoder().decode(ListResponse.self, from: data).versions
        guard versions.allSatisfy({ $0.version > 0 && $0.size > 0 && $0.createdAt.isFinite }),
              Set(versions.map(\.version)).count == versions.count else { throw CloudBackupError.invalidPackage }
        return versions.sorted { $0.version < $1.version }.map { version in
            var scoped = version
            scoped.bindingID = requested
            return scoped
        }
    }

    @discardableResult
    static func upload(envelope: Data, expectedBindingID: String) async throws -> Int {
        let (data, _) = try await send("api/cloud-backup/upload", method: "POST",
                                       expectedBindingID: expectedBindingID, body: envelope)
        let receipt = try JSONDecoder().decode(UploadResponse.self, from: data)
        guard receipt.version > 0, receipt.size == envelope.count else {
            throw CloudBackupError.invalidPackage
        }
        let version = receipt.version
        // This is evidence of a completed upload, not evidence that the
        // remote backup still exists. No request is made when opening Home.
        try verifyBinding(expectedBindingID, currentToken: CloudBackupKeyStore.loadToken()?.token)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: CloudBackupAuto.confirmedUploadKey)
        return version
    }

    static func download(version: Int?, expectedBindingID: String) async throws -> Data {
        guard CloudBackupKeyStore.loadToken() != nil else { throw CloudBackupError.notBound }
        var components = URLComponents(url: baseURL.appendingPathComponent("api/cloud-backup/download"),
                                       resolvingAgainstBaseURL: false)
        if let version {
            guard version > 0 else { throw CloudBackupError.invalidPackage }
            components?.queryItems = [URLQueryItem(name: "v", value: String(version))]
        }
        guard let url = components?.url else { throw CloudBackupError.invalidPackage }
        let (data, _) = try await send(url: url, method: "GET", expectedBindingID: expectedBindingID)
        return data
    }

    static func revoke(expectedBindingID: String) async throws {
        do {
            _ = try await send("api/cloud-backup/revoke", method: "POST", expectedBindingID: expectedBindingID)
        } catch CloudBackupError.unauthorized {
            // A retry after revocation can find the token already invalid.
        }
        guard try CloudBackupKeyStore.clearToken(expectedBindingID: expectedBindingID) else {
            throw CloudBackupError.unbindPending
        }
        UserDefaults.standard.removeObject(forKey: CloudBackupAuto.digestDefaultsKey)
        UserDefaults.standard.removeObject(forKey: CloudBackupAuto.confirmedUploadKey)
    }

    /// Full round trip used by the page's "Back up now": build,
    /// encrypt, upload; records the content digest so the
    /// automatic pass does not immediately re-upload the same set.
    @discardableResult
    static func backUpNow(expectedBindingID: String) async throws -> Int {
        guard let binding = CloudBackupKeyStore.loadToken() else { throw CloudBackupError.notBound }
        try verifyBinding(expectedBindingID, currentToken: binding.token)
        if CloudBackupKeyStore.loadKey() == nil {
            let existing = try await list()
            guard existing.isEmpty else { throw CloudBackupError.keyUnavailable }
            try verifyBinding(expectedBindingID, currentToken: CloudBackupKeyStore.loadToken()?.token)
        }
        guard let key = CloudBackupKeyStore.ensureKey() else { throw CloudBackupError.keyUnavailable }
        let payload = try await CloudBackupPackage.buildPayload()
        let envelope = try CloudBackupCrypto.seal(payload, key: key)
        try Task.checkCancellation()
        guard CloudBackupKeyStore.loadToken()?.token == binding.token else { throw CloudBackupError.notBound }
        guard CloudBackupKeyStore.loadKey() == key else { throw CloudBackupError.keyUnavailable }
        let version = try await upload(envelope: envelope, expectedBindingID: expectedBindingID)
        if let digest = CloudBackupPackage.contentDigest(payload),
           CloudBackupKeyStore.loadToken()?.token == binding.token, CloudBackupKeyStore.loadKey() == key {
            UserDefaults.standard.set(digest, forKey: CloudBackupAuto.digestDefaultsKey)
        }
        return version
    }

    /// Downloads and decrypts a cloud version and applies it.
    /// Decryption happens before any local write, so a wrong key
    /// leaves local state untouched.
    @discardableResult
    static func restore(version: RemoteVersion) async throws -> CloudBackupPackage.ApplyReport {
        guard let requested = version.bindingID else { throw CloudBackupError.bindingChanged }
        guard let binding = CloudBackupKeyStore.loadToken() else { throw CloudBackupError.notBound }
        try verifyBinding(requested, currentToken: binding.token)
        guard let key = CloudBackupKeyStore.loadKey() else { throw CloudBackupError.keyUnavailable }
        let envelope = try await download(version: version.version, expectedBindingID: requested)
        let payload = try CloudBackupCrypto.open(envelope, key: key)
        try Task.checkCancellation()
        guard CloudBackupKeyStore.loadToken()?.token == binding.token else { throw CloudBackupError.notBound }
        guard CloudBackupKeyStore.loadKey() == key else { throw CloudBackupError.keyUnavailable }
        return try await CloudBackupPackage.apply(payload)
    }
}

// MARK: - Automatic backup & reinstall detection

enum CloudBackupAuto {
    static let digestDefaultsKey = "cloudBackup.lastUploadedDigest"
    static let confirmedUploadKey = "cloudBackup.confirmedUploadTime"
    private static let enabledDefaultsKey = "cloudBackup.autoEnabled"

    /// Default on; the page states plainly that uploads are
    /// encrypted on device before they leave it.
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledDefaultsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledDefaultsKey) }
    }

    /// Foreground pass: when bound and the key is present, upload
    /// only if the backup collection actually changed since the
    /// last successful upload. Failures are silent here (the page
    /// shows state); nothing is ever uploaded unencrypted.
    private final class UploadGate: @unchecked Sendable {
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
    private static let uploadGate = UploadGate()

    static func uploadIfChanged() async {
        guard isEnabled, !Task.isCancelled, let binding = CloudBackupKeyStore.loadToken(),
              let key = CloudBackupKeyStore.loadKey(), uploadGate.begin() else { return }
        defer { uploadGate.end() }
        // A reinstall must not rotate a recoverable library out of the
        // five remote slots before the restore decision or a manual backup.
        if UserDefaults.standard.string(forKey: digestDefaultsKey) == nil {
            guard let local = try? await GestaltFileStore.live().backups() else { return }
            if local.isEmpty {
                guard let existing = try? await CloudBackupService.list(), existing.isEmpty else { return }
            }
        }
        guard let payload = try? await CloudBackupPackage.buildPayload(),
              let digest = CloudBackupPackage.contentDigest(payload),
              digest != UserDefaults.standard.string(forKey: digestDefaultsKey),
              let envelope = try? CloudBackupCrypto.seal(payload, key: key) else { return }
        guard isEnabled, !Task.isCancelled, CloudBackupKeyStore.loadToken()?.token == binding.token,
              CloudBackupKeyStore.loadKey() == key,
              (try? await CloudBackupService.upload(envelope: envelope,
                                                   expectedBindingID: CloudBackupService.identity(binding.token))) != nil,
              CloudBackupKeyStore.loadToken()?.token == binding.token else { return }
        UserDefaults.standard.set(digest, forKey: digestDefaultsKey)
    }

    /// The reinstall case: this install has no local backups but
    /// the device is still bound and the cloud holds a version —
    /// the root view offers its restore on first launch.
    static func availableRestore() async -> CloudBackupService.RemoteVersion? {
        guard CloudBackupKeyStore.loadToken() != nil,
              CloudBackupKeyStore.loadKey() != nil,
              let records = try? await GestaltFileStore.live().backups(),
              records.isEmpty,
              let versions = try? await CloudBackupService.list() else { return nil }
        return versions.last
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
