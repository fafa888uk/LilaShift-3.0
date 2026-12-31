// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// A local copy only. No stored path points back to the imported source or to a system file.
struct LocalPlistWorkspace {
    enum Failure: Error, Equatable {
        case unsupportedFile, tooLarge, notDictionary, staleRevision, damagedRecord, noChange
        case emptyFile, notReady, permissionDenied
        case writeRolledBack, rollbackNotVerified, backupIdentityConflict
    }

    struct Record: Codable, Identifiable, Equatable, Sendable {
        let id: UUID
        let name: String
        let original: Data
        let originalSHA: String
        var working: Data
        var workingSHA: String
        var previous: Data? = nil
        var previousSHA: String? = nil
    }

    struct Change: Equatable {
        let recordID: UUID
        let beforeSHA: String
        let afterSHA: String
        let changedKeys: [String]
        let bytes: Data
    }

    static let maxBytes = 1_048_576
    // A historical authenticated export can hold both the original
    // plist fields and the sealed payload bytes.
    static let maxExternalBackupBytes = 2 * maxBytes + 65_536
    private static let maxRecordBytes = 6 * maxBytes
    private static let writeLock = NSLock()
    let root: URL
    private let beforeReadBack: @Sendable (URL) throws -> Void

    init(root: URL, beforeReadBack: @escaping @Sendable (URL) throws -> Void = { _ in }) {
        self.root = root
        self.beforeReadBack = beforeReadBack
    }

    static func readSelectedFile(_ url: URL) throws -> Data {
        try readSelectedFile(url, limit: maxBytes)
    }

    static func readSelectedFileAsync(_ url: URL, limit: Int) async throws -> Data {
        try await SharedPlistReadJob(NSFileCoordinator()).run { coordinator in
            try readSelectedFile(url, limit: limit, coordinator: coordinator)
        }
    }

    /// Keep the security scope until the provider has materialized the
    /// item and the coordinated, bounded descriptor read has completed.
    static func readSelectedFile(_ url: URL, limit: Int,
                                 coordinator: NSFileCoordinator = NSFileCoordinator()) throws -> Data {
        guard url.isFileURL else { throw Failure.unsupportedFile }
        try Task.checkCancellation()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // A FIFO can block coordination itself. A missing placeholder,
        // however, is legitimate: the provider may supply a new URL.
        var info = stat()
        let status = url.withUnsafeFileSystemRepresentation { path in
            path.map { lstat($0, &info) } ?? -1
        }
        guard status != 0 || (info.st_mode & S_IFMT) == S_IFREG else { throw Failure.unsupportedFile }
        do {
            if let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
               values.isUbiquitousItem == true, let download = values.ubiquitousItemDownloadingStatus,
               download != .current {
                try FileManager.default.startDownloadingUbiquitousItem(at: url)
                throw Failure.notReady
            }
            var failure: NSError?
            var result: Result<Data, Error>?
            coordinator.coordinate(readingItemAt: url, options: [], error: &failure) { item in
                result = Result { try readRegularFile(item, limit: limit) }
            }
            try Task.checkCancellation()
            if let failure { throw failure }
            guard let result else { throw Failure.notReady }
            let bytes = try result.get()
            guard !bytes.isEmpty else { throw Failure.emptyFile }
            return bytes
        } catch let error as CocoaError where error.code == .userCancelled {
            throw CancellationError()
        } catch let error as CocoaError where error.code == .fileReadNoPermission {
            throw Failure.permissionDenied
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        }
    }

    /// Size of a picked file without reading it, for the
    /// per-type pre-checks. Nil when it cannot be determined.
    static func selectedFileSize(_ url: URL) -> Int? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.intValue
    }

    static func selectedFileDate(_ url: URL) -> Date? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attributes?[.creationDate] as? Date ?? attributes?[.modificationDate] as? Date
    }

    static func readSelectedBackupExport(_ url: URL) throws -> Data {
        let bytes = try readSelectedFile(url, limit: maxExternalBackupBytes)
        try SharedPlistInbox.validate(bytes)
        return bytes
    }

    static func readAppBackupFile(_ url: URL, limit: Int = maxBytes) throws -> Data {
        try readRegularFile(url, limit: limit)
    }

    private static func readRegularFile(_ url: URL, limit: Int) throws -> Data {
        // Inspect and read the same descriptor: path metadata can race
        // with a replace, symlink, or provider growing the selected file.
        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) } ?? -1
        }
        guard descriptor >= 0 else {
            if errno == EACCES || errno == EPERM { throw Failure.permissionDenied }
            if errno == EBUSY || errno == EAGAIN { throw Failure.notReady }
            throw Failure.unsupportedFile
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            throw Failure.unsupportedFile
        }
        guard info.st_size >= 0, info.st_size <= limit else { throw Failure.tooLarge }
        var bytes = Data()
        while let chunk = try handle.read(upToCount: 32_768), !chunk.isEmpty {
            guard chunk.count <= limit - bytes.count else { throw Failure.tooLarge }
            bytes.append(chunk)
        }
        var after = stat()
        guard fstat(descriptor, &after) == 0, bytes.count == info.st_size,
              info.st_size == after.st_size,
              info.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              info.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { throw Failure.notReady }
        return bytes
    }

    func importCopy(_ data: Data, name: String) throws -> Record {
        _ = try Self.dictionary(data)
        let digest = Self.sha(data)
        let created = Record(
            id: UUID(), name: String(name.prefix(100)), original: data, originalSHA: digest,
            working: data, workingSHA: digest
        )
        return try persistAndReadBack(created)
    }

    /// What a re-import of `data` would meet in this workspace.
    func duplicateState(id: UUID, data: Data) -> RestoreEngine.DuplicateState {
        guard FileManager.default.fileExists(atPath: path(id).path),
              let current = try? read(id).value, current.original == data else { return .none }
        return current.working == data ? .identical : .editedCopy
    }

    /// A backup UUID owns one sandbox copy. Imported data never names
    /// a filesystem target and cannot replace a different copy with the same UUID.
    /// Re-importing over a locally edited copy follows the user's
    /// explicit policy: keep the edits, save a separate copy, or
    /// restore the original (the edited bytes stay as `previous`,
    /// so the overwrite keeps a rollback).
    func restoreBackupCopy(id: UUID, name: String, data: Data,
                           policy: RestoreEngine.DuplicatePolicy = .restoreOriginal)
        throws -> (record: Record, changed: Bool) {
        _ = try Self.dictionary(data)
        if FileManager.default.fileExists(atPath: path(id).path) {
            let current = try read(id).value
            guard current.original == data else { throw Failure.backupIdentityConflict }
            guard current.working != data else { return (current, false) }
            switch policy {
            case .keepEdited:
                return (current, false)
            case .saveAsNew:
                return (try importCopy(data, name: name), true)
            case .restoreOriginal:
                return (try restoreOriginal(id: id, expectedSHA: current.workingSHA), true)
            }
        }
        let digest = Self.sha(data)
        let copy = Record(id: id, name: String(name.prefix(100)), original: data, originalSHA: digest,
                          working: data, workingSHA: digest)
        return (try persistAndReadBack(copy), true)
    }

    func records() throws -> [Record] {
        let (valid, unreadable) = try listCopies()
        guard unreadable == 0 else { throw Failure.damagedRecord }
        return valid
    }

    /// A damaged record must not hide the other copies in the UI.
    /// Report unreadable entries without changing or deleting them.
    func listCopies() throws -> (records: [Record], unreadable: Int) {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let urls = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let ids = Set(urls.filter { $0.pathExtension == "json" }
            .compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) })
        let valid = ids.compactMap { try? read($0).value }
            .sorted { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }
        return (valid, ids.count - valid.count)
    }

    func stage(xml: String, for record: Record) throws -> Change {
        let candidate = Data(xml.utf8)
        let before = try Self.dictionary(record.working)
        let after = try Self.dictionary(candidate)
        let changed = try Set(before.keys).union(after.keys).sorted().filter {
            try Self.encodedValue(before[$0]) != Self.encodedValue(after[$0])
        }
        guard !changed.isEmpty else { throw Failure.noChange }
        return Change(
            recordID: record.id, beforeSHA: record.workingSHA, afterSHA: Self.sha(candidate),
            changedKeys: changed, bytes: candidate
        )
    }

    func apply(_ change: Change) throws -> Record {
        let before = try read(change.recordID)
        var current = before.value
        guard current.workingSHA == change.beforeSHA else { throw Failure.staleRevision }
        _ = try Self.dictionary(change.bytes)
        guard Self.sha(change.bytes) == change.afterSHA else { throw Failure.damagedRecord }
        current.previous = current.working
        current.previousSHA = current.workingSHA
        current.working = change.bytes
        current.workingSHA = change.afterSHA
        return try persistAndReadBack(current, replacing: before)
    }

    func restoreOriginal(id: UUID, expectedSHA: String) throws -> Record {
        let original = try read(id)
        var current = original.value
        guard current.workingSHA == expectedSHA else { throw Failure.staleRevision }
        guard current.working != current.original else { return current }
        current.previous = current.working
        current.previousSHA = current.workingSHA
        current.working = current.original
        current.workingSHA = current.originalSHA
        return try persistAndReadBack(current, replacing: original)
    }

    func restorePrevious(id: UUID, expectedSHA: String) throws -> Record {
        let original = try read(id)
        var current = original.value
        guard current.workingSHA == expectedSHA else { throw Failure.staleRevision }
        guard let before = current.previous, let digest = current.previousSHA else { throw Failure.noChange }
        guard current.working != before else { return current }
        current.previous = current.working
        current.previousSHA = current.workingSHA
        current.working = before
        current.workingSHA = digest
        return try persistAndReadBack(current, replacing: original)
    }

    static func editableXML(_ data: Data) throws -> String {
        let bytes = try PropertyListSerialization.data(fromPropertyList: dictionary(data), format: .xml, options: 0)
        guard bytes.count <= maxBytes else { throw Failure.tooLarge }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func dictionary(_ data: Data) throws -> [String: Any] {
        guard data.count <= maxBytes else { throw Failure.tooLarge }
        guard let values = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw Failure.notDictionary
        }
        return values
    }

    private static func encodedValue(_ value: Any?) throws -> Data? {
        guard let value else { return nil }
        return try PropertyListSerialization.data(fromPropertyList: [value], format: .xml, options: 0)
    }

    private static func sha(_ bytes: Data) -> String {
        // ADR-2-08: BackupEngine owns the only SHA-256 implementation.
        BackupEngine.sha256Hex(of: bytes)
    }

    private typealias StoredCopy = (value: Record, exactBytes: Data)

    private func persistAndReadBack(_ record: Record, replacing prior: StoredCopy? = nil) throws -> Record {
        try Self.writeLock.withLock {
            try writeAndVerify(record, replacing: prior)
        }
    }

    private func writeAndVerify(_ record: Record, replacing prior: StoredCopy?) throws -> Record {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let payload = try JSONEncoder().encode(record)
        guard try Self.decodeRecord(payload, id: record.id) == record else { throw Failure.damagedRecord }
        let url = path(record.id)
        if let prior {
            // Check the complete prior record, not just its working payload.
            guard try Self.readRegularFile(url, limit: Self.maxRecordBytes) == prior.exactBytes else {
                throw Failure.staleRevision
            }
        } else if FileManager.default.fileExists(atPath: url.path)
                    || (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil {
            throw Failure.backupIdentityConflict
        }
        try Self.write(payload, to: url)
        do {
            try beforeReadBack(url)
            let actual = try read(record.id)
            guard actual.value == record, actual.exactBytes == payload else { throw Failure.damagedRecord }
            return actual.value
        } catch {
            do {
                if let prior {
                    try Self.write(prior.exactBytes, to: url)
                    let rolledBack = try read(record.id)
                    guard rolledBack.value == prior.value, rolledBack.exactBytes == prior.exactBytes else {
                        throw Failure.damagedRecord
                    }
                } else {
                    // A failed first import never had a prior copy. Remove
                    // only the bytes this transaction wrote.
                    guard try Self.readRegularFile(url, limit: Self.maxRecordBytes) == payload else {
                        throw Failure.damagedRecord
                    }
                    try FileManager.default.removeItem(at: url)
                    guard !FileManager.default.fileExists(atPath: url.path) else {
                        throw Failure.damagedRecord
                    }
                }
            } catch { throw Failure.rollbackNotVerified }
            throw Failure.writeRolledBack
        }
    }

    private static func write(_ payload: Data, to url: URL) throws {
#if os(iOS)
        try payload.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
#else
        try payload.write(to: url, options: [.atomic])
#endif
    }

    private func read(_ id: UUID) throws -> StoredCopy {
        let exactBytes = try Self.readRegularFile(path(id), limit: Self.maxRecordBytes)
        return (try Self.decodeRecord(exactBytes, id: id), exactBytes)
    }

    private static func decodeRecord(_ bytes: Data, id: UUID) throws -> Record {
        guard bytes.count <= maxRecordBytes,
              let object = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              Set(object.keys).isSubset(of: ["id", "name", "original", "originalSHA", "working", "workingSHA", "previous", "previousSHA"])
        else { throw Failure.damagedRecord }
        // 5.4 records omit both previous fields until their first edit.
        // An unknown envelope field is not safe to round-trip with Codable.
        let value = try JSONDecoder().decode(Record.self, from: bytes)
        guard value.id == id, value.original.count <= maxBytes, value.working.count <= maxBytes,
              sha(value.original) == value.originalSHA, sha(value.working) == value.workingSHA,
              (try? dictionary(value.original)) != nil, (try? dictionary(value.working)) != nil
        else { throw Failure.damagedRecord }
        switch (value.previous, value.previousSHA) {
        case (nil, nil): break
        case (let before?, let digest?) where before.count <= maxBytes
            && sha(before) == digest && (try? dictionary(before)) != nil: break
        default: throw Failure.damagedRecord
        }
        return value
    }

    private func path(_ id: UUID) -> URL { root.appendingPathComponent("\(id.uuidString).json", isDirectory: false) }
}
