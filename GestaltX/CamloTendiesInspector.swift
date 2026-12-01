// SPDX-License-Identifier: GPL-3.0-only
// `.tendies` X-Ray (LilaShift 5.0.0 Wave 2, W9 Camlo).
//
// Read-only inspection of a `.tendies` / `.zip` wallpaper pack,
// reimplemented from the checks Camlo 1.3.4 (GPL-3.0,
// https://github.com/Kianuni/Camlo) documents for its vault:
// entry list, canvas/manifest facts, layer and texture counts,
// Zip-Slip path defence, and standard-package export. No Camlo
// source file was copied verbatim; the ZIP walk uses the
// ZIPFoundation 0.9.21 already linked by this app, the path
// rule mirrors `IPAAuditScanner`, and the SHA-256 goes through
// `BackupEngine.sha256Hex` (ADR-2-08: the one implementation).
// The package is never extracted to disk and never installed;
// export shares the original file unchanged.
import Foundation
import ZIPFoundation

/// What the X-Ray could read from a package. Counts are raw
/// entry counts, not claims about what PosterBoard would do
/// with the pack; `appearanceAware` is nil when the pack has
/// no readable `Wallpaper.plist`.
struct CamloTendiesReport: Equatable, Sendable {
    let fileName: String
    let fileSize: Int
    let sha256: String
    let entryCount: Int
    let totalUncompressedSize: UInt64
    let caFileCount: Int
    let imageFileCount: Int
    let plistFileCount: Int
    let manifestKeys: [String]
    let appearanceAware: Bool?
    let hasUnsafePaths: Bool
    let unsafePaths: [String]
}

enum CamloTendiesInspector {
    static let sourceByteLimit = 50 * 1_024 * 1_024
    static let maximumEntries = 4_000
    static let maximumManifestBytes = 1 * 1_024 * 1_024

    /// Reads a package without extracting it. The file is
    /// opened through a security-scoped URL when the caller
    /// hands one in from a document picker.
    static func inspect(url: URL) throws -> CamloTendiesReport {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
        guard size >= 0, size <= sourceByteLimit else {
            throw CamloStudioFailure.packageTooLarge
        }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw CamloStudioFailure.invalidPackage
        }
        let archive: Archive
        do {
            archive = try Archive(url: url, accessMode: .read)
        } catch {
            throw CamloStudioFailure.invalidPackage
        }
        var entryCount = 0
        var totalUncompressed: UInt64 = 0
        var caFiles = 0
        var imageFiles = 0
        var plistFiles = 0
        var unsafe: [String] = []
        var manifestEntry: Entry?
        for entry in archive {
            entryCount += 1
            guard entryCount <= maximumEntries else {
                throw CamloStudioFailure.invalidPackage
            }
            let path = entry.path
            if isUnsafePath(path) {
                unsafe.append(path)
            }
            totalUncompressed += entry.uncompressedSize
            let lower = path.lowercased()
            if lower.hasSuffix(".ca") { caFiles += 1 }
            if [".png", ".jpg", ".jpeg", ".webp"].contains(where: { lower.hasSuffix($0) }) {
                imageFiles += 1
            }
            if lower.hasSuffix(".plist") { plistFiles += 1 }
            if manifestEntry == nil,
               URL(fileURLWithPath: path).lastPathComponent.lowercased() == "wallpaper.plist" {
                manifestEntry = entry
            }
        }
        var manifestKeys: [String] = []
        var appearanceAware: Bool?
        if let manifestEntry {
            if let manifestData = readEntry(manifestEntry, from: archive, limit: maximumManifestBytes) {
                let parsed = manifest(from: manifestData)
                manifestKeys = parsed.keys
                appearanceAware = parsed.appearanceAware
            }
        }
        return CamloTendiesReport(
            fileName: url.lastPathComponent,
            fileSize: size,
            sha256: BackupEngine.sha256Hex(of: data),
            entryCount: entryCount,
            totalUncompressedSize: totalUncompressed,
            caFileCount: caFiles,
            imageFileCount: imageFiles,
            plistFileCount: plistFiles,
            manifestKeys: manifestKeys,
            appearanceAware: appearanceAware,
            hasUnsafePaths: !unsafe.isEmpty,
            unsafePaths: unsafe)
    }

    /// The Zip-Slip rule: no absolute paths, no `..` component,
    /// no backslash, no NUL, no empty path. Mirrors the rule in
    /// `IPAAuditScanner` for untrusted archives.
    static func isUnsafePath(_ path: String) -> Bool {
        path.isEmpty
            || path.hasPrefix("/")
            || path.contains("\\")
            || path.contains("\0")
            || path.split(separator: "/").contains("..")
    }

    /// The top-level keys of a `Wallpaper.plist`, and its
    /// `appearanceAware` flag when the key is present and a
    /// boolean. Anything unparsable yields empty keys and a nil
    /// flag instead of an error: the report says what it could
    /// read, and says nothing it could not.
    static func manifest(from data: Data) -> (keys: [String], appearanceAware: Bool?) {
        guard let plist = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil),
              let dict = plist as? [String: Any] else {
            return ([], nil)
        }
        return (dict.keys.sorted(), dict["appearanceAware"] as? Bool)
    }

    private static func readEntry(_ entry: Entry, from archive: Archive, limit: Int) -> Data? {
        guard entry.uncompressedSize <= UInt64(limit) else { return nil }
        var buffer = Data()
        do {
            _ = try archive.extract(entry, bufferSize: 64 * 1024) { chunk in
                buffer.append(chunk)
                guard buffer.count <= limit else {
                    throw CamloStudioFailure.invalidPackage
                }
            }
        } catch {
            return nil
        }
        return buffer
    }

    /// A byte-identical copy under a stable name in the temp
    /// directory, so the share sheet can read the package
    /// without holding the picker's security-scoped grant.
    static func exportCopy(of url: URL) -> URL? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("LilaShift-XRay-" + url.lastPathComponent)
        do {
            if FileManager.default.fileExists(atPath: copy.path) {
                try FileManager.default.removeItem(at: copy)
            }
            try FileManager.default.copyItem(at: url, to: copy)
            return copy
        } catch {
            return nil
        }
    }
}
