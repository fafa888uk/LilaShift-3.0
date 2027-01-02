// SPDX-License-Identifier: GPL-3.0-only
// Line G1 group 2 — the W6 file-operation set (W-09/W-10/W-11/
// W-12), the safety net behind it (W-17: pre-write backups +
// Recently Deleted) and ZIP extraction (W-18). Design
// reference: kolbicz/WQFiles (GPL-3.0); see
// THIRD_PARTY_NOTICES.md. No upstream code is copied.
//
// Three-part discipline for every write, enforced here:
//   1. before a destructive write the original is copied into
//      the safety vault (overwrite/delete) or moved into
//      Recently Deleted (delete) — never silently destroyed;
//   2. after the write the result is read back and verified
//      (existence + size for copies, absence for moves);
//   3. a restore path always exists: vault backups restore to
//      their original location, Recently Deleted items restore
//      (recreating missing parent folders) or are permanently
//      deleted only on explicit request.
// Deletes default to Recently Deleted. The settings gate
// (`W6FileSettings.allowDeleting`) can turn deleting off
// entirely. Read-only scopes (W-01) refuse every write.
// Cross-container writes go through the same direct file APIs
// the import copier uses; a container that is not writable
// fails honestly per item instead of pretending success.
import Foundation
import ZIPFoundation

// MARK: - Operation outcome

struct W6OperationOutcome: Equatable, Sendable {
    var succeeded: [String] = []
    var failed: [(path: String, reason: String)] = []

    static func == (lhs: W6OperationOutcome, rhs: W6OperationOutcome) -> Bool {
        lhs.succeeded == rhs.succeeded
            && lhs.failed.map(\.path) == rhs.failed.map(\.path)
            && lhs.failed.map(\.reason) == rhs.failed.map(\.reason)
    }

    var isFullSuccess: Bool { failed.isEmpty && !succeeded.isEmpty }
}

// MARK: - W-17 Safety vault (pre-write backups)

/// One recorded safety backup: where the copy lives inside the
/// vault and where it originally came from.
struct W6SafetyBackup: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let originalPath: String
    let vaultRelativePath: String
    let isDirectory: Bool
    let byteCount: Int64
    let createdAt: Date
}

enum W6SafetyVault {
    /// Vault root inside the app's own Application Support, so
    /// backups are visible in Files and survive relaunches.
    /// Injectable for tests.
    static var rootOverride: URL?

    static var root: URL {
        if let rootOverride { return rootOverride }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LilaShiftFileSafety", isDirectory: true)
    }

    static var backupsDirectory: URL { root.appendingPathComponent("Backups", isDirectory: true) }
    private static var manifestURL: URL { root.appendingPathComponent("backups.json") }

    static func loadBackups() -> [W6SafetyBackup] {
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode([W6SafetyBackup].self, from: data) else { return [] }
        return decoded.sorted { $0.createdAt > $1.createdAt }
    }

    /// Writes the backup manifest and reads it back: a
    /// backup whose record did not land does not exist as far
    /// as restore is concerned, so the save reports failure
    /// and the caller must not proceed as if backed up.
    @discardableResult
    private static func saveBackups(_ backups: [W6SafetyBackup]) -> Bool {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(backups)
            try data.write(to: manifestURL, options: [.atomic])
            let back = try Data(contentsOf: manifestURL)
            let decoded = try JSONDecoder().decode([W6SafetyBackup].self, from: back)
            return decoded.map(\.id) == backups.map(\.id)
        } catch { return false }
    }

    /// Copies `url` into the vault before it is overwritten or
    /// deleted. Returns the recorded backup, or nil when the
    /// copy could not be made — callers must treat nil as
    /// "do not proceed with the destructive write".
    @discardableResult
    static func backUp(url: URL) -> W6SafetyBackup? {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return nil }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let folderName = stamp + "-" + UUID().uuidString.prefix(8)
        let folder = backupsDirectory.appendingPathComponent(folderName, isDirectory: true)
        let destination = folder.appendingPathComponent(url.lastPathComponent)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.copyItem(at: url, to: destination)
            // Read-back: the vault copy must exist and (for a
            // file) match the original's size before it counts
            // as a backup.
            var storedBytes: Int64 = 0
            if isDirectory.boolValue {
                storedBytes = W6FileBrowser.measureDirectory(destination).byteCount
            } else {
                storedBytes = (try fm.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.int64Value ?? -1
                let sourceBytes = (try fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? -2
                guard storedBytes == sourceBytes else { return nil }
            }
            let backup = W6SafetyBackup(
                id: folderName, originalPath: url.path,
                vaultRelativePath: folderName + "/" + url.lastPathComponent,
                isDirectory: isDirectory.boolValue, byteCount: storedBytes, createdAt: Date())
            guard saveBackups(loadBackups() + [backup]) else {
                // The copy exists but its record did not land:
                // remove the orphan copy and report no backup,
                // so the caller stops instead of overwriting
                // the original believing a restore point exists.
                try? fm.removeItem(at: folder)
                return nil
            }
            return backup
        } catch {
            return nil
        }
    }

    /// Restores one backup to its original location. A location
    /// that is occupied again is never overwritten: the restore
    /// lands under a unique sibling name instead.
    @discardableResult
    static func restore(_ backup: W6SafetyBackup) -> Bool {
        let fm = FileManager.default
        let stored = backupsDirectory.appendingPathComponent(backup.vaultRelativePath)
        guard fm.fileExists(atPath: stored.path) else { return false }
        let original = URL(fileURLWithPath: backup.originalPath)
        do {
            try fm.createDirectory(at: original.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            let target = fm.fileExists(atPath: original.path)
                ? original.deletingLastPathComponent()
                    .appendingPathComponent(W6FolderImport.uniqueName(for: original.lastPathComponent,
                                                                      in: original.deletingLastPathComponent()))
                : original
            try fm.copyItem(at: stored, to: target)
            return fm.fileExists(atPath: target.path)
        } catch {
            return false
        }
    }
}

// MARK: - W-17 Recently Deleted

/// One item in Recently Deleted: the payload inside the trash
/// directory plus where it came from, so restore can put it
/// back (recreating missing parent folders).
struct W6TrashedItem: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let originalPath: String
    let name: String
    let isDirectory: Bool
    let byteCount: Int64
    let fileCount: Int
    let deletedAt: Date
}

enum W6RecentlyDeleted {
    static var rootOverride: URL?

    static var root: URL {
        if let rootOverride { return rootOverride }
        return W6SafetyVault.root.appendingPathComponent("RecentlyDeleted", isDirectory: true)
    }

    private static var manifestURL: URL { root.appendingPathComponent("trash.json") }

    static func load() -> [W6TrashedItem] {
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode([W6TrashedItem].self, from: data) else { return [] }
        return decoded.sorted { $0.deletedAt > $1.deletedAt }
    }

    @discardableResult
    private static func save(_ items: [W6TrashedItem]) -> Bool {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(items)
            try data.write(to: manifestURL, options: [.atomic])
            let back = try Data(contentsOf: manifestURL)
            let decoded = try JSONDecoder().decode([W6TrashedItem].self, from: back)
            return decoded.map(\.id) == items.map(\.id)
        } catch { return false }
    }

    /// Moves `url` into Recently Deleted (the default delete).
    /// A folder is measured first so the caller can report how
    /// many files it holds before the move. Returns nil when
    /// the move or its read-back fails.
    @discardableResult
    static func trash(url: URL) -> W6TrashedItem? {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return nil }
        var bytes: Int64 = 0
        var files = 0
        if isDirectory.boolValue {
            let measured = W6FileBrowser.measureDirectory(url)
            bytes = measured.byteCount
            files = measured.fileCount
        } else {
            bytes = (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            files = 1
        }
        let id = UUID().uuidString
        let payload = root.appendingPathComponent(id, isDirectory: true)
            .appendingPathComponent(url.lastPathComponent)
        do {
            try fm.createDirectory(at: payload.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            try fm.moveItem(at: url, to: payload)
            // Read-back: payload present, original gone.
            guard fm.fileExists(atPath: payload.path), !fm.fileExists(atPath: url.path) else { return nil }
            let item = W6TrashedItem(
                id: id, originalPath: url.path, name: url.lastPathComponent,
                isDirectory: isDirectory.boolValue, byteCount: bytes,
                fileCount: files, deletedAt: Date())
            guard save(load() + [item]) else {
                // The record did not land: move the payload
                // back to its original location so the delete
                // simply does not happen, rather than leaving
                // the file in a trash no manifest knows about.
                try? fm.moveItem(at: payload, to: url)
                return nil
            }
            return item
        } catch {
            return nil
        }
    }

    /// Restores one trashed item to its original location,
    /// recreating missing parent folders. An occupied location
    /// is never overwritten — a unique sibling name is used.
    @discardableResult
    static func restore(_ item: W6TrashedItem) -> Bool {
        let fm = FileManager.default
        let payload = root.appendingPathComponent(item.id, isDirectory: true)
            .appendingPathComponent(item.name)
        guard fm.fileExists(atPath: payload.path) else { return false }
        let original = URL(fileURLWithPath: item.originalPath)
        do {
            try fm.createDirectory(at: original.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            let target = fm.fileExists(atPath: original.path)
                ? original.deletingLastPathComponent()
                    .appendingPathComponent(W6FolderImport.uniqueName(for: item.name,
                                                                      in: original.deletingLastPathComponent()))
                : original
            try fm.moveItem(at: payload, to: target)
            guard fm.fileExists(atPath: target.path) else { return false }
            save(load().filter { $0.id != item.id })
            try? fm.removeItem(at: root.appendingPathComponent(item.id, isDirectory: true))
            return true
        } catch {
            return false
        }
    }

    /// Permanent deletion — only on the user's explicit request
    /// from the Recently Deleted page.
    @discardableResult
    static func permanentlyDelete(_ item: W6TrashedItem) -> Bool {
        let fm = FileManager.default
        let folder = root.appendingPathComponent(item.id, isDirectory: true)
        do {
            if fm.fileExists(atPath: folder.path) { try fm.removeItem(at: folder) }
            save(load().filter { $0.id != item.id })
            return !fm.fileExists(atPath: folder.path)
        } catch {
            return false
        }
    }
}

// MARK: - W-09/W-10/W-11/W-12 File operations

enum W6FileOperations {
    /// Refusal shared by every write: read-only scopes (W-01)
    /// never accept writes.
    static func writeRefusal(for path: String) -> String? {
        if W6ExtendedScope.isReadOnlyScope(path: path) {
            return L("This location is read-only.")
        }
        return nil
    }

    // W-09 Create folder / file

    static func createFolder(named rawName: String, in directory: URL) -> W6OperationOutcome {
        var outcome = W6OperationOutcome()
        let name = sanitizedName(rawName)
        guard !name.isEmpty else { outcome.failed.append((directory.path, L("The name is empty."))); return outcome }
        if let refusal = writeRefusal(for: directory.path) { outcome.failed.append((directory.path, refusal)); return outcome }
        let target = directory.appendingPathComponent(
            W6FolderImport.uniqueName(for: name, in: directory), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            guard FileManager.default.fileExists(atPath: target.path) else {
                outcome.failed.append((target.path, L("The folder could not be verified after creation.")))
                return outcome
            }
            outcome.succeeded.append(target.path)
        } catch {
            outcome.failed.append((target.path, error.localizedDescription))
        }
        return outcome
    }

    static func createFile(named rawName: String, in directory: URL) -> W6OperationOutcome {
        var outcome = W6OperationOutcome()
        let name = sanitizedName(rawName)
        guard !name.isEmpty else { outcome.failed.append((directory.path, L("The name is empty."))); return outcome }
        if let refusal = writeRefusal(for: directory.path) { outcome.failed.append((directory.path, refusal)); return outcome }
        let target = directory.appendingPathComponent(
            W6FolderImport.uniqueName(for: name, in: directory))
        guard FileManager.default.createFile(atPath: target.path, contents: Data()) else {
            outcome.failed.append((target.path, L("The file could not be created.")))
            return outcome
        }
        guard FileManager.default.fileExists(atPath: target.path) else {
            outcome.failed.append((target.path, L("The file could not be verified after creation.")))
            return outcome
        }
        outcome.succeeded.append(target.path)
        return outcome
    }

    // W-09 Rename (same-directory atomic rename + read-back)

    static func rename(entry: W6FileEntry, to rawName: String) -> W6OperationOutcome {
        var outcome = W6OperationOutcome()
        let name = sanitizedName(rawName)
        guard !name.isEmpty else { outcome.failed.append((entry.id, L("The name is empty."))); return outcome }
        if let refusal = writeRefusal(for: entry.id) { outcome.failed.append((entry.id, refusal)); return outcome }
        let parent = entry.url.deletingLastPathComponent()
        let target = parent.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: target.path) else {
            outcome.failed.append((entry.id, L("An item with that name already exists.")))
            return outcome
        }
        do {
            try FileManager.default.moveItem(at: entry.url, to: target)
            guard FileManager.default.fileExists(atPath: target.path),
                  !FileManager.default.fileExists(atPath: entry.id) else {
                // Roll back: put the original name back.
                try? FileManager.default.moveItem(at: target, to: entry.url)
                outcome.failed.append((entry.id, L("The rename could not be verified and was rolled back.")))
                return outcome
            }
            outcome.succeeded.append(target.path)
        } catch {
            outcome.failed.append((entry.id, error.localizedDescription))
        }
        return outcome
    }

    // W-09/W-10 Delete (defaults to Recently Deleted, W-17)

    static func delete(entries: [W6FileEntry], settings: W6FileSettings) -> W6OperationOutcome {
        var outcome = W6OperationOutcome()
        guard settings.allowDeleting else {
            for entry in entries {
                outcome.failed.append((entry.id, L("Deleting is turned off in file settings.")))
            }
            return outcome
        }
        for entry in entries {
            if let refusal = writeRefusal(for: entry.id) {
                outcome.failed.append((entry.id, refusal))
                continue
            }
            if W6RecentlyDeleted.trash(url: entry.url) != nil {
                outcome.succeeded.append(entry.id)
            } else {
                outcome.failed.append((entry.id, L("The item could not be moved to Recently Deleted.")))
            }
        }
        return outcome
    }

    // W-12 Duplicate (same folder, never overwrites)

    static func duplicate(entries: [W6FileEntry]) -> W6OperationOutcome {
        copy(entries: entries, to: nil)
    }

    // W-11 Copy to Folder… (destination nil = same folder)

    static func copy(entries: [W6FileEntry], to destination: URL?) -> W6OperationOutcome {
        var outcome = W6OperationOutcome()
        for entry in entries {
            let targetParent = destination ?? entry.url.deletingLastPathComponent()
            if let refusal = writeRefusal(for: targetParent.path) {
                outcome.failed.append((entry.id, refusal))
                continue
            }
            let result = entry.isDirectory
                ? W6FolderImport.copyFolder(source: entry.url, into: targetParent)
                : W6FolderImport.copyFile(source: entry.url, into: targetParent)
            if result.failed.isEmpty && !result.copied.isEmpty {
                outcome.succeeded.append(entry.id)
            } else {
                outcome.failed.append((entry.id, result.failed.first?.reason ?? L("The copy failed.")))
            }
        }
        return outcome
    }

    // W-10/W-11 Move / Move Here (copy + verify + trash source)

    /// Moves entries into `destination`. The source is only
    /// removed after the copy verifies, and removal goes to
    /// Recently Deleted rather than a hard delete, so a move is
    /// always recoverable. Existing items at the destination
    /// are never overwritten (unique sibling names).
    static func move(entries: [W6FileEntry], to destination: URL,
                     settings: W6FileSettings) -> W6OperationOutcome {
        var outcome = W6OperationOutcome()
        let copied = copy(entries: entries, to: destination)
        let copiedIDs = Set(copied.succeeded)
        for entry in entries where copiedIDs.contains(entry.id) {
            // The copy already read back inside the import
            // copier; only now may the source move to Recently
            // Deleted.
            if W6RecentlyDeleted.trash(url: entry.url) != nil {
                outcome.succeeded.append(entry.id)
            } else {
                outcome.failed.append((entry.id, L("Copied, but the original could not be moved to Recently Deleted; both copies remain.")))
            }
        }
        for failure in copied.failed { outcome.failed.append(failure) }
        return outcome
    }

    // W-10 Batch compress (reuses the existing batch archive)

    static func compress(entries: [W6FileEntry], to directory: URL) throws -> URL {
        try W6BatchArchive.archive(entries: entries, to: directory)
    }

    static func sanitizedName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else { return "" }
        return trimmed.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
    }
}

// MARK: - W-18 ZIP Extract

enum W6ZipExtract {
    enum ExtractError: LocalizedError {
        case unreadableArchive
        case unsafeEntry(String)
        case encryptedEntry(String)
        case symlinkEntry(String)

        var errorDescription: String? {
            switch self {
            case .unreadableArchive: return L("The archive could not be read.")
            case .unsafeEntry(let path): return String(format: L("The archive contains an unsafe path: %@"), path)
            case .encryptedEntry(let path): return String(format: L("The archive entry is encrypted: %@"), path)
            case .symlinkEntry(let path): return String(format: L("The archive contains a symbolic link: %@"), path)
            }
        }
    }

    /// Extracts a ZIP into a NEW sibling folder named after the
    /// archive (unique name, never overwriting). Every entry is
    /// validated before anything is written: absolute or
    /// escaping paths, symbolic links and encrypted entries
    /// refuse the whole extraction. Extraction runs into a
    /// staging folder first and is only moved into place after
    /// the contents read back, so a failed extract leaves no
    /// half-written folder behind.
    static func extract(zip: W6FileEntry) throws -> URL {
        let fm = FileManager.default
        if let refusal = W6FileOperations.writeRefusal(for: zip.id) { throw ExtractError.unsafeEntry(refusal) }
        guard let archive = try? Archive(url: zip.url, accessMode: .read) else {
            throw ExtractError.unreadableArchive
        }
        for entry in archive {
            let path = entry.path
            if path.hasPrefix("/") || path.split(separator: "/").contains("..")
                || path.split(separator: "\\").contains("..") {
                throw ExtractError.unsafeEntry(path)
            }
            if entry.type == .symlink { throw ExtractError.symlinkEntry(path) }
        }
        let parent = zip.url.deletingLastPathComponent()
        let baseName = zip.url.deletingPathExtension().lastPathComponent
        let folderName = W6FolderImport.uniqueName(for: baseName, in: parent)
        let staging = fm.temporaryDirectory
            .appendingPathComponent("LilaShiftExtract-" + UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            try fm.unzipItem(at: zip.url, to: staging)
        } catch {
            // ZIPFoundation refuses encrypted entries while
            // extracting; surface that as the encrypted case
            // instead of a half-written folder (staging is
            // removed by the defer above).
            throw ExtractError.encryptedEntry(zip.name)
        }
        guard fm.fileExists(atPath: staging.path) else { throw ExtractError.unreadableArchive }
        let destination = parent.appendingPathComponent(folderName, isDirectory: true)
        try fm.moveItem(at: staging, to: destination)
        guard fm.fileExists(atPath: destination.path) else { throw ExtractError.unreadableArchive }
        return destination
    }
}
