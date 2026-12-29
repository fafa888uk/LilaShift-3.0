// SPDX-License-Identifier: GPL-3.0-only
//
//  APFSStagingVault.swift
//  APFS copy-on-write staging + transactional replace with
//  rollback, for large-file replacement and cross-container
//  restore paths. Mechanism reference: the staging-vault
//  policy of QuinnTangO/3106 v3.2.14 (GPL-3.0; see
//  THIRD_PARTY_NOTICES) — clonefile staging, a pre-replace
//  backup sibling, and residue protection — reimplemented
//  against LilaShift's own file channels.
//
//  Why this exists: until now the only clonefile user was
//  the read-only SQLite snapshot helper, and restores went
//  through ZIP archives plus a pre-restore archive copy.
//  Replacing one large file in place had no atomic story:
//  a failed or interrupted replace could leave the target
//  missing or half-written. The vault gives every such
//  replace the same transaction:
//
//    stage    — clone (CoW, near-free) or copy the new file
//               into a staging sibling of the target;
//    backup   — rename the current target to
//               `<name>.lila-pre-replace-bak`;
//    commit   — move the staged file into place and verify
//               by read-back (byte count + SHA-256);
//    rollback — any failure after the backup step moves the
//               backup back, so the target is never left
//               missing; residue from an interrupted
//               transaction is detectable and recoverable
//               through `recoverResidue`.
//
//  All operations run on paths the caller has already been
//  granted access to (a lease, a token, the app container);
//  the vault itself acquires nothing.

import CryptoKit
import Foundation

@_silgen_name("clonefile")
private func lila_apfs_clonefile(_ src: UnsafePointer<CChar>, _ dst: UnsafePointer<CChar>, _ flags: UInt32) -> Int32

enum APFSStagingVault {
    /// Suffix of the transactional backup sibling.
    static let backupSuffix = ".lila-pre-replace-bak"
    /// Suffix of the staging sibling.
    static let stagingSuffix = ".lila-staging"

    enum VaultError: LocalizedError {
        case sourceMissing(String)
        case targetMissing(String)
        case verificationFailed(String)
        case io(String)

        var errorDescription: String? {
            switch self {
            case .sourceMissing(let path):
                return LilaCopy.localized("源文件不存在：", "Source file is missing: ") + path
            case .targetMissing(let path):
                return LilaCopy.localized("目标文件不存在：", "Target file is missing: ") + path
            case .verificationFailed(let detail):
                return LilaCopy.localized("替换后回读校验失败：", "Post-replace read-back verification failed: ") + detail
            case .io(let detail):
                return detail
            }
        }
    }

    /// Whether `path` is a transactional backup sibling.
    static func isBackupSibling(_ path: String) -> Bool {
        path.hasSuffix(backupSuffix)
    }

    /// The backup sibling path for a target.
    static func backupPath(for target: String) -> String {
        target + backupSuffix
    }

    /// The staging sibling path for a target.
    static func stagingPath(for target: String) -> String {
        target + stagingSuffix
    }

    /// The original target path for a backup sibling, or nil
    /// when the path is not one.
    static func targetPath(forBackup path: String) -> String? {
        guard isBackupSibling(path) else { return nil }
        return String(path.dropLast(backupSuffix.count))
    }

    /// SHA-256 of a file's contents, read in chunks.
    static func sha256(ofFile path: String) throws -> String {
        guard let handle = FileHandle(forReadingAtPath: path) else {
            throw VaultError.sourceMissing(path)
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1 << 20) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Byte count of a file.
    static func byteCount(ofFile path: String) -> Int64? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        return (attrs?[.size] as? NSNumber)?.int64Value
    }

    /// Clones (APFS CoW) or copies `source` onto `destination`,
    /// replacing any file already there.
    static func cloneOrCopy(from source: String, to destination: String) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source) else {
            throw VaultError.sourceMissing(source)
        }
        if fm.fileExists(atPath: destination) {
            try fm.removeItem(atPath: destination)
        }
        if lila_apfs_clonefile(source, destination, 0) == 0 {
            return
        }
        do {
            try fm.copyItem(atPath: source, toPath: destination)
        } catch {
            throw VaultError.io(error.localizedDescription)
        }
    }

    /// Transactionally replaces `target` with the contents of
    /// `source`, verifying by read-back. On any failure after
    /// the backup step the original target is restored before
    /// the error is thrown — the target is never left missing
    /// or half-written. On success the backup sibling is
    /// removed (the caller that needs a durable restore point
    /// keeps its own backup; this one is purely transactional).
    static func replaceFile(at target: String, with source: String) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: target) else {
            throw VaultError.targetMissing(target)
        }
        let expectedHash = try sha256(ofFile: source)
        guard let expectedBytes = byteCount(ofFile: source) else {
            throw VaultError.sourceMissing(source)
        }
        let staging = stagingPath(for: target)
        let backup = backupPath(for: target)
        // Residue from an interrupted earlier transaction is
        // recovered first, so this transaction starts from the
        // true current target.
        _ = try? recoverResidue(around: target)
        do {
            try cloneOrCopy(from: source, to: staging)
            if fm.fileExists(atPath: backup) {
                try fm.removeItem(atPath: backup)
            }
            try fm.moveItem(atPath: target, toPath: backup)
            do {
                try fm.moveItem(atPath: staging, toPath: target)
            } catch {
                // Commit failed: put the original back before
                // reporting anything.
                try? fm.moveItem(atPath: backup, toPath: target)
                throw VaultError.io(error.localizedDescription)
            }
            // Read-back verification: byte count and hash must
            // match the source exactly, or roll back.
            let actualBytes = byteCount(ofFile: target)
            let actualHash = try sha256(ofFile: target)
            guard actualBytes == expectedBytes, actualHash == expectedHash else {
                try? fm.removeItem(atPath: target)
                try? fm.moveItem(atPath: backup, toPath: target)
                throw VaultError.verificationFailed(
                    "expected \(expectedBytes) bytes sha256 \(expectedHash), read back "
                    + "\(actualBytes.map { "\($0)" } ?? "?") bytes sha256 \(actualHash)")
            }
            try fm.removeItem(atPath: backup)
        } catch let error as VaultError {
            try? fm.removeItem(atPath: staging)
            throw error
        } catch {
            try? fm.removeItem(atPath: staging)
            throw VaultError.io(error.localizedDescription)
        }
    }

    /// Recovers residue of an interrupted transaction around
    /// `target`: a leftover backup sibling with a missing
    /// target means the process died mid-commit — the backup
    /// is moved back. A leftover staging sibling is partial
    /// by definition and is deleted. Returns true when any
    /// residue was found and handled.
    @discardableResult
    static func recoverResidue(around target: String) throws -> Bool {
        let fm = FileManager.default
        var handled = false
        let backup = backupPath(for: target)
        if fm.fileExists(atPath: backup) {
            if !fm.fileExists(atPath: target) {
                try fm.moveItem(atPath: backup, toPath: target)
            }
            handled = true
        }
        let staging = stagingPath(for: target)
        if fm.fileExists(atPath: staging) {
            try fm.removeItem(atPath: staging)
            handled = true
        }
        return handled
    }

    /// Finds backup siblings left anywhere under `directory`
    /// (one level deep), for a recovery sweep after a crash.
    static func residueBackups(under directory: String) -> [String] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: directory) else { return [] }
        return entries
            .map { (directory as NSString).appendingPathComponent($0) }
            .filter { isBackupSibling($0) }
            .sorted()
    }
}
