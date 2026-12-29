// SPDX-License-Identifier: GPL-3.0-only
// W-20c / T-26 (audit 1-11): SQLite browser and editor for any
// .db file. Browsing lists tables, views, their schema and
// paged rows. Editing NEVER touches the original: it works on
// an editable clone made by `SQLiteSnapshotHelper.editableCopy`
// (sidecars cloned along), and commit is a separate explicit
// step — PRAGMA quick_check on the copy must pass, the original
// is backed up through the editor safety net, and only then is
// the copy written back in place inside the same flow.
//
// Sidecar policy (stated in the UI as well): the copy carries
// its own -wal/-shm, which is checkpointed before write-back so
// the copy's main file is complete. If the ORIGINAL database
// has a non-empty -wal of its own, commit is refused — that WAL
// may hold data this editor has never seen, and overwriting the
// main file under it would corrupt the database. Open the
// database in its own app once so it checkpoints, then retry.
import Foundation
import SQLite3
import SwiftUI
import Combine

struct W6SQLiteTableInfo: Identifiable, Equatable {
    let name: String
    let isView: Bool
    let schema: String
    var id: String { name }
}

enum W6SQLiteValue: Equatable {
    case null
    case int(Int64)
    case real(Double)
    case text(String)
    case blob(Int)

    var display: String {
        switch self {
        case .null: return "NULL"
        case .int(let value): return "\(value)"
        case .real(let value): return "\(value)"
        case .text(let value): return value
        case .blob(let count): return "BLOB (\(count))"
        }
    }
}

struct W6SQLiteRow: Identifiable, Equatable {
    let rowid: Int64?
    let values: [W6SQLiteValue]
    var id: String { rowid.map { "rowid-\($0)" } ?? "row-\(values.map(\.display).joined(separator: "|"))" }
}

final class W6SQLiteDocument: ObservableObject {
    let originalURL: URL
    let copyURL: URL
    private var db: OpaquePointer?
    @Published var tables: [W6SQLiteTableInfo] = []
    @Published var hasUncommittedChanges = false

    init(url: URL) throws {
        self.originalURL = url
        self.copyURL = try SQLiteSnapshotHelper.editableCopy(of: url.path)
        var handle: OpaquePointer?
        guard sqlite3_open_v2(copyURL.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let handle else {
            if let handle { sqlite3_close(handle) }
            throw SQLiteSnapshotError.openFailed(L("The database copy could not be opened for editing."))
        }
        self.db = handle
        sqlite3_busy_timeout(handle, 1500)
        reloadTables()
    }

    deinit {
        if let db { sqlite3_close(db) }
        SQLiteSnapshotHelper.discardEditableCopy(copyURL)
    }

    private func reloadTables() {
        guard let db else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT name, type, sql FROM sqlite_master WHERE type IN ('table','view') AND name NOT LIKE 'sqlite_%' ORDER BY name;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        var result: [W6SQLiteTableInfo] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let name = sqlite3_column_text(stmt, 0) else { continue }
            let type = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? "table"
            let sql = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
            result.append(W6SQLiteTableInfo(name: String(cString: name), isView: type == "view", schema: sql))
        }
        tables = result
    }

    /// Column names in declaration order (PRAGMA table_info).
    func orderedColumns(of table: String) -> [String] {
        guard let db else { return [] }
        let safe = table.replacingOccurrences(of: "\"", with: "\"\"")
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\"\(safe)\");", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        var names: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let name = sqlite3_column_text(stmt, 1) { names.append(String(cString: name)) }
        }
        return names
    }

    func rows(of table: String, limit: Int = 100, offset: Int = 0) -> [W6SQLiteRow] {
        guard let db else { return [] }
        let safe = table.replacingOccurrences(of: "\"", with: "\"\"")
        // rowid first when the table has one; WITHOUT ROWID
        // tables fall back to a plain select and stay read-only.
        for sql in ["SELECT rowid, * FROM \"\(safe)\" LIMIT \(limit) OFFSET \(offset);",
                    "SELECT * FROM \"\(safe)\" LIMIT \(limit) OFFSET \(offset);"] {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
            defer { sqlite3_finalize(stmt) }
            let hasRowid = sql.contains("rowid")
            let columnCount = sqlite3_column_count(stmt)
            var result: [W6SQLiteRow] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                var values: [W6SQLiteValue] = []
                var rowid: Int64?
                let start: Int32 = hasRowid ? 1 : 0
                if hasRowid { rowid = sqlite3_column_int64(stmt, 0) }
                for index in start..<columnCount {
                    switch sqlite3_column_type(stmt, index) {
                    case SQLITE_INTEGER: values.append(.int(sqlite3_column_int64(stmt, index)))
                    case SQLITE_FLOAT: values.append(.real(sqlite3_column_double(stmt, index)))
                    case SQLITE_TEXT:
                        values.append(.text(sqlite3_column_text(stmt, index).map { String(cString: $0) } ?? ""))
                    case SQLITE_BLOB: values.append(.blob(Int(sqlite3_column_bytes(stmt, index))))
                    default: values.append(.null)
                    }
                }
                result.append(W6SQLiteRow(rowid: rowid, values: values))
            }
            return result
        }
        return []
    }

    // MARK: Editing (on the copy, inside transactions)

    private func exec(_ sql: String) -> Bool {
        guard let db else { return false }
        return sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    func updateCell(table: String, rowid: Int64, column: String, newValue: W6SQLiteValue) -> Bool {
        guard let db else { return false }
        let safeTable = table.replacingOccurrences(of: "\"", with: "\"\"")
        let safeColumn = column.replacingOccurrences(of: "\"", with: "\"\"")
        guard exec("BEGIN IMMEDIATE;") else { return false }
        var stmt: OpaquePointer?
        let sql = "UPDATE \"\(safeTable)\" SET \"\(safeColumn)\" = ? WHERE rowid = ?;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            _ = exec("ROLLBACK;")
            return false
        }
        defer { sqlite3_finalize(stmt) }
        switch newValue {
        case .null: sqlite3_bind_null(stmt, 1)
        case .int(let value): sqlite3_bind_int64(stmt, 1, value)
        case .real(let value): sqlite3_bind_double(stmt, 1, value)
        case .text(let value): sqlite3_bind_text(stmt, 1, value, -1, SQLITE_TRANSIENT)
        case .blob: _ = exec("ROLLBACK;"); return false
        }
        sqlite3_bind_int64(stmt, 2, rowid)
        let ok = sqlite3_step(stmt) == SQLITE_DONE && sqlite3_changes(db) == 1
        if ok { hasUncommittedChanges = true }
        return exec(ok ? "COMMIT;" : "ROLLBACK;") && ok
    }

    func deleteRow(table: String, rowid: Int64) -> Bool {
        guard let db else { return false }
        let safeTable = table.replacingOccurrences(of: "\"", with: "\"\"")
        guard exec("BEGIN IMMEDIATE;") else { return false }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM \"\(safeTable)\" WHERE rowid = ?;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { _ = exec("ROLLBACK;"); return false }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, rowid)
        let ok = sqlite3_step(stmt) == SQLITE_DONE && sqlite3_changes(db) == 1
        if ok { hasUncommittedChanges = true }
        return exec(ok ? "COMMIT;" : "ROLLBACK;") && ok
    }

    func insertRow(table: String) -> Bool {
        let safeTable = table.replacingOccurrences(of: "\"", with: "\"\"")
        guard exec("BEGIN IMMEDIATE;") else { return false }
        let ok = exec("INSERT INTO \"\(safeTable)\" DEFAULT VALUES;")
        if ok { hasUncommittedChanges = true }
        return exec(ok ? "COMMIT;" : "ROLLBACK;") && ok
    }

    /// CSV for one table (RFC-4180 quoting), for export.
    func csv(of table: String) -> String {
        let columns = orderedColumns(of: table)
        func escape(_ field: String) -> String {
            if field.contains(",") || field.contains("\"") || field.contains("\n") {
                return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return field
        }
        var lines = [columns.map(escape).joined(separator: ",")]
        var offset = 0
        while true {
            let page = rows(of: table, limit: 500, offset: offset)
            if page.isEmpty { break }
            for row in page { lines.append(row.values.map { escape($0.display) }.joined(separator: ",")) }
            offset += page.count
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Commit (quick_check + backup + sidecar policy)

    enum CommitError: LocalizedError {
        case integrityCheckFailed
        case originalHasLiveWAL
        case writebackFailed(String)

        var errorDescription: String? {
            switch self {
            case .integrityCheckFailed:
                return L("The integrity check failed, so nothing was written back.")
            case .originalHasLiveWAL:
                return L("The original database has an uncheckpointed WAL sidecar file, so the commit is refused. Open the database in its app once so it checkpoints, then try again.")
            case .writebackFailed(let message):
                return message
            }
        }
    }

    func commit() throws {
        guard let db else { throw CommitError.writebackFailed(L("Could not read this item.")) }
        guard SQLiteSnapshotHelper.quickCheck(db) else { throw CommitError.integrityCheckFailed }
        // Checkpoint the copy so its main file is complete.
        _ = exec("PRAGMA wal_checkpoint(TRUNCATE);")
        let fm = FileManager.default
        let walPath = originalURL.path + "-wal"
        if let size = (try? fm.attributesOfItem(atPath: walPath)[.size]) as? Int, size > 0 {
            throw CommitError.originalHasLiveWAL
        }
        _ = try W6EditorSafety.backup(originalURL)
        do {
            let data = try Data(contentsOf: copyURL)
            try W6EditorSafety.writeInPlace(originalURL, data: data)
        } catch {
            throw CommitError.writebackFailed(error.localizedDescription)
        }
        // Verify the written-back file opens and checks out.
        var verify: OpaquePointer?
        guard sqlite3_open_v2(originalURL.path, &verify, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let verify, SQLiteSnapshotHelper.quickCheck(verify) else {
            if let verify { sqlite3_close(verify) }
            throw CommitError.writebackFailed(L("The written-back database did not pass its integrity check. The backup copy is kept in the backup folder."))
        }
        sqlite3_close(verify)
        hasUncommittedChanges = false
        W6OperationLog.record(action: "sqlite-commit", path: originalURL.path,
                              detail: "quick_check ok, backup taken, write-back verified")
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

// MARK: - Views

struct W6SQLiteBrowserView: View {
    let url: URL

    @StateObject private var holder: W6SQLiteDocumentHolder
    @State private var status: String?
    @State private var failure: String?
    @State private var shareURLs: [URL] = []

    init(url: URL) {
        self.url = url
        _holder = StateObject(wrappedValue: W6SQLiteDocumentHolder(url: url))
    }

    var body: some View {
        Group {
            if let document = holder.document {
                List {
                    Section {
                        Text(L("Editing works on a copy. Commit runs an integrity check first, backs up the original, then writes the copy back. If the original database has an uncheckpointed WAL file, commit is refused."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section {
                        ForEach(document.tables) { table in
                            NavigationLink {
                                W6SQLiteTableView(document: document, table: table)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(table.name)
                                    Text(table.isView ? L("Views") : L("Tables"))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        Text(L("Tables"))
                    }
                    if let status { Section { Text(status).foregroundStyle(.secondary) } }
                    if let failure { Section { Text(failure).foregroundStyle(.red) } }
                }
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(L("Commit Changes")) { commit(document) }
                            .disabled(!document.hasUncommittedChanges)
                    }
                }
            } else if let error = holder.error {
                ContentUnavailableView(
                    L("Could not read this item."),
                    systemImage: "exclamationmark.triangle",
                    description: Text(error))
            } else {
                ProgressView(L("Loading…"))
            }
        }
        .navigationTitle(L("SQLite Browser"))
    }

    private func commit(_ document: W6SQLiteDocument) {
        do {
            try document.commit()
            status = L("Saved.")
            failure = nil
        } catch {
            failure = error.localizedDescription
            status = nil
        }
    }
}

struct W6SQLiteTableView: View {
    @ObservedObject var document: W6SQLiteDocument
    let table: W6SQLiteTableInfo

    @State private var rows: [W6SQLiteRow] = []
    @State private var page = 0
    @State private var editing: W6SQLiteCellRef?
    @State private var shareURLs: [URL] = []

    private var columns: [String] { document.orderedColumns(of: table.name) }

    var body: some View {
        List {
            Section {
                Text(table.schema).font(.caption.monospaced()).foregroundStyle(.secondary)
            } header: {
                Text(L("Schema"))
            }
            Section {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(columns.enumerated()), id: \.offset) { index, column in
                            if index < row.values.count {
                                HStack(alignment: .top) {
                                    Text(column).font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Text(row.values[index].display).lineLimit(2)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if let rowid = row.rowid, !table.isView {
                                        editing = W6SQLiteCellRef(rowid: rowid, column: column, value: row.values[index])
                                    }
                                }
                            }
                        }
                    }
                    .swipeActions {
                        if let rowid = row.rowid, !table.isView {
                            Button(L("Delete"), role: .destructive) {
                                if document.deleteRow(table: table.name, rowid: rowid) { reload() }
                            }
                        }
                    }
                }
            } header: {
                Text(L("Rows"))
            }
            Section {
                HStack {
                    Button(L("Previous Page")) { page = max(0, page - 1); reload() }
                        .disabled(page == 0)
                    Spacer()
                    Button(L("Next Page")) { page += 1; reload() }
                }
                if !table.isView {
                    Button(L("Add Row")) { if document.insertRow(table: table.name) { reload() } }
                }
                Button(L("Export CSV")) { exportCSV() }
            }
        }
        .navigationTitle(table.name)
        .task { reload() }
        .sheet(item: $editing) { ref in
            W6SQLiteCellEditor(document: document, table: table.name, ref: ref) { reload() }
        }
        .sheet(isPresented: Binding(
            get: { !shareURLs.isEmpty },
            set: { if !$0 { shareURLs = [] } }
        )) {
            W6ShareSheet(urls: shareURLs)
        }
    }

    private func reload() {
        rows = document.rows(of: table.name, limit: 100, offset: page * 100)
    }

    private func exportCSV() {
        let csv = document.csv(of: table.name)
        let target = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(table.name).csv")
        try? csv.write(to: target, atomically: true, encoding: .utf8)
        shareURLs = [target]
    }
}

struct W6SQLiteCellRef: Identifiable {
    let rowid: Int64
    let column: String
    let value: W6SQLiteValue
    var id: String { "\(rowid)-\(column)" }
}

struct W6SQLiteCellEditor: View {
    @ObservedObject var document: W6SQLiteDocument
    let table: String
    let ref: W6SQLiteCellRef
    let onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section { Text(ref.column) } header: { Text(L("Column")) }
                Section {
                    TextField(L("Value"), text: $text)
                    Button(L("Set to NULL")) {
                        if document.updateCell(table: table, rowid: ref.rowid, column: ref.column, newValue: .null) {
                            onDone()
                        }
                        dismiss()
                    }
                }
            }
            .navigationTitle(L("Edit"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Save")) {
                        if document.updateCell(table: table, rowid: ref.rowid, column: ref.column,
                                               newValue: parsedValue()) {
                            onDone()
                        }
                        dismiss()
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                }
            }
            .onAppear { text = ref.value.display == "NULL" ? "" : ref.value.display }
        }
    }

    /// Keep the original storage class where possible: an int
    /// cell stays an int, a real stays a real, everything else
    /// goes back as text (column affinity does the rest).
    private func parsedValue() -> W6SQLiteValue {
        switch ref.value {
        case .int: return Int64(text).map(W6SQLiteValue.int) ?? .text(text)
        case .real: return Double(text).map(W6SQLiteValue.real) ?? .text(text)
        default: return .text(text)
        }
    }
}

final class W6SQLiteDocumentHolder: ObservableObject {
    @Published var document: W6SQLiteDocument?
    @Published var error: String?

    init(url: URL) {
        do { document = try W6SQLiteDocument(url: url) }
        catch { self.error = error.localizedDescription }
    }
}
