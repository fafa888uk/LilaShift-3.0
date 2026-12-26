// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigningEngine
import ZIPFoundation

enum SigningArchive {
    static func read(_ input: URL, limit: Int = 4 << 20) throws -> Data {
        let scoped = input.startAccessingSecurityScopedResource()
        defer { if scoped { input.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: input)
        defer { try? file.close() }
        guard let bytes = try file.read(upToCount: limit + 1), !bytes.isEmpty, bytes.count <= limit else {
            throw SigningLocalError.importLimit
        }
        return bytes
    }

    /// One PKCS#12 plus its profiles. Never extract signing material to disk.
    static func identityBatch(_ urls: [URL]) throws -> (Data, [Data]) {
        guard (1...25).contains(urls.count) else { throw SigningLocalError.importLimit }
        var identity: Data?
        var profiles: [Data] = []
        var total = 0
        func append(_ data: Data, ext: String) throws {
            total += data.count
            guard total <= 24 << 20, !data.isEmpty else { throw SigningLocalError.importLimit }
            switch ext {
            case "p12", "pfx":
                guard identity == nil else { throw SigningLocalError.invalidArchive }
                identity = data
            case "mobileprovision", "provisionprofile":
                guard profiles.count < 24 else { throw SigningLocalError.importLimit }
                profiles.append(data)
            default: throw SigningLocalError.invalidArchive
            }
        }
        for url in urls {
            try Task.checkCancellation()
            let ext = url.pathExtension.lowercased()
            if ext != "zip" {
                try append(read(url), ext: ext)
                continue
            }
            guard urls.count == 1 else { throw SigningLocalError.invalidArchive }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size > 0, size <= 24 << 20 else { throw SigningLocalError.importLimit }
            let zip = try Archive(url: url, accessMode: .read)
            var seen = Set<String>()
            for entry in zip {
                let name = try validatePath(entry.path, directory: entry.type == .directory)
                guard seen.count < 64, seen.insert(name.lowercased()).inserted,
                      entry.type != .symlink, entry.uncompressedSize <= 4 << 20 else {
                    throw SigningLocalError.invalidArchive
                }
                if entry.type == .directory || name.hasPrefix("__MACOSX/") { continue }
                var data = Data()
                let crc = try zip.extract(entry, bufferSize: 65536) { chunk in
                    try Task.checkCancellation()
                    guard data.count + chunk.count <= entry.uncompressedSize else {
                        throw SigningLocalError.importLimit
                    }
                    data.append(chunk)
                }
                guard crc == entry.checksum, data.count == entry.uncompressedSize else {
                    throw SigningLocalError.invalidArchive
                }
                try append(data, ext: (name as NSString).pathExtension.lowercased())
            }
        }
        guard let identity else { throw SigningFailure.invalidIdentity }
        return (identity, profiles)
    }

    static func validatePath(_ name: String, directory: Bool) throws -> String {
        let path = directory && name.hasSuffix("/") ? String(name.dropLast()) : name
        let pieces = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.utf8.contains(0), !path.contains("\\"), path.utf8.count <= 900, pieces.count <= 48,
              pieces.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw SigningLocalError.invalidArchive
        }
        return path
    }

    /// Validate before opening any executable. Extract a single Payload/*.app
    /// in a fresh directory. ZIP entries never choose the destination root.
    static func extract(_ input: URL, in staging: URL) throws -> URL {
        let scoped = input.startAccessingSecurityScopedResource()
        defer { if scoped { input.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        guard let size = try input.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0, size <= 1 << 30 else { throw SigningLocalError.importLimit }
        let archive = try Archive(url: input, accessMode: .read)
        var count = 0, total: UInt64 = 0
        var apps = Set<String>(), seen = Set<String>()
        for item in archive {
            try Task.checkCancellation()
            count += 1
            guard count <= 40_000, item.type != .symlink, item.uncompressedSize <= 512 << 20 else {
                throw SigningLocalError.importLimit
            }
            total += UInt64(item.uncompressedSize)
            guard total <= 2 << 30 else { throw SigningLocalError.importLimit }
            let name = try validatePath(item.path, directory: item.type == .directory)
            guard seen.insert(name.precomposedStringWithCanonicalMapping.lowercased()).inserted else {
                throw SigningLocalError.invalidArchive
            }
            let parts = name.split(separator: "/")
            if parts.first != "Payload" { continue }
            if parts.count == 1 && item.type == .directory { continue }
            guard parts.count >= 2, parts[1].hasSuffix(".app") else { throw SigningLocalError.invalidArchive }
            apps.insert(String(parts[1]))
            if parts.last == "Info.plist" && item.uncompressedSize > 2 << 20 { throw SigningLocalError.importLimit }
        }
        guard apps.count == 1, let name = apps.first else { throw SigningLocalError.invalidArchive }
        let payload = staging.appendingPathComponent("Payload", isDirectory: true)
        try fm.createDirectory(at: payload, withIntermediateDirectories: false)
        for item in archive where item.path.hasPrefix("Payload/") && item.path != "Payload/" {
            try Task.checkCancellation()
            let destination = staging.appendingPathComponent(item.path)
            if item.type == .directory {
                try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            } else {
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard fm.createFile(atPath: destination.path, contents: nil) else { throw SigningLocalError.storage }
                let stream = try FileHandle(forWritingTo: destination)
                defer { try? stream.close() }
                var size: UInt64 = 0
                let crc = try archive.extract(item, bufferSize: 65536) { bytes in
                    try Task.checkCancellation()
                    size += UInt64(bytes.count)
                    guard size <= item.uncompressedSize else { throw SigningLocalError.importLimit }
                    try stream.write(contentsOf: bytes)
                }
                guard crc == item.checksum, size == item.uncompressedSize else { throw SigningLocalError.invalidArchive }
            }
        }
        let app = payload.appendingPathComponent(name, isDirectory: true)
        try verifyExecutables(in: app)
        return app
    }

    static func verifyExecutables(in app: URL) throws {
        let fm = FileManager.default
        guard let files = fm.enumerator(at: app, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
            throw SigningLocalError.invalidArchive
        }
        var executables: [URL] = []
        for case let item as URL in files {
            let properties = try item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard properties.isSymbolicLink != true else { throw SigningLocalError.invalidArchive }
            if item.lastPathComponent == "Info.plist", ["app", "appex", "framework"].contains(item.deletingLastPathComponent().pathExtension) {
                let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: item), format: nil)
                guard let dict = info as? [String: Any], let name = dict["CFBundleExecutable"] as? String,
                      !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.utf8.contains(0),
                      name != ".", name != ".." else { throw SigningLocalError.invalidArchive }
                executables.append(item.deletingLastPathComponent().appendingPathComponent(name))
            } else if item.pathExtension == "dylib" { executables.append(item) }
        }
        guard !executables.isEmpty else { throw SigningLocalError.invalidArchive }
        for url in executables {
            try Task.checkCancellation()
            let reports = try IPAAuditMachOParser.parse(Data(contentsOf: url, options: .mappedIfSafe))
            guard !reports.isEmpty, !reports.contains(where: { $0.isFairPlayEncrypted }) else {
                throw SigningLocalError.invalidArchive
            }
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
    }

    /// Main bundle Info.plist of an IPA, for the sign-time
    /// enhancement preview and editor. Reads only the one
    /// entry (Payload/<App>.app/Info.plist); the full
    /// extract-and-verify path still runs at import and
    /// signing, so a malformed package fails there by name.
    static func readInfoPlist(fromIPA input: URL) throws -> [String: Any] {
        let scoped = input.startAccessingSecurityScopedResource()
        defer { if scoped { input.stopAccessingSecurityScopedResource() } }
        let archive = try Archive(url: input, accessMode: .read)
        for item in archive where item.type == .file {
            let parts = item.path.split(separator: "/")
            guard parts.count == 3, parts[0] == "Payload",
                  parts[1].hasSuffix(".app"), parts[2] == "Info.plist"
            else { continue }
            guard item.uncompressedSize <= 2 << 20 else {
                throw SigningLocalError.importLimit
            }
            var data = Data()
            _ = try archive.extract(item, bufferSize: 65536) { chunk in
                data.append(chunk)
                guard data.count <= 2 << 20 else {
                    throw SigningLocalError.importLimit
                }
            }
            guard let info = try PropertyListSerialization.propertyList(
                from: data, format: nil) as? [String: Any]
            else { throw SigningLocalError.invalidArchive }
            return info
        }
        throw SigningLocalError.invalidArchive
    }

    static func package(_ app: URL, at output: URL, receipt: SignedReceipt, bundleID: String) throws {
        try FileManager.default.zipItem(at: app.deletingLastPathComponent(), to: output,
                                        shouldKeepParent: true, compressionMethod: .deflate)
        let check = try DVTIPAPackageInspector.inspect(output)
        guard !check.isFairPlayEncrypted, check.version == receipt.version, check.build == receipt.build,
              check.bundleID == bundleID else { throw SigningLocalError.invalidArchive }
    }
}
