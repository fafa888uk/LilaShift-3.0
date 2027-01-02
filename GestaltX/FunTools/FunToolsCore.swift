// SPDX-License-Identifier: GPL-3.0-only
// Fun Tools (2026-12-19): nine original tools on Home's 新功能
// section. Everything reuses an existing channel — hotd0g
// (Facet), PlistStore preference writes with per-key snapshots,
// CacheAnalyzer's protection rules, AppSoundCodec validation and
// ZIPFoundation archives. Nothing here adds a new escape, and a
// tool that cannot really write says so instead of pretending:
// every write is preceded by a backup, verified by read-back,
// and deletions only ever touch paths this module enumerated,
// after an explicit confirmation in the UI.
import CryptoKit
import Foundation
import ZIPFoundation

enum FunToolsError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): return text }
    }
    static func zh(_ chinese: String, _ english: String) -> FunToolsError {
        .message(LilaCopy.localized(chinese, english))
    }
}

/// Shared feedback for every file-picker entry (58000038 P1):
/// a picker failure, a permission refusal, a wrong format, an
/// iCloud placeholder that is not downloaded yet, a temporary
/// grant that has already expired and a multi-selection conflict
/// must each say so in words. Cancellation is a normal exit and
/// produces no message. Nothing here reads file contents.
enum PickedFileFeedback {
    static func isCancellation(_ error: Error) -> Bool {
        let ns = error as NSError
        return ns.domain == NSCocoaErrorDomain && ns.code == NSUserCancelledError
    }

    /// Message for a `.failure` picker result, or nil when the
    /// user simply cancelled.
    static func failureMessage(_ error: Error, chineseAction: String,
                               englishAction: String) -> String? {
        guard !isCancellation(error) else { return nil }
        return LilaCopy.localized(
            "\(chineseAction)失败：\(describe(error))。请重新选择文件再试。",
            "\(englishAction) failed: \(describe(error)). Pick the file again and retry.")
    }

    /// Message when a single-file entry receives zero or several
    /// files, or nil for exactly one.
    static func singleSelectionMessage(count: Int, chineseAction: String,
                                       englishAction: String) -> String? {
        guard count != 1 else { return nil }
        if count == 0 {
            return LilaCopy.localized(
                "\(chineseAction)：没有收到所选文件，授权可能已失效，请重新选择。",
                "\(englishAction): no file was received; the grant may have expired. Pick it again.")
        }
        return LilaCopy.localized(
            "\(chineseAction)一次只能处理一个文件，这次选了 \(count) 个，未处理任何文件，请只选一个再试。",
            "\(englishAction) handles one file at a time; \(count) were picked and none was processed. Pick just one.")
    }

    /// Pre-flight check of a picked URL before any processing:
    /// existence (temporary grant still alive), file-vs-folder,
    /// extension allowlist, empty file and iCloud download state.
    /// Returns a user-facing message, or nil when usable.
    static func validate(_ url: URL, chineseAction: String, englishAction: String,
                         allowedExtensions: Set<String>? = nil,
                         expectsDirectory: Bool = false,
                         allowsEmpty: Bool = false) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return LilaCopy.localized(
                "\(chineseAction)：「\(name)」已无法访问，临时授权可能已失效或文件已被移动/删除，请重新选择。",
                "\(englishAction): \"\(name)\" is no longer reachable; the temporary grant may have expired or the file moved. Pick it again.")
        }
        if expectsDirectory, !isDirectory.boolValue {
            return LilaCopy.localized(
                "\(chineseAction)：「\(name)」不是文件夹，请选择一个文件夹。",
                "\(englishAction): \"\(name)\" is not a folder. Pick a folder.")
        }
        if !expectsDirectory, isDirectory.boolValue {
            return LilaCopy.localized(
                "\(chineseAction)：「\(name)」是文件夹，这里需要选择单个文件。",
                "\(englishAction): \"\(name)\" is a folder; a single file is needed here.")
        }
        if let allowedExtensions {
            let ext = url.pathExtension.lowercased()
            guard allowedExtensions.contains(ext) else {
                let wanted = allowedExtensions.sorted().map { ".\($0)" }.joined(separator: " / ")
                return LilaCopy.localized(
                    "\(chineseAction)：「\(name)」格式不支持（\(ext.isEmpty ? "无扩展名" : ".\(ext)")），只支持 \(wanted)。",
                    "\(englishAction): \"\(name)\" has an unsupported format (\(ext.isEmpty ? "no extension" : ".\(ext)")); only \(wanted) is supported.")
            }
        }
        if let values = try? url.resourceValues(forKeys: [
            .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
            .ubiquitousItemIsDownloadingKey, .fileSizeKey]) {
            if values.isUbiquitousItem == true,
               values.ubiquitousItemDownloadingStatus == .notDownloaded {
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                return LilaCopy.localized(
                    "\(chineseAction)：「\(name)」还在 iCloud 中未下载到本机，已请求下载；下载完成后重新选择该文件。",
                    "\(englishAction): \"\(name)\" is still in iCloud and not downloaded; a download was requested. Pick it again once it finishes.")
            }
            if values.isUbiquitousItem == true,
               values.ubiquitousItemIsDownloading == true {
                return LilaCopy.localized(
                    "\(chineseAction)：「\(name)」正在从 iCloud 下载，完成后重新选择该文件。",
                    "\(englishAction): \"\(name)\" is downloading from iCloud. Pick it again once it finishes.")
            }
            if !expectsDirectory, !allowsEmpty, values.fileSize == 0 {
                return LilaCopy.localized(
                    "\(chineseAction)：「\(name)」是空文件（0 字节），无法处理，请确认文件完整后重新选择。",
                    "\(englishAction): \"\(name)\" is empty (0 bytes) and cannot be processed. Check the file and pick it again.")
            }
        }
        if !scoped, !FileManager.default.isReadableFile(atPath: url.path) {
            return LilaCopy.localized(
                "\(chineseAction)：没有读取「\(name)」的权限，临时授权可能已失效，请重新选择该文件授权。",
                "\(englishAction): no permission to read \"\(name)\"; the temporary grant may have expired. Pick the file again to re-grant access.")
        }
        return nil
    }

    /// Classify a thrown read/copy error into an actionable
    /// sentence; unrecognised errors keep their own description.
    static func describe(_ error: Error) -> String {
        if let fun = error as? FunToolsError, let text = fun.errorDescription {
            return text
        }
        let ns = error as NSError
        let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError
        let codes = [(ns.domain, ns.code),
                     (underlying?.domain ?? "", underlying?.code ?? 0)]
        for (domain, code) in codes {
            if domain == NSCocoaErrorDomain {
                switch code {
                case NSUserCancelledError:
                    return LilaCopy.localized("已取消", "cancelled")
                case NSFileReadNoPermissionError, NSFileWriteNoPermissionError:
                    return LilaCopy.localized(
                        "没有访问权限，临时授权可能已失效，请重新选择文件授权",
                        "no access permission; the temporary grant may have expired — pick the file again")
                case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
                    return LilaCopy.localized(
                        "文件已不存在或临时授权已失效，请重新选择",
                        "the file no longer exists or the temporary grant expired — pick it again")
                case NSFileReadCorruptFileError, NSFileReadInapplicableStringEncodingError:
                    return LilaCopy.localized(
                        "文件内容损坏或格式无法识别",
                        "the file is corrupt or its format is not recognised")
                case NSFileWriteOutOfSpaceError:
                    return LilaCopy.localized("可用空间不足", "not enough free space")
                default:
                    break
                }
            }
            if domain == NSPOSIXErrorDomain {
                switch code {
                case Int(EPERM), Int(EACCES):
                    return LilaCopy.localized(
                        "没有访问权限，临时授权可能已失效，请重新选择文件授权",
                        "no access permission; the temporary grant may have expired — pick the file again")
                case Int(ENOENT):
                    return LilaCopy.localized(
                        "文件已不存在或临时授权已失效，请重新选择",
                        "the file no longer exists or the temporary grant expired — pick it again")
                case Int(ENOSPC):
                    return LilaCopy.localized("可用空间不足", "not enough free space")
                default:
                    break
                }
            }
        }
        return error.localizedDescription
    }
}

enum FunToolsPaths {
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var backups: URL { documents.appendingPathComponent("FunToolsBackups", isDirectory: true) }
    static var shareFolder: URL { documents.appendingPathComponent("WiFiShare", isDirectory: true) }
    static var migrationFolder: URL { documents.appendingPathComponent("AppMigration", isDirectory: true) }
    static func ensure(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    /// Reads a user-picked file (security-scoped) for the views,
    /// which never touch the file system directly.
    static func readPicked(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw FunToolsError.message(PickedFileFeedback.describe(error))
        }
    }
    /// Copies a picked file into the Wi-Fi share folder.
    static func addToShareFolder(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try ensure(shareFolder)
        var target = shareFolder.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: target.path) {
            target = shareFolder.appendingPathComponent(
                "\(Int(Date().timeIntervalSince1970))-\(url.lastPathComponent)")
        }
        do {
            try FileManager.default.copyItem(at: url, to: target)
        } catch {
            throw FunToolsError.message(PickedFileFeedback.describe(error))
        }
        return target.lastPathComponent
    }
    static func deleteShared(_ name: String) throws {
        guard !name.contains("/"), !name.contains("..") else {
            throw FunToolsError.zh("文件名无效。", "Invalid file name.")
        }
        try FileManager.default.removeItem(
            at: shareFolder.appendingPathComponent(name))
    }
    /// Restores a picked migration archive (copied locally first).
    static func restorePickedArchive(_ url: URL, into container: FunContainer) throws -> Int {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let local = FileManager.default.temporaryDirectory
            .appendingPathComponent("migration-\(UUID().uuidString).zip")
        do {
            try FileManager.default.copyItem(at: url, to: local)
        } catch {
            throw FunToolsError.message(PickedFileFeedback.describe(error))
        }
        defer { try? FileManager.default.removeItem(at: local) }
        return try FunMigration.restore(local, into: container)
    }
    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}

// MARK: - App containers (hotd0g)

struct FunContainer: Identifiable, Equatable, Sendable {
    let bundleID: String
    let path: String
    /// True for LilaShift's own container, which is always
    /// listable (plain sandbox access) even when the cross-app
    /// channel cannot enumerate anything else.
    var isOwn: Bool = false
    var id: String { path }
    var shortID: String { String(path.split(separator: "/").last ?? "") }
}

struct FunFileEntry: Identifiable, Equatable, Sendable {
    let relativePath: String
    let size: Int64
    var id: String { relativePath }
}

/// The outcome of one container enumeration, with the failure
/// kept separate from the result. The old `list()` collapsed
/// three different failures — the root could not be listed at
/// all, the root listed but no container metadata could be
/// read, and the grant itself was refused — into one generic
/// "needs a token" sentence, so a device where the channel
/// reached the root but not the metadata looked identical to
/// one where nothing worked (60000007 device reports: the
/// manager showed 0 containers behind the generic text).
struct FunContainerScan: Sendable {
    var containers: [FunContainer]
    /// User-facing failure detail when enumeration could not
    /// produce a complete list; nil when it did. Set even when
    /// some containers were found (partial coverage).
    var problem: String?
    /// Entries the root listing returned (0 when the root
    /// itself was unreadable).
    var listedEntries: Int
    /// Inventory entries that carried an identifier but no
    /// locatable container (60000010, fix 6). The W6 cross-app
    /// browser counts the same skips and names them on its
    /// page; the scan used to drop them silently, so a device
    /// whose inventory was half-built looked identical to one
    /// with nothing installed.
    var skippedNoContainer: Int = 0
}

enum FunContainers {
    static let root = "/private/var/mobile/Containers/Data/Application"
    static let maxScanEntries = 20_000
    /// Cap on per-container lease identification attempts for
    /// root entries LaunchServices did not map. The LS inventory
    /// normally covers every installed app, so the residual set
    /// is small; the cap only guards a pathological device where
    /// LS withheld everything and hundreds of leases would stall
    /// the scan.
    static let maxResidualIdentifications = 512

    /// Step 1 of the scan as a pure tally, so the counting is
    /// unit-testable: every installed inventory entry with an
    /// identifier is accounted for — it either lands in the
    /// container list or in the skipped count, never in neither
    /// (60000010, fix 6, the W6 browser's discipline).
    static func tallyInventory(_ apps: [[String: Any]],
                               ownBundleID: String?)
        -> (containers: [FunContainer], skippedNoContainer: Int) {
        var containers: [FunContainer] = []
        var skipped = 0
        for app in apps {
            guard let bundleID = app["identifier"] as? String,
                  !bundleID.isEmpty else { continue }
            if let installed = app["installed"] as? NSNumber,
               !installed.boolValue { continue }
            guard let path = app["container"] as? String,
                  !path.isEmpty else {
                skipped += 1
                continue
            }
            containers.append(FunContainer(
                bundleID: bundleID, path: path,
                isOwn: bundleID == ownBundleID))
        }
        return (containers, skipped)
    }

    /// The inventory shortfall line for the scan's problem text,
    /// pure so the wording is testable: an inventory that
    /// produced nothing at all names the unbuilt database
    /// instead of presenting an empty device; a partial
    /// inventory names how many apps were skipped for having
    /// no locatable container.
    static func inventoryProblemNote(inventoryEmpty: Bool,
                                     skippedNoContainer: Int) -> String? {
        if inventoryEmpty {
            return LilaCopy.localized(
                "应用清单数据库未建立：未能取得已装应用清单（清单发现失败或尚未建库），容器列表可能不完整。",
                "The app inventory database is not built: no installed-app inventory could be read (discovery failed or has not run yet), so the container list may be incomplete.")
        }
        if skippedNoContainer > 0 {
            return LilaCopy.localized(
                "应用清单中有 \(skippedNoContainer) 个应用未能定位容器，已跳过。",
                "\(skippedNoContainer) app(s) in the inventory had no locatable container and were skipped.")
        }
        return nil
    }

    /// Enumerates containers without collapsing the failure
    /// modes, and — since 60000009 — without relying on the
    /// hotd0g root grant reaching inside child containers.
    ///
    /// Root cause of the 60000008 device failure (368 root
    /// entries listed, 368 metadata plists unreadable): a
    /// sandbox extension is issued for one exact path. The
    /// token for the Application root authorises listing the
    /// root itself, but every child directory is a separate
    /// app container and a separate access decision, so the
    /// plain opens of each container's metadata plist were all
    /// denied. The old scan only ever tried that one channel
    /// and then blamed the token. The channels that do reach
    /// inside a container already exist in this app and are
    /// what CacheClean / AdLock use:
    /// - LaunchServices inventory maps bundle ID <-> container
    ///   path authoritatively (no file access needed), and
    /// - the GXCustomizationAccess lease (worse_query swap)
    ///   grants per-container access for reading and cleaning.
    /// The hotd0g channel remains as a fallback for entries
    /// LaunchServices did not map.
    static func scan() -> FunContainerScan {
        // 1. LaunchServices inventory: authoritative identity
        //    and path for every installed app. Discovery is
        //    allowed to build the database (60000010, fix 6);
        //    the W6 browser's read-only pass could afford a
        //    cold empty result, the manager cannot — an unbuilt
        //    database here is named in the problem text below
        //    instead of collapsing the list to LilaShift itself.
        let inventory = GXCustomizationAccess.launchApplicationInventory(true)
        let apps = inventory["applications"] as? [[String: Any]] ?? []
        let tally = tallyInventory(apps,
                                   ownBundleID: Bundle.main.bundleIdentifier)
        var found = tally.containers
        var knownPaths = Set(found.map(\.path))

        // 2. Root listing through the hotd0g channel catches
        //    any container LaunchServices withheld; each unknown
        //    entry is identified under a lease first, then via
        //    the hotd0g read.
        Hotd0g.consumeSavedTokens()
        var grantProblem: String?
        do {
            try Hotd0g.grant(root)
        } catch {
            grantProblem = FacetAccessTier.failureText(
                underlying: error.localizedDescription, target: root)
        }
        let listing = Hotd0g.listDirectoryDetailed(root)
        var unidentified = 0
        var identifyAttempts = 0
        if listing.error == nil {
            for entry in listing.names {
                let path = root + "/" + entry
                if knownPaths.contains(path) { continue }
                guard identifyAttempts < maxResidualIdentifications else {
                    unidentified += 1
                    continue
                }
                identifyAttempts += 1
                if let bundleID = identify(path) {
                    found.append(FunContainer(bundleID: bundleID, path: path))
                    knownPaths.insert(path)
                } else {
                    unidentified += 1
                }
            }
        }

        // 3. Own container always listed (plain sandbox access).
        let ownID = Bundle.main.bundleIdentifier
        if let own = ownContainerEntry(),
           !found.contains(where: { $0.bundleID == ownID }) {
            found.append(own)
        }
        found.sort { $0.bundleID < $1.bundleID }

        // 4. Problem composition from the stage that actually
        //    failed — never from a guessed cause.
        var problem = grantProblem
        if found.count <= 1 {
            if listing.error != nil, problem == nil {
                problem = FacetAccessTier.failureText(
                    underlying: listing.error!, target: root)
            } else if unidentified > 0 {
                let detail = metadataProblemText(listed: listing.names.count,
                                                 failures: unidentified)
                problem = problem.map { $0 + "\n" + detail } ?? detail
            }
        }
        // Inventory shortfalls are named even on a partial
        // success (60000010, fix 6): unplaced apps are counted,
        // and an inventory that produced nothing says the
        // database was not built.
        if let note = inventoryProblemNote(
            inventoryEmpty: apps.isEmpty,
            skippedNoContainer: tally.skippedNoContainer) {
            problem = problem.map { $0 + "\n" + note } ?? note
        }
        return FunContainerScan(containers: found, problem: problem,
                                listedEntries: listing.names.count,
                                skippedNoContainer: tally.skippedNoContainer)
    }

    /// Identifies one container directory the LS inventory did
    /// not map: metadata plist read under a per-container lease
    /// first (the channel that can actually cross into the
    /// container), then the hotd0g read as a fallback.
    private static func identify(_ path: String) -> String? {
        var leased: String?
        _ = GXCustomizationAccess.withLease(for: path) {
            leased = metadataIdentifierDirect(path)
        }
        if let leased { return leased }
        return metadataIdentifier(of: path)
    }

    /// Enumeration fell short: the root listed, LaunchServices
    /// mapped nothing, and neither the lease channel nor the
    /// hotd0g channel could identify the remaining entries.
    /// The text names the channels that were tried instead of
    /// blaming the token, which behaved exactly as issued
    /// (root listing is what a root token authorises).
    private static func metadataProblemText(listed: Int, failures: Int) -> String {
        let base = LilaCopy.localized(
            "容器根目录列出了 \(listed) 个条目，其中 \(failures) 个条目无法确认归属：应用清单没有给出对应关系，逐容器授权通道也读不到它们的元数据，已跳过。",
            "The container root listed \(listed) entries, but \(failures) of them could not be identified: the app inventory gave no mapping and the per-container access channel could not read their metadata, so they were skipped.")
        switch FacetAccessTier.current {
        case .tokenRequired:
            return base + LilaCopy.localized(
                "令牌只负责列出根目录（已生效）；进入每个容器靠的是逐容器授权通道，本机这条通道当前不可用，与令牌覆盖无关，重新生成令牌也不会改变。请把这行提示截图反馈。",
                " The token only authorises listing the root, which worked; entering each container uses the per-container lease channel, which is unavailable on this device right now — regenerating the token will not change that. Screenshot this message and send it back.")
        case .direct(let method):
            return base + LilaCopy.localized(
                "当前签名（\(method.label)）下逐容器授权通道未能读到这些容器的元数据，属通道限制；请把这行提示截图反馈。",
                " Under the current signing (\(method.label)) the per-container lease channel could not read these containers' metadata — a channel limit. Screenshot this message and send it back.")
        case .unsandboxed:
            return base
        case .unread:
            return base + LilaCopy.localized(
                "签名方式未读取到，无法判断原因；请先到「签名体检」确认签名状态。",
                " The signing method could not be read, so the cause cannot be determined; check the Signing Checkup page first.")
        }
    }

    private static func ownContainerEntry() -> FunContainer? {
        guard let ownID = Bundle.main.bundleIdentifier else { return nil }
        // NSHomeDirectory() IS this app's data container — plain
        // sandbox access, no channel involved.
        return FunContainer(bundleID: ownID, path: NSHomeDirectory(),
                            isOwn: true)
    }

    private static func ownContainerOnly() -> [FunContainer] {
        ownContainerEntry().map { [$0] } ?? []
    }

    /// Every data container whose metadata plist identifies it.
    /// Unidentified containers are skipped, never guessed.
    /// Throws the scan's named problem when nothing at all
    /// could be enumerated.
    static func list() throws -> [FunContainer] {
        let result = scan()
        if result.containers.isEmpty, let problem = result.problem {
            throw FunToolsError.message(problem)
        }
        return result.containers
    }

    private static func metadataIdentifier(of container: String) -> String? {
        for name in [".com.apple.mobile_container_manager.metadata.plist",
                     "com.apple.mobile_container_manager.metadata.plist"] {
            guard let data = (try? Hotd0g.readOptional(container + "/" + name)) ?? nil,
                  let plist = try? PropertyListSerialization.propertyList(
                    from: data, options: [], format: nil) as? [String: Any],
                  let id = plist["MCMMetadataIdentifier"] as? String,
                  !id.isEmpty else { continue }
            return id
        }
        return nil
    }

    /// Same metadata read with plain FileManager, for use
    /// inside a GXCustomizationAccess lease where the lease —
    /// not a sandbox extension — is what makes the path
    /// reachable, so the hotd0g shim must not be asked to
    /// grant anything first.
    private static func metadataIdentifierDirect(_ container: String) -> String? {
        for name in [".com.apple.mobile_container_manager.metadata.plist",
                     "com.apple.mobile_container_manager.metadata.plist"] {
            guard let data = try? Data(contentsOf: URL(
                    fileURLWithPath: container + "/" + name)),
                  let plist = try? PropertyListSerialization.propertyList(
                    from: data, options: [], format: nil) as? [String: Any],
                  let id = plist["MCMMetadataIdentifier"] as? String,
                  !id.isEmpty else { continue }
            return id
        }
        return nil
    }

    /// Recursive file listing under `relative` inside a container,
    /// bounded. Sizes come from the file system; unreadable files
    /// are counted in `unreadable`, never sized by guessing.
    ///
    /// Channel order for another app's container: the
    /// per-container lease first (inside the lease, plain
    /// FileManager calls are the valid ones — the same pattern
    /// CacheCleanEngine measures with), the hotd0g traversal as
    /// fallback. Own container needs no channel at all.
    static func files(in container: FunContainer, relative: String)
        -> (entries: [FunFileEntry], unreadable: Int, truncated: Bool) {
        if container.isOwn {
            return filesViaHotd0g(in: container, relative: relative)
        }
        var leased: (entries: [FunFileEntry], unreadable: Int, truncated: Bool)?
        _ = GXCustomizationAccess.withLease(for: container.path) {
            leased = filesDirect(in: container, relative: relative)
        }
        if let leased { return leased }
        return filesViaHotd0g(in: container, relative: relative)
    }

    /// FileManager traversal used inside a lease. Mirrors the
    /// hotd0g version's semantics: metadata-plist names skipped,
    /// same entry bound, unreadable-but-existing files counted
    /// and listed with size 0.
    private static func filesDirect(in container: FunContainer, relative: String)
        -> (entries: [FunFileEntry], unreadable: Int, truncated: Bool) {
        var entries: [FunFileEntry] = []
        var unreadable = 0
        var truncated = false
        var stack: [String] = [relative]
        var visited = 0
        let fm = FileManager.default
        while let dir = stack.popLast() {
            let absolute = dir.isEmpty ? container.path : container.path + "/" + dir
            let names = (try? fm.contentsOfDirectory(atPath: absolute)) ?? []
            for name in names {
                if name.hasPrefix(".com.apple.mobile_container_manager") { continue }
                visited += 1
                if visited > maxScanEntries { truncated = true; stack.removeAll(); break }
                let childRel = dir.isEmpty ? name : dir + "/" + name
                let childAbs = container.path + "/" + childRel
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: childAbs, isDirectory: &isDir), isDir.boolValue {
                    stack.append(childRel)
                } else if let size = (try? fm.attributesOfItem(atPath: childAbs))?[.size] as? NSNumber {
                    entries.append(FunFileEntry(relativePath: childRel, size: size.int64Value))
                } else if fm.fileExists(atPath: childAbs) {
                    unreadable += 1
                    entries.append(FunFileEntry(relativePath: childRel, size: 0))
                }
            }
        }
        entries.sort { $0.size > $1.size }
        return (entries, unreadable, truncated)
    }

    private static func filesViaHotd0g(in container: FunContainer, relative: String)
        -> (entries: [FunFileEntry], unreadable: Int, truncated: Bool) {
        var entries: [FunFileEntry] = []
        var unreadable = 0
        var truncated = false
        var stack: [String] = [relative]
        var visited = 0
        while let dir = stack.popLast() {
            let absolute = dir.isEmpty ? container.path : container.path + "/" + dir
            for name in Hotd0g.listDirectory(absolute) {
                if name.hasPrefix(".com.apple.mobile_container_manager") { continue }
                visited += 1
                if visited > maxScanEntries { truncated = true; stack.removeAll(); break }
                let childRel = dir.isEmpty ? name : dir + "/" + name
                let childAbs = container.path + "/" + childRel
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: childAbs, isDirectory: &isDir), isDir.boolValue {
                    stack.append(childRel)
                } else if let size = (try? FileManager.default.attributesOfItem(atPath: childAbs))?[.size] as? NSNumber {
                    entries.append(FunFileEntry(relativePath: childRel, size: size.int64Value))
                } else if Hotd0g.fileExists(childAbs) {
                    // Exists but size unreadable: list it as unknown
                    // size 0 and count it, do not invent a size.
                    unreadable += 1
                    entries.append(FunFileEntry(relativePath: childRel, size: 0))
                }
            }
        }
        entries.sort { $0.size > $1.size }
        return (entries, unreadable, truncated)
    }

    static func topLevel(in container: FunContainer) -> [String] {
        if !container.isOwn {
            var leased: [String]?
            _ = GXCustomizationAccess.withLease(for: container.path) {
                leased = ((try? FileManager.default.contentsOfDirectory(
                    atPath: container.path)) ?? []).filter {
                    !$0.hasPrefix(".com.apple.mobile_container_manager")
                }.sorted()
            }
            if let leased { return leased }
        }
        return Hotd0g.listDirectory(container.path).filter {
            !$0.hasPrefix(".com.apple.mobile_container_manager")
        }
    }
}

/// Process-wide shared container inventory (60000017): the
/// LaunchServices inventory maps bundle ID → container path
/// authoritatively, with no per-container file access at all,
/// so it is the ONE discovery pass every feature shares.
/// Before this existed, AppGlass container resolution and the
/// CarPlay wallpaper discovery each walked the whole container
/// root granting and reading every container — hundreds of
/// channel calls per page, multiplied again by batch checks
/// and the one-click-restore scan, and any single stalled call
/// hung the page. Callers now ask here first (an O(1) lookup
/// once the snapshot exists) and only fall back to a bounded
/// root walk when the inventory has no mapping.
enum ContainerInventory {
    struct Entry: Equatable, Sendable {
        let bundleID: String
        let path: String
    }

    /// Same TTL as the per-bundle container cache in
    /// AppGlassStore: fresh enough for install/remove churn,
    /// long enough that one page visit shares one snapshot.
    static let ttl: TimeInterval = 60

    private static let lock = NSLock()
    private static var cached: (at: Date, entries: [Entry])?

    static func snapshot(forceRefresh: Bool = false) -> [Entry] {
        lock.lock()
        if !forceRefresh, let cached,
           Date().timeIntervalSince(cached.at) < ttl {
            let entries = cached.entries
            lock.unlock()
            return entries
        }
        lock.unlock()
        let inventory = GXCustomizationAccess.launchApplicationInventory(true)
        let apps = inventory["applications"] as? [[String: Any]] ?? []
        let tally = FunContainers.tallyInventory(
            apps, ownBundleID: Bundle.main.bundleIdentifier)
        let entries = tally.containers.map {
            Entry(bundleID: $0.bundleID, path: $0.path)
        }
        lock.lock()
        cached = (Date(), entries)
        lock.unlock()
        return entries
    }

    /// Container paths the inventory records for one bundle ID
    /// (usually one; a few system apps have several).
    static func containers(for bundleID: String) -> [String] {
        snapshot().filter { $0.bundleID == bundleID }.map(\.path).sorted()
    }

    static func invalidate() {
        lock.lock()
        cached = nil
        lock.unlock()
    }
}

// MARK: - True cache cleaning

struct FunCacheReport: Sendable {
    var entries: [FunFileEntry] = []
    var protectedCount = 0
    var unreadable = 0
    var truncated = false
    var deletableBytes: Int64 { entries.reduce(0) { $0 + $1.size } }
}

struct FunDeleteReport: Sendable {
    var deleted = 0
    var freedBytes: Int64 = 0
    var failed: [String] = []
    var summary: String {
        LilaCopy.localized("已删除 \(deleted) 个文件，释放 \(FunToolsPaths.bytes(freedBytes))",
                           "Deleted \(deleted) files, freed \(FunToolsPaths.bytes(freedBytes))")
            + (failed.isEmpty ? "" : LilaCopy.localized("，\(failed.count) 个失败", ", \(failed.count) failed"))
    }
}

enum FunCacheCleaner {
    /// Only these two roots inside another app's container are
    /// ever touched. Documents, Preferences and everything else
    /// are out of scope for cleaning, by construction.
    static let cacheRoots = ["Library/Caches", "tmp"]

    static func measure(_ container: FunContainer) -> FunCacheReport {
        var report = FunCacheReport()
        for root in cacheRoots {
            let scan = FunContainers.files(in: container, relative: root)
            report.unreadable += scan.unreadable
            report.truncated = report.truncated || scan.truncated
            for entry in scan.entries {
                let lower = entry.relativePath.lowercased()
                if CacheAnalyzer.protectedNameFragments.contains(where: { lower.contains($0) }) {
                    report.protectedCount += 1
                } else {
                    report.entries.append(entry)
                }
            }
        }
        report.entries.sort { $0.size > $1.size }
        return report
    }

    /// Deletes exactly the measured entries (re-checked against
    /// the cache-root allowlist and protection rules), verifying
    /// each file is really gone before counting it. Another
    /// app's container is deleted inside one lease with plain
    /// FileManager (the lease is the access); the hotd0g
    /// removal path remains the fallback and the own-container
    /// route.
    static func delete(_ entries: [FunFileEntry], in container: FunContainer) -> FunDeleteReport {
        if !container.isOwn {
            var leased: FunDeleteReport?
            _ = GXCustomizationAccess.withLease(for: container.path) {
                leased = deleteDirect(entries, in: container)
            }
            if let leased { return leased }
        }
        return deleteViaHotd0g(entries, in: container)
    }

    private static func isDeletable(_ rel: String) -> Bool {
        cacheRoots.contains(where: { rel.hasPrefix($0 + "/") })
            && !rel.contains("..")
            && !CacheAnalyzer.protectedNameFragments.contains(
                where: { rel.lowercased().contains($0) })
    }

    private static func deleteDirect(_ entries: [FunFileEntry],
                                     in container: FunContainer) -> FunDeleteReport {
        var report = FunDeleteReport()
        let fm = FileManager.default
        for entry in entries {
            let rel = entry.relativePath
            guard isDeletable(rel) else {
                report.failed.append(rel)
                continue
            }
            let absolute = container.path + "/" + rel
            do {
                try fm.removeItem(atPath: absolute)
            } catch {
                report.failed.append(rel)
                continue
            }
            guard !fm.fileExists(atPath: absolute) else {
                report.failed.append(rel)
                continue
            }
            report.deleted += 1
            report.freedBytes += entry.size
        }
        return report
    }

    private static func deleteViaHotd0g(_ entries: [FunFileEntry], in container: FunContainer) -> FunDeleteReport {
        var report = FunDeleteReport()
        for entry in entries {
            let rel = entry.relativePath
            guard isDeletable(rel) else {
                report.failed.append(rel)
                continue
            }
            let absolute = container.path + "/" + rel
            do {
                try Hotd0g.remove(absolute)
                guard !Hotd0g.fileExists(absolute) else {
                    report.failed.append(rel)
                    continue
                }
                report.deleted += 1
                report.freedBytes += entry.size
            } catch {
                report.failed.append(rel)
            }
        }
        return report
    }
}

// MARK: - Preference switches (Camera Pro / Metal HUD / Clock)

struct FunSwitch: Identifiable, Sendable {
    let key: String
    let domain: PlistDomain
    let titleZH: String
    let titleEN: String
    let detailZH: String
    let detailEN: String
    var companionKeys: [String] = []
    var id: String { key }
    var title: String { LilaCopy.localized(titleZH, titleEN) }
    var detail: String { LilaCopy.localized(detailZH, detailEN) }
}

enum FunSwitches {
    /// Keys already catalogued (and licence-noted) in SBCatalog;
    /// these pages surface them directly instead of hiding them
    /// in a group list. Writing goes through PlistStore, which
    /// snapshots each key's original value before the first write.
    static let camera: [FunSwitch] = [
        .init(key: "CAMUserPreferenceEnableHistogram", domain: .camera,
              titleZH: "实时直方图", titleEN: "Live histogram",
              detailZH: "取景器显示实时亮度/色彩直方图。",
              detailEN: "Shows a real-time luminance/color histogram in the viewfinder.",
              companionKeys: ["CAMFeatureDevelopmentEnableHistogram"]),
        .init(key: "CAMUserPreferenceEnableCaptureIndicators", domain: .camera,
              titleZH: "取景器专业指示器", titleEN: "Viewfinder pro indicators",
              detailZH: "取景器顶栏显示拍摄指示器。",
              detailEN: "Enables top-bar capture indicators in the viewfinder.",
              companionKeys: ["CAMFeatureDevelopmentCaptureIndicatorsSupported"]),
        .init(key: "CAMUserPreferenceAlwaysShowExposureDurationIndicator", domain: .camera,
              titleZH: "常显快门速度", titleEN: "Always show shutter speed",
              detailZH: "取景器常显曝光时长。",
              detailEN: "Keeps the live exposure duration visible."),
        .init(key: "CAMUserPreferenceAlwaysShowWhiteBalanceIndicator", domain: .camera,
              titleZH: "常显白平衡", titleEN: "Always show white balance",
              detailZH: "取景器常显白平衡读数。",
              detailEN: "Keeps the live white balance visible."),
        .init(key: "CAMUserPreferenceAlwaysShowLensApertureIndicator", domain: .camera,
              titleZH: "常显镜头光圈", titleEN: "Always show lens aperture",
              detailZH: "取景器常显物理光圈读数。",
              detailEN: "Keeps the live physical aperture readout visible."),
        .init(key: "CAMUserPreferenceAlwaysShowLensPositionIndicator", domain: .camera,
              titleZH: "常显对焦距离", titleEN: "Always show focus distance",
              detailZH: "取景器常显手动对焦位置。",
              detailEN: "Keeps the live manual focus position visible."),
        .init(key: "CAMUserPreferenceEnableZoomPIP", domain: .camera,
              titleZH: "长焦画中画", titleEN: "Telephoto zoom PIP",
              detailZH: "变焦时角落显示取景预览小窗。",
              detailEN: "Shows a corner framing preview when zoomed in."),
        .init(key: "CAMUserPreferencePreserveAllSettings", domain: .camera,
              titleZH: "保留全部相机设置", titleEN: "Preserve all Camera settings",
              detailZH: "跨启动记住相机模式与参数。",
              detailEN: "Remembers Camera modes and parameters across launches."),
        .init(key: "CAMUserPreferenceAlwaysShowFrontPIPIndicator", domain: .camera,
              titleZH: "常显双摄前置画中画指示器", titleEN: "Always show Dual Capture PIP indicator",
              detailZH: "取景器常显同步双拍前置小窗状态。",
              detailEN: "Keeps the front camera PIP status indicator visible."),
        .init(key: "CAMUserPreferenceStarburstMitigation", domain: .camera,
              titleZH: "夜景星芒与眩光抑制", titleEN: "Night starburst mitigation",
              detailZH: "开启夜景强光源星芒与眩光抑制处理。",
              detailEN: "Reduces bright point-light starburst glare in night photos."),
        .init(key: "CAMUserPreferenceProvenanceCaptureEnabled", domain: .camera,
              titleZH: "C2PA 真实性凭证", titleEN: "C2PA provenance capture",
              detailZH: "拍摄照片内嵌 C2PA 内容真实性凭证。",
              detailEN: "Embeds tamper-evident C2PA authenticity metadata into captured photos."),
        .init(key: "CAMUserPreferenceSolCamShowOrientationOverlay", domain: .camera,
              titleZH: "方向指示叠加层", titleEN: "Orientation guide overlay",
              detailZH: "取景框显示方向辅助叠加层。",
              detailEN: "Shows the Camera orientation overlay guide."),
        .init(key: "CAMUserPreferenceDisableBurstFromTimer", domain: .camera,
              titleZH: "定时单拍（不连拍）", titleEN: "Single shot on timer",
              detailZH: "自拍定时只拍一张，不拍 10 连拍。",
              detailEN: "Takes a single photo instead of a 10-photo burst on the timer."),
    ]

    static let metal = FunSwitch(
        key: "MetalForceHudEnabled", domain: .globalPreferences,
        titleZH: "Metal 性能 HUD", titleEN: "Metal performance HUD",
        detailZH: "在用 Metal 渲染的应用上强制显示性能浮层（帧率/帧时间）。重启生效；只对 Metal 应用有效。",
        detailEN: "Forces the Metal performance overlay on Metal apps. Reboot to apply; Metal apps only.")

    static let clockFreeze = FunSwitch(
        key: "SBDisableClockIconSecondsHand", domain: .globalPreferences,
        titleZH: "时钟秒针冻结", titleEN: "Freeze Clock second hand",
        detailZH: "停住时钟应用图标上的实时秒针。重启生效。",
        detailEN: "Stops the live second hand on the Clock app icon. Reboot to apply.")

    static func isOn(_ item: FunSwitch) -> Bool {
        (PlistStore.shared.value(forKey: item.key, domain: item.domain) as? Bool) ?? false
    }

    enum State {
        case on, off, unknown
    }

    /// Tri-state read: a switch whose preference file cannot
    /// be read at all is .unknown, not "off" — showing it off
    /// invites a write on top of state nobody has seen. An
    /// absent key in a readable file is off (these switches
    /// write true or remove the key).
    static func state(of item: FunSwitch) -> State {
        guard let dict = try? PlistStore.shared.verifiedDictionary(for: item.domain)
        else { return .unknown }
        return (dict[item.key] as? Bool) == true ? .on : .off
    }

    /// Writes one switch (plus companions), then reads back and
    /// verifies. PlistStore snapshots originals before writing,
    /// so `restore` can put the exact pre-edit state back.
    static func set(_ item: FunSwitch, on: Bool, owner: PreferenceBackup.Owner = .switches) throws -> Bool {
        var changes: [String: Any?] = [:]
        changes.updateValue(on ? true : nil, forKey: item.key)
        for extra in item.companionKeys { changes.updateValue(on ? true : nil, forKey: extra) }
        return try confirmedValue(item, on: on) {
            try PlistStore.shared.write(item.domain, changes: changes, owner: owner, log: { _ in })
            return try PlistStore.shared.verifiedDictionary(for: item.domain)
        }
    }

    /// Publish only a verified value. A failed read cannot confirm an "off".
    static func confirmedValue(_ item: FunSwitch, on: Bool,
                               commit: () throws -> [String: Any]) throws -> Bool {
        let saved = try commit()
        guard ([item.key] + item.companionKeys).allSatisfy({ key in
            on ? (saved[key] as? Bool) == true : saved[key] == nil
        }) else {
            throw FunToolsError.zh("写入后回读不一致，未确认生效。请重启后再看，或用还原恢复。",
                                   "Read-back did not match the write; not confirmed. Reboot and check, or restore.")
        }
        return on
    }

    static func keys(for items: [FunSwitch], in domain: PlistDomain) -> Set<String> {
        Set(items.filter { $0.domain == domain }.flatMap { [$0.key] + $0.companionKeys })
    }

    static func restore(_ domain: PlistDomain, items: [FunSwitch]) throws {
        let did = try PlistStore.shared.restore(domain, keys: keys(for: items, in: domain),
                                                owner: .switches, log: { _ in })
        guard did else {
            throw FunToolsError.zh("没有可还原的原始状态备份。",
                                   "No original-state backup to restore.")
        }
    }
}

// MARK: - System ringtone import

struct FunRingtone: Identifiable, Equatable, Sendable {
    let name: String
    let size: Int64
    /// Line I1 / T-01: whether the Ringtones.plist index entry
    /// for this tone was written and verified by read-back.
    var plistUpdated: Bool = false
    var id: String { name }
}

enum FunRingtones {
    static let directory = "/private/var/mobile/Media/iTunes_Control/Ringtones"
    static let maxBytes = 32 * 1024 * 1024

    static func list() -> [FunRingtone] {
        Hotd0g.consumeSavedTokens()
        let indexed = (RingtoneLibraryMapping.readRoot()["Ringtones"]
            as? [String: Any]) ?? [:]
        return Hotd0g.listDirectory(directory)
            .filter { $0.lowercased().hasSuffix(".m4r") }
            .map { name in
                let size = (try? FileManager.default.attributesOfItem(
                    atPath: directory + "/" + name))?[.size] as? NSNumber
                return FunRingtone(name: name, size: size?.int64Value ?? 0,
                                   plistUpdated: indexed[name] != nil)
            }
            .sorted { $0.name < $1.name }
    }

    /// Validates the audio with AppSoundCodec (≤30s, ≤32MB),
    /// converts to AAC (.m4r container), writes it into the
    /// system ringtone folder through hotd0g and verifies by
    /// read-back hash. Line I1 / T-01: after the file lands, the
    /// tone is also registered in the Ringtones.plist index
    /// (RingtoneLibraryMapping: backup + merged binary-plist
    /// write + read-back verify); the result's `plistUpdated`
    /// reports that step honestly instead of promising the
    /// Settings listing.
    static func importTone(data: Data, sourceExtension: String, displayName: String) throws -> FunRingtone {
        let safeName = displayName
            .components(separatedBy: CharacterSet(charactersIn: "/\\:"))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safeName.isEmpty, safeName.utf8.count <= 80 else {
            throw FunToolsError.zh("铃声名称无效。", "Invalid ringtone name.")
        }
        let info = try AppSoundCodec.inspect(data, extension: sourceExtension)
        let converted = try AppSoundCodec.namedReplacement(
            data, suffix: sourceExtension, targetSuffix: "m4a")
        let fileName = safeName + ".m4r"
        let path = directory + "/" + fileName
        if Hotd0g.fileExists(path) {
            // Back up the existing tone before replacing it.
            if let old = try Hotd0g.readOptional(path) {
                try FunToolsPaths.ensure(FunToolsPaths.backups)
                try old.write(to: FunToolsPaths.backups.appendingPathComponent(
                    "ringtone-\(fileName).bak"), options: .atomic)
            }
        }
        try Hotd0g.ensureDirectory(directory)
        try Hotd0g.writeCreating(path, converted)
        guard let back = try Hotd0g.readOptional(path),
              BackupEngine.sha256Hex(of: back) == BackupEngine.sha256Hex(of: converted) else {
            // Roll back a bad write rather than leave a corrupt tone.
            try? Hotd0g.remove(path)
            throw FunToolsError.zh("写入后校验失败，已删除该文件，未导入。",
                                   "Read-back verification failed; the file was removed, nothing imported.")
        }
        let indexed = RingtoneLibraryMapping.register(
            fileName: fileName, displayName: safeName,
            durationSeconds: info.duration)
        return FunRingtone(name: fileName, size: Int64(converted.count),
                           plistUpdated: indexed)
    }

    /// Deletes one imported tone after backing it up locally.
    /// Returns whether the Ringtones.plist index entry was
    /// also removed, so the caller can say so when only the
    /// file is gone.
    @discardableResult
    static func delete(_ tone: FunRingtone) throws -> Bool {
        let path = directory + "/" + tone.name
        if let data = try Hotd0g.readOptional(path) {
            try FunToolsPaths.ensure(FunToolsPaths.backups)
            try data.write(to: FunToolsPaths.backups.appendingPathComponent(
                "ringtone-\(tone.name).bak"), options: .atomic)
        }
        try Hotd0g.remove(path)
        guard !Hotd0g.fileExists(path) else {
            throw FunToolsError.zh("删除后文件仍在，未确认删除。",
                                   "The file is still there after delete; not confirmed.")
        }
        // Line I1 / T-01: drop the index entry with the file so
        // Ringtones.plist never points at a tone that is gone.
        return RingtoneLibraryMapping.unregister(fileName: tone.name)
    }

    /// Converts picked audio to a shareable .m4r in Documents
    /// (the route that works without any system write).
    static func exportTone(data: Data, sourceExtension: String, displayName: String) throws -> URL {
        _ = try AppSoundCodec.inspect(data, extension: sourceExtension)
        let converted = try AppSoundCodec.namedReplacement(
            data, suffix: sourceExtension, targetSuffix: "m4a")
        try FunToolsPaths.ensure(FunToolsPaths.documents)
        let safe = displayName.components(separatedBy: CharacterSet(charactersIn: "/\\:"))
            .joined(separator: "-")
        let url = FunToolsPaths.documents.appendingPathComponent(
            (safe.isEmpty ? "ringtone" : safe) + ".m4r")
        try converted.write(to: url, options: .atomic)
        return url
    }
}

// MARK: - App data migration (export / restore with rollback)

struct FunMigrationManifest: Codable, Sendable {
    struct Entry: Codable, Sendable {
        let relativePath: String
        let size: Int
        let sha256: String
    }
    let bundleID: String
    let createdAt: Date
    let entries: [Entry]
    let skipped: [String]
}

enum FunMigration {
    /// Only user-data roots are migrated. Caches are excluded
    /// (they regenerate), keychain/system data is never touched.
    static let roots = ["Documents", "Library/Preferences", "Library/Application Support"]
    static let maxFiles = 2_000
    static let maxTotalBytes: Int64 = 512 * 1024 * 1024
    static let maxFileBytes: Int64 = 64 * 1024 * 1024

    static func export(_ container: FunContainer) throws -> (url: URL, manifest: FunMigrationManifest) {
        var entries: [FunMigrationManifest.Entry] = []
        var payloads: [(String, Data)] = []
        var skipped: [String] = []
        var total: Int64 = 0
        for root in roots {
            let scan = FunContainers.files(in: container, relative: root)
            for entry in scan.entries {
                if entries.count >= maxFiles || total + entry.size > maxTotalBytes
                    || entry.size > maxFileBytes {
                    skipped.append(entry.relativePath)
                    continue
                }
                guard let data = try Hotd0g.readOptional(container.path + "/" + entry.relativePath) else {
                    skipped.append(entry.relativePath)
                    continue
                }
                total += Int64(data.count)
                entries.append(.init(relativePath: entry.relativePath, size: data.count,
                                     sha256: BackupEngine.sha256Hex(of: data)))
                payloads.append((entry.relativePath, data))
            }
        }
        guard !entries.isEmpty else {
            throw FunToolsError.zh("该应用没有可迁移的文档/偏好文件（或通道不可用）。",
                                   "No migratable Documents/preferences files found (or the channel is unavailable).")
        }
        let manifest = FunMigrationManifest(
            bundleID: container.bundleID, createdAt: Date(),
            entries: entries, skipped: skipped)
        try FunToolsPaths.ensure(FunToolsPaths.migrationFolder)
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let url = FunToolsPaths.migrationFolder.appendingPathComponent(
            "\(container.bundleID)-\(stamp).lilamig.zip")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let manifestData = try encoder.encode(manifest)
        do {
            let archive = try Archive(url: url, accessMode: .create)
            try addData(archive, name: "manifest.json", data: manifestData)
            for (path, data) in payloads {
                try addData(archive, name: "files/" + path, data: data)
            }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        // Verify the archive we just wrote before reporting success.
        _ = try verify(url)
        return (url, manifest)
    }

    private static func addData(_ archive: Archive, name: String, data: Data) throws {
        try archive.addEntry(with: name, type: .file,
                             uncompressedSize: Int64(data.count),
                             compressionMethod: .deflate) { position, size in
            let start = Int(position)
            let end = min(start + size, data.count)
            guard start < end else { return Data() }
            return data.subdata(in: start..<end)
        }
    }

    static func verify(_ url: URL) throws -> FunMigrationManifest {
        let archive = try Archive(url: url, accessMode: .read)
        guard let manifestEntry = archive["manifest.json"] else {
            throw FunToolsError.zh("迁移包缺少清单。", "Migration archive has no manifest.")
        }
        // The manifest is decoded before any entry is verified, so
        // its own extraction gets the same hard cap the install
        // pipeline puts on single metadata entries (R2-06): a
        // high-ratio manifest fails as a corrupt package instead
        // of inflating unboundedly in memory.
        let maxManifestBytes = 2 << 20
        guard manifestEntry.uncompressedSize <= UInt64(maxManifestBytes) else {
            throw FunToolsError.zh("迁移包清单过大。", "Migration manifest is too large.")
        }
        var manifestData = Data()
        _ = try archive.extract(manifestEntry) { chunk in
            guard manifestData.count + chunk.count <= maxManifestBytes else {
                throw FunToolsError.zh("迁移包清单过大。", "Migration manifest is too large.")
            }
            manifestData.append(chunk)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(FunMigrationManifest.self, from: manifestData)
        var total: Int64 = 0
        for entry in manifest.entries {
            guard roots.contains(where: { entry.relativePath.hasPrefix($0 + "/") }),
                  !entry.relativePath.contains("..") else {
                throw FunToolsError.zh("迁移包包含不允许的路径：\(entry.relativePath)",
                                       "Migration archive contains a disallowed path: \(entry.relativePath)")
            }
            guard let fileEntry = archive["files/" + entry.relativePath] else {
                throw FunToolsError.zh("迁移包缺少文件：\(entry.relativePath)",
                                       "Migration archive is missing: \(entry.relativePath)")
            }
            var data = Data()
            _ = try archive.extract(fileEntry) { data.append($0) }
            total += Int64(data.count)
            guard total <= maxTotalBytes, data.count == entry.size,
                  BackupEngine.sha256Hex(of: data) == entry.sha256 else {
                throw FunToolsError.zh("迁移包校验失败：\(entry.relativePath)",
                                       "Migration archive verification failed: \(entry.relativePath)")
            }
        }
        return manifest
    }

    /// Restores into the container with the same bundle ID.
    /// Every file that will be overwritten is backed up first
    /// (into FunToolsBackups), each write is read-back verified,
    /// and any failure rolls the already-written files back.
    static func restore(_ url: URL, into container: FunContainer) throws -> Int {
        let manifest = try verify(url)
        guard manifest.bundleID == container.bundleID else {
            throw FunToolsError.zh("迁移包属于 \(manifest.bundleID)，与所选应用 \(container.bundleID) 不一致，未写入。",
                                   "Archive belongs to \(manifest.bundleID), not \(container.bundleID). Nothing written.")
        }
        let archive = try Archive(url: url, accessMode: .read)
        // Phase 1: back up current state of every target file.
        try FunToolsPaths.ensure(FunToolsPaths.backups)
        let backupDir = FunToolsPaths.backups.appendingPathComponent(
            "migration-\(container.bundleID)-\(Int(Date().timeIntervalSince1970))", isDirectory: true)
        try FunToolsPaths.ensure(backupDir)
        var originals: [String: Data?] = [:]
        for entry in manifest.entries {
            let current = try Hotd0g.readOptional(container.path + "/" + entry.relativePath)
            originals[entry.relativePath] = current
            if let current {
                let backupURL = backupDir.appendingPathComponent(entry.relativePath)
                try FunToolsPaths.ensure(backupURL.deletingLastPathComponent())
                try current.write(to: backupURL, options: .atomic)
            }
        }
        // Phase 2: write + verify, roll back on any failure.
        var written: [String] = []
        do {
            for entry in manifest.entries {
                guard let fileEntry = archive["files/" + entry.relativePath] else {
                    throw FunToolsError.zh("迁移包缺少文件。", "Migration archive is missing a file.")
                }
                var data = Data()
                _ = try archive.extract(fileEntry) { chunk in
                    // Bounded by the verified manifest size: the
                    // apply pass re-reads entries verify() already
                    // checked, and must not accumulate past the
                    // declared size if the archive changed hands.
                    guard data.count + chunk.count <= entry.size else {
                        throw FunToolsError.zh("迁移包校验失败：\(entry.relativePath)",
                                               "Migration archive verification failed: \(entry.relativePath)")
                    }
                    data.append(chunk)
                }
                let target = container.path + "/" + entry.relativePath
                let dir = (target as NSString).deletingLastPathComponent
                try Hotd0g.ensureDirectory(dir)
                try Hotd0g.writeCreating(target, data)
                guard let back = try Hotd0g.readOptional(target),
                      BackupEngine.sha256Hex(of: back) == entry.sha256 else {
                    throw FunToolsError.zh("写入校验失败：\(entry.relativePath)",
                                           "Write verification failed: \(entry.relativePath)")
                }
                written.append(entry.relativePath)
            }
        } catch {
            for path in written {
                let target = container.path + "/" + path
                if let original = originals[path] ?? nil {
                    try? Hotd0g.writeCreating(target, original)
                } else {
                    try? Hotd0g.remove(target)
                }
            }
            throw FunToolsError.zh("恢复失败，已回滚 \(written.count) 个文件。备份保留在紫序文档/FunToolsBackups。原因：\(error.localizedDescription)",
                                   "Restore failed; rolled back \(written.count) files. Backup kept in Documents/FunToolsBackups. Reason: \(error.localizedDescription)")
        }
        return written.count
    }
}

// MARK: - Duplicate file finder

struct FunDuplicateGroup: Identifiable, Sendable {
    let sha256: String
    let size: Int64
    var paths: [String]
    var id: String { sha256 }
    var reclaimable: Int64 { size * Int64(max(0, paths.count - 1)) }
}

/// Completeness verdict for a duplicate scan (LS-AUDIT-0008).
/// The old scan stopped silently at the entry budget and the
/// page announced "no duplicates" for what was only a partial
/// walk; the status now separates a finished walk from every
/// way a walk can end early, and the absolute "no duplicates"
/// wording is only reachable from `.completeNoDuplicates`.
enum FunDuplicateScanStatus: String, Sendable {
    case completeNoDuplicates
    case completeWithDuplicates
    case partialIncomplete
    case limitReached
    case cancelled
    case failed
}

/// Whether a scan's group list may be presented as the whole
/// truth about the scanned tree, or only as what was seen.
enum FunDuplicateScanTrust: String, Sendable {
    case confirmed
    case provisional
}

/// Cooperative cancellation for a duplicate scan. The view owns
/// one token per scan; cancelling makes the walk and the hashing
/// stages stop at the next checkpoint instead of running to
/// completion after the user has left the page.
final class FunDuplicateScanControl: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelledFlag = false

    func cancel() {
        lock.lock()
        cancelledFlag = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelledFlag
    }
}

/// One scanned file's identity at scan time, kept for the
/// files that ended up in a duplicate group so the page can
/// notice when the source changed underneath a result.
struct FunDuplicateFileSnapshot: Sendable, Equatable {
    let path: String
    let size: Int64
    /// Seconds since 1970; 0 when the file system reported none.
    let modificationTime: TimeInterval
}

/// Structured outcome of a duplicate scan (LS-AUDIT-0008):
/// counts, bytes, skips, failures, limit/cancel state and a
/// completeness verdict travel with the groups, so no caller
/// has to guess whether an empty list means "none exist" or
/// "the walk never finished".
struct FunDuplicateScanReport: Sendable {
    var groups: [FunDuplicateGroup] = []
    /// Candidate files that entered the size/hash pipeline.
    var scannedFileCount = 0
    /// Total bytes of those candidate files.
    var scannedByteCount: Int64 = 0
    /// Entries deliberately excluded by policy: symlinks,
    /// non-regular entries, zero-byte files and (container
    /// scan) files over the per-file size cap.
    var skippedFileCount = 0
    /// Entries or directories that could not be read, and
    /// files whose digest could not be computed. Any failure
    /// makes the scan incomplete.
    var failedFileCount = 0
    /// App-owned directories pruned from the walk (see
    /// `FunDuplicates.excludedDirectoryPaths`).
    var excludedDirectoryCount = 0
    /// Container scan only: roots that could / could not be
    /// enumerated at all.
    var containersScanned = 0
    var containersSkipped = 0
    var hitFileLimit = false
    var cancelled = false
    /// The scan itself failed (container scan where no root
    /// could be read). Folder scans throw instead.
    var failed = false
    var completedAt = Date()
    /// Identity snapshots of the files inside `groups`, for
    /// staleness checks after the source changes.
    var memberSnapshots: [FunDuplicateFileSnapshot] = []

    var isComplete: Bool {
        !hitFileLimit && !cancelled && !failed && failedFileCount == 0
    }

    var trust: FunDuplicateScanTrust { isComplete ? .confirmed : .provisional }

    var status: FunDuplicateScanStatus {
        if failed { return .failed }
        if cancelled { return .cancelled }
        if hitFileLimit { return .limitReached }
        if !isComplete { return .partialIncomplete }
        return groups.isEmpty ? .completeNoDuplicates : .completeWithDuplicates
    }

    /// True when a file that appears in a reported group has
    /// since changed size or modification time, or vanished:
    /// the result no longer describes the source and must not
    /// be acted on without a fresh scan. (Deletion re-verifies
    /// content hashes regardless; this is the page-level
    /// staleness signal.)
    func hasStaleEntries() -> Bool {
        for snapshot in memberSnapshots {
            let url = URL(fileURLWithPath: snapshot.path)
            guard let values = try? url.resourceValues(
                    forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize else { return true }
            if Int64(size) != snapshot.size { return true }
            // The snapshot's modification time was recorded from
            // this same resource value at scan time, so an
            // unchanged file reads back the identical number and
            // ANY real rewrite moves it. A one-second tolerance
            // here (the previous threshold) missed exactly the
            // rewrite this check exists to catch: a same-size
            // overwrite within a second of the scan.
            if snapshot.modificationTime > 0,
               let modified = values.contentModificationDate,
               abs(modified.timeIntervalSince1970 - snapshot.modificationTime) > 0.001 {
                return true
            }
        }
        return false
    }
}

enum FunDuplicates {
    static let maxFiles = 20_000

    /// Directories the app itself owns inside a scanned root,
    /// pruned from the walk: `FunToolsBackups` holds byte-for-
    /// byte backup copies this module made, and offering them
    /// as "duplicates" of the user's originals invites deleting
    /// either the backup or the file it protects. Only applied
    /// when the scanned root is the app's own Documents (folder
    /// scan) or the app's own container (container scan); a
    /// folder the user picked elsewhere is walked as-is.
    static func excludedDirectoryPaths(forScannedRoot root: URL) -> Set<String> {
        let documents = FunToolsPaths.documents.standardizedFileURL.path
        guard root.standardizedFileURL.path == documents else { return [] }
        return [FunToolsPaths.backups.standardizedFileURL.path]
    }

    // MARK: Folder scan

    /// Scans a user-picked folder (security-scoped) or this
    /// app's Documents and returns the full structured report.
    /// Throws only for a root that cannot be entered at all;
    /// everything the walk meets afterwards is counted in the
    /// report instead of being silently dropped.
    static func scanDetailed(root: URL,
                             control: FunDuplicateScanControl? = nil) throws -> FunDuplicateScanReport {
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw FunToolsError.zh(
                "所选文件夹已无法访问，临时授权可能已失效或文件夹已被移动/删除，请重新选择。",
                "The picked folder is no longer reachable; the temporary grant may have expired or it moved. Pick it again.")
        }
        guard scoped || FileManager.default.isReadableFile(atPath: root.path) else {
            throw FunToolsError.zh(
                "没有读取所选文件夹的权限，临时授权可能已失效，请重新选择该文件夹授权。",
                "No permission to read the picked folder; the temporary grant may have expired. Pick it again to re-grant access.")
        }
        let failures = FailureBox()
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: resourceKeys,
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in
                failures.count += 1
                return true
            }) else {
            throw FunToolsError.zh("无法读取所选文件夹。", "Could not read the selected folder.")
        }
        var report = FunDuplicateScanReport()
        var meta: [String: FunDuplicateFileSnapshot] = [:]
        let bySize = collectCandidates(
            enumerator: enumerator, failures: failures,
            excludedDirectoryPaths: excludedDirectoryPaths(forScannedRoot: root),
            maxFileBytes: nil, control: control,
            report: &report, meta: &meta)
        finishScan(bySize: bySize, meta: meta, control: control, report: &report)
        return report
    }

    /// Backwards-compatible list-only entry point.
    static func scan(root: URL) throws -> [FunDuplicateGroup] {
        try scanDetailed(root: root).groups
    }

    // MARK: Shared walk + staged hashing

    private static let resourceKeys: [URLResourceKey] = [
        .isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey,
        .isDirectoryKey, .contentModificationDateKey,
    ]

    /// Walks one enumerator, grouping candidate files by size.
    /// Every entry the walk meets is accounted for in the
    /// report: candidates counted with their bytes, policy
    /// exclusions counted as skipped, unreadable entries and
    /// directories counted as failed, and reaching the file
    /// budget sets `hitFileLimit` instead of silently ending
    /// the walk the way the pre-fix scan did.
    /// Reference box for enumeration failures: the enumerator's
    /// error handler is an escaping closure and cannot capture
    /// the inout report, so failures land here first and are
    /// folded into the report when the walk ends.
    private final class FailureBox: @unchecked Sendable {
        var count = 0
    }

    private static func collectCandidates(
        enumerator: FileManager.DirectoryEnumerator,
        failures: FailureBox,
        excludedDirectoryPaths: Set<String>,
        maxFileBytes: Int64?,
        control: FunDuplicateScanControl?,
        report: inout FunDuplicateScanReport,
        meta: inout [String: FunDuplicateFileSnapshot]
    ) -> [Int64: [String]] {
        var bySize: [Int64: [String]] = [:]
        defer { report.failedFileCount += failures.count }
        var seen = 0
        while let item = enumerator.nextObject() as? URL {
            seen += 1
            if seen % 256 == 0, control?.isCancelled == true {
                report.cancelled = true
                return bySize
            }
            if report.hitFileLimit || report.cancelled { return bySize }
            let values: URLResourceValues
            do {
                values = try item.resourceValues(forKeys: Set(resourceKeys))
            } catch {
                report.failedFileCount += 1
                continue
            }
            if values.isDirectory == true {
                if excludedDirectoryPaths.contains(item.standardizedFileURL.path) {
                    enumerator.skipDescendants()
                    report.excludedDirectoryCount += 1
                }
                continue
            }
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                report.skippedFileCount += 1
                continue
            }
            guard let size = values.fileSize else {
                report.failedFileCount += 1
                continue
            }
            guard size > 0 else {
                report.skippedFileCount += 1
                continue
            }
            if let maxFileBytes, Int64(size) > maxFileBytes {
                report.skippedFileCount += 1
                continue
            }
            guard report.scannedFileCount < maxFiles else {
                report.hitFileLimit = true
                return bySize
            }
            report.scannedFileCount += 1
            report.scannedByteCount += Int64(size)
            bySize[Int64(size), default: []].append(item.path)
            meta[item.path] = FunDuplicateFileSnapshot(
                path: item.path, size: Int64(size),
                modificationTime: values.contentModificationDate?.timeIntervalSince1970 ?? 0)
        }
        return bySize
    }

    /// Turns size buckets into duplicate groups with staged
    /// hashing: a cheap partial digest (size + head + tail)
    /// first, and the full streaming SHA-256 only for files
    /// whose partial digests collide. Nothing ever loads a
    /// whole file into memory.
    private static func finishScan(
        bySize: [Int64: [String]],
        meta: [String: FunDuplicateFileSnapshot],
        control: FunDuplicateScanControl?,
        report: inout FunDuplicateScanReport
    ) {
        var groups: [FunDuplicateGroup] = []
        for (size, paths) in bySize where paths.count > 1 {
            if control?.isCancelled == true {
                report.cancelled = true
                break
            }
            var byPartial: [String: [String]] = [:]
            for path in paths {
                if control?.isCancelled == true {
                    report.cancelled = true
                    break
                }
                do {
                    let partial = try partialDigest(ofFileAt: path, size: size)
                    byPartial[partial, default: []].append(path)
                } catch {
                    report.failedFileCount += 1
                }
            }
            if report.cancelled { break }
            for (_, samePartial) in byPartial where samePartial.count > 1 {
                var byHash: [String: [String]] = [:]
                for path in samePartial {
                    if control?.isCancelled == true {
                        report.cancelled = true
                        break
                    }
                    do {
                        let hash = try sha256(ofFileAt: path)
                        byHash[hash, default: []].append(path)
                    } catch {
                        report.failedFileCount += 1
                    }
                }
                if report.cancelled { break }
                for (hash, dupes) in byHash where dupes.count > 1 {
                    groups.append(FunDuplicateGroup(
                        sha256: hash, size: size, paths: dupes.sorted()))
                }
            }
            if report.cancelled { break }
        }
        report.groups = groups.sorted { $0.reclaimable > $1.reclaimable }
        report.memberSnapshots = report.groups
            .flatMap(\.paths)
            .compactMap { meta[$0] }
        report.completedAt = Date()
    }

    static func sha256(ofFileAt path: String) throws -> String {
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        return try BackupEngine.sha256Hex {
            try handle.read(upToCount: 1 << 20) ?? Data()
        }
    }

    /// Streaming partial digest over the file size plus its
    /// first and last 256 KB. Identical files always produce
    /// identical partial digests, so a partial mismatch proves
    /// difference; a partial match only earns the full hash.
    static func partialDigest(ofFileAt path: String, size: Int64) throws -> String {
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        // The byte stream fed to the hash is unchanged (size,
        // head window, tail window); the hashing itself goes
        // through BackupEngine's chunked helper so SHA-256 keeps
        // exactly one implementation in the app (ADR-2-08).
        var sizeLE = UInt64(bitPattern: size).littleEndian
        var segments: [Data] = [Data(bytes: &sizeLE, count: MemoryLayout<UInt64>.size)]
        let window = 256 * 1024
        let head = min(size, Int64(window))
        if head > 0 {
            segments.append(try readExactly(handle, count: Int(head)))
        }
        if size > Int64(window) {
            try handle.seek(toOffset: UInt64(size - Int64(window)))
            segments.append(try readExactly(handle, count: window))
        }
        // The chunked helper treats an empty chunk as end of
        // stream, so drop empty segments (an empty window update
        // was a no-op in the byte stream anyway).
        let feed = segments.filter { !$0.isEmpty }
        var next = 0
        return BackupEngine.sha256Hex {
            guard next < feed.count else { return Data() }
            defer { next += 1 }
            return feed[next]
        }
    }

    private static func readExactly(_ handle: FileHandle, count: Int) throws -> Data {
        var data = Data()
        data.reserveCapacity(count)
        while data.count < count {
            guard let chunk = try handle.read(upToCount: count - data.count),
                  !chunk.isEmpty else { break }
            data.append(chunk)
        }
        return data
    }

    // MARK: - Checklist 177: reachable-container duplicate scan
    //
    // A LilaShift-original extension of this finder (no upstream):
    // the same size-then-SHA-256 judgement, applied to the app
    // containers the inventory can reach. Photo-library duplicates
    // are NOT covered — the system photo library is not a plain
    // directory this scan can walk, and the page says so.

    /// Files larger than this are skipped during the container
    /// scan: hashing multi-hundred-megabyte media for a duplicate
    /// check is not worth the battery on device.
    static let containerScanMaxFileBytes: Int64 = 256 * 1024 * 1024

    static func scanContainersDetailed(
        control: FunDuplicateScanControl? = nil
    ) -> FunDuplicateScanReport {
        let entries = ContainerInventory.snapshot()
        let ownBundleID = Bundle.main.bundleIdentifier
        var report = FunDuplicateScanReport()
        var bySize: [Int64: [String]] = [:]
        var meta: [String: FunDuplicateFileSnapshot] = [:]
        for entry in entries {
            if control?.isCancelled == true {
                report.cancelled = true
                break
            }
            if report.hitFileLimit { break }
            let root = URL(fileURLWithPath: entry.path)
            let failures = FailureBox()
            guard let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: resourceKeys,
                options: [.skipsHiddenFiles],
                errorHandler: { _, _ in
                    failures.count += 1
                    return true
                }) else {
                report.containersSkipped += 1
                continue
            }
            report.containersScanned += 1
            // The app's own backup copies live inside its own
            // Documents; never offer them as duplicates.
            let excluded: Set<String> = entry.bundleID == ownBundleID
                ? [FunToolsPaths.backups.standardizedFileURL.path]
                : []
            let found = collectCandidates(
                enumerator: enumerator, failures: failures,
                excludedDirectoryPaths: excluded,
                maxFileBytes: containerScanMaxFileBytes,
                control: control, report: &report, meta: &meta)
            for (size, paths) in found {
                bySize[size, default: []].append(contentsOf: paths)
            }
        }
        // Nothing could be read at all is a failed scan, not an
        // empty one.
        if report.containersScanned == 0, report.containersSkipped > 0 {
            report.failed = true
        }
        // Groups are still computed from whatever was collected;
        // the report's status (limitReached / cancelled) governs
        // how the page may present them.
        finishScan(bySize: bySize, meta: meta, control: control, report: &report)
        return report
    }

    /// Backwards-compatible tuple entry point.
    static func scanContainers() -> (groups: [FunDuplicateGroup], scanned: Int, skipped: Int) {
        let report = scanContainersDetailed()
        return (report.groups, report.containersScanned, report.containersSkipped)
    }

    /// Re-verifies a file immediately before deletion: it must
    /// still exist as a regular non-symlink file with the
    /// group's recorded size and full SHA-256. A file that
    /// changed since the scan is never removed on stale
    /// evidence; the caller records it as failed instead.
    static func verifyForDeletion(path: String, group: FunDuplicateGroup) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard let values = try? url.resourceValues(
                forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, Int64(size) == group.size,
              let hash = try? sha256(ofFileAt: path) else { return false }
        return hash == group.sha256
    }

    /// Deletes ticked copies from a container scan. Same rule as
    /// the folder path: at least one copy per group survives, and
    /// every path must sit inside a container the inventory
    /// reported. Removal goes through the device channel.
    static func deleteContainerCopies(paths: [String], groups: [FunDuplicateGroup]) -> FunDeleteReport {
        var report = FunDeleteReport()
        let roots = ContainerInventory.snapshot().map { $0.path }
        let chosen = Set(paths)
        for group in groups {
            let survivors = group.paths.filter { !chosen.contains($0) }
            guard !survivors.isEmpty else {
                report.failed.append(contentsOf: group.paths.filter { chosen.contains($0) })
                continue
            }
            for path in group.paths where chosen.contains(path) {
                guard roots.contains(where: { path.hasPrefix($0 + "/") }) else {
                    report.failed.append(path)
                    continue
                }
                guard verifyForDeletion(path: path, group: group) else {
                    report.failed.append(path)
                    continue
                }
                do {
                    try Hotd0g.remove(path)
                    guard !Hotd0g.fileExists(path) else { report.failed.append(path); continue }
                    report.deleted += 1
                    report.freedBytes += group.size
                } catch {
                    report.failed.append(path)
                }
            }
        }
        return report
    }

    /// Deletes the chosen extras. Refuses to delete every copy
    /// of a group: at least one path per group must survive.
    /// Every file is re-verified (size + SHA-256) immediately
    /// before removal, so a result whose source changed after
    /// the scan deletes nothing it cannot still prove identical.
    static func delete(paths: [String], groups: [FunDuplicateGroup],
                       root: URL) -> FunDeleteReport {
        var report = FunDeleteReport()
        let chosen = Set(paths)
        for group in groups {
            let survivors = group.paths.filter { !chosen.contains($0) }
            guard !survivors.isEmpty else {
                report.failed.append(contentsOf: group.paths.filter { chosen.contains($0) })
                continue
            }
            for path in group.paths where chosen.contains(path) {
                // Only inside the scanned root, never a symlink target.
                guard path.hasPrefix(root.standardizedFileURL.path + "/") else {
                    report.failed.append(path)
                    continue
                }
                guard verifyForDeletion(path: path, group: group) else {
                    report.failed.append(path)
                    continue
                }
                do {
                    try FileManager.default.removeItem(atPath: path)
                    guard !FileManager.default.fileExists(atPath: path) else {
                        report.failed.append(path)
                        continue
                    }
                    report.deleted += 1
                    report.freedBytes += group.size
                } catch {
                    report.failed.append(path)
                }
            }
        }
        return report
    }
}
