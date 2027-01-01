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

/// Regression coverage for the 55000017 real-device failure: opening a
/// third-party app in Launch Artwork (and the two sibling stores) was
/// refused by a lexical path gate after the container had already been
/// proven by a lease + identity check. The gate only allowed paths
/// under this app's home or group containers, and another app's data
/// container is never under either, so every third-party target was
/// rejected deterministically. The stores must run their file work
/// through the lease-holding entry instead.
final class LeaseHeldAccessTests: XCTestCase {
    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func readSource(_ relativePath: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        let url = Self.repoRoot.appendingPathComponent(relativePath)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            XCTFail("Cannot read \(relativePath)", file: file, line: line)
            return ""
        }
        return text
    }

    /// Source with full-line comments removed: only code counts, the
    /// same rule ModuleBoundaryTests applies.
    private func codeText(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    func testThirdPartyContainerStoresDoNotGateOnLexicalPath() {
        // The targets of all three stores are other apps' containers:
        // LaunchArtworkStore and CustomizationStore resolve a data
        // container, AppSoundStore additionally resolves the other
        // app's own App Group containers. None of those paths can pass
        // a home/group prefix check, so the gate must be gone from the
        // code (not merely bypassed) and the lease entry must be the
        // route in.
        for file in ["GestaltX/LaunchArtworkStore.swift",
                     "GestaltX/AppSoundStore.swift",
                     "GestaltX/CustomizationStore.swift"] {
            let code = codeText(readSource(file))
            XCTAssertFalse(code.contains("ContainerAccess.grantAccess"),
                           "\(file) must not gate a third-party container on the lexical path check")
            XCTAssertTrue(code.contains("GXCustomizationAccess.withLease(for:"),
                          "\(file) must run its container operation while holding a lease")
        }
    }

    /// The segment of `code` between two markers, or `nil` when
    /// either marker is missing (the caller fails on `nil`).
    private func segment(_ code: String, from startMarker: String, to endMarker: String) -> String? {
        guard let start = code.range(of: startMarker),
              let end = code.range(of: endMarker, range: start.upperBound..<code.endIndex) else { return nil }
        return String(code[start.lowerBound..<end.lowerBound])
    }

    func testLaunchArtworkDirectoryIsConstructedInsideTheLease() {
        // Regression pin for the 55000019 on-device EPERM: the
        // directory initializer opens the target container root, so
        // hoisting its construction above `withLease` — into a `let`
        // binding evaluated before the lease is taken — makes every
        // third-party operation fail before the lease ever runs.
        let code = codeText(readSource("GestaltX/LaunchArtworkStore.swift"))
        XCTAssertFalse(code.contains("let directory = try LaunchArtworkDirectory("),
                       "The directory must not be bound before the lease is taken")
        guard let preLease = segment(code,
                                     from: "GXCustomizationAccess.launchContainer(for: app.id)",
                                     to: "if app.id == Bundle.main.bundleIdentifier") else {
            XCTFail("LaunchArtworkStore.access device branch not found")
            return
        }
        XCTAssertFalse(preLease.contains("LaunchArtworkDirectory(container:"),
                       "No directory may be constructed between container resolution and the lease")
        guard let leaseBody = segment(code,
                                      from: "GXCustomizationAccess.withLease(for: path",
                                      to: "else {") else {
            XCTFail("LaunchArtworkStore.access lease call not found")
            return
        }
        XCTAssertTrue(leaseBody.contains("LaunchArtworkDirectory(container:"),
                      "The directory must be constructed inside the withLease closure")
    }

    func testLeaseEntryAcquiresRunsAndReleases() {
        let header = readSource("GestaltX/GXCustomizationAccess.h")
        XCTAssertTrue(header.contains("performWithLeaseForPath"),
                      "GXCustomizationAccess must declare the lease-holding entry")
        let code = codeText(readSource("GestaltX/GXCustomizationAccess.m"))
        guard let start = code.range(of: "performWithLeaseForPath") else {
            XCTFail("GXCustomizationAccess must implement the lease-holding entry")
            return
        }
        let body = String(code[start.lowerBound...])
        let acquire = body.range(of: "acquirePath")
        let release = body.range(of: "worse_query_release(handle)")
        XCTAssertNotNil(acquire, "The lease entry must acquire the lease for the path")
        XCTAssertNotNil(release, "The lease entry must release the lease after the operation")
        if let acquire, let release {
            XCTAssertTrue(acquire.lowerBound < release.lowerBound,
                          "The lease must be acquired before it is released")
        }
        // Fail-closed pin: the entry must check the handle before it
        // runs the operation, so a failed acquire never runs it.
        let guardCheck = body.range(of: "handle < 0")
        let run = body.range(of: "operation()")
        XCTAssertNotNil(guardCheck, "The lease entry must refuse when acquirePath returns no handle")
        if let guardCheck, let run {
            XCTAssertTrue(guardCheck.lowerBound < run.lowerBound,
                          "The lease entry must check the handle before running the operation")
        }
    }

    func testLeaseEntryRunsOperationUnderGroupLease() {
        // The lease is keyed to the App Group, not to the target path:
        // acquirePath calls worse_query(path, group, false, true),
        // which skips the target-existence preflight and queries the
        // group's own container (class 7 / part 3) via the Caches
        // symlink. The test host is signed with the app's own group
        // (group.com.fafa.lilashift.aurora resolves in the simulator),
        // so a lease IS granted even for a fabricated third-party
        // path, and the operation runs under it. Verified in CI run
        // 47680441644: handle=0, "Extension consumed". A nonexistent
        // target fails later, at the file-operation layer — that is
        // the operation's responsibility, not the lease's. The old
        // version of this test asserted the opposite premise ("no
        // group resolves in the test environment") and failed on
        // both assertions in that run; this test pins the true
        // engine contract instead.
        var ran = false
        let acquired = GXCustomizationAccess.withLease(
            for: "/private/var/mobile/Containers/Data/Application/00000000-0000-0000-0000-000000000000"
        ) { ran = true }
        XCTAssertTrue(acquired, "A lease must be granted when the app's own App Group resolves")
        XCTAssertTrue(ran, "The operation must run while the lease is held")
    }

    func testEngineRefusesWhenNoGroupResolves() throws {
        // The negative branch of the lease entry is reachable only
        // when no candidate group can acquire one. That condition is
        // exercised at the engine level: worse_query with a group
        // identifier that resolves to no container must refuse with
        // a negative handle, for any target path.
        //
        // Simulator exception (CI run 6b37f215, 2027-01-02): the
        // simulator's container manager resolves a container URL
        // for ANY group identifier — including one that does not
        // exist — so the no-container branch cannot occur there and
        // the engine goes on to consume an extension (handle 0).
        // The branch is real on device, where an unknown group
        // resolves to nil and worse_query returns -1 before any
        // query is issued. The protected-group refusal below covers
        // a deterministic negative branch on every platform.
        #if targetEnvironment(simulator)
        throw XCTSkip("The simulator resolves a container for any group identifier; the no-container refusal is device-only")
        #endif
        let handle = worse_query(
            "/private/var/mobile/Containers/Data/Application/00000000-0000-0000-0000-000000000000",
            "group.com.fafa.does-not-exist",
            false,
            true
        )
        XCTAssertLessThan(handle, 0, "The engine must refuse when the group resolves to no container")
    }

    func testEngineRefusesProtectedGroup() {
        // The protected-group refusal IS deterministic everywhere:
        // a group name carrying the LiveContainer marker is refused
        // by worse_query itself (GXMGTokenAccess.isProtectedAppGroup
        // matches the name before any container work), and on a
        // device an unresolvable group is refused even earlier.
        // Either way the handle is negative, on simulator and
        // device alike, so the engine's fail-closed side stays
        // covered in CI.
        let handle = worse_query(
            "/private/var/mobile/Containers/Data/Application/00000000-0000-0000-0000-000000000000",
            "group.com.livecontainer.does-not-exist",
            false,
            true
        )
        XCTAssertLessThan(handle, 0, "The engine must refuse a protected App Group")
    }
}
