// SPDX-License-Identifier: GPL-3.0-only
//
//  AppGlassDouyin.swift
//  Douyin Liquid Glass writer: the AWEStorage experiment store.
//
//  Douyin and TikTok share the Aweme storage stack: experiment
//  values live in `Library/AWEStorage/UnifyStorage.sqlite`, table
//  UNIFYTABLE, domain `com.aweme.AWEStorage.foundation`, as
//  NSKeyedArchiver dictionaries, optionally wrapped in a `ttzip`
//  frame (5-byte magic + 1 version byte + a zstd frame). The
//  liquid-glass experiment keys below are the Aweme family's own
//  keys — the same set LiquidGlassHelper (zhosix, GPL-3.0) writes
//  for TikTok, cross-checked 2026-12-25; Douyin's binary carries
//  the same glass UI behind them (full-page glass is shipping on
//  real devices). See THIRD_PARTY_NOTICES.md.
//
//  Writes happen in place through SQLite after the AWEStorage
//  directory is granted, with a pristine whole-file backup taken
//  before the first write (after a WAL checkpoint, so the backup
//  is self-contained). Three `lg_lock_*` triggers keep Douyin's
//  own sync from reverting the rows, mirroring the upstream
//  writer; restore drops them, checkpoints, and lands the backup
//  bytes back. No injection, no re-signing of the target app.
//

import Foundation
import SQLite3

extension AppGlassStore {

    // MARK: - Douyin constants

    static let douyinStorageDomain = "com.aweme.AWEStorage.foundation"

    /// Rows of UNIFYTABLE that carry experiment dictionaries.
    static let douyinStorageRows = [
        "com.aweme.abtestManager.persistDataKey",
        "aweme.snssdk.com.v1.settings",
        "com.aweme.TTKLibraCommonManager.groupData",
        "com.aweme.abtestManager.persistDataKey.launcing",
    ]

    /// The master switch the status check reads.
    static let douyinMasterKey = "ttk_tabbar_liquid_glass_enabled"

    /// The Aweme liquid-glass experiment keys (30).
    static let douyinGlassKeys = [
        "ttk_tabbar_liquid_glass_enabled",
        "ttk_tabbar_non_fullscreen_liquid_glass_enabled",
        "ttk_tabbar_fold_screen_liquid_glass_enabled",
        "ttk_tabbar_liquid_glass_deferred_page_switch_enabled",
        "ttk_tabbar_liquid_glass_fix",
        "ttk_tabbar_liquid_glass_plus_button_size_fix",
        "ttk_tabbar_liquid_glass_launch_opt",
        "uses_liquid_glass_tabbar",
        "is_liquid_glass_tabbar",
        "is_liquid_glass_tab_bar_allowed",
        "tux_liquid_glass_enabled",
        "enable_big_card_liquid_glass",
        "feed_standard_button_enable_liquid_glass",
        "feed_tag_liquid_glass_enabled",
        "inbox_liquid_glass_loadmore_inset_fix",
        "ec_mix_mall_liquid_glass_enabled",
        "ec_pdp_store_v2_enable_liquid_glass",
        "live_ec_prompt_card_liquid_glass",
        "result_liquid_glass_enabled",
        "social_iap_liquid_glass_enable",
        "social_iap_liquid_glass_interactive_enable",
        "story_fix_viewerlist_relation_button_liquid_glass",
        "story_guide_card_like_liquid_glass",
        "story_liquid_glass_image_bottom_blur",
        "story_liquid_glass_video_bottom_placeholder",
        "studio_music_detail_bottom_button_liquid_glass",
        "studio_text_editor_adapt_liquid_glass",
        "ug_feed_card_liquid_glass_enable",
        "should_survey_use_liquid_glass",
        "enable_liquid_glass_smaller_450",
    ]

    private static let douyinSQLiteTransient = unsafeBitCast(
        -1, to: sqlite3_destructor_type.self)

    private static func douyinDBPath(_ container: String) -> String {
        container + "/Library/AWEStorage/UnifyStorage.sqlite"
    }

    private static func douyinStorageDir(_ container: String) -> String {
        container + "/Library/AWEStorage"
    }

    private static func douyinBackupFile(_ container: String) -> URL {
        backupDirectory(appID: "douyin", tag: tag(for: container))
            .appendingPathComponent("UnifyStorage.sqlite.orig")
    }

    // MARK: - Blob decoding (bplist / ttzip)

    /// Unwraps a stored block to its bplist bytes: plain bplist
    /// passes through, a `ttzip` frame is zstd-decompressed.
    private static func douyinToPlist(_ data: Data) -> Data? {
        if data.starts(with: Data("bplist00".utf8)) { return data }
        if data.starts(with: Data("ttzip".utf8)) {
            return douyinDecompressTTZip(data)
        }
        return nil
    }

    private static func douyinDecompressTTZip(_ data: Data) -> Data? {
        guard data.count > 8 else { return nil }
        let frame = data.subdata(in: 6..<data.count)
        let size = frame.withUnsafeBytes { raw -> UInt64 in
            guard let base = raw.baseAddress else { return 0 }
            return ZSTD_getFrameContentSize(base, raw.count)
        }
        guard size > 16, size < 128 * 1024 * 1024 else { return nil }
        var out = Data(count: Int(size))
        let result = out.withUnsafeMutableBytes { dst -> Int in
            frame.withUnsafeBytes { src -> Int in
                guard let d = dst.baseAddress, let s = src.baseAddress
                else { return -1 }
                return ZSTD_decompress(d, dst.count, s, src.count)
            }
        }
        guard result == Int(size), ZSTD_isError(result) == 0 else { return nil }
        return out
    }

    /// Internal (not private) so probe v2 can decode rows
    /// through the exact code path the writer uses.
    static func douyinDecodeBlock(_ data: Data) -> NSDictionary? {
        guard let plist = douyinToPlist(data) else { return nil }
        let object = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(plist)
        return object as? NSDictionary
    }

    /// What a ttzip frame declares as its content size
    /// (60000017 probe v2): a fixed size, the streaming marker
    /// (frame written without a content-size field —
    /// ZSTD_CONTENTSIZE_UNKNOWN), or not-a-frame
    /// (ZSTD_CONTENTSIZE_ERROR). The decompressor above rejects
    /// the unknown case today because it sizes its output
    /// buffer from this value; whether real Douyin rows arrive
    /// in that shape is exactly what the probe must answer
    /// before the write path is extended.
    enum DouyinTTZipSize: Equatable {
        case size(UInt64)
        case unknown
        case error
    }

    static func douyinTTZipContentSize(_ data: Data) -> DouyinTTZipSize? {
        guard data.starts(with: Data("ttzip".utf8)), data.count > 8 else { return nil }
        let frame = data.subdata(in: 6..<data.count)
        let raw = frame.withUnsafeBytes { bytes -> UInt64 in
            guard let base = bytes.baseAddress else { return UInt64.max - 1 }
            return ZSTD_getFrameContentSize(base, bytes.count)
        }
        if raw == UInt64.max { return .unknown }        // ZSTD_CONTENTSIZE_UNKNOWN
        if raw == UInt64.max - 1 { return .error }      // ZSTD_CONTENTSIZE_ERROR
        return .size(raw)
    }

    /// Which stage of unwrapping a stored block fails at, for
    /// the write trace and probe v2 (60000017). "ok" when the
    /// block decodes to a dictionary.
    static func douyinDecodeStage(_ data: Data) -> String {
        if data.starts(with: Data("bplist00".utf8)) {
            return douyinDecodeBlock(data) != nil ? "ok" : "unarchive failed"
        }
        if data.starts(with: Data("ttzip".utf8)) {
            guard douyinDecompressTTZip(data) != nil else {
                switch douyinTTZipContentSize(data) {
                case .unknown:
                    return "ttzip decompress failed (streaming frame, no content size)"
                case .error:
                    return "ttzip decompress failed (not a zstd frame)"
                case .size(let declared):
                    return "ttzip decompress failed (declared size \(declared))"
                case nil:
                    return "ttzip decompress failed"
                }
            }
            return douyinDecodeBlock(data) != nil
                ? "ok" : "unarchive failed after ttzip decompress"
        }
        return "unknown magic (first bytes: \(douyinHexPrefix(data, 8)))"
    }

    static func douyinHexPrefix(_ data: Data, _ count: Int) -> String {
        data.prefix(count).map { String(format: "%02x", $0) }.joined(separator: " ")
    }

    static func douyinASCII(_ data: Data) -> String {
        String(data.map { byte -> Character in
            (byte >= 0x20 && byte < 0x7f) ? Character(UnicodeScalar(byte)) : "."
        })
    }

    private static func douyinBool(_ value: Any?) -> Bool {
        if let number = value as? NSNumber { return number.boolValue }
        if let string = value as? String {
            let lower = string.lowercased()
            return lower == "true" || lower == "1" || lower == "yes"
        }
        return false
    }

    /// Sets (enable) or removes (disable) the glass keys in one
    /// experiment block. Re-archives as a plain bplist; the
    /// AWEStorage reader accepts bplist in place of a ttzip frame
    /// (the upstream TikTok writer relies on the same behaviour).
    /// Internal (not private) so the unit tests can pin the
    /// round-trip, like the probe helpers.
    static func douyinPatchBlock(_ data: Data, enabled: Bool) -> Data? {
        guard let dict = douyinDecodeBlock(data) else { return nil }
        let mutable = NSMutableDictionary(dictionary: dict)
        if enabled {
            for key in douyinGlassKeys { mutable[key] = NSNumber(value: true) }
        } else {
            for key in douyinGlassKeys { mutable.removeObject(forKey: key) }
        }
        let out = try? NSKeyedArchiver.archivedData(
            withRootObject: NSDictionary(dictionary: mutable),
            requiringSecureCoding: false)
        guard let out, out.count > 16 else { return nil }
        return out
    }

    // MARK: - SQLite row access

    private static func douyinOpenDB(_ path: String, readOnly: Bool) -> OpaquePointer? {
        var db: OpaquePointer?
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK, let db
        else {
            if let db { sqlite3_close(db) }
            return nil
        }
        sqlite3_busy_timeout(db, 3000)
        return db
    }

    /// Internal (not private) so probe v2 reads rows through
    /// the writer's own query.
    static func douyinReadRow(_ db: OpaquePointer, _ key: String) -> Data? {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(
                db,
                "SELECT DATA FROM UNIFYTABLE WHERE DOMAIN=?1 AND KEY=?2",
                -1, &statement, nil) == SQLITE_OK,
              let statement else { return nil }
        sqlite3_bind_text(statement, 1, douyinStorageDomain, -1, douyinSQLiteTransient)
        sqlite3_bind_text(statement, 2, key, -1, douyinSQLiteTransient)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        let count = Int(sqlite3_column_bytes(statement, 0))
        guard count > 0, let blob = sqlite3_column_blob(statement, 0) else { return nil }
        return Data(bytes: blob, count: count)
    }

    private static func douyinWriteRow(
        _ db: OpaquePointer, _ key: String, _ data: Data
    ) -> Bool {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(
                db,
                "UPDATE UNIFYTABLE SET DATA=?1 WHERE DOMAIN=?2 AND KEY=?3",
                -1, &statement, nil) == SQLITE_OK,
              let statement else { return false }
        let rc = data.withUnsafeBytes { raw -> Int32 in
            sqlite3_bind_blob(statement, 1, raw.baseAddress,
                              Int32(data.count), douyinSQLiteTransient)
            sqlite3_bind_text(statement, 2, douyinStorageDomain, -1, douyinSQLiteTransient)
            sqlite3_bind_text(statement, 3, key, -1, douyinSQLiteTransient)
            return sqlite3_step(statement)
        }
        return rc == SQLITE_DONE && sqlite3_changes(db) > 0
    }

    /// The anti-revert lock: triggers that make Douyin's own
    /// writes to the four experiment rows no-ops while enabled.
    @discardableResult
    private static func douyinSetTriggers(_ db: OpaquePointer, create: Bool) -> Bool {
        if create {
            let keys = douyinStorageRows.map { "'\($0)'" }.joined(separator: ",")
            let whenNew = "NEW.DOMAIN='\(douyinStorageDomain)' AND NEW.KEY IN (\(keys))"
            let whenOld = "OLD.DOMAIN='\(douyinStorageDomain)' AND OLD.KEY IN (\(keys))"
            let sqls = [
                "CREATE TRIGGER IF NOT EXISTS lg_lock_ins BEFORE INSERT ON UNIFYTABLE WHEN \(whenNew) BEGIN SELECT RAISE(IGNORE); END",
                "CREATE TRIGGER IF NOT EXISTS lg_lock_upd BEFORE UPDATE ON UNIFYTABLE WHEN \(whenOld) BEGIN SELECT RAISE(IGNORE); END",
                "CREATE TRIGGER IF NOT EXISTS lg_lock_del BEFORE DELETE ON UNIFYTABLE WHEN \(whenOld) BEGIN SELECT RAISE(IGNORE); END",
            ]
            for sql in sqls where sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
                return false
            }
            return true
        }
        var ok = true
        for name in ["lg_lock_ins", "lg_lock_upd", "lg_lock_del"] {
            if sqlite3_exec(db, "DROP TRIGGER IF EXISTS \(name)", nil, nil, nil) != SQLITE_OK {
                ok = false
            }
        }
        return ok
    }

    private static func douyinHasTriggers(_ db: OpaquePointer) -> Bool {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(
                db,
                "SELECT COUNT(*) FROM sqlite_master WHERE type='trigger' AND name LIKE 'lg_lock_%'",
                -1, &statement, nil) == SQLITE_OK,
              let statement,
              sqlite3_step(statement) == SQLITE_ROW else { return false }
        return sqlite3_column_int(statement, 0) > 0
    }

    private static func douyinCheckpoint(_ db: OpaquePointer) {
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA wal_checkpoint(TRUNCATE)",
                              -1, &statement, nil) == SQLITE_OK,
           let statement {
            _ = sqlite3_step(statement)
        }
        sqlite3_finalize(statement)
    }

    // MARK: - Status

    /// Reads the master state straight from the live DB with a
    /// read-only open (the caller granted the storage directory
    /// first). 60000017: the old implementation copied the whole
    /// file out through the shim and read only row 0 of the
    /// copy — the copy could miss WAL-resident rows, and a row-0
    /// decode failure read as "off" even when another row
    /// carried the master key as on, which is how a successful
    /// write verified as failed on a real device. The state is
    /// per-row now: `on` is true when ANY experiment row decodes
    /// with the master key true — the same rule the write path
    /// verifies with.
    private static func douyinMasterState(container: String) -> (on: Bool, locked: Bool)? {
        guard let db = douyinOpenDB(douyinDBPath(container), readOnly: true) else { return nil }
        defer { sqlite3_close(db) }
        var on = false
        for row in douyinStorageRows {
            guard let data = douyinReadRow(db, row),
                  let dict = douyinDecodeBlock(data) else { continue }
            if douyinBool(dict[douyinMasterKey]) { on = true }
        }
        return (on, douyinHasTriggers(db))
    }

    /// The ported GlassForSlabs writer (Upstream/ZBTikTokStore,
    /// GPL-3.0) governs containers whose Douyin install carries
    /// the ab_chunk auxiliary store: it syncs the UnifyStorage
    /// rows and the chunk / __metadata pair together in one
    /// transaction, which the legacy sqlite-only writer below
    /// never did (see upstream-port-inventory-20261226.md, D2).
    static func douyinUpstreamStorePresent(_ container: String) -> Bool {
        let dir = container + "/Documents/infra-filestorage/ab_chunk/regular"
        try? Hotd0g.grant(dir)
        let fm = FileManager.default
        return fm.fileExists(atPath: dir + "/com.aweme.TTKLibraCommonManager.groupData.chunk")
            && fm.fileExists(atPath: dir + "/__metadata")
    }

    /// Legacy lg_lock_* triggers (the pre-port writer's
    /// anti-revert lock) would silently RAISE(IGNORE) the
    /// ported writer's UPDATEs on the same rows, so they are
    /// dropped before the ported writer runs on a container.
    private static func douyinDropLegacyTriggers(_ container: String) {
        guard let db = douyinOpenDB(douyinDBPath(container), readOnly: false)
        else { return }
        _ = douyinSetTriggers(db, create: false)
        sqlite3_close(db)
    }

    static func douyinStatus() throws -> AppGlassStatus {
        let found = try containers(for: AppGlassCatalog.douyin.bundleID)
        guard !found.isEmpty else {
            throw AppGlassError.containerNotFound(L("Douyin"))
        }
        var accounts: [AppGlassAccountStatus] = []
        for container in found {
            try Hotd0g.grant(douyinStorageDir(container))
            let state = douyinMasterState(container: container)
            // When rocksdb holds copies of the experiment
            // dictionary it is the live store, so its census
            // — not the legacy sqlite file's — decides the
            // switch state the page shows.
            var isOn = state?.on ?? false
            let rocksCopies = douyinRocksDBCopies(container: container)
            if !rocksCopies.isEmpty {
                isOn = rocksCopies.contains { $0.census.masterOn == true }
            }
            var locked = state?.locked ?? false
            var hasBackup = FileManager.default.fileExists(
                atPath: douyinBackupFile(container).path)
                || douyinRocksDBHasBackup(container: container)
            // Ported-writer containers report through the
            // writer's own cross-store consistency inspection
            // instead of the legacy row-0 state (inventory D4).
            if rocksCopies.isEmpty, douyinUpstreamStorePresent(container) {
                let log = NSMutableString()
                let r = ZBTikTokStore.inspect(withLog: log)
                FacetLog.shared.append("[douyin-upstream] inspect\n\(log)")
                if r.ok {
                    isOn = (r.info["enabled"] as? NSNumber)?.boolValue ?? isOn
                    locked = false
                    hasBackup = hasBackup
                        || ((r.info["canRestore"] as? NSNumber)?.boolValue ?? false)
                }
            }
            accounts.append(AppGlassAccountStatus(
                id: tag(for: container),
                isOn: isOn,
                value: nil,
                locked: locked,
                hasBackup: hasBackup))
        }
        return AppGlassStatus(accounts: accounts)
    }

    // MARK: - Enable / disable

    static func setDouyinEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        let found = try containers(for: AppGlassCatalog.douyin.bundleID)
        guard !found.isEmpty else {
            throw AppGlassError.containerNotFound(L("Douyin"))
        }
        for container in found {
            try Hotd0g.grant(douyinStorageDir(container))
            // rocksdb first: probe v3/v4 (2026-12-25, three
            // devices) settled that Douyin's live AB store is
            // AWEStorage/rocksdb and this sqlite file is a
            // legacy copy on current installs. When a copy of
            // the experiment dictionary lives in rocksdb, the
            // rocksdb writer governs — patching the sqlite
            // copy as well would report success from a store
            // the app no longer reads. The rocksdb route
            // throws its honest refusals before any write;
            // only when rocksdb holds no copy at all does the
            // legacy sqlite path below run (older installs).
            if try douyinRocksDBApply(container: container, enabled: enabled) {
                continue
            }
            // Ported GlassForSlabs writer: when the ab_chunk
            // auxiliary store exists it is a live copy of the
            // same experiment data, and only the five-point
            // sync (rows + chunk + metadata, nested config
            // group, original encapsulation) has real-device
            // proof behind it. Legacy triggers come off first
            // so they cannot eat the writer's UPDATEs.
            if douyinUpstreamStorePresent(container) {
                douyinDropLegacyTriggers(container)
                let log = NSMutableString()
                let r = ZBTikTokStore.setEnabled(enabled, log: log)
                FacetLog.shared.append(
                    "[douyin-upstream] setEnabled(\(enabled))\n\(log)")
                guard r.ok else {
                    throw AppGlassError.writeStageFailed(
                        app: L("Douyin"), stage: "upstream writer",
                        detail: r.message)
                }
                continue
            }
            let dbPath = douyinDBPath(container)
            guard let db = douyinOpenDB(dbPath, readOnly: false) else {
                throw AppGlassError.accessFailed(
                    L("Could not open Douyin's experiment store. Fully quit Douyin and try again."))
            }
            // A pristine, self-contained backup before the first
            // write: checkpoint first so no rows live only in the
            // WAL, then copy the file bytes out.
            let backupFile = douyinBackupFile(container)
            if enabled,
               !FileManager.default.fileExists(atPath: backupFile.path) {
                douyinCheckpoint(db)
                guard let original = (try? Hotd0g.readOptional(dbPath)) ?? nil
                else {
                    sqlite3_close(db)
                    throw AppGlassError.cacheNotFound(L("Douyin"))
                }
                do {
                    try FileManager.default.createDirectory(
                        at: backupFile.deletingLastPathComponent(),
                        withIntermediateDirectories: true)
                    try original.write(to: backupFile, options: .atomic)
                } catch {
                    sqlite3_close(db)
                    throw AppGlassError.backupFailed(
                        app: L("Douyin"), detail: error.localizedDescription)
                }
            }
            // Per-row trace (60000017): the old loop skipped a
            // row silently at three different points, so a
            // patched=0 or a failed verify carried no evidence
            // about which row or which stage was responsible.
            var patched = 0
            var trace: [String] = []
            for row in douyinStorageRows {
                guard let data = douyinReadRow(db, row) else {
                    trace.append("\(row): row missing")
                    continue
                }
                guard let newData = douyinPatchBlock(data, enabled: enabled) else {
                    trace.append("\(row): decode failed (\(douyinDecodeStage(data)))")
                    continue
                }
                if douyinWriteRow(db, row, newData) {
                    patched += 1
                    trace.append("\(row): patched")
                } else {
                    trace.append("\(row): UPDATE matched no row or failed")
                }
            }
            let triggersOK = douyinSetTriggers(db, create: enabled)
            // Read back on the SAME connection before closing
            // (60000017), with the per-row rule the status path
            // uses: the old flow closed, re-read through a
            // row-0-only copy, and compared — a good write could
            // verify as failed.
            var verified = false
            if patched > 0 {
                var anyOn = false
                for row in douyinStorageRows {
                    guard let data = douyinReadRow(db, row),
                          let dict = douyinDecodeBlock(data) else { continue }
                    if douyinBool(dict[douyinMasterKey]) { anyOn = true }
                }
                verified = anyOn == enabled
            }
            sqlite3_close(db)
            for line in trace {
                FacetLog.shared.append("[douyin] \(line)")
            }
            guard patched > 0 else {
                throw AppGlassError.unknownFormat(L("Douyin"))
            }
            guard triggersOK else {
                throw AppGlassError.writeStageFailed(
                    app: L("Douyin"), stage: "triggers",
                    detail: "sqlite trigger update failed")
            }
            guard verified else {
                // No restore runs on this path, so the error
                // must not claim one (60000017): the shared
                // verificationFailed copy says "the original
                // files were restored", which is only true for
                // the writers that roll back before throwing.
                throw AppGlassError.douyinVerificationFailed(
                    detail: trace.joined(separator: "; "))
            }
        }
        return try douyinStatus()
    }

    // MARK: - Restore

    static func restoreDouyin() throws -> AppGlassStatus {
        let found = try containers(for: AppGlassCatalog.douyin.bundleID)
        guard !found.isEmpty else {
            throw AppGlassError.containerNotFound(L("Douyin"))
        }
        var restored = 0
        for container in found {
            // The rocksdb route's backups restore alongside
            // the sqlite one, so Restore returns every store
            // the enable path may have patched.
            try? Hotd0g.grant(douyinStorageDir(container))
            if douyinRocksDBRestoreLatest(container: container) > 0 {
                restored += 1
            }
            // Ported writer's baseline restore takes precedence
            // over the legacy whole-file backup on containers it
            // governs; with no upstream baseline, fall through
            // to the legacy restore below.
            if douyinUpstreamStorePresent(container) {
                let log = NSMutableString()
                let r = ZBTikTokStore.restoreLog(log)
                FacetLog.shared.append("[douyin-upstream] restore\n\(log)")
                if r.ok {
                    restored += 1
                    continue
                }
            }
            let backupFile = douyinBackupFile(container)
            guard let original = try? Data(contentsOf: backupFile) else { continue }
            try Hotd0g.grant(douyinStorageDir(container))
            let dbPath = douyinDBPath(container)
            // Neutralise the live store before landing the backup
            // bytes: drop the lock triggers and fold the WAL into
            // the main file, then remove the sidecars so no stale
            // frames replay over the restored file.
            if let db = douyinOpenDB(dbPath, readOnly: false) {
                _ = douyinSetTriggers(db, create: false)
                douyinCheckpoint(db)
                sqlite3_close(db)
            }
            try Hotd0g.writeVerified(dbPath, original, creating: false)
            try? Hotd0g.remove(dbPath + "-wal")
            try? Hotd0g.remove(dbPath + "-shm")
            try? FileManager.default.removeItem(at: backupFile)
            restored += 1
        }
        guard restored > 0 else { throw AppGlassError.noBackup(L("Douyin")) }
        return try douyinStatus()
    }
}
