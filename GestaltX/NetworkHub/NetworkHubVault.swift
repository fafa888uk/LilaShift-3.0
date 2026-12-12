// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Darwin
import Foundation
import NetworkHubCore
import Security

actor NetworkHubVault {
    private let file: URL
    private let service: String
    private let beforeRestoreReadback: @Sendable () throws -> Void
    private var loaded: HubLibrary?

    enum RecoveryError: Error, Equatable {
        case missingLibraryKey
        case invalidRecoveryKey
        case truncatedBackup
    }

    enum RestoreFailure: Error, Equatable {
        case stalePreview
        case externalResultPreserved
        case previousLibraryVerified
        case rollbackNotVerified
    }

    init(
        root: URL = URL.applicationSupportDirectory.appending(path: "NetworkHub", directoryHint: .isDirectory),
        service: String = (Bundle.main.bundleIdentifier ?? "com.fafa.lilashift.aurora") + ".network-hub",
        beforeRestoreReadback: @escaping @Sendable () throws -> Void = {}
    ) {
        self.file = root.appending(path: "library.v1")
        self.service = service
        self.beforeRestoreReadback = beforeRestoreReadback
    }

    func snapshot() throws -> HubLibrary {
        if let loaded { return loaded }
        let data: Data
        do {
            data = try Self.read(file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            let empty = HubLibrary()
            loaded = empty
            return empty
        }
        guard let key = try key(create: false) else { throw RecoveryError.missingLibraryKey }
        let library = try Self.open(data, key: key)
        loaded = library
        return library
    }

    @discardableResult
    func update(_ change: @Sendable (inout HubLibrary) throws -> Void) throws -> HubLibrary {
        var library = try snapshot()
        try change(&library)
        return try save(library)
    }

    func backup() throws -> (data: Data, recoveryKey: String) {
        let key = SymmetricKey(size: .bits256)
        let data = try Self.sealBackup(snapshot(), key: key)
        return (data, key.withUnsafeBytes { Data($0).base64EncodedString() })
    }

    struct BackupMetadata: Codable, Sendable {
        let formatVersion: Int
        let appVersion: String
        let buildNumber: String
        let dataSchemaVersion: Int
        let createdAt: Date
        let sha256: String
        let subscriptions: Int
        let nodes: Int
        let events: Int
    }

    struct Counts: Sendable, Equatable {
        let subscriptions: Int
        let nodes: Int
        let events: Int

        init(_ library: HubLibrary) {
            subscriptions = library.subscriptions.count
            nodes = library.subscriptions.reduce(0) { $0 + $1.nodes.count }
            events = library.events.count
        }
    }

    struct PreparedRestore: Sendable {
        fileprivate let library: HubLibrary
        fileprivate let previousDigest: String?
        let before: Counts
        let incoming: Counts
        let metadata: BackupMetadata?
        var subscriptionCount: Int { incoming.subscriptions }
        var nodeCount: Int { incoming.nodes }
        var eventCount: Int { incoming.events }
    }

    private func storedBytes() throws -> Data? {
        do { return try Self.read(file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    private func existingLibrary(_ bytes: Data?) throws -> HubLibrary {
        guard let bytes else { return HubLibrary() }
        guard let existingKey = try key(create: false) else { throw RecoveryError.missingLibraryKey }
        return try Self.open(bytes, key: existingKey)
    }

    func prepareRestore(_ data: Data, recoveryKey: String) throws -> PreparedRestore {
        try Task.checkCancellation()
        guard recoveryKey.utf8.count == 44, let keyData = Data(base64Encoded: recoveryKey),
              keyData.count == 32 else { throw RecoveryError.invalidRecoveryKey }
        let candidate = try Self.openBackup(data, key: SymmetricKey(data: keyData))
        return try makePreview(candidate.library, metadata: candidate.metadata)
    }

    private func makePreview(_ library: HubLibrary, metadata: BackupMetadata?) throws -> PreparedRestore {
        let bytes = try storedBytes()
        let before = try existingLibrary(bytes)
        return PreparedRestore(library: library, previousDigest: bytes.map { BackupEngine.sha256Hex(of: $0) },
                               before: Counts(before), incoming: Counts(library), metadata: metadata)
    }

    func restore(_ data: Data, recoveryKey: String) throws -> HubLibrary {
        try restore(prepareRestore(data, recoveryKey: recoveryKey))
    }

    func restore(_ prepared: PreparedRestore) throws -> HubLibrary {
        try Task.checkCancellation()
        // Bind the confirmation to the exact app-owned file shown in the preview.
        // A newly created or removed file also invalidates the preview.
        let oldBytes = try storedBytes()
        let digest = oldBytes.map { BackupEngine.sha256Hex(of: $0) }
        guard digest == prepared.previousDigest else {
            loaded = nil
            throw RestoreFailure.stalePreview
        }
        let previous = try existingLibrary(oldBytes)

        var incoming = prepared.library
        if try Self.sameContents(previous, incoming) {
            loaded = previous
            return previous
        }
        // Ignore the audit entry from an already-applied identical import,
        // including the normal 200-entry cap. Do not create duplicate history.
        if let last = previous.events.last, last.kind == .storageRestored {
            var alreadyApplied = incoming
            alreadyApplied.events = Array((alreadyApplied.events + [last]).suffix(200))
            if try Self.sameContents(previous, alreadyApplied) {
                loaded = previous
                return previous
            }
        }

        incoming.record(.storageRestored)
        guard let key = try key(create: true) else { throw HubError.storageFailure }
        let replacement = try Self.seal(incoming, key: key)
        try prepareDirectory()
        let options: Data.WritingOptions = [.atomic, .completeFileProtection]
        let previousBytes: Data
        if let oldBytes { previousBytes = oldBytes }
        else { previousBytes = try Self.seal(previous, key: key) }
        let safetyCopy = file.deletingLastPathComponent().appending(path: "pre-restore-\(UUID().uuidString).v1")
        try previousBytes.write(to: safetyCopy, options: options)
        guard try Self.read(safetyCopy) == previousBytes else { throw HubError.storageFailure }

        // Once replacement begins, complete verification or rollback even
        // if the view goes away. Before that point cancellation cannot write.
        try Task.checkCancellation()
        guard try storedBytes() == oldBytes else {
            loaded = nil
            throw RestoreFailure.stalePreview
        }
        try replacement.write(to: file, options: options)
        do {
            try beforeRestoreReadback()
            let actual = try Self.read(file)
            guard actual == replacement else { throw HubError.storageFailure }
            let verified = try Self.open(actual, key: key)
            loaded = verified
            return verified
        } catch {
            // The encrypted safety copy remains even when verification fails.
            // Never replace edits or recreate a deletion made by another writer.
            loaded = nil
            let current: Data?
            do { current = try storedBytes() }
            catch { throw RestoreFailure.rollbackNotVerified }
            if current == oldBytes {
                loaded = previous
                throw RestoreFailure.previousLibraryVerified
            }
            guard current == replacement else { throw RestoreFailure.externalResultPreserved }
            do {
                if let oldBytes {
                    try oldBytes.write(to: file, options: options)
                    let rolledBack = try Self.read(file)
                    guard rolledBack == oldBytes else { throw HubError.storageFailure }
                    loaded = try Self.open(rolledBack, key: key)
                } else {
                    try FileManager.default.removeItem(at: file)
                    guard try storedBytes() == nil else { throw HubError.storageFailure }
                    loaded = previous
                }
            } catch {
                throw RestoreFailure.rollbackNotVerified
            }
            throw RestoreFailure.previousLibraryVerified
        }
    }

    private static func sameContents(_ lhs: HubLibrary, _ rhs: HubLibrary) throws -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(lhs) == encoder.encode(rhs)
    }

    func prepareShare() throws {
        try SharedNetworkInbox.publish(shareKey().publicKey)
    }

    func readSharedConfiguration(_ entry: SharedNetworkInbox.Entry) throws -> Data {
        try SharedNetworkInbox.open(entry, with: shareKey())
    }

    private func shareKey() throws -> Curve25519.KeyAgreement.PrivateKey {
        guard let key = try key(create: true) else { throw HubError.storageFailure }
        let derived = HKDF<SHA256>.deriveKey(inputKeyMaterial: key,
            info: Data("LilaShift Network Hub share recipient v1".utf8), outputByteCount: 32)
        return try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: derived.withUnsafeBytes { Data($0) })
    }

    func clear(discardSharedInbox: Bool = true) throws -> HubLibrary {
        do { try FileManager.default.removeItem(at: file) }
        catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {}
        let status = SecItemDelete(query as CFDictionary)
        if discardSharedInbox { SharedNetworkInbox.discardAll() }
        loaded = HubLibrary()
        guard status == errSecSuccess || status == errSecItemNotFound else { throw HubError.storageFailure }
        return HubLibrary()
    }

    private func save(_ value: HubLibrary) throws -> HubLibrary {
        let library = try value.validated()
        guard let key = try key(create: true) else { throw HubError.storageFailure }
        let encrypted = try Self.seal(library, key: key)
        try prepareDirectory()
        try encrypted.write(to: file, options: [.atomic, .completeFileProtection])
        loaded = library
        return library
    }

    private func prepareDirectory() throws {
        var directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try directory.setResourceValues(options)
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: "library-v1"]
    }

    private func key(create: Bool) throws -> SymmetricKey? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, data.count == 32 { return SymmetricKey(data: data) }
        guard status == errSecItemNotFound else { throw HubError.storageFailure }
        guard create else { return nil }

        let key = SymmetricKey(size: .bits256)
        var entry = query
        entry[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let addStatus = SecItemAdd(entry as CFDictionary, nil)
        if addStatus == errSecDuplicateItem { return try self.key(create: false) }
        guard addStatus == errSecSuccess else { throw HubError.storageFailure }
        return key
    }

    private static let context = Data("LilaShift Network Hub v1".utf8)
    private static let backupMagic = Data("LILANETB".utf8)
    private static let backupVersion: UInt8 = 2
    private static let maxBackupMetadataBytes = 4096
    // Eight marker bytes, one version byte, four length bytes and 28 AES-GCM bytes.
    static let maxBackupBytes = HubLibrary.maxStoredBytes + maxBackupMetadataBytes + 41

    private static func sealBackup(_ library: HubLibrary, key: SymmetricKey) throws -> Data {
        let libraryBytes = try JSONEncoder().encode(library)
        guard libraryBytes.count <= HubLibrary.maxStoredBytes else { throw HubError.tooLarge }
        let metadata = BackupMetadata(
            formatVersion: Int(backupVersion),
            appVersion: GestaltBrand.version, buildNumber: GestaltBrand.build,
            dataSchemaVersion: library.version, createdAt: Date(),
            sha256: BackupEngine.sha256Hex(of: libraryBytes),
            subscriptions: library.subscriptions.count,
            nodes: library.subscriptions.reduce(0) { $0 + $1.nodes.count },
            events: library.events.count)
        let metadataBytes = try JSONEncoder().encode(metadata)
        guard metadataBytes.count <= maxBackupMetadataBytes else { throw HubError.tooLarge }
        let count = UInt32(metadataBytes.count)
        let length = Data([UInt8(truncatingIfNeeded: count >> 24), UInt8(truncatingIfNeeded: count >> 16),
                           UInt8(truncatingIfNeeded: count >> 8), UInt8(truncatingIfNeeded: count)])
        let header = backupMagic + Data([backupVersion])
        let plaintext = length + metadataBytes + libraryBytes
        guard let combined = try AES.GCM.seal(plaintext, using: key, authenticating: header).combined else {
            throw HubError.storageFailure
        }
        return header + combined
    }

    private static func openBackup(_ data: Data, key: SymmetricKey) throws -> (library: HubLibrary, metadata: BackupMetadata?) {
        guard data.count <= maxBackupBytes else { throw HubError.tooLarge }
        guard data.starts(with: backupMagic) else {
            // 5.4 used raw AES-GCM combined bytes, with no trusted metadata.
            guard data.count >= 28 else { throw RecoveryError.truncatedBackup }
            return (try open(data, key: key, validatingImport: true), nil)
        }
        let remainder = data.dropFirst(backupMagic.count)
        guard let version = remainder.first else { throw RecoveryError.truncatedBackup }
        guard version == backupVersion else { throw HubError.unsupportedVersion }
        guard remainder.count >= 29 else { throw RecoveryError.truncatedBackup }
        let header = Data(data.prefix(backupMagic.count + 1))
        let clear: Data
        do {
            let box = try AES.GCM.SealedBox(combined: Data(remainder.dropFirst()))
            clear = try AES.GCM.open(box, using: key, authenticating: header)
        } catch { throw HubError.invalidBackup }

        guard clear.count >= 4 else { throw HubError.invalidBackup }
        let length = clear.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
        guard (1...maxBackupMetadataBytes).contains(length), length <= clear.count - 4 else {
            throw HubError.invalidBackup
        }
        let metadata: BackupMetadata
        do {
            metadata = try JSONDecoder().decode(BackupMetadata.self, from: Data(clear.dropFirst(4).prefix(length)))
        } catch { throw HubError.invalidBackup }
        let libraryBytes = Data(clear.dropFirst(4 + length))
        guard libraryBytes.count <= HubLibrary.maxStoredBytes,
              metadata.formatVersion == Int(version),
              metadata.createdAt.timeIntervalSinceReferenceDate.isFinite,
              metadata.sha256 == BackupEngine.sha256Hex(of: libraryBytes) else { throw HubError.invalidBackup }
        guard metadata.dataSchemaVersion == HubLibrary.currentVersion else { throw HubError.unsupportedVersion }
        let library = try decodeLibrary(libraryBytes, validatingImport: true)
        let counts = Counts(library)
        guard library.version == metadata.dataSchemaVersion, counts.subscriptions == metadata.subscriptions,
              counts.nodes == metadata.nodes, counts.events == metadata.events else { throw HubError.invalidBackup }
        return (library, metadata)
    }

    private static func seal(_ library: HubLibrary, key: SymmetricKey) throws -> Data {
        let plaintext = try JSONEncoder().encode(library)
        guard plaintext.count <= HubLibrary.maxStoredBytes else { throw HubError.tooLarge }
        guard let combined = try AES.GCM.seal(plaintext, using: key, authenticating: context).combined else {
            throw HubError.storageFailure
        }
        return combined
    }

    private static func open(_ data: Data, key: SymmetricKey, validatingImport: Bool = false) throws -> HubLibrary {
        guard data.count <= HubLibrary.maxStoredBytes + 28 else { throw HubError.tooLarge }
        let plaintext: Data
        do {
            plaintext = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: context)
        } catch { throw HubError.invalidBackup }
        return try decodeLibrary(plaintext, validatingImport: validatingImport)
    }

    private static func decodeLibrary(_ plaintext: Data, validatingImport: Bool) throws -> HubLibrary {
        do {
            let library = try JSONDecoder().decode(HubLibrary.self, from: plaintext).validated()
            if validatingImport {
                // Codable can silently drop unknown keys. Refuse an import
                // whose authenticated schema would lose data when saved.
                let input = try JSONSerialization.jsonObject(with: plaintext)
                let rebuilt = try JSONSerialization.jsonObject(with: JSONEncoder().encode(library))
                let inputBytes = try JSONSerialization.data(withJSONObject: input, options: [.sortedKeys])
                let rebuiltBytes = try JSONSerialization.data(withJSONObject: rebuilt, options: [.sortedKeys])
                guard inputBytes == rebuiltBytes else { throw HubError.invalidBackup }
            }
            return library
        } catch let error as HubError { throw error }
        catch { throw HubError.invalidBackup }
    }

    nonisolated static func read(_ url: URL, limit: Int = HubLibrary.maxStoredBytes + 28) throws -> Data {
        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC) } ?? -1
        }
        guard descriptor >= 0 else {
            if errno == ENOENT { throw CocoaError(.fileReadNoSuchFile) }
            throw HubError.storageFailure
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, (metadata.st_mode & S_IFMT) == S_IFREG else {
            throw HubError.invalidFormat
        }
        guard metadata.st_size <= limit else { throw HubError.tooLarge }
        var data = Data()
        while let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty {
            guard data.count <= limit - chunk.count else { throw HubError.tooLarge }
            data.append(chunk)
        }
        guard data.count == metadata.st_size else { throw HubError.storageFailure }
        return data
    }
}
