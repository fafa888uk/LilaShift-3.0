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

    private static func douyinDecodeBlock(_ data: Data) -> NSDictionary? {
        guard let plist = douyinToPlist(data) else { return nil }
        let object = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(plist)
        return object as? NSDictionary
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

    private static func douyinReadRow(_ db: OpaquePointer, _ key: String) -> Data? {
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

    /// Reads the master key from a throwaway copy of the DB, so a
    /// status check never touches Douyin's live files (same
    /// approach as the read-only probe).
    private static func douyinMasterState(container: String) -> (on: Bool, locked: Bool)? {
        let dbPath = douyinDBPath(container)
        guard let data = (try? Hotd0g.readOptional(dbPath)) ?? nil else { return nil }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GX-DouyinStatus-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let copy = directory.appendingPathComponent("UnifyStorage.sqlite")
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            try data.write(to: copy, options: .atomic)
        } catch { return nil }
        guard let db = douyinOpenDB(copy.path, readOnly: true) else { return nil }
        defer { sqlite3_close(db) }
        var on = false
        if let row = douyinReadRow(db, douyinStorageRows[0]),
           let dict = douyinDecodeBlock(row) {
            on = douyinBool(dict[douyinMasterKey])
        }
        return (on, douyinHasTriggers(db))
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
            accounts.append(AppGlassAccountStatus(
                id: tag(for: container),
                isOn: state?.on ?? false,
                value: nil,
                locked: state?.locked ?? false,
                hasBackup: FileManager.default.fileExists(
                    atPath: douyinBackupFile(container).path)))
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
            var patched = 0
            for row in douyinStorageRows {
                guard let data = douyinReadRow(db, row),
                      let newData = douyinPatchBlock(data, enabled: enabled)
                else { continue }
                if douyinWriteRow(db, row, newData) { patched += 1 }
            }
            let triggersOK = douyinSetTriggers(db, create: enabled)
            sqlite3_close(db)
            guard patched > 0 else {
                throw AppGlassError.unknownFormat(L("Douyin"))
            }
            guard triggersOK else {
                throw AppGlassError.writeStageFailed(
                    app: L("Douyin"), stage: "triggers",
                    detail: "sqlite trigger update failed")
            }
        }
        let status = try douyinStatus()
        if status.anyOn != enabled {
            throw AppGlassError.verificationFailed(
                enabled
                    ? "Douyin glass keys did not read back as enabled."
                    : "Douyin glass keys did not read back as removed.")
        }
        return status
    }

    // MARK: - Restore

    static func restoreDouyin() throws -> AppGlassStatus {
        let found = try containers(for: AppGlassCatalog.douyin.bundleID)
        guard !found.isEmpty else {
            throw AppGlassError.containerNotFound(L("Douyin"))
        }
        var restored = 0
        for container in found {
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
