// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

final class ImportedWallpaperDeletionTests: XCTestCase {
    let fm = FileManager.default
    func importFolder(_ pack: WallpaperPack, storage: URL) -> URL {
        storage.appendingPathComponent("Wallpapers/\(pack.id.uuidString)")
    }
    func recordsURL(_ id: UUID, storage: URL) -> URL {
        storage.appendingPathComponent("WallpaperInstallations/\(id.uuidString).plist")
    }
    func makeImport(_ pack: WallpaperPack, storage: URL) throws -> Data {
        let directory = importFolder(pack, storage: storage)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("imported assets".utf8).write(to: directory.appendingPathComponent("Asset.bin"))
        try CustomizationFiles.saveVerified(pack, to: directory.appendingPathComponent("Pack.plist"))
        // Future manifest fields must survive deletion even if WallpaperPack does not decode them.
        var values = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: directory.appendingPathComponent("Pack.plist")), format: nil) as! [String: Any]
        values["futureInstallationMetadata"] = ["version": 2]
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        try data.write(to: directory.appendingPathComponent("Pack.plist"))
        return data
    }
    func localStore(_ storage: URL, device: String = "original-device") -> CustomizationStore {
        CustomizationStore(storage: storage, device: device, resolver: { _ in
            fatalError("Deleting an imported wallpaper requested system-container access")
        })
    }
    func testImportedWallpaperDeletion() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent("GX-ImportedWallpaperDeletion-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        try await unapplied(root.appendingPathComponent("Unapplied"))
        for device in ["original-device", "changed-device"] {
            for changed in [false, true] {
                try await applied(root.appendingPathComponent("\(device)-\(changed)"), device: device, changed: changed)
            }
        }
        try await failedRecordWrite(root.appendingPathComponent("FailedRecordWrite"))
        try await repeatedImport(root.appendingPathComponent("RepeatedImport"))
        try await links(root.appendingPathComponent("Links"))
    }
    func unapplied(_ storage: URL) async throws {
        let pack = WallpaperPack(id: UUID(), name: "Unapplied", descriptors: [])
        let other = WallpaperPack(id: UUID(), name: "Other", descriptors: [])
        _ = try makeImport(pack, storage: storage)
        let otherData = try makeImport(other, storage: storage)
        let store = localStore(storage)
        try await store.deleteImportedWallpaper(pack.id)
        try await store.deleteImportedWallpaper(pack.id)
        let listed = try await store.listWallpapers()
        XCTAssert(listed.map(\.id) == [other.id], "Deleted import remains listed or another pack was removed")
        XCTAssert(!fm.fileExists(atPath: importFolder(pack, storage: storage).path), "Import directory remains")
        XCTAssert(!fm.fileExists(atPath: recordsURL(pack.id, storage: storage).path), "Unapplied pack created installation records")
        XCTAssert(try Data(contentsOf: importFolder(other, storage: storage).appendingPathComponent("Pack.plist")) == otherData, "Another pack changed")
    }
    func applied(_ storage: URL, device: String, changed: Bool) async throws {
        let poster = storage.appendingPathComponent("FakePosterBoard")
        let relative = "Library/Application Support/PRBPosterExtensionDataStore/61/Extensions/com.apple.WallpaperKit.CollectionsPoster/descriptors/\(UUID().uuidString)"
        let target = poster.appendingPathComponent(relative)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let original = Data("installed wallpaper".utf8)
        let file = target.appendingPathComponent("Wallpaper.bin")
        try original.write(to: file)
        let entry = WallpaperInstallation(relative: relative, files: try CustomizationFiles.tree(target), committed: true)
        let pack = WallpaperPack(id: UUID(), name: "Applied", descriptors: [], installations: [entry], installedDevice: "original-device")
        let manifest = try makeImport(pack, storage: storage)
        let other = WallpaperPack(id: UUID(), name: "Other", descriptors: [])
        let otherManifest = try makeImport(other, storage: storage)
        let unrelated = target.deletingLastPathComponent().appendingPathComponent("existing/Keep.bin")
        try fm.createDirectory(at: unrelated.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("unrelated wallpaper".utf8).write(to: unrelated)
        if changed { try Data("changed outside GestaltX".utf8).write(to: file) }
        let before = try CustomizationFiles.tree(poster)
        try await localStore(storage, device: device).deleteImportedWallpaper(pack.id)
        XCTAssert(!fm.fileExists(atPath: importFolder(pack, storage: storage).path), "Applied import was not deleted")
        XCTAssert(try CustomizationFiles.tree(poster) == before, "Local deletion changed system wallpapers")
        let record = recordsURL(pack.id, storage: storage)
        let saved = try PropertyListDecoder().decode([Data].self, from: Data(contentsOf: record))
        XCTAssert(saved == [manifest], "Complete installation manifest was not preserved")
        XCTAssert(try Data(contentsOf: importFolder(other, storage: storage).appendingPathComponent("Pack.plist")) == otherManifest, "Another imported pack changed")
        do {
            _ = try await localStore(storage, device: "changed-device").removeWallpaper(pack.id)
            XCTFail("Expected removeWallpaper to throw")
        } catch {}
        XCTAssert(fm.fileExists(atPath: record.path), "Device mismatch lost archived ownership")
        let uninstaller = CustomizationStore(storage: storage, device: "original-device", resolver: { _ in poster })
        if changed {
            do {
                _ = try await uninstaller.removeWallpaper(pack.id)
                XCTFail("Expected removeWallpaper to throw")
            } catch {}
            XCTAssert(try CustomizationFiles.tree(poster) == before, "Uninstall removed an externally changed wallpaper")
            XCTAssert(fm.fileExists(atPath: record.path), "Refused uninstall lost archived ownership")
            try original.write(to: file)
        }
        let remaining = try await uninstaller.removeWallpaper(pack.id)
        XCTAssert(remaining.map(\.id) == [other.id], "Archived uninstall affected another import")
        XCTAssert(!fm.fileExists(atPath: target.path), "Archived uninstall requires the deleted import")
        XCTAssert(fm.fileExists(atPath: unrelated.path), "Uninstall deleted an unowned descriptor")
        XCTAssert(!fm.fileExists(atPath: record.path), "Completed uninstall left obsolete ownership")
    }
    func failedRecordWrite(_ storage: URL) async throws {
        let pack = WallpaperPack(id: UUID(), name: "Applied", descriptors: [],
                                 installations: [.init(relative: "tracked", files: [:])], installedDevice: "old-device")
        let manifest = try makeImport(pack, storage: storage)
        let blocker = storage.appendingPathComponent("WallpaperInstallations")
        try Data("not a directory".utf8).write(to: blocker)
        let store = localStore(storage)
        do {
            _ = try await store.deleteImportedWallpaper(pack.id)
            XCTFail("Expected deleteImportedWallpaper to throw")
        } catch {}
        XCTAssert(try Data(contentsOf: importFolder(pack, storage: storage).appendingPathComponent("Pack.plist")) == manifest, "Failed record write deleted the original pack")
        let listed = try await store.listWallpapers()
        XCTAssert(listed.map(\.id) == [pack.id], "Failed deletion lost the list item")
        try fm.removeItem(at: blocker)
        try await store.deleteImportedWallpaper(pack.id)
        XCTAssert(fm.fileExists(atPath: recordsURL(pack.id, storage: storage).path), "Retry did not preserve installation records")
    }
    func repeatedImport(_ storage: URL) async throws {
        let poster = storage.appendingPathComponent("FakePosterBoard")
        let provider = "Library/Application Support/PRBPosterExtensionDataStore/61/Extensions/com.apple.WallpaperKit.CollectionsPoster/descriptors"
        let id = UUID()
        let store = localStore(storage)
        var manifests: [Data] = []
        var paths: [URL] = []
        for committed in [true, false] {
            let relative = provider + "/" + UUID().uuidString
            let target = poster.appendingPathComponent(relative)
            let actual = committed ? target : target.deletingLastPathComponent().appendingPathComponent(".GestaltX-stage-\(target.lastPathComponent)")
            try fm.createDirectory(at: actual, withIntermediateDirectories: true)
            try Data("installed".utf8).write(to: actual.appendingPathComponent("Wallpaper.bin"))
            let entry = WallpaperInstallation(relative: relative, files: try CustomizationFiles.tree(actual), committed: committed)
            let pack = WallpaperPack(id: id, name: "Reimported", descriptors: [], installations: [entry], installedDevice: "original-device")
            manifests.append(try makeImport(pack, storage: storage))
            paths.append(actual)
            try await store.deleteImportedWallpaper(id)
        }
        let saved = try PropertyListDecoder().decode([Data].self, from: Data(contentsOf: recordsURL(id, storage: storage)))
        XCTAssert(saved == manifests, "A reused pack UUID overwrote older installation records")
        _ = try await CustomizationStore(storage: storage, device: "original-device", resolver: { _ in poster }).removeWallpaper(id)
        for path in paths { XCTAssert(!fm.fileExists(atPath: path.path), "An archived or partial installation was orphaned") }
    }
    func links(_ storage: URL) async throws {
        let outside = storage.appendingPathComponent("Outside")
        let pack = WallpaperPack(id: UUID(), name: "Linked", descriptors: [], installedDevice: "old-device")
        let manifest = try makeImport(pack, storage: outside)
        try fm.createDirectory(at: storage.appendingPathComponent("Wallpapers"), withIntermediateDirectories: true)
        let link = importFolder(pack, storage: storage)
        try fm.createSymbolicLink(at: link, withDestinationURL: importFolder(pack, storage: outside))
        do {
            _ = try await localStore(storage).deleteImportedWallpaper(pack.id)
            XCTFail("Expected deleteImportedWallpaper to throw")
        } catch {}
        XCTAssert(try Data(contentsOf: importFolder(pack, storage: outside).appendingPathComponent("Pack.plist")) == manifest, "Deletion followed a pack symlink")
        try fm.removeItem(at: link)
        _ = try makeImport(pack, storage: storage)
        try fm.createSymbolicLink(at: storage.appendingPathComponent("WallpaperInstallations"), withDestinationURL: outside)
        do {
            _ = try await localStore(storage).deleteImportedWallpaper(pack.id)
            XCTFail("Expected deleteImportedWallpaper to throw")
        } catch {}
        XCTAssert(fm.fileExists(atPath: importFolder(pack, storage: storage).path), "Record-directory symlink deleted the import")
    }

    // MARK: - Apply state, interruption recovery, history (P1-11)

    func testInstallStateIsNeverJustNonEmptyInstallations() {
        func pack(_ installations: [WallpaperInstallation], phase: String? = nil,
                  expected: Int? = nil) -> WallpaperPack {
            WallpaperPack(id: UUID(), name: "State", descriptors: [], installations: installations,
                          installedDevice: "original-device", applyPhase: phase,
                          expectedInstallations: expected)
        }
        let done = WallpaperInstallation(relative: "a", files: [:], committed: true)
        let pending = WallpaperInstallation(relative: "b", files: [:], committed: false)
        XCTAssertEqual(pack([]).installState, .notStarted)
        XCTAssertFalse(pack([]).isApplied)
        XCTAssertEqual(pack([], phase: "applying").installState, .needsRecovery,
                       "Interrupted before the plan landed read as not started")
        XCTAssertEqual(pack([pending], phase: "applying", expected: 1).installState, .needsRecovery)
        XCTAssertFalse(pack([pending]).isApplied, "Uncommitted entry read as applied")
        XCTAssertEqual(pack([done, pending], phase: "applying", expected: 2).installState,
                       .partiallyApplied)
        XCTAssertFalse(pack([done, pending]).isApplied, "Partial install read as applied")
        XCTAssertEqual(pack([done], phase: "applying", expected: 2).installState, .partiallyApplied,
                       "Entries that never started were invisible")
        XCTAssertEqual(pack([done], phase: "applying", expected: 1).installState, .needsRecovery,
                       "Unconfirmed finish read as applied")
        XCTAssertEqual(pack([done], phase: "needsRecovery", expected: 1).installState, .needsRecovery)
        XCTAssertEqual(pack([done], phase: "applied", expected: 1).installState, .applied)
        XCTAssertTrue(pack([done]).isApplied, "Legacy fully-committed pack lost applied state")
    }

    private func providerRelative() -> String {
        "Library/Application Support/PRBPosterExtensionDataStore/61/Extensions/com.apple.WallpaperKit.CollectionsPoster/descriptors/\(UUID().uuidString)"
    }

    func testInterruptedApplyResumesFromPersistedPlan() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent("GX-WallpaperResume-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let storage = root.appendingPathComponent("Storage")
        let poster = root.appendingPathComponent("FakePosterBoard")
        let id = UUID(), descriptorFolder = UUID().uuidString
        let source = storage.appendingPathComponent("Wallpapers/\(id.uuidString)/\(descriptorFolder)")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("descriptor bytes".utf8).write(to: source.appendingPathComponent("Wallpaper.bin"))
        let hashes = try CustomizationFiles.tree(source)
        // One entry landed before the interruption, one never started.
        let landed = providerRelative(), pending = providerRelative()
        let landedTarget = poster.appendingPathComponent(landed)
        try fm.createDirectory(at: landedTarget, withIntermediateDirectories: true)
        try Data("descriptor bytes".utf8).write(to: landedTarget.appendingPathComponent("Wallpaper.bin"))
        let pack = WallpaperPack(
            id: id, name: "Interrupted",
            descriptors: [.init(folder: descriptorFolder, provider: .collections)],
            installations: [
                .init(relative: landed, files: hashes, committed: true, descriptorFolder: descriptorFolder),
                .init(relative: pending, files: hashes, committed: false, descriptorFolder: descriptorFolder),
            ],
            installedDevice: "original-device", applyPhase: "applying", expectedInstallations: 2)
        _ = try makeImport(pack, storage: storage)
        let store = CustomizationStore(storage: storage, device: "original-device", resolver: { _ in poster })
        let listed = try await store.listWallpapers()
        XCTAssertEqual(listed.first?.installState, .partiallyApplied)
        XCTAssertFalse(listed.first?.isApplied ?? true, "Interrupted apply listed as applied")
        let resumed = try await store.applyWallpaper(id)
        XCTAssertEqual(resumed.first?.installState, .applied, "Resume did not finish the plan")
        XCTAssertEqual(try Data(contentsOf: poster.appendingPathComponent(pending)
            .appendingPathComponent("Wallpaper.bin")), Data("descriptor bytes".utf8),
            "Resume did not install the pending entry")
        // Re-applying an applied pack installs nothing again.
        let again = try await store.applyWallpaper(id)
        XCTAssertEqual(again.first?.installations.count, 2, "Applied pack was installed twice")
    }

    func testLegacyStagedEntryResumesAndVerifyReportsMissing() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent("GX-WallpaperLegacy-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let storage = root.appendingPathComponent("Storage")
        let poster = root.appendingPathComponent("FakePosterBoard")
        let relative = providerRelative()
        let target = poster.appendingPathComponent(relative)
        let stage = target.deletingLastPathComponent()
            .appendingPathComponent(".GestaltX-stage-\(target.lastPathComponent)")
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        try Data("staged".utf8).write(to: stage.appendingPathComponent("Wallpaper.bin"))
        let entry = WallpaperInstallation(relative: relative, files: try CustomizationFiles.tree(stage),
                                          committed: false)
        let pack = WallpaperPack(id: UUID(), name: "Legacy", descriptors: [], installations: [entry],
                                 installedDevice: "original-device")
        _ = try makeImport(pack, storage: storage)
        let store = CustomizationStore(storage: storage, device: "original-device", resolver: { _ in poster })
        let resumed = try await store.applyWallpaper(pack.id)
        XCTAssertEqual(resumed.first?.installState, .applied,
                       "Complete legacy stage was not adopted on resume")
        XCTAssertTrue(fm.fileExists(atPath: target.appendingPathComponent("Wallpaper.bin").path))
        // A vanished installed file is reported, and the pack stops
        // claiming to be applied.
        try fm.removeItem(at: target)
        let report = try await store.verifyWallpaper(pack.id)
        XCTAssertEqual(report.verified, 0)
        XCTAssertEqual(report.missing, 1)
        XCTAssertEqual(report.pack.installState, .needsRecovery)
        let listed = try await store.listWallpapers()
        XCTAssertFalse(listed.first?.isApplied ?? true,
                       "Pack with a missing installation still listed as applied")
    }

    func testUndoPreservesContentAddedAfterInstallation() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent("GX-WallpaperUndo-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let storage = root.appendingPathComponent("Storage")
        let poster = root.appendingPathComponent("FakePosterBoard")
        let relative = providerRelative()
        let target = poster.appendingPathComponent(relative)
        try fm.createDirectory(at: target.appendingPathComponent("sub/deep"), withIntermediateDirectories: true)
        try Data("tracked".utf8).write(to: target.appendingPathComponent("sub/deep/Wallpaper.bin"))
        let entry = WallpaperInstallation(relative: relative, files: try CustomizationFiles.tree(target),
                                          committed: true)
        let pack = WallpaperPack(id: UUID(), name: "Applied", descriptors: [], installations: [entry],
                                 installedDevice: "original-device", applyPhase: "applied",
                                 expectedInstallations: 1)
        _ = try makeImport(pack, storage: storage)
        // Content added after installation, beside and inside.
        let extra = target.appendingPathComponent("AddedLater.bin")
        try Data("keep me".utf8).write(to: extra)
        let store = CustomizationStore(storage: storage, device: "original-device", resolver: { _ in poster })
        let remaining = try await store.revertWallpaper(pack.id)
        XCTAssertEqual(remaining.map(\.id), [pack.id], "Undo deleted the imported pack")
        XCTAssertEqual(remaining.first?.installState, .notStarted)
        XCTAssertEqual(try Data(contentsOf: extra), Data("keep me".utf8),
                       "Undo deleted content added after installation")
        XCTAssertFalse(fm.fileExists(atPath: target.appendingPathComponent("sub/deep/Wallpaper.bin").path),
                       "Undo kept the tracked installation")
        XCTAssertFalse(fm.fileExists(atPath: target.appendingPathComponent("sub").path),
                       "Undo left an empty ancestor directory behind")
    }

    func testReimportedSameUUIDAdoptsArchivedInstallation() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent("GX-WallpaperReimport-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let storage = root.appendingPathComponent("Storage")
        let poster = root.appendingPathComponent("FakePosterBoard")
        let relative = providerRelative()
        let target = poster.appendingPathComponent(relative)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try Data("installed".utf8).write(to: target.appendingPathComponent("Wallpaper.bin"))
        let entry = WallpaperInstallation(relative: relative, files: try CustomizationFiles.tree(target),
                                          committed: true)
        let id = UUID()
        let archived = WallpaperPack(id: id, name: "Archived", descriptors: [], installations: [entry],
                                     installedDevice: "original-device", applyPhase: "applied",
                                     expectedInstallations: 1)
        // Archived record from the deleted import, plus a fresh
        // same-UUID reimport with no installation state of its own.
        let recordData = try PropertyListEncoder().encode(archived)
        try CustomizationFiles.saveVerified([recordData], to: recordsURL(id, storage: storage))
        let fresh = WallpaperPack(id: id, name: "Reimported", descriptors: [])
        _ = try makeImport(fresh, storage: storage)
        let store = CustomizationStore(storage: storage, device: "original-device", resolver: { _ in poster })
        let listed = try await store.applyWallpaper(id)
        XCTAssertEqual(listed.first?.installState, .applied,
                       "Reimport did not adopt the archived applied state")
        XCTAssertEqual(listed.first?.installations.count, 1,
                       "Reimport planned a second installation beside the tracked one")
    }

    func testDeletedImportHistoryStaysManageable() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent("GX-WallpaperHistory-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let storage = root.appendingPathComponent("Storage")
        let poster = root.appendingPathComponent("FakePosterBoard")
        let relative = providerRelative()
        let target = poster.appendingPathComponent(relative)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try Data("installed".utf8).write(to: target.appendingPathComponent("Wallpaper.bin"))
        let entry = WallpaperInstallation(relative: relative, files: try CustomizationFiles.tree(target),
                                          committed: true)
        let pack = WallpaperPack(id: UUID(), name: "History", descriptors: [], installations: [entry],
                                 installedDevice: "original-device", applyPhase: "applied",
                                 expectedInstallations: 1)
        _ = try makeImport(pack, storage: storage)
        let store = CustomizationStore(storage: storage, device: "original-device", resolver: { _ in poster })
        try await store.deleteImportedWallpaper(pack.id)
        let history = try await store.installationHistory()
        XCTAssertEqual(history.map(\.id), [pack.id], "Deleted import's record vanished from history")
        XCTAssertEqual(history.first?.installState, .applied)
        // The record cannot be deleted while it tracks an installation.
        do {
            try await store.deleteInstallationHistory(pack.id)
            XCTFail("History record deleted while still tracking an installation")
        } catch {}
        XCTAssertTrue(fm.fileExists(atPath: recordsURL(pack.id, storage: storage).path))
        let report = try await store.verifyWallpaper(pack.id)
        XCTAssertEqual(report.verified, 1, "History record could not be verified")
        _ = try await store.revertWallpaper(pack.id)
        XCTAssertFalse(fm.fileExists(atPath: target.path), "History undo kept the installation")
        let after = try await store.installationHistory()
        XCTAssertTrue(after.isEmpty, "Undone history record was not cleared")
    }
}
