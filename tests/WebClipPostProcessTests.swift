import Foundation
import XCTest
@testable import GestaltX

/// WebClip post-processing tests (line H, S-23): the pure plist
/// transform removes ShortcutIdentifier and sets IsAppClip, and
/// the store backs the original up before rewriting, verifies
/// by read-back and restores the exact bytes. A temp directory
/// stands in for the WebClips directory.
final class WebClipPostProcessTests: XCTestCase {
    private func infoPlist(shortcut: Bool, appClip: Bool = false) throws -> Data {
        var root: [String: Any] = [
            "ApplicationBundleIdentifier": "com.example.app",
            "Title": "Example",
            "FullScreen": true,
        ]
        if shortcut { root["ShortcutIdentifier"] = "ABC123" }
        if appClip { root["IsAppClip"] = true }
        return try PropertyListSerialization.data(
            fromPropertyList: root, format: .binary, options: 0)
    }

    func testTransformRemovesShortcutIdentifier() throws {
        let original = try infoPlist(shortcut: true)
        let result = try WebClipPostProcess.transformedInfoPlist(
            original, removeShortcutIdentifier: true, convertToAppClip: false)
        XCTAssertTrue(result.removedShortcut)
        let info = WebClipPostProcess.inspect(infoPlist: result.data, clipID: "x")
        XCTAssertEqual(info?.hasShortcutIdentifier, false)
        XCTAssertEqual(info?.title, "Example")
    }

    func testTransformMarksAppClipAndNoOps() throws {
        let original = try infoPlist(shortcut: false)
        let marked = try WebClipPostProcess.transformedInfoPlist(
            original, removeShortcutIdentifier: false, convertToAppClip: true)
        XCTAssertTrue(marked.markedAppClip)
        XCTAssertEqual(
            WebClipPostProcess.inspect(infoPlist: marked.data, clipID: "x")?.isAppClip,
            true)
        let noop = try WebClipPostProcess.transformedInfoPlist(
            marked.data, removeShortcutIdentifier: true, convertToAppClip: true)
        XCTAssertFalse(noop.removedShortcut)
        XCTAssertFalse(noop.markedAppClip)
        XCTAssertEqual(noop.data, marked.data)
    }

    func testStoreBackupApplyRestore() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("WebClipTests_\(UUID().uuidString)", isDirectory: true)
        let clips = root.appendingPathComponent("clips", isDirectory: true)
        let clipDir = clips.appendingPathComponent("clip1.webclip", isDirectory: true)
        try fm.createDirectory(at: clipDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let original = try infoPlist(shortcut: true)
        try original.write(to: clipDir.appendingPathComponent("Info.plist"))

        let store = WebClipPostProcessStore(
            directory: clips,
            backupDirectory: root.appendingPathComponent("backups", isDirectory: true),
            onDevice: false)
        XCTAssertEqual(try store.listClips().first?.hasShortcutIdentifier, true)
        let updated = try store.apply(
            clipID: "clip1", removeShortcutIdentifier: true, convertToAppClip: true)
        XCTAssertFalse(updated.hasShortcutIdentifier)
        XCTAssertTrue(updated.isAppClip)
        XCTAssertTrue(store.hasBackup(clipID: "clip1"))
        try store.restore(clipID: "clip1")
        let restored = try Data(contentsOf: clipDir.appendingPathComponent("Info.plist"))
        XCTAssertEqual(restored, original)
    }
}
