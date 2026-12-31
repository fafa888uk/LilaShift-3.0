// SPDX-License-Identifier: GPL-3.0-only
// W6 Get Info panel (W-06, audit item 1-14) plus the shared
// editor safety net used by every W6 viewer/editor in this line.
//
// Get Info shows the full stat record — size, creation and
// modification dates, owner, group, permissions, inode, link
// count — and a SHA-256 digest computed with the backup line's
// single implementation (`BackupEngine.sha256Hex`). Every row
// copies its value on tap. A failed stat surfaces the POSIX
// errno and its strerror text, never a generic failure.
//
// Safety net: the W-17 unified backup hook is not in this tree
// yet, so editors in this line use the local equivalent here —
// `W6EditorSafety.backup` copies the file into the app's
// Documents/W6Backups folder (visible in Files) and verifies the
// copy by digest before any edit proceeds; `writeInPlace` keeps
// the original inode; `W6OperationLog` appends one JSON line per
// mutation so permission changes and saves are auditable. When
// the W-17 hook lands, these call sites re-point at it.
import Foundation
import SwiftUI
import UIKit

// MARK: - Editor safety net (local W-17 equivalent)

enum W6EditorSafety {
    /// App-local backup folder, visible in the Files app.
    static var backupsDirectory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("W6Backups", isDirectory: true)
    }

    /// Copy `url` into the backup folder and verify the copy by
    /// SHA-256 before returning its location. Throws on any
    /// mismatch — an editor must never proceed on an unverified
    /// backup.
    @discardableResult
    static func backup(_ url: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: backupsDirectory, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        var folder = backupsDirectory.appendingPathComponent("\(stamp)-\(url.lastPathComponent)", isDirectory: true)
        var counter = 2
        while fm.fileExists(atPath: folder.path) {
            folder = backupsDirectory.appendingPathComponent("\(stamp)-\(counter)-\(url.lastPathComponent)", isDirectory: true)
            counter += 1
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(url.lastPathComponent)
        try fm.copyItem(at: url, to: target)
        let sourceDigest = try digest(of: url)
        let copyDigest = try digest(of: target)
        guard sourceDigest == copyDigest else {
            throw W6EditorSafetyError.backupVerificationFailed
        }
        W6OperationLog.record(action: "backup", path: url.path, detail: target.path)
        return target
    }

    /// Streamed SHA-256 of a file, via the one shared
    /// implementation in `BackupEngine`.
    static func digest(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try BackupEngine.sha256Hex {
            try handle.read(upToCount: 256 * 1024) ?? Data()
        }
    }

    /// Overwrite an existing file without replacing it: the
    /// inode, permissions and ownership survive. The caller reads
    /// the result back and verifies it.
    static func writeInPlace(_ url: URL, data: Data) throws {
        let handle = try FileHandle(forWritingTo: url)
        do {
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: data)
            try handle.truncate(atOffset: UInt64(data.count))
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
    }

    /// Overwrite a byte range in place (hex editor): the file
    /// size never changes.
    static func writeRangeInPlace(_ url: URL, offset: UInt64, data: Data) throws {
        let handle = try FileHandle(forWritingTo: url)
        do {
            try handle.seek(toOffset: offset)
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
    }
}

enum W6EditorSafetyError: LocalizedError {
    case backupVerificationFailed

    var errorDescription: String? {
        switch self {
        case .backupVerificationFailed:
            return L("The backup copy did not verify, so nothing was changed.")
        }
    }
}

/// Append-only JSON-lines operation log inside the backup
/// folder: backups, permission changes, saves and deletions are
/// recorded with the path and the detail that proves them.
enum W6OperationLog {
    static var logURL: URL { W6EditorSafety.backupsDirectory.appendingPathComponent("operations.jsonl") }

    static func record(action: String, path: String, detail: String) {
        let fm = FileManager.default
        try? fm.createDirectory(at: W6EditorSafety.backupsDirectory, withIntermediateDirectories: true)
        let entry: [String: String] = [
            "time": ISO8601DateFormatter().string(from: Date()),
            "action": action,
            "path": path,
            "detail": detail,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: entry),
              var line = String(data: data, encoding: .utf8) else { return }
        line += "\n"
        if let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? line.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - Get Info engine (W-06 / 1-14)

struct W6FileInfoError: LocalizedError {
    let code: Int32
    let operation: String

    var message: String { String(cString: strerror(code)) }
    var errorDescription: String? {
        String(format: L("(%@ failed: errno %d — %@)"), operation, code, message)
    }
}

struct W6FileInfo: Equatable, Sendable {
    let path: String
    let name: String
    let kindText: String
    let size: Int64
    let createdAt: Date?
    let modifiedAt: Date?
    let ownerName: String
    let ownerID: UInt32
    let groupName: String
    let groupID: UInt32
    let permissions: Int
    let permissionsText: String
    let inode: UInt64
    let linkCount: Int
    let isDirectory: Bool
    let isSymbolicLink: Bool

    static func inspect(path: String) throws -> W6FileInfo {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            throw W6FileInfoError(code: errno, operation: "lstat")
        }
        let mode = info.st_mode
        let typeBits = mode & S_IFMT
        let isDirectory = typeBits == S_IFDIR
        let isLink = typeBits == S_IFLNK
        let kind: String
        if isDirectory { kind = L("Directory") }
        else if isLink { kind = L("Symbolic Link") }
        else { kind = L("Regular File") }
        let owner = getpwuid(info.st_uid).map { String(cString: $0.pointee.pw_name) } ?? "\(info.st_uid)"
        let group = getgrgid(info.st_gid).map { String(cString: $0.pointee.gr_name) } ?? "\(info.st_gid)"
        let created = Date(timeIntervalSince1970: TimeInterval(info.st_birthtimespec.tv_sec)
                           + TimeInterval(info.st_birthtimespec.tv_nsec) / 1_000_000_000)
        let modified = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)
                            + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000)
        return W6FileInfo(
            path: path,
            name: (path as NSString).lastPathComponent,
            kindText: kind,
            size: Int64(info.st_size),
            createdAt: created,
            modifiedAt: modified,
            ownerName: owner, ownerID: info.st_uid,
            groupName: group, groupID: info.st_gid,
            permissions: Int(mode & 0o7777),
            permissionsText: permissionString(mode: mode),
            inode: UInt64(info.st_ino),
            linkCount: Int(info.st_nlink),
            isDirectory: isDirectory,
            isSymbolicLink: isLink)
    }

    /// "rwxr-xr-x" style rendering of the nine permission bits
    /// plus the file-type lead character.
    static func permissionString(mode: mode_t) -> String {
        let lead: String
        switch mode & S_IFMT {
        case S_IFDIR: lead = "d"
        case S_IFLNK: lead = "l"
        default: lead = "-"
        }
        let bits: [(mode_t, String)] = [
            (S_IRUSR, "r"), (S_IWUSR, "w"), (S_IXUSR, "x"),
            (S_IRGRP, "r"), (S_IWGRP, "w"), (S_IXGRP, "x"),
            (S_IROTH, "r"), (S_IWOTH, "w"), (S_IXOTH, "x"),
        ]
        return lead + bits.map { (mode & $0) != 0 ? $1 : "-" }.joined()
    }
}

// MARK: - Get Info view

struct W6FileInfoView: View {
    let url: URL

    @State private var info: W6FileInfo?
    @State private var failure: W6FileInfoError?
    @State private var digest: String?
    @State private var digestFailure: String?
    @State private var copied = false

    var body: some View {
        Group {
            if let info {
                List {
                    Section {
                        row(L("Name"), info.name)
                        row(L("Path"), info.path)
                        row(L("Type"), info.kindText)
                        if !info.isDirectory {
                            row(L("Size"), "\(W6Format.bytes(info.size)) (\(info.size))")
                        }
                        if let created = info.createdAt { row(L("Created"), Self.dateText(created)) }
                        if let modified = info.modifiedAt { row(L("Modified"), Self.dateText(modified)) }
                        row(L("Owner"), "\(info.ownerName) (\(info.ownerID))")
                        row(L("Group"), "\(info.groupName) (\(info.groupID))")
                        row(L("Permissions"), "\(info.permissionsText) (\(String(info.permissions, radix: 8)))")
                        row(L("Inode"), "\(info.inode)")
                        row(L("Links"), "\(info.linkCount)")
                        if !info.isDirectory {
                            row("SHA-256", digest ?? digestFailure ?? L("Computing checksum…"))
                        }
                    } footer: {
                        Text(L("Tap a row to copy its value."))
                    }
                }
            } else if let failure {
                ContentUnavailableView(
                    L("Could not read this item."),
                    systemImage: "exclamationmark.triangle",
                    description: Text(failure.errorDescription ?? failure.message))
            } else {
                ProgressView(L("Loading…"))
            }
        }
        .navigationTitle(L("Get Info"))
        .overlay(alignment: .top) {
            if copied {
                Text(L("Copied"))
                    .font(.caption).padding(6)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.top, 8)
            }
        }
        .task { load() }
    }

    private func row(_ label: String, _ value: String) -> some View {
        Button {
            UIPasteboard.general.string = value
            copied = true
            Task { try? await Task.sleep(nanoseconds: 1_200_000_000); copied = false }
        } label: {
            HStack {
                Text(label).foregroundStyle(.secondary)
                Spacer()
                Text(value).multilineTextAlignment(.trailing).lineLimit(3)
            }
        }
        .buttonStyle(.plain)
    }

    private static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter.string(from: date)
    }

    private func load() {
        let path = url.path
        Task.detached(priority: .userInitiated) {
            var result: W6FileInfo?
            var caught: W6FileInfoError?
            do { result = try W6FileInfo.inspect(path: path) }
            catch let error as W6FileInfoError { caught = error }
            catch { caught = W6FileInfoError(code: -1, operation: "lstat") }
            let finalResult = result
            let finalFailure = caught
            await MainActor.run {
                info = finalResult
                self.failure = finalFailure
            }
            if let finalResult, !finalResult.isDirectory {
                do {
                    let value = try W6EditorSafety.digest(of: url)
                    await MainActor.run { digest = value }
                } catch {
                    let ns = error as NSError
                    await MainActor.run { digestFailure = "errno \(ns.code)" }
                }
            }
        }
    }
}
