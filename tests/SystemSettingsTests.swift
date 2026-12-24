import Foundation
import XCTest
@testable import GestaltX

final class SystemSettingsTests: XCTestCase {
    struct Failure: Error { let message: String }
    func write(_ dictionary: [String: Any], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: dictionary, format: .binary, options: 0).write(to: url)
    }
    func read(_ url: URL) throws -> [String: Any] {
        try PropertyListSerialization.propertyList(from: Data(contentsOf: url), options: [], format: nil) as! [String: Any]
    }
    func testSystemSettings() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssert(SystemSetting.allCases == [.lockScreenText] && SystemSettingsFile.allCases == [.footnote], "Only lock-screen text is exposed and accessed")
        let values: [Any?] = [nil, "Factory", "", "原始文字 👋", NSNumber(value: 2)]
        for (index, value) in values.enumerated() {
            let system = root.appendingPathComponent("case-\(index)/system")
            let history = root.appendingPathComponent("case-\(index)/history")
            let file = system.appendingPathComponent(SystemSettingsFile.footnote.relativePath)
            var original: [String: Any] = ["unrelated": ["bytes": Data([1, 9]), "enabled": true]]
            original["LockScreenFootnote"] = value
            try write(original, to: file)
            let store = SystemSettingsStore(systemRoot: system, storage: history, deviceID: "fixture", acquire: { _ in 0 }, release: { _ in })
            let before = try await store.load()
            let applied = try await store.apply([.lockScreenText: .text("My text 你好 👋")], expected: before)
            XCTAssert(try read(file)["LockScreenFootnote"] as? String == "My text 你好 👋", "Text is written")
            let unchanged = try read(file)["unrelated"]!
            XCTAssert(GestaltDocument.valuesEqual(unchanged, original["unrelated"]!), "Unrelated profile configuration survives")
            let backups = try FileManager.default.contentsOfDirectory(at: history.appendingPathComponent("Backups"), includingPropertiesForKeys: nil)
            XCTAssert(backups.count == 1, "Pre-write backup exists")
            _ = try await store.apply([.lockScreenText: .text("My text 你好 👋")], expected: applied)
            XCTAssert(try FileManager.default.contentsOfDirectory(atPath: history.appendingPathComponent("Backups").path).count == 1, "No-op writes do not create more backups")
            let reopened = SystemSettingsStore(systemRoot: system, storage: history, deviceID: "fixture", acquire: { _ in 0 }, release: { _ in })
            let current = try await reopened.load()
            let restored = try await reopened.apply([.lockScreenText: .restore], expected: current)
            let restoredFile = try read(file)
            XCTAssert(restored.values == before.values && GestaltDocument.valuesEqual(restoredFile, original), "Reopening restores exact original type, value or absence")
            let foreign = SystemSettingsStore(systemRoot: system, storage: history, deviceID: "another-device", acquire: { _ in 0 }, release: { _ in })
            do { _ = try await foreign.load(); XCTFail("Foreign originals accepted") } catch is GestaltFailure {}
        }
        let system = root.appendingPathComponent("missing/system")
        let history = root.appendingPathComponent("missing/history")
        let file = system.appendingPathComponent(SystemSettingsFile.footnote.relativePath)
        let store = SystemSettingsStore(systemRoot: system, storage: history, deviceID: "fixture", acquire: { _ in 0 }, release: { _ in })
        let missing = try await store.load()
        for text in [String(repeating: "x", count: 257), "line\nbreak"] {
            do { _ = try await store.apply([.lockScreenText: .text(text)], expected: missing); XCTFail("Invalid text accepted") } catch is GestaltFailure {}
        }
        let added = try await store.apply([.lockScreenText: .text("Added")], expected: missing)
        _ = try await store.apply([.lockScreenText: .restore], expected: added)
        XCTAssert(!FileManager.default.fileExists(atPath: file.path), "An originally absent file is removed when empty after revert")
        let stale = try await store.load()
        try write(["LockScreenFootnote": "Changed elsewhere"], to: file)
        do { _ = try await store.apply([.lockScreenText: .text("Overwrite")], expected: stale); XCTFail("Stale value accepted") } catch is GestaltFailure {}
        let fresh = try await store.load()
        try write(["LockScreenFootnote": "Changed elsewhere", "new-field": 42], to: file)
        _ = try await store.apply([.lockScreenText: .text("Updated")], expected: fresh)
        XCTAssert(try read(file)["new-field"] as? Int == 42, "Concurrent unrelated changes survive")
        let linkSystem = root.appendingPathComponent("link/system")
        let link = linkSystem.appendingPathComponent(SystemSettingsFile.footnote.relativePath)
        let target = root.appendingPathComponent("untouched.plist")
        try write(["keep": true], to: target)
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let linked = SystemSettingsStore(systemRoot: linkSystem, storage: root.appendingPathComponent("link/history"), deviceID: "fixture", acquire: { _ in 0 }, release: { _ in })
        let refused = try await linked.load()
        XCTAssert(refused.errors[.footnote] != nil && refused.values.isEmpty, "Symlinks are refused")
        let failSystem = root.appendingPathComponent("failure/system")
        let failedFile = failSystem.appendingPathComponent(SystemSettingsFile.footnote.relativePath)
        let failure = SystemSettingsStore(systemRoot: failSystem, storage: root.appendingPathComponent("failure/history"), deviceID: "fixture", acquire: { _ in 0 }, release: { _ in }, writeOverride: { url, data in
            if let data {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
                throw Failure(message: "Injected failure after write")
            } else if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        })
        let baseline = try await failure.load()
        do { _ = try await failure.apply([.lockScreenText: .text("Fail")], expected: baseline); XCTFail("Failure missing") }
        catch let error as Failure { XCTAssertEqual(error.message, "Injected failure after write", "Write error is preserved") }
        XCTAssert(!FileManager.default.fileExists(atPath: failedFile.path), "Failed writes roll back")
    }

    /// No version-sentinel pre-block (60000011): the model used
    /// to refuse gated builds with the sentinel guidance before
    /// the store could try — while its production acquire was a
    /// placeholder that always threw, so the page was dead on
    /// every build and the gate only disguised that on 27.3+.
    /// The acquire is now the real GX route dispatch and the
    /// store's attempt is the verdict on every build: a blocked
    /// build must NOT report the sentinel guidance, and a
    /// snapshot (with per-file errors where access fails, e.g.
    /// the simulator) must load.
    func testVersionSentinelDoesNotPreBlock() async {
        let blocked = await SystemSettingsModel(osBuild: "24C5049d")
        await blocked.load()
        // await must not sit inside an XCTAssert autoclosure
        // (and @MainActor properties cannot be read from one):
        // hoist every awaited value first, then assert.
        let blockedMessage = await blocked.message
        let blockedSnapshot = await blocked.snapshot
        XCTAssertNotEqual(blockedMessage,
                          VersionSentinel.guidance(for: VersionSentinel.state(forBuild: "24C5049d")),
                          "Blocked build must not be pre-refused with the sentinel guidance")
        XCTAssertNotNil(blockedSnapshot, "Blocked build must still attempt the store load")
        // An unparsable build likewise proceeds; the message
        // must not be the unknown-build sentinel guidance.
        let unparseable = await SystemSettingsModel(osBuild: "not-a-build")
        await unparseable.load()
        let unparseableMessage = await unparseable.message
        XCTAssertNotEqual(unparseableMessage,
                          VersionSentinel.guidance(for: .unknownBuild(build: "not-a-build")),
                          "An unparsable build must not report the unknown-build guidance")
        // Supported build (27.3 beta 1): no sentinel message. On the
        // simulator load then fails at acquire with the simulator
        // error; on a device it would load. Either way the message
        // must not be a sentinel guidance string.
        let supported = await SystemSettingsModel(osBuild: "24C5037i")
        await supported.load()
        let supportedMessage = await supported.message
        XCTAssertNotEqual(supportedMessage, VersionSentinel.guidance(for: .blocked(build: "24C5037i")),
                          "Supported build must not report a blocked-build guidance")
    }
}
