import Foundation
import XCTest
@testable import GestaltX

/// Control Center layout editor tests (line H, S-22): the plist
/// transforms are pure permutations, module toggles round-trip,
/// and the store snapshots the original file before the first
/// write, verifies by read-back, refuses a stale baseline and
/// restores the exact original bytes. A temp directory stands
/// in for the ControlCenter directory.
final class ControlCenterLayoutTests: XCTestCase {
    private func layoutPlist() throws -> Data {
        let root: [String: Any] = [
            "iconLists": [[
                ["displayIdentifier": "a.flashlight",
                 "elements": [["moduleIdentifier": "flashlight"]],
                 "gridSize": "small"],
                ["displayIdentifier": "a.camera",
                 "elements": [["moduleIdentifier": "camera"]],
                 "gridSize": "small"],
                ["displayIdentifier": "a.timer",
                 "elements": [["moduleIdentifier": "timer"]],
                 "gridSize": "small"],
            ]],
            "listUniqueIdentifiers": ["page-1"],
            "listMetadata": [String: Any](),
        ]
        return try PropertyListSerialization.data(
            fromPropertyList: root, format: .xml, options: 0)
    }

    private func modulesPlist() throws -> Data {
        let root: [String: Any] = [
            "module-identifiers": ["mod.a", "mod.b"],
            "disabled-module-identifiers": [String](),
            "userenabled-fixed-module-identifiers": [String](),
        ]
        return try PropertyListSerialization.data(
            fromPropertyList: root, format: .xml, options: 0)
    }

    func testPagesParse() throws {
        let data = try layoutPlist()
        let root = try PropertyListSerialization.propertyList(
            from: data, options: [], format: nil) as! [String: Any]
        let pages = try ControlCenterLayout.pages(in: root)
        XCTAssertEqual(pages.count, 1)
        XCTAssertEqual(pages[0].controls.map(\.id),
                       ["a.flashlight", "a.camera", "a.timer"])
        XCTAssertEqual(pages[0].controls[0].kind, "flashlight")
    }

    func testReorderIsPermutationOnly() throws {
        let data = try layoutPlist()
        let reordered = try ControlCenterLayout.reorderedLayout(
            data, orders: [["a.timer", "a.flashlight", "a.camera"]])
        let root = try PropertyListSerialization.propertyList(
            from: reordered, options: [], format: nil) as! [String: Any]
        let pages = try ControlCenterLayout.pages(in: root)
        XCTAssertEqual(pages[0].controls.map(\.id),
                       ["a.timer", "a.flashlight", "a.camera"])
        XCTAssertThrowsError(try ControlCenterLayout.reorderedLayout(
            data, orders: [["a.timer", "a.flashlight"]]))
        XCTAssertThrowsError(try ControlCenterLayout.reorderedLayout(
            data, orders: [["a.timer", "a.flashlight", "a.unknown"]]))
    }

    func testPresetOrder() throws {
        let data = try layoutPlist()
        let root = try PropertyListSerialization.propertyList(
            from: data, options: [], format: nil) as! [String: Any]
        let controls = try ControlCenterLayout.pages(in: root)[0].controls
        let ordered = ControlCenterLayout.presetOrder(
            controls, preset: ["a.timer", "a.flashlight"])
        XCTAssertEqual(ordered.map(\.id), ["a.timer", "a.flashlight", "a.camera"])
    }

    func testModuleToggleRoundTrip() throws {
        let data = try modulesPlist()
        var root = try PropertyListSerialization.propertyList(
            from: data, options: [], format: nil) as! [String: Any]
        var modules = try ControlCenterLayout.legacyModules(in: root)
        XCTAssertEqual(modules.map(\.enabled), [true, true])
        modules[1].enabled = false
        let updated = try ControlCenterLayout.applyingModules(modules, to: data)
        root = try PropertyListSerialization.propertyList(
            from: updated, options: [], format: nil) as! [String: Any]
        let reread = try ControlCenterLayout.legacyModules(in: root)
        XCTAssertEqual(reread.map(\.enabled), [true, false])
    }

    func testStoreSnapshotApplyRestore() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("CCTests_\(UUID().uuidString)", isDirectory: true)
        let dir = root.appendingPathComponent("cc", isDirectory: true)
        let backups = root.appendingPathComponent("backups", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let layout = try layoutPlist()
        let modules = try modulesPlist()
        try layout.write(to: dir.appendingPathComponent("ControlsIconState.plist"))
        try modules.write(to: dir.appendingPathComponent("ModuleConfiguration.plist"))

        let store = ControlCenterLayoutStore(
            directory: dir, backupDirectory: backups, onDevice: false)
        let snapshot = try store.layout()
        XCTAssertFalse(snapshot.hasBackup)
        var pages = snapshot.value
        pages[0].controls.reverse()
        let applied = try store.applyLayout(pages, baseline: snapshot.baseline)
        XCTAssertTrue(applied.hasBackup)
        XCTAssertEqual(applied.value[0].controls.map(\.id),
                       ["a.timer", "a.camera", "a.flashlight"])
        // The snapshot holds the exact original bytes.
        let backupData = try Data(contentsOf:
            backups.appendingPathComponent("ControlsIconState.plist"))
        XCTAssertEqual(backupData, layout)
        // A stale baseline is refused (change detection).
        XCTAssertThrowsError(try store.applyLayout(pages, baseline: snapshot.baseline))
        // Restore returns the file to the original bytes.
        try store.restore(.layout)
        let restored = try Data(contentsOf:
            dir.appendingPathComponent("ControlsIconState.plist"))
        XCTAssertEqual(restored, layout)
    }
}
