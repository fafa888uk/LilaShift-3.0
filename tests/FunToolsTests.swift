// SPDX-License-Identifier: GPL-3.0-only
// Tests for Fun Tools pure logic: duplicate grouping/deletion
// guard, Wi-Fi HTTP parsing, switch catalog and home wiring.
// Device paths (hotd0g container/cache/migration writes) are
// not exercised here and stay unverified until a real-device pass.
import Foundation
import XCTest
@testable import GestaltX

final class FunToolsTests: XCTestCase {
    func testSpringBoardReadPlanCoalescesAndRequiresEveryVisibleDependency() throws {
        let a = SBTweak(key: "A", domain: .camera, group: "group", titleKey: "a", detailKey: "a",
                        companionDomains: [.accessibility])
        let b = SBTweak(key: "B", domain: .camera, group: "group", titleKey: "b", detailKey: "b")
        var reads: [PlistDomain] = []
        var indices = [Int]()
        let values = try SpringBoardReadPlan.snapshot([a, b], includeSpringboard: false) { domain in
            reads.append(domain)
            return ["A": domain == .camera, "B": true]
        } progress: { step, _ in indices.append(step) }
        XCTAssertEqual(Set(reads), [.camera, .accessibility])
        XCTAssertEqual(indices, [0, 1])
        XCTAssertEqual(values, ["A": false, "B": true])
        XCTAssertThrowsError(try SpringBoardReadPlan.snapshot([a, b], includeSpringboard: false,
            read: { domain in
                if domain == .accessibility { throw CocoaError(.fileReadUnknown) }
                return ["A": true, "B": false]
            }, progress: { _, _ in }))
        XCTAssertFalse(SpringBoardReadPlan.displayed.contains(where: \.internalOnly))
    }


    private var savedLanguage: String?

    override func setUp() {
        super.setUp()
        // The container problem-note assertions check the
        // Simplified Chinese copy; CI runners default to
        // English, so pin zh-Hans (same pattern as
        // BeautifyCenterTests / HealthCenterTests).
        savedLanguage = UserDefaults.standard.string(forKey: LilaLanguage.storageKey)
        UserDefaults.standard.set("zh-Hans", forKey: LilaLanguage.storageKey)
    }

    override func tearDown() {
        if let savedLanguage {
            UserDefaults.standard.set(savedLanguage, forKey: LilaLanguage.storageKey)
        } else {
            UserDefaults.standard.removeObject(forKey: LilaLanguage.storageKey)
        }
        super.tearDown()
    }
    private func tempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("FunToolsTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testDuplicatesGroupByHashAndKeepOneCopy() throws {
        let root = try tempDirectory()
        let payload = Data(repeating: 0x42, count: 2048)
        for name in ["a.bin", "b.bin", "c.bin"] {
            try payload.write(to: root.appendingPathComponent(name))
        }
        try Data(repeating: 0x43, count: 2048)
            .write(to: root.appendingPathComponent("different.bin"))
        let groups = try FunDuplicates.scan(root: root)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.paths.count, 3)
        XCTAssertEqual(groups.first?.reclaimable, 4096)

        // Deleting every copy is refused.
        let all = groups[0].paths
        let refused = FunDuplicates.delete(paths: all, groups: groups, root: root)
        XCTAssertEqual(refused.deleted, 0)
        XCTAssertEqual(refused.failed.count, 3)

        // Deleting extras keeps the survivor.
        let report = FunDuplicates.delete(
            paths: Array(all.dropFirst()), groups: groups, root: root)
        XCTAssertEqual(report.deleted, 2)
        XCTAssertEqual(report.freedBytes, 4096)
        XCTAssertTrue(FileManager.default.fileExists(atPath: all[0]))
    }

    func testWiFiHTTPParseWaitsForFullBody() {
        let head = "POST /123456/upload HTTP/1.1\r\nContent-Length: 5\r\n\r\nhel"
        XCTAssertNil(FunWiFiServer.parse(Data(head.utf8)))
        let full = head + "lo"
        let request = FunWiFiServer.parse(Data(full.utf8))
        XCTAssertEqual(request?.method, "POST")
        XCTAssertEqual(request?.path, "/123456/upload")
        XCTAssertEqual(request?.body, Data("hello".utf8))
    }

    func testSwitchCatalogKeysAndDomains() {
        XCTAssertTrue(FunSwitches.camera.contains {
            $0.key == "CAMUserPreferenceEnableHistogram" && $0.domain == .camera
        })
        XCTAssertEqual(FunSwitches.metal.key, "MetalForceHudEnabled")
        XCTAssertEqual(FunSwitches.metal.domain, .globalPreferences)
        XCTAssertEqual(FunSwitches.clockFreeze.key, "SBDisableClockIconSecondsHand")
        // Every switch key exists in the existing SBCatalog.
        let catalogKeys = Set(SBCatalog.tweaks.map(\.key))
        for item in FunSwitches.camera + [FunSwitches.metal, FunSwitches.clockFreeze] {
            XCTAssertTrue(catalogKeys.contains(item.key), item.key)
        }
    }

    func testCameraAdjustCatalogComplete() {
        // Screenshot camera items: all 13 live switches present,
        // every key catalogued in SBCatalog, all in camera domain.
        XCTAssertEqual(FunSwitches.camera.count, 13)
        let catalogKeys = Set(SBCatalog.tweaks.map(\.key))
        for item in FunSwitches.camera {
            XCTAssertEqual(item.domain, .camera, item.key)
            XCTAssertTrue(catalogKeys.contains(item.key), item.key)
        }
        for key in ["CAMUserPreferenceAlwaysShowFrontPIPIndicator",
                    "CAMUserPreferenceStarburstMitigation",
                    "CAMUserPreferenceProvenanceCaptureEnabled",
                    "CAMUserPreferenceSolCamShowOrientationOverlay"] {
            XCTAssertTrue(FunSwitches.camera.contains { $0.key == key }, key)
        }
    }

    func testHomeNewFeaturesResolve() {
        // The fun tools lead the Tools directory's experimental
        // group (the Home experimental section was retired by the
        // 2027-01-01 layout ruling).
        let entries = Array(LilaToolGroup.experimental.orderedIDs.prefix(3))
        XCTAssertEqual(entries, ["page.funCameraPro", "page.funMetalHUD", "page.funClockFreeze"])
        // Battery power sits in the directory's device group.
        XCTAssertTrue(LilaToolGroup.device.orderedIDs.contains("page.batteryPower"))
        for id in entries {
            let feature = LilaFeatureRegistry.feature(id: id)
            XCTAssertNotNil(feature, id)
            XCTAssertNotNil(feature?.auroraDestination, id)
            XCTAssertEqual(feature?.category, .home, id)
        }
    }

    func testCameraFailedSaveOrReadBackKeepsLastConfirmedValue() throws {
        enum Failed: Error { case save, read }
        let item = try XCTUnwrap(FunSwitches.camera.first)
        var last = false
        func apply(_ on: Bool, _ commit: () throws -> [String: Any]) throws {
            last = try FunSwitches.confirmedValue(item, on: on, commit: commit)
        }
        XCTAssertThrowsError(try apply(true) { throw Failed.save })
        XCTAssertThrowsError(try apply(true) { [:] })
        XCTAssertFalse(last)
        let enabled = Dictionary(uniqueKeysWithValues: ([item.key] + item.companionKeys).map { ($0, true as Any) })
        try apply(true) { enabled }
        XCTAssertThrowsError(try apply(false) { throw Failed.read })
        XCTAssertThrowsError(try apply(false) { enabled })
        XCTAssertTrue(last)
        try apply(false) { [:] }
        XCTAssertFalse(last)
    }

    func testSystemAdjustRestoreKeyScopeExcludesOtherToolsAndDomains() {
        let items = SystemAdjustCatalog.liveSwitches
        let global = FunSwitches.keys(for: items, in: .globalPreferences)
        XCTAssertFalse(global.contains(FunSwitches.metal.key))
        XCTAssertTrue(global.contains(FunSwitches.clockFreeze.key))
        XCTAssertFalse(global.contains("ReduceMotionEnabled"))
        XCTAssertEqual(FunSwitches.keys(for: items, in: .accessibility), ["ReduceMotionEnabled"])
        XCTAssertTrue(FunSwitches.keys(for: items, in: .camera).isEmpty)
        var item = FunSwitches.metal
        item.companionKeys = ["other"]
        XCTAssertEqual(FunSwitches.keys(for: [item], in: item.domain), [item.key, "other"])
    }

    func testSystemAdjustPreflightsEveryDomainAndIgnoresUnrelatedBackups() throws {
        let hud = FunSwitches.metal.key
        let clock = FunSwitches.clockFreeze.key
        XCTAssertTrue(try SystemAdjustCatalog.restoreTargets { _, _ in [hud] }.isEmpty)
        let plan = try SystemAdjustCatalog.restoreTargets { _, _ in [hud, clock] }
        XCTAssertEqual(plan.count, 1)
        XCTAssertEqual(plan.first?.domain, .globalPreferences)
        XCTAssertEqual(plan.first?.keys, [clock])
        var visited: [PlistDomain] = []
        XCTAssertThrowsError(try SystemAdjustCatalog.restoreTargets { domain, keys in
            visited.append(domain)
            if visited.count == 2 { throw CocoaError(.fileReadCorruptFile) }
            return keys
        })
        XCTAssertEqual(visited, SystemAdjustCatalog.liveDomains)
    }

    func testSystemAdjustCatalogHonesty() {
        // Live switches use known writable domains only; the
        // springboard domain (not writable on iOS 27) never appears.
        for item in SystemAdjustCatalog.liveSwitches {
            XCTAssertNotEqual(item.domain, .springboard, item.key)
        }
        XCTAssertTrue(SystemAdjustCatalog.liveSwitches.contains {
            $0.key == "UIStatusBarShowBuildVersion" && $0.domain == .globalPreferences
        })
        XCTAssertTrue(SystemAdjustCatalog.liveSwitches.contains {
            $0.key == "ReduceMotionEnabled" && $0.domain == .accessibility
        })
        // Items without a real write path are removed, not shown
        // as disabled fake switches: only the three live switches
        // exist on this page.
        XCTAssertEqual(SystemAdjustCatalog.liveSwitches.count, 3)
        // Registry + home wiring resolve.
        let feature = LilaFeatureRegistry.feature(id: "page.systemAdjust")
        XCTAssertNotNil(feature)
        XCTAssertNotNil(feature?.auroraDestination)
        XCTAssertEqual(feature?.category, .home)
        // Filed in the Tools directory's display group since the
        // 2027-01-01 layout ruling retired the Home system section.
        XCTAssertTrue(LilaToolGroup.display.orderedIDs.contains("page.systemAdjust"))
    }

    func testCacheRootsAreAllowlisted() {
        XCTAssertEqual(FunCacheCleaner.cacheRoots, ["Library/Caches", "tmp"])
        XCTAssertEqual(FunMigration.roots,
                       ["Documents", "Library/Preferences",
                        "Library/Application Support"])
    }

    // MARK: Container inventory tally (60000010, fix 6)

    func testContainerInventoryTallyCountsUnplacedApps() {
        // Fake inventory: one placed app (our own), one app with
        // an identifier but no container, one uninstalled app,
        // and two malformed entries. Every installed, identified
        // entry must be accounted for — placed or counted as
        // skipped, never silently dropped.
        let root = "/private/var/mobile/Containers/Data/Application"
        let apps: [[String: Any]] = [
            ["identifier": "com.fafa.lilashift.aurora",
             "container": root + "/AAAA",
             "installed": NSNumber(value: true)],
            ["identifier": "com.example.unplaced",
             "installed": NSNumber(value: true)],
            ["identifier": "com.example.removed",
             "container": root + "/BBBB",
             "installed": NSNumber(value: false)],
            ["identifier": "", "container": root + "/CCCC"],
            ["name": "no identifier", "container": root + "/DDDD"],
        ]
        let tally = FunContainers.tallyInventory(
            apps, ownBundleID: "com.fafa.lilashift.aurora")
        XCTAssertEqual(tally.containers.map(\.bundleID),
                       ["com.fafa.lilashift.aurora"])
        XCTAssertEqual(tally.containers.first?.isOwn, true)
        XCTAssertEqual(tally.skippedNoContainer, 1)
    }

    func testContainerInventoryProblemNotes() {
        // Empty inventory: the note names the unbuilt database
        // instead of presenting an empty device.
        let empty = FunContainers.inventoryProblemNote(
            inventoryEmpty: true, skippedNoContainer: 0)
        XCTAssertTrue(empty?.contains("应用清单数据库未建立") == true,
                      empty ?? "nil")
        // Partial inventory: the note names the skip count.
        let partial = FunContainers.inventoryProblemNote(
            inventoryEmpty: false, skippedNoContainer: 3)
        XCTAssertTrue(partial?.contains("3 个应用未能定位容器") == true,
                      partial ?? "nil")
        // Complete inventory: no note.
        XCTAssertNil(FunContainers.inventoryProblemNote(
            inventoryEmpty: false, skippedNoContainer: 0))
    }
}

// MARK: - LS-AUDIT-0008: duplicate scan honesty (synthetic trees)
//
// The pre-fix scan stopped silently at the 20,000-entry budget
// and the page announced "no duplicates" for a partial walk.
// These tests pin the structured report: counts, failures,
// the limit flag, cancellation, staged hashing, the app-own
// backup exclusion and delete-time re-verification. All trees
// are synthetic; nothing here touches real user files.
final class FunDuplicateScanTests: XCTestCase {

    private func tempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("FunDuplicateScanTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func write(_ data: Data, _ name: String, in root: URL) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    func testZeroByteFilesAreSkippedNotGrouped() throws {
        let root = try tempDirectory()
        _ = try write(Data(), "empty-a.bin", in: root)
        _ = try write(Data(), "empty-b.bin", in: root)
        let report = try FunDuplicates.scanDetailed(root: root)
        XCTAssertTrue(report.groups.isEmpty)
        XCTAssertEqual(report.scannedFileCount, 0)
        XCTAssertEqual(report.skippedFileCount, 2)
        XCTAssertEqual(report.status, .completeNoDuplicates)
        XCTAssertEqual(report.trust, .confirmed)
    }

    func testSameNameDifferentContentVsDifferentNameSameContent() throws {
        let root = try tempDirectory()
        let payload = Data(repeating: 0x11, count: 4096)
        _ = try write(payload, "one/report.bin", in: root)
        _ = try write(payload, "two/copy.bin", in: root)
        // Same name and size, different content: not a duplicate.
        _ = try write(Data(repeating: 0x22, count: 4096), "one/other.bin", in: root)
        _ = try write(Data(repeating: 0x33, count: 4096), "two/other.bin", in: root)
        let report = try FunDuplicates.scanDetailed(root: root)
        XCTAssertEqual(report.groups.count, 1)
        XCTAssertEqual(report.groups.first?.paths.count, 2)
        XCTAssertEqual(report.scannedFileCount, 4)
        XCTAssertEqual(report.scannedByteCount, 4 * 4096)
        XCTAssertEqual(report.status, .completeWithDuplicates)
    }

    func testPartialDigestCollisionFallsBackToFullHash() throws {
        let root = try tempDirectory()
        // Same size, identical head and tail windows, different
        // middle: partial digests collide, full hashes must not.
        let head = Data(repeating: 0x41, count: 256 * 1024)
        let tail = Data(repeating: 0x42, count: 256 * 1024)
        let middleA = Data(repeating: 0x01, count: 64 * 1024)
        let middleB = Data(repeating: 0x02, count: 64 * 1024)
        let fileA = head + middleA + tail
        let fileB = head + middleB + tail
        XCTAssertEqual(fileA.count, fileB.count)
        let urlA = try write(fileA, "a.bin", in: root)
        let urlB = try write(fileB, "b.bin", in: root)
        let partialA = try FunDuplicates.partialDigest(ofFileAt: urlA.path, size: Int64(fileA.count))
        let partialB = try FunDuplicates.partialDigest(ofFileAt: urlB.path, size: Int64(fileB.count))
        XCTAssertEqual(partialA, partialB)
        XCTAssertNotEqual(try FunDuplicates.sha256(ofFileAt: urlA.path),
                          try FunDuplicates.sha256(ofFileAt: urlB.path))
        let report = try FunDuplicates.scanDetailed(root: root)
        XCTAssertTrue(report.groups.isEmpty)
        XCTAssertEqual(report.status, .completeNoDuplicates)
    }

    func testLargeDuplicateFileGroupedByFullHash() throws {
        let root = try tempDirectory()
        let payload = Data(repeating: 0x5A, count: 1_500_000)
        let urlA = try write(payload, "big-a.bin", in: root)
        _ = try write(payload, "big-b.bin", in: root)
        let report = try FunDuplicates.scanDetailed(root: root)
        XCTAssertEqual(report.groups.count, 1)
        XCTAssertEqual(report.groups.first?.sha256,
                       try FunDuplicates.sha256(ofFileAt: urlA.path))
        XCTAssertEqual(report.groups.first?.size, Int64(payload.count))
    }

    func testSymlinksAreSkipped() throws {
        let root = try tempDirectory()
        let payload = Data(repeating: 0x77, count: 1024)
        let target = try write(payload, "real.bin", in: root)
        _ = try write(payload, "copy.bin", in: root)
        let link = root.appendingPathComponent("link.bin")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let report = try FunDuplicates.scanDetailed(root: root)
        XCTAssertEqual(report.groups.count, 1)
        XCTAssertEqual(report.groups.first?.paths.count, 2)
        XCTAssertFalse(report.groups.first?.paths.contains(link.path) ?? true)
        XCTAssertGreaterThanOrEqual(report.skippedFileCount, 1)
    }

    func testUnreadableDirectoryCountsAsFailure() throws {
        let root = try tempDirectory()
        let sealed = root.appendingPathComponent("sealed")
        try FileManager.default.createDirectory(at: sealed, withIntermediateDirectories: true)
        _ = try write(Data(repeating: 0x09, count: 512), "hidden.bin", in: sealed)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o000], ofItemAtPath: sealed.path)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: sealed.path)
        }
        let report = try FunDuplicates.scanDetailed(root: root)
        guard report.failedFileCount > 0 else {
            throw XCTSkip("runner can read chmod-000 directories (privileged context)")
        }
        XCTAssertFalse(report.isComplete)
        XCTAssertEqual(report.status, .partialIncomplete)
        XCTAssertEqual(report.trust, .provisional)
    }

    func testFileLimitReportsIncompleteInsteadOfSilentStop() throws {
        let root = try tempDirectory()
        // One more candidate than the budget: the scan must say
        // it stopped at the limit, not present a partial walk as
        // a complete one.
        for index in 0...FunDuplicates.maxFiles {
            _ = try write(Data([UInt8(index % 251), UInt8((index / 251) % 251)]),
                          "f\(index).bin", in: root)
        }
        let report = try FunDuplicates.scanDetailed(root: root)
        XCTAssertTrue(report.hitFileLimit)
        XCTAssertEqual(report.scannedFileCount, FunDuplicates.maxFiles)
        XCTAssertFalse(report.isComplete)
        XCTAssertEqual(report.status, .limitReached)
    }

    func testCancelledScanReportsCancelled() throws {
        let root = try tempDirectory()
        for index in 0..<2_000 {
            _ = try write(Data(repeating: 0x21, count: 64), "c\(index).bin", in: root)
        }
        let control = FunDuplicateScanControl()
        control.cancel()
        let report = try FunDuplicates.scanDetailed(root: root, control: control)
        XCTAssertTrue(report.cancelled)
        XCTAssertEqual(report.status, .cancelled)
        XCTAssertFalse(report.isComplete)
    }

    func testRepeatedScansAreStable() throws {
        let root = try tempDirectory()
        let payload = Data(repeating: 0x64, count: 2048)
        _ = try write(payload, "a.bin", in: root)
        _ = try write(payload, "b.bin", in: root)
        _ = try write(Data(repeating: 0x65, count: 2048), "c.bin", in: root)
        let first = try FunDuplicates.scanDetailed(root: root)
        let second = try FunDuplicates.scanDetailed(root: root)
        XCTAssertEqual(first.groups.map(\.sha256), second.groups.map(\.sha256))
        XCTAssertEqual(first.scannedFileCount, second.scannedFileCount)
        XCTAssertEqual(first.failedFileCount, second.failedFileCount)
    }

    func testChangedSourceMarksStaleAndBlocksDeletion() throws {
        let root = try tempDirectory()
        let payload = Data(repeating: 0x30, count: 2048)
        let urlA = try write(payload, "a.bin", in: root)
        let urlB = try write(payload, "b.bin", in: root)
        let report = try FunDuplicates.scanDetailed(root: root)
        XCTAssertEqual(report.groups.count, 1)
        XCTAssertFalse(report.hasStaleEntries())
        // Same size, different content after the scan.
        try Data(repeating: 0x31, count: 2048).write(to: urlB)
        // Pin the rewritten file's modification date clearly past
        // the scan snapshot: on fast hardware the scan and the
        // rewrite can land inside the staleness check's 1 ms
        // tolerance, which made this assertion a timing race
        // (build #91, 2026-12-27). Content verification below is
        // hash-based and unaffected by the date.
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(10)],
            ofItemAtPath: urlB.path)
        XCTAssertTrue(report.hasStaleEntries())
        let group = report.groups[0]
        XCTAssertTrue(FunDuplicates.verifyForDeletion(path: urlA.path, group: group))
        XCTAssertFalse(FunDuplicates.verifyForDeletion(path: urlB.path, group: group))
        // Deletion refuses the changed file and keeps it.
        let deleteReport = FunDuplicates.delete(
            paths: [urlB.path], groups: report.groups, root: root)
        XCTAssertEqual(deleteReport.deleted, 0)
        XCTAssertEqual(deleteReport.failed, [urlB.path])
        XCTAssertTrue(FileManager.default.fileExists(atPath: urlB.path))
        // A vanished file is stale and unverifiable too.
        try FileManager.default.removeItem(at: urlA)
        XCTAssertTrue(report.hasStaleEntries())
        XCTAssertFalse(FunDuplicates.verifyForDeletion(path: urlA.path, group: group))
    }

    func testOwnBackupsDirectoryIsExcludedFromDocumentsScan() throws {
        // The exclusion is scoped: only the app's own Documents
        // root prunes the app's own backup directory.
        let documents = FunToolsPaths.documents
        XCTAssertEqual(FunDuplicates.excludedDirectoryPaths(forScannedRoot: documents),
                       [FunToolsPaths.backups.standardizedFileURL.path])
        let other = try tempDirectory()
        XCTAssertTrue(FunDuplicates.excludedDirectoryPaths(forScannedRoot: other).isEmpty)

        // Integration: identical files inside FunToolsBackups
        // never show up as duplicates of files in Documents.
        let backups = FunToolsPaths.backups
        try FunToolsPaths.ensure(backups)
        let marker = "FunDuplicateScanTests-" + UUID().uuidString
        let payload = Data(repeating: 0x4B, count: 1024)
        let backupCopy = backups.appendingPathComponent(marker + "-backup.bin")
        let docOriginal = documents.appendingPathComponent(marker + "-original.bin")
        let docCopy = documents.appendingPathComponent(marker + "-copy.bin")
        try payload.write(to: backupCopy)
        try payload.write(to: docOriginal)
        try payload.write(to: docCopy)
        defer {
            try? FileManager.default.removeItem(at: backupCopy)
            try? FileManager.default.removeItem(at: docOriginal)
            try? FileManager.default.removeItem(at: docCopy)
        }
        let report = try FunDuplicates.scanDetailed(root: documents)
        XCTAssertEqual(report.excludedDirectoryCount, 1)
        let markerGroups = report.groups.filter {
            $0.paths.contains { $0.contains(marker) }
        }
        XCTAssertEqual(markerGroups.count, 1)
        XCTAssertEqual(Set(markerGroups.first?.paths ?? []),
                       Set([docOriginal.path, docCopy.path]))
    }
}
