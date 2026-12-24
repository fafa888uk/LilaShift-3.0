// SPDX-License-Identifier: GPL-3.0-only
// Host tests for the Standalone 5G rebinding engine. The engine
// is directory-parameterised, so the whole state machine —
// backup, rebind, read-back, rollback, restore, lock probe and
// the permanent-original policy — runs here against temporary
// directories. Device paths (hotd0g grant, /System readability)
// are not exercised and stay unverified until a real-device pass.
import Foundation
import XCTest
@testable import GestaltX

final class Carrier5GEngineTests: XCTestCase {
    private var root: URL!
    private var linksDir: String!
    private var systemRoot: String!
    private var bundleA: String!  // 46000 / CMCC_cn layout
    private var bundleB: String!  // 45412
    private var bundleC: String!  // CTM_mo.bundle

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Carrier5G-\(UUID().uuidString)")
        let links = root.appendingPathComponent("BundleLinks")
        let sys = root.appendingPathComponent("iPhone")
        try FileManager.default.createDirectory(at: links, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sys, withIntermediateDirectories: true)
        linksDir = links.path
        systemRoot = sys.path
        bundleA = sys.appendingPathComponent("46000").path
        bundleB = sys.appendingPathComponent("45412").path
        bundleC = sys.appendingPathComponent("CTM_mo.bundle").path
        for path in [bundleA!, bundleB!, bundleC!] {
            try FileManager.default.createDirectory(
                atPath: path, withIntermediateDirectories: true)
        }
        try FileManager.default.createSymbolicLink(
            atPath: linksDir + "/Carrier1Bundle.bundle",
            withDestinationPath: bundleA)
        try FileManager.default.createSymbolicLink(
            atPath: linksDir + "/Carrier2Bundle.bundle",
            withDestinationPath: bundleA)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: linksDir)
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func inspect(_ slot: CarrierSlot) -> CarrierSlotStatus {
        CarrierBundleEngine.inspect(directory: linksDir, slot: slot)
    }

    private func switchSlot(_ slot: CarrierSlot, to target: String,
                            lock: Bool = false) -> CarrierOperationResult {
        CarrierBundleEngine.switchLink(
            directory: linksDir, slot: slot, target: target,
            lockDirectory: lock, allowUnverifiedTarget: false)
    }

    // MARK: Switch

    func testSwitchRebindsAndVerifies() {
        let result = switchSlot(.slot1, to: bundleB)
        XCTAssertTrue(result.ok, result.message)
        let status = inspect(.slot1)
        XCTAssertEqual(status.linkTarget, bundleB)
        XCTAssertEqual(status.backups.count, 1)
        XCTAssertEqual(status.backups.first?.target, bundleA)
        XCTAssertEqual(status.backups.first?.isOriginal, true)
    }

    func testOriginalBackupSurvivesSecondSwitch() {
        XCTAssertTrue(switchSlot(.slot1, to: bundleB).ok)
        XCTAssertTrue(switchSlot(.slot1, to: bundleC).ok)
        let status = inspect(.slot1)
        XCTAssertEqual(status.linkTarget, bundleC)
        XCTAssertEqual(status.backups.count, 2)
        XCTAssertEqual(status.originalBackup?.target, bundleA)
        XCTAssertEqual(status.originalBackup?.name,
                       CarrierBundleEngine.originalBackupName(for: .slot1))
    }

    func testSwitchToSameTargetIsRefused() {
        let result = switchSlot(.slot1, to: bundleA)
        XCTAssertFalse(result.ok)
        XCTAssertEqual(inspect(.slot1).backups.count, 0)
    }

    func testSwitchToMissingTargetIsRefused() {
        let result = switchSlot(.slot1, to: systemRoot + "/99999")
        XCTAssertFalse(result.ok)
        XCTAssertEqual(inspect(.slot1).linkTarget, bundleA)
        XCTAssertEqual(inspect(.slot1).backups.count, 0)
    }

    func testRefusesNonSymlink() throws {
        let linkPath = linksDir + "/Carrier1Bundle.bundle"
        try FileManager.default.removeItem(atPath: linkPath)
        try FileManager.default.createDirectory(
            atPath: linkPath, withIntermediateDirectories: false)
        let result = switchSlot(.slot1, to: bundleB)
        XCTAssertFalse(result.ok)
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: linkPath, isDirectory: &isDir))
        XCTAssertTrue(isDir.boolValue)
    }

    // MARK: Restore

    func testRestoreOriginal() {
        XCTAssertTrue(switchSlot(.slot1, to: bundleB).ok)
        XCTAssertTrue(switchSlot(.slot1, to: bundleC).ok)
        let original = CarrierBundleEngine.originalBackupName(for: .slot1)
        let result = CarrierBundleEngine.restoreBackup(
            directory: linksDir, slot: .slot1, backupName: original,
            restoreDirectoryMode: 0o755)
        XCTAssertTrue(result.ok, result.message)
        let status = inspect(.slot1)
        XCTAssertEqual(status.linkTarget, bundleA)
        // The configuration set aside by the restore (bundleC)
        // survives as a regular backup.
        XCTAssertTrue(status.backups.contains { $0.target == bundleC })
    }

    func testRestoreUnknownBackupIsRefused() {
        let result = CarrierBundleEngine.restoreBackup(
            directory: linksDir, slot: .slot1,
            backupName: "Carrier1Bundle.bundle.lilashift-nope.bak",
            restoreDirectoryMode: 0o755)
        XCTAssertFalse(result.ok)
        XCTAssertEqual(inspect(.slot1).linkTarget, bundleA)
    }

    // MARK: Lock

    func testLockProbeAndRoundTrip() {
        XCTAssertTrue(CarrierBundleEngine.probeDirectoryModeControl(directory: linksDir))
        let locked = CarrierBundleEngine.setLocked(
            directory: linksDir, slot: .slot1, locked: true)
        XCTAssertTrue(locked.ok, locked.message)
        XCTAssertEqual(inspect(.slot1).directoryMode, 0o555)
        XCTAssertTrue(inspect(.slot1).directoryLocked)
        // Switching while locked temporarily opens the directory
        // and leaves it locked afterwards.
        let switched = switchSlot(.slot1, to: bundleB, lock: true)
        XCTAssertTrue(switched.ok, switched.message)
        XCTAssertEqual(inspect(.slot1).directoryMode, 0o555)
        let unlocked = CarrierBundleEngine.setLocked(
            directory: linksDir, slot: .slot1, locked: false)
        XCTAssertTrue(unlocked.ok, unlocked.message)
        XCTAssertEqual(inspect(.slot1).directoryMode & 0o200, 0o200)
    }

    // MARK: Delete guards

    func testDeleteBackupGuards() {
        XCTAssertTrue(switchSlot(.slot1, to: bundleB).ok)
        XCTAssertTrue(switchSlot(.slot1, to: bundleC).ok)
        let status = inspect(.slot1)
        let original = CarrierBundleEngine.originalBackupName(for: .slot1)
        let refused = CarrierBundleEngine.deleteBackups(
            directory: linksDir, slot: .slot1, backupNames: [original])
        XCTAssertFalse(refused.ok)
        XCTAssertEqual(inspect(.slot1).backups.count, 2)
        let regular = status.backups.first { !$0.isOriginal }
        XCTAssertNotNil(regular)
        let deleted = CarrierBundleEngine.deleteBackups(
            directory: linksDir, slot: .slot1, backupNames: [regular!.name])
        XCTAssertTrue(deleted.ok, deleted.message)
        XCTAssertEqual(inspect(.slot1).backups.count, 1)
        // With the live link gone, backups are the only way back
        // and deletion is refused.
        try? FileManager.default.removeItem(
            atPath: linksDir + "/Carrier1Bundle.bundle")
        let refusedAgain = CarrierBundleEngine.deleteBackups(
            directory: linksDir, slot: .slot1, backupNames: [original])
        XCTAssertFalse(refusedAgain.ok)
    }

    // MARK: Candidate resolution

    func testCandidateResolution() throws {
        let cmcc = CarrierTargetID.cmcc.candidates(systemRoot: systemRoot)
        let resolved = CarrierBundleEngine.resolveTarget(candidates: cmcc)
        XCTAssertEqual(resolved?.path, bundleA)
        XCTAssertEqual(resolved?.verified, true)
        // Named-layout fallback: remove the numeric CMCC dir and
        // add the named one; resolution must find the named one.
        try FileManager.default.removeItem(atPath: bundleA)
        let named = systemRoot + "/CMCC_cn.bundle"
        try FileManager.default.createDirectory(
            atPath: named, withIntermediateDirectories: false)
        let resolvedNamed = CarrierBundleEngine.resolveTarget(candidates: cmcc)
        XCTAssertEqual(resolvedNamed?.path, named)
        XCTAssertEqual(resolvedNamed?.verified, true)
        // Genuinely absent targets resolve to nil when the
        // parent can be listed.
        let absent = CarrierBundleEngine.resolveTarget(
            candidates: [systemRoot + "/45501", systemRoot + "/CTM_xx.bundle"])
        XCTAssertNil(absent)
    }

    func testUnverifiedResolutionWhenParentUnreadable() throws {
        // Point the candidates under a regular file instead of a
        // directory: lstat fails with ENOTDIR and the parent
        // cannot be listed, so nothing can be confirmed and
        // resolution reports the first candidate unverified.
        // (A chmod-based unreadable directory would not work
        // when the test host runs as root.)
        let filePath = root.appendingPathComponent("not-a-directory").path
        FileManager.default.createFile(atPath: filePath, contents: Data())
        let candidates = CarrierTargetID.cmhk.candidates(systemRoot: filePath)
        let resolved = CarrierBundleEngine.resolveTarget(candidates: candidates)
        XCTAssertEqual(resolved?.path, candidates[0])
        XCTAssertEqual(resolved?.verified, false)
        // And a switch with such a target proceeds only when the
        // caller opted in; the default refuses before writing.
        let refused = CarrierBundleEngine.switchLink(
            directory: linksDir, slot: .slot1, target: candidates[0],
            lockDirectory: false, allowUnverifiedTarget: false)
        XCTAssertFalse(refused.ok)
        XCTAssertEqual(inspect(.slot1).linkTarget, bundleA)
    }

    // MARK: Slot isolation

    func testSlotIsolation() {
        XCTAssertTrue(switchSlot(.slot2, to: bundleB).ok)
        XCTAssertTrue(switchSlot(.slot2, to: bundleC).ok)
        let slot1 = inspect(.slot1)
        XCTAssertEqual(slot1.linkTarget, bundleA)
        XCTAssertEqual(slot1.backups.count, 0)
        let slot2 = inspect(.slot2)
        XCTAssertEqual(slot2.linkTarget, bundleC)
        XCTAssertEqual(slot2.backups.count, 2)
        XCTAssertEqual(slot2.originalBackup?.target, bundleA)
    }

    // MARK: Display table

    func testDisplayNameAndCodes() {
        XCTAssertEqual(
            CarrierBundleEngine.displayName(forTarget: "/x/45412"), "CMHK")
        XCTAssertEqual(
            CarrierBundleEngine.displayName(forTarget: "/x/CMCC_hk.bundle"), "CMHK")
        XCTAssertEqual(
            CarrierBundleEngine.displayName(forTarget: "/x/46011"),
            "China Telecom")
        XCTAssertEqual(
            CarrierBundleEngine.operatorCode(forTarget: "/x/CTM_mo.bundle"),
            "45501")
        XCTAssertNil(
            CarrierBundleEngine.operatorCode(forTarget: "/x/NonPublicNetwork.bundle"))
        XCTAssertEqual(
            CarrierBundleEngine.displayName(forTarget: nil), "Unknown")
    }
}
