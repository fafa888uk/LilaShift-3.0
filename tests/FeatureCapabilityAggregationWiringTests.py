"""Wiring checks for the badge aggregation repair
(AUDIT-6411-APP P1-2/P1-3/P1-4, Siri section, P2-6).

The eSIM badge must follow the wizard's own dual condition
(model verdict + sentinel/lease) and never the static page
classification; the aggregate entries must aggregate member
evaluations; the signing badge must consume the subscribed
overview's derived material signal; the signals builder must
fill every new field from an existing reading (no new probe);
the eligibility layer must cap AI verdicts on the device
language; the home section must carry the standing
"unverified != unusable" note.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


ANNOTATION = read("GestaltX/FeatureCapabilityAnnotation.swift")
SIGNALS_VIEW = read("GestaltX/FeatureCapabilityAnnotationView.swift")
CATALOG_VIEWS = read("GestaltX/FeatureCatalogViews.swift")
FEATURE_SUPPORT = read("GestaltX/FeatureSupport.swift")
INTELLIGENCE = read("GestaltX/LilaIntelligence.swift")
HOME = read("GestaltX/AuroraHomeView.swift")


class FeatureCapabilityAggregationWiringTests(unittest.TestCase):
    def test_esim_branch_precedes_static_classification(self):
        esim = ANNOTATION.index('if id == "page.esimWizard"')
        static_rule = ANNOTATION.index("previewOnlyPageIDs.contains(id)")
        self.assertLess(esim, static_rule,
                        "The eSIM branch must win over the static page classification")
        self.assertIn("ESIMWizardEligibility(", ANNOTATION)
        self.assertIn("eligibility.writeBlocked", ANNOTATION)
        self.assertIn("eligibility.modelVerdict", ANNOTATION)

    def test_aggregate_entries_use_member_evaluations(self):
        self.assertIn("ChinaUnlock.aiCapabilityIDs", ANNOTATION)
        self.assertIn("FeatureEligibilityEvaluator.regionCodeFeatureID", ANNOTATION)
        self.assertIn("FeatureEligibilityEvaluator.esimFeatureID", ANNOTATION)
        self.assertIn("aggregateAnnotation(", ANNOTATION)
        # The old "never aggregate" reason is gone.
        self.assertNotIn("此处不汇总猜测", ANNOTATION)
        self.assertNotIn("nothing is aggregated or guessed here", ANNOTATION)

    def test_signing_branch_consumes_overview_signal(self):
        self.assertIn("signals.signingMaterialUsable", ANNOTATION)
        self.assertIn("signals.signingMaterialBlocker", ANNOTATION)
        self.assertIn("static func signingMaterial(", ANNOTATION)
        self.assertIn("overview.materialSaved", ANNOTATION)
        self.assertIn("overview.certificateExpiry", ANNOTATION)
        # The hardcoded nil prerequisite is gone.
        self.assertNotIn('title: LilaCopy.localized("签名材料（证书与描述文件）", "Signing material (certificate and profiles)"),\n                            satisfied: nil',
                         ANNOTATION)

    def test_signals_live_fills_new_fields_from_existing_readings(self):
        self.assertIn("report.profile.modelNumber.value", SIGNALS_VIEW)
        self.assertIn("VersionSentinel.state(forBuild:", SIGNALS_VIEW)
        self.assertIn("Locale.preferredLanguages.first", SIGNALS_VIEW)
        # SigningCenter is @MainActor and live() is nonisolated
        # (one caller runs it in a detached task), so the
        # overview is passed in as parameters, never read from
        # SigningCenter.shared inside the builder (build #70:
        # main actor-isolated property errors at the old reads).
        self.assertIn("signingOverview: SigningOverview", SIGNALS_VIEW)
        self.assertIn("signingOverviewStale: Bool", SIGNALS_VIEW)
        self.assertIn("overview: signingOverview", SIGNALS_VIEW)
        self.assertIn("stale: signingOverviewStale", SIGNALS_VIEW)
        self.assertNotIn("SigningCenter.shared", SIGNALS_VIEW)
        # Both call sites read the overview in their own
        # main-actor context and pass the snapshot in: the
        # catalog view before its Task.detached, and the
        # @MainActor FeatureSupportCenter in recompute().
        self.assertIn("SigningCenter.shared.overview", CATALOG_VIEWS)
        self.assertIn("SigningCenter.shared.overviewStale", CATALOG_VIEWS)
        self.assertIn("signingOverview: signingOverview", CATALOG_VIEWS)
        self.assertIn("SigningCenter.shared.overview", FEATURE_SUPPORT)
        self.assertIn("SigningCenter.shared.overviewStale", FEATURE_SUPPORT)

    def test_language_cap_in_eligibility_layer(self):
        self.assertIn("deviceLanguage: String? = nil", INTELLIGENCE)
        self.assertIn("R2EligibilityCheck.requiredDeviceLanguage", INTELLIGENCE)
        self.assertIn("deviceLanguage ?? Locale.preferredLanguages.first", INTELLIGENCE)

    def test_beautify_no_longer_borrows_static_reason(self):
        beautify = ANNOTATION.index('if id == "page.beautify"')
        static_rule = ANNOTATION.index("previewOnlyPageIDs.contains(id)")
        self.assertLess(beautify, static_rule,
                        "The beautify branch must win over the static page classification")

    def test_home_carries_unverified_note(self):
        self.assertIn("不代表不可用", HOME)
        self.assertIn("does not mean the feature cannot be used", HOME)

    def test_appglass_blocked_sentinel_hard_blocks_the_badge(self):
        # Run 8: testAppGlassBlockedSentinelOverridesUsableToken
        # failed — the audit round's "measurement overrides the
        # build table" branch kept the badge at .experimental on
        # a hard-blocked build whenever the token measured
        # usable. App glass rides the file channel, so a blocked
        # sentinel decides the badge on its own; only the reason
        # wording follows the token state.
        start = ANNOTATION.index("private static func appGlassAnnotation")
        end = ANNOTATION.index("// MARK: - Virtual location", start)
        body = ANNOTATION[start:end]
        blocked = body[body.index("if case .blocked(let build) = sentinel"):
                       body.index("evidence: evidence, staticNote: fallbackNote)")]
        self.assertIn("availability: .unavailable", blocked)
        self.assertNotIn("availability: base.availability", blocked)
        self.assertNotIn("availability: .undetermined", blocked)
        # The superseded "static inference must not override a
        # measurement" rationale is gone with the branch.
        self.assertNotIn("does not override a measurement", ANNOTATION)
        self.assertNotIn("不能覆盖实测", ANNOTATION)


if __name__ == "__main__":
    unittest.main()
