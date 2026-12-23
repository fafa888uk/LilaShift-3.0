// SPDX-License-Identifier: GPL-3.0-only
// Tests for Fun Tools pure logic: duplicate grouping/deletion
// guard, Wi-Fi HTTP parsing, switch catalog and home wiring.
// Device paths (hotd0g container/cache/migration writes) are
// not exercised here and stay unverified until a real-device pass.
import Foundation
import XCTest
@testable import GestaltX

final class FunToolsTests: XCTestCase {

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
        let section = AuroraHomeCore.sections.first { $0.id == "experimental" }
        XCTAssertEqual(section?.entryIDs, ["page.funCameraPro", "page.funMetalHUD", "page.funClockFreeze"])
        // The 58000062 regrouping folded the health section
        // into the device section; battery power sits there.
        XCTAssertTrue(AuroraHomeCore.sections.first { $0.id == "device" }?.entryIDs
            .contains("page.batteryPower") == true)
        for id in section?.entryIDs ?? [] {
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
        let system = AuroraHomeCore.sections.first { $0.id == "system" }
        XCTAssertTrue(system?.entryIDs.contains("page.systemAdjust") ?? false)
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
