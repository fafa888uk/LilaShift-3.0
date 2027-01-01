// SPDX-License-Identifier: GPL-3.0-only
// Tests for the badge aggregation repair (AUDIT-6411-APP
// P1-2/P1-3/P1-4 + Siri section + P2-6):
// - the eSIM wizard badge follows the wizard's own dual
//   condition (A3718 model verdict + sentinel/lease), never a
//   static "available";
// - the aggregate entries (dash.aiOnly, dash.unlock,
//   extra.modelSpoof) really aggregate their members'
//   evaluations;
// - the signing badge consumes the overview-derived material
//   signal;
// - the AI language cap keeps a non-en-US device language
//   from producing a ready/available aggregate;
// - the beautify centre no longer borrows the false static
//   "does not write system configuration" reason.
import Foundation
import XCTest
@testable import GestaltX

final class FeatureCapabilityAggregationTests: XCTestCase {

    private func evaluation(_ id: String, _ eligibility: FeatureEligibility,
                            reason: String = "test reason") -> LilaFeatureEvaluation {
        LilaFeatureEvaluation(featureID: id, title: id, eligibility: eligibility,
                              reason: reason, riskLevel: .low)
    }

    private func aiEvaluations(_ eligibility: FeatureEligibility) -> [String: LilaFeatureEvaluation] {
        Dictionary(uniqueKeysWithValues: ChinaUnlock.aiCapabilityIDs.map {
            ($0, evaluation($0, eligibility))
        })
    }

    // MARK: - P1-2 eSIM: dual condition, not static

    func testESIMMismatchModelIsUnavailable() {
        var signals = FeatureCapabilitySignals()
        signals.productType = "iPhone17,2"
        signals.modelNumber = "A1234"
        signals.esimSentinel = .supported
        signals.liveAccessAvailable = true
        let annotation = FeatureCapabilityAnnotationResolver.annotation(
            featureID: "page.esimWizard", signals: signals)
        XCTAssertEqual(annotation.availability, .unavailable,
                       "A non-A3718 model must not show the eSIM wizard as available")
    }

    func testESIMConfirmedModelSupportedSentinelIsAvailable() {
        var signals = FeatureCapabilitySignals()
        signals.productType = "iPhone19,7"
        signals.modelNumber = "A3718"
        signals.esimSentinel = .supported
        let annotation = FeatureCapabilityAnnotationResolver.annotation(
            featureID: "page.esimWizard", signals: signals)
        XCTAssertEqual(annotation.availability, .available)
    }

    func testESIMBlockedSentinelWithGrantedLeaseIsAvailable() {
        var signals = FeatureCapabilitySignals()
        signals.productType = "iPhone19,7"
        signals.modelNumber = "A3718"
        signals.esimSentinel = .blocked(build: VersionSentinel.blockedFromBuild)
        signals.liveAccessAvailable = true
        let annotation = FeatureCapabilityAnnotationResolver.annotation(
            featureID: "page.esimWizard", signals: signals)
        XCTAssertEqual(annotation.availability, .available,
                       "A sentinel-blocked build whose measured lease succeeded can write (27.3+ route)")
    }

    func testESIMBlockedSentinelWithoutLeaseVerdictIsUndetermined() {
        var signals = FeatureCapabilitySignals()
        signals.productType = "iPhone19,7"
        signals.modelNumber = "A3718"
        signals.esimSentinel = .blocked(build: VersionSentinel.blockedFromBuild)
        signals.liveAccessAvailable = nil
        let annotation = FeatureCapabilityAnnotationResolver.annotation(
            featureID: "page.esimWizard", signals: signals)
        XCTAssertEqual(annotation.availability, .undetermined,
                       "No lease verdict yet: the badge must not conclude either way")
    }

    func testESIMBlockedSentinelWithDeniedLeaseIsUnavailable() {
        var signals = FeatureCapabilitySignals()
        signals.productType = "iPhone19,7"
        signals.modelNumber = "A3718"
        signals.esimSentinel = .blocked(build: VersionSentinel.blockedFromBuild)
        signals.liveAccessAvailable = false
        let annotation = FeatureCapabilityAnnotationResolver.annotation(
            featureID: "page.esimWizard", signals: signals)
        XCTAssertEqual(annotation.availability, .unavailable)
    }

    func testESIMUnreadModelIsUndeterminedNotAvailable() {
        let annotation = FeatureCapabilityAnnotationResolver.annotation(
            featureID: "page.esimWizard", signals: .empty)
        XCTAssertEqual(annotation.availability, .undetermined,
                       "With nothing read, the eSIM badge must never be statically available")
    }

    // MARK: - P1-3 aggregation: dash.aiOnly / dash.unlock

    func testAIOnlyAggregatesEligibleMembersToAvailable() {
        var signals = FeatureCapabilitySignals()
        signals.evaluations = aiEvaluations(.eligibleToEnable)
        signals.deviceLanguage = "en-US"
        let annotation = FeatureCapabilityAnnotationResolver.annotation(
            featureID: "dash.aiOnly", signals: signals)
        XCTAssertEqual(annotation.availability, .available)
    }

    func testAIOnlyMemberConflictBlocksAggregate() {
        var signals = FeatureCapabilitySignals()
        signals.evaluations = aiEvaluations(.eligibleToEnable)
        signals.evaluations["ai"] = evaluation("ai", .conflict, reason: "slot conflict")
        signals.deviceLanguage = "en-US"
        let annotation = FeatureCapabilityAnnotationResolver.annotation(
            featureID: "dash.aiOnly", signals: signals)
        XCTAssertEqual(annotation.availability, .unavailable)
        XCTAssertTrue(annotation.recommendationReason.contains("slot conflict"),
                      "The aggregate must carry the first blocking member's reason, got: \(annotation.recommendationReason)")
    }

    func testAIOnlyAllUnknownStaysUndeterminedWithStandingNote() {
        var signals = FeatureCapabilitySignals()
        signals.evaluations = aiEvaluations(.unknown)
        let annotation = FeatureCapabilityAnnotationResolver.annotation(
            featureID: "dash.aiOnly", signals: signals)
        XCTAssertEqual(annotation.availability, .undetermined)
        XCTAssertEqual(annotation.recommendationReason,
                       FeatureCapabilityAnnotationResolver.unverifiedAggregationReason)
    }

    func testAIOnlyWithoutEvaluationsIsUndetermined() {
        let annotation = FeatureCapabilityAnnotationResolver.annotation(
            featureID: "dash.aiOnly", signals: .empty)
        XCTAssertEqual(annotation.availability, .undetermined,
                       "No member evaluations: nothing may be aggregated or guessed")
    }

    func testUnlockAggregatesRegionESIMAndAIMembers() {
        var signals = FeatureCapabilitySignals()
        signals.evaluations = aiEvaluations(.alreadyConfigured)
        signals.evaluations[FeatureEligibilityEvaluator.regionCodeFeatureID] =
            evaluation(FeatureEligibilityEvaluator.regionCodeFeatureID, .alreadyConfigured)
        signals.evaluations[FeatureEligibilityEvaluator.esimFeatureID] =
            evaluation(FeatureEligibilityEvaluator.esimFeatureID, .eligibleToEnable)
        signals.deviceLanguage = "en-US"
        let annotation = FeatureCapabilityAnnotationResolver.annotation(
            featureID: "dash.unlock", signals: signals)
        XCTAssertEqual(annotation.availability, .available,
                       "The one-tap unlock badge must aggregate region + eSIM + AI member verdicts")
    }

    func testUnlockUnknownMajorityStaysUndetermined() {
        var signals = FeatureCapabilitySignals()
        signals.evaluations = aiEvaluations(.unknown)
        signals.evaluations[FeatureEligibilityEvaluator.regionCodeFeatureID] =
            evaluation(FeatureEligibilityEvaluator.regionCodeFeatureID, .eligibleToEnable)
        signals.evaluations[FeatureEligibilityEvaluator.esimFeatureID] =
            evaluation(FeatureEligibilityEvaluator.esimFeatureID, .eligibleToEnable)
        let annotation = FeatureCapabilityAnnotationResolver.annotation(
            featureID: "dash.unlock", signals: signals)
        XCTAssertEqual(annotation.availability, .undetermined,
                       "7 of 9 members unknown is a majority: no aggregate verdict")
    }

    // MARK: - Siri section: language cap on the aggregate

    func testAIOnlyLanguageCapBlocksReadyVerdict() {
        var signals = FeatureCapabilitySignals()
        signals.evaluations = aiEvaluations(.eligibleToEnable)
        signals.deviceLanguage = "zh-Hans-CN"
        let annotation = FeatureCapabilityAnnotationResolver.annotation(
            featureID: "dash.aiOnly", signals: signals)
        XCTAssertNotEqual(annotation.availability, .available,
                          "A zh-Hans-CN device language must cap the AI aggregate below available")
        XCTAssertTrue(annotation.recommendationReason.contains("English (US)"),
                      "The cap reason must name the en-US requirement, got: \(annotation.recommendationReason)")
    }

    func testModelSpoofSharesAIOnlyAggregation() {
        var signals = FeatureCapabilitySignals()
        signals.evaluations = aiEvaluations(.eligibleToEnable)
        signals.deviceLanguage = "en-US"
        let annotation = FeatureCapabilityAnnotationResolver.annotation(
            featureID: "extra.modelSpoof", signals: signals)
        XCTAssertEqual(annotation.availability, .available,
                       "Model spoofing rides the Apple Intelligence page's measured surface")
    }

    // MARK: - P1-4 signing: the overview signal is consumed

    func testSigningBadgeUsesMaterialSignal() {
        var usable = FeatureCapabilitySignals()
        usable.signingMaterialUsable = true
        XCTAssertEqual(FeatureCapabilityAnnotationResolver.annotation(
            featureID: "home.signing", signals: usable).availability, .available)

        var blocked = FeatureCapabilitySignals()
        blocked.signingMaterialUsable = false
        blocked.signingMaterialBlocker = "certificate expired (test)"
        let blockedAnnotation = FeatureCapabilityAnnotationResolver.annotation(
            featureID: "home.signing", signals: blocked)
        XCTAssertEqual(blockedAnnotation.availability, .unavailable)
        XCTAssertEqual(blockedAnnotation.recommendationReason, "certificate expired (test)")

        XCTAssertEqual(FeatureCapabilityAnnotationResolver.annotation(
            featureID: "home.signing", signals: .empty).availability, .undetermined,
                       "An unread overview must stay undetermined, never a hardcoded verdict")
    }

    func testSigningMaterialDerivationFromOverview() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        var good = SigningOverview()
        good.materialSaved = true
        good.certificateExpiry = now.addingTimeInterval(3600)
        good.profileCount = 1
        XCTAssertEqual(FeatureCapabilitySignals.signingMaterial(
            overview: good, stale: false, now: now).usable, true)

        XCTAssertEqual(FeatureCapabilitySignals.signingMaterial(
            overview: good, stale: true, now: now).usable, nil,
                       "A stale overview judges nothing")

        XCTAssertEqual(FeatureCapabilitySignals.signingMaterial(
            overview: SigningOverview(), stale: false, now: now).usable, false,
                       "No saved material cannot sign")

        var expired = good
        expired.certificateExpiry = now.addingTimeInterval(-60)
        XCTAssertEqual(FeatureCapabilitySignals.signingMaterial(
            overview: expired, stale: false, now: now).usable, false)

        var noProfiles = good
        noProfiles.profileCount = 0
        XCTAssertEqual(FeatureCapabilitySignals.signingMaterial(
            overview: noProfiles, stale: false, now: now).usable, false,
                       "No profiles and no Apple ID to refresh them cannot sign")
        noProfiles.appleIDUsername = "tester@example.com"
        XCTAssertEqual(FeatureCapabilitySignals.signingMaterial(
            overview: noProfiles, stale: false, now: now).usable, true,
                       "A signed-in Apple ID can refresh profiles, mirroring the install blocker")
    }

    // MARK: - P2-6 beautify: honest aggregate-page reason

    func testBeautifyReasonIsNotTheStaticWriteFreeClaim() {
        let annotation = FeatureCapabilityAnnotationResolver.annotation(
            featureID: "page.beautify", signals: .empty)
        XCTAssertEqual(annotation.availability, .undetermined,
                       "The beautify centre is an aggregate page: per-item checks inside the page decide")
        XCTAssertTrue(annotation.recommendationReason.contains("Aggregate page"),
                      "The reason must state the aggregate-page basis, got: \(annotation.recommendationReason)")
        XCTAssertFalse(annotation.recommendationReason.contains("does not write system configuration"),
                       "The old static reason was false for this writing aggregate page")
    }
}
