import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import GestaltX

private final class WriteCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func failSecond() throws {
        lock.lock(); defer { lock.unlock() }
        count += 1
        if count == 2 { throw CocoaError(.fileWriteUnknown) }
    }
}

final class LaunchArtworkTests: XCTestCase {
    let fm = FileManager.default
    func png(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, width: Int = 80, height: Int = 160) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let writer = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(writer, context.makeImage()!, nil); XCTAssert(CGImageDestinationFinalize(writer))
        return data as Data
    }
    func testSystemLaunchAccessStopsBeforeStorageOrDiscovery() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent("GX-Launch-denied-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let store = LaunchArtworkStore(storage: root, device: "fixture")
        let app = LaunchArtworkApp(id: "test.thirdparty", name: "Test")
        do {
            _ = try await store.state(app)
            XCTFail("A default store must not read a third-party launch cache")
        } catch {
            XCTAssertEqual(error as? LaunchArtworkError, .systemUnavailable)
        }
        do {
            _ = try await store.apply(png(0, 0, 1), to: app)
            XCTFail("A default store must not change a third-party launch cache")
        } catch {
            XCTAssertEqual(error as? LaunchArtworkError, .systemUnavailable)
        }
        do {
            _ = try await store.restore(app)
            XCTFail("A default store must not restore a third-party launch cache")
        } catch {
            XCTAssertEqual(error as? LaunchArtworkError, .systemUnavailable)
        }
        XCTAssertFalse(fm.fileExists(atPath: root.path))
    }

    func testLocalLaunchPreviewPersistsAndRestoresWithoutTouchingLegacyBackups() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent("GX-Launch-preview-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let legacy = root.appendingPathComponent("test.thirdparty/Originals.plist")
        let legacyBytes = Data("legacy backup".utf8)
        try fm.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try legacyBytes.write(to: legacy)
        let store = LaunchArtworkPreviewStore(storage: root)
        let initial = try await store.read()
        XCTAssertNil(initial)
        let draft = try await store.prepare(png(1, 0, 1))
        let size = try LaunchArtworkImages.dimensions(draft)
        XCTAssertEqual(size.width, 360)
        XCTAssertEqual(size.height, 780)
        let beforeApply = try await store.read()
        XCTAssertNil(beforeApply)
        try await store.apply(draft)
        let reopened = LaunchArtworkPreviewStore(storage: root)
        let saved = try await reopened.read()
        XCTAssertEqual(saved, draft)
        try await reopened.restore()
        let afterRestore = try await reopened.read()
        XCTAssertNil(afterRestore)
        XCTAssertEqual(try Data(contentsOf: legacy), legacyBytes)
    }

    func testLocalLaunchPreviewRejectsCorruptionAndCanReset() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent("GX-Launch-corrupt-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let store = LaunchArtworkPreviewStore(storage: root)
        let preview = try await store.prepare(png(1, 0, 0))
        try await store.apply(preview)
        do {
            try await store.apply(Data("invalid".utf8))
            XCTFail("Invalid bytes must not replace the saved preview")
        } catch {
            XCTAssertEqual(error as? LaunchArtworkError, .unverifiedPreview)
        }
        let preserved = try await store.read()
        XCTAssertEqual(preserved, preview)
        try Data("invalid".utf8).write(to: root.appendingPathComponent("LocalPreview.png"))
        do {
            _ = try await store.read()
            XCTFail("Corrupt on-disk data must not look like a successful read")
        } catch {
            XCTAssertEqual(error as? LaunchArtworkError, .unverifiedPreview)
        }
        try await store.restore()
        let restored = try await store.read()
        XCTAssertNil(restored)
    }

    func testLaunchArtwork() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent("GX-Launch-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let app = LaunchArtworkApp(id: "test.launch", name: "Test")
        let container = root.appendingPathComponent(UUID().uuidString)
        let group = container.appendingPathComponent("Library/SplashBoard/Snapshots/\(app.id) - {DEFAULT GROUP}")
        try fm.createDirectory(at: group, withIntermediateDirectories: true)
        let first = group.appendingPathComponent("A@3x.ktx"), second = group.appendingPathComponent("B@3x.ktx")
        let red = png(1, 0, 0), green = png(0, 1, 0), blue = png(0, 0, 1)
        try red.write(to: first); try red.write(to: second)
        let scene = container.appendingPathComponent("Library/SplashBoard/Snapshots/scene-private")
        try fm.createDirectory(at: scene, withIntermediateDirectories: false)
        try green.write(to: scene.appendingPathComponent("private.ktx"))
        let storage = root.appendingPathComponent("Saved")
        let store = LaunchArtworkStore(storage: storage, device: "device", resolver: { _ in container })
        let initial = try await store.state(app)
        XCTAssert(initial.count == 2 && !initial.canRestore && initial.preview != nil, "Initial snapshot discovery failed")
        let appliedVariants = try await store.apply(blue, to: app)
        XCTAssert(appliedVariants == 2, "Apply did not cover default launch variants")
        XCTAssert(try Data(contentsOf: first) != red, "Image was not changed")
        XCTAssert(try Data(contentsOf: scene.appendingPathComponent("private.ktx")) == green, "Recent-app snapshot was edited")
        let reappliedVariants = try await store.apply(green, to: app)
        XCTAssert(reappliedVariants == 2, "Repeated Apply failed")
        let reopened = LaunchArtworkStore(storage: storage, device: "device", resolver: { _ in container })
        let restoredVariants = try await reopened.restore(app)
        XCTAssert(restoredVariants == 2, "Restore after reopen failed")
        XCTAssert(try Data(contentsOf: first) == red && Data(contentsOf: second) == red, "Repeated edits lost the earliest original")
        let directories = try fm.contentsOfDirectory(atPath: group.path)
        XCTAssert(!directories.contains(where: { $0.hasPrefix(".GestaltX-") }), "Atomic write staging leaked")

        _ = try await store.apply(blue, to: app)
        let foreign = LaunchArtworkStore(storage: storage, device: "other-device", resolver: { _ in container })
        let foreignRestored = try await foreign.restore(app)
        XCTAssert(foreignRestored == 2, "A changed installation ID orphaned sibling backups")
        _ = try await store.apply(blue, to: app)
        try fm.removeItem(at: first)
        try green.write(to: second, options: .atomic)
        let restoredAfterDelete = try await store.restore(app)
        XCTAssert(restoredAfterDelete == 0, "Restore overwrote OS-generated data")
        XCTAssert(!fm.fileExists(atPath: first.path), "Restore recreated a deleted snapshot")
        XCTAssert(try Data(contentsOf: second) == green, "OS-refreshed data was overwritten")

        try red.write(to: first); try red.write(to: second)
        let counter = WriteCounter()
        let interrupted = LaunchArtworkStore(storage: root.appendingPathComponent("Interrupted"), device: "device", resolver: { _ in container }, beforeWrite: { try counter.failSecond() })
        var interruptedWriteFailed = false
        do { _ = try await interrupted.apply(blue, to: app) } catch { interruptedWriteFailed = true }
        XCTAssert(interruptedWriteFailed, "Write-failure injection was ignored")
        XCTAssert(try Data(contentsOf: first) == red && Data(contentsOf: second) == red, "Interrupted write did not roll back")

        _ = try await store.apply(blue, to: app)
        let sibling = first.appendingPathExtension("bak")
        XCTAssert(try Data(contentsOf: sibling) == red, "Sibling backup did not retain the earliest original")
        try green.write(to: sibling)
        do { _ = try await store.restore(app); throw CocoaError(.coderInvalidValue) } catch is CustomizationFailure {}
        XCTAssert(try Data(contentsOf: first) != red, "A corrupted sibling backup was restored")
        try red.write(to: sibling)
        try fm.removeItem(at: storage)
        let fresh = LaunchArtworkStore(storage: root.appendingPathComponent("NewInstallation"), device: "new-IDFV", resolver: { _ in container })
        let freshRestored = try await fresh.restore(app)
        XCTAssert(freshRestored == 2, "Reinstalling GestaltX lost the originals")
        XCTAssert(fm.fileExists(atPath: sibling.path), "Restore removed the persistent original")

        _ = try await store.apply(blue, to: app)
        let reinstall = root.appendingPathComponent(UUID().uuidString)
        let newGroup = reinstall.appendingPathComponent("Library/SplashBoard/Snapshots/\(app.id) - {DEFAULT GROUP}")
        try fm.createDirectory(at: newGroup, withIntermediateDirectories: true)
        try green.write(to: newGroup.appendingPathComponent("new.ktx"))
        let newStore = LaunchArtworkStore(storage: storage, device: "device", resolver: { _ in reinstall })
        let newStoreRestored = try await newStore.restore(app)
        XCTAssert(newStoreRestored == 0, "Reinstalled target adopted another container's backup")
        _ = try await newStore.apply(blue, to: app)
        _ = try await newStore.restore(app)
        XCTAssert(try Data(contentsOf: newGroup.appendingPathComponent("new.ktx")) == green, "Reinstallation reused another container's originals")

        let directory = try LaunchArtworkDirectory(container: container, identifier: app.id)
        let expected = try directory.read(first.lastPathComponent)!
        try green.write(to: first, options: .atomic)
        XCTAssertThrowsError(try directory.replace(first.lastPathComponent, expected: expected, data: blue))
        XCTAssert(try Data(contentsOf: first) == green, "Stale write changed the current file")
        try red.write(to: first)
        let beforeLink = try directory.read(first.lastPathComponent)!
        let moved = group.deletingLastPathComponent().appendingPathComponent("moved")
        try fm.moveItem(at: group, to: moved)
        let outside = root.appendingPathComponent("Outside")
        try fm.createDirectory(at: outside, withIntermediateDirectories: false)
        try red.write(to: outside.appendingPathComponent(first.lastPathComponent))
        try fm.createSymbolicLink(at: group, withDestinationURL: outside)
        XCTAssertThrowsError(try directory.replace(first.lastPathComponent, expected: beforeLink, data: blue))
        XCTAssert(try Data(contentsOf: outside.appendingPathComponent(first.lastPathComponent)) == red, "A swapped parent redirected the write")
        XCTAssertThrowsError(try LaunchArtworkDirectory(container: container, identifier: app.id))
        try fm.removeItem(at: group); try fm.moveItem(at: moved, to: group)

        let legacyContainer = root.appendingPathComponent(UUID().uuidString)
        let legacyGroup = legacyContainer.appendingPathComponent("Library/SplashBoard/Snapshots/\(app.id) - {DEFAULT GROUP}")
        try fm.createDirectory(at: legacyGroup, withIntermediateDirectories: true)
        try blue.write(to: legacyGroup.appendingPathComponent("old.ktx"))
        let legacyStorage = root.appendingPathComponent("Legacy")
        let legacyRecord = LaunchArtworkStore.Record(version: 1, device: "old-installation", app: app.id,
            container: legacyContainer.lastPathComponent, files: ["old.ktx": .init(original: red,
                originalHash: CustomizationFiles.digest(red), expected: CustomizationFiles.digest(blue), mode: 0o640, protection: nil)])
        let legacyURL = legacyStorage.appendingPathComponent(app.id).appendingPathComponent("Originals.plist")
        try CustomizationFiles.saveVerified(legacyRecord, to: legacyURL)
        let historyURL = legacyURL.deletingLastPathComponent().appendingPathComponent("Backups/\(UUID().uuidString).plist")
        try CustomizationFiles.saveVerified(["old.ktx": CustomizationOriginal(data: red)], to: historyURL)
        let migrator = LaunchArtworkStore(storage: legacyStorage, device: "current-installation", resolver: { _ in legacyContainer })
        await migrator.migrateLegacyBackups()
        XCTAssert(!fm.fileExists(atPath: legacyURL.path) && !fm.fileExists(atPath: historyURL.path), "Verified migration retained original bytes inside GestaltX")
        XCTAssert(try Data(contentsOf: legacyGroup.appendingPathComponent("old.ktx.bak")) == red, "Migration lost the legacy original")
        XCTAssert(fm.fileExists(atPath: legacyGroup.appendingPathComponent(".GestaltX-legacy").path), "Legacy history was discarded")
        let migrated = LaunchArtworkStore(storage: root.appendingPathComponent("AfterUpgradeReinstall"), device: "another-installation", resolver: { _ in legacyContainer })
        let migratedRestored = try await migrated.restore(app)
        XCTAssert(migratedRestored == 1, "Migrated .bak did not restore after reinstall")

        let rendered = try LaunchArtworkImages.render(blue, width: 160, height: 80)
        let size = try LaunchArtworkImages.dimensions(rendered)
        XCTAssert(size.width == 160 && size.height == 80, "Aspect-fill output dimensions are wrong")
        XCTAssertThrowsError(try LaunchArtworkImages.render(Data("invalid".utf8), width: 160, height: 80))
        XCTAssertThrowsError(try LaunchArtworkImages.render(blue, width: 10000, height: 80))
        let originalLarge = png(0, 1, 0, width: 1200, height: 2400)
        let exportedSize = try LaunchArtworkImages.dimensions(LaunchArtworkImages.export(originalLarge)!)
        let thumbnailSize = try LaunchArtworkImages.dimensions(LaunchArtworkImages.preview(originalLarge)!)
        XCTAssert(exportedSize.width == 1200 && exportedSize.height == 2400 && thumbnailSize.height <= 900, "Saving used a preview instead of the full-resolution current image")
    }
}
