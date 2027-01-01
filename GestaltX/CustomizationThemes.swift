// SPDX-License-Identifier: GPL-3.0-only
// Wallpaper descriptor conventions: Gester (MIT, https://github.com/sasobhabha/Gester),
// Erosion (GPL-3.0, https://github.com/jailbreakdotparty/Erosion). No code copied;
// see Licenses/ThirdPartyNotices.txt for sources and complete licenses.
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum WallpaperProvider: String, Codable, Sendable {
    case collections, mercury, video
    var identifiers: [String] {
        switch self {
        case .collections: return ["com.apple.WallpaperKit.CollectionsPoster", "com.apple.Posters.CollectionsPosterApp"]
        case .mercury: return ["com.apple.MercuryPoster"]
        case .video: return ["com.apple.PhotosUIPrivate.PhotosPosterProvider"]
        }
    }
}
struct WallpaperDescriptor: Codable, Sendable {
    var folder: String
    var provider: WallpaperProvider
}
struct WallpaperInstallation: Codable, Sendable {
    var relative: String
    var files: [String: String]
    var committed = false
    /// Descriptor folder (inside the imported pack) this entry was
    /// planned from, so an interrupted apply can resume copying the
    /// entries that never landed. Optional: manifests written before
    /// plan-first apply have no mapping and can only be verified or
    /// undone, never silently completed.
    var descriptorFolder: String? = nil
}

/// Where a pack's installation actually stands. Derived from the
/// persisted plan (entries, committed flags, expected count, phase),
/// never from "installations is non-empty": a pack interrupted
/// mid-copy is partially applied or awaiting recovery, and must not
/// be presented — or treated — as applied.
enum WallpaperApplyState: String, Sendable {
    case notStarted
    case applying
    case partiallyApplied
    case applied
    case needsRecovery
}

struct WallpaperPack: Identifiable, Codable, Sendable {
    var id: UUID
    var name: String
    var descriptors: [WallpaperDescriptor]
    var preview: String?
    var installations: [WallpaperInstallation] = []
    var installedDevice: String?
    /// Persisted apply phase: "applying" from the moment the plan is
    /// saved until the gallery refresh is confirmed, then "applied";
    /// "needsRecovery" when verification or the refresh could not be
    /// confirmed. Optional so older manifests still decode; a legacy
    /// pack with every entry committed and no phase is applied.
    var applyPhase: String? = nil
    /// Entries in the full plan, saved before the first file moves,
    /// so a restart can tell "all landed" from "some never started".
    var expectedInstallations: Int? = nil

    var committedInstallations: Int { installations.filter(\.committed).count }

    var installState: WallpaperApplyState {
        if installations.isEmpty {
            // A saved phase with no entries means an apply was
            // interrupted before its plan landed (or rolled back
            // incompletely): that is recovery, not "not started".
            return applyPhase == nil ? .notStarted : .needsRecovery
        }
        if applyPhase == WallpaperApplyState.needsRecovery.rawValue { return .needsRecovery }
        let committed = committedInstallations
        if committed < installations.count {
            return committed == 0 ? .needsRecovery : .partiallyApplied
        }
        if let expectedInstallations, committed < expectedInstallations {
            return .partiallyApplied
        }
        // Every planned file landed but the finish (gallery refresh)
        // was never confirmed — an interrupted apply, not success.
        if applyPhase == WallpaperApplyState.applying.rawValue { return .needsRecovery }
        return .applied
    }

    var isApplied: Bool { installState == .applied }
}

/// Result of re-verifying recorded installations against the device.
/// Counts are of recorded entries; `changed` entries exist but their
/// tracked files no longer match, `missing` entries are gone.
struct WallpaperVerification: Sendable {
    let pack: WallpaperPack
    let verified: Int
    let missing: Int
    let changed: Int
    var total: Int { pack.installations.count }
}

enum WallpaperPackages {
    private static let containers = Set(["descriptor", "descriptors", "ordered-descriptor", "ordered-descriptors", "video-descriptor", "video-descriptors"])
    static func descriptors(in root: URL) throws -> [(URL, WallpaperProvider)] {
        let fm = FileManager.default
        guard let iterator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        var result: [(URL, WallpaperProvider)] = []
        for case let folder as URL in iterator {
            guard try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { continue }
            if folder.lastPathComponent == "__MACOSX" {
                iterator.skipDescendants()
                continue
            }
            let names = try fm.contentsOfDirectory(atPath: folder.path)
            let identifiesDescriptor = names.contains("com.apple.posterkit.provider.descriptor.identifier")
            let childOfContainer = containers.contains(folder.deletingLastPathComponent().lastPathComponent.lowercased()) &&
                names.contains(where: { name in
                    (try? folder.appendingPathComponent(name).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                })
            guard identifiesDescriptor || childOfContainer else { continue }
            let lower = folder.path.lowercased()
            let provider: WallpaperProvider = lower.contains("mercury") ? .mercury :
                (lower.contains("video-descriptor") || lower.contains("photosposter") || names.contains("VideoCAML")) ? .video : .collections
            result.append((folder, provider)); iterator.skipDescendants()
        }
        guard !result.isEmpty, result.count <= 30 else { throw CustomizationFailure("This pack contains no compatible wallpapers.") }
        return result
    }
    static func randomize(_ folder: URL) throws {
        // Randomize only documented identifiers; CAML and binary resources remain intact.
        let number = Int.random(in: 100_000...Int(Int32.max))
        let marker = folder.appendingPathComponent("com.apple.posterkit.provider.descriptor.identifier")
        if !FileManager.default.fileExists(atPath: marker.path) {
            try Data(String(number).utf8).write(to: marker, options: .atomic)
        }
        guard let iterator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return }
        for case let url as URL in iterator {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            switch url.lastPathComponent {
            case "com.apple.posterkit.provider.descriptor.identifier":
                try Data(String(number).utf8).write(to: url, options: .atomic)
            case "com.apple.posterkit.provider.contents.userInfo", "Wallpaper.plist":
                let data = try CustomizationFiles.read(url)
                guard var plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                    throw CustomizationFailure("This pack contains no compatible wallpapers.")
                }
                plist[url.lastPathComponent == "Wallpaper.plist" ? "identifier" : "wallpaperRepresentingIdentifier"] = number
                try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).write(to: url, options: .atomic)
            default: break
            }
        }
    }
    static func providerPaths(in root: URL, provider: WallpaperProvider) throws -> [String] {
        let base = "Library/Application Support/PRBPosterExtensionDataStore"
        let store = try CustomizationFiles.checked(base, in: root)
        let versions = try FileManager.default.contentsOfDirectory(atPath: store.path).compactMap(Int.init).sorted(by: >)
        for version in versions {
            let paths = provider.identifiers.map { "\(base)/\(version)/Extensions/\($0)/descriptors" }
            let existing = paths.filter { relative in
                guard let url = try? CustomizationFiles.checked(relative, in: root) else { return false }
                return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            }
            if !existing.isEmpty { return existing }
        }
        throw CustomizationFailure("This pack contains no compatible wallpapers.")
    }
}

enum CustomizationImages {
    static func png(_ data: Data, size: Int = 512) throws -> Data {
        guard data.count <= 24 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(32, min(size, 1024))
              ] as CFDictionary) else {
            throw CustomizationFailure("This pack contains no compatible wallpapers.")
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            throw CustomizationFailure("This pack contains no compatible wallpapers.")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CustomizationFailure("This pack contains no compatible wallpapers.") }
        return output as Data
    }
    /// Image kind by magic-byte signature (PNG, JPEG, HEIC/HEIF). Returns the
    /// file extension to use, or nil when the data is not a recognized image.
    static func kind(of data: Data) -> String? {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] as [UInt8]) { return "png" }
        if data.starts(with: [0xFF, 0xD8, 0xFF] as [UInt8]) { return "jpg" }
        guard data.count >= 12, data[4..<8] == Data("ftyp".utf8),
              ["heic", "heix", "hevc", "hevx", "mif1", "msf1"].contains(String(decoding: data[8..<12], as: UTF8.self)) else { return nil }
        return "heic"
    }
    /// True when the file at url starts with a PNG, JPEG or HEIC/HEIF signature.
    /// Only the 12-byte header is read; symlinks are never followed.
    static func isImageFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        do {
            guard let header = try handle.read(upToCount: 12) else { return false }
            return kind(of: header) != nil
        } catch { return false }
    }
    static func thumbnail(in root: URL) throws -> Data? {
        guard let iterator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles]) else { return nil }
        for case let url as URL in iterator {
            guard ["png", "jpg", "jpeg", "heic"].contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true, (values.fileSize ?? Int.max) < 12 * 1024 * 1024 else { continue }
            if let result = try? png(CustomizationFiles.read(url), size: 640) { return result }
        }
        return nil
    }
}
