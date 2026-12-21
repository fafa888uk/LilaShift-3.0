// SPDX-License-Identifier: GPL-3.0-only
// Plugin library store: catalog + payloads under Application
// Support/PluginInjectLibrary. Import validates the payload
// (Mach-O parse, FairPlay check, deb unpack) before anything
// is committed, so a bad file never enters the catalog.
import Foundation
import ZIPFoundation

struct PluginLibraryStore: Sendable {
    let root: URL

    static var shared: PluginLibraryStore {
        PluginLibraryStore(
            root: URL.applicationSupportDirectory
                .appendingPathComponent("PluginInjectLibrary", isDirectory: true))
    }

    private var catalogURL: URL {
        root.appendingPathComponent("catalog.plist")
    }

    static let maxImportBytes: Int64 = 256 << 20

    func load() -> [PluginRecord] {
        guard let data = try? Data(contentsOf: catalogURL),
              let records = try? PropertyListDecoder().decode(
                  [PluginRecord].self, from: data) else {
            return []
        }
        return records.sorted { $0.addedAt < $1.addedAt }
    }

    /// True when a catalog file exists but cannot be decoded:
    /// the empty list must not be presented as "no plugins".
    var catalogUnreadable: Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: catalogURL.path) else { return false }
        guard let data = try? Data(contentsOf: catalogURL) else { return true }
        return (try? PropertyListDecoder().decode(
            [PluginRecord].self, from: data)) == nil
    }

    private func save(_ records: [PluginRecord]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let data = try PropertyListEncoder().encode(records)
        try data.write(to: catalogURL, options: .atomic)
    }

    func payloadURL(for record: PluginRecord) -> URL {
        root.appendingPathComponent(record.storedName)
    }

    /// Imports one user-picked file/directory, or every
    /// top-level plugin inside a picked zip (framework /
    /// bundle / appex payloads often travel zipped because
    /// the document picker treats them as folders).
    @discardableResult
    func importPlugins(from source: URL) throws -> [PluginRecord] {
        guard source.pathExtension.lowercased() == "zip" else {
            return [try importPlugin(from: source)]
        }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let size = try Self.treeSize(of: source)
        guard size > 0, size <= Self.maxImportBytes else {
            throw PluginInjectError.importTooLarge(source.lastPathComponent)
        }
        let staging = fm.temporaryDirectory.appendingPathComponent(
            "PluginZip-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        let archive = try Archive(url: source, accessMode: .read)
        var count = 0
        var total: UInt64 = 0
        for item in archive {
            count += 1
            guard count <= 20_000, item.type != .symlink,
                  item.uncompressedSize <= UInt64(Self.maxImportBytes) else {
                throw PluginInjectError.importTooLarge(source.lastPathComponent)
            }
            total += UInt64(item.uncompressedSize)
            guard total <= UInt64(Self.maxImportBytes) else {
                throw PluginInjectError.importTooLarge(source.lastPathComponent)
            }
            let path = try SigningArchive.validatePath(
                item.path, directory: item.type == .directory)
            // Skip macOS resource-fork noise.
            if path.hasPrefix("__MACOSX/") { continue }
            let destination = staging.appendingPathComponent(path)
            if item.type == .directory {
                try fm.createDirectory(at: destination,
                                       withIntermediateDirectories: true)
            } else {
                try fm.createDirectory(
                    at: destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                guard fm.createFile(atPath: destination.path, contents: nil)
                else { throw PluginInjectError.storage(path) }
                let stream = try FileHandle(forWritingTo: destination)
                defer { try? stream.close() }
                var written: UInt64 = 0
                let crc = try archive.extract(item, bufferSize: 65536) { bytes in
                    written += UInt64(bytes.count)
                    guard written <= item.uncompressedSize else {
                        throw PluginInjectError.importTooLarge(path)
                    }
                    try stream.write(contentsOf: bytes)
                }
                guard crc == item.checksum, written == item.uncompressedSize
                else { throw PluginInjectError.invalidBundle(path) }
            }
        }
        // Top-level plugin items; a single wrapping folder is
        // unwrapped one level.
        func candidates(in directory: URL) -> [URL] {
            let entries = (try? fm.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil)) ?? []
            return entries.filter {
                PluginKind.infer(fileName: $0.lastPathComponent) != nil
            }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        var found = candidates(in: staging)
        if found.isEmpty {
            let entries = (try? fm.contentsOfDirectory(
                at: staging, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            let folders = entries.filter {
                (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?
                    .isDirectory == true
            }
            if folders.count == 1 {
                found = candidates(in: folders[0])
            }
        }
        guard !found.isEmpty else {
            throw PluginInjectError.unsupportedFile(source.lastPathComponent)
        }
        return try found.map { try importPlugin(from: $0) }
    }

    /// Imports one user-picked file/directory. The payload is
    /// copied into the store under a UUID name; a deb is
    /// unpacked once here so signing never re-parses it.
    @discardableResult
    func importPlugin(from source: URL) throws -> PluginRecord {
        let fm = FileManager.default
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let name = source.lastPathComponent
        guard let kind = PluginKind.infer(fileName: name) else {
            throw PluginInjectError.unsupportedFile(name)
        }
        let size = try Self.treeSize(of: source)
        guard size > 0, size <= Self.maxImportBytes else {
            throw PluginInjectError.importTooLarge(name)
        }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let storedName = UUID().uuidString + "-" + name
        let stored = root.appendingPathComponent(storedName)
        do {
            let record = try stage(
                source: source, stored: stored, storedName: storedName,
                name: name, kind: kind, size: size)
            var records = load()
            records.append(record)
            try save(records)
            return record
        } catch {
            try? fm.removeItem(at: stored)
            throw error
        }
    }

    private func stage(source: URL, stored: URL, storedName: String,
                       name: String, kind: PluginKind,
                       size: Int64) throws -> PluginRecord {
        let fm = FileManager.default
        switch kind {
        case .dylib:
            let data = try Data(contentsOf: source, options: .mappedIfSafe)
            let dependencies = try PluginMachO.dependencies(of: data, name: name)
            if try PluginMachO.isEncrypted(data, name: name) {
                throw PluginInjectError.encryptedBinary(name)
            }
            try fm.copyItem(at: source, to: stored)
            return PluginRecord(name: name, kind: kind, storedName: storedName,
                                sizeBytes: size, dependencies: dependencies)
        case .deb:
            let data = try Data(contentsOf: source, options: .mappedIfSafe)
            let groups = try PluginDeb.injectableGroups(of: data, name: name)
            try fm.createDirectory(at: stored, withIntermediateDirectories: false)
            var contained: [String] = []
            var dependencies: [PluginDependency] = []
            var seenDependencies = Set<String>()
            for group in groups {
                contained.append(group.itemName)
                for file in group.files {
                    try PluginDeb.validateRelativePath(file.path)
                    let destination = stored.appendingPathComponent(file.path)
                    try fm.createDirectory(
                        at: destination.deletingLastPathComponent(),
                        withIntermediateDirectories: true)
                    try file.data.write(to: destination, options: .atomic)
                    var frameworkExecutable: String?
                    if let plist = group.files.first(where: {
                        ($0.path as NSString).lastPathComponent == "Info.plist"
                    }), let info = try? PropertyListSerialization
                        .propertyList(from: plist.data, format: nil)
                        as? [String: Any] {
                        frameworkExecutable =
                            info["CFBundleExecutable"] as? String
                    }
                    if file.path.hasSuffix(".dylib")
                        || (group.itemName.hasSuffix(".framework")
                            && (file.path as NSString).lastPathComponent
                                == (frameworkExecutable
                                    ?? (group.itemName as NSString)
                                        .deletingPathExtension)) {
                        let deps = try PluginMachO.dependencies(
                            of: file.data,
                            name: (file.path as NSString).lastPathComponent)
                        if try PluginMachO.isEncrypted(
                            file.data,
                            name: (file.path as NSString).lastPathComponent) {
                            throw PluginInjectError.encryptedBinary(
                                (file.path as NSString).lastPathComponent)
                        }
                        for dependency in deps
                        where seenDependencies.insert(
                            dependency.installName).inserted {
                            dependencies.append(dependency)
                        }
                    }
                }
            }
            return PluginRecord(name: name, kind: kind, storedName: storedName,
                                sizeBytes: size, dependencies: dependencies,
                                containedNames: contained)
        case .framework, .bundle, .appex:
            let info = try PluginInjector.bundleInfo(at: source, name: name)
            let bundleID = info["CFBundleIdentifier"] as? String
            var contained: [String] = []
            var dependencies: [PluginDependency] = []
            if kind != .bundle {
                guard let executable = info["CFBundleExecutable"] as? String,
                      !executable.isEmpty, !executable.contains("/") else {
                    throw PluginInjectError.invalidBundle(name)
                }
                contained = [executable]
                let binaryURL = source.appendingPathComponent(executable)
                let data = try Data(contentsOf: binaryURL,
                                    options: .mappedIfSafe)
                dependencies = try PluginMachO.dependencies(
                    of: data, name: executable)
                if try PluginMachO.isEncrypted(data, name: executable) {
                    throw PluginInjectError.encryptedBinary(executable)
                }
            }
            try Self.rejectSymlinks(in: source, name: name)
            try fm.copyItem(at: source, to: stored)
            return PluginRecord(name: name, kind: kind, storedName: storedName,
                                sizeBytes: size, dependencies: dependencies,
                                containedNames: contained, bundleID: bundleID)
        }
    }

    func setEnabled(_ id: UUID, enabled: Bool) throws {
        var records = load()
        guard let index = records.firstIndex(where: { $0.id == id }) else {
            return
        }
        records[index].enabled = enabled
        try save(records)
    }

    func setWeakLink(_ id: UUID, weakLink: Bool) throws {
        var records = load()
        guard let index = records.firstIndex(where: { $0.id == id }) else {
            return
        }
        records[index].weakLink = weakLink
        try save(records)
    }

    func remove(_ id: UUID) throws {
        var records = load()
        guard let record = records.first(where: { $0.id == id }) else { return }
        records.removeAll { $0.id == id }
        try save(records)
        try? FileManager.default.removeItem(at: payloadURL(for: record))
    }

    /// Records for a persisted selection (renewal). A selected
    /// plugin that has left the library is an explicit error,
    /// never a silent drop.
    func resolve(ids: [String]) throws -> [PluginRecord] {
        let records = load()
        return try ids.map { raw in
            guard let record = records.first(where: {
                $0.id.uuidString == raw
            }) else {
                throw PluginInjectError.missingStoredPlugin(raw)
            }
            guard FileManager.default.fileExists(
                atPath: payloadURL(for: record).path) else {
                throw PluginInjectError.missingStoredPlugin(record.name)
            }
            return record
        }
    }

    private static func treeSize(of url: URL) throws -> Int64 {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw PluginInjectError.storage(url.lastPathComponent)
        }
        if !isDirectory.boolValue {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            return Int64(values.fileSize ?? 0)
        }
        var total: Int64 = 0
        guard let enumerator = fm.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        else { throw PluginInjectError.storage(url.lastPathComponent) }
        for case let file as URL in enumerator {
            let values = try file.resourceValues(
                forKeys: [.fileSizeKey, .isRegularFileKey])
            if values.isRegularFile == true {
                total += Int64(values.fileSize ?? 0)
                if total > maxImportBytes { return total }
            }
        }
        return total
    }

    private static func rejectSymlinks(in url: URL, name: String) throws {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url, includingPropertiesForKeys: [.isSymbolicLinkKey])
        else { throw PluginInjectError.invalidBundle(name) }
        for case let file as URL in enumerator {
            if try file.resourceValues(forKeys: [.isSymbolicLinkKey])
                .isSymbolicLink == true {
                throw PluginInjectError.invalidBundle(name)
            }
        }
    }
}
