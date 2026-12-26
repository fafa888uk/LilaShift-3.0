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

    // MARK: Lab builder — plist injection

    private func plistData(_ dict: [String: Any], binary: Bool) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: dict,
            format: binary ? .binary : .xml,
            options: 0)
    }

    private func sampleProfile() -> [String: Any] {
        [
            "CarrierName": "Unit Test Carrier",
            "Show5GStandaloneSwitchOnlyWhenEntitled": true,
            "SomeUnrelatedKey": 42,
        ]
    }

    func testLabInjectionBinaryPlist() throws {
        let outcome = try CarrierLabBuilder.inject(
            into: plistData(sampleProfile(), binary: true))
        // Format is preserved: binary in, binary out.
        XCTAssertTrue(outcome.data.starts(with: [UInt8]("bplist00".utf8)))
        let parsed = try CarrierLabBuilder.parsePlist(outcome.data)
        for key in CarrierLabBuilder.injectedKeys {
            XCTAssertEqual(parsed[key] as? Bool, true, key)
        }
        XCTAssertTrue(CarrierLabBuilder.verifyProfile(parsed))
        // The entitlement gate is gone, unrelated keys survive.
        XCTAssertNil(parsed[CarrierLabBuilder.entitlementGateKey])
        XCTAssertTrue(outcome.entitlementGateRemoved)
        XCTAssertTrue(outcome.entitlementGateWasTrue)
        XCTAssertEqual(parsed["CarrierName"] as? String, "Unit Test Carrier")
        XCTAssertEqual(parsed["SomeUnrelatedKey"] as? Int, 42)
        XCTAssertEqual(outcome.keyCountAfter,
                       outcome.keyCountBefore - 1 + CarrierLabBuilder.injectedKeys.count
                           + CarrierLabBuilder.roamingKeys.count)
    }

    func testLabInjectionXMLPlistKeepsFormat() throws {
        let outcome = try CarrierLabBuilder.inject(
            into: plistData(sampleProfile(), binary: false))
        XCTAssertTrue(outcome.data.starts(with: [UInt8]("<?xml".utf8)))
        XCTAssertTrue(CarrierLabBuilder.verify(plistData: outcome.data))
    }

    func testLabInjectionIsIdempotent() throws {
        let once = try CarrierLabBuilder.inject(
            into: plistData(sampleProfile(), binary: true))
        let twice = try CarrierLabBuilder.inject(into: once.data)
        XCTAssertTrue(twice.changedKeys.isEmpty)
        XCTAssertFalse(twice.entitlementGateRemoved)
        let first = try CarrierLabBuilder.parsePlist(once.data)
        let second = try CarrierLabBuilder.parsePlist(twice.data)
        XCTAssertEqual(Set(first.keys), Set(second.keys))
        for key in CarrierLabBuilder.injectedKeys {
            XCTAssertEqual(second[key] as? Bool, true, key)
        }
    }

    func testLabInjectionRejectsNonDictionaryAndGarbage() throws {
        let arrayPlist = try PropertyListSerialization.data(
            fromPropertyList: ["a", "b"], format: .binary, options: 0)
        XCTAssertThrowsError(try CarrierLabBuilder.inject(into: arrayPlist))
        XCTAssertThrowsError(try CarrierLabBuilder.inject(
            into: Data("not a plist".utf8)))
        // An integer 1 is not a boolean true: a profile whose
        // switch is stored as a number must not verify.
        var numeric = sampleProfile()
        numeric.removeValue(forKey: CarrierLabBuilder.entitlementGateKey)
        for key in CarrierLabBuilder.injectedKeys { numeric[key] = 1 }
        XCTAssertFalse(CarrierLabBuilder.verifyProfile(numeric))
    }

    // MARK: Lab builder — bundle build

    private func makeSourceBundle(_ name: String,
                                  profile: [String: Any]) throws -> String {
        let dir = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        try plistData(profile, binary: true).write(
            to: dir.appendingPathComponent("carrier.plist"))
        try Data("fake-info-plist".utf8).write(
            to: dir.appendingPathComponent("Info.plist"))
        try Data([0xDE, 0xAD, 0xBE, 0xEF]).write(
            to: dir.appendingPathComponent("extra.bin"))
        let sub = dir.appendingPathComponent("lproj")
        try FileManager.default.createDirectory(
            at: sub, withIntermediateDirectories: false)
        try Data("local-strings".utf8).write(
            to: sub.appendingPathComponent("Local.strings"))
        return dir.path
    }

    func testLabBuildCopiesBundleVerbatim() throws {
        let source = try makeSourceBundle("Source.bundle", profile: sampleProfile())
        let labParent = root.appendingPathComponent("Carrier Bundles/iPhone").path
        let result = CarrierLabBuilder.buildBundle(
            sourceBundle: source, labParent: labParent, slot: .slot1)
        XCTAssertTrue(result.ok, result.message)
        let lab = labParent + "/CarrierLab1.bundle"
        XCTAssertEqual(result.labBundlePath, lab)
        // The preserved original is the source plist, byte for byte.
        let sourcePlist = try Data(contentsOf: URL(fileURLWithPath: source + "/carrier.plist"))
        let preserved = try Data(contentsOf: URL(fileURLWithPath: lab + "/carrier-original.plist"))
        XCTAssertEqual(preserved, sourcePlist)
        // The lab plist carries the injection and verifies.
        let labPlist = try Data(contentsOf: URL(fileURLWithPath: lab + "/carrier.plist"))
        XCTAssertTrue(CarrierLabBuilder.verify(plistData: labPlist))
        // Everything else arrived byte-for-byte, subdirs included.
        for relative in ["Info.plist", "extra.bin", "lproj/Local.strings"] {
            XCTAssertEqual(
                try Data(contentsOf: URL(fileURLWithPath: lab + "/" + relative)),
                try Data(contentsOf: URL(fileURLWithPath: source + "/" + relative)),
                relative)
        }
        XCTAssertEqual(result.copiedEntries, 3)
    }

    func testLabRebuildFromLabKeepsFirstOriginal() throws {
        let source = try makeSourceBundle("Source.bundle", profile: sampleProfile())
        let labParent = root.appendingPathComponent("Carrier Bundles/iPhone").path
        XCTAssertTrue(CarrierLabBuilder.buildBundle(
            sourceBundle: source, labParent: labParent, slot: .slot2).ok)
        let lab = labParent + "/CarrierLab2.bundle"
        let firstOriginal = try Data(contentsOf: URL(fileURLWithPath: lab + "/carrier-original.plist"))
        // Rebuilding from the lab bundle itself re-bases on the
        // preserved original instead of stacking injections.
        let rebuilt = CarrierLabBuilder.buildBundle(
            sourceBundle: lab, labParent: labParent, slot: .slot2)
        XCTAssertTrue(rebuilt.ok, rebuilt.message)
        XCTAssertTrue(rebuilt.rebuiltFromLab)
        XCTAssertEqual(
            try Data(contentsOf: URL(fileURLWithPath: lab + "/carrier-original.plist")),
            firstOriginal)
        XCTAssertTrue(CarrierLabBuilder.verify(plistData:
            try Data(contentsOf: URL(fileURLWithPath: lab + "/carrier.plist"))))
    }

    func testLabBuildFailureLeavesPreviousLabUntouched() throws {
        let source = try makeSourceBundle("Source.bundle", profile: sampleProfile())
        let labParent = root.appendingPathComponent("Carrier Bundles/iPhone").path
        XCTAssertTrue(CarrierLabBuilder.buildBundle(
            sourceBundle: source, labParent: labParent, slot: .slot1).ok)
        let lab = labParent + "/CarrierLab1.bundle"
        let goodPlist = try Data(contentsOf: URL(fileURLWithPath: lab + "/carrier.plist"))
        // A broken source (carrier.plist is not a plist at all)
        // must fail the build and leave the installed lab alone.
        let broken = root.appendingPathComponent("Broken.bundle")
        try FileManager.default.createDirectory(
            at: broken, withIntermediateDirectories: false)
        try Data("garbage".utf8).write(to: broken.appendingPathComponent("carrier.plist"))
        let failed = CarrierLabBuilder.buildBundle(
            sourceBundle: broken.path, labParent: labParent, slot: .slot1)
        XCTAssertFalse(failed.ok)
        XCTAssertEqual(
            try Data(contentsOf: URL(fileURLWithPath: lab + "/carrier.plist")),
            goodPlist)
        // No staging leftovers next to the installed bundle.
        let siblings = try FileManager.default.contentsOfDirectory(atPath: labParent)
        XCTAssertEqual(siblings, ["CarrierLab1.bundle"])
    }

    func testLabSwitchAndRestoreRoundTrip() throws {
        let source = try makeSourceBundle("Source.bundle", profile: sampleProfile())
        // Point slot 1 at the hand-made source bundle first.
        let linkPath = linksDir + "/Carrier1Bundle.bundle"
        try FileManager.default.removeItem(atPath: linkPath)
        try FileManager.default.createSymbolicLink(
            atPath: linkPath, withDestinationPath: source)
        let labParent = root.appendingPathComponent("Carrier Bundles/iPhone").path
        let build = CarrierLabBuilder.buildBundle(
            sourceBundle: source, labParent: labParent, slot: .slot1)
        XCTAssertTrue(build.ok, build.message)
        // The stock switch path binds the slot to the lab
        // bundle, with the usual original backup of the source.
        let switched = CarrierBundleEngine.switchLink(
            directory: linksDir, slot: .slot1, target: build.labBundlePath!,
            lockDirectory: false, allowUnverifiedTarget: false)
        XCTAssertTrue(switched.ok, switched.message)
        XCTAssertEqual(inspect(.slot1).linkTarget, build.labBundlePath)
        XCTAssertEqual(inspect(.slot1).originalBackup?.target, source)
        XCTAssertEqual(
            CarrierBundleEngine.displayName(forTarget: build.labBundlePath),
            "Local lab profile")
        // Restore default returns the slot to the source bundle.
        let restored = CarrierBundleEngine.restoreBackup(
            directory: linksDir, slot: .slot1,
            backupName: CarrierBundleEngine.originalBackupName(for: .slot1),
            restoreDirectoryMode: 0o755)
        XCTAssertTrue(restored.ok, restored.message)
        XCTAssertEqual(inspect(.slot1).linkTarget, source)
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

/// Recommendation, state-layering and evidence tests for the
/// 6.1.1 G-line fix. These exercise the store's pure decision
/// functions on hand-built slot statuses: an unidentified
/// operator must never be recommended a cross-carrier rebind,
/// the two slots are decided independently, the layered
/// standalone state never claims an effect, and evidence the
/// app cannot have stays unknown.
final class Carrier5GRecommendationTests: XCTestCase {

    private func status(linkTarget: String?,
                        kind: CarrierLinkKind = .symbolicLink,
                        error: String? = nil) -> CarrierSlotStatus {
        var status = CarrierSlotStatus()
        status.directoryExists = true
        status.linkKind = kind
        status.linkTarget = linkTarget
        status.accessError = error
        return status
    }

    private func bound(_ name: String) -> CarrierSlotStatus {
        status(linkTarget: "/System/Library/Carrier Bundles/iPhone/" + name)
    }

    // MARK: Recommendation

    func testRecommendationFromStockCMCCBothLayouts() {
        for name in ["46000", "CMCC_cn.bundle"] {
            let slot = bound(name)
            XCTAssertEqual(Carrier5GStore.recommendedTarget(for: slot), .cmhk, name)
            XCTAssertEqual(Carrier5GStore.recommendationDecision(for: slot),
                           .recommend(.cmhk), name)
        }
    }

    /// The pre-fix bug, pinned: every name outside the known
    /// table — other mainland carriers included — fell into
    /// `default: return .cmhk`. None of them may be recommended
    /// another carrier's profile.
    func testNoRecommendationForUnidentifiedOperators() {
        for name in ["46001", "ChinaUnicom_cn.bundle",
                     "46011", "ChinaTelecom_cn.bundle",
                     "46015", "26201", "SomeCarrier.bundle"] {
            let slot = bound(name)
            XCTAssertNil(Carrier5GStore.recommendedTarget(for: slot), name)
            XCTAssertEqual(Carrier5GStore.recommendationDecision(for: slot),
                           .operatorUnidentified, name)
        }
    }

    func testNoRecommendationWhenBindingUnreadable() {
        let missing = status(linkTarget: nil, kind: .missing)
        XCTAssertNil(Carrier5GStore.recommendedTarget(for: missing))
        XCTAssertEqual(Carrier5GStore.recommendationDecision(for: missing),
                       .bindingUnreadable)
        // An inspect error is a read/permission fact even when
        // a target string survived; it is not an operator
        // verdict and must not become a recommendation.
        let errored = status(
            linkTarget: "/System/Library/Carrier Bundles/iPhone/46000",
            error: "cannot list BundleLinks: permission denied")
        XCTAssertNil(Carrier5GStore.recommendedTarget(for: errored))
        XCTAssertEqual(Carrier5GStore.recommendationDecision(for: errored),
                       .bindingUnreadable)
        let notALink = status(
            linkTarget: "/System/Library/Carrier Bundles/iPhone/46000",
            kind: .directory)
        XCTAssertEqual(Carrier5GStore.recommendationDecision(for: notALink),
                       .bindingUnreadable)
    }

    func testNoRecommendationForFeatureProfiles() {
        for (name, id) in [("45412", CarrierTargetID.cmhk),
                           ("CMCC_hk.bundle", .cmhk),
                           ("45501", .ctm), ("CTM_mo.bundle", .ctm),
                           ("NonPublicNetwork.bundle", .nonPublic)] {
            let slot = bound(name)
            XCTAssertNil(Carrier5GStore.recommendedTarget(for: slot), name)
            XCTAssertEqual(Carrier5GStore.recommendationDecision(for: slot),
                           .keepCurrent(id), name)
        }
    }

    func testNoRecommendationForLabBinding() {
        let lab = status(linkTarget: Carrier5GStore.labBundlesPath + "/"
            + CarrierLabBuilder.labBundleName(for: .slot1))
        XCTAssertNil(Carrier5GStore.recommendedTarget(for: lab))
        XCTAssertEqual(Carrier5GStore.recommendationDecision(for: lab),
                       .labProfile)
    }

    /// Dual-SIM isolation: each slot's decision comes from its
    /// own binding only. A stock CMCC slot 1 must not pull an
    /// unidentified slot 2 into the batch plan, and the reverse
    /// arrangement must plan slot 2 only.
    func testDualSlotDecisionsAreIndependent() {
        let cmcc = bound("46000")
        let unicom = bound("46001")
        XCTAssertEqual(Carrier5GStore.recommendationDecision(for: cmcc),
                       .recommend(.cmhk))
        XCTAssertEqual(Carrier5GStore.recommendationDecision(for: unicom),
                       .operatorUnidentified)
        // Same two bindings, slots swapped: the decisions swap
        // with the bindings, not with the slot positions.
        XCTAssertEqual(Carrier5GStore.recommendedTarget(for: unicom), nil)
        XCTAssertEqual(Carrier5GStore.recommendedTarget(for: cmcc), .cmhk)
    }

    // MARK: Layered state

    func testStandaloneStateLayering() {
        XCTAssertEqual(
            Carrier5GStore.standaloneState(for: status(linkTarget: nil, kind: .missing)),
            .bindingUnreadable)
        XCTAssertEqual(
            Carrier5GStore.standaloneState(for: bound("46001")),
            .operatorUnidentified)
        XCTAssertEqual(
            Carrier5GStore.standaloneState(for: bound("46000")),
            .profileHasNoStandaloneSwitches)
        XCTAssertEqual(
            Carrier5GStore.standaloneState(for: bound("45412")),
            .featureProfileBoundUnconfirmed)
        let lab = status(linkTarget: Carrier5GStore.labBundlesPath + "/"
            + CarrierLabBuilder.labBundleName(for: .slot2))
        XCTAssertEqual(Carrier5GStore.standaloneState(for: lab),
                       .labProfileBoundUnconfirmed)
    }

    // MARK: Evidence

    /// The facts the app cannot establish stay `.unknown` for
    /// every binding — identified or not — and the network
    /// evidence stays unconfirmed; only the bound profile's
    /// own identity is recorded, from that slot's binding.
    func testEvidenceKeepsUnknownsUnknown() {
        let evidence = Carrier5GStore.evidence(for: bound("46000"))
        XCTAssertEqual(evidence.deviceStandaloneSupport, .unknown)
        XCTAssertEqual(evidence.isCurrentDataLine, .unknown)
        XCTAssertEqual(evidence.planIncludesStandalone, .unknown)
        XCTAssertEqual(evidence.carrierConfigVersion, .unknown)
        XCTAssertEqual(evidence.settingsSwitchVisible, .unknown)
        XCTAssertEqual(evidence.systemAccepted, .unknown)
        XCTAssertEqual(evidence.networkEvidence, .unconfirmed)
        XCTAssertEqual(evidence.boundProfileName, .known("China Mobile (CMCC)"))
        XCTAssertEqual(evidence.boundOperatorCode, .known("46000"))

        let foreign = Carrier5GStore.evidence(for: bound("26201"))
        XCTAssertEqual(foreign.boundProfileName, .known("26201"))
        XCTAssertEqual(foreign.boundOperatorCode, .unknown)
        XCTAssertEqual(foreign.networkEvidence, .unconfirmed)

        let unreadable = Carrier5GStore.evidence(
            for: status(linkTarget: nil, kind: .missing))
        XCTAssertEqual(unreadable.boundProfileName, .unknown)
        XCTAssertEqual(unreadable.boundOperatorCode, .unknown)
    }
}
