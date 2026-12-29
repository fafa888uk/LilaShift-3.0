import Foundation
import XCTest
@testable import GestaltX

/// PosterBoard app-data backup tests (line H, S-36): the
/// backup archives the whole store with a hash manifest and
/// verifies by read-back; restore makes a safety backup of the
/// current state first, verifies the archive, swaps and reads
/// back. Temp directories stand in for the container.
final class PosterBoardDataBackupTests: XCTestCase {
    private func makeContainer(store files: [String: Data]) throws -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("PBDataTests_\(UUID().uuidString)", isDirectory: true)
        let store = root.appendingPathComponent(
            PosterBoardDataBackup.storeRelativePath, isDirectory: true)
        for (path, data) in files {
            let url = store.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            try data.write(to: url)
        }
        return root
    }

    func testBackupRestoreRoundTrip() throws {
        let fm = FileManager.default
        let container = try makeContainer(store: [
            "61/Extensions/p/descriptors/a/Wallpaper.plist": Data("v1".utf8),
            "61/Extensions/p/descriptors/a/icon.png": Data(repeating: 7, count: 64),
        ])
        defer { try? fm.removeItem(at: container) }
        let backups = container.appendingPathComponent("backups", isDirectory: true)

        let info = try PosterBoardDataBackup.backup(
            container: container, backupsDir: backups)
        XCTAssertEqual(info.fileCount, 2)
        XCTAssertEqual(PosterBoardDataBackup.listBackups(in: backups).count, 1)

        // Mutate the store, then restore: the original bytes
        // come back and a safety backup of the mutated state
        // was made first.
        let store = PosterBoardDataBackup.storeDirectory(in: container)
        try Data("v2".utf8).write(to: store.appendingPathComponent(
            "61/Extensions/p/descriptors/a/Wallpaper.plist"))
        let safety = try PosterBoardDataBackup.restore(
            backupName: info.name, container: container, backupsDir: backups)
        XCTAssertNotNil(safety)
        let restored = try Data(contentsOf: store.appendingPathComponent(
            "61/Extensions/p/descriptors/a/Wallpaper.plist"))
        XCTAssertEqual(String(data: restored, encoding: .utf8), "v1")
        XCTAssertEqual(PosterBoardDataBackup.listBackups(in: backups).count, 2)
    }

    func testVerifyDetectsTampering() throws {
        let container = try makeContainer(store: [
            "f.plist": Data("good".utf8),
        ])
        defer { try? FileManager.default.removeItem(at: container) }
        let store = PosterBoardDataBackup.storeDirectory(in: container)
        let manifest = try PosterBoardDataBackup.manifest(for: store)
        XCTAssertTrue(PosterBoardDataBackup.verify(store: store, against: manifest))
        try Data("evil".utf8).write(to: store.appendingPathComponent("f.plist"))
        XCTAssertFalse(PosterBoardDataBackup.verify(store: store, against: manifest))
    }

    func testEmptyStoreRefused() throws {
        let container = try makeContainer(store: [:])
        defer { try? FileManager.default.removeItem(at: container) }
        let backups = container.appendingPathComponent("backups", isDirectory: true)
        XCTAssertThrowsError(try PosterBoardDataBackup.backup(
            container: container, backupsDir: backups))
    }
}
