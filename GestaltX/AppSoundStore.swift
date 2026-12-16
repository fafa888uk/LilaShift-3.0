// SPDX-License-Identifier: GPL-3.0-only
// App Audio Library store (Stage 13): ported 1:1 from upstream
// GestaltX v1.1.1 (GPL-3.0), with attribution in THIRD_PARTY_NOTICES.md.
// The file-write gate for this store is the same one the launch-image
// store uses (see SecurityEngine.swift header): the `worse_query`
// lease is taken only inside `access`, under a per-app `.writer.lock`,
// and every write is preceded by a verified sibling-`.bak` backup and
// pinned by device+inode+bytes, re-verified before and after the
// write. There is no staged `GestaltDocument` diff for whole-file
// replacement — pinning + re-verification is the equivalent control,
// recorded explicitly here so no reader force-fits this feature into
// the MobileGestalt staging pipeline. Pairing & Device Connection
// (capture guide) is NOT in this stage; see the Stage 13 record.
import Foundation
import Darwin

struct AppSoundSelection: Sendable {
    let entry: AppSoundEntry
    let current: AppSoundDirectory.File
    let duration: Double
    let canRestore: Bool
    /// True when restoring removes the file (it was added by
    /// LilaShift and no original existed), so the confirmation can
    /// state the real outcome instead of a generic "restore".
    let restoreRemovesFile: Bool
}
actor AppSoundStore {
    private let storage: URL
    private let device: String
    private let resolver: (@Sendable (LaunchArtworkApp) throws -> URL)?
    private let groupResolver: (@Sendable (LaunchArtworkApp, String) throws -> URL)?
    private let groupInventory: (@Sendable (LaunchArtworkApp) -> [String])?
    init(storage: URL, device: String, resolver: (@Sendable (LaunchArtworkApp) throws -> URL)? = nil,
         groupResolver: (@Sendable (LaunchArtworkApp, String) throws -> URL)? = nil,
         groupInventory: (@Sendable (LaunchArtworkApp) -> [String])? = nil) {
        self.storage = storage; self.device = device; self.resolver = resolver
        self.groupResolver = groupResolver; self.groupInventory = groupInventory
    }
    private func access<T>(_ app: LaunchArtworkApp, group: String? = nil, _ body: (URL, AppSoundDirectory) throws -> T) throws -> T {
        guard !device.isEmpty, LaunchArtworkDirectory.validIdentifier(app.id) else { throw AppSoundDirectory.changed }
        let folder = storage.appendingPathComponent(app.id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let lock = open(folder.appendingPathComponent(".writer.lock").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        let container: URL
        if let group, let groupResolver { container = try groupResolver(app, group) }
        else if group == nil, let resolver { container = try resolver(app) }
        else {
            #if os(iOS) && !targetEnvironment(simulator)
            let resolved: String?
            if let group { resolved = GXCustomizationAccess.applicationGroupContainers(for: app.id)[group] }
            else { resolved = GXCustomizationAccess.applicationContainer(for: app.id, hint: nil) }
            guard let path = resolved else {
                throw CustomizationFailure("The device container could not be located. Read again.")
            }
            container = URL(fileURLWithPath: path, isDirectory: true)
            // Both resolution routes return another app's containers —
            // its data container, or its own App Group containers under
            // Containers/Shared/AppGroup — already proven by a lease and
            // an identity check inside GXCustomizationAccess, but that
            // lease was released before the path returned. The directory
            // initializer opens the container root, so for a third-party
            // target it must be constructed inside the fresh lease's
            // closure, after the sandbox extension has been consumed,
            // or the open is refused with EPERM. Neither container sits
            // under this app's home or group containers, so the old
            // lexical path gate rejected every third-party target; run
            // the body while holding a fresh lease instead. Our own
            // home directory needs no lease, so its directory is built
            // outside the lease.
            if path == NSHomeDirectory() {
                return try body(container, AppSoundDirectory(container: container))
            }
            var outcome: Result<T, Error>!
            guard GXCustomizationAccess.withLease(for: path, { outcome = Result { try body(container, AppSoundDirectory(container: container)) } }) else {
                throw CustomizationFailure("The device container could not be located. Read again.")
            }
            return try outcome.get()
            #else
            throw CustomizationFailure("Device access is unavailable in the Simulator. Open a plist to explore LilaShift.")
            #endif
        }
        return try body(container, AppSoundDirectory(container: container))
    }
    func scan(_ app: LaunchArtworkApp) throws -> AppSoundDirectory.Scan {
        log("[Audio] scan \(app.id)")
        var files: [AppSoundEntry] = [], partial = false
        do { let scan = try access(app) { _, directory in try directory.scan() }; files = scan.files; partial = scan.partial }
        catch is CancellationError { throw CancellationError() }
        catch { partial = true }
        let groups: [String]
        if let groupInventory { groups = groupInventory(app) }
        else {
            #if os(iOS) && !targetEnvironment(simulator)
            groups = Array(GXCustomizationAccess.applicationGroupContainers(for: app.id).keys)
            #else
            groups = []
            #endif
        }
        for group in groups.sorted() {
            try Task.checkCancellation()
            do {
                let scan = try access(app, group: group) { _, directory in try directory.scan() }
                files.append(contentsOf: scan.files.map { var entry = $0; entry.group = group; return entry })
                partial = partial || scan.partial
            } catch is CancellationError { throw CancellationError() }
            catch { partial = true }
        }
        let result = AppSoundDirectory.Scan(files: files, partial: partial)
        log("[Audio] \(app.id): \(result.files.count) audio files, partial=\(result.partial)")
        return result
    }
    func select(_ entry: AppSoundEntry, app: LaunchArtworkApp) throws -> AppSoundSelection {
        try access(app, group: entry.group) { container, directory in
            let current = try directory.read(entry.path)
            guard current.device == entry.device, current.inode == entry.inode else { throw AppSoundDirectory.changed }
            let info = try AppSoundCodec.inspect(current.data, extension: (entry.path as NSString).pathExtension)
            // Do NOT swallow the error here: ContainerOriginals.read
            // returns nil only when no .bak exists, and throws when a
            // .bak is present but foreign or unverifiable. Treating
            // that throw as "no backup" would silently adopt a foreign
            // backup as the original; selection must fail instead.
            let saved = try directory.original(entry.path, app: app.id)
            // A verified sibling backup is enough to offer restore.
            // The app (or a previous edit) may legitimately have
            // changed the current bytes; the saved original is still
            // the thing the user asked to put back. The ledger only
            // records main-container named overrides (createNamed
            // never writes a group container), so it must not make
            // a same-path App Group file look restorable.
            let ledgerRestore = saved == nil && entry.group == nil
                ? try ledger(app.id).contains(entry.path) : false
            return AppSoundSelection(entry: entry, current: current, duration: info.duration,
                                     canRestore: saved != nil || ledgerRestore,
                                     restoreRemovesFile: saved?.originallyAbsent == true || ledgerRestore)
        }
    }
    func prepare(_ url: URL, selection: AppSoundSelection) throws -> Data {
        let (data, suffix) = try readImport(url)
        return try AppSoundCodec.replacement(data, suffix: suffix, original: selection.current.data,
                                             targetSuffix: (selection.entry.path as NSString).pathExtension)
    }
    func prepareNamed(_ url: URL, name: String) throws -> Data {
        guard Self.validNewName(name) else { throw CustomizationFailure("Enter the notification sound's exact filename, including its extension.") }
        let (data, suffix) = try readImport(url)
        return try AppSoundCodec.namedReplacement(data, suffix: suffix, targetSuffix: (name as NSString).pathExtension)
    }
    static func validNewName(_ name: String) -> Bool {
        !name.hasPrefix(".") && name.utf8.count <= 200 && AppSoundDirectory.validPath("Library/Sounds/" + name)
    }
    /// Same-name overrides created by GestaltX have no original bytes. The
    /// sibling `.bak` marker is the primary record; this small ledger is a
    /// fallback if an app update or container migration drops that marker.
    /// It records main-container overrides only: `createNamed` never
    /// writes an App Group container, so no group entry may consult,
    /// consume, or clear a ledger record for its (same) path.
    private func ledgerURL(_ app: String) -> URL {
        storage.appendingPathComponent(app, isDirectory: true).appendingPathComponent("named-overrides.plist")
    }
    private func ledger(_ app: String) throws -> Set<String> {
        let url = ledgerURL(app)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        // A present but unreadable or corrupt ledger is not an empty
        // one: reading it as empty would let the next write silently
        // drop every recorded override.
        return Set(try PropertyListDecoder().decode([String].self, from: Data(contentsOf: url)))
    }
    private func markLedger(_ app: String, path: String, present: Bool) throws {
        var paths = try ledger(app)
        if present { paths.insert(path) } else { paths.remove(path) }
        let url = ledgerURL(app)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Never swallow a ledger write failure: the caller must learn
        // that the fallback record was not persisted.
        try PropertyListEncoder().encode(Array(paths).sorted()).write(to: url, options: .atomic)
        // Read back: a write that landed differently (or was replaced
        // underneath us) must not be reported as a saved index.
        guard try ledger(app) == paths else {
            throw CustomizationFailure(chinese: "音频索引写入后校验不一致，已保留现状，请重新读取。",
                                       english: "The audio index did not verify after writing. Read again.")
        }
    }
    /// Ledger update that runs after the audio file itself already
    /// changed. Its failure is reported distinctly — the restore or
    /// creation did happen — never as a plain failure that invites a
    /// blind retry against a stale preview.
    private func markLedgerAfterMutation(_ app: String, path: String, present: Bool,
                                         doneChinese: String, doneEnglish: String) throws {
        do { try markLedger(app, path: path, present: present) }
        catch {
            throw CustomizationFailure(
                chinese: doneChinese + "但音频索引更新失败，记录可能与实际不一致，请重新读取核对。",
                english: doneEnglish + " But the audio index could not be updated; the record may not match the files. Read again to verify.")
        }
    }
    private func readImport(_ url: URL) throws -> (Data, String) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let suffix = url.pathExtension.lowercased()
        guard AppSoundDirectory.importExtensions.contains(suffix) else { throw CustomizationFailure("This audio format is not supported.") }
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? Int.max) <= AppSoundDirectory.maximumFile else {
            throw CustomizationFailure("Choose notification audio shorter than 30 seconds and smaller than 32 MB.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: AppSoundDirectory.maximumFile + 1) ?? Data()
        guard data.count <= AppSoundDirectory.maximumFile else {
            throw CustomizationFailure("Choose notification audio shorter than 30 seconds and smaller than 32 MB.")
        }
        return (data, suffix)
    }
    func createNamed(_ name: String, data: Data, app: LaunchArtworkApp) throws {
        guard Self.validNewName(name) else { throw CustomizationFailure("Enter the notification sound's exact filename, including its extension.") }
        _ = try AppSoundCodec.inspect(data, extension: (name as NSString).pathExtension)
        // A corrupt or unreadable index blocks creation before any
        // file is touched: creating first and failing on the index
        // would leave an unrecorded override, and overwriting the
        // index from an empty read would drop every other record.
        _ = try ledger(app.id)
        try access(app) { _, directory in try directory.createNamedSound(name, app: app.id, data: data) }
        try markLedgerAfterMutation(app.id, path: "Library/Sounds/" + name, present: true,
                                    doneChinese: "通知音已创建，",
                                    doneEnglish: "The notification sound was created.")
        log("[Audio] named override saved: \(app.id)/\(name)")
    }
    func apply(_ data: Data, selection: AppSoundSelection, app: LaunchArtworkApp) throws {
        let suffix = (selection.entry.path as NSString).pathExtension
        let output = try AppSoundCodec.inspect(data, extension: suffix)
        let target = try AppSoundCodec.inspect(selection.current.data, extension: suffix)
        guard output.format == target.format, output.sampleRate == target.sampleRate, output.channels == target.channels else {
            throw CustomizationFailure("This audio format is not supported.")
        }
        try access(app, group: selection.entry.group) { container, directory in
            let path = selection.entry.path, current = try directory.read(path)
            guard current.device == selection.current.device, current.inode == selection.current.inode,
                  current.data == selection.current.data else { throw AppSoundDirectory.changed }
            try directory.backup(path, app: app.id, file: current, replacement: data)
            log("[Audio] sibling .bak verified; replacing \(app.id)/\(path)")
            try directory.replace(path, expected: current, data: data)
            log("[Audio] write verified \(app.id)/\(path)")
        }
    }
    func restore(_ selection: AppSoundSelection, app: LaunchArtworkApp) throws {
        // Same preflight as createNamed: an unreadable index stops
        // the restore before the file changes, not after.
        if selection.entry.group == nil { _ = try ledger(app.id) }
        try access(app, group: selection.entry.group) { container, directory in
            let path = selection.entry.path, current = try directory.read(path)
            // Restore re-verifies the exact snapshot the user
            // confirmed, exactly like a normal replacement: if the
            // app (or anyone) changed the file after the preview,
            // stop and ask for a fresh read instead of overwriting
            // the newer modification with the saved original.
            guard current.device == selection.current.device, current.inode == selection.current.inode,
                  current.data == selection.current.data else {
                throw CustomizationFailure(
                    chinese: "预览后这个音频已被修改，未恢复任何内容。请重新读取后再确认恢复。",
                    english: "This sound changed after the preview. Nothing was restored. Read again, then confirm the restore.")
            }
            // Same rule as select: a present-but-unverifiable .bak is
            // a refusal, not "no backup". Only a missing .bak may fall
            // through to the ledger / no-original branches below.
            let saved = try directory.original(path, app: app.id)
            // The ledger covers main-container overrides only. A
            // group file at the same path is a different identity:
            // it must not be deleted as a ledger override, and its
            // restore must not clear the main container's record.
            if saved == nil, selection.entry.group == nil, try ledger(app.id).contains(path) {
                // The marker was lost, but GestaltX created this same-name
                // override and knows the original state was "absent".
                try directory.removeAddedSound(path, expected: current)
                try markLedgerAfterMutation(app.id, path: path, present: false,
                                            doneChinese: "音频已恢复（新增文件已移除），",
                                            doneEnglish: "The audio was restored (the added file was removed).")
                log("[Audio] named override removed via ledger \(app.id)/\(path)")
                return
            }
            guard let saved else {
                throw CustomizationFailure("No saved original was found for this sound. The app may have replaced it after the last edit.")
            }
            if saved.originallyAbsent { try directory.removeAddedSound(path, expected: current) }
            else if current.data != saved.data { try directory.replace(path, expected: current, data: saved.data, mode: saved.mode, protection: saved.protection) }
            // replace/removeAddedSound read back and verify; only
            // then is the index cleared, and its failure is reported
            // as "restored, index stale", never as a failed restore.
            if selection.entry.group == nil {
                try markLedgerAfterMutation(app.id, path: path, present: false,
                                            doneChinese: "原始音频已恢复，",
                                            doneEnglish: "The original audio was restored.")
            }
            log("[Audio] original restored \(app.id)/\(path)")
        }
    }
    private func log(_ message: String) {
        NotificationCenter.default.post(name: Notification.Name("GestaltX.worse_query.log"), object: nil, userInfo: ["message": message])
    }
}
