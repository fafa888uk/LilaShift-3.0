// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import os
import SigningEngine
import ZIPFoundation

/// No file names or device information in persistent error messages.
/// Only a positively identified encrypted slice gets the protection verdict.
enum SigningPackageIssue: Error, Equatable, Sendable {
    case zip, unsafePath, collision, payload, checksum, executable
    case protectedCode(String), protectedLibrary(String)
    case protectedComponents([String])
    case bundleID, version, build, componentCount, installedIdentity

    var message: String {
        switch self {
        case .zip: return signCopy("没有读到完整的 ZIP 目录。", "The ZIP directory is missing or incomplete.")
        case .unsafePath: return signCopy("压缩包包含不安全的路径或符号链接。", "The package contains an unsafe path or symbolic link.")
        case .collision: return signCopy("包内有重名文件或仅大小写不同的路径。", "The archive contains duplicate or case-conflicting paths.")
        case .payload: return signCopy("Payload 下应恰好有一个主应用（.app）。", "Expected exactly one .app in Payload.")
        case .checksum: return signCopy("解压后的数据长度或校验值不符。", "The extracted size or checksum does not match.")
        case .executable: return signCopy("主程序、扩展或框架的可执行文件缺失，或与 Info.plist 不符。", "An executable is missing or inconsistent with its Info.plist.")
        case .protectedCode(let name): return signCopy("IPA 主程序受 FairPlay 保护（\(name)），已停止导入。这个 IPA 是从 App Store 加密分发的，无法重新签名，请改用未加密的 IPA。", "The main executable is FairPlay-protected (\(name)). Import stopped. This IPA was distributed encrypted from the App Store and cannot be re-signed; use an unencrypted IPA instead.")
        case .protectedLibrary(let name): return signCopy("IPA 中的框架或动态库受 FairPlay 保护（\(name)），已停止导入。", "A framework or library in the IPA is FairPlay-protected (\(name)). Import stopped.")
        case .protectedComponents(let names): return signCopy("IPA 中的扩展受 FairPlay 保护、无法签名：\(names.joined(separator: "、"))。主程序本身未受保护，剥离这些扩展后可以继续导入。", "Extensions in this IPA are FairPlay-protected and cannot be signed: \(names.joined(separator: ", ")). The main app itself is not protected; import can continue after stripping these extensions.")
        case .bundleID: return signCopy("主应用的包名格式不正确。", "The main bundle identifier is invalid.")
        case .version: return signCopy("主应用缺少有效的版本号（CFBundleShortVersionString）。", "Missing or invalid CFBundleShortVersionString.")
        case .build: return signCopy("主应用缺少有效的构建号（CFBundleVersion）。", "Missing or invalid CFBundleVersion.")
        case .installedIdentity: return signCopy("当前安装标识不支持紫序自续签。签其他应用请先导入目标 IPA，紫序请从原安装渠道更新。", "This installation is not eligible for self-renewal. Import another app first or update LilaShift through its original channel.")
        case .componentCount: return signCopy("本次账号签名超出单次 12 个组件的申请上限。", "This account request exceeds the 12-component limit.")
        }
    }

    var next: String {
        switch self {
        case .zip, .checksum: return signCopy("重新下载完整文件，再从「文件」导入", "Download the entire file again, then import from Files")
        case .protectedCode, .protectedLibrary: return signCopy("请选择你有权签名的开发或测试构建；更换证书不会改变保护状态", "Choose a development or test build you are entitled to sign; a new certificate will not change its protection")
        case .protectedComponents: return signCopy("在签名页确认剥离这些受保护扩展后重新导入，或换用不带这些扩展的 IPA", "Confirm stripping these protected extensions on the signing page and import again, or use an IPA without them")
        case .installedIdentity: return signCopy("请从原安装渠道更新紫序", "Update LilaShift through its original channel")
        case .componentCount: return signCopy("请分别导入覆盖所有组件的描述文件", "Import matching profiles for every component")
        default: return signCopy("请开发者核对导出设置并重新导出 IPA，再试一次", "Ask the developer to check export settings and export the IPA again")
        }
    }
}

/// One component of an extracted package whose slices are
/// positively FairPlay-encrypted (a slice reported cryptid != 0).
/// Named by the path of its bundle directory relative to the
/// app root, so an import verdict can say exactly which
/// component is protected instead of stopping at a class label.
struct ProtectedComponent: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// The main app executable: encryption here is fatal,
        /// there is nothing left to sign without it.
        case main
        /// An .appex or nested .app: an independent component
        /// the user can confirm stripping at import time.
        case extensionComponent
        /// A framework or loose dylib: the main app links it,
        /// so stripping would produce a broken package; fatal.
        case library
    }
    /// Component directory relative to the app root
    /// ("" for the main executable, e.g. "PlugIns/Share.appex"
    /// or "Frameworks/Foo.framework" for the rest).
    let relativePath: String
    let kind: Kind
    /// The component's own bundle identifier, when its
    /// Info.plist could be read.
    let bundleID: String?
    /// Executable file name, for loose dylibs and the main app.
    let executableName: String

    var displayName: String {
        relativePath.isEmpty ? (bundleID ?? executableName) : relativePath
    }
}

/// A logical ZIP name is not a URL. Only a leading current-directory prefix
/// and a directory marker are syntactic; never resolve interior dot segments.
struct IPAEntryPath {
    let name: String
    let isDirectory: Bool

    static func parse(_ item: Entry) throws -> Self? {
        let path = item.path
        let directory = item.type == .directory ||
            (item.type == .file && item.uncompressedSize == 0 && path.hasSuffix("/"))
        if directory {
            guard item.uncompressedSize == 0 else { throw SigningPackageIssue.unsafePath }
            if path == "." || path == "./" { return nil }
        }
        return Self(name: try canonical(path, directory: directory), isDirectory: directory)
    }

    static func canonical(_ raw: String, directory: Bool) throws -> String {
        guard !raw.isEmpty, raw.utf8.count <= 1023, !raw.utf8.contains(0),
              !raw.contains("\\"), !raw.contains("\r"), !raw.contains("\n") else {
            throw SigningPackageIssue.unsafePath
        }
        var path = raw[...]
        while path.hasPrefix("./") { path = path.dropFirst(2) }
        if directory && path.hasSuffix("/") { path = path.dropLast() }
        // A slash remains a filesystem separator even when followed by a combining character.
        let parts = path.components(separatedBy: "/")
        guard parts.count == path.utf8.filter({ $0 == 47 }).count + 1 else {
            throw SigningPackageIssue.unsafePath
        }
        guard !path.isEmpty, let first = parts.first, !first.contains(":"), parts.count <= 48,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw SigningPackageIssue.unsafePath
        }
        return String(path)
    }

    /// Reject aliases and a file used as the parent directory of another entry.
    struct Index {
        private enum Kind { case implicitParent, directory, file }
        private var entries = [String: Kind]()
        private var remainingNameBytes = 16 << 20
        private mutating func add(_ key: String, _ kind: Kind) -> Bool {
            remainingNameBytes -= key.utf8.count
            guard remainingNameBytes >= 0, entries.count < 125_000 else { return false }
            entries[key] = kind
            return true
        }
        mutating func insert(_ item: IPAEntryPath) -> Bool {
            let key = item.name.precomposedStringWithCanonicalMapping.lowercased()
            if let kind = entries[key] {
                guard kind == .implicitParent, item.isDirectory else { return false }
                entries[key] = .directory
            } else if !add(key, item.isDirectory ? .directory : .file) { return false }
            // First known parent also certifies the entire remaining chain.
            var parent = key[...]
            while let slash = parent.lastIndex(of: "/") {
                parent = parent[..<slash]
                let prefix = String(parent)
                if let kind = entries[prefix] { return kind != .file }
                guard add(prefix, .implicitParent) else { return false }
            }
            return true
        }
    }
}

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
        let path = try IPAEntryPath.canonical(name, directory: directory)
        guard path.utf8.count <= 900 else { throw SigningPackageIssue.unsafePath }
        return path
    }

    /// Validate before opening any executable. Extract a single Payload/*.app
    /// in a fresh directory. ZIP entries never choose the destination root.
    /// Protected extensions are only removed when their relative
    /// paths are in `strippingProtectedExtensions` (the set the
    /// user confirmed on the signing page); the returned list
    /// names what was actually stripped, in path order.
    static func extract(_ input: URL, in staging: URL,
                        strippingProtectedExtensions: Set<String> = [])
        throws -> (app: URL, strippedProtectedExtensions: [String]) {
        let scoped = input.startAccessingSecurityScopedResource()
        defer { if scoped { input.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        guard let size = try input.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0, size <= maxIPAFileBytes else { throw SigningLocalError.importLimit }
        let archive: Archive
        do { archive = try Archive(url: input, accessMode: .read) }
        catch { throw SigningPackageIssue.zip }
        var count = 0, total: UInt64 = 0
        var apps = Set<String>(), seen = IPAEntryPath.Index()
        for item in archive {
            try Task.checkCancellation()
            count += 1
            guard item.type != .symlink else { throw SigningPackageIssue.unsafePath }
            guard count <= 40_000, item.uncompressedSize <= maxIPAEntryBytes else {
                throw SigningLocalError.importLimit
            }
            total += UInt64(item.uncompressedSize)
            guard total <= maxIPATotalBytes else { throw SigningLocalError.importLimit }
            guard let logical = try IPAEntryPath.parse(item) else { continue }
            let name = logical.name
            guard name.utf8.count <= 900 else { throw SigningPackageIssue.unsafePath }
            guard seen.insert(logical) else {
                throw SigningPackageIssue.collision
            }
            let parts = name.split(separator: "/")
            if parts.first != "Payload" { continue }
            if parts.count == 1 && logical.isDirectory { continue }
            // Finder metadata is not an app. Ignore precisely this file in
            // both passes, after all path, duplicate and size checks.
            if name == "Payload/.DS_Store", item.type == .file { continue }
            guard parts.count >= 2, parts[1].count > 4, !parts[1].hasPrefix("."),
                  parts[1].hasSuffix(".app"), parts.count > 2 || logical.isDirectory
            else { throw SigningPackageIssue.payload }
            apps.insert(String(parts[1]))
            if parts.last == "Info.plist" && item.uncompressedSize > 2 << 20 { throw SigningLocalError.importLimit }
        }
        guard apps.count == 1, let name = apps.first else { throw SigningPackageIssue.payload }
        let payload = staging.appendingPathComponent("Payload", isDirectory: true)
        try fm.createDirectory(at: payload, withIntermediateDirectories: false)
        for item in archive {
            try Task.checkCancellation()
            guard item.type != .symlink else { throw SigningPackageIssue.unsafePath }
            guard let logical = try IPAEntryPath.parse(item), logical.name.hasPrefix("Payload/\(name)/") else { continue }
            let destination = staging.appendingPathComponent(logical.name, isDirectory: logical.isDirectory)
            if logical.isDirectory {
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
                    guard !fm.fileExists(atPath: destination.path) else { throw SigningPackageIssue.collision }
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
                    guard crc == item.checksum, size == item.uncompressedSize else { throw SigningPackageIssue.checksum }
                } catch {
                    if error is CancellationError || error is SigningPackageIssue { throw error }
                    if let local = error as? SigningLocalError {
                        switch local {
                        case .importLimit, .invalidArchive: throw error
                        default: break
                        }
                    }
                    throw SigningImportStepError(
                        stepChinese: "解压安装包",
                        stepEnglish: "extract package",
                        underlying: error as NSError)
                }
            }
        }
        let app = payload.appendingPathComponent(name, isDirectory: true)
        let protected = try verifyExecutables(in: app)
        let stripped = try resolveProtectedComponents(
            protected, in: app, strippingProtectedExtensions: strippingProtectedExtensions)
        return (app, stripped)
    }

    /// Applies the protection verdicts of one extracted app.
    /// A protected main executable or library is fatal and is
    /// thrown named; protected extensions are removed only when
    /// every one of them is in the confirmed strip set —
    /// otherwise the whole set is thrown as one named proposal
    /// so the user confirms all of them in a single decision.
    /// Returns the relative paths actually stripped.
    static func resolveProtectedComponents(
        _ protected: [ProtectedComponent], in app: URL,
        strippingProtectedExtensions: Set<String>) throws -> [String] {
        if let main = protected.first(where: { $0.kind == .main }) {
            throw SigningPackageIssue.protectedCode(main.displayName)
        }
        if let library = protected.first(where: { $0.kind == .library }) {
            throw SigningPackageIssue.protectedLibrary(library.displayName)
        }
        // One component can be reported twice (an executable
        // enumerated directly and again through its bundle's
        // Info.plist), and a protected app can nest inside a
        // protected appex; deduplicate by path so the strip
        // set and the removal loop see each directory once.
        var seenPaths = Set<String>()
        let extensions = protected.filter { $0.kind == .extensionComponent }
            .filter { seenPaths.insert($0.relativePath).inserted }
        guard !extensions.isEmpty else { return [] }
        let confirmed = Set(extensions.map(\.relativePath))
        guard confirmed.isSubset(of: strippingProtectedExtensions) else {
            throw SigningPackageIssue.protectedComponents(confirmed.sorted())
        }
        let fm = FileManager.default
        var stripped: [String] = []
        // Deepest first, and only remove what still exists:
        // removing a protected appex also removes a protected
        // app nested inside it, and removing the nested path
        // afterwards would throw NSFileNoSuchFileError and
        // fail an import the user already confirmed.
        for component in extensions.sorted(by: {
            $0.relativePath.split(separator: "/").count
                > $1.relativePath.split(separator: "/").count
        }) {
            let directory = app.appendingPathComponent(component.relativePath, isDirectory: true)
            if fm.fileExists(atPath: directory.path) {
                try fm.removeItem(at: directory)
            }
            stripped.append(component.relativePath)
        }
        return stripped.sorted()
    }

    /// Gate form for call sites that only need the old verdict:
    /// any protected component fails the check, named.
    static func verifyNoProtectedComponents(in app: URL) throws {
        let protected = try verifyExecutables(in: app)
        _ = try resolveProtectedComponents(protected, in: app, strippingProtectedExtensions: [])
    }

    /// Validates every executable in the extracted app and
    /// returns the components positively identified as
    /// FairPlay-encrypted, in path order. Structural problems
    /// (missing or inconsistent executables, unsafe paths)
    /// still throw; only the protection verdict became a
    /// returned value, so the caller decides per class.
    static func verifyExecutables(in app: URL) throws -> [ProtectedComponent] {
        let fm = FileManager.default
        var enumerationFailed = false
        guard let files = fm.enumerator(at: app, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                        errorHandler: { _, _ in enumerationFailed = true; return false }) else {
            throw SigningPackageIssue.executable
        }
        var executables: [(url: URL, bundleID: String?)] = []
        var executablePaths = Set<String>()
        for case let item as URL in files {
            let properties = try item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard properties.isSymbolicLink != true else { throw SigningPackageIssue.unsafePath }
            if item.lastPathComponent == "Info.plist", ["app", "appex", "framework"].contains(item.deletingLastPathComponent().pathExtension) {
                let data = try Data(contentsOf: item)
                guard let info = try? PropertyListSerialization.propertyList(from: data, format: nil),
                      let dict = info as? [String: Any], let name = dict["CFBundleExecutable"] as? String,
                      !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.utf8.contains(0),
                      name != ".", name != ".." else { throw SigningPackageIssue.executable }
                // A framework's dylib is enumerated on its own
                // and also named by the framework's Info.plist;
                // count each executable once so a protected
                // verdict is never reported (or stripped) twice.
                let executable = item.deletingLastPathComponent().appendingPathComponent(name)
                if executablePaths.insert(executable.standardizedFileURL.path).inserted {
                    executables.append((executable, dict["CFBundleIdentifier"] as? String))
                }
            } else if item.pathExtension == "dylib" {
                if executablePaths.insert(item.standardizedFileURL.path).inserted {
                    executables.append((item, nil))
                }
            }
        }
        guard !enumerationFailed, !executables.isEmpty else { throw SigningPackageIssue.executable }
        let appPath = app.standardizedFileURL.path
        var protected: [ProtectedComponent] = []
        for entry in executables.sorted(by: { $0.url.path < $1.url.path }) {
            let url = entry.url
            try Task.checkCancellation()
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                throw SigningPackageIssue.executable
            }
            guard try IPAAuditMachOParser.validateForImport(Data(contentsOf: url, options: .mappedIfSafe)) else {
                let owner = url.deletingLastPathComponent()
                let ownerPath = owner.standardizedFileURL.path
                let kind: ProtectedComponent.Kind
                let relativePath: String
                if url.pathExtension == "dylib" || owner.pathExtension == "framework" {
                    kind = .library
                    relativePath = ownerPath == appPath ? url.lastPathComponent
                        : String(ownerPath.dropFirst(appPath.count + 1))
                } else if ownerPath != appPath {
                    kind = .extensionComponent
                    relativePath = String(ownerPath.dropFirst(appPath.count + 1))
                } else {
                    kind = .main
                    relativePath = ""
                }
                protected.append(ProtectedComponent(
                    relativePath: relativePath, kind: kind,
                    bundleID: entry.bundleID, executableName: url.lastPathComponent))
                continue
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
        return protected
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
            guard let logical = try IPAEntryPath.parse(item), !logical.isDirectory else { continue }
            let parts = logical.name.split(separator: "/")
            guard parts.count == 3, parts[0] == "Payload",
                  parts[1].hasSuffix(".app"), parts[2] == "Info.plist"
            else { continue }
            guard item.uncompressedSize <= 2 << 20 else {
                throw SigningLocalError.importLimit
            }
            var data = Data()
            let crc = try archive.extract(item, bufferSize: 65536) { chunk in
                data.append(chunk)
                guard data.count <= 2 << 20 else {
                    throw SigningLocalError.importLimit
                }
            }
            guard crc == item.checksum, UInt64(data.count) == item.uncompressedSize else {
                throw SigningPackageIssue.checksum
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
