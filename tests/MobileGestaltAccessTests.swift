// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

@MainActor
final class MobileGestaltAccessTests: XCTestCase {
    private func fixtureDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func fixturePlist(uuid: String = "F09E8921-47F0-44BF-A7DA-1190B7FEE845",
                              format: PropertyListSerialization.PropertyListFormat = .binary) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: [
            "CacheExtra": ["fixture": "value"], "CacheData": Data([0, 3, 7]), "CacheUUID": uuid
        ], format: format, options: 0)
    }

    func testAuthorizationSeparatesUnreportedEmptyAndUnrelatedAppGroups() throws {
        let target = try fixtureDirectory().appending(path: MobileGestaltAccess.cachePath)
        let cases: [([String]?, MobileGestaltAccess.Authorization)] = [
            (nil, .uncheckedBySystem), ([], .noGroups), (["group.example.fixture"], .missingSystemGroup)
        ]
        for (groups, expected) in cases {
            let access = MobileGestaltAccess.inspect(groups: groups, container: {
                XCTFail("A denied group must not be opened")
                return nil
            }, target: target)
            XCTAssertEqual(access.authorization, expected)
            XCTAssertFalse(access.canRead)
            XCTAssertFalse(access.canWrite)
        }
    }

    func testProvisionedGroupStillRequiresTheOSContainer() throws {
        let target = try fixtureDirectory().appending(path: MobileGestaltAccess.cachePath)
        let access = MobileGestaltAccess.inspect(groups: [MobileGestaltAccess.group], container: { nil }, target: target)
        XCTAssertEqual(access.authorization, .containerUnavailable)
        XCTAssertFalse(access.canRead)
        XCTAssertFalse(access.canWrite)
    }

    func testAuthorizedContainerReportsMissingFileThenAReadableRegularFile() throws {
        let root = try fixtureDirectory()
        let target = root.appending(path: MobileGestaltAccess.cachePath)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let missing = MobileGestaltAccess.inspect(groups: [MobileGestaltAccess.group], container: { root }, target: target)
        XCTAssertEqual(missing.authorization, .authorized)
        XCTAssertEqual(missing.cache, .missing)
        XCTAssertFalse(missing.canRead)
        try fixturePlist().write(to: target)
        let found = MobileGestaltAccess.inspect(groups: [MobileGestaltAccess.group], container: { root }, target: target)
        XCTAssertEqual(found.cache, .readable)
        XCTAssertTrue(found.canRead)
        XCTAssertTrue(found.canWrite)
    }

    func testForeignPathAndSymlinkCannotBecomeAuthorizedCacheFiles() throws {
        let root = try fixtureDirectory()
        let outside = try fixtureDirectory().appending(path: "outside.plist")
        try fixturePlist().write(to: outside)
        let target = root.appending(path: MobileGestaltAccess.cachePath)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: outside)
        for file in [outside, target] {
            let access = MobileGestaltAccess.inspect(groups: [MobileGestaltAccess.group], container: { root }, target: file)
            XCTAssertEqual(access.cache, .invalidPath)
            XCTAssertFalse(access.canRead)
            XCTAssertFalse(access.canWrite)
        }
    }

    func testACompletedReadSurvivesInterruptionAndAnInvalidPlistThenRecovers() async throws {
        let root = try fixtureDirectory()
        let device = root.appending(path: "fixture.plist")
        let original = try fixturePlist()
        try original.write(to: device)
        let gate = ReadGate()
        let store = GestaltFileStore(deviceURL: device, backupDirectory: root.appending(path: "Backups"),
                                     deviceID: "fixture", acquire: { try gate.acquire() }, release: { _ in },
                                     mayWriteDevice: { false }, mirrorsSystemVault: false)
        let model = GestaltManager(deviceStore: store, inspectMobileGestaltAccess: {
            MobileGestaltAccess(authorization: .authorized, cache: .readable, canWrite: false)
        })
        await model.connect()
        let readTime = try XCTUnwrap(model.lastLiveReadAt)
        XCTAssertEqual(model.snapshot?.data, original)
        XCTAssertNil(model.lastLiveReadError)
        XCTAssertFalse(model.canWriteCurrentDocument)

        gate.setInterrupted(true)
        await model.connect(showErrorAlert: false)
        XCTAssertEqual(model.lastLiveReadAt, readTime)
        XCTAssertEqual(model.snapshot?.data, original)
        XCTAssertEqual(model.lastLiveReadError, AL("MobileGestalt reading was interrupted."))
        XCTAssertFalse(model.isReading)
        XCTAssertFalse(model.isBusy)

        gate.setInterrupted(false)
        try Data("invalid fixture".utf8).write(to: device)
        await model.connect(showErrorAlert: false)
        XCTAssertNotNil(model.lastLiveReadError)
        XCTAssertEqual(model.lastLiveReadAt, readTime)
        XCTAssertEqual(model.snapshot?.data, original)
        XCTAssertFalse(model.isReading)
        XCTAssertFalse(model.isBusy)

        try original.write(to: device)
        await model.connect()
        XCTAssertNil(model.lastLiveReadError)
        XCTAssertEqual(model.snapshot?.data, original)
        XCTAssertEqual(model.snapshot?.source, .device)
        XCTAssertTrue(model.deviceAccessible)
    }

    func testDeniedAccessNeverInvokesTheStoreRead() async throws {
        let root = try fixtureDirectory()
        let store = GestaltFileStore(deviceURL: root.appending(path: "fixture.plist"),
                                     backupDirectory: root.appending(path: "Backups"), deviceID: "fixture",
                                     acquire: {
                                         XCTFail("A denied read must not request a store lease")
                                         return -1
                                     }, release: { _ in }, mirrorsSystemVault: false)
        let model = GestaltManager(deviceStore: store, inspectMobileGestaltAccess: {
            MobileGestaltAccess(authorization: .missingSystemGroup, cache: .unchecked, canWrite: false)
        })
        await model.connect(showErrorAlert: false)
        XCTAssertTrue(model.liveReadBlocked)
        XCTAssertNil(model.lastLiveReadAt)
        XCTAssertNotNil(model.lastLiveReadError)
        XCTAssertNil(model.snapshot)
        XCTAssertFalse(model.isReading)
    }

    func testOlderXMLBackupOpensLocallyButForeignCacheUUIDCannotOverwriteDevice() async throws {
        let root = try fixtureDirectory()
        let device = root.appending(path: "device.plist")
        let original = try fixturePlist()
        try original.write(to: device)
        let store = GestaltFileStore(deviceURL: device, backupDirectory: root.appending(path: "Backups"),
                                     deviceID: "fixture", acquire: { 0 }, release: { _ in },
                                     mirrorsSystemVault: false, writeData: { _, _ in
                                         XCTFail("A different cache generation must never reach the writer")
                                     })
        let live = try await store.loadDevice()
        let older = try fixturePlist(uuid: "6CB6A5FE-4372-49E9-9397-5F46DBF4550B", format: .xml)
        var imported = try await store.loadLocal(data: older, name: "older.plist")
        XCTAssertEqual(imported.source, .local)
        XCTAssertEqual(imported.data, older)
        imported.ownershipVerified = true
        do {
            _ = try await store.restoreVerifiedImport(imported, expected: live)
            XCTFail("A different cache generation must be refused")
        } catch let error as GestaltFailure {
            XCTAssertEqual(error.key, "This plist uses a different system cache layout and cannot be restored.")
        }
        XCTAssertEqual(try Data(contentsOf: device), original)
    }

    /// Lease group selection (P0-2, unified P1-2): the rule lives
    /// once in `GXEntitlementsReader` and both lease paths — the GX
    /// `acquirePath:` and the Tier C acquisition above — take their
    /// candidates from it. Usable groups pass through unchanged; an
    /// empty usable set falls back to the first signed group so the
    /// lease is attempted instead of hard-failing; with no signed
    /// group at all there is nothing to try.
    func testLeaseCandidateGroupsFallBackToFirstSignedGroup() {
        XCTAssertEqual(
            GXEntitlementsReader.leaseCandidates(
                usable: ["group.com.fafa.lilashift.aurora"],
                signed: ["group.com.fafa.lilashift.aurora", "systemgroup.com.apple.mobilegestaltcache"]),
            ["group.com.fafa.lilashift.aurora"],
            "Usable groups keep the existing selection")
        XCTAssertEqual(
            GXEntitlementsReader.leaseCandidates(
                usable: [],
                signed: ["group.com.fafa.lilashift.aurora", "systemgroup.com.apple.mobilegestaltcache"]),
            ["group.com.fafa.lilashift.aurora"],
            "No resolvable container must fall back to the first signed group")
        XCTAssertEqual(
            GXEntitlementsReader.leaseCandidates(usable: [], signed: []),
            [],
            "No signed group at all leaves no lease candidate")
    }

    /// Usable-candidate ordering (P2-1): the bundle's own group
    /// and the Aurora group keep their existing preference, and
    /// every remaining signed group follows in signature order —
    /// not alphabetical order.
    func testUsableCandidatesKeepSignatureOrder() {
        XCTAssertEqual(
            GXEntitlementsReader.usableCandidates(
                signed: ["group.zzz.last", "group.aaa.first",
                         "group.com.example.app", "group.com.fafa.lilashift.aurora",
                         "systemgroup.com.apple.shared"],
                bundleGroup: "group.com.example.app"),
            ["group.com.example.app", "group.com.fafa.lilashift.aurora",
             "group.zzz.last", "group.aaa.first"],
            "Own group first, Aurora second, the rest in signature order (zzz before aaa)")
        XCTAssertEqual(
            GXEntitlementsReader.usableCandidates(
                signed: ["group.b", "group.a"], bundleGroup: "group.not.signed"),
            ["group.b", "group.a"],
            "No preferred group signed: pure signature order, no alphabetical re-sort")
        XCTAssertEqual(
            GXEntitlementsReader.usableCandidates(signed: [], bundleGroup: "group.com.example.app"),
            [],
            "No signed groups leaves no candidates")
    }

    /// Source contract (P1-2): both runtime lease paths must draw
    /// their candidates from the shared reader entry — the GX
    /// `acquirePath:` must not iterate the usable set directly
    /// again, and the Swift acquisition must not re-implement the
    /// rule.
    func testLeaseCandidatesComeFromTheSharedReaderEntry() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let gx = try String(contentsOf: root.appendingPathComponent("GestaltX/GXCustomizationAccess.m"),
                            encoding: .utf8)
        XCTAssertTrue(gx.contains("GXEntitlementsReader.leaseCandidateGroups"),
                      "acquirePath: must iterate the shared lease candidates")
        let manager = try String(contentsOf: root.appendingPathComponent("GestaltX/GestaltManager.swift"),
                                 encoding: .utf8)
        XCTAssertTrue(manager.contains("GXEntitlementsReader.leaseCandidateGroups()"),
                      "The Tier C acquisition must use the shared lease candidates")
        XCTAssertFalse(manager.contains("static func leaseCandidateGroups"),
                       "The Swift copy of the rule must stay deleted")
    }

    private final class ReadGate: @unchecked Sendable {
        private let lock = NSLock()
        private var interrupted = false

        func setInterrupted(_ value: Bool) { lock.withLock { interrupted = value } }

        func acquire() throws -> Int64 {
            try lock.withLock {
                if interrupted { throw CancellationError() }
                return 0
            }
        }
    }
}

/// Guidance batch (2026-12-29): the presentation category for a
/// D-layer failure is derived from the same code + diagnostics +
/// key the copy mapping used, so the home banner's guidance can
/// never disagree with the reason the user is shown. These cases
/// pin the derivation over fabricated diagnostics — in
/// particular that the two transient states which used to be
/// reported as a missing Siri entitlement (hotd0g backoff,
/// bundle-ID mismatch) and the interrupted-swap leftover each
/// land in their own category.
final class LiveReadFailureCategoryTests: XCTestCase {
    private let parentKey = "Parent authorization is not in effect: the signing profile lacks the Siri entitlement or the VoiceShortcuts exception. Register the App ID with Siri and App Groups enabled, then sign again."
    private let raceKey = "The iOS 27.3 MobileGestalt cache race did not obtain access. Try reading again. If it keeps failing, this iOS build or signing may not support the new cache channel."
    private let cooldownKey = "Device reading is paused briefly: the system refused repeated attempts, so the access channel is cooling down. Wait for the countdown to finish, then read again."
    private let bundleKey = "The installed app's bundle ID does not match the bundle ID bound to the signing certificate, so the system refused the connection. This is not a missing Siri entitlement. Reinstall the matching package from the official install page, or sign again with the certificate's own bundle ID."
    private let swapKey = "The previous read was interrupted and left the access data in a swapped state, so this read stopped before touching it. Read again — the next attempt restores the leftover state first. If it keeps happening, restart LilaShift and try again."
    private let genericKey = "MobileGestalt access was denied. Check the OS version and App Group signing."

    private func category(_ code: GXMGTokenError,
                          diagnostics: [String: Any] = [:],
                          key: String) -> DeviceAccessProvider.LiveReadFailureCategory {
        DeviceAccessProvider.mgCacheFailureCategory(
            code: Int64(code.rawValue), diagnostics: diagnostics, key: key)
    }

    func testDirectCodesClassifyByCode() {
        XCTAssertEqual(category(.noGroup, key: genericKey), .noGroup)
        XCTAssertEqual(category(.protectedGroup, key: genericKey), .protectedGroup)
        XCTAssertEqual(category(.consume, key: genericKey), .consume)
    }

    func testParentGrantCodeAndRaceSurfaceClassifyAsParentGrant() {
        XCTAssertEqual(category(.parentGrant, key: parentKey), .parentGrant)
        XCTAssertEqual(category(.raceFailed,
                                diagnostics: ["mode": "race", "canRace": false],
                                key: parentKey),
                       .parentGrant)
    }

    func testGenuineRaceFailureClassifiesAsRaceFailed() {
        XCTAssertEqual(category(.raceFailed,
                                diagnostics: ["mode": "race", "canRace": true],
                                key: raceKey),
                       .raceFailed)
    }

    func testBundleMismatchAndCooldownKeysWinOverParentGrant() {
        let blocked: [String: Any] = ["mode": "race", "canRace": false]
        XCTAssertEqual(category(.raceFailed, diagnostics: blocked, key: bundleKey),
                       .bundleMismatch)
        XCTAssertEqual(category(.parentGrant, diagnostics: blocked, key: cooldownKey),
                       .coolingDown)
    }

    func testSwapLeftoverClassifiesSeparatelyFromRace() {
        XCTAssertEqual(category(.raceFailed,
                                diagnostics: ["mode": "race", "canRace": true,
                                              "swapRecoveryFailed": true],
                                key: swapKey),
                       .swapContaminated)
    }

    func testUnclassifiedFailuresFallBackToDenied() {
        XCTAssertEqual(category(.legacyFailed, key: genericKey), .denied)
        // The key governs only the sub-branches inside the
        // parent-grant block and the swap branch; elsewhere the
        // result code governs, so a race code with an
        // unrecognized key still classifies as the race.
        XCTAssertEqual(category(.raceFailed,
                                diagnostics: ["mode": "race", "canRace": true],
                                key: genericKey),
                       .raceFailed)
    }
}
