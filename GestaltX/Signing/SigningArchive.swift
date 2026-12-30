// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import os
import SigningEngine
import ZIPFoundation

enum SigningArchive {
    /// Import size budget for one IPA. The package file may reach
    /// 2 GiB, a single entry 2 GiB uncompressed, and the whole
    /// payload 4 GiB: a large legitimate app (a 600 MB game IPA
    /// whose main executable alone passes 512 MiB uncompressed)
    /// imports, while a zip bomb still hits a hard ceiling.
    /// Extraction streams in chunks, so these ceilings bound disk
    /// use, not memory.
    static let maxIPAFileBytes = 2 << 30
    static let maxIPAEntryBytes: UInt64 = 2 << 30
    static let maxIPATotalBytes: UInt64 = 4 << 30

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
              size > 0, size <= maxIPAFileBytes else { throw SigningLocalError.importLimit }
        let archive = try Archive(url: input, accessMode: .read)
        var count = 0, total: UInt64 = 0
        var apps = Set<String>(), seen = Set<String>()
        for item in archive {
            try Task.checkCancellation()
            count += 1
            guard count <= 40_000, item.type != .symlink, item.uncompressedSize <= maxIPAEntryBytes else {
                throw SigningLocalError.importLimit
            }
            total += UInt64(item.uncompressedSize)
            guard total <= maxIPATotalBytes else { throw SigningLocalError.importLimit }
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
                // A failure to write an entry's contents still
                // fails the import, but it now names the entry:
                // unclassified I/O errors are rethrown as a
                // SigningImportStepError for this entry, while
                // the size/validity verdicts (importLimit,
                // invalidArchive) and cancellation keep their
                // original errors and dedicated copy.
                do {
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
                } catch {
                    if error is CancellationError { throw error }
                    if let local = error as? SigningLocalError {
                        switch local {
                        case .importLimit, .invalidArchive: throw error
                        default: break
                        }
                    }
                    throw SigningImportStepError(
                        stepChinese: "解压更新包（条目 \(item.path)）",
                        stepEnglish: "extract package (entry \(item.path))",
                        underlying: error as NSError)
                }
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
            // Restoring the executable bit is best-effort polish
            // on a file this same process just wrote: a refused
            // permission change (e.g. EPERM) must not fail the
            // whole import. Log it and continue; a failure to
            // write a file's contents still throws above.
            do {
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            } catch {
                Logger(subsystem: "com.fafa.lilashift.aurora.signing", category: "archive")
                    .error("setAttributes 0o755 failed for \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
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
