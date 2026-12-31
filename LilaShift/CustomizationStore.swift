// SPDX-License-Identifier: GPL-3.0-only
// PosterBoard refresh flag (`PBF_RESET_FILE_PROTECTIONS`) follows Gester
// (MIT, sasobhabha, https://github.com/sasobhabha/Gester); no Gester code
// is copied. See Licenses/ThirdPartyNotices.txt.
import Foundation

actor CustomizationStore {
    private let storage: URL
    private let device: String
    private let resolver: (@Sendable (String) throws -> URL)?
    private let fm = FileManager.default
    init(storage: URL, device: String, resolver: (@Sendable (String) throws -> URL)? = nil) {
        self.storage = storage; self.device = device; self.resolver = resolver
    }
    private var wallpapers: URL { storage.appendingPathComponent("Wallpapers", isDirectory: true) }
    private func folder(_ id: UUID) -> URL { wallpapers.appendingPathComponent(id.uuidString, isDirectory: true) }
    private func manifest(_ id: UUID) -> URL { folder(id).appendingPathComponent("Pack.plist") }
    private func log(_ message: String) {
        NotificationCenter.default.post(name: Notification.Name("GestaltX.worse_query.log"), object: nil,
                                        userInfo: ["message": message])
    }
    private func access<T>(_ identifier: String, _ operation: (URL) throws -> T) throws -> T {
        if let resolver { return try operation(resolver(identifier)) }
        #if os(iOS) && !targetEnvironment(simulator)
        guard let path = GXCustomizationAccess.container(for: identifier) else {
            throw CustomizationFailure("The device container could not be located. Read again.")
        }
        let container = URL(fileURLWithPath: path, isDirectory: true)
        // container(for:) returns another app's data container, already
        // proven by a lease and an xattr identity check inside
        // GXCustomizationAccess. It is never under this app's home or
        // group containers, so the old lexical path gate rejected every
        // target; run the operation while holding a fresh lease
        // instead. Our own home directory needs no lease.
        if path == NSHomeDirectory() {
            return try operation(container)
        }
        var outcome: Result<T, Error>!
        guard GXCustomizationAccess.withLease(for: path, { outcome = Result { try operation(container) } }) else {
            throw CustomizationFailure("The device container could not be located. Read again.")
        }
        return try outcome.get()
        #else
        throw CustomizationFailure("Device access is unavailable in the Simulator. Open a plist to explore LilaShift.")
        #endif
    }
    func listWallpapers() throws -> [WallpaperPack] {
        try fm.createDirectory(at: wallpapers, withIntermediateDirectories: true)
        return try fm.contentsOfDirectory(at: wallpapers, includingPropertiesForKeys: nil).compactMap { url in
            guard let id = UUID(uuidString: url.lastPathComponent) else { return nil }
            return try loadPack(id)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private func loadPack(_ id: UUID) throws -> WallpaperPack {
        try decodePack(Data(contentsOf: manifest(id)), id: id)
    }
    private func decodePack(_ data: Data, id: UUID) throws -> WallpaperPack {
        let pack = try PropertyListDecoder().decode(WallpaperPack.self, from: data)
        guard pack.id == id else { throw CustomizationFailure("The archive contains unsafe paths or links.") }
        return pack
    }
    private func savePack(_ pack: WallpaperPack) throws {
        try CustomizationFiles.saveVerified(pack, to: manifest(pack.id))
    }
    private func installationRecordsURL(_ id: UUID) throws -> URL {
        try CustomizationFiles.checked("WallpaperInstallations/\(id.uuidString).plist", in: storage, missing: true)
    }
    private func installationRecords(_ id: UUID) throws -> [Data] {
        let url = try installationRecordsURL(id)
        guard fm.fileExists(atPath: url.path) else { return [] }
        let records = try PropertyListDecoder().decode([Data].self, from: CustomizationFiles.read(url))
        for record in records { _ = try decodePack(record, id: id) }
        return records
    }
    func deleteImportedWallpaper(_ id: UUID) throws {
        let directory = try CustomizationFiles.checked("Wallpapers/\(id.uuidString)", in: storage, missing: true)
        guard fm.fileExists(atPath: directory.path) else { return }
        let data = try CustomizationFiles.read(CustomizationFiles.checked("Pack.plist", in: directory))
        let pack = try decodePack(data, id: id)
        if !pack.installations.isEmpty || pack.installedDevice != nil || pack.applyPhase != nil {
            var records = try installationRecords(id)
            if !records.contains(data) {
                // Keep complete manifests, including unknown fields and interrupted installations.
                // Multiple snapshots retain ownership if a share receipt reimports the same UUID.
                records.append(data)
                try CustomizationFiles.saveVerified(records, to: installationRecordsURL(id))
            }
        }
        try fm.removeItem(at: directory)
        log("Wallpapers: deleted the imported pack; applied wallpapers and installation records were kept.")
    }
    func importWallpaper(_ source: URL, id: UUID = UUID()) throws -> [WallpaperPack] {
        // Retrying a durable share receipt after interruption must not duplicate
        // an already imported pack. The library is only published when complete.
        if fm.fileExists(atPath: manifest(id).path) { _ = try loadPack(id); return try listWallpapers() }
        let temporary = fm.temporaryDirectory.appendingPathComponent("GX-Wallpaper-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: temporary) }
        try CustomizationArchive.extract(source, into: temporary)
        let descriptors = try WallpaperPackages.descriptors(in: temporary)
        let destination = folder(id)
        try fm.createDirectory(at: wallpapers, withIntermediateDirectories: true)
        let staging = wallpapers.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        var saved = false
        defer { if !saved { try? fm.removeItem(at: staging) } }
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        var pack = WallpaperPack(id: id, name: source.deletingPathExtension().lastPathComponent, descriptors: [])
        for (sourceFolder, provider) in descriptors {
            let name = UUID().uuidString
            let target = staging.appendingPathComponent(name)
            try fm.copyItem(at: sourceFolder, to: target)
            if provider != .mercury { try WallpaperPackages.randomize(target) }
            let files = try CustomizationFiles.tree(target)
            guard !files.isEmpty else { throw CustomizationFailure("This pack contains no compatible wallpapers.") }
            pack.descriptors.append(.init(folder: name, provider: provider))
            if pack.preview == nil, let image = try CustomizationImages.thumbnail(in: target) {
                try image.write(to: staging.appendingPathComponent("Preview.png"), options: .atomic)
                pack.preview = "Preview.png"
            }
        }
        try CustomizationFiles.saveVerified(pack, to: staging.appendingPathComponent("Pack.plist"))
        try fm.moveItem(at: staging, to: destination); saved = true
        log("Wallpapers: imported \(pack.descriptors.count) descriptor(s).")
        return try listWallpapers()
    }
    func wallpaperPreview(_ id: UUID) throws -> Data? {
        guard let name = try loadPack(id).preview else { return nil }
        let data = try CustomizationFiles.read(CustomizationFiles.checked(name, in: folder(id)))
        return DisplayThumbnail.bytes(data)
    }
    /// The largest real image file inside the pack's descriptor folders, by
    /// magic-byte signature (PNG, JPEG, HEIC/HEIF). This only reads the pack
    /// from LilaShift storage; it never touches the system wallpaper.
    func wallpaperImageData(_ id: UUID) throws -> Data {
        let pack = try loadPack(id)
        var best: (url: URL, size: Int)?
        for descriptor in pack.descriptors {
            let directory = folder(id).appendingPathComponent(descriptor.folder)
            guard fm.fileExists(atPath: directory.path) else { continue }
            let folderURL = try CustomizationFiles.checked(descriptor.folder, in: folder(id))
            guard let iterator = fm.enumerator(at: folderURL, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey], options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in iterator {
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                      values.isRegularFile == true, values.isSymbolicLink != true,
                      let size = values.fileSize, size > 0, size <= CustomizationFiles.maximumFile,
                      CustomizationImages.isImageFile(url) else { continue }
                if best == nil || size > best!.size { best = (url, size) }
            }
        }
        guard let best else { throw CustomizationFailure("This pack contains no compatible wallpapers.") }
        return try CustomizationFiles.read(best.url)
    }
    private func stageURL(_ relative: String, root: URL) throws -> URL {
        let target = try installationURL(relative, root: root)
        return target.deletingLastPathComponent().appendingPathComponent(".GestaltX-stage-\(target.lastPathComponent)")
    }
    private func installationURL(_ relative: String, root: URL) throws -> URL {
        let pieces = relative.split(separator: "/").map(String.init)
        guard pieces.count == 8, Array(pieces[0...2]) == ["Library", "Application Support", "PRBPosterExtensionDataStore"],
              Int(pieces[3]) != nil, pieces[4] == "Extensions", pieces[6] == "descriptors",
              WallpaperProvider.collections.identifiers.contains(pieces[5]) || WallpaperProvider.mercury.identifiers.contains(pieces[5]) || WallpaperProvider.video.identifiers.contains(pieces[5]),
              UUID(uuidString: pieces[7]) != nil else { throw CustomizationFailure("The archive contains unsafe paths or links.") }
        return try CustomizationFiles.checked(relative, in: root, missing: true)
    }
    /// Tracked files whose current bytes no longer match the record.
    /// Extra files added after installation are not "changed": undo
    /// preserves them. Missing tracked files are already gone and do
    /// not block undoing the rest.
    private func changedTrackedFiles(_ entry: WallpaperInstallation, at url: URL) throws -> Bool {
        let actual = try CustomizationFiles.tree(url)
        return actual.contains { entry.files[$0.key] != nil && entry.files[$0.key] != $0.value }
    }
    private func removeInstallation(_ entry: WallpaperInstallation, root: URL) throws {
        for url in [try installationURL(entry.relative, root: root), try stageURL(entry.relative, root: root)] {
            guard fm.fileExists(atPath: url.path) else { continue }
            let actual = try CustomizationFiles.tree(url)
            guard !actual.contains(where: { entry.files[$0.key] != nil && entry.files[$0.key] != $0.value }) else {
                throw CustomizationFailure("This wallpaper was changed outside LilaShift. It was not removed.")
            }
            let extras = Set(actual.keys).subtracting(entry.files.keys)
            if extras.isEmpty {
                try fm.removeItem(at: url)
            } else {
                // Content added after installation stays: remove only
                // the tracked files, then prune directories that the
                // removal left empty (deepest first), never a folder
                // still holding preserved content.
                for relative in entry.files.keys where actual[relative] != nil {
                    try fm.removeItem(at: url.appendingPathComponent(relative))
                }
                // Every ancestor of a tracked file, not only its
                // immediate folder: removing sub/deep/file must not
                // leave an empty sub/ behind.
                var directories = Set<String>()
                for relative in entry.files.keys {
                    var parent = (relative as NSString).deletingLastPathComponent
                    while !parent.isEmpty {
                        directories.insert(parent)
                        parent = (parent as NSString).deletingLastPathComponent
                    }
                }
                while let deepest = directories.max(by: { $0.count < $1.count }) {
                    directories.remove(deepest)
                    let directory = url.appendingPathComponent(deepest)
                    if (try? fm.contentsOfDirectory(atPath: directory.path))?.isEmpty == true {
                        try? fm.removeItem(at: directory)
                    }
                }
                if (try? fm.contentsOfDirectory(atPath: url.path))?.isEmpty == true {
                    try? fm.removeItem(at: url)
                }
            }
        }
    }
    /// Apply, or resume an interrupted apply. The full plan (every
    /// descriptor/provider entry, with its source folder) is
    /// persisted before the first file moves, so a crash, kill or
    /// disk-full at any point leaves a state a restart can classify
    /// and either continue, verify, or undo. An already-applied pack
    /// is a truthful no-op, never a second install.
    func applyWallpaper(_ id: UUID) throws -> [WallpaperPack] {
        var pack = try loadPack(id)
        if pack.installations.isEmpty {
            // Same UUID reimported after its import was deleted:
            // archived records may already track an installation.
            // Adopt them instead of planning a second copy beside
            // the tracked one.
            let merged = try mergedPack(id, requireDevice: false).merged
            if !merged.installations.isEmpty {
                pack.installations = merged.installations
                pack.expectedInstallations = merged.expectedInstallations
                pack.applyPhase = merged.applyPhase
                pack.installedDevice = merged.installedDevice
                try savePack(pack)
            }
        }
        switch pack.installState {
        case .applied:
            return try listWallpapers()
        case .notStarted:
            break
        case .applying, .partiallyApplied, .needsRecovery:
            guard pack.installedDevice == nil || pack.installedDevice == device else {
                throw CustomizationFailure(chinese: "这份壁纸记录属于另一台设备，未继续应用。",
                                           english: "This wallpaper record belongs to another device. It was not applied further.")
            }
        }
        pack.installedDevice = device
        try access("com.apple.PosterBoard") { root in
            if pack.installations.isEmpty {
                // Plan first: resolve every destination and persist
                // the whole plan before touching the device.
                var plan: [WallpaperInstallation] = []
                for descriptor in pack.descriptors {
                    guard UUID(uuidString: descriptor.folder) != nil else { throw CustomizationFailure("The archive contains unsafe paths or links.") }
                    let source = try CustomizationFiles.checked(descriptor.folder, in: folder(id))
                    let hashes = try CustomizationFiles.tree(source)
                    guard !hashes.isEmpty else { throw CustomizationFailure("This pack contains no compatible wallpapers.") }
                    for providerPath in try WallpaperPackages.providerPaths(in: root, provider: descriptor.provider) {
                        let relative = providerPath + "/" + UUID().uuidString
                        let target = try installationURL(relative, root: root)
                        let stage = try stageURL(relative, root: root)
                        guard !fm.fileExists(atPath: target.path), !fm.fileExists(atPath: stage.path) else {
                            throw CustomizationFailure("The files changed. Read again before applying.")
                        }
                        plan.append(.init(relative: relative, files: hashes,
                                          descriptorFolder: descriptor.folder))
                    }
                }
                guard !plan.isEmpty else { throw CustomizationFailure("This pack contains no compatible wallpapers.") }
                pack.installations = plan
                pack.expectedInstallations = plan.count
                pack.applyPhase = WallpaperApplyState.applying.rawValue
                try savePack(pack)
            }
            do {
                for index in pack.installations.indices where !pack.installations[index].committed {
                    try installEntry(&pack.installations[index], packID: id, root: root)
                    try savePack(pack)
                }
                // Re-verify committed entries too: resuming must not
                // declare success over files that vanished or changed
                // while the apply was interrupted.
                for entry in pack.installations {
                    let target = try installationURL(entry.relative, root: root)
                    let changed = try changedTrackedFiles(entry, at: target)
                    let intact = fm.fileExists(atPath: target.path)
                        && !changed
                        && entry.files.keys.allSatisfy { fm.fileExists(atPath: target.appendingPathComponent($0).path) }
                    guard intact
                    else {
                        pack.applyPhase = WallpaperApplyState.needsRecovery.rawValue
                        try savePack(pack)
                        throw CustomizationFailure(
                            chinese: "已安装的壁纸文件缺失或已被修改，未宣告应用成功。请先核验，或撤销后重新应用。",
                            english: "Installed wallpaper files are missing or were changed, so this was not reported as applied. Verify first, or undo and apply again.")
                    }
                }
                do {
                    try refreshPosterBoard(root)
                } catch {
                    // Files landed; only the gallery refresh is
                    // unconfirmed. Keep the installation recoverable
                    // (continue retries the refresh) instead of
                    // rolling back or claiming success.
                    pack.applyPhase = WallpaperApplyState.needsRecovery.rawValue
                    try savePack(pack)
                    throw CustomizationFailure(
                        chinese: "壁纸文件已安装，但壁纸画廊刷新未确认。可点“继续完成”重试刷新，或撤销已应用内容。",
                        english: "Wallpaper files are installed, but the gallery refresh was not confirmed. Continue to retry the refresh, or undo the installation.")
                }
                pack.applyPhase = WallpaperApplyState.applied.rawValue
                pack.expectedInstallations = pack.installations.count
                try savePack(pack)
            } catch let failure as CustomizationFailure
                where failure.key.contains("not reported as applied")
                    || failure.key.contains("gallery refresh was not confirmed") {
                throw failure
            } catch {
                // A handled failure rolls back only what this pack
                // still owns; anything that cannot be removed stays
                // recorded as needing recovery, with its plan intact.
                let originalError = error
                var remaining: [WallpaperInstallation] = []
                for entry in pack.installations {
                    do { try removeInstallation(entry, root: root) } catch { remaining.append(entry) }
                }
                pack.installations = remaining
                if remaining.isEmpty {
                    pack.expectedInstallations = nil
                    pack.applyPhase = nil
                    pack.installedDevice = nil
                    try savePack(pack)
                    throw originalError
                }
                pack.applyPhase = WallpaperApplyState.needsRecovery.rawValue
                try savePack(pack)
                throw CustomizationFailure(
                    chinese: "应用未完成，部分文件未能回滚。记录已保留，可核验、继续完成或撤销。",
                    english: "Applying did not finish and some files could not be rolled back. The record was kept; verify, continue, or undo.")
            }
        }
        log("Wallpapers: installed and verified \(pack.installations.count) descriptor folder(s).")
        return try listWallpapers()
    }

    /// Land one planned entry: adopt an already-complete target or
    /// stage left by an interrupted run, otherwise copy from the
    /// pack's descriptor folder. A target/stage whose tracked files
    /// were changed by someone else is a conflict, never overwritten.
    private func installEntry(_ entry: inout WallpaperInstallation, packID: UUID, root: URL) throws {
        let target = try installationURL(entry.relative, root: root)
        let stage = try stageURL(entry.relative, root: root)
        func complete(_ url: URL) throws -> Bool {
            guard fm.fileExists(atPath: url.path) else { return false }
            let actual = try CustomizationFiles.tree(url)
            if actual.contains(where: { entry.files[$0.key] != nil && entry.files[$0.key] != $0.value }) {
                throw CustomizationFailure(
                    chinese: "目标位置已有被修改过的文件，未覆盖。请先核验，或撤销后重新应用。",
                    english: "The destination already holds changed files and was not overwritten. Verify first, or undo and apply again.")
            }
            return entry.files.keys.allSatisfy { actual[$0] == entry.files[$0] }
        }
        if try complete(target) { entry.committed = true; return }
        if fm.fileExists(atPath: target.path) {
            // Partial target with only tracked content: it is our own
            // interrupted move only if nothing extra is present.
            let actual = try CustomizationFiles.tree(target)
            guard Set(actual.keys).isSubset(of: entry.files.keys) else {
                throw CustomizationFailure(
                    chinese: "目标位置已有其他内容，未覆盖。请先核验，或撤销后重新应用。",
                    english: "The destination already holds other content and was not overwritten. Verify first, or undo and apply again.")
            }
            try fm.removeItem(at: target)
        }
        if try complete(stage) {
            try fm.moveItem(at: stage, to: target)
            entry.committed = true
            return
        }
        if fm.fileExists(atPath: stage.path) {
            // Partial stage copy: discard only our own tracked subset.
            let actual = try CustomizationFiles.tree(stage)
            guard Set(actual.keys).isSubset(of: entry.files.keys) else {
                throw CustomizationFailure(
                    chinese: "暂存位置已有其他内容，未覆盖。请先核验，或撤销后重新应用。",
                    english: "The staging location already holds other content and was not overwritten. Verify first, or undo and apply again.")
            }
            try fm.removeItem(at: stage)
        }
        guard let descriptorFolder = entry.descriptorFolder,
              UUID(uuidString: descriptorFolder) != nil else {
            throw CustomizationFailure(
                chinese: "这是旧版记录，没有可继续复制的来源映射。只能核验现状，或撤销后重新应用。",
                english: "This is a legacy record with no source mapping to continue from. Verify it, or undo and apply again.")
        }
        let source = try CustomizationFiles.checked(descriptorFolder, in: folder(packID))
        guard try CustomizationFiles.tree(source) == entry.files else {
            throw CustomizationFailure(
                chinese: "导入包内容与应用计划不一致，未继续复制。请重新导入后再应用。",
                english: "The imported pack no longer matches the apply plan. Nothing more was copied; re-import, then apply.")
        }
        try fm.copyItem(at: source, to: stage)
        guard try CustomizationFiles.tree(stage) == entry.files else {
            throw CustomizationFailure("The files changed. Read again before applying.")
        }
        try fm.moveItem(at: stage, to: target)
        guard try CustomizationFiles.tree(target) == entry.files else {
            throw CustomizationFailure("The files changed. Read again before applying.")
        }
        entry.committed = true
    }

    private func refreshPosterBoard(_ root: URL) throws {
        let path = "Library/Preferences/com.apple.PosterBoard.unprotectedUserDefaults.plist"
        let url = try CustomizationFiles.checked(path, in: root, missing: true)
        var values: [String: Any] = [:]
        var before = CustomizationOriginal(data: nil)
        if fm.fileExists(atPath: url.path) {
            let data = try CustomizationFiles.read(url)
            guard let dictionary = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                throw CustomizationFailure("The files changed. Read again before applying.")
            }
            values = dictionary; before = .init(data: data)
        }
        // Gester's refresh flag, merged into existing preferences instead of replacing them.
        values["PBF_RESET_FILE_PROTECTIONS"] = true
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        let writer = CustomizationFileTransaction(root: root, storage: storage.appendingPathComponent("PosterBoardDefaults"), device: device)
        try writer.replace([path: data], expected: [path: before])
    }
    /// Merged view of a pack across its import and any archived
    /// installation records (same UUID reimported, import deleted).
    private func mergedPack(_ id: UUID, requireDevice: Bool = true) throws -> (imported: WallpaperPack?, merged: WallpaperPack) {
        let directory = try CustomizationFiles.checked("Wallpapers/\(id.uuidString)", in: storage, missing: true)
        let imported = fm.fileExists(atPath: directory.path) ? try loadPack(id) : nil
        var packs = try installationRecords(id).map { try decodePack($0, id: id) }
        if let imported { packs.append(imported) }
        guard var merged = packs.last else { throw CocoaError(.fileReadNoSuchFile) }
        var installations: [WallpaperInstallation] = []
        for pack in packs where !pack.installations.isEmpty {
            // Verification is read-only and may inspect another
            // device's record; undo/apply may not act on it.
            guard !requireDevice || pack.installedDevice == device else { throw CustomizationFailure("The files changed. Read again before applying.") }
            for entry in pack.installations {
                if let index = installations.firstIndex(where: { $0.relative == entry.relative }) {
                    guard installations[index].files == entry.files else {
                        throw CustomizationFailure("This wallpaper was changed outside LilaShift. It was not removed.")
                    }
                    installations[index].committed = installations[index].committed || entry.committed
                    if installations[index].descriptorFolder == nil {
                        installations[index].descriptorFolder = entry.descriptorFolder
                    }
                } else {
                    installations.append(entry)
                }
            }
        }
        merged.installations = installations
        if merged.expectedInstallations == nil {
            merged.expectedInstallations = packs.compactMap(\.expectedInstallations).max()
        }
        // A same-UUID reimport starts with no device or phase of
        // its own; the archived record's values describe the
        // installations being merged in.
        if merged.installedDevice == nil {
            merged.installedDevice = packs.first { !$0.installations.isEmpty }?.installedDevice
        }
        if merged.applyPhase == nil, !installations.isEmpty {
            merged.applyPhase = packs.last { !$0.installations.isEmpty }?.applyPhase
        }
        if installations.contains(where: { !$0.committed }),
           merged.applyPhase == WallpaperApplyState.applied.rawValue {
            merged.applyPhase = WallpaperApplyState.applying.rawValue
        }
        return (imported, merged)
    }

    /// Re-verify recorded installations against the device without
    /// changing wallpaper files. A mismatch persists needsRecovery
    /// on the imported pack so the list stops claiming success;
    /// records-only packs are reported without rewriting their
    /// archived manifests.
    func verifyWallpaper(_ id: UUID) throws -> WallpaperVerification {
        let (imported, merged) = try mergedPack(id, requireDevice: false)
        var verified = 0, missing = 0, changed = 0
        if !merged.installations.isEmpty {
            try access("com.apple.PosterBoard") { root in
                for entry in merged.installations {
                    let target = try installationURL(entry.relative, root: root)
                    let stage = try stageURL(entry.relative, root: root)
                    let url = fm.fileExists(atPath: target.path) ? target
                        : (fm.fileExists(atPath: stage.path) ? stage : nil)
                    guard let url else { missing += 1; continue }
                    do {
                        let actual = try CustomizationFiles.tree(url)
                        let trackedChanged = actual.contains {
                            entry.files[$0.key] != nil && entry.files[$0.key] != $0.value
                        }
                        let trackedMissing = entry.files.keys.contains { actual[$0] == nil }
                        if trackedChanged { changed += 1 }
                        else if trackedMissing { missing += 1 }
                        else { verified += 1 }
                    } catch { changed += 1 }
                }
            }
        }
        var pack = merged
        if missing > 0 || changed > 0 {
            pack.applyPhase = WallpaperApplyState.needsRecovery.rawValue
            if var imported {
                imported.applyPhase = pack.applyPhase
                try savePack(imported)
            }
        }
        return WallpaperVerification(pack: pack, verified: verified, missing: missing, changed: changed)
    }

    /// Undo this pack's tracked installations (applied, partial or
    /// interrupted) while keeping the imported pack, so it can be
    /// applied again. Content added after installation is preserved;
    /// tracked files changed by someone else block the undo.
    func revertWallpaper(_ id: UUID) throws -> [WallpaperPack] {
        let (imported, merged) = try mergedPack(id)
        if !merged.installations.isEmpty {
            try access("com.apple.PosterBoard") { root in
                // Validate every tracked folder before deleting the
                // first one, so a refusal removes nothing.
                for entry in merged.installations {
                    for url in [try installationURL(entry.relative, root: root),
                                try stageURL(entry.relative, root: root)]
                    where fm.fileExists(atPath: url.path) {
                        if try changedTrackedFiles(entry, at: url) {
                            throw CustomizationFailure("This wallpaper was changed outside LilaShift. It was not removed.")
                        }
                    }
                }
                for entry in merged.installations { try removeInstallation(entry, root: root) }
            }
        }
        if var pack = imported {
            pack.installations = []
            pack.expectedInstallations = nil
            pack.applyPhase = nil
            pack.installedDevice = nil
            try savePack(pack)
        }
        let recordsURL = try installationRecordsURL(id)
        if fm.fileExists(atPath: recordsURL.path) { try fm.removeItem(at: recordsURL) }
        log("Wallpapers: undid only this pack's tracked additions; the imported pack was kept.")
        return try listWallpapers()
    }

    /// Remove the tracked installations and the imported pack.
    func removeWallpaper(_ id: UUID) throws -> [WallpaperPack] {
        _ = try revertWallpaper(id)
        let directory = try CustomizationFiles.checked("Wallpapers/\(id.uuidString)", in: storage, missing: true)
        if fm.fileExists(atPath: directory.path) { try fm.removeItem(at: directory) }
        log("Wallpapers: removed only this pack's tracked additions.")
        return try listWallpapers()
    }

    /// Installation history whose imported pack was deleted. These
    /// records stay manageable — verify, undo, or (once nothing is
    /// installed) delete — instead of becoming invisible orphans.
    func installationHistory() throws -> [WallpaperPack] {
        let directory = try CustomizationFiles.checked("WallpaperInstallations", in: storage, missing: true)
        guard fm.fileExists(atPath: directory.path) else { return [] }
        var history: [WallpaperPack] = []
        for url in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            guard url.pathExtension == "plist",
                  let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  url.lastPathComponent == "\(id.uuidString).plist" else { continue }
            let importDirectory = try CustomizationFiles.checked(
                "Wallpapers/\(id.uuidString)", in: storage, missing: true)
            guard !fm.fileExists(atPath: importDirectory.path) else { continue }
            // A record for another device is listed (it is the
            // user's history) even though undo will refuse it here.
            let records = try installationRecords(id).map { try decodePack($0, id: id) }
            guard var merged = records.last else { continue }
            var installations: [WallpaperInstallation] = []
            for record in records {
                for entry in record.installations {
                    if let index = installations.firstIndex(where: { $0.relative == entry.relative }) {
                        installations[index].committed = installations[index].committed || entry.committed
                    } else { installations.append(entry) }
                }
            }
            merged.installations = installations
            if merged.expectedInstallations == nil {
                merged.expectedInstallations = records.compactMap(\.expectedInstallations).max()
            }
            history.append(merged)
        }
        return history.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Delete an archived history record. Refused while it still
    /// tracks installations: deleting the record first would orphan
    /// applied wallpapers with no way to undo them.
    func deleteInstallationHistory(_ id: UUID) throws {
        let records = try installationRecords(id).map { try decodePack($0, id: id) }
        guard !records.isEmpty else { return }
        guard records.allSatisfy({ $0.installations.isEmpty }) else {
            throw CustomizationFailure(
                chinese: "这份历史记录仍跟踪已安装的壁纸，不能直接删除。请先撤销已应用内容。",
                english: "This history record still tracks installed wallpapers and cannot be deleted yet. Undo the installation first.")
        }
        let recordsURL = try installationRecordsURL(id)
        if fm.fileExists(atPath: recordsURL.path) { try fm.removeItem(at: recordsURL) }
        log("Wallpapers: deleted an empty installation history record.")
    }
}
