// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeBeautyIO.swift
//  File-access seam for the Samae beautification increment
//  (passcode keypad theme, home-screen presets, online icon
//  themes). Product idea and on-disk layout facts follow Samae
//  by Mikasa-san (GPL-3.0, https://github.com/Mikasa-san/Samae);
//  this code is LilaShift's own and runs over LilaShift's
//  existing channels — the Facet hotd0g grant / blobswap token
//  lease, which is the same access Samae obtains by asking the
//  user to pick a folder once. No Samae source is copied; see
//  THIRD_PARTY_NOTICES.md.
//
//  Stores depend on this protocol instead of calling Hotd0g
//  directly so their backup / apply / rollback logic is unit
//  tested against a plain temporary directory, with the exact
//  same code paths the device build runs.
//
import Darwin
import Foundation

/// Minimal file operations the Samae-beauty stores need.
/// Paths are absolute POSIX paths. `write` replaces an existing
/// file in place; `writeCreating` may create the file (never
/// its parent directories — call `makeDirectory` first).
protocol SamaeFileIO: Sendable {
    func prepareAccess() throws
    /// Dedicated grant for the storage-class WebClips root
    /// (P-05). Default implementation does nothing; the device
    /// adapter routes it to the storage-class grant entry.
    func prepareStorageClassAccess() throws
    func exists(_ path: String) -> Bool
    func isDirectory(_ path: String) -> Bool
    func list(_ directory: String) -> [String]
    func read(_ path: String) throws -> Data?
    func write(_ path: String, _ data: Data) throws
    func writeCreating(_ path: String, _ data: Data) throws
    func makeDirectory(_ path: String) throws
    func remove(_ path: String) throws
    func removeTree(_ path: String)
}

extension SamaeFileIO {
    func prepareStorageClassAccess() throws {}

    /// Read back and require byte equality. A write that did not
    /// land must never be reported as applied.
    func verify(_ path: String, equals data: Data) throws {
        guard try read(path) == data else {
            throw SamaeBeautyError.verifyFailed(path)
        }
    }
}

enum SamaeBeautyError: LocalizedError, Equatable {
    case message(String)
    case verifyFailed(String)
    case incompleteKeySet(String)
    case noBackup(String)
    case invalidInput(String)

    var errorDescription: String? {
        switch self {
        case .message(let text), .incompleteKeySet(let text),
             .noBackup(let text), .invalidInput(let text):
            return text
        case .verifyFailed(let path):
            return LilaCopy.localized(
                "写入后回读校验未通过：\((path as NSString).lastPathComponent)。已尝试回滚，未把这次写入当作成功。",
                "Read-back verification failed for \((path as NSString).lastPathComponent). Rollback was attempted; this write is not reported as applied.")
        }
    }
}

/// Device adapter: every operation goes through the Facet
/// token channel (direct grant for wildcard / matching-bundle
/// certificates, consumed blobswap tokens otherwise).
struct Hotd0gSamaeFileIO: SamaeFileIO {
    /// Root the grant is taken on before any store work. The
    /// passcode cache, SpringBoard layouts, WebClips and the
    /// in-place backups all live under it.
    let grantRoot: String

    init(grantRoot: String = "/private/var/mobile/Library") {
        self.grantRoot = grantRoot
    }

    func prepareAccess() throws {
        Hotd0g.consumeSavedTokens()
        try Hotd0g.grant(grantRoot)
    }

    func prepareStorageClassAccess() throws {
        // WebClips is storage-class (P-05): the Library root
        // grant in prepareAccess() early-returns on broad token
        // coverage while WebClips writes still fail with EPERM,
        // so the preset restore path takes the dedicated
        // storage-class grant (forced grant + denial cooldown)
        // for the WebClips root under the grant root.
        Hotd0g.grantStorageClass(grantRoot + "/WebClips")
    }

    func exists(_ path: String) -> Bool { Hotd0g.fileExists(path) }

    func isDirectory(_ path: String) -> Bool {
        var info = stat()
        guard stat(path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFDIR
    }

    func list(_ directory: String) -> [String] {
        Hotd0g.listDirectory(directory)
    }

    func read(_ path: String) throws -> Data? {
        try Hotd0g.readOptional(path)
    }

    func write(_ path: String, _ data: Data) throws {
        try Hotd0g.write(path, data)
    }

    func writeCreating(_ path: String, _ data: Data) throws {
        try Hotd0g.writeCreating(path, data)
    }

    func makeDirectory(_ path: String) throws {
        try Hotd0g.ensureDirectory(path)
    }

    func remove(_ path: String) throws {
        try Hotd0g.remove(path)
    }

    func removeTree(_ path: String) {
        Hotd0g.removeDirectoryRecursive(path)
    }
}

/// Plain-Foundation adapter for unit tests (temporary
/// directories) — and for the app-sandbox saved-theme folder,
/// which needs no channel at all.
struct LocalSamaeFileIO: SamaeFileIO {
    func prepareAccess() throws {}

    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    func isDirectory(_ path: String) -> Bool {
        var isDir = ObjCBool(false)
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
            && isDir.boolValue
    }

    func list(_ directory: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? [])
            .sorted()
    }

    func read(_ path: String) throws -> Data? {
        guard exists(path) else { return nil }
        return try Data(contentsOf: URL(fileURLWithPath: path))
    }

    func write(_ path: String, _ data: Data) throws {
        guard exists(path) else {
            throw SamaeBeautyError.message(
                LilaCopy.localized("目标文件不存在，未新建：\((path as NSString).lastPathComponent)",
                                   "Target file does not exist; not creating it: \((path as NSString).lastPathComponent)"))
        }
        try data.write(to: URL(fileURLWithPath: path), options: [])
    }

    func writeCreating(_ path: String, _ data: Data) throws {
        try data.write(to: URL(fileURLWithPath: path), options: [.atomic])
    }

    func makeDirectory(_ path: String) throws {
        try FileManager.default.createDirectory(
            atPath: path, withIntermediateDirectories: true)
    }

    func remove(_ path: String) throws {
        guard exists(path) else { return }
        try FileManager.default.removeItem(atPath: path)
    }

    func removeTree(_ path: String) {
        try? FileManager.default.removeItem(atPath: path)
    }
}
