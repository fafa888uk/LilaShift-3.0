// SPDX-License-Identifier: GPL-3.0-only
//
//  AppGlassTikTok.swift
//  TikTok (international, com.zhiliaoapp.musically) Liquid
//  Glass: LilaShift's own native writer, implemented from the
//  storage format facts below (key names, file paths and
//  container formats are facts, recorded in
//  THIRD_PARTY_NOTICES.md as research references; no upstream
//  code is used by this file).
//
//  Write set (TikTok 48.3.0 shape):
//  - `Library/AWEStorage/UnifyStorage.sqlite`, table
//    UNIFYTABLE, domain `com.aweme.AWEStorage.foundation`:
//    the persistDataKey row (the launch snapshot the reader
//    actually adopts — mandatory, must exist and decode), the
//    settings row and the Libra groupData row (the row must
//    exist; a NULL/empty placeholder row is kept byte-identical
//    and never backfilled).
//  - `Documents/infra-filestorage/ab_chunk/regular/` — the
//    groupData chunk file and its `__metadata`, both FvS1
//    envelopes (8-byte header "FvS1" + LE32 version 1, then a
//    LE32 JSON length, then the JSON body), synced under the
//    metadata sizes state machine: registered size equal to
//    the actual chunk length syncs the chunk and rewrites the
//    registration; a cleared registration (size 0, status 0,
//    keys empty) leaves chunk and metadata byte-identical and
//    writes only the database; any other mismatch refuses the
//    write before anything is touched.
//  Every archive carries the same nested group
//  `ttk_tabbar_liquid_glass_config`; only its two boolean
//  subkeys are ever written. Archives are bplist00 or
//  `ttzip` + version byte + a zstd frame (the vendored
//  BSD-licensed zstd 1.5.7, LICENSE in
//  Facet/AppGlass/Upstream/Vendor/Zstd/); the original wrapper
//  of each record is preserved on write-back.
//
//  Write discipline: all new bytes are staged and re-decoded
//  in memory first; the pre-write state is snapshotted into
//  this app's own Documents (baseline, first write wins);
//  the database rows change in a single transaction, then the
//  chunk pair; everything is verified by read-back, and any
//  failure after the first byte lands rolls the whole set
//  back from the snapshot. Turning off restores the two
//  subkeys per baseline key (a subkey the baseline did not
//  have is removed again, a group the baseline did not have
//  is removed whole); Restore puts the baseline bytes back
//  verbatim. No injection, no re-signing of the target app.
//

import Foundation
import SQLite3

// MARK: - Group state

/// The two owned subkeys of the nested glass group at one
/// landing point. A nil subkey means "not present as a
/// boolean" (absent, or a non-boolean value the writer does
/// not own); the byte-exact baseline behind Restore keeps
/// even those cases recoverable.
struct TikTokGlassGroupState: Equatable, Sendable {
    var groupPresent: Bool
    var enabled: Bool?
    var nonFullscreen: Bool?

    static let absent = TikTokGlassGroupState(
        groupPresent: false, enabled: nil, nonFullscreen: nil)
}

enum TikTokGlassOperation: Equatable, Sendable {
    case set(Bool)
    case restore(TikTokGlassGroupState)

    func applied(to state: TikTokGlassGroupState) -> TikTokGlassGroupState {
        switch self {
        case .set(let value):
            return TikTokGlassGroupState(
                groupPresent: true, enabled: value, nonFullscreen: value)
        case .restore(let baseline):
            return baseline
        }
    }
}

/// How the ab_chunk pair participates in a write, decided by
/// the `__metadata` sizes registration (see the file header).
enum TikTokChunkMode: String, Equatable, Sendable {
    /// Registered size matches the chunk on disk: patch the
    /// chunk and rewrite the registration.
    case sync
    /// TikTok itself deregistered the chunk (size 0, status 0,
    /// no keys): database only, chunk pair byte-identical.
    case cleared
    /// No chunk pair on disk: database only.
    case absent
}

// MARK: - Codec (pure transforms; no file access)

enum TikTokGlassCodec {

    static let domain = "com.aweme.AWEStorage.foundation"
    static let persistRowKey = "com.aweme.abtestManager.persistDataKey"
    static let settingsRowKey = "aweme.snssdk.com.v1.settings"
    static let groupRowKey = "com.aweme.TTKLibraCommonManager.groupData"

    static let groupKey = "ttk_tabbar_liquid_glass_config"
    static let enabledSubkey = "ttk_tabbar_liquid_glass_enabled"
    static let nonFullscreenSubkey =
        "ttk_tabbar_non_fullscreen_liquid_glass_enabled"

    static let chunkFileName =
        "com.aweme.TTKLibraCommonManager.groupData.chunk"
    static let metadataFileName = "__metadata"

    // MARK: Blob wrapper (bplist00 / ttzip + zstd)

    enum BlobWrapper: Equatable, Sendable {
        case bplist
        case ttzip(version: UInt8)
    }

    /// Unwraps a stored record to its bplist bytes, reporting
    /// the wrapper so a write-back can preserve it. A ttzip
    /// frame whose declared content size disagrees with the
    /// decompressed length never reaches the caller (the
    /// one-shot decompressor fails instead).
    static func unwrap(_ data: Data) -> (plist: Data, wrapper: BlobWrapper)? {
        if data.starts(with: Data("bplist00".utf8)) { return (data, .bplist) }
        if data.starts(with: Data("ttzip".utf8)) {
            guard data.count > 8 else { return nil }
            let version = data[5]
            guard let plist = zstdDecompress(data.subdata(in: 6..<data.count))
            else { return nil }
            return (plist, .ttzip(version: version))
        }
        return nil
    }

    static func wrap(_ plist: Data, as wrapper: BlobWrapper) -> Data? {
        switch wrapper {
        case .bplist:
            return plist
        case .ttzip(let version):
            guard let frame = zstdCompress(plist) else { return nil }
            var out = Data("ttzip".utf8)
            out.append(version)
            out.append(frame)
            return out
        }
    }

    private static func zstdDecompress(_ frame: Data) -> Data? {
        guard !frame.isEmpty else { return nil }
        let declared = frame.withUnsafeBytes { raw -> UInt64 in
            guard let base = raw.baseAddress else { return UInt64.max - 1 }
            return ZSTD_getFrameContentSize(base, raw.count)
        }
        if declared == UInt64.max - 1 { return nil }  // not a zstd frame
        if declared != UInt64.max {
            // Frame with a declared content size: one shot,
            // exact length — a size disagreement fails here,
            // which is the length-consistency check.
            guard declared >= 16, declared <= 128 * 1024 * 1024 else { return nil }
            var out = Data(count: Int(declared))
            let result = out.withUnsafeMutableBytes { dst -> Int in
                frame.withUnsafeBytes { src -> Int in
                    guard let d = dst.baseAddress, let s = src.baseAddress
                    else { return -1 }
                    return ZSTD_decompress(d, dst.count, s, src.count)
                }
            }
            guard result == Int(declared), ZSTD_isError(result) == 0
            else { return nil }
            return out
        }
        // Streaming frame (no content size recorded): grow
        // the buffer until the frame fits or the cap refuses.
        var capacity = max(frame.count * 4, 64 * 1024)
        let cap = 128 * 1024 * 1024
        while capacity <= cap {
            var out = Data(count: capacity)
            let result = out.withUnsafeMutableBytes { dst -> Int in
                frame.withUnsafeBytes { src -> Int in
                    guard let d = dst.baseAddress, let s = src.baseAddress
                    else { return -1 }
                    return ZSTD_decompress(d, dst.count, s, src.count)
                }
            }
            if result > 0, ZSTD_isError(result) == 0 {
                out.count = result
                return out
            }
            capacity *= 4
        }
        return nil
    }

    private static func zstdCompress(_ data: Data) -> Data? {
        let bound = ZSTD_compressBound(data.count)
        guard bound > 0 else { return nil }
        var out = Data(count: bound)
        let written = out.withUnsafeMutableBytes { dst -> Int in
            data.withUnsafeBytes { src -> Int in
                guard let d = dst.baseAddress, let s = src.baseAddress
                else { return -1 }
                return ZSTD_compress(d, dst.count, s, src.count, 3)
            }
        }
        guard written > 0, ZSTD_isError(written) == 0 else { return nil }
        out.count = written
        return out
    }

    // MARK: Keyed-archive roots

    /// Decodes a bplist keyed archive to a Swift dictionary
    /// tree (dictionaries and arrays converted recursively;
    /// scalar leaves keep their Foundation types).
    static func decodeArchiveRoot(_ plist: Data) -> [String: Any]? {
        guard let object = try? NSKeyedUnarchiver
                .unarchiveTopLevelObjectWithData(plist),
              let dict = object as? NSDictionary,
              let converted = swiftify(dict) as? [String: Any]
        else { return nil }
        return converted
    }

    static func encodeArchiveRoot(_ root: [String: Any]) -> Data? {
        try? NSKeyedArchiver.archivedData(
            withRootObject: root as NSDictionary,
            requiringSecureCoding: false)
    }

    private static func swiftify(_ value: Any) -> Any {
        if let dict = value as? NSDictionary {
            var out: [String: Any] = [:]
            var allStringKeys = true
            for (key, element) in dict {
                guard let stringKey = key as? String else {
                    allStringKeys = false
                    break
                }
                out[stringKey] = swiftify(element)
            }
            // A dictionary with non-string keys is not a shape
            // this writer patches; keep it as an opaque leaf so
            // it round-trips untouched.
            if allStringKeys { return out }
            return dict
        }
        if let array = value as? NSArray {
            return array.map { swiftify($0) }
        }
        return value
    }

    // MARK: Group patch (shared by archive roots and chunk JSON)

    static func groupState(in root: [String: Any]) -> TikTokGlassGroupState {
        guard let group = root[groupKey] as? [String: Any] else {
            return .absent
        }
        return TikTokGlassGroupState(
            groupPresent: true,
            enabled: boolValue(group[enabledSubkey]),
            nonFullscreen: boolValue(group[nonFullscreenSubkey]))
    }

    private static func boolValue(_ value: Any?) -> Bool? {
        if let number = value as? NSNumber { return number.boolValue }
        return nil
    }

    static func apply(_ operation: TikTokGlassOperation,
                      to root: inout [String: Any]) {
        switch operation {
        case .set(let value):
            var group = root[groupKey] as? [String: Any] ?? [:]
            group[enabledSubkey] = NSNumber(value: value)
            group[nonFullscreenSubkey] = NSNumber(value: value)
            root[groupKey] = group
        case .restore(let baseline):
            guard baseline.groupPresent else {
                root.removeValue(forKey: groupKey)
                return
            }
            var group = root[groupKey] as? [String: Any] ?? [:]
            if let value = baseline.enabled {
                group[enabledSubkey] = NSNumber(value: value)
            } else {
                group.removeValue(forKey: enabledSubkey)
            }
            if let value = baseline.nonFullscreen {
                group[nonFullscreenSubkey] = NSNumber(value: value)
            } else {
                group.removeValue(forKey: nonFullscreenSubkey)
            }
            root[groupKey] = group
        }
    }

    // MARK: FvS1 chunk envelope

    /// "FvS1" + LE32 version (1).
    static let fvS1Header: [UInt8] =
        [0x46, 0x76, 0x53, 0x31, 0x01, 0x00, 0x00, 0x00]

    /// Decodes an FvS1 envelope to its JSON object. The
    /// declared JSON length must equal the byte count after
    /// the 12-byte header exactly — that equality is the
    /// format's length-consistency check.
    static func decodeChunk(_ data: Data) -> [String: Any]? {
        guard data.count >= 12,
              [UInt8](data.prefix(8)) == fvS1Header else { return nil }
        let declared = UInt32(data[8])
            | UInt32(data[9]) << 8
            | UInt32(data[10]) << 16
            | UInt32(data[11]) << 24
        guard Int(declared) == data.count - 12 else { return nil }
        let body = data.subdata(in: 12..<data.count)
        guard let object = try? JSONSerialization.jsonObject(with: body),
              let dict = object as? NSDictionary,
              let converted = swiftify(dict) as? [String: Any]
        else { return nil }
        return converted
    }

    /// Encodes a JSON object as an FvS1 envelope: header,
    /// LE32 length, then the JSON body with sorted keys and
    /// no slash escaping.
    static func encodeChunk(_ object: [String: Any]) -> Data? {
        guard let body = try? JSONSerialization.data(
                withJSONObject: object,
                options: [.sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        var out = Data(fvS1Header)
        let length = UInt32(body.count)
        out.append(UInt8(length & 0xff))
        out.append(UInt8((length >> 8) & 0xff))
        out.append(UInt8((length >> 16) & 0xff))
        out.append(UInt8((length >> 24) & 0xff))
        out.append(body)
        return out
    }

    /// The chunk byte count `__metadata` registers for the
    /// groupData chunk, if it registers one.
    static func registeredChunkSize(_ metadata: [String: Any]) -> Int? {
        guard let sizes = metadata["sizes"] as? [String: Any],
              let value = sizes[chunkFileName] as? NSNumber
        else { return nil }
        return value.intValue
    }

    static func settingRegisteredChunkSize(
        _ metadata: inout [String: Any], _ size: Int
    ) {
        var sizes = metadata["sizes"] as? [String: Any] ?? [:]
        sizes[chunkFileName] = NSNumber(value: size)
        metadata["sizes"] = sizes
    }

    /// The cleared-registration state: size 0, status 0 and
    /// an empty keys list, all recorded by TikTok itself.
    static func isClearedRegistration(_ metadata: [String: Any]) -> Bool {
        guard registeredChunkSize(metadata) == 0,
              let status = metadata["status"] as? NSNumber,
              status.intValue == 0,
              let keys = metadata["keys"] as? [Any],
              keys.isEmpty
        else { return false }
        return true
    }
}

// MARK: - Snapshot & baseline

/// Everything a write touches, read and decoded before any
/// byte changes. The raw bytes double as the rollback source.
struct TikTokGlassSnapshot {
    var persistData: Data
    var persistWrapper: TikTokGlassCodec.BlobWrapper
    /// nil = the groupData row exists as a NULL/empty
    /// placeholder and stays byte-identical.
    var groupData: Data?
    var groupWrapper: TikTokGlassCodec.BlobWrapper?
    var settingsData: Data
    var settingsWrapper: TikTokGlassCodec.BlobWrapper
    var chunkData: Data?
    var metadataData: Data?
    var chunkMode: TikTokChunkMode
    var persistRoot: [String: Any]
    var groupRoot: [String: Any]?
    var settingsRoot: [String: Any]
    var chunkObject: [String: Any]?
    var metadataObject: [String: Any]?

    var persistState: TikTokGlassGroupState {
        TikTokGlassCodec.groupState(in: persistRoot)
    }
    var groupState: TikTokGlassGroupState {
        groupRoot.map { TikTokGlassCodec.groupState(in: $0) } ?? .absent
    }
    var settingsState: TikTokGlassGroupState {
        TikTokGlassCodec.groupState(in: settingsRoot)
    }
    var chunkState: TikTokGlassGroupState? {
        chunkObject.map { TikTokGlassCodec.groupState(in: $0) }
    }
}

/// The pre-first-write state, stored in this app's own
/// Documents. Raw bytes for Restore; decoded group states
/// for the per-key turn-off.
struct TikTokGlassBaseline {
    var persistData: Data
    var groupNull: Bool
    var groupData: Data?
    var settingsData: Data
    var chunkMode: TikTokChunkMode
    var chunkData: Data?
    var metadataData: Data?
    var persistState: TikTokGlassGroupState
    var groupState: TikTokGlassGroupState
    var settingsState: TikTokGlassGroupState
    var chunkState: TikTokGlassGroupState?
}

/// Per-landing-point operations for one write.
struct TikTokGlassPlan {
    var persist: TikTokGlassOperation
    var group: TikTokGlassOperation
    var settings: TikTokGlassOperation
    var chunk: TikTokGlassOperation
}

/// All new bytes for one write, staged and verified in
/// memory before the commit starts.
struct TikTokGlassStaged {
    var persistData: Data
    /// nil = leave the groupData row untouched (placeholder).
    var groupData: Data?
    var settingsData: Data
    var chunkData: Data?
    var metadataData: Data?
    var expectedPersist: TikTokGlassGroupState
    var expectedGroup: TikTokGlassGroupState?
    var expectedSettings: TikTokGlassGroupState
    var expectedChunk: TikTokGlassGroupState?
}

// MARK: - Engine

enum TikTokGlassEngine {

    // MARK: Paths

    static func storageDirectory(_ container: String) -> String {
        container + "/Library/AWEStorage"
    }

    static func databasePath(_ container: String) -> String {
        storageDirectory(container) + "/UnifyStorage.sqlite"
    }

    static func chunkDirectory(_ container: String) -> String {
        container + "/Documents/infra-filestorage/ab_chunk/regular"
    }

    static func chunkPath(_ container: String) -> String {
        chunkDirectory(container) + "/" + TikTokGlassCodec.chunkFileName
    }

    static func metadataPath(_ container: String) -> String {
        chunkDirectory(container) + "/" + TikTokGlassCodec.metadataFileName
    }

    // MARK: Errors (named refusals, all before any write)

    private static func recordsIncomplete(_ detail: String) -> AppGlassError {
        .underlying(LilaCopy.localized(
            "TikTok 的实验记录不完整：\(detail)。请先打开一次 TikTok、登录后在应用切换器里上滑彻底退出，再回来开启。",
            "TikTok's experiment records are incomplete: \(detail). Open TikTok once, sign in, swipe it away in the app switcher so it is fully quit, then try again."))
    }

    private static func inconsistent(_ detail: String) -> AppGlassError {
        .underlying(LilaCopy.localized(
            "TikTok 的实验记录对不上（\(detail)），已停止，未写入任何数据。请彻底退出 TikTok 后重试；仍失败请把这行提示截图反馈。",
            "TikTok's experiment records disagree (\(detail)); nothing was written. Fully quit TikTok and retry; if it persists, screenshot this message and send it back."))
    }

    // MARK: SQLite row access

    private static let sqliteTransient = unsafeBitCast(
        -1, to: sqlite3_destructor_type.self)

    private static func openDB(_ path: String, readOnly: Bool) -> OpaquePointer? {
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

    enum RowValue {
        case missing
        case null
        case data(Data)
    }

    private static func readRow(_ db: OpaquePointer, _ key: String) -> RowValue {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(
                db,
                "SELECT DATA FROM UNIFYTABLE WHERE DOMAIN=?1 AND KEY=?2",
                -1, &statement, nil) == SQLITE_OK,
              let statement else { return .missing }
        sqlite3_bind_text(statement, 1, TikTokGlassCodec.domain,
                          -1, sqliteTransient)
        sqlite3_bind_text(statement, 2, key, -1, sqliteTransient)
        guard sqlite3_step(statement) == SQLITE_ROW else { return .missing }
        if sqlite3_column_type(statement, 0) == SQLITE_NULL { return .null }
        let count = Int(sqlite3_column_bytes(statement, 0))
        guard count > 0, let blob = sqlite3_column_blob(statement, 0)
        else { return .null }
        return .data(Data(bytes: blob, count: count))
    }

    /// One transaction for every row assignment. Either all
    /// rows land and the transaction commits, or it rolls
    /// back and throws — a half-written database is not a
    /// state this function returns from.
    private static func writeRows(
        container: String,
        assignments: [(key: String, value: RowValue)],
        requireChanges: Set<String>
    ) throws {
        let path = databasePath(container)
        guard let db = openDB(path, readOnly: false) else {
            throw AppGlassError.writeStageFailed(
                app: L("TikTok"), stage: "database",
                detail: LilaCopy.localized(
                    "打不开实验数据库，请先彻底退出 TikTok 后重试。",
                    "Could not open the experiment database. Fully quit TikTok and retry."))
        }
        defer { sqlite3_close(db) }
        func exec(_ sql: String) -> Int32 {
            sqlite3_exec(db, sql, nil, nil, nil)
        }
        guard exec("BEGIN IMMEDIATE") == SQLITE_OK else {
            let message = String(cString: sqlite3_errmsg(db))
            throw AppGlassError.writeStageFailed(
                app: L("TikTok"), stage: "database",
                detail: LilaCopy.localized(
                    "数据库被占用（\(message)）。请先在应用切换器里上滑彻底退出 TikTok 再重试。",
                    "The database is busy (\(message)). Swipe TikTok away in the app switcher so it is fully quit, then retry."))
        }
        do {
            for assignment in assignments {
                var statement: OpaquePointer?
                guard sqlite3_prepare_v2(
                        db,
                        "UPDATE UNIFYTABLE SET DATA=?1 WHERE DOMAIN=?2 AND KEY=?3",
                        -1, &statement, nil) == SQLITE_OK,
                      let statement else {
                    throw dbError(db, stage: "prepare")
                }
                switch assignment.value {
                case .data(let data):
                    data.withUnsafeBytes { raw in
                        if let base = raw.baseAddress {
                            sqlite3_bind_blob(
                                statement, 1, base,
                                Int32(data.count), sqliteTransient)
                        }
                    }
                case .null, .missing:
                    sqlite3_bind_null(statement, 1)
                }
                sqlite3_bind_text(statement, 2, TikTokGlassCodec.domain,
                                  -1, sqliteTransient)
                sqlite3_bind_text(statement, 3, assignment.key,
                                  -1, sqliteTransient)
                let stepped = sqlite3_step(statement)
                let changes = Int(sqlite3_changes(db))
                sqlite3_finalize(statement)
                guard stepped == SQLITE_DONE else {
                    throw dbError(db, stage: "update")
                }
                if requireChanges.contains(assignment.key), changes != 1 {
                    throw AppGlassError.writeStageFailed(
                        app: L("TikTok"), stage: "database",
                        detail: LilaCopy.localized(
                            "记录 \(assignment.key) 未能更新（影响行数 \(changes)）。",
                            "Row \(assignment.key) was not updated (rows changed: \(changes))."))
                }
            }
            guard exec("COMMIT") == SQLITE_OK else {
                throw dbError(db, stage: "commit")
            }
        } catch {
            _ = exec("ROLLBACK")
            throw error
        }
        // Fold the WAL back so the file on disk is the state
        // the read-back below (and TikTok) sees.
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA wal_checkpoint(TRUNCATE)",
                              -1, &statement, nil) == SQLITE_OK,
           let statement {
            _ = sqlite3_step(statement)
            sqlite3_finalize(statement)
        }
    }

    private static func dbError(_ db: OpaquePointer, stage: String)
        -> AppGlassError {
        .writeStageFailed(
            app: L("TikTok"), stage: "database-\(stage)",
            detail: String(cString: sqlite3_errmsg(db)))
    }

    // MARK: Load (preconditions + decode)

    static func load(container: String) throws -> TikTokGlassSnapshot {
        let dbPath = databasePath(container)
        guard FileManager.default.fileExists(atPath: dbPath) else {
            throw recordsIncomplete(LilaCopy.localized(
                "未找到实验数据库", "the experiment database was not found"))
        }
        guard let db = openDB(dbPath, readOnly: true) else {
            throw recordsIncomplete(LilaCopy.localized(
                "实验数据库打不开", "the experiment database could not be opened"))
        }
        defer { sqlite3_close(db) }

        // persistDataKey: mandatory and must decode — it is
        // the record the reader actually adopts.
        let persistRow = readRow(db, TikTokGlassCodec.persistRowKey)
        guard case .data(let persistData) = persistRow else {
            throw recordsIncomplete(LilaCopy.localized(
                "启动快照记录缺失", "the launch snapshot record is missing"))
        }
        guard let persistUnwrapped = TikTokGlassCodec.unwrap(persistData),
              let persistRoot = TikTokGlassCodec
                .decodeArchiveRoot(persistUnwrapped.plist) else {
            throw inconsistent(LilaCopy.localized(
                "启动快照记录无法解析", "the launch snapshot record does not decode"))
        }

        // settings: must exist and decode.
        let settingsRow = readRow(db, TikTokGlassCodec.settingsRowKey)
        guard case .data(let settingsData) = settingsRow else {
            throw recordsIncomplete(LilaCopy.localized(
                "settings 记录缺失", "the settings record is missing"))
        }
        guard let settingsUnwrapped = TikTokGlassCodec.unwrap(settingsData),
              let settingsRoot = TikTokGlassCodec
                .decodeArchiveRoot(settingsUnwrapped.plist) else {
            throw inconsistent(LilaCopy.localized(
                "settings 记录无法解析", "the settings record does not decode"))
        }

        // groupData: the row must exist; a NULL/empty
        // placeholder is a legitimate state and stays
        // byte-identical (never backfilled).
        let groupRow = readRow(db, TikTokGlassCodec.groupRowKey)
        var groupData: Data? = nil
        var groupWrapper: TikTokGlassCodec.BlobWrapper? = nil
        var groupRoot: [String: Any]? = nil
        switch groupRow {
        case .missing:
            throw recordsIncomplete(LilaCopy.localized(
                "groupData 记录缺失", "the groupData record is missing"))
        case .null:
            break
        case .data(let data):
            guard let unwrapped = TikTokGlassCodec.unwrap(data),
                  let root = TikTokGlassCodec
                    .decodeArchiveRoot(unwrapped.plist) else {
                throw inconsistent(LilaCopy.localized(
                    "groupData 记录无法解析",
                    "the groupData record does not decode"))
            }
            groupData = data
            groupWrapper = unwrapped.wrapper
            groupRoot = root
        }

        // ab_chunk pair, under the sizes state machine.
        let chunkFile = try? Data(contentsOf: URL(fileURLWithPath: chunkPath(container)))
        let metadataFile = try? Data(contentsOf: URL(fileURLWithPath: metadataPath(container)))
        var chunkMode: TikTokChunkMode = .absent
        var chunkObject: [String: Any]? = nil
        var metadataObject: [String: Any]? = nil
        switch (chunkFile, metadataFile) {
        case (nil, nil):
            chunkMode = .absent
        case (nil, .some), (.some, nil):
            throw inconsistent(LilaCopy.localized(
                "ab_chunk 缓存文件只有一个在位",
                "only one of the ab_chunk cache files is present"))
        case (.some(let chunkBytes), .some(let metadataBytes)):
            guard let metadata = TikTokGlassCodec.decodeChunk(metadataBytes)
            else {
                throw inconsistent(LilaCopy.localized(
                    "__metadata 格式或长度对不上",
                    "__metadata has an unknown format or a length mismatch"))
            }
            metadataObject = metadata
            guard let registered = TikTokGlassCodec
                    .registeredChunkSize(metadata) else {
                throw inconsistent(LilaCopy.localized(
                    "__metadata 没有登记 chunk 大小",
                    "__metadata does not register the chunk size"))
            }
            if registered == chunkBytes.count {
                guard let chunk = TikTokGlassCodec.decodeChunk(chunkBytes)
                else {
                    throw inconsistent(LilaCopy.localized(
                        "chunk 格式或长度对不上",
                        "the chunk has an unknown format or a length mismatch"))
                }
                chunkMode = .sync
                chunkObject = chunk
            } else if TikTokGlassCodec.isClearedRegistration(metadata) {
                chunkMode = .cleared
            } else {
                throw inconsistent(LilaCopy.localized(
                    "__metadata 登记的 chunk 大小（\(registered)）与实际（\(chunkBytes.count)）不一致",
                    "__metadata registers a chunk size of \(registered) but the chunk is \(chunkBytes.count) bytes"))
            }
        }

        return TikTokGlassSnapshot(
            persistData: persistData, persistWrapper: persistUnwrapped.wrapper,
            groupData: groupData, groupWrapper: groupWrapper,
            settingsData: settingsData, settingsWrapper: settingsUnwrapped.wrapper,
            chunkData: chunkFile, metadataData: metadataFile,
            chunkMode: chunkMode,
            persistRoot: persistRoot, groupRoot: groupRoot,
            settingsRoot: settingsRoot,
            chunkObject: chunkObject, metadataObject: metadataObject)
    }

    // MARK: Stage (pure; verifies its own output in memory)

    static func stage(
        _ snapshot: TikTokGlassSnapshot, plan: TikTokGlassPlan
    ) throws -> TikTokGlassStaged {
        func stagedBlob(
            root: [String: Any],
            wrapper: TikTokGlassCodec.BlobWrapper,
            operation: TikTokGlassOperation,
            current: TikTokGlassGroupState,
            label: String
        ) throws -> (data: Data, expected: TikTokGlassGroupState) {
            var patched = root
            TikTokGlassCodec.apply(operation, to: &patched)
            guard let plist = TikTokGlassCodec.encodeArchiveRoot(patched),
                  let data = TikTokGlassCodec.wrap(plist, as: wrapper),
                  let back = TikTokGlassCodec.unwrap(data),
                  let backRoot = TikTokGlassCodec
                    .decodeArchiveRoot(back.plist) else {
                throw AppGlassError.writeStageFailed(
                    app: L("TikTok"), stage: "stage-\(label)",
                    detail: LilaCopy.localized(
                        "新数据在内存中编码失败，已停止，未写入任何数据。",
                        "Encoding the new data in memory failed; nothing was written."))
            }
            let expected = operation.applied(to: current)
            guard TikTokGlassCodec.groupState(in: backRoot) == expected
            else {
                throw AppGlassError.writeStageFailed(
                    app: L("TikTok"), stage: "stage-\(label)",
                    detail: LilaCopy.localized(
                        "新数据在内存中校验不一致，已停止，未写入任何数据。",
                        "The staged data did not verify in memory; nothing was written."))
            }
            return (data, expected)
        }

        let persist = try stagedBlob(
            root: snapshot.persistRoot, wrapper: snapshot.persistWrapper,
            operation: plan.persist, current: snapshot.persistState,
            label: "persistDataKey")
        let settings = try stagedBlob(
            root: snapshot.settingsRoot, wrapper: snapshot.settingsWrapper,
            operation: plan.settings, current: snapshot.settingsState,
            label: "settings")

        var groupStaged: (data: Data, expected: TikTokGlassGroupState)? = nil
        if let groupRoot = snapshot.groupRoot,
           let groupWrapper = snapshot.groupWrapper {
            groupStaged = try stagedBlob(
                root: groupRoot, wrapper: groupWrapper,
                operation: plan.group, current: snapshot.groupState,
                label: "groupData")
        }

        var chunkStaged: Data? = nil
        var metadataStaged: Data? = nil
        var expectedChunk: TikTokGlassGroupState? = nil
        if snapshot.chunkMode == .sync,
           let chunkObject = snapshot.chunkObject,
           var metadataObject = snapshot.metadataObject,
           let currentChunkState = snapshot.chunkState {
            var patched = chunkObject
            TikTokGlassCodec.apply(plan.chunk, to: &patched)
            guard let chunkBytes = TikTokGlassCodec.encodeChunk(patched),
                  let backChunk = TikTokGlassCodec.decodeChunk(chunkBytes)
            else {
                throw AppGlassError.writeStageFailed(
                    app: L("TikTok"), stage: "stage-chunk",
                    detail: LilaCopy.localized(
                        "chunk 新数据在内存中编码失败，已停止，未写入任何数据。",
                        "Encoding the new chunk in memory failed; nothing was written."))
            }
            let expected = plan.chunk.applied(to: currentChunkState)
            guard TikTokGlassCodec.groupState(in: backChunk) == expected
            else {
                throw AppGlassError.writeStageFailed(
                    app: L("TikTok"), stage: "stage-chunk",
                    detail: LilaCopy.localized(
                        "chunk 新数据在内存中校验不一致，已停止，未写入任何数据。",
                        "The staged chunk did not verify in memory; nothing was written."))
            }
            TikTokGlassCodec.settingRegisteredChunkSize(
                &metadataObject, chunkBytes.count)
            guard let metadataBytes = TikTokGlassCodec
                    .encodeChunk(metadataObject),
                  let backMetadata = TikTokGlassCodec.decodeChunk(metadataBytes),
                  TikTokGlassCodec.registeredChunkSize(backMetadata)
                    == chunkBytes.count else {
                throw AppGlassError.writeStageFailed(
                    app: L("TikTok"), stage: "stage-metadata",
                    detail: LilaCopy.localized(
                        "__metadata 新登记在内存中校验不一致，已停止，未写入任何数据。",
                        "The staged __metadata registration did not verify in memory; nothing was written."))
            }
            chunkStaged = chunkBytes
            metadataStaged = metadataBytes
            expectedChunk = expected
        }

        return TikTokGlassStaged(
            persistData: persist.data,
            groupData: groupStaged?.data,
            settingsData: settings.data,
            chunkData: chunkStaged,
            metadataData: metadataStaged,
            expectedPersist: persist.expected,
            expectedGroup: groupStaged?.expected,
            expectedSettings: settings.expected,
            expectedChunk: expectedChunk)
    }

    // MARK: Commit + verify + rollback

    /// Writes the staged set: database rows in one
    /// transaction, then the chunk pair, then a full
    /// read-back. Any failure after the transaction commits
    /// rolls every landing point back to the snapshot bytes
    /// before the error is reported.
    static func commit(
        container: String,
        staged: TikTokGlassStaged,
        original: TikTokGlassSnapshot,
        log: NSMutableString
    ) throws {
        var assignments: [(key: String, value: RowValue)] = [
            (TikTokGlassCodec.persistRowKey, .data(staged.persistData)),
            (TikTokGlassCodec.settingsRowKey, .data(staged.settingsData)),
        ]
        if let groupData = staged.groupData {
            assignments.append(
                (TikTokGlassCodec.groupRowKey, .data(groupData)))
        }
        // The database helper is transactional: if it throws,
        // the database is unchanged and there is nothing to
        // roll back yet.
        try writeRows(
            container: container, assignments: assignments,
            requireChanges: [TikTokGlassCodec.persistRowKey,
                             TikTokGlassCodec.settingsRowKey])
        do {
            if let chunkData = staged.chunkData {
                try writeFile(chunkPath(container), chunkData)
            }
            if let metadataData = staged.metadataData {
                try writeFile(metadataPath(container), metadataData)
            }
            try verify(container: container, staged: staged)
        } catch {
            let problems = rollback(
                container: container, original: original, log: log)
            if !problems.isEmpty {
                throw AppGlassError.underlying(LilaCopy.localized(
                    "TikTok 写入失败且自动回滚未完全成功：\(problems.joined(separator: "；"))。原始状态备份仍在，可在本页点「恢复」还原。",
                    "The TikTok write failed and the automatic rollback did not fully succeed: \(problems.joined(separator: "; ")). The original-state backup is kept; use Restore on this page to put it back."))
            }
            throw error
        }
        log.append("落点已同步并回读确认：persistDataKey、settings"
            + (staged.groupData != nil ? "、groupData" : "、groupData（占位行未动）")
            + (staged.chunkData != nil ? "、ab_chunk" : "") + "\n")
    }

    private static func writeFile(_ path: String, _ data: Data) throws {
        do {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        } catch {
            throw AppGlassError.writeStageFailed(
                app: L("TikTok"), stage: "ab_chunk",
                detail: error.localizedDescription)
        }
        guard let back = try? Data(contentsOf: URL(fileURLWithPath: path)),
              back == data else {
            throw AppGlassError.verificationFailed(LilaCopy.localized(
                "ab_chunk 文件回读不一致。", "An ab_chunk file read back differently."))
        }
    }

    private static func verify(
        container: String, staged: TikTokGlassStaged
    ) throws {
        let after = try load(container: container)
        func mismatch(_ label: String) -> AppGlassError {
            .verificationFailed(LilaCopy.localized(
                "\(label) 回读的开关值与写入目标不一致。",
                "\(label) read back with a switch state different from what was written."))
        }
        guard after.persistState == staged.expectedPersist else {
            throw mismatch("persistDataKey")
        }
        guard after.settingsState == staged.expectedSettings else {
            throw mismatch("settings")
        }
        if let expectedGroup = staged.expectedGroup {
            guard after.groupState == expectedGroup else {
                throw mismatch("groupData")
            }
        }
        if let expectedChunk = staged.expectedChunk {
            guard after.chunkMode == .sync,
                  after.chunkState == expectedChunk else {
                throw mismatch("ab_chunk")
            }
        }
    }

    /// Best-effort return to the snapshot bytes: database
    /// rows in one transaction (a placeholder groupData row
    /// goes back to NULL), then the chunk pair when it was
    /// in sync mode. Returns the list of steps that failed.
    @discardableResult
    static func rollback(
        container: String,
        original: TikTokGlassSnapshot,
        log: NSMutableString
    ) -> [String] {
        var problems: [String] = []
        do {
            try writeRows(
                container: container,
                assignments: [
                    (TikTokGlassCodec.persistRowKey, .data(original.persistData)),
                    (TikTokGlassCodec.settingsRowKey, .data(original.settingsData)),
                    (TikTokGlassCodec.groupRowKey,
                     original.groupData.map(RowValue.data) ?? .null),
                ],
                requireChanges: [])
            log.append("回滚：数据库三行已写回写入前字节\n")
        } catch {
            problems.append(LilaCopy.localized(
                "数据库回滚失败（\(error.localizedDescription)）",
                "database rollback failed (\(error.localizedDescription))"))
        }
        if original.chunkMode == .sync {
            for (path, bytes) in [
                (chunkPath(container), original.chunkData),
                (metadataPath(container), original.metadataData),
            ] {
                guard let bytes else { continue }
                do {
                    try bytes.write(
                        to: URL(fileURLWithPath: path), options: .atomic)
                } catch {
                    problems.append(LilaCopy.localized(
                        "ab_chunk 回滚失败（\(path)）",
                        "ab_chunk rollback failed (\(path))"))
                }
            }
            if problems.isEmpty {
                log.append("回滚：ab_chunk 已写回写入前字节\n")
            }
        }
        return problems
    }

    // MARK: Baseline (this app's Documents)

    private static let manifestName = "manifest.json"
    private static let persistFileName = "row-persistDataKey.bin"
    private static let groupFileName = "row-groupData.bin"
    private static let settingsFileName = "row-settings.bin"
    private static let chunkBaselineName = "ab_chunk.chunk.bin"
    private static let metadataBaselineName = "ab_chunk.__metadata.bin"

    static func baselineExists(backupDir: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: backupDir.appendingPathComponent(manifestName).path)
    }

    static func loadBaseline(backupDir: URL) -> TikTokGlassBaseline? {
        func read(_ name: String) -> Data? {
            try? Data(contentsOf: backupDir.appendingPathComponent(name))
        }
        guard let manifestData = read(manifestName),
              let manifest = (try? JSONSerialization.jsonObject(
                with: manifestData)) as? NSDictionary,
              let persistData = read(persistFileName),
              let settingsData = read(settingsFileName),
              let persistUnwrapped = TikTokGlassCodec.unwrap(persistData),
              let persistRoot = TikTokGlassCodec
                .decodeArchiveRoot(persistUnwrapped.plist),
              let settingsUnwrapped = TikTokGlassCodec.unwrap(settingsData),
              let settingsRoot = TikTokGlassCodec
                .decodeArchiveRoot(settingsUnwrapped.plist)
        else { return nil }
        let groupNull = (manifest["groupNull"] as? NSNumber)?.boolValue ?? false
        var groupData: Data? = nil
        var groupState = TikTokGlassGroupState.absent
        if !groupNull {
            guard let data = read(groupFileName),
                  let unwrapped = TikTokGlassCodec.unwrap(data),
                  let root = TikTokGlassCodec
                    .decodeArchiveRoot(unwrapped.plist)
            else { return nil }
            groupData = data
            groupState = TikTokGlassCodec.groupState(in: root)
        }
        let mode = TikTokChunkMode(
            rawValue: (manifest["chunkMode"] as? String) ?? "") ?? .absent
        var chunkData: Data? = nil
        var metadataData: Data? = nil
        var chunkState: TikTokGlassGroupState? = nil
        if mode == .sync {
            guard let chunk = read(chunkBaselineName),
                  let metadata = read(metadataBaselineName),
                  let chunkObject = TikTokGlassCodec.decodeChunk(chunk),
                  TikTokGlassCodec.decodeChunk(metadata) != nil
            else { return nil }
            chunkData = chunk
            metadataData = metadata
            chunkState = TikTokGlassCodec.groupState(in: chunkObject)
        }
        return TikTokGlassBaseline(
            persistData: persistData,
            groupNull: groupNull, groupData: groupData,
            settingsData: settingsData,
            chunkMode: mode, chunkData: chunkData,
            metadataData: metadataData,
            persistState: TikTokGlassCodec.groupState(in: persistRoot),
            groupState: groupState,
            settingsState: TikTokGlassCodec.groupState(in: settingsRoot),
            chunkState: chunkState)
    }

    /// Snapshots the snapshot's bytes as the baseline when
    /// none exists yet (first write wins — the baseline is
    /// the state before LilaShift ever touched the store).
    /// When the baseline predates the ab_chunk pair entering
    /// sync mode, the chunk pair is added to it at that
    /// point: those bytes are still TikTok's own, because
    /// the writer never touches the pair outside sync mode.
    static func captureBaselineIfNeeded(
        backupDir: URL, snapshot: TikTokGlassSnapshot
    ) throws {
        let fm = FileManager.default
        if baselineExists(backupDir: backupDir) {
            if snapshot.chunkMode == .sync,
               let existing = loadBaseline(backupDir: backupDir),
               existing.chunkMode != .sync,
               let chunkData = snapshot.chunkData,
               let metadataData = snapshot.metadataData {
                try writeBaselineFile(
                    backupDir, chunkBaselineName, chunkData)
                try writeBaselineFile(
                    backupDir, metadataBaselineName, metadataData)
                try writeManifest(
                    backupDir, groupNull: existing.groupNull, mode: .sync)
            }
            return
        }
        do {
            try fm.createDirectory(
                at: backupDir, withIntermediateDirectories: true)
            try writeBaselineFile(
                backupDir, persistFileName, snapshot.persistData)
            try writeBaselineFile(
                backupDir, settingsFileName, snapshot.settingsData)
            if let groupData = snapshot.groupData {
                try writeBaselineFile(backupDir, groupFileName, groupData)
            }
            if snapshot.chunkMode == .sync,
               let chunkData = snapshot.chunkData,
               let metadataData = snapshot.metadataData {
                try writeBaselineFile(
                    backupDir, chunkBaselineName, chunkData)
                try writeBaselineFile(
                    backupDir, metadataBaselineName, metadataData)
            }
            // The manifest lands last: its presence is the
            // "baseline complete" marker.
            try writeManifest(
                backupDir, groupNull: snapshot.groupData == nil,
                mode: snapshot.chunkMode)
        } catch {
            throw AppGlassError.backupFailed(
                app: L("TikTok"), detail: error.localizedDescription)
        }
    }

    private static func writeBaselineFile(
        _ dir: URL, _ name: String, _ data: Data
    ) throws {
        try data.write(
            to: dir.appendingPathComponent(name), options: .atomic)
    }

    private static func writeManifest(
        _ dir: URL, groupNull: Bool, mode: TikTokChunkMode
    ) throws {
        let manifest: [String: Any] = [
            "version": 1,
            "groupNull": groupNull,
            "chunkMode": mode.rawValue,
        ]
        let data = try JSONSerialization.data(
            withJSONObject: manifest, options: [.sortedKeys])
        try writeBaselineFile(dir, manifestName, data)
    }

    // MARK: Apply (enable / disable)

    static func setEnabled(
        container: String, backupDir: URL, enabled: Bool,
        log: NSMutableString
    ) throws {
        let snapshot = try load(container: container)
        let baseline = loadBaseline(backupDir: backupDir)
        let plan: TikTokGlassPlan
        if enabled {
            plan = TikTokGlassPlan(
                persist: .set(true), group: .set(true),
                settings: .set(true), chunk: .set(true))
        } else if let baseline {
            // Turn-off is a per-key return to the baseline:
            // a subkey the baseline lacked is removed again,
            // a group the baseline lacked is removed whole.
            let chunkOperation: TikTokGlassOperation
            if snapshot.chunkMode == .sync, let chunkState = baseline.chunkState {
                chunkOperation = .restore(chunkState)
            } else {
                chunkOperation = .set(false)
            }
            plan = TikTokGlassPlan(
                persist: .restore(baseline.persistState),
                group: .restore(baseline.groupState),
                settings: .restore(baseline.settingsState),
                chunk: chunkOperation)
        } else {
            plan = TikTokGlassPlan(
                persist: .set(false), group: .set(false),
                settings: .set(false), chunk: .set(false))
        }
        try captureBaselineIfNeeded(backupDir: backupDir, snapshot: snapshot)
        let staged = try stage(snapshot, plan: plan)
        try commit(
            container: container, staged: staged,
            original: snapshot, log: log)
        log.append(enabled ? "TikTok 玻璃已开启\n" : "TikTok 玻璃已关闭（按基线逐键写回）\n")
    }

    // MARK: Restore (baseline bytes verbatim)

    static func restore(
        container: String, backupDir: URL, log: NSMutableString
    ) throws {
        guard let baseline = loadBaseline(backupDir: backupDir) else {
            throw AppGlassError.noBackup(L("TikTok"))
        }
        try writeRows(
            container: container,
            assignments: [
                (TikTokGlassCodec.persistRowKey, .data(baseline.persistData)),
                (TikTokGlassCodec.settingsRowKey, .data(baseline.settingsData)),
                (TikTokGlassCodec.groupRowKey,
                 baseline.groupNull ? .null
                    : .data(baseline.groupData ?? Data())),
            ],
            requireChanges: [TikTokGlassCodec.persistRowKey,
                             TikTokGlassCodec.settingsRowKey])
        if baseline.chunkMode == .sync,
           let chunkData = baseline.chunkData,
           let metadataData = baseline.metadataData {
            try writeFile(chunkPath(container), chunkData)
            try writeFile(metadataPath(container), metadataData)
        }
        // Verify byte-for-byte against the baseline.
        let after = try load(container: container)
        guard after.persistData == baseline.persistData,
              after.settingsData == baseline.settingsData,
              (baseline.groupNull
                ? after.groupData == nil
                : after.groupData == baseline.groupData)
        else {
            throw AppGlassError.verificationFailed(LilaCopy.localized(
                "数据库回读与基线字节不一致。",
                "The database read back differently from the baseline bytes."))
        }
        if baseline.chunkMode == .sync {
            guard after.chunkData == baseline.chunkData,
                  after.metadataData == baseline.metadataData else {
                throw AppGlassError.verificationFailed(LilaCopy.localized(
                    "ab_chunk 回读与基线字节不一致。",
                    "The ab_chunk pair read back differently from the baseline bytes."))
            }
        }
        try? FileManager.default.removeItem(at: backupDir)
        log.append("TikTok 已按基线字节恢复，基线已清除\n")
    }

    // MARK: Inspect (read-only status)

    struct Inspection {
        var stateKnown: Bool
        var isOn: Bool
        var hasBackup: Bool
        var note: String?
    }

    static func inspect(container: String, backupDir: URL) -> Inspection {
        let hasBackup = baselineExists(backupDir: backupDir)
        let dbPath = databasePath(container)
        guard FileManager.default.fileExists(atPath: dbPath),
              let db = openDB(dbPath, readOnly: true) else {
            return Inspection(
                stateKnown: false, isOn: false, hasBackup: hasBackup,
                note: LilaCopy.localized(
                    "未找到可读的 TikTok 实验数据库，无法判定开关状态（未判定为关闭）。请先打开一次 TikTok 并彻底退出后重试。",
                    "No readable TikTok experiment database was found; the switch state cannot be determined (not treated as off). Open TikTok once and fully quit it, then retry."))
        }
        defer { sqlite3_close(db) }
        guard case .data(let persistData) = readRow(
                db, TikTokGlassCodec.persistRowKey),
              let unwrapped = TikTokGlassCodec.unwrap(persistData),
              let persistRoot = TikTokGlassCodec
                .decodeArchiveRoot(unwrapped.plist) else {
            return Inspection(
                stateKnown: false, isOn: false, hasBackup: hasBackup,
                note: LilaCopy.localized(
                    "TikTok 启动快照记录不可读，无法判定开关状态（未判定为关闭）。",
                    "TikTok's launch snapshot record is unreadable; the switch state cannot be determined (not treated as off)."))
        }
        let persistState = TikTokGlassCodec.groupState(in: persistRoot)
        // On/off verdict from the adopted record alone:
        // both subkeys true is on; neither subkey true
        // (false or absent) is off; exactly one true is a
        // genuinely mixed state and honestly unknown.
        let verdict: (known: Bool, on: Bool)
        if persistState.enabled == true, persistState.nonFullscreen == true {
            verdict = (true, true)
        } else if persistState.enabled == true
                    || persistState.nonFullscreen == true {
            verdict = (false, false)
        } else {
            verdict = (true, false)
        }
        guard verdict.known else {
            return Inspection(
                stateKnown: false, isOn: false, hasBackup: hasBackup,
                note: LilaCopy.localized(
                    "TikTok 两个玻璃开关的值不一致，无法判定开关状态（未判定为关闭）。关闭一次可按基线写回一致状态。",
                    "TikTok's two glass switches disagree; the switch state cannot be determined (not treated as off). Turning it off once writes back a consistent state."))
        }
        // Caveat when a synced landing point disagrees with
        // the adopted record.
        var note: String? = nil
        func disagrees(_ state: TikTokGlassGroupState) -> Bool {
            state.groupPresent
                && (state.enabled != persistState.enabled
                    || state.nonFullscreen != persistState.nonFullscreen)
        }
        if case .data(let groupData) = readRow(db, TikTokGlassCodec.groupRowKey),
           let groupUnwrapped = TikTokGlassCodec.unwrap(groupData),
           let groupRoot = TikTokGlassCodec
            .decodeArchiveRoot(groupUnwrapped.plist),
           disagrees(TikTokGlassCodec.groupState(in: groupRoot)) {
            note = LilaCopy.localized(
                "groupData 记录的开关值与启动快照不一致，状态以启动快照为准。",
                "The groupData record's switch values disagree with the launch snapshot; the state follows the launch snapshot.")
        }
        return Inspection(
            stateKnown: true, isOn: verdict.on,
            hasBackup: hasBackup, note: note)
    }
}

// MARK: - AppGlassStore façade

extension AppGlassStore {

    private static func tiktokBackupDirectory(_ container: String) -> URL {
        backupDirectory(appID: "tiktok", tag: tag(for: container))
    }

    static func tiktokStatus() throws -> AppGlassStatus {
        let found = try containers(for: AppGlassCatalog.tiktok.bundleID)
        guard !found.isEmpty else {
            throw AppGlassError.containerNotFound(L("TikTok"))
        }
        var accounts: [AppGlassAccountStatus] = []
        for container in found {
            try? Hotd0g.grant(TikTokGlassEngine.storageDirectory(container))
            try? Hotd0g.grant(TikTokGlassEngine.chunkDirectory(container))
            let inspection = TikTokGlassEngine.inspect(
                container: container,
                backupDir: tiktokBackupDirectory(container))
            accounts.append(AppGlassAccountStatus(
                id: tag(for: container),
                isOn: inspection.isOn,
                value: inspection.isOn ? "1" : "0",
                locked: false,
                hasBackup: inspection.hasBackup,
                stateKnown: inspection.stateKnown,
                stateNote: inspection.note))
        }
        return AppGlassStatus(accounts: accounts)
    }

    static func setTikTokEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        let found = try containers(for: AppGlassCatalog.tiktok.bundleID)
        guard !found.isEmpty else {
            throw AppGlassError.containerNotFound(L("TikTok"))
        }
        // Per-container accounting, mirroring the Douyin
        // route: every container is attempted, a partial
        // write is reported as partial — never as a clean
        // success or a clean failure.
        var written = 0
        var failures: [Error] = []
        for container in found {
            do {
                try Hotd0g.grant(
                    TikTokGlassEngine.storageDirectory(container))
                try? Hotd0g.grant(
                    TikTokGlassEngine.chunkDirectory(container))
                let log = NSMutableString()
                try TikTokGlassEngine.setEnabled(
                    container: container,
                    backupDir: tiktokBackupDirectory(container),
                    enabled: enabled, log: log)
                FacetLog.shared.append(
                    "[tiktok-writer] setEnabled(\(enabled))\n\(log)")
                written += 1
            } catch {
                FacetLog.shared.append(
                    "[tiktok-writer] setEnabled(\(enabled)) failed: "
                    + "\(error.localizedDescription)")
                failures.append(error)
            }
        }
        if !failures.isEmpty {
            if written == 0 { throw failures[0] }
            let details = failures.map(\.localizedDescription)
                .joined(separator: "；")
            throw AppGlassError.underlying(LilaCopy.localized(
                "TikTok 部分完成：\(written) 个容器已写入，\(failures.count) 个失败：\(details)。已写入的部分可用本页「恢复」还原。",
                "TikTok partially done: \(written) container(s) written, \(failures.count) failed: \(details). Use Restore on this page to undo the written part."))
        }
        return try tiktokStatus()
    }

    static func restoreTikTok() throws -> AppGlassStatus {
        let found = try containers(for: AppGlassCatalog.tiktok.bundleID)
        guard !found.isEmpty else {
            throw AppGlassError.containerNotFound(L("TikTok"))
        }
        var restored = 0
        var sawNoBackup = false
        var failures: [Error] = []
        for container in found {
            do {
                try Hotd0g.grant(
                    TikTokGlassEngine.storageDirectory(container))
                try? Hotd0g.grant(
                    TikTokGlassEngine.chunkDirectory(container))
                let log = NSMutableString()
                try TikTokGlassEngine.restore(
                    container: container,
                    backupDir: tiktokBackupDirectory(container),
                    log: log)
                FacetLog.shared.append("[tiktok-writer] restore\n\(log)")
                restored += 1
            } catch let error as AppGlassError {
                if case .noBackup = error {
                    sawNoBackup = true
                } else {
                    failures.append(error)
                }
            } catch {
                failures.append(error)
            }
        }
        if !failures.isEmpty {
            if restored == 0 { throw failures[0] }
            let details = failures.map(\.localizedDescription)
                .joined(separator: "；")
            throw AppGlassError.underlying(LilaCopy.localized(
                "TikTok 部分恢复：\(restored) 个容器已恢复，\(failures.count) 个失败：\(details)。",
                "TikTok partially restored: \(restored) container(s) restored, \(failures.count) failed: \(details)."))
        }
        guard restored > 0 else {
            if sawNoBackup { throw AppGlassError.noBackup(L("TikTok")) }
            throw AppGlassError.containerNotFound(L("TikTok"))
        }
        return try tiktokStatus()
    }
}
