// SPDX-License-Identifier: GPL-3.0-only
// Tests for the Phase F unified compatibility status model: the
// mapping from real inputs (evaluator eligibility, profile, snapshot
// / working documents, staged and restart-pending sets) to the eight
// display statuses, the China-offer rule, and the #178 warning.
//
// Fixtures come from `CoreModuleFixtures` (LilaIntelligenceTests):
// nothing here fabricates a detection value. The #178 decision is
// still open, so these tests assert only that the warning is SHOWN
// for the staged-vs-native conflict — never that a skip happens.
import Foundation
import XCTest
@testable import GestaltX

final class CompatibilityStatusTests: XCTestCase {
    private func profile(productType: String = "iPhone14,7", isNativeAI: Bool = false,
                        cacheReadState: CacheReadState? = nil) -> DeviceProfile {
        var base = CoreModuleFixtures.profile(productType: productType, isNativeAI: isNativeAI)
        if let cacheReadState {
            base = DeviceProfile(
                productType: base.productType, modelNumber: base.modelNumber,
                osVersion: base.osVersion, osBuild: base.osBuild,
                regionCode: base.regionCode, salesRegionSuffix: base.salesRegionSuffix,
                isNativeAppleIntelligence: base.isNativeAppleIntelligence,
                modelDecision: base.modelDecision, cacheLayout: base.cacheLayout,
                cacheReadState: cacheReadState, liveAIEnabled: base.liveAIEnabled,
                liveRegionCode: base.liveRegionCode,
                appGroupAvailable: base.appGroupAvailable,
                shareExtensionPresent: base.shareExtensionPresent,
                backupCount: base.backupCount, hasTrustedBackup: base.hasTrustedBackup,
                changeRecordCount: base.changeRecordCount)
        }
        return base
    }

    private func snapshot() throws -> DocumentSnapshot {
        CoreModuleFixtures.snapshot(document: try CoreModuleFixtures.document())
    }

    private func detail(
        featureID: String = "ai", eligibility: FeatureEligibility,
        reason: String = "test reason", profile: DeviceProfile,
        snapshot: DocumentSnapshot?, working: GestaltDocument? = nil,
        staged: Set<String> = [], pendingRestart: Set<String> = []
    ) -> CompatibilityStatusDetail {
        CompatibilityStatusResolver.resolve(
            featureID: featureID, eligibility: eligibility, reason: reason,
            profile: profile, documentRead: snapshot != nil, working: working,
            stagedFeatureIDs: staged, pendingRestartFeatureIDs: pendingRestart)
    }

    // MARK: - The eight statuses, one real input each

    func testNativeSupportedNeverRecommendsModification() throws {
        let result = detail(featureID: "ai", eligibility: .nativeSupported,
                            profile: profile(), snapshot: try snapshot())
        XCTAssertEqual(result.status, .nativeSupported)
        XCTAssertFalse(result.recommendsModification)
        XCTAssertFalse(result.restartRequired)
        XCTAssertTrue(result.evidence.contains(
            "Already supported on this device — no change needed."))
    }

    func testEligibleMapsToModifiableAndIsOffered() throws {
        let result = detail(featureID: "esim", eligibility: .eligibleToEnable,
                            profile: profile(), snapshot: try snapshot())
        XCTAssertEqual(result.status, .modifiable)
        XCTAssertTrue(result.recommendsModification)
        XCTAssertTrue(CompatibilityStatusResolver.isOffered(result))
    }

    func testAlreadyConfiguredMapsToEnabled() throws {
        let result = detail(featureID: "esim", eligibility: .alreadyConfigured,
                            profile: profile(), snapshot: try snapshot())
        XCTAssertEqual(result.status, .enabled)
        XCTAssertFalse(result.recommendsModification)
        XCTAssertFalse(CompatibilityStatusResolver.isOffered(result))
    }

    func testStagedBeatsEligible() throws {
        let result = detail(featureID: "esim", eligibility: .eligibleToEnable,
                            profile: profile(), snapshot: try snapshot(),
                            staged: ["esim"])
        XCTAssertEqual(result.status, .staged)
        XCTAssertTrue(result.restartRequired)
        XCTAssertFalse(result.recommendsModification)
    }

    func testPendingRestartBeatsEnabled() throws {
        let result = detail(featureID: "esim", eligibility: .alreadyConfigured,
                            profile: profile(), snapshot: try snapshot(),
                            pendingRestart: ["esim"])
        XCTAssertEqual(result.status, .needsRestart)
        XCTAssertTrue(result.restartRequired)
    }

    func testUnknownMapsToUnverifiedWithEvidence() throws {
        let result = detail(featureID: "siriOnDevice", eligibility: .unknown,
                            reason: "Keep-only: never auto-staged.",
                            profile: profile(), snapshot: try snapshot())
        XCTAssertEqual(result.status, .unverified)
        XCTAssertEqual(result.reason, "Keep-only: never auto-staged.")
        XCTAssertTrue(result.evidence.contains("Keep-only: never auto-staged."))
        XCTAssertFalse(result.recommendsModification)
        XCTAssertFalse(CompatibilityStatusResolver.isOffered(result))
    }

    func testConflictMapsToUnsupportedWithGuardReason() throws {
        let result = detail(featureID: "audioIntelligence", eligibility: .conflict,
                            reason: "Guard blocks this combination.",
                            profile: profile(productType: "iPhone16,2", isNativeAI: true),
                            snapshot: try snapshot())
        // A guard conflict is never presented as "can enable".
        XCTAssertEqual(result.status, .unsupported)
        XCTAssertEqual(result.reason, "Guard blocks this combination.")
        XCTAssertFalse(result.recommendsModification)
        XCTAssertFalse(CompatibilityStatusResolver.isOffered(result))
    }

    func testUnsupportedKeepsItsReason() throws {
        let result = detail(featureID: "esim", eligibility: .unsupported,
                            reason: "Not a China-market device.",
                            profile: profile(), snapshot: try snapshot())
        XCTAssertEqual(result.status, .unsupported)
        XCTAssertEqual(result.reason, "Not a China-market device.")
        XCTAssertFalse(CompatibilityStatusResolver.isOffered(result))
    }

    func testNoSnapshotIsReadFailedNotUnverified() {
        let result = detail(featureID: "ai", eligibility: .unknown,
                            profile: profile(), snapshot: nil)
        XCTAssertEqual(result.status, .readFailed)
        XCTAssertTrue(result.evidence.contains("No document has been read."))
    }

    func testFailedCacheReadIsReadFailed() throws {
        let failed = profile(cacheReadState: .failed(reason: "Cache read failed in test."))
        let result = detail(featureID: "ai", eligibility: .unknown,
                            profile: failed, snapshot: try snapshot())
        XCTAssertEqual(result.status, .readFailed)
        XCTAssertEqual(result.reason, "Cache read failed in test.")
    }

    func testNativeStaysNativeEvenWhenStaged() throws {
        let result = detail(featureID: "ai", eligibility: .nativeSupported,
                            profile: profile(), snapshot: try snapshot(),
                            staged: ["ai"])
        XCTAssertEqual(result.status, .nativeSupported)
        XCTAssertFalse(result.recommendsModification)
    }

    // MARK: - #178 warning (display only; no skip is implemented)

    func testNativeAIWarningShownForStagedAudioIntelligence() throws {
        let working = try CoreModuleFixtures.document(
            extra: [DeviceCacheOptions.audioIntelligenceKey: true])
        let warning = CompatibilityStatusResolver.nativeAIWarning(
            featureID: "audioIntelligence",
            profile: profile(productType: "iPhone16,2", isNativeAI: true),
            working: working)
        XCTAssertNotNil(warning, "Staged audioIntelligence on native-AI hardware must warn")
    }

    func testNativeAIWarningAbsentWhenNotStaged() throws {
        let working = try CoreModuleFixtures.document()
        let warning = CompatibilityStatusResolver.nativeAIWarning(
            featureID: "audioIntelligence",
            profile: profile(productType: "iPhone16,2", isNativeAI: true),
            working: working)
        XCTAssertNil(warning)
    }

    func testNativeAIWarningAbsentOnNonNativeHardware() throws {
        let working = try CoreModuleFixtures.document(
            extra: [DeviceCacheOptions.audioIntelligenceKey: true])
        let warning = CompatibilityStatusResolver.nativeAIWarning(
            featureID: "audioIntelligence",
            profile: profile(productType: "iPhone14,7", isNativeAI: false),
            working: working)
        XCTAssertNil(warning)
    }

    // MARK: - Staged / pending-restart derivation from real documents

    func testStagedFeatureIDsFromRegionChange() throws {
        let first = try CoreModuleFixtures.document()
        let staged = try CoreModuleFixtures.document(extra: [GestaltKeys.regionCode: "LL"])
        let ids = CompatibilityStatusResolver.stagedFeatureIDs(
            snapshot: CoreModuleFixtures.snapshot(document: first), working: staged)
        XCTAssertEqual(ids, [FeatureEligibilityEvaluator.regionCodeFeatureID])
    }

    func testStagedFeatureIDsEmptyWhenDocumentsMatch() throws {
        let doc = try CoreModuleFixtures.document()
        let ids = CompatibilityStatusResolver.stagedFeatureIDs(
            snapshot: CoreModuleFixtures.snapshot(document: doc), working: doc)
        XCTAssertTrue(ids.isEmpty)
    }

    func testStagedFeatureIDsFromESIMFlagChange() throws {
        let first = try CoreModuleFixtures.document(greenTea: true, notGreenTea: false)
        let staged = try CoreModuleFixtures.document(greenTea: false, notGreenTea: true)
        let ids = CompatibilityStatusResolver.stagedFeatureIDs(
            snapshot: CoreModuleFixtures.snapshot(document: first), working: staged)
        XCTAssertEqual(ids, [FeatureEligibilityEvaluator.esimFeatureID])
    }

    func testPendingRestartFeatureIDsOnlyUnverifiedRecords() {
        func record(featureID: String, restartVerified: Bool) -> RecordedChange {
            RecordedChange(id: UUID(), date: Date(), deviceID: "test-device",
                           osBuild: "23A344", featureID: featureID,
                           key: GestaltKeys.regionCode, layer: .cacheExtra,
                           original: .string("CH"), new: .string("LL"),
                           backupProvenance: .preModification, verified: true,
                           restartVerified: restartVerified)
        }
        let ids = CompatibilityStatusResolver.pendingRestartFeatureIDs(records: [
            record(featureID: "regionCode", restartVerified: false),
            record(featureID: "esim", restartVerified: true),
        ])
        XCTAssertEqual(ids, ["regionCode"])
    }

    // MARK: - Offer rule: only modifiable is offered

    func testOnlyModifiableIsOffered() throws {
        let snap = try snapshot()
        for eligibility in [FeatureEligibility.nativeSupported, .alreadyConfigured,
                            .unsupported, .unknown, .conflict] {
            let result = detail(featureID: "ai", eligibility: eligibility,
                                profile: profile(), snapshot: snap)
            XCTAssertFalse(CompatibilityStatusResolver.isOffered(result),
                           "\(eligibility) must never be offered as a modification")
        }
    }
}

/// Pure read-back and session tests. No device, LaunchServices database or
/// shared defaults are touched by these fixtures.
final class DuoCompatibilityTests: XCTestCase {
    private let legacy = DuoSDKVersion(major: 26, minor: 2, patch: 0)
    private let current = DuoSDKVersion(major: 27, minor: 0, patch: 0)

    private func reading(_ id: String, container: String = "Install-A",
                         build: String = "21", sdk: DuoSDKVersion? = nil) -> DuoReading {
        let app = DuoAppRecord(bundleID: id, name: id, signer: "Fixture", containerUUID: container,
                               bundleName: "Test.app", sdk: sdk ?? current, sdkOffset: 0)
        return DuoReading(app, cachedGeneration: "/\(container)/Test.app|\(build)|/Data")
    }

    func testDuoTargetChangeRemovesSelectionWithoutDiscardingEvidence() {
        let a = reading("a"), b = reading("b")
        var session = DuoSession()
        session.reconcile(["a": a, "b": b])
        session.setPending(a, true)
        session.setPending(b, true)
        session.resetSelection()
        XCTAssertTrue(session.pending.isEmpty)
        XCTAssertEqual(session.readings, ["a": a, "b": b])
        session.setPending(reading("a", container: "Other"), true)
        XCTAssertTrue(session.pending.isEmpty)
    }

    func testBatchCountsArePerAppAndNeverAssumeMissingAppsApplied() {
        let a = reading("a"), b = reading("b"), c = reading("c"), d = reading("d"), e = reading("e")
        var session = DuoSession()
        let requests = ["a": a, "b": b, "c": c, "d": d, "e": e]
        session.reconcile(requests)
        for candidate in requests.values { session.setPending(candidate, true) }
        let fresh = ["a": a, "b": reading("b", container: "Install-B"),
                     "c": reading("c", sdk: legacy), "e": reading("e", build: "22")]
        let result = DuoAdaptationEngine.verifyConfigurations(
            requests: requests, observed: fresh, confirmed: [:])
        XCTAssertEqual(result.outcomes, ["a": .confirmed, "b": .skipped,
                                         "c": .failed, "d": .skipped, "e": .skipped])
        XCTAssertEqual(result.count(.confirmed), 1)
        session.accept(result, requests: requests, observed: fresh)
        XCTAssertEqual(session.confirmed, ["a": a])
        XCTAssertTrue(session.pending.isEmpty)
        XCTAssertNil(session.outcomes["b"])
        XCTAssertNil(session.outcomes["e"])
        let again = DuoAdaptationEngine.verifyConfigurations(
            requests: ["a": a], observed: fresh, confirmed: session.confirmed)
        XCTAssertEqual(again.outcomes["a"], .unchanged)
        XCTAssertEqual(again.count(.confirmed), 0)
    }

    func testSingleCheckDoesNotRunOtherPendingRequestsAndReadFailureRemainsRetryable() {
        let a = reading("a"), b = reading("b")
        let readings = ["a": a, "b": b]
        var session = DuoSession()
        session.reconcile(readings)
        session.setPending(a, true)
        session.setPending(b, true)
        session.setPending(b, true)
        let checked = DuoAdaptationEngine.verifyConfigurations(
            requests: ["a": a], observed: readings, confirmed: [:])
        session.accept(checked, requests: ["a": a], observed: readings)
        XCTAssertEqual(session.pending, ["b"])
        XCTAssertEqual(session.confirmed, ["a": a])
        let failed = DuoAdaptationEngine.verifyConfigurations(
            requests: ["b": b], observed: nil, confirmed: session.confirmed)
        session.accept(failed, requests: ["b": b], observed: nil)
        XCTAssertEqual(failed.outcomes["b"], .failed)
        XCTAssertEqual(session.pending, ["b"])
        XCTAssertNil(session.confirmed["b"])
    }

    func testLegacyOriginalNeverFollowsAnotherInstallation() throws {
        let a = reading("a"), replacement = reading("a", container: "Install-B")
        let stored = DuoSavedState(forced: ["a"], originals: [
            "a": DuoOriginalSDK(sdk: legacy, container: "Install-A")])
        let decoded = try JSONDecoder().decode(DuoSavedState.self, from: JSONEncoder().encode(stored))
        XCTAssertEqual(decoded.original(for: a.install), legacy)
        XCTAssertNil(decoded.original(for: replacement.install))
        let original = ["a": legacy]
        let restored = DuoAdaptationEngine.verifyConfigurations(
            requests: ["a": a], observed: ["a": reading("a", sdk: legacy)],
            confirmed: [:], originals: original)
        XCTAssertEqual(restored.outcomes["a"], .rolledBack)
        XCTAssertEqual(restored.count(.confirmed), 0)
        let unchanged = DuoAdaptationEngine.verifyConfigurations(
            requests: ["a": a], observed: ["a": a], confirmed: [:], originals: original)
        XCTAssertEqual(unchanged.outcomes["a"], .failed)
        let skipped = DuoAdaptationEngine.verifyConfigurations(
            requests: ["a": a], observed: ["a": replacement], confirmed: [:], originals: original)
        XCTAssertEqual(skipped.outcomes["a"], .skipped)
    }

    func testConfigurationDoesNotDetermineAnyScreenAndNotesAreIsolated() throws {
        let a = reading("com.ss.iphone.ugc.Aweme"), b = reading("fixture.reader")
        let fresh = [a.install.id: a, b.install.id: b]
        var session = DuoSession()
        session.reconcile(fresh)
        let result = DuoAdaptationEngine.verifyConfigurations(
            requests: fresh, observed: fresh, confirmed: [:])
        session.accept(result, requests: fresh, observed: fresh)
        XCTAssertTrue(session.reviews.isEmpty)
        var reader = DuoReview(reading: b)
        reader.findings[.outer] = .normal
        reader.findings[.landscape] = .narrow
        reader.findings[.portrait] = .content
        var video = DuoReview(reading: a)
        video.findings[.portrait] = .navigation
        video.findings[.landscape] = .touch
        session.record(reader)
        session.record(video)
        session.record(reader)
        session.reconcile(fresh)
        XCTAssertEqual(session.reviews.count, 2)
        XCTAssertEqual(session.reviews[a.install.id]?.findings.outer, .untested)
        XCTAssertEqual(session.reviews[b.install.id]?.findings.outer, .normal)
        XCTAssertEqual(session.reviews[b.install.id]?.findings.landscape, .narrow)
        XCTAssertEqual(session.reviews[b.install.id]?.findings.portrait, .content)
        let encoded = try JSONEncoder().encode(session.reviews)
        XCTAssertEqual(try JSONDecoder().decode([String: DuoReview].self, from: encoded), session.reviews)
        session.invalidate()
        XCTAssertTrue(session.reviews.isEmpty)
        XCTAssertTrue(session.confirmed.isEmpty)
    }

    func testRefreshDropsObsoleteTogglesAndRejectsStaleDetails() {
        let old = reading("x")
        for newer in [reading("x", build: "22"), reading("x", container: "B"), reading("x", sdk: legacy)] {
            var session = DuoSession()
            session.reconcile(["x": old])
            session.setPending(old, true)
            var note = DuoReview(reading: old)
            note.findings[.outer] = .normal
            session.record(note)
            session.reconcile(["x": newer])
            session.record(note)
            session.setPending(old, true)
            XCTAssertNil(session.reviews["x"])
            XCTAssertFalse(session.pending.contains("x"))
        }
    }

    func testTargetOptionsResolveExactTags() {
        let douyin = DuoTargetOption.douyinBundleID
        XCTAssertEqual(DuoTargetOption.recommended.version(
            for: douyin, systemMajor: 27, systemMinor: 2, systemPatch: 1),
            DuoSDKVersion(major: 27, minor: 0, patch: 0))
        XCTAssertEqual(DuoTargetOption.recommended.version(
            for: "com.tencent.xin", systemMajor: 27, systemMinor: 2, systemPatch: 1),
            DuoSDKVersion(major: 27, minor: 1, patch: 0))
        XCTAssertEqual(DuoTargetOption.v271.version(
            for: douyin, systemMajor: 27, systemMinor: 2, systemPatch: 1),
            DuoSDKVersion(major: 27, minor: 1, patch: 0))
        XCTAssertEqual(DuoTargetOption.v272.version(
            for: douyin, systemMajor: 27, systemMinor: 0, systemPatch: 0),
            DuoSDKVersion(major: 27, minor: 2, patch: 0))
        XCTAssertEqual(DuoTargetOption.system.version(
            for: douyin, systemMajor: 27, systemMinor: 2, systemPatch: 1),
            DuoSDKVersion(major: 27, minor: 2, patch: 1))
    }

    func testWriteConfirmationRequiresStampedValueOnReread() {
        let before = reading("a", sdk: legacy)
        let target = DuoSDKVersion(major: 27, minor: 2, patch: 1)
        let stamped = DuoAdaptationEngine.verifyConfigurations(
            requests: ["a": before], observed: ["a": reading("a", sdk: target)],
            confirmed: [:], expected: ["a": target])
        XCTAssertEqual(stamped.outcomes["a"], .confirmed)
        let notStamped = DuoAdaptationEngine.verifyConfigurations(
            requests: ["a": before], observed: ["a": before],
            confirmed: [:], expected: ["a": target])
        XCTAssertEqual(notStamped.outcomes["a"], .failed)
        let alreadyThere = DuoAdaptationEngine.verifyConfigurations(
            requests: ["a": reading("a", sdk: target)],
            observed: ["a": reading("a", sdk: target)],
            confirmed: [:], expected: ["a": target])
        XCTAssertEqual(alreadyThere.outcomes["a"], .unchanged)
    }
}
