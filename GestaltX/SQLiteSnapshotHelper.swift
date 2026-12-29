// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SQLite3

@_silgen_name("clonefile")
private func apfs_clonefile(_ src: UnsafePointer<CChar>, _ dst: UnsafePointer<CChar>, _ flags: UInt32) -> Int32

/// Zero-lock APFS `clonefile()` copy-on-write snapshot reader for live
/// system SQLite databases (Powerlog, Safari Bookmarks, VoiceMemos).
/// The mechanism is Erosion-CN's `SQLiteSnapshotHelper` (Kianuni,
/// GPL-3.0), reimplemented for LilaShift's `FileManager.default` and
/// localization. The live database is cloned into a private temporary
/// directory and opened there, so the original system file is never
/// locked, written, or mutated; the clone (and its `-wal`/`-shm`
/// sidecars) is deleted when the read finishes.
enum SQLiteSnapshotError: LocalizedError {
    case sourceMissing(String)
    case snapshotFailed(String)
    case openFailed(String)

    var errorDescription: String? {
        switch self {
        case .sourceMissing(let message),
             .snapshotFailed(let message),
             .openFailed(let message):
            return message
        }
    }
}

enum SQLiteSnapshotHelper {
    /// Clones a live SQLite database (and optional `-wal` / `-shm`
    /// sidecars) into a private temporary directory via APFS
    /// copy-on-write `clonefile()`, then opens the clone and runs
    /// `body` against it. Falls back to a plain copy when the
    /// filesystem does not support cloning.
    static func withClonedDatabase<T>(at dbPath: String, body: (OpaquePointer) throws -> T) throws -> T {
        let fm = FileManager.default
        let canonical = (dbPath as NSString).standardizingPath
        guard fm.isReadableFile(atPath: canonical) else {
            throw SQLiteSnapshotError.sourceMissing(String(format: L("The target database does not exist or this app cannot read it: %@"), canonical))
        }

        let snapDir = fm.temporaryDirectory.appendingPathComponent("sql_snap_\(UUID().uuidString)")
        try fm.createDirectory(at: snapDir, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: snapDir)
        }

        let baseName = (canonical as NSString).lastPathComponent
        let dstMain = snapDir.appendingPathComponent(baseName).path

        try cloneOrCopyFile(from: canonical, to: dstMain)
        _ = chmod(dstMain, 0o600)

        for suffix in ["-wal", "-shm"] {
            let srcSide = canonical + suffix
            if fm.isReadableFile(atPath: srcSide) {
                let dstSide = dstMain + suffix
                try? cloneOrCopyFile(from: srcSide, to: dstSide)
                _ = chmod(dstSide, 0o600)
            }
        }

        var db: OpaquePointer?
        // Open the private sandbox clone READONLY first; if WAL recovery
        // needs local shm/wal replay inside the private temp folder,
        // retry on the private clone (zero touch on the system path).
        var rc = sqlite3_open_v2(dstMain, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        if rc == SQLITE_OK, let testDB = db {
            var probeStmt: OpaquePointer?
            let probeRC = sqlite3_prepare_v2(testDB, "SELECT name FROM sqlite_master LIMIT 1;", -1, &probeStmt, nil)
            sqlite3_finalize(probeStmt)
            if probeRC != SQLITE_OK {
                sqlite3_close(testDB)
                db = nil
                try? fm.removeItem(atPath: dstMain + "-shm")
                rc = sqlite3_open_v2(dstMain, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil)
            }
        } else {
            if let existing = db { sqlite3_close(existing) }
            db = nil
            try? fm.removeItem(atPath: dstMain + "-shm")
            rc = sqlite3_open_v2(dstMain, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil)
        }

        guard rc == SQLITE_OK, let validDB = db else {
            let message = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? String(format: L("Error code %d"), rc)
            if let existing = db { sqlite3_close(existing) }
            throw SQLiteSnapshotError.openFailed(String(format: L("Could not open the database snapshot: %@"), message))
        }
        sqlite3_busy_timeout(validDB, 1500)
        defer {
            sqlite3_close(validDB)
        }
        return try body(validDB)
    }

    private static func cloneOrCopyFile(from src: String, to dst: String) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: dst) {
            try? fm.removeItem(atPath: dst)
        }
        if apfs_clonefile(src, dst, 0) == 0 {
            return
        }
        do {
            try fm.copyItem(atPath: src, toPath: dst)
        } catch {
            throw SQLiteSnapshotError.snapshotFailed(String(format: L("Could not create the read-only snapshot: %@"), error.localizedDescription))
        }
    }

    static func columnNames(in table: String, db: OpaquePointer) -> Set<String> {
        let safeTable = table.replacingOccurrences(of: "\"", with: "")
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\"\(safeTable)\");", -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            return []
        }
        defer { sqlite3_finalize(validStmt) }
        var columns = Set<String>()
        while sqlite3_step(validStmt) == SQLITE_ROW {
            if let name = sqlite3_column_text(validStmt, 1) {
                columns.insert(String(cString: name))
            }
        }
        return columns
    }

    static func allTables(in db: OpaquePointer) -> [String] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type='table';", -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            return []
        }
        defer { sqlite3_finalize(validStmt) }
        var list: [String] = []
        while sqlite3_step(validStmt) == SQLITE_ROW {
            if let name = sqlite3_column_text(validStmt, 0) {
                list.append(String(cString: name))
            }
        }
        return list
    }

    /// Line G2 (W-20c): an editable working copy of a database.
    /// The main file and any `-wal` / `-shm` sidecars are cloned
    /// (APFS copy-on-write when available) into a private working
    /// directory; the original is never opened for writing. The
    /// caller edits the copy and either commits it back through
    /// `W6SQLiteDocument.commit` (integrity check + backup +
    /// sidecar policy) or discards it with
    /// `discardEditableCopy`.
    static func editableCopy(of dbPath: String) throws -> URL {
        let fm = FileManager.default
        let canonical = (dbPath as NSString).standardizingPath
        guard fm.isReadableFile(atPath: canonical) else {
            throw SQLiteSnapshotError.sourceMissing(String(format: L("The target database does not exist or this app cannot read it: %@"), canonical))
        }
        let workDir = fm.temporaryDirectory.appendingPathComponent("sql_edit_\(UUID().uuidString)")
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        let baseName = (canonical as NSString).lastPathComponent
        let dstMain = workDir.appendingPathComponent(baseName).path
        try cloneOrCopyFile(from: canonical, to: dstMain)
        _ = chmod(dstMain, 0o600)
        for suffix in ["-wal", "-shm"] {
            let srcSide = canonical + suffix
            if fm.isReadableFile(atPath: srcSide) {
                let dstSide = dstMain + suffix
                try? cloneOrCopyFile(from: srcSide, to: dstSide)
                _ = chmod(dstSide, 0o600)
            }
        }
        return URL(fileURLWithPath: dstMain)
    }

    static func discardEditableCopy(_ copy: URL) {
        try? FileManager.default.removeItem(at: copy.deletingLastPathComponent())
    }

    /// `PRAGMA quick_check` must report exactly "ok".
    static func quickCheck(_ db: OpaquePointer) -> Bool {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA quick_check;", -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else { return false }
        defer { sqlite3_finalize(validStmt) }
        guard sqlite3_step(validStmt) == SQLITE_ROW,
              let text = sqlite3_column_text(validStmt, 0) else { return false }
        return String(cString: text) == "ok"
    }

    static func stringCol(_ stmt: OpaquePointer, _ idx: Int32) -> String? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL,
              let ptr = sqlite3_column_text(stmt, idx) else {
            return nil
        }
        return String(cString: ptr)
    }

    static func doubleCol(_ stmt: OpaquePointer, _ idx: Int32) -> Double? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL else { return nil }
        return sqlite3_column_double(stmt, idx)
    }

    static func intCol(_ stmt: OpaquePointer, _ idx: Int32) -> Int? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL else { return nil }
        return Int(sqlite3_column_int64(stmt, idx))
    }

    static func int64Col(_ stmt: OpaquePointer, _ idx: Int32) -> Int64? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(stmt, idx)
    }
}
