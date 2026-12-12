// SPDX-License-Identifier: GPL-3.0-only
// Backup engine (Stage 5, ADR-2-08): the single owner of backup
// creation and of SHA-256 in the app.
//
// - SHA-256: `sha256Hex(of:)` is the ONE implementation. Every other
//   digest call in the app delegates to it (`GestaltFileStore`,
//   `HistoryJournal`, `CustomizationFiles`, `SystemSettingsStore`),
//   so a digest can never silently disagree between two call sites.
// - Pre-write backup: `createPreWriteBackup` is the AppCore
//   orchestration entry point for the §3.4 rule — never write
//   without a fresh backup first. The caller passes the record to
//   `GestaltFileStore.commit(preWriteBackup:)`; commit verifies the
//   record covers the pre-write bytes and skips its internal backup
//   (no double backup). When no record is supplied, commit still
//   creates the backup itself, so the rule holds on every path.
import CryptoKit
import Foundation
import ZIPFoundation

enum BackupEngine {
    /// The canonical SHA-256 hex digest. The only implementation in
    /// the app; all other digest helpers delegate here.
    static func sha256Hex(of data: Data) -> String {
        hex(sha256Digest(of: data))
    }

    /// Raw digest for callers that only compare identity; no text allocation.
    static func sha256Digest(of data: Data) -> SHA256.Digest {
        SHA256.hash(data: data)
    }

    /// Hash streamed bytes with the same implementation. Empty ends the
    /// stream; propagating read errors prevents accepting a partial digest.
    static func sha256Hex(readChunk: () throws -> Data) rethrows -> String {
        var hasher = SHA256()
        while true {
            let chunk = try readChunk()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hex(hasher.finalize())
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Creates a fresh pre-write backup of the snapshot's current
    /// state through the store and returns its record. `reason` is
    /// the device-write reason ("Before applying" /
    /// "Before restoring"); a locally opened file always records
    /// "Before editing" with `.importedHistory` provenance, matching
    /// what `commit` used to do internally. The store verifies the
    /// backup by read-back before returning, so a returned record
    /// always covers bytes that are on disk.
    static func createPreWriteBackup(store: GestaltFileStore,
                                     snapshot: DocumentSnapshot,
                                     reason: String) async throws -> BackupRecord {
        try await store.createPreWriteBackup(snapshot, reason: reason)
    }
}

extension GestaltFileStore {
    /// Keep source files untouched and stage only the finished archive, never plaintext copies.
    func archiveBackups(_ records: [BackupRecord],
                        sealingWith seal: @Sendable (Data) throws -> Data) throws -> TemporaryExport {
        let expected = Set(records.map(\.filename))
        guard !records.isEmpty, expected.count == records.count else {
            throw GestaltFailure("The backup could not be verified. No system changes were made.")
        }
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: destination) }
        do {
            let archive = try Archive(url: destination, accessMode: .create)
            for record in records {
                try Task.checkCancellation()
                let data = try backupExportData(record, sealingWith: seal)
                try archive.addEntry(with: record.filename, type: .file,
                                     uncompressedSize: Int64(data.count), compressionMethod: .deflate) { offset, count in
                    let start = Int(offset)
                    let end = min(start + count, data.count)
                    guard start < end else { return Data() }
                    return data.subdata(in: start..<end)
                }
            }
        }
        let check = try Archive(url: destination, accessMode: .read)
        guard Set(check.map(\.path)) == expected else {
            throw GestaltFailure("The backup could not be verified. No system changes were made.")
        }
        try Task.checkCancellation()
        return try TemporaryExport(copying: destination, name: "LilaShift-Backups.zip")
    }
}
