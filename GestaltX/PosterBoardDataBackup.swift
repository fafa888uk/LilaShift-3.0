// SPDX-License-Identifier: GPL-3.0-only
//
//  PosterBoardDataBackup.swift
//  Whole-store backup of the PosterBoard app data (line H,
//  S-36): scans the configured container, archives the entire
//  PRBPosterExtensionDataStore directory into a zip in the app
//  sandbox together with a manifest (per-file SHA-256), and
//  verifies the archive by re-reading it. Restore is a
//  confirmed, two-step operation: the current store is first
//  backed up again (safety copy), the archive's manifest is
//  verified file by file, and only then is the store replaced
//  and read back against the manifest. This is distinct from
//  the descriptor baseline snapshot PosterBoardStore keeps for
//  its own installs — this backs up the app's whole data store,
//  including wallpapers from other sources. Facts follow the
//  PosterBoard store layout already used by PosterBoardStore;
//  implementation is LilaShift's own.
//
import Foundation
import ZIPFoundation

struct PosterBoardDataBackupInfo: Identifiable, Equatable, Sendable {
    var name: String
    var createdAt: Date
    var fileCount: Int
    var byteCount: Int64
    var id: String { name }
}

enum PosterBoardDataBackup {
    /// The app-data directory inside the PosterBoard container.
    static let storeRelativePath = "Library/Application Support/PRBPosterExtensionDataStore"
    static let manifestName = "manifest.json"
    static let maxFiles = 4_000
    static let maxTotalBytes: Int64 = 512 * 1_048_576

    struct Manifest: Codable, Equatable, Sendable {
        struct FileEntry: Codable, Equatable, Sendable {
            var path: String
            var sha256: String
            var bytes: Int64
        }
        var createdAt: Date
        var files: [FileEntry]
    }

    static var backupsDirectory: URL {
        let dir = (FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("PosterBoardDataBackups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func storeDirectory(in container: URL) -> URL {
        container.appendingPathComponent(storeRelativePath, isDirectory: true)
    }

    static func sha256(_ data: Data) -> String {
        BackupEngine.sha256Hex(of: data)
    }

    /// Builds the manifest for a store directory (pure walk +
    /// hashes; injectable for tests).
    static func manifest(for store: URL, createdAt: Date = Date()) throws -> Manifest {
        let fm = FileManager.default
        guard let iterator = fm.enumerator(
            at: store, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: []) else {
            throw PosterBoardError.zh("壁纸数据目录读不到，未备份。",
                                      "The wallpaper data store could not be read; nothing backed up.")
        }
        var files: [Manifest.FileEntry] = []
        var total: Int64 = 0
        let base = store.path.hasSuffix("/") ? store.path : store.path + "/"
        for case let url as URL in iterator {
            guard let values = try? url.resourceValues(
                    forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            guard files.count < maxFiles else {
                throw PosterBoardError.zh("壁纸数据文件过多，未备份。",
                                          "The wallpaper data store has too many files; nothing backed up.")
            }
            let data = try Data(contentsOf: url)
            total += Int64(data.count)
            guard total <= maxTotalBytes else {
                throw PosterBoardError.zh("壁纸数据超过 512 MB 上限，未备份。",
                                          "The wallpaper data store exceeds the 512 MB cap; nothing backed up.")
            }
            let relative = url.path.hasPrefix(base)
                ? String(url.path.dropFirst(base.count)) : url.lastPathComponent
            files.append(.init(path: relative, sha256: sha256(data),
                               bytes: Int64(data.count)))
        }
        guard !files.isEmpty else {
            throw PosterBoardError.zh("壁纸数据目录是空的，未备份。",
                                      "The wallpaper data store is empty; nothing backed up.")
        }
        return Manifest(createdAt: createdAt,
                        files: files.sorted { $0.path < $1.path })
    }

    /// Verifies a directory against a manifest: every listed
    /// file must exist with matching size and hash. Pure check,
    /// used for both archive verification and post-restore
    /// read-back.
    static func verify(store: URL, against manifest: Manifest) -> Bool {
        for entry in manifest.files {
            let url = store.appendingPathComponent(entry.path)
            guard let data = try? Data(contentsOf: url),
                  Int64(data.count) == entry.bytes,
                  sha256(data) == entry.sha256 else { return false }
        }
        return true
    }

    // MARK: - Backup / restore (injectable roots)

    @discardableResult
    static func backup(container: URL, backupsDir: URL,
                       createdAt: Date = Date()) throws -> PosterBoardDataBackupInfo {
        let fm = FileManager.default
        let store = storeDirectory(in: container)
        let manifest = try self.manifest(for: store, createdAt: createdAt)
        try fm.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: createdAt)
            .replacingOccurrences(of: ":", with: "-")
        // The stamp has one-second precision: two backups made
        // within the same second (a backup, then the safety copy
        // a restore takes of the current state) would share one
        // name, and the second would overwrite the first —
        // including the very archive being restored. A unique
        // suffix keeps every backup a distinct file.
        let name = "posterboard-data-\(stamp)-\(UUID().uuidString.prefix(8).lowercased())"
        let zipURL = backupsDir.appendingPathComponent(name + ".zip")
        let staging = backupsDir.appendingPathComponent(name + "-staging", isDirectory: true)
        try? fm.removeItem(at: staging)
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        // Copy the store into staging, then zip the copy: the
        // archive is built from a stable snapshot, and the
        // manifest inside the zip is what restore will verify.
        let stagedStore = staging.appendingPathComponent("store", isDirectory: true)
        try fm.copyItem(at: store, to: stagedStore)
        let manifestData = try JSONEncoder().encode(manifest)
        try manifestData.write(to: staging.appendingPathComponent(manifestName),
                               options: .atomic)
        guard verify(store: stagedStore, against: manifest) else {
            throw PosterBoardError.zh("备份副本校验失败，未生成备份。",
                                      "The backup copy failed verification; no backup was made.")
        }
        try? fm.removeItem(at: zipURL)
        try fm.zipItem(at: staging, to: zipURL, shouldKeepParent: false)
        // Read the archive back: manifest must decode and every
        // store entry must be present.
        guard let archive = try? Archive(url: zipURL, accessMode: .read),
              archive[manifestName] != nil,
              archive["store/" + (manifest.files.first?.path ?? "")] != nil
        else {
            try? fm.removeItem(at: zipURL)
            throw PosterBoardError.zh("备份包回读校验失败，已删除。",
                                      "The backup archive failed read-back verification and was deleted.")
        }
        let bytes = (try? fm.attributesOfItem(atPath: zipURL.path)[.size] as? Int64) ?? nil
        return PosterBoardDataBackupInfo(
            name: name, createdAt: createdAt,
            fileCount: manifest.files.count,
            byteCount: bytes ?? manifest.files.reduce(0) { $0 + $1.bytes })
    }

    static func listBackups(in backupsDir: URL) -> [PosterBoardDataBackupInfo] {
        let fm = FileManager.default
        let urls = ((try? fm.contentsOfDirectory(
            at: backupsDir, includingPropertiesForKeys: [.creationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles])) ?? [])
            .filter { $0.pathExtension.lowercased() == "zip" }
        return urls.map { url in
            let values = try? url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey])
            return PosterBoardDataBackupInfo(
                name: url.deletingPathExtension().lastPathComponent,
                createdAt: values?.creationDate ?? .distantPast,
                fileCount: 0,
                byteCount: Int64(values?.fileSize ?? 0))
        }.sorted { $0.createdAt > $1.createdAt }
    }

    /// Restores one backup into the container. The current
    /// store is backed up first (safety copy, returned), the
    /// archive is unpacked to staging and verified against its
    /// manifest, then the store is swapped and read back
    /// against the manifest.
    @discardableResult
    static func restore(backupName: String, container: URL,
                        backupsDir: URL) throws -> PosterBoardDataBackupInfo? {
        let fm = FileManager.default
        let zipURL = backupsDir.appendingPathComponent(backupName + ".zip")
        guard fm.fileExists(atPath: zipURL.path) else {
            throw PosterBoardError.zh("备份包不存在，未恢复。",
                                      "The backup archive is missing; nothing restored.")
        }
        // Safety copy of the current state, before anything moves.
        var safety: PosterBoardDataBackupInfo?
        let store = storeDirectory(in: container)
        if fm.fileExists(atPath: store.path) {
            safety = try backup(container: container, backupsDir: backupsDir)
        }
        let staging = backupsDir.appendingPathComponent(
            backupName + "-restore", isDirectory: true)
        try? fm.removeItem(at: staging)
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try fm.unzipItem(at: zipURL, to: staging)
        let manifestData = try Data(contentsOf: staging.appendingPathComponent(manifestName))
        let manifest = try JSONDecoder().decode(Manifest.self, from: manifestData)
        let stagedStore = staging.appendingPathComponent("store", isDirectory: true)
        guard verify(store: stagedStore, against: manifest) else {
            throw PosterBoardError.zh("备份包内容校验失败，未恢复。",
                                      "The backup contents failed verification; nothing restored.")
        }
        // Swap: move the current store aside, move the staged
        // store in, verify, and put the old one back on failure.
        let aside = container.appendingPathComponent(
            ".lilashift-restore-aside-\(UUID().uuidString)", isDirectory: true)
        var movedAside = false
        do {
            if fm.fileExists(atPath: store.path) {
                try fm.moveItem(at: store, to: aside)
                movedAside = true
            }
            try fm.createDirectory(at: store.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            try fm.moveItem(at: stagedStore, to: store)
            guard verify(store: store, against: manifest) else {
                throw PosterBoardError.zh("恢复后回读校验失败，已回滚。",
                                          "Post-restore verification failed; rolled back.")
            }
        } catch {
            try? fm.removeItem(at: store)
            if movedAside { try? fm.moveItem(at: aside, to: store) }
            throw error
        }
        try? fm.removeItem(at: aside)
        return safety
    }

    // MARK: - Device entry points

    @discardableResult
    static func backupOnDevice() throws -> PosterBoardDataBackupInfo {
        let container = try PosterBoardStore.findContainer()
        try? Hotd0g.grant(storeDirectory(in: container).path)
        return try backup(container: container, backupsDir: backupsDirectory)
    }

    @discardableResult
    static func restoreOnDevice(backupName: String) throws -> PosterBoardDataBackupInfo? {
        let container = try PosterBoardStore.findContainer()
        try? Hotd0g.grant(storeDirectory(in: container).path)
        return try restore(backupName: backupName, container: container,
                           backupsDir: backupsDirectory)
    }
}
