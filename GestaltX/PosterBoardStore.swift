// SPDX-License-Identifier: GPL-3.0-only
//
//  PosterBoardStore.swift
//  System Lock Screen wallpaper store (checklist item 167):
//  applies `.tendies` wallpaper packs and generated video
//  wallpapers into the PosterBoard descriptor store
//  (PRBPosterExtensionDataStore, schema 61) through the token
//  channel, and can remove everything it installed again.
//
//  Layout facts (paths, provider ids, descriptor file names)
//  were cross-checked against first-party descriptor packs on
//  disk; all code here is LilaShift's own.
//
//  HARD GUARD — collections single-provider rule:
//  a collections descriptor must be written to EXACTLY ONE
//  provider: the active one, identified by a ProviderInfo.plist
//  in its extension folder. Writing the same descriptor to both
//  the legacy WallpaperKit collections provider and the modern
//  Posters-app collections provider makes PosterBoard trap while
//  loading its data store and the wallpaper picker never opens.
//  `collectionsTarget` therefore returns one provider id, and
//  `apply` refuses a plan that would touch both.
//

import AVFoundation
import CryptoKit
import Foundation
import UIKit
import ZIPFoundation

enum PosterBoardError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): return text }
    }
    static func zh(_ chinese: String, _ english: String) -> PosterBoardError {
        .message(LilaCopy.localized(chinese, english))
    }
}

struct PosterBoardInstalled: Codable, Identifiable, Equatable, Sendable {
    var id: String        // descriptor folder name (UUID string)
    var ext: String       // provider extension id it was written to
    var name: String      // friendly label
    var date: Date
}

struct PosterBoardStatus: Equatable, Sendable {
    var containerFound = false
    var collectionsProvider: String?
    var descriptorCounts: [String: Int] = [:]
    var installed: [PosterBoardInstalled] = []
}

enum PosterBoardStore {
    static let schemaVersion = "61"
    static let collectionsLegacy = "com.apple.WallpaperKit.CollectionsPoster"
    static let collectionsModern = "com.apple.Posters.CollectionsPosterApp"
    static let photosProvider = "com.apple.PhotosUIPrivate.PhotosPosterProvider"
    static let mercuryProvider = "com.apple.MercuryPoster"
    static let originMarker = ".lilashift-origin"
    static let maxPackBytes = 256 * 1_048_576
    static let maxPackFiles = 2_000

    private static let fm = FileManager.default
    private static let containerRoots = [
        "/private/var/mobile/Containers/Data/Application",
        "/private/var/mobile/Containers/Data/InternalDaemon",
        "/private/var/mobile/Containers/Data/PluginKitPlugin",
    ]

    // MARK: - App-side records (own sandbox, no channel needed)

    private static var recordsDir: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PosterBoard", isDirectory: true)
    }
    private static var manifestURL: URL { recordsDir.appendingPathComponent("installed.json") }
    private static var baselineURL: URL { recordsDir.appendingPathComponent("baseline.json") }

    static func installed() -> [PosterBoardInstalled] {
        guard let data = try? Data(contentsOf: manifestURL),
              let list = try? JSONDecoder().decode([PosterBoardInstalled].self, from: data)
        else { return [] }
        return list.sorted { $0.date > $1.date }
    }

    /// The installed manifest is the only record of what
    /// restore may remove; a failed save must surface, not be
    /// swallowed while the caller reports success (the
    /// wallpaper would be on disk with no way to undo it).
    /// Saved bytes are read back and decoded before returning.
    private static func saveInstalled(_ list: [PosterBoardInstalled]) throws {
        try fm.createDirectory(at: recordsDir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(list)
        try data.write(to: manifestURL, options: .atomic)
        let back = try Data(contentsOf: manifestURL)
        let decoded = try JSONDecoder().decode([PosterBoardInstalled].self, from: back)
        guard decoded.map(\.id) == list.map(\.id) else {
            throw PosterBoardError.zh("已安装壁纸清单保存后回读不一致，记录可能不完整，请勿依赖一键还原，先导出诊断。",
                                      "The installed-wallpaper manifest did not read back as written; the record may be incomplete. Do not rely on one-tap restore — export diagnostics first.")
        }
    }

    /// Descriptor folder names that existed per provider BEFORE
    /// LilaShift's first write. Restore removes only what the
    /// manifest tracks; the baseline is the evidence that nothing
    /// pre-existing was touched.
    private struct Baseline: Codable { var providers: [String: [String]] }

    private static func loadBaseline() -> Baseline? {
        guard let data = try? Data(contentsOf: baselineURL) else { return nil }
        return try? JSONDecoder().decode(Baseline.self, from: data)
    }

    /// The baseline snapshot is the evidence restore uses to
    /// prove nothing pre-existing was touched; if it cannot
    /// be written, the write that follows must not proceed
    /// unrecorded.
    private static func snapshotBaselineIfNeeded(container: URL) throws {
        guard loadBaseline() == nil else { return }
        var providers: [String: [String]] = [:]
        for ext in [collectionsLegacy, collectionsModern, photosProvider, mercuryProvider] {
            let dir = descriptorsURL(container: container, ext: ext)
            providers[ext] = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        }
        try fm.createDirectory(at: recordsDir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(Baseline(providers: providers))
        try data.write(to: baselineURL, options: .atomic)
        guard loadBaseline() != nil else {
            throw PosterBoardError.zh("写入前的基线快照保存失败，已中止以免动到原有壁纸。",
                                      "The pre-write baseline snapshot could not be saved; aborted so existing wallpapers stay untouched.")
        }
    }

    // MARK: - Container discovery

    private static func extensionsRoot(container: URL) -> URL {
        container
            .appendingPathComponent("Library")
            .appendingPathComponent("Application Support")
            .appendingPathComponent("PRBPosterExtensionDataStore")
            .appendingPathComponent(schemaVersion)
            .appendingPathComponent("Extensions")
    }

    private static func descriptorsURL(container: URL, ext: String) -> URL {
        extensionsRoot(container: container)
            .appendingPathComponent(ext)
            .appendingPathComponent("descriptors")
    }

    static func findContainer() throws -> URL {
        Hotd0g.consumeSavedTokens()
        for root in containerRoots {
            try? Hotd0g.grant(root)
            let rootURL = URL(fileURLWithPath: root, isDirectory: true)
            guard let children = try? fm.contentsOfDirectory(
                at: rootURL, includingPropertiesForKeys: [.isDirectoryKey], options: [])
            else { continue }
            for child in children {
                guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                else { continue }
                try? Hotd0g.grant(child.path)
                var isDir = ObjCBool(false)
                let root61 = extensionsRoot(container: child)
                if fm.fileExists(atPath: root61.path, isDirectory: &isDir), isDir.boolValue {
                    return child
                }
            }
        }
        throw PosterBoardError.zh(
            "找不到壁纸数据容器。需要 令牌通道，且本机已生成过锁屏壁纸数据（先在系统里打开一次锁屏编辑）。",
            "The wallpaper data container was not found. This needs the token channel and existing Lock Screen wallpaper data (open the Lock Screen editor once first).")
    }

    // MARK: - Single active collections provider (the guard)

    /// THE single collections provider a write may target: the
    /// legacy provider when it carries ProviderInfo.plist,
    /// otherwise the modern one (which then gets a ProviderInfo
    /// copied/created). Never both — see the header guard.
    private static func collectionsTarget(container: URL) -> String {
        let root = extensionsRoot(container: container)
        let legacyDir = root.appendingPathComponent(collectionsLegacy)
        try? Hotd0g.grant(legacyDir.path)
        if fm.fileExists(atPath: legacyDir.appendingPathComponent("ProviderInfo.plist").path) {
            return collectionsLegacy
        }
        let modernDir = root.appendingPathComponent(collectionsModern)
        try? Hotd0g.grant(modernDir.path)
        let dest = modernDir.appendingPathComponent("ProviderInfo.plist")
        if !fm.fileExists(atPath: dest.path) {
            let legacyInfo = legacyDir.appendingPathComponent("ProviderInfo.plist")
            if let data = (try? Hotd0g.readOptional(legacyInfo.path)) ?? nil, !data.isEmpty {
                try? Hotd0g.writeCreating(dest.path, data)
            } else if let data = try? NSKeyedArchiver.archivedData(
                withRootObject: [String: String](), requiringSecureCoding: false) {
                try? Hotd0g.writeCreating(dest.path, data)
            }
        }
        return collectionsModern
    }

    // MARK: - Status

    static func status() throws -> PosterBoardStatus {
        let container = try findContainer()
        var result = PosterBoardStatus(containerFound: true)
        result.collectionsProvider = collectionsTarget(container: container)
        for ext in [collectionsLegacy, collectionsModern, photosProvider, mercuryProvider] {
            let dir = descriptorsURL(container: container, ext: ext)
            try? Hotd0g.grant(dir.path)
            result.descriptorCounts[ext] = (try? fm.contentsOfDirectory(atPath: dir.path))?.count ?? 0
        }
        result.installed = installed()
        return result
    }

    // MARK: - .tendies import

    private static func isJunk(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        switch name.lowercased() {
        case ".ds_store", "__macosx", ".localized", "thumbs.db", "desktop.ini":
            return true
        default:
            return name.hasPrefix("._")
        }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    /// Running budget for one pack extraction, counted in
    /// ACTUAL bytes and entries as they land (audit stability
    /// #10). Kept as a small value type so the accounting is
    /// testable without an archive.
    struct ExtractionBudget {
        let maxFiles: Int
        let maxBytes: UInt64
        private(set) var files = 0
        private(set) var bytes: UInt64 = 0

        /// Admits one more entry; false when the entry count
        /// would cross the cap.
        mutating func beginEntry() -> Bool {
            files += 1
            return files <= maxFiles
        }

        /// Admits one extracted chunk; false when the running
        /// total would cross the cap.
        mutating func addBytes(_ count: Int) -> Bool {
            bytes += UInt64(count)
            return bytes <= maxBytes
        }
    }

    private struct ExtractionBudgetExceeded: Error {}

    /// Unzips a pack into a fresh temp folder. Entry types and
    /// paths are validated up front (no absolute paths, no
    /// `..`, no symlinks — the same entry-type discipline as
    /// SigningArchive), then every file is streamed out entry
    /// by entry while the ACTUAL bytes are counted against
    /// the caps: the old code pre-checked only the sizes the
    /// ZIP directory declares and then let `unzipItem` write
    /// unchecked, so a pack lying about its sizes could write
    /// far past them (audit stability #10). Any failure
    /// removes the staging folder.
    private static func unzip(_ url: URL) throws -> URL {
        guard let data = try? Data(contentsOf: url), data.count >= 4,
              data.count <= maxPackBytes, data[0] == 0x50, data[1] == 0x4B else {
            throw PosterBoardError.zh("这不是有效的 .tendies 壁纸包（zip）。",
                                      "Not a valid .tendies wallpaper pack (zip).")
        }
        guard let archive = try? Archive(url: url, accessMode: .read) else {
            throw PosterBoardError.zh("壁纸包打不开，未导入。", "The wallpaper pack could not be opened; nothing imported.")
        }
        var count = 0
        var declaredTotal: UInt64 = 0
        for entry in archive {
            count += 1
            declaredTotal += entry.uncompressedSize
            guard count <= maxPackFiles, declaredTotal <= UInt64(maxPackBytes) else {
                throw PosterBoardError.zh("壁纸包文件过多或过大，已拒绝导入。",
                                          "The wallpaper pack holds too many or too large files; import refused.")
            }
            guard entry.type == .file || entry.type == .directory else {
                throw PosterBoardError.zh("壁纸包含不支持的条目类型（符号链接等），已拒绝导入。",
                                          "The wallpaper pack contains an unsupported entry type (such as a symlink); import refused.")
            }
            let path = entry.path
            guard !path.hasPrefix("/"), !path.contains("\\"),
                  !path.split(separator: "/").contains("..") else {
                throw PosterBoardError.zh("壁纸包含非法路径条目，已拒绝导入。",
                                          "The wallpaper pack contains an illegal path entry; import refused.")
            }
        }
        let dest = fm.temporaryDirectory.appendingPathComponent("poster-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        do {
            var budget = ExtractionBudget(maxFiles: maxPackFiles, maxBytes: UInt64(maxPackBytes))
            for entry in archive {
                guard budget.beginEntry() else {
                    throw PosterBoardError.zh("壁纸包文件过多或过大，已拒绝导入。",
                                              "The wallpaper pack holds too many or too large files; import refused.")
                }
                let destination = dest.appendingPathComponent(entry.path)
                if entry.type == .directory {
                    try fm.createDirectory(at: destination, withIntermediateDirectories: true)
                    continue
                }
                try fm.createDirectory(at: destination.deletingLastPathComponent(),
                                       withIntermediateDirectories: true)
                guard fm.createFile(atPath: destination.path, contents: nil) else {
                    throw PosterBoardError.zh("壁纸包解压失败，未导入。", "The wallpaper pack failed to extract; nothing imported.")
                }
                let stream = try FileHandle(forWritingTo: destination)
                var written: UInt64 = 0
                let crc = try archive.extract(entry, bufferSize: 65536) { chunk in
                    guard budget.addBytes(chunk.count) else { throw ExtractionBudgetExceeded() }
                    written += UInt64(chunk.count)
                    try stream.write(contentsOf: chunk)
                }
                try stream.close()
                guard crc == entry.checksum, written == entry.uncompressedSize else {
                    throw PosterBoardError.zh("壁纸包解压失败，未导入。", "The wallpaper pack failed to extract; nothing imported.")
                }
            }
        } catch let error as PosterBoardError {
            try? fm.removeItem(at: dest)
            throw error
        } catch is ExtractionBudgetExceeded {
            try? fm.removeItem(at: dest)
            throw PosterBoardError.zh("壁纸包文件过多或过大，已拒绝导入。",
                                      "The wallpaper pack holds too many or too large files; import refused.")
        } catch {
            try? fm.removeItem(at: dest)
            throw PosterBoardError.zh("壁纸包解压失败，未导入。", "The wallpaper pack failed to extract; nothing imported.")
        }
        return dest
    }

    /// Finds descriptor folders in an unpacked pack: full
    /// container trees (Extensions/<ext>/descriptors/<folder>),
    /// named container folders (descriptor(s), video-descriptor(s),
    /// mercury…), or bare folders carrying the descriptor
    /// identifier file. Returns provider → folders.
    private static func findDescriptors(in unpacked: URL) -> [String: [URL]] {
        var result: [String: [URL]] = [:]
        guard let walker = fm.enumerator(at: unpacked, includingPropertiesForKeys: [.isDirectoryKey],
                                         options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return result }
        for case let dir as URL in walker {
            guard !isJunk(dir), isDirectory(dir) else { continue }
            let name = dir.lastPathComponent.lowercased()
            let parent = dir.deletingLastPathComponent().lastPathComponent
            if name == "descriptors", parent.hasPrefix("com.apple.") {
                // Full container tree: trust the real provider id.
                for folder in descriptorFolders(in: dir) {
                    result[parent, default: []].append(folder)
                }
                walker.skipDescendants()
            } else if ["descriptor", "descriptors", "ordered-descriptor", "ordered-descriptors"].contains(name) {
                for folder in descriptorFolders(in: dir) {
                    result[collectionsLegacy, default: []].append(folder)
                }
                walker.skipDescendants()
            } else if name.hasPrefix("video-descriptor") {
                for folder in descriptorFolders(in: dir) {
                    result[photosProvider, default: []].append(folder)
                }
                walker.skipDescendants()
            } else if name.hasPrefix("mercury") {
                for folder in descriptorFolders(in: dir) {
                    result[mercuryProvider, default: []].append(folder)
                }
                walker.skipDescendants()
            } else if ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
                .contains("com.apple.posterkit.provider.descriptor.identifier") {
                result[collectionsLegacy, default: []].append(dir)
            }
        }
        return result
    }

    private static func descriptorFolders(in dir: URL) -> [URL] {
        ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [])) ?? [])
            .filter { !isJunk($0) && isDirectory($0) }
    }

    /// Gives a staged descriptor a fresh numeric identity so two
    /// packs built from the same source do not collide, and drops
    /// the suggested-gallery cross-reference that would desync.
    /// Symbolic ids (astronomy / kaleidoscope style) stay intact.
    private static func randomizeID(in folder: URL) {
        let suggestion = folder.appendingPathComponent(
            "com.apple.posterkit.provider.identifierURL.suggestionMetadata.plist")
        if fm.fileExists(atPath: suggestion.path) { try? fm.removeItem(at: suggestion) }
        let id = Int.random(in: 10_000...99_999)
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                         options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return }
        for case let file as URL in walker {
            let name = file.lastPathComponent
            if name == "com.apple.posterkit.provider.descriptor.identifier" {
                if let content = try? String(contentsOf: file, encoding: .utf8),
                   Int(content.trimmingCharacters(in: .whitespacesAndNewlines)) != nil {
                    try? String(id).data(using: .utf8)?.write(to: file)
                }
            } else if name == "com.apple.posterkit.provider.contents.userInfo" {
                setPlistValue(key: "wallpaperRepresentingIdentifier", value: id, at: file, onlyIfPresent: true)
            } else if name.hasSuffix("Wallpaper.plist") {
                setPlistValue(key: "identifier", value: id, at: file, onlyIfPresent: false)
            }
        }
    }

    private static func setPlistValue(key: String, value: Int, at file: URL, onlyIfPresent: Bool) {
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let data = fm.contents(atPath: file.path),
              var dict = (try? PropertyListSerialization.propertyList(from: data, options: [], format: &format)) as? [String: Any]
        else { return }
        if onlyIfPresent && dict[key] == nil { return }
        dict[key] = value
        if let out = try? PropertyListSerialization.data(fromPropertyList: dict, format: format, options: 0) {
            try? out.write(to: file)
        }
    }

    /// Collections descriptors rendered from another device often
    /// carry a stale flat snapshot (.atx) and a hardware lock
    /// (productTypes): drop both so the system renders natively.
    private static func normalizeCollections(in folder: URL) {
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                         options: [.skipsHiddenFiles]) else { return }
        for case let file as URL in walker {
            if file.pathExtension.lowercased() == "atx" {
                try? fm.removeItem(at: file)
            } else if file.lastPathComponent.hasSuffix("Wallpaper.plist") {
                var format = PropertyListSerialization.PropertyListFormat.binary
                guard let data = fm.contents(atPath: file.path),
                      var dict = (try? PropertyListSerialization.propertyList(from: data, options: [], format: &format)) as? [String: Any],
                      dict["productTypes"] != nil else { continue }
                dict.removeValue(forKey: "productTypes")
                if let out = try? PropertyListSerialization.data(fromPropertyList: dict, format: format, options: 0) {
                    try? out.write(to: file)
                }
            }
        }
    }

    /// Copies one staged descriptor folder into the store via the
    /// channel, under `name`, replacing any same-name folder.
    private static func writeDescriptor(at src: URL, container: URL, ext: String, name: String) throws {
        let dest = descriptorsURL(container: container, ext: ext).appendingPathComponent(name)
        try? Hotd0g.grant(dest.path)
        if fm.fileExists(atPath: dest.path) {
            Hotd0g.removeDirectoryRecursive(dest.path)
        }
        try Data("lilashift".utf8).write(to: src.appendingPathComponent(originMarker))
        try copyTree(from: src, to: dest)
        // Read-back: the identifier file must be there and readable.
        let marker = dest.appendingPathComponent("com.apple.posterkit.provider.descriptor.identifier")
        guard fm.fileExists(atPath: dest.path),
              (try? Hotd0g.readOptional(marker.path)) != nil else {
            throw PosterBoardError.zh("写入后回读校验失败，壁纸未确认安装。",
                                      "Read-back verification failed after writing; the wallpaper is not confirmed installed.")
        }
    }

    private static func copyTree(from src: URL, to dest: URL) throws {
        try ensureDirectory(dest)
        for item in try fm.contentsOfDirectory(at: src, includingPropertiesForKeys: [.isDirectoryKey], options: [])
        where !isJunk(item) {
            let target = dest.appendingPathComponent(item.lastPathComponent)
            if isDirectory(item) {
                try copyTree(from: item, to: target)
            } else {
                let bytes = try Data(contentsOf: item)
                try Hotd0g.writeCreating(target.path, bytes)
                // Per-file read-back: the descriptor is only
                // installed when every file in it reads back
                // as written, not just the identifier marker.
                guard (try? Hotd0g.readOptional(target.path)) == bytes else {
                    throw PosterBoardError.zh("写入后回读校验失败（\(item.lastPathComponent)），壁纸未确认安装。",
                                              "Read-back verification failed for \(item.lastPathComponent); the wallpaper is not confirmed installed.")
                }
            }
        }
    }

    private static func ensureDirectory(_ url: URL) throws {
        if fm.fileExists(atPath: url.path) { return }
        try? Hotd0g.grant(url.deletingLastPathComponent().path)
        try? Hotd0g.grant(url.path)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Applies `.tendies` packs. Collections descriptors go to
    /// the ONE active provider only (header guard); the plan is
    /// checked before the first write.
    @discardableResult
    static func apply(packs: [URL], log: (String) -> Void = { _ in }) throws -> Int {
        let container = try findContainer()
        try snapshotBaselineIfNeeded(container: container)
        let target = collectionsTarget(container: container)
        var written = 0
        var records: [PosterBoardInstalled] = []

        for pack in packs {
            let packName = pack.deletingPathExtension().lastPathComponent
            let staging = try unzip(pack)
            defer { try? fm.removeItem(at: staging) }
            let found = findDescriptors(in: staging)
            guard !found.isEmpty else {
                throw PosterBoardError.zh("「\(packName)」里没有找到壁纸描述文件，未写入。",
                                          "No wallpaper descriptors were found in \"\(packName)\"; nothing written.")
            }
            // Guard: remap every collections-class descriptor to
            // the single active target BEFORE writing anything.
            var plan: [(ext: String, folder: URL)] = []
            for (ext, folders) in found {
                let resolved = (ext == collectionsLegacy || ext == collectionsModern) ? target : ext
                for folder in folders { plan.append((resolved, folder)) }
            }
            let collectionsTargets = Set(plan.filter {
                $0.ext == collectionsLegacy || $0.ext == collectionsModern
            }.map(\.ext))
            guard collectionsTargets.count <= 1 else {
                throw PosterBoardError.zh("内部守卫拦截：收藏类壁纸将写入两个提供方，已中止。",
                                          "Internal guard: collections wallpapers would be written to two providers; aborted.")
            }
            for (ext, folder) in plan {
                let name = UUID().uuidString.uppercased()
                if ext != mercuryProvider { randomizeID(in: folder) }
                if ext == target { normalizeCollections(in: folder) }
                try writeDescriptor(at: folder, container: container, ext: ext, name: name)
                log("wrote \(folder.lastPathComponent) -> \(ext) [\(name)]")
                written += 1
                let used = records.filter { $0.name.hasPrefix(packName) }.count
                records.append(PosterBoardInstalled(
                    id: name, ext: ext,
                    name: used == 0 ? packName : "\(packName) (\(used + 1))",
                    date: Date()))
            }
        }
        if !records.isEmpty {
            var list = installed()
            list.append(contentsOf: records)
            try saveInstalled(list)
        }
        return written
    }

    /// Installs a locally built descriptor folder (video
    /// wallpaper) through the same single-provider path.
    @discardableResult
    static func installLocalDescriptor(at folder: URL, label: String,
                                       log: (String) -> Void = { _ in }) throws -> String {
        let container = try findContainer()
        try snapshotBaselineIfNeeded(container: container)
        let target = collectionsTarget(container: container)
        let name = UUID().uuidString.uppercased()
        randomizeID(in: folder)
        try writeDescriptor(at: folder, container: container, ext: target, name: name)
        var list = installed()
        list.append(PosterBoardInstalled(id: name, ext: target, name: label, date: Date()))
        try saveInstalled(list)
        log("installed local descriptor \(label) -> \(target) [\(name)]")
        return name
    }

    // MARK: - Removal / restore

    static func remove(_ item: PosterBoardInstalled) throws {
        let container = try findContainer()
        let dir = descriptorsURL(container: container, ext: item.ext).appendingPathComponent(item.id)
        try? Hotd0g.grant(dir.path)
        if fm.fileExists(atPath: dir.path) {
            Hotd0g.removeDirectoryRecursive(dir.path)
        }
        guard !fm.fileExists(atPath: dir.path) else {
            throw PosterBoardError.zh("删除后回读仍在，未确认移除。", "The descriptor is still there after removal; not confirmed removed.")
        }
        try saveInstalled(installed().filter { $0.id != item.id })
    }

    /// The two honest halves of a restore-all outcome: items
    /// whose deletion could not be confirmed, and pre-existing
    /// baseline descriptors found missing afterwards.
    struct RestoreAllResult {
        var failedDeletions: [String] = []
        var missingBaseline: [String] = []
    }

    /// Removes everything LilaShift installed and verifies the
    /// pre-existing baseline descriptors are still present.
    /// Each deletion is verified by read-back, exactly like
    /// `remove(_:)`: an item whose directory is still there
    /// stays in the installed manifest and is named in
    /// `failedDeletions`. The old version cleared the manifest
    /// unconditionally BEFORE the baseline check, so a failed
    /// deletion vanished from tracking while the caller
    /// reported the baseline as verified (audit P2-12).
    static func restoreAll() throws -> RestoreAllResult {
        let container = try findContainer()
        var result = RestoreAllResult()
        var remaining: [PosterBoardInstalled] = []
        for item in installed() {
            let dir = descriptorsURL(container: container, ext: item.ext).appendingPathComponent(item.id)
            try? Hotd0g.grant(dir.path)
            if fm.fileExists(atPath: dir.path) {
                Hotd0g.removeDirectoryRecursive(dir.path)
            }
            if fm.fileExists(atPath: dir.path) {
                result.failedDeletions.append(item.name)
                remaining.append(item)
            }
        }
        try saveInstalled(remaining)
        if let baseline = loadBaseline() {
            for (ext, names) in baseline.providers {
                let dir = descriptorsURL(container: container, ext: ext)
                let now = Set((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
                for name in names where !now.contains(name) {
                    result.missingBaseline.append("\(ext)/\(name)")
                }
            }
        }
        return result
    }

    // MARK: - Video wallpaper

    static let maxVideoSeconds = 12.0
    /// With the user's "ignore the limit" switch on, a clip may
    /// run to 60 seconds (line H, GAP-A1 video wallpapers).
    static let extendedMaxVideoSeconds = 60.0
    /// One batch builds at most five video wallpapers.
    static let maximumBatchVideos = 5

    static func durationLimit(ignoreLimit: Bool) -> Double {
        ignoreLimit ? extendedMaxVideoSeconds : maxVideoSeconds
    }

    /// The descriptor schema version the active collections
    /// provider currently uses on this device (versions/<N>),
    /// detected from existing descriptors; 2 when unknown.
    static func activeCollectionsVersion(container: URL) -> Int {
        let target = collectionsTarget(container: container)
        let dir = descriptorsURL(container: container, ext: target)
        try? Hotd0g.grant(dir.path)
        var best = 0
        for folder in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] {
            let versions = dir.appendingPathComponent(folder).appendingPathComponent("versions")
            try? Hotd0g.grant(versions.path)
            for v in (try? fm.contentsOfDirectory(atPath: versions.path)) ?? [] {
                if let n = Int(v) { best = max(best, n) }
            }
        }
        return best > 0 ? best : 2
    }

    @MainActor
    private static func logicalScreenClass() -> String {
        let screen = UIScreen.main
        let scale = screen.nativeScale > 0 ? screen.nativeScale : screen.scale
        let bounds = screen.nativeBounds
        let w = Int((bounds.width / scale).rounded())
        let h = Int((bounds.height / scale).rounded())
        let idiom = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        return "\(w)w-\(h)h@\(Int(scale.rounded()))x~\(idiom)"
    }

    private static let assetManifest = """
    <?xml version="1.0" encoding="UTF-8"?>

    <caml xmlns="http://www.apple.com/CoreAnimation/1.0">
      <MicaAssetManifest>
        <modules type="NSArray"/>
      </MicaAssetManifest>
    </caml>
    """

    private static func indexXML(width: Int, height: Int) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>assetManifest</key>
            <string>assetManifest.caml</string>
            <key>documentHeight</key>
            <real>\(height)</real>
            <key>documentResizesToView</key>
            <true/>
            <key>documentWidth</key>
            <real>\(width)</real>
            <key>geometryFlipped</key>
            <false/>
            <key>loopEnd</key>
            <real>0.0</real>
            <key>loopStart</key>
            <real>0.0</real>
            <key>loopingEnabled</key>
            <false/>
            <key>rootDocument</key>
            <string>main.caml</string>
            <key>scalesToFitInPlayer</key>
            <true/>
            <key>unitsInPixelsInPlayer</key>
            <true/>
        </dict>
        </plist>
        """
    }

    private static let caStates = """
      <states>
        <LKState name="Locked">
      <elements/>
        </LKState>
        <LKState name="Unlock">
      <elements/>
        </LKState>
        <LKState name="Sleep">
      <elements/>
        </LKState>
      </states>
      <stateTransitions>
        <LKStateTransition fromState="*" toState="Unlock">
      <elements/>
        </LKStateTransition>
        <LKStateTransition fromState="Unlock" toState="*">
      <elements/>
        </LKStateTransition>
        <LKStateTransition fromState="*" toState="Locked">
      <elements/>
        </LKStateTransition>
        <LKStateTransition fromState="Locked" toState="*">
      <elements/>
        </LKStateTransition>
        <LKStateTransition fromState="*" toState="Sleep">
      <elements/>
        </LKStateTransition>
        <LKStateTransition fromState="Sleep" toState="*">
      <elements/>
        </LKStateTransition>
      </stateTransitions>
    """

    /// Builds a collections video-wallpaper descriptor from a
    /// short clip: frames are extracted into a keyframed Core
    /// Animation background layer, matched to this device's
    /// screen class and the provider's schema version, then
    /// installed through the single-provider path.
    static func importVideo(from url: URL, label: String,
                            ignoreLimit: Bool = false,
                            log: (String) -> Void = { _ in }) async throws -> String {
        let asset = AVURLAsset(url: url)
        let duration = CMTimeGetSeconds(try await asset.load(.duration))
        let limit = durationLimit(ignoreLimit: ignoreLimit)
        guard duration.isFinite, duration > 0, duration <= limit + 0.05 else {
            throw PosterBoardError.zh("视频太长：请选择 \(Int(limit)) 秒以内的短片。",
                                      "The video is too long: pick a clip of up to \(Int(limit)) seconds.")
        }
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw PosterBoardError.zh("读不到视频轨道，未生成壁纸。", "No video track could be read; no wallpaper was built.")
        }
        let container = try findContainer()
        let version = activeCollectionsVersion(container: container)
        let screenClass = await MainActor.run { logicalScreenClass() }
        let baseID = 9183

        let staging = fm.temporaryDirectory.appendingPathComponent("poster-video-\(UUID().uuidString)", isDirectory: true)
        let root = staging.appendingPathComponent("videoDescriptor", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        try Data("PRPosterRoleLockScreen".utf8).write(
            to: root.appendingPathComponent("com.apple.posterkit.role.identifier"))
        try Data(String(baseID).utf8).write(
            to: root.appendingPathComponent("com.apple.posterkit.provider.descriptor.identifier"))

        let contents = root
            .appendingPathComponent("versions", isDirectory: true)
            .appendingPathComponent(String(version), isDirectory: true)
            .appendingPathComponent("contents", isDirectory: true)
        try fm.createDirectory(at: contents, withIntermediateDirectories: true)

        let userInfo: [String: Any] = [
            "wallpaperRepresentingFileName": "\(baseID).Custom-\(screenClass).wallpaper",
            "wallpaperRepresentingIdentifier": "9999",
            "posterEnvironmentOverrides": Data("{}".utf8),
        ]
        if let data = try? PropertyListSerialization.data(fromPropertyList: userInfo, format: .xml, options: 0) {
            try data.write(to: contents.appendingPathComponent("com.apple.posterkit.provider.contents.userInfo"))
        }

        let wallName = "\(baseID).Custom-\(screenClass).wallpaper"
        let bgName = "\(baseID).Custom_Background-\(screenClass).ca"
        let flName = "\(baseID).Custom_Floating-\(screenClass).ca"
        let wallDir = contents.appendingPathComponent(wallName, isDirectory: true)
        let bgDir = wallDir.appendingPathComponent(bgName, isDirectory: true)
        let flDir = wallDir.appendingPathComponent(flName, isDirectory: true)
        let assetsDir = bgDir.appendingPathComponent("assets", isDirectory: true)
        try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: flDir, withIntermediateDirectories: true)

        let wallpaperPlist: [String: Any] = [
            "appearanceAware": true,
            "assets": ["lockAndHome": ["default": [
                "backgroundAnimationFileName": bgName,
                "floatingAnimationFileNameKey": flName,
                "identifier": baseID,
                "name": "Video",
                "type": "LayeredAnimation",
            ]]],
            "contentVersion": 2.01,
            "family": "Video",
            "identifier": baseID,
            "logicalScreenClass": screenClass,
            "name": "Video",
            "preferredProminentColor": ["default": "#FFFFFF", "dark": "#000000"],
            "version": version,
        ]
        if let data = try? PropertyListSerialization.data(fromPropertyList: wallpaperPlist, format: .xml, options: 0) {
            try data.write(to: wallDir.appendingPathComponent("Wallpaper.plist"))
        }

        let (transform, naturalSize, frameRate) =
            try await track.load(.preferredTransform, .naturalSize, .nominalFrameRate)
        let size = naturalSize.applying(transform)
        let width = Int(abs(size.width)), height = Int(abs(size.height))
        guard width > 0, height > 0 else {
            throw PosterBoardError.zh("视频尺寸无效，未生成壁纸。", "The video has an invalid size; no wallpaper was built.")
        }
        let totalFrames = max(1, Int(Float(duration) * frameRate))
        let animationDuration = Double(totalFrames) / Double(max(frameRate, 1))

        var caml = """
        <?xml version="1.0" encoding="UTF-8"?>

        <caml xmlns="http://www.apple.com/CoreAnimation/1.0">
        <CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" hidden="0" name="_FLOATING" position="\(width / 2) \(height / 2)">
        <sublayers>
        <CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" name="CALayer1" position="\(width / 2) \(height / 2)">
        <contents type="CGImage" src="assets/0.jpg"/>
        <animations>
        <animation type="CAKeyframeAnimation" calculationMode="linear" keyPath="contents" beginTime="1e-100" duration="\(animationDuration)" removedOnCompletion="0" repeatCount="inf" repeatDuration="0" speed="1" timeOffset="0" autoreverses="0">
        <values>\n
        """

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)])
        reader.add(output)
        guard reader.startReading() else {
            throw PosterBoardError.zh("视频帧读取失败，未生成壁纸。", "Reading video frames failed; no wallpaper was built.")
        }
        let context = CIContext()
        var frameCount = 0
        while let sample = output.copyNextSampleBuffer(),
              let buffer = CMSampleBufferGetImageBuffer(sample) {
            autoreleasepool {
                let ci = CIImage(cvPixelBuffer: buffer).transformed(by: transform)
                guard let cg = context.createCGImage(ci, from: ci.extent),
                      let jpg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.7)
                else { return }
                try? jpg.write(to: assetsDir.appendingPathComponent("\(frameCount).jpg"))
                caml += "\t\t\t<CGImage src=\"assets/\(frameCount).jpg\"/>\n"
                frameCount += 1
            }
        }
        guard frameCount > 0 else {
            throw PosterBoardError.zh("没有提取到任何视频帧，未生成壁纸。", "No video frames could be extracted; no wallpaper was built.")
        }
        log("extracted \(frameCount) frame(s) at \(width)x\(height)")
        caml += """
        </values>
        </animation>
        </animations>
        </CALayer>
        </sublayers>
        \(caStates)
        </CALayer>
        </caml>
        """
        try Data(caml.utf8).write(to: bgDir.appendingPathComponent("main.caml"))
        try Data(assetManifest.utf8).write(to: bgDir.appendingPathComponent("assetManifest.caml"))
        try Data(indexXML(width: width, height: height).utf8)
            .write(to: bgDir.appendingPathComponent("index.xml"))

        let floatingCaml = """
        <?xml version="1.0" encoding="UTF-8"?>

        <caml xmlns="http://www.apple.com/CoreAnimation/1.0">
        <CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" hidden="0" name="_FLOATING" position="\(width / 2) \(height / 2)">
        <sublayers>
        <CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" anchorPoint="0 0" bounds="0 0 0 0" contentsFormat="RGBA8" cornerCurve="circular" name="_CENTER_FLOATING" position="\(width / 2) \(height / 2)"/>
        </sublayers>
        \(caStates)
        </CALayer>
        </caml>
        """
        try Data(floatingCaml.utf8).write(to: flDir.appendingPathComponent("main.caml"))
        try Data(assetManifest.utf8).write(to: flDir.appendingPathComponent("assetManifest.caml"))
        try Data(indexXML(width: width, height: height).utf8)
            .write(to: flDir.appendingPathComponent("index.xml"))

        return try installLocalDescriptor(at: root, label: label, log: log)
    }

    /// Batch-builds video wallpapers from up to five clips in
    /// one pass (line H, GAP-A1). Each clip is built through
    /// the single-video path, so every descriptor keeps the
    /// existing install + hash-tree verification; the batch
    /// stops at the first failure and reports how many landed
    /// before it (already-installed ones stay installed and are
    /// removable from the installed list).
    static func importVideos(from urls: [URL], label: String,
                             ignoreLimit: Bool = false,
                             log: (String) -> Void = { _ in }
    ) async throws -> [String] {
        guard !urls.isEmpty else {
            throw PosterBoardError.zh("没有选中的视频，未生成壁纸。",
                                      "No videos were selected; nothing was built.")
        }
        guard urls.count <= maximumBatchVideos else {
            throw PosterBoardError.zh(
                "一次最多选 \(maximumBatchVideos) 个视频，这次选了 \(urls.count) 个，未生成。",
                "Pick at most \(maximumBatchVideos) videos at once; \(urls.count) were selected, nothing was built.")
        }
        var ids: [String] = []
        for (index, url) in urls.enumerated() {
            do {
                let id = try await importVideo(
                    from: url, label: "\(label) \(index + 1)",
                    ignoreLimit: ignoreLimit, log: log)
                ids.append(id)
            } catch {
                if ids.isEmpty { throw error }
                throw PosterBoardError.zh(
                    "已生成 \(ids.count) 个视频壁纸，第 \(index + 1) 个失败：\(error.localizedDescription)",
                    "Built \(ids.count) video wallpaper(s); number \(index + 1) failed: \(error.localizedDescription)")
            }
        }
        return ids
    }

    // MARK: - Clear Collections

    /// The current system language code, re-applied by
    /// `clearCollections` to make PosterBoard rebuild its
    /// collections (line H, GAP-A1 Clear Collections).
    static func currentLanguage() -> String? {
        UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first
            ?? Locale.preferredLanguages.first
    }

    /// Re-applies the current system language so PosterBoard
    /// rebuilds its wallpaper collections — the recovery for
    /// "file already exists" apply failures and for new
    /// wallpapers not showing up. No wallpaper file is deleted
    /// or overwritten: the only write is the language value
    /// itself, set to the value it already has, so there is
    /// nothing to back up and nothing to restore. Returns false
    /// when the private language utility is unavailable, in
    /// which case the caller tells the user the manual route.
    /// Mechanism follows the upstream GestaltX / Pocket Poster
    /// shape (GPL-3.0); implementation is LilaShift's own.
    static func clearCollections() -> Bool {
        guard let language = currentLanguage(), !language.isEmpty else {
            return false
        }
        if objc_getClass("IPSettingsUtilities") == nil {
            _ = dlopen("/System/Library/PrivateFrameworks/InternationalSupport.framework/InternationalSupport",
                       RTLD_NOW)
        }
        guard let cls = objc_getClass("IPSettingsUtilities") as? NSObject
        else { return false }
        let selector = NSSelectorFromString("setLanguage:")
        guard cls.responds(to: selector) else { return false }
        _ = cls.perform(selector, with: language)
        return true
    }
}
