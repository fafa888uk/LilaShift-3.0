// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// Only file URLs handed to the app by the document picker. Vault entries
/// never persist a security-scoped bookmark or authorize a future write.
struct SelectedFileVault: Sendable {
    enum Failure: Error, Equatable {
        case notAPFS, invalidFile, changed, invalidSnapshot, mismatch, rollbackFailed, noChange, unsupportedType
    }
    struct Entry: Identifiable, Sendable, Codable {
        let id: UUID
        let created: Date
        let name: String
        let hash: String
        let size: Int
    }
    struct Document: Sendable {
        let url: URL
        let bytes: Data
        let hash: String
        var name: String { url.lastPathComponent }
        var isPlist: Bool { url.pathExtension.lowercased() == "plist" }

        func editable() throws -> String {
            guard bytes.count <= LocalPlistWorkspace.maxBytes else { throw LocalPlistWorkspace.Failure.tooLarge }
            if isPlist { return try LocalPlistWorkspace.editableXML(bytes) }
            guard ["txt", "json", "xml", "md", "csv"].contains(url.pathExtension.lowercased()),
                  !bytes.contains(0), let text = String(data: bytes, encoding: .utf8) else { throw Failure.unsupportedType }
            return text
        }

        func encoded(_ draft: String) throws -> Data {
            let raw = Data(draft.utf8)
            guard raw.count <= LocalPlistWorkspace.maxBytes else { throw LocalPlistWorkspace.Failure.tooLarge }
            var result = raw
            if isPlist {
                var originalFormat = PropertyListSerialization.PropertyListFormat.xml
                _ = try PropertyListSerialization.propertyList(from: bytes, format: &originalFormat)
                guard originalFormat == .xml || originalFormat == .binary,
                      let value = try PropertyListSerialization.propertyList(from: raw, format: nil) as? [String: Any] else {
                    throw Failure.unsupportedType
                }
                result = try PropertyListSerialization.data(fromPropertyList: value, format: originalFormat, options: 0)
            } else {
                _ = try editable()
                if url.pathExtension.lowercased() == "json" { _ = try JSONSerialization.jsonObject(with: raw, options: [.fragmentsAllowed]) }
            }
            guard bytes != result else { throw Failure.noChange }
            return result
        }
    }

    static let shared = SelectedFileVault(root: URL.applicationSupportDirectory.appendingPathComponent("APFSVault", isDirectory: true))
    private let root: URL
    private static let limit = 32 * 1024 * 1024

    init(root: URL) { self.root = root }

    private func coordinate<T>(_ url: URL, writing: Bool, action: @escaping (URL) throws -> T) throws -> T {
        guard url.isFileURL else { throw Failure.invalidFile }
        let securityScope = url.startAccessingSecurityScopedResource()
        defer { if securityScope { url.stopAccessingSecurityScopedResource() } }
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var error: NSError?
        var response: Result<T, Error>?
        let run: (URL) -> Void = { file in response = Result { try action(file) } }
        if writing {
            coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &error, byAccessor: run)
        } else {
            coordinator.coordinate(readingItemAt: url, options: [], error: &error, byAccessor: run)
        }
        if let error { throw error }
        guard let response else { throw Failure.invalidFile }
        return try response.get()
    }

    private static func read(_ url: URL) throws -> Data {
        let flags = O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK
        let fd = url.withUnsafeFileSystemRepresentation { $0.map { Darwin.open($0, flags) } ?? -1 }
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size >= 0, info.st_size <= limit else { throw Failure.invalidFile }
        let bytes = try handle.read(upToCount: limit + 1) ?? Data()
        guard bytes.count == info.st_size else { throw Failure.changed }
        return bytes
    }

    func open(_ url: URL) throws -> Document {
        try coordinate(url, writing: false) { file in
            let bytes = try Self.read(file)
            return Document(url: url, bytes: bytes, hash: BackupEngine.sha256Hex(of: bytes))
        }
    }

    private func storage(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".clone") }
    private func metadata(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".json") }

    func entries() throws -> [Entry] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        let urls = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        return try urls.filter { $0.pathExtension == "json" }.map { item in
            let entry = try JSONDecoder().decode(Entry.self, from: Self.read(item))
            guard metadata(entry.id).lastPathComponent == item.lastPathComponent else { throw Failure.invalidSnapshot }
            return entry
        }.sorted { $0.created > $1.created }
    }

    private func snapshot(_ file: URL, original: Document) throws -> Entry {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                               attributes: [.protectionKey: FileProtectionType.complete])
        var volume = statfs()
        let status = root.withUnsafeFileSystemRepresentation { path in
            guard let path else { return Int32(-1) }
            let fd = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { return Int32(-1) }
            defer { _ = Darwin.close(fd) }
            return Darwin.fstatfs(fd, &volume)
        }
        let fs = withUnsafeBytes(of: volume.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        guard status == 0 && fs == "apfs" else { throw Failure.notAPFS }
        let entry = Entry(id: UUID(), created: Date(), name: original.name, hash: original.hash, size: original.bytes.count)
        let destination = storage(entry.id)
        let copied = file.withUnsafeFileSystemRepresentation { source in
            destination.withUnsafeFileSystemRepresentation { target -> Int32 in
                guard let source, let target else { return -1 }
                return clonefile(source, target, UInt32(CLONE_NOFOLLOW))
            }
        }
        guard copied == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        do {
            guard try Self.read(destination) == original.bytes else { throw Failure.changed }
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: destination.path)
            try JSONEncoder().encode(entry).write(to: metadata(entry.id), options: [.atomic, .completeFileProtection])
            return entry
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    func capture(_ document: Document) throws -> Entry {
        try coordinate(document.url, writing: false) { file in
            guard try Self.read(file) == document.bytes else { throw Failure.changed }
            return try self.snapshot(file, original: document)
        }
    }

    func restore(_ entry: Entry, to document: Document) throws -> Entry {
        let bytes = try Self.read(storage(entry.id))
        guard entry.name == document.name, bytes.count == entry.size, BackupEngine.sha256Hex(of: bytes) == entry.hash else {
            throw Failure.invalidSnapshot
        }
        return try replace(document, with: bytes)
    }

    func write(_ document: Document, draft: String) throws -> Entry {
        try replace(document, with: document.encoded(draft))
    }

    func replaceSound(_ document: Document, using source: Document) throws -> Entry {
        let input = source.url.pathExtension.lowercased()
        let target = document.url.pathExtension.lowercased()
        guard AppSoundDirectory.extensions.contains(input),
              AppSoundDirectory.extensions.contains(target) else { throw Failure.unsupportedType }
        let data = try AppSoundCodec.replacement(source.bytes, suffix: input,
            original: document.bytes, targetSuffix: target)
        _ = try AppSoundCodec.inspect(data, extension: target)
        return try replace(document, with: data)
    }

    private func replace(_ document: Document, with data: Data) throws -> Entry {
        guard data != document.bytes else { throw Failure.noChange }
        return try coordinate(document.url, writing: true) { file in
            guard try Self.read(file) == document.bytes else { throw Failure.changed }
            let saved = try self.snapshot(file, original: document)
            guard try Self.read(file) == document.bytes else { throw Failure.changed }
            try data.write(to: file, options: .atomic)
            do {
                guard try Self.read(file) == data else { throw Failure.mismatch }
            } catch {
                let backup = try Self.read(self.storage(saved.id))
                guard backup == document.bytes else { throw Failure.rollbackFailed }
                try backup.write(to: file, options: .atomic)
                guard try Self.read(file) == document.bytes else { throw Failure.rollbackFailed }
                throw Failure.mismatch
            }
            return saved
        }
    }
}

enum MGFileComparison {
    enum Change: String, Sendable { case added, removed, type, value }
    struct Row: Identifiable, Sendable {
        let id: String
        let change: Change
    }

    static func differences(_ from: Data, _ to: Data) throws -> [Row] {
        func values(_ bytes: Data) throws -> [String: Any] {
            guard let root = try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any] else {
                throw SelectedFileVault.Failure.invalidFile
            }
            if let extra = root["CacheExtra"] {
                guard let fields = extra as? [String: Any] else { throw SelectedFileVault.Failure.invalidFile }
                return fields
            }
            return root
        }
        func normalized(_ value: Any) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: [value], format: .xml, options: 0)
        }
        let left = try values(from), right = try values(to)
        return try Set(left.keys).union(right.keys).sorted().compactMap { key in
            guard let lhs = left[key] else { return Row(id: key, change: .added) }
            guard let rhs = right[key] else { return Row(id: key, change: .removed) }
            if PlistValueKind.detect(lhs) != PlistValueKind.detect(rhs) { return Row(id: key, change: .type) }
            return try normalized(lhs) == normalized(rhs) ? nil : Row(id: key, change: .value)
        }
    }
}
