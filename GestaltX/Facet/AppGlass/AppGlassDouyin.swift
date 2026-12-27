// SPDX-License-Identifier: GPL-3.0-only
//
//  AppGlassDouyin.swift
//  Douyin Liquid Glass writer: the AWEStorage experiment store.
//
//  Douyin and TikTok share the Aweme storage stack: experiment
//  values live in `Library/AWEStorage/UnifyStorage.sqlite`, table
//  UNIFYTABLE, domain `com.aweme.AWEStorage.foundation`, as
//  NSKeyedArchiver dictionaries, optionally wrapped in a `ttzip`
//  frame (5-byte magic + 1 version byte + a zstd frame).
//
//  Since the 2026-12-26 correction
//  (douyin-native-opensource-20261226.md, C1/C2), the sqlite
//  route writes exclusively through the ported
//  GlassForSlabs/GlassAssistant writer (Upstream/ZBTikTokStore):
//  it patches only the boolean subkeys of the nested
//  `ttk_tabbar_liquid_glass_config` group inside each archive —
//  the shape the reader actually reads, per GlassAssistant's
//  real-device findings — with persistDataKey mandatory and the
//  remaining landing points synced by existence. Evidence
//  boundary (60000026): GlassAssistant's real-device findings
//  were made with the upstream implementation writing through
//  its own route; they are a lead for WHERE the reader reads,
//  not proof that a LilaShift write changes the stock app's
//  rendered UI. LilaShift's read-back verifies configuration
//  values only — the rendered interface, cold-start retention
//  and post-restore interface remain device-unverified, and
//  the UI copy says so. The 30-key
//  flat table below is LiquidGlassHelper's (zhosix, GPL-3.0)
//  TikTok-inferred set with no Douyin-side evidence; it is
//  retained for probe observation and the rocksdb census only
//  and is no longer a write path or a success criterion on this
//  route. The legacy whole-file backup restore below remains
//  as the fallback for containers the ported writer has no
//  baseline for. The `lg_lock_*` triggers were the pre-port
//  writer's anti-revert lock; the write path no longer creates
//  them, and they are dropped before the ported writer runs so
//  they cannot eat its UPDATEs. No injection, no re-signing of
//  the target app. See THIRD_PARTY_NOTICES.md.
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

    /// Legacy flat master key from the LiquidGlassHelper
    /// TikTok table. Read-only observation for the probe; the
    /// sqlite route's state comes from the ported writer's
    /// group-key inspection, not from this key.
    static let douyinMasterKey = "ttk_tabbar_liquid_glass_enabled"

    /// The nested experiment group the Aweme reader reads its
    /// tab-bar liquid-glass configuration from (GlassAssistant
    /// real-device finding; correction C1). The ported writer
    /// patches its boolean subkeys in each archive: the first
    /// two since the port, the third since 60000029 (below).
    static let douyinGroupKey = "ttk_tabbar_liquid_glass_config"
    static let douyinGroupSubkeys = [
        "ttk_tabbar_liquid_glass_enabled",
        "ttk_tabbar_non_fullscreen_liquid_glass_enabled",
        "ttk_tabbar_liquid_glass_full_bar_background_tabs",
    ]

    /// Group subkey attested on the TikTok side (correction
    /// C8). Observe-only through 60000028; promoted into the
    /// written set in 60000029 after probe v6 on two devices
    /// (iOS 27.0.1 / 27.3.1, Douyin 41.6.0) proved the
    /// ab_chunk store absent and the two-key group write
    /// retained across cold starts yet without rendered
    /// effect — this key is the last untested file-side
    /// landing point. It stays a separate constant because
    /// the probe reports it individually. Whether writing it
    /// changes the rendered UI is still device-unverified.
    static let douyinCandidateKey =
        "ttk_tabbar_liquid_glass_full_bar_background_tabs"

    /// LiquidGlassHelper's TikTok-inferred flat key table (30).
    /// Observation only on the sqlite route (probe reports and
    /// the rocksdb census); NOT written by this route — the
    /// reader reads the nested group above, not top-level keys.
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

    /// The pre-port writer's anti-revert lock: triggers that
    /// make Douyin's own writes to the four experiment rows
    /// no-ops while enabled. The ported write path never
    /// creates them (the upstream writer keeps no such lock);
    /// this remains so existing installs can be detected
    /// (`douyinHasTriggers`) and the triggers dropped before
    /// the ported writer or a restore runs.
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
    /// per-row: `on` is true when ANY experiment row decodes
    /// with the flat master key true. Since the group-key
    /// correction this is only the fallback observation (and
    /// the source of the `locked` trigger signal): the status
    /// path prefers the ported writer's group-key inspection
    /// whenever the sqlite store is present.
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

    /// The ported GlassForSlabs/GlassAssistant writer
    /// (Upstream/ZBTikTokStore, GPL-3.0) governs every container
    /// that carries the sqlite store at all. It originally gated
    /// on the ab_chunk auxiliary pair being present; after the
    /// existence correction (C2) it syncs whichever landing
    /// points exist — persistDataKey mandatory, groupData /
    /// settings / ab_chunk by existence — so the gate is now
    /// just the database file itself.
    static func douyinSQLiteStorePresent(_ container: String) -> Bool {
        FileManager.default.fileExists(atPath: douyinDBPath(container))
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
            var locked = state?.locked ?? false
            var hasBackup = FileManager.default.fileExists(
                atPath: douyinBackupFile(container).path)
                || douyinRocksDBHasBackup(container: container)
            // Honest state determination (60000026): every
            // branch must produce either a state read from the
            // store that actually governs, or an explicit
            // unknown. The previous code defaulted to "off"
            // whenever the database could not be opened, the
            // rocksdb census lacked the master key, or the
            // upstream inspection failed — a read failure is
            // not evidence the switch is off.
            var isOn = false
            var stateKnown = true
            var stateNote: String? = nil
            let scan = douyinRocksDBScan(container: container)
            if !scan.copies.isEmpty {
                // When rocksdb holds copies of the experiment
                // dictionary it is the live store, so its
                // census — judged by the same predicate the
                // writer verifies against — decides the state.
                if let aggregated = DouyinRocksPatcher.aggregatedState(scan.copies) {
                    isOn = aggregated
                } else {
                    stateKnown = false
                    stateNote = LilaCopy.localized(
                        "rocksdb 副本状态不一致或玻璃键不完整，无法判定开关状态（未判定为关闭）。",
                        "The rocksdb copies disagree or the glass key set is incomplete; the switch state cannot be determined (not treated as off).")
                }
                if !scan.unreadable.isEmpty {
                    let caveat = LilaCopy.localized(
                        "另有 \(scan.unreadable.count) 个 rocksdb 文件读取失败，普查可能不完整。",
                        "\(scan.unreadable.count) rocksdb file(s) could not be read; the census may be incomplete.")
                    stateNote = stateNote.map { $0 + " " + caveat } ?? caveat
                }
            } else if !scan.unreadable.isEmpty {
                // The rocksdb directory has files but none
                // could be read: falling back to the sqlite
                // state here could name the wrong store as
                // governing, so the state is unknown.
                stateKnown = false
                stateNote = LilaCopy.localized(
                    "rocksdb 文件读取失败（\(scan.unreadable.count) 个），无法判定开关状态（未判定为关闭）。",
                    "rocksdb files could not be read (\(scan.unreadable.count)); the switch state cannot be determined (not treated as off).")
            } else if douyinSQLiteStorePresent(container) {
                // Containers carrying the sqlite store report
                // through the ported writer's own group-key
                // inspection instead of the legacy flat-key
                // state. A failed inspection is unknown, not
                // the stale flat-key fallback.
                let log = NSMutableString()
                let r = ZBTikTokStore.inspect(withLog: log)
                FacetLog.shared.append("[douyin-upstream] inspect\n\(log)")
                if r.ok {
                    isOn = (r.info["enabled"] as? NSNumber)?.boolValue ?? false
                    locked = false
                    hasBackup = hasBackup
                        || ((r.info["canRestore"] as? NSNumber)?.boolValue ?? false)
                } else {
                    stateKnown = false
                    stateNote = LilaCopy.localized(
                        "实验存储普查失败，无法判定开关状态（未判定为关闭）：\(r.message)",
                        "The experiment store inspection failed; the switch state cannot be determined (not treated as off): \(r.message)")
                }
            } else if let state {
                // Legacy observation only: a readable sqlite
                // file without the store the ported writer
                // governs (no rocksdb copies, no sqlite store
                // marker) — report its flat-key state.
                isOn = state.on
            } else {
                stateKnown = false
                stateNote = LilaCopy.localized(
                    "未找到可读的抖音实验存储（sqlite 与 rocksdb 均不可读），无法判定开关状态（未判定为关闭）。",
                    "No readable Douyin experiment store (sqlite and rocksdb both unreadable); the switch state cannot be determined (not treated as off).")
            }
            accounts.append(AppGlassAccountStatus(
                id: tag(for: container),
                isOn: isOn,
                value: nil,
                locked: locked,
                hasBackup: hasBackup,
                stateKnown: stateKnown,
                stateNote: stateNote))
        }
        return AppGlassStatus(accounts: accounts)
    }

    // MARK: - Enable / disable

    static func setDouyinEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        let found = try containers(for: AppGlassCatalog.douyin.bundleID)
        guard !found.isEmpty else {
            throw AppGlassError.containerNotFound(L("Douyin"))
        }
        // Per-container accounting (60000026): with several
        // containers, one container's failure must not erase
        // the fact that another was already written, and a
        // partial write must never be reported as a clean
        // success or a clean failure. Failures are collected
        // and every container is attempted.
        var written = 0
        var failures: [Error] = []
        for container in found {
            do {
                try setDouyinEnabled(container: container, enabled: enabled)
                written += 1
            } catch {
                failures.append(error)
            }
        }
        if !failures.isEmpty {
            if written == 0 { throw failures[0] }
            let details = failures.map(\.localizedDescription)
                .joined(separator: "；")
            throw AppGlassError.underlying(LilaCopy.localized(
                "抖音部分完成：\(written) 个容器已写入，\(failures.count) 个失败：\(details)。已写入的部分可用本页「恢复」还原。",
                "Douyin partially done: \(written) container(s) written, \(failures.count) failed: \(details). Use Restore on this page to undo the written part."))
        }
        return try douyinStatus()
    }

    private static func setDouyinEnabled(container: String, enabled: Bool) throws {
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
            // sqlite path below run.
            if try douyinRocksDBApply(container: container, enabled: enabled) {
                return
            }
            // Ported GlassForSlabs/GlassAssistant writer: the
            // only sqlite write path since the 2026-12-26
            // correction (C1/C2). It patches the nested group
            // key's two boolean subkeys — persistDataKey
            // mandatory, groupData / settings / ab_chunk synced
            // by existence — and keeps the original
            // encapsulation. The legacy writer that used to run
            // here wrote the 30-key TikTok-inferred flat table
            // at the archives' top level and verified against
            // the flat master key; that table has no Douyin
            // evidence and the reader never looks at those
            // top-level keys, so the path is retired rather than
            // kept as a fallback that would report success from
            // the wrong store shape. Legacy triggers come off
            // first so they cannot eat the writer's UPDATEs.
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
    }

    // MARK: - Restore

    static func restoreDouyin() throws -> AppGlassStatus {
        let found = try containers(for: AppGlassCatalog.douyin.bundleID)
        guard !found.isEmpty else {
            throw AppGlassError.containerNotFound(L("Douyin"))
        }
        var restored = 0
        var problems: [String] = []
        for container in found {
            // The rocksdb route's backups restore alongside
            // the sqlite one, so Restore returns every store
            // the enable path may have patched.
            try? Hotd0g.grant(douyinStorageDir(container))
            // A rocksdb backup set that only partially
            // restores is a problem to report, not a restore
            // to count (60000026): the old code counted any
            // restored > 0 as this container restored.
            let rocks = douyinRocksDBRestoreLatest(container: container)
            if rocks.expected > 0 {
                if rocks.restored == rocks.expected {
                    restored += 1
                } else {
                    problems.append(LilaCopy.localized(
                        "rocksdb 备份只还原了 \(rocks.restored)/\(rocks.expected) 个文件，备份已保留，可重试恢复。",
                        "The rocksdb backup restored only \(rocks.restored)/\(rocks.expected) files; the backup was kept, retry Restore."))
                }
            }
            // Ported writer's baseline restore takes precedence
            // over the legacy whole-file backup on containers
            // carrying the sqlite store; with no upstream
            // baseline, fall through to the legacy restore below.
            if douyinSQLiteStorePresent(container) {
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
        if !problems.isEmpty {
            throw AppGlassError.underlying(LilaCopy.localized(
                "抖音恢复未全部完成：\(problems.joined(separator: "；"))",
                "Douyin restore did not fully complete: \(problems.joined(separator: "; "))"))
        }
        guard restored > 0 else { throw AppGlassError.noBackup(L("Douyin")) }
        return try douyinStatus()
    }
}
