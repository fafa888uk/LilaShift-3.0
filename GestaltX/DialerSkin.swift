// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Darwin
import ImageIO
import UIKit
import ZIPFoundation

/// Dialer (Phone app) keypad skin (A18).
///
/// Mechanism follows Erosion-CN's `KeypadManager`/`KeypadView`
/// (Kianuni, GPL-3.0), reimplemented for LilaShift's staging
/// mechanism: the Phone app's dialer buttons live as PNGs in its
/// container at `Library/Caches/TelephonyUI-10`, named
/// `<regCode>-<key>-<appearance>.png` (e.g. `other-1---mask.png`).
/// Custom images are written there; the phone shows them after the
/// appearance is toggled or the device restarts. This is NOT a
/// system-wide dialer theme — iOS has no public API for that — it
/// replaces the cached button artwork the Phone app itself reads.
///
/// Safety differences from the source, on purpose:
/// * Erosion-CN keeps originals only in memory and its reset just
///   DELETES the custom files. LilaShift instead backs every
///   overwritten file up beside itself as `name.bak` through
///   `ContainerOriginals` (the launch-image mechanism), so reset
///   restores the exact original bytes and a reinstall does not
///   orphan them. Files that were originally absent are deleted
///   on restore, not written back as empty files.
/// * Writes are atomic (temp file + `renameat`, the launch-image
///   pattern), verified by readback, and rolled back on partial
///   failure; theme ZIPs are rejected when any entry escapes the
///   extraction directory.
/// * Empty or invalid PNG data is never written.
enum DialerSkin {
    /// The Phone app's container bundle ID.
    static let mobilePhoneBundleID = "com.apple.mobilephone"
    /// The keypad artwork directory inside the Phone container.
    static let telephonyUIDirectory = "Library/Caches/TelephonyUI-10"
    /// Maximum keypad image size (keypad PNGs are small).
    static let maximumFile = 5 * 1024 * 1024

    enum KeypadID: String, CaseIterable {
        case one, two, three, four, five, six, seven, eight, nine, star, zero, pound

        var keyFragment: String {
            switch self {
            case .one: return "-1-"
            case .two: return "-2-A B C"
            case .three: return "-3-D E F"
            case .four: return "-4-G H I"
            case .five: return "-5-J K L"
            case .six: return "-6-M N O"
            case .seven: return "-7-P Q R S"
            case .eight: return "-8-T U V"
            case .nine: return "-9-W X Y Z"
            case .star: return "-*-"
            case .zero: return "-0-+"
            case .pound: return "-#-"
            }
        }

        /// The key number as it appears in a keypad filename
        /// (the second `-`-separated component).
        var keyNumber: String {
            switch self {
            case .one: return "1"
            case .two: return "2"
            case .three: return "3"
            case .four: return "4"
            case .five: return "5"
            case .six: return "6"
            case .seven: return "7"
            case .eight: return "8"
            case .nine: return "9"
            case .star: return "*"
            case .zero: return "0"
            case .pound: return "#"
            }
        }

        /// The six artwork files for this key, for a region-code
        /// prefix (light mask, dark white, highlight variants, bold
        /// variants). The prefix is detected from the existing files
        /// on the device (see `regCode`).
        static let appearances = ["--mask.png", "--white.png", "-hi-mask.png",
                                  "-hi-white.png", "--white-bold.png", "--mask-bold.png"]

        func fileNames(withPrefix prefix: String) -> [String] {
            Self.appearances.map { prefix + keyFragment + $0 }
        }

        /// The file the Phone app reads for this key in the given
        /// appearance: light → mask, dark → white.
        func accentedFileName(withPrefix prefix: String, dark: Bool) -> String {
            fileNames(withPrefix: prefix)[dark ? 1 : 0]
        }
    }

    /// Detects the language/region prefix from existing TelephonyUI
    /// PNG filenames by stripping a known key fragment and
    /// appearance suffix. Taking the first `-` component truncated
    /// `zh-Hans-2-A B C--mask.png` to `zh`, so themed files were
    /// written under a prefix the Phone app never reads. A
    /// non-`other` prefix wins over `other`; returns `"other"` when
    /// nothing usable is found. Pure, so it is unit-testable.
    static func regCode(from fileNames: [String]) -> String {
        var fallback: String?
        for name in fileNames {
            for key in KeypadID.allCases {
                for appearance in KeypadID.appearances {
                    let suffix = key.keyFragment + appearance
                    guard name.hasSuffix(suffix) else { continue }
                    let prefix = String(name.dropLast(suffix.count))
                    guard !prefix.isEmpty, !prefix.contains("/"),
                          !prefix.contains("\\") else { continue }
                    if prefix != "other" { return prefix }
                    fallback = prefix
                }
            }
        }
        return fallback ?? "other"
    }

    /// A PNG is valid when it is longer than 64 bytes, starts with
    /// the PNG signature, and decodes as an image.
    static func isValidPNGData(_ data: Data) -> Bool {
        let pngSig: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard data.count > 64 else { return false }
        return Array(data.prefix(8)) == pngSig && UIImage(data: data) != nil
    }

    /// Pixel size of a PNG from its header, without a full decode.
    static func pngPixelSize(_ data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    /// Resizes image data to `size` (clamped to 50–2500 px), optionally
    /// masking it into a circle. Returns the input unchanged when it
    /// is not a decodable image.
    static func resize(_ data: Data, to size: CGSize, circle: Bool = false) -> Data {
        guard let image = UIImage(data: data) else { return data }
        let width = min(max(size.width, 50), 2500)
        let height = min(max(size.height, 50), 2500)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
            .image { context in
                if circle {
                    context.cgContext.addEllipse(in: CGRect(origin: .zero, size: CGSize(width: width, height: height)))
                    context.cgContext.clip()
                }
                let fill = max(width / image.size.width, height / image.size.height)
                let drawSize = CGSize(width: image.size.width * fill, height: image.size.height * fill)
                let origin = CGPoint(x: (width - drawSize.width) / 2, y: (height - drawSize.height) / 2)
                image.draw(in: CGRect(origin: origin, size: drawSize))
            }
        return rendered.pngData() ?? data
    }

    /// The Phone container's TelephonyUI-10 directory, pinned with
    /// file descriptors like `LaunchArtworkDirectory`: a target app
    /// changing a symlink cannot redirect a write elsewhere.
    /// Backups use kind `"dialer"` so they never collide with the
    /// launch-image backups.
    final class Directory {
        struct File {
            let data: Data
            let device: UInt64
            let inode: UInt64
            let mode: mode_t
            let protection: Int32?
        }
        private let components = ["Library", "Caches", "TelephonyUI-10"]
        private let descriptors: [Int32]
        private var directory: Int32 { descriptors.last! }

        init(container: URL) throws {
            var handles: [Int32] = []
            do {
                let root = open(container.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard root >= 0 else { throw DialerSkinError.openFailed }
                handles.append(root)
                for part in components {
                    let child = openat(handles.last!, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                    guard child >= 0 else { throw DialerSkinError.openFailed }
                    handles.append(child)
                }
            } catch {
                handles.forEach { close($0) }
                throw error
            }
            descriptors = handles
        }
        deinit { descriptors.forEach { close($0) } }

        func names() throws -> [String] {
            var entries: [String] = []
            let fd = dup(directory)
            guard fd >= 0 else { throw DialerSkinError.openFailed }
            guard let dir = fdopendir(fd) else { close(fd); throw DialerSkinError.openFailed }
            defer { closedir(dir) }
            rewinddir(dir)
            while let entry = readdir(dir) {
                let name = withUnsafePointer(to: &entry.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) }
                }
                if name != "." && name != ".." { entries.append(name) }
            }
            return entries.sorted()
        }

        func read(_ name: String) throws -> File? {
            guard validName(name) else { throw DialerSkinError.invalidName }
            let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else {
                if errno == ENOENT { return nil }
                throw DialerSkinError.openFailed
            }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
                  info.st_size >= 0, info.st_size <= maximumFile else { throw DialerSkinError.openFailed }
            let data = try FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: maximumFile + 1) ?? Data()
            var after = stat()
            guard data.count == info.st_size, fstat(fd, &after) == 0, after.st_size == info.st_size,
                  after.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
                  after.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec else { throw DialerSkinError.changed }
            var protection: Int32?
            #if os(iOS)
            let value = fcntl(fd, F_GETPROTECTIONCLASS)
            if value >= 0 { protection = value }
            #endif
            return File(data: data, device: UInt64(info.st_dev), inode: UInt64(info.st_ino),
                        mode: info.st_mode & 0o777, protection: protection)
        }

        func backup(_ name: String, file: File?, replacement: Data) throws {
            guard validName(name) else { throw DialerSkinError.invalidName }
            if let file {
                _ = try ContainerOriginals.prepare(in: directory, name: name, app: mobilePhoneBundleID,
                                                   kind: "dialer", path: name, original: file.data,
                                                   mode: file.mode, protection: file.protection,
                                                   current: file.data, replacement: replacement,
                                                   limit: maximumFile)
            } else {
                _ = try ContainerOriginals.prepare(in: directory, name: name, app: mobilePhoneBundleID,
                                                   kind: "dialer", path: name, original: Data(),
                                                   mode: 0o644, protection: nil, current: Data(),
                                                   replacement: replacement, limit: maximumFile,
                                                   originallyAbsent: true)
            }
        }

        func original(_ name: String) throws -> ContainerOriginals.Backup? {
            guard validName(name) else { throw DialerSkinError.invalidName }
            return try ContainerOriginals.read(in: directory, name: name, app: mobilePhoneBundleID,
                                               kind: "dialer", path: name, limit: maximumFile)
        }

        /// Atomically replaces a file through a temp file +
        /// `renameat`, mirroring `LaunchArtworkDirectory.replace`:
        /// the expected current file must still match (device,
        /// inode and bytes), the hierarchy is re-validated before
        /// and after the write, and the result is read back.
        /// `expected == nil` replaces unconditionally (a new file).
        func replace(_ name: String, expected: File?, data: Data, protection: Int32? = nil, mode: mode_t? = nil) throws {
            guard validName(name) else { throw DialerSkinError.invalidName }
            guard data.count <= maximumFile else { throw DialerSkinError.tooLarge }
            if let expected {
                guard let current = try read(name), current.data == expected.data,
                      current.device == expected.device, current.inode == expected.inode else {
                    throw DialerSkinError.changed
                }
            }
            try validateHierarchy()
            let temporary = ".GestaltX-\(UUID().uuidString)"
            let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw DialerSkinError.openFailed }
            defer { close(fd); unlinkat(directory, temporary, 0) }
            try data.withUnsafeBytes { bytes in
                var offset = 0
                while offset < bytes.count {
                    let count = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                    if count < 0, errno == EINTR { continue }
                    guard count > 0 else { throw DialerSkinError.openFailed }
                    offset += count
                }
            }
            let currentMode = (try? read(name))?.mode ?? 0o644
            guard fchmod(fd, mode ?? currentMode) == 0 else { throw DialerSkinError.openFailed }
            #if os(iOS)
            if let value = protection ?? (try? read(name))?.protection {
                guard fcntl(fd, F_SETPROTECTIONCLASS, value) == 0 else { throw DialerSkinError.openFailed }
            }
            #endif
            guard fsync(fd) == 0 else { throw DialerSkinError.openFailed }
            try validateHierarchy()
            if let expected {
                guard let latest = try read(name), latest.inode == expected.inode, latest.device == expected.device,
                      latest.data == expected.data else { throw DialerSkinError.changed }
            }
            guard renameat(directory, temporary, directory, name) == 0 else { throw DialerSkinError.openFailed }
            guard let written = try read(name), written.data == data else { throw DialerSkinError.changed }
        }

        /// Removes a file after verifying it still matches
        /// `expected` (device, inode and bytes).
        func remove(_ name: String, expected: File) throws {
            guard validName(name) else { throw DialerSkinError.invalidName }
            guard let current = try read(name), current.data == expected.data,
                  current.device == expected.device, current.inode == expected.inode else {
                throw DialerSkinError.changed
            }
            guard unlinkat(directory, name, 0) == 0 else { throw DialerSkinError.openFailed }
            guard (try? read(name)) == nil else { throw DialerSkinError.changed }
        }

        private func validateHierarchy() throws {
            for (index, component) in components.enumerated() {
                var path = stat(), pinned = stat()
                guard fstatat(descriptors[index], component, &path, AT_SYMLINK_NOFOLLOW) == 0,
                      fstat(descriptors[index + 1], &pinned) == 0,
                      (path.st_mode & S_IFMT) == S_IFDIR, path.st_dev == pinned.st_dev,
                      path.st_ino == pinned.st_ino else { throw DialerSkinError.changed }
            }
        }

        private func validName(_ name: String) -> Bool {
            !name.isEmpty && !name.contains("/") && !name.contains("\\0") && name.utf8.count + 4 <= 255
        }
    }

    enum DialerSkinError: LocalizedError, Equatable {
        case openFailed
        case invalidName
        case tooLarge
        case changed
        case containerNotFound
        case invalidTheme(String)

        var errorDescription: String? {
            switch self {
            case .openFailed: return LilaCopy.localized("打不开电话拨号盘目录。", "Could not open the Phone keypad directory.")
            case .invalidName: return LilaCopy.localized("拨号盘文件名不合法。", "Invalid keypad file name.")
            case .tooLarge: return LilaCopy.localized("拨号盘图片太大。", "Keypad image is too large.")
            case .changed: return LilaCopy.localized("拨号盘文件已变化，请重新读取后再应用。", "The keypad files changed. Read again before applying.")
            case .containerNotFound: return LilaCopy.localized("找不到电话应用的容器。", "The Phone app container could not be found.")
            case .invalidTheme(let reason):
                return LilaCopy.localized("主题包不合法：", "Invalid theme package: ") + reason
            }
        }
    }

    /// Runs `body` against the resolved Phone container while
    /// holding the device-access lease for it. The container was
    /// proven by a lease and an identity check inside
    /// `GXCustomizationAccess` when it was resolved; it is another
    /// app's data container, so it can never sit under this app's
    /// home or group containers — the old lexical path gate
    /// (`ContainerAccess.grantAccess`) rejected it deterministically,
    /// and the file work itself must equally run under a lease, not
    /// on the bare path after the resolution lease was released.
    /// Off-device (simulator, tests) there is no lease mechanism and
    /// the injected container is a plain directory, so the body runs
    /// directly.
    private static func leased<T>(_ container: URL, _ body: () throws -> T) throws -> T {
        #if os(iOS) && !targetEnvironment(simulator)
        var outcome: Result<T, Error>!
        guard GXCustomizationAccess.withLease(for: container.path, { outcome = Result { try body() } }) else {
            throw DialerSkinError.containerNotFound
        }
        return try outcome.get()
        #else
        return try body()
        #endif
    }

    /// Applies custom images for the given keys into the Phone
    /// container. Keys with empty or invalid data are skipped and
    /// counted as failures. Every overwritten file is backed up
    /// first; a failure mid-apply restores what was already written.
    /// Returns `(applied, failed)`. `container` is injectable for
    /// tests (a temp directory standing in for the Phone container).
    @discardableResult
    static func apply(images: [KeypadID: Data], container: URL) throws -> (applied: Int, failed: Int) {
        try leased(container) { try applyInContainer(images: images, container: container) }
    }

    @discardableResult
    private static func applyInContainer(images: [KeypadID: Data], container: URL) throws -> (applied: Int, failed: Int) {
        let directory = try Directory(container: container)
        let prefix = regCode(from: (try? directory.names()) ?? [])
        var applied = 0
        var failed = 0
        var written: [(name: String, before: Directory.File?)] = []
        do {
            for (key, data) in images {
                guard !data.isEmpty else { continue }
                guard isValidPNGData(data) else { failed += 1; continue }
                for name in key.fileNames(withPrefix: prefix) {
                    let before = try directory.read(name)
                    // Render at the variant file's own pixel size
                    // (reconciliation item 173): the six appearance
                    // variants of one key are not all the same size
                    // (hi / bold variants differ), and writing one
                    // fixed-size image into every variant made the
                    // Phone app scale some keys blurry. Files that
                    // do not exist yet keep the source image as-is.
                    var payload = data
                    if let before, let native = pngPixelSize(before.data) {
                        let rendered = resize(data, to: native)
                        if isValidPNGData(rendered) { payload = rendered }
                    }
                    try directory.backup(name, file: before, replacement: payload)
                    try directory.replace(name, expected: before, data: payload,
                                          protection: before?.protection, mode: before?.mode)
                    written.append((name: name, before: before))
                    applied += 1
                }
            }
        } catch {
            for (name, before) in written.reversed() {
                if let before {
                    try? directory.replace(name, expected: (try? directory.read(name)) ?? before,
                                           data: before.data, protection: before.protection, mode: before.mode)
                } else if let current = try? directory.read(name) {
                    // The file did not exist before the apply; remove
                    // the file that was just created.
                    try? directory.remove(name, expected: current)
                }
            }
            throw error
        }
        return (applied, failed)
    }

    /// Restores every keypad file that has a matching `.bak`
    /// original and currently differs from it. Files that were
    /// originally absent are deleted instead of written back.
    /// Returns the number of files restored. Backups are retained,
    /// as with launch images, so a restore can be re-applied.
    @discardableResult
    static func restore(container: URL) throws -> Int {
        try leased(container) { try restoreInContainer(container: container) }
    }

    @discardableResult
    private static func restoreInContainer(container: URL) throws -> Int {
        let directory = try Directory(container: container)
        var restored = 0
        for name in try directory.names() where name.hasSuffix(".png") {
            guard let file = try directory.read(name),
                  let saved = try directory.original(name),
                  saved.matches(file.data), saved.data != file.data else { continue }
            if saved.originallyAbsent {
                try directory.remove(name, expected: file)
            } else {
                try directory.replace(name, expected: file, data: saved.data,
                                      protection: saved.protection, mode: saved.mode)
            }
            restored += 1
        }
        return restored
    }

    /// Reads the current keypad artwork for every key (light/dark
    /// file per the given appearance). Missing files read as `nil`.
    static func currentKeypads(container: URL, dark: Bool) throws -> [KeypadID: Data] {
        try leased(container) { try currentKeypadsInContainer(container: container, dark: dark) }
    }

    private static func currentKeypadsInContainer(container: URL, dark: Bool) throws -> [KeypadID: Data] {
        let directory = try Directory(container: container)
        let prefix = regCode(from: (try? directory.names()) ?? [])
        var out: [KeypadID: Data] = [:]
        for key in KeypadID.allCases {
            let name = key.accentedFileName(withPrefix: prefix, dark: dark)
            if let file = try directory.read(name) {
                out[key] = file.data
            }
        }
        return out
    }

    /// Locates the Phone app container (device-only; `nil` on the
    /// simulator). Resolution goes through the three-level
    /// discovery (`resolveDataContainer`: verified cache, launch
    /// inventory, fsgetpath scan) — the same route the glass
    /// features use. The cache-only lookup this replaced could
    /// only succeed after some other feature had already
    /// resolved and cached the Phone container, so on a fresh
    /// install the dialer page always reported the container
    /// unreachable. Resolution inside `GXCustomizationAccess`
    /// already proves the path with a lease and an xattr
    /// identity check, so no further path-shape check applies
    /// here.
    static func phoneContainer() -> URL? {
        phoneContainerDiagnostic().container
    }

    /// The container plus the last step conclusion the access
    /// layer logged while resolving it (nil when it succeeded
    /// or logged nothing). The dialer page shows that one line
    /// under its failure note, so a failed lookup says where it
    /// stopped — the same evidence style the access probe uses.
    /// `GXAccessLog` broadcasts every step on the
    /// `GestaltX.worse_query.log` notification, synchronously on
    /// the calling thread, so a scoped observer around the
    /// lookup captures exactly this attempt's steps.
    static func phoneContainerDiagnostic() -> (container: URL?, lastStep: String?) {
        #if os(iOS) && !targetEnvironment(simulator)
        final class StepBox: @unchecked Sendable {
            private let lock = NSLock()
            private(set) var last: String?
            func record(_ line: String) {
                lock.lock()
                last = line
                lock.unlock()
            }
        }
        let box = StepBox()
        let token = NotificationCenter.default.addObserver(
            forName: Notification.Name("GestaltX.worse_query.log"), object: nil, queue: nil
        ) { note in
            guard let message = note.userInfo?["message"] as? String,
                  message.hasPrefix("resolveDataContainer[") else { return }
            box.record(message)
        }
        defer { NotificationCenter.default.removeObserver(token) }
        guard let path = GXCustomizationAccess.resolveDataContainer(for: mobilePhoneBundleID),
              !path.isEmpty else { return (nil, box.last) }
        return (URL(fileURLWithPath: path, isDirectory: true), box.last)
        #else
        return (nil, nil)
        #endif
    }

    /// Imports a dialer theme `.zip`: validates every entry stays
    /// inside the extraction directory (path-traversal guard),
    /// finds the `TelephonyUI-8/9/10` folder (or loose PNGs),
    /// and matches files to keys by key number + appearance
    /// (`mask` for light, `white` for dark). Returns key → PNG data.
    /// Throws `DialerSkinError.invalidTheme` on any problem.
    static func importTheme(from zipURL: URL, dark: Bool) throws -> [KeypadID: Data] {
        let (tempURL, filesURL) = try extractedThemeFiles(from: zipURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }
        return try matchKeypads(in: filesURL, dark: dark)
    }

    /// Extracts a theme zip (traversal-guarded) and locates the
    /// folder holding the keypad PNGs. The caller owns the temp
    /// root and must delete it.
    private static func extractedThemeFiles(from zipURL: URL) throws -> (temp: URL, files: URL) {
        let fm = FileManager.default
        let tempURL = fm.temporaryDirectory.appendingPathComponent("ImportedKeypad_\(UUID().uuidString)", isDirectory: true)
        guard let archive = try? Archive(url: zipURL, accessMode: .read) else {
            throw DialerSkinError.invalidTheme("Could not read the dialer theme archive.")
        }
        let destPrefix = tempURL.standardizedFileURL.path.hasSuffix("/")
            ? tempURL.standardizedFileURL.path : tempURL.standardizedFileURL.path + "/"
        for entry in archive {
            let entryPath = entry.path
            // Explicitly refuse symlink entries instead of relying
            // on the archive library's uncontained-symlink check —
            // the same rule CustomizationArchive applies (R2-05).
            if entry.type == .symlink {
                throw DialerSkinError.invalidTheme("Theme archive contains a symbolic link entry (\(entryPath)); import refused.")
            }
            if entryPath.hasPrefix("/") || entryPath.split(separator: "/").contains("..")
                || entryPath.split(separator: "\\").contains("..") {
                throw DialerSkinError.invalidTheme("Theme archive contains an illegal path entry (\(entryPath)); import refused.")
            }
            let resolved = tempURL.standardizedFileURL.appendingPathComponent(entryPath).standardizedFileURL.path
            if resolved != tempURL.standardizedFileURL.path && !resolved.hasPrefix(destPrefix) {
                throw DialerSkinError.invalidTheme("Theme archive entry escapes the extraction directory (\(entryPath)); import refused.")
            }
        }
        try fm.createDirectory(at: tempURL, withIntermediateDirectories: true)
        try fm.unzipItem(at: zipURL, to: tempURL)
        var filesURL = tempURL
        let dirURLs = try fm.contentsOfDirectory(at: tempURL, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .filter { $0.lastPathComponent != "__MACOSX" }
        if dirURLs.count == 1 {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: dirURLs[0].path, isDirectory: &isDir), isDir.boolValue {
                filesURL = dirURLs[0]
            }
        } else if let index = dirURLs.firstIndex(where: {
            ["TelephonyUI-8", "TelephonyUI-9", "TelephonyUI-10"].contains($0.lastPathComponent)
        }) {
            filesURL = dirURLs[index]
        } else if !dirURLs.contains(where: { $0.pathExtension.lowercased() == "png" }) {
            throw DialerSkinError.invalidTheme("No TelephonyUI folder or PNG files found in the theme archive.")
        }
        return (tempURL, filesURL)
    }

    /// Matches the keypad PNGs inside an already-located theme
    /// folder to keys for one appearance (`mask` = light,
    /// `white` = dark), falling back to either appearance when
    /// the preferred one is absent.
    private static func matchKeypads(in filesURL: URL, dark: Bool) throws -> [KeypadID: Data] {
        let fm = FileManager.default
        let fileURLs = try fm.contentsOfDirectory(at: filesURL, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .filter { !$0.lastPathComponent.contains("-hi-") }
        let preferredAppearance = dark ? "white" : "mask"
        func matchFiles(acceptedAppearances: Set<String>) throws -> [KeypadID: Data] {
            var out: [KeypadID: Data] = [:]
            for itemURL in fileURLs {
                let split = itemURL.lastPathComponent.split(separator: "-").map(String.init)
                let appearance: String = {
                    if split.indices.contains(3) {
                        let part = String(split[3].split(separator: ".")[0])
                        if acceptedAppearances.contains(part) { return split[3] }
                    }
                    if split.indices.contains(2) {
                        let part = String(split[2].split(separator: ".")[0])
                        if acceptedAppearances.contains(part) { return split[2] }
                    }
                    return ""
                }()
                guard !appearance.isEmpty, split.indices.contains(1) else { continue }
                let keyNum = split[1]
                if let id = KeypadID.allCases.first(where: { $0.keyNumber == keyNum }), out[id] == nil {
                    let data = try Data(contentsOf: itemURL)
                    guard isValidPNGData(data) else { continue }
                    out[id] = data
                }
            }
            return out
        }
        var matched = try matchFiles(acceptedAppearances: [preferredAppearance])
        if matched.isEmpty {
            matched = try matchFiles(acceptedAppearances: ["mask", "white"])
        }
        guard !matched.isEmpty else {
            throw DialerSkinError.invalidTheme("The archive was extracted, but no keypad files were found.")
        }
        return matched
    }

    // MARK: - Dual-layer import (line H, S-04 / S-05)

    /// One import sorted into both appearance layers at once.
    struct DualLayerTheme: Equatable, Sendable {
        var light: [KeypadID: Data]
        var dark: [KeypadID: Data]
    }

    /// Classifies theme files into light / dark layers by the
    /// appearance token in the file name: `mask` variants are
    /// the light layer, `white` variants the dark layer
    /// (`-hi-*` highlight and `-bold` variants rank below the
    /// plain file for the same key and layer). Pure, so the
    /// sorting the UI promises is unit-testable.
    static func classifyDualLayer(
        files: [(name: String, data: Data)]
    ) -> DualLayerTheme {
        var light: [KeypadID: (score: Int, data: Data)] = [:]
        var dark: [KeypadID: (score: Int, data: Data)] = [:]
        for file in files {
            let name = file.name
            guard name.lowercased().hasSuffix(".png"),
                  isValidPNGData(file.data) else { continue }
            let lower = name.lowercased()
            let isDark: Bool
            if lower.contains("white") { isDark = true }
            else if lower.contains("mask") { isDark = false }
            else { continue }
            let split = name.split(separator: "-").map(String.init)
            guard split.indices.contains(1),
                  let id = KeypadID.allCases.first(
                    where: { $0.keyNumber == split[1] }) else { continue }
            let score = (lower.contains("-hi-") ? 2 : 0)
                + (lower.contains("bold") ? 1 : 0)
            if isDark {
                if score < (dark[id]?.score ?? .max) { dark[id] = (score, file.data) }
            } else {
                if score < (light[id]?.score ?? .max) { light[id] = (score, file.data) }
            }
        }
        return DualLayerTheme(
            light: light.mapValues(\.data), dark: dark.mapValues(\.data))
    }

    /// Reads every PNG directly inside a folder (the folder may
    /// be a TelephonyUI folder itself or hold exactly one).
    private static func folderPNGs(_ folder: URL) throws -> [(name: String, data: Data)] {
        let fm = FileManager.default
        var filesURL = folder
        let top = (try? fm.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles)) ?? []
        if !top.contains(where: { $0.pathExtension.lowercased() == "png" }),
           let nested = top.first(where: {
               ["TelephonyUI-8", "TelephonyUI-9", "TelephonyUI-10"]
                   .contains($0.lastPathComponent)
           }) {
            filesURL = nested
        }
        let items = (try? fm.contentsOfDirectory(
            at: filesURL, includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles)) ?? []
        var out: [(name: String, data: Data)] = []
        for item in items where item.pathExtension.lowercased() == "png" {
            guard let data = try? Data(contentsOf: item),
                  data.count <= maximumFile else { continue }
            out.append((name: item.lastPathComponent, data: data))
        }
        return out
    }

    /// Dual-layer import from a theme zip: one pass sorts both
    /// appearances, so the user no longer imports twice.
    static func dualLayerTheme(fromZipAt zipURL: URL) throws -> DualLayerTheme {
        let (tempURL, filesURL) = try extractedThemeFiles(from: zipURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let theme = classifyDualLayer(files: try folderPNGs(filesURL))
        guard !theme.light.isEmpty || !theme.dark.isEmpty else {
            throw DialerSkinError.invalidTheme(
                "The archive was extracted, but no keypad files were found.")
        }
        return theme
    }

    /// Dual-layer import from a plain folder (third import
    /// shape beside zip and .passthm-style packs).
    static func dualLayerTheme(fromFolder folder: URL) throws -> DualLayerTheme {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let theme = classifyDualLayer(files: try folderPNGs(folder))
        guard !theme.light.isEmpty || !theme.dark.isEmpty else {
            throw DialerSkinError.invalidTheme(
                "No keypad PNG files were found in that folder.")
        }
        return theme
    }

    /// Single-appearance import from a plain folder.
    static func importTheme(fromFolder folder: URL, dark: Bool) throws -> [KeypadID: Data] {
        let theme = try dualLayerTheme(fromFolder: folder)
        let layer = dark ? theme.dark : theme.light
        let fallback = dark ? theme.light : theme.dark
        let result = layer.isEmpty ? fallback : layer
        guard !result.isEmpty else {
            throw DialerSkinError.invalidTheme(
                "No keypad PNG files were found in that folder.")
        }
        return result
    }
}

/// Persistence for the dialer editor's draft, kept as a plist in
/// the app's own Application Support folder. The file IO lives
/// here, not in the view: module boundaries keep direct file
/// reads out of view files (ModuleBoundaryTests), and the load
/// path validates the size cap and every image before the
/// editor may stage anything from it.
enum DialerDraftStore {
    static func fileURL(dark: Bool) -> URL {
        URL.applicationSupportDirectory
            .appending(path: dark ? "DialerDark.plist" : "DialerLight.plist")
    }

    static func save(_ images: [DialerSkin.KeypadID: Data], dark: Bool) throws {
        let dict = Dictionary(uniqueKeysWithValues: images.map { ($0.key.rawValue, $0.value) })
        try PropertyListEncoder().encode(dict).write(to: fileURL(dark: dark), options: .atomic)
    }

    static func load(dark: Bool) throws -> [DialerSkin.KeypadID: Data] {
        let data = try Data(contentsOf: fileURL(dark: dark), options: .mappedIfSafe)
        guard data.count <= 8 * 1024 * 1024 else { throw LiveFailure.invalid }
        let dict = try PropertyListDecoder().decode([String: Data].self, from: data)
        var images: [DialerSkin.KeypadID: Data] = [:]
        for (name, bytes) in dict {
            guard let key = DialerSkin.KeypadID(rawValue: name),
                  LiveResource.source(bytes, format: .png) != nil else { throw LiveFailure.invalid }
            images[key] = bytes
        }
        return images
    }
}
