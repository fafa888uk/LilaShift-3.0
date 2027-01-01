"""Wiring checks for the capability full-audit fixes (2027-01-01).

The full audit (CAPABILITY-FULL-AUDIT-20270101) found four
misalignments in the support-badge pipeline; this file pins
their fixes so none of them can quietly regress:

- G1: a read entitlements blob without the HealthKit key
  classifies as a measured false, not an unread nil, so the
  Health Center resolves to "not granted" instead of staying
  undetermined forever.
- G2: the Siri entitlement signal is consumed — the Siri AI
  Mode preset's annotation carries it as a prerequisite.
- G3: the tunnel gate's Free-package flag is derived from
  measured facts (signing method / bundled components),
  never a written-down constant.
- M1: the badge layer's kernel class reads the
  kernel-channel-window hard line (which registers
  page.kernelLab), not the font line's empty feature set,
  and the annotation layer no longer pre-empts the lab with
  the static "available" classification.
- S2: the kernel hard line's statement follows the current
  rule — any device inside iOS 27.0–27.2.1 may open the
  channel; recorded pairs are measurement records only.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


CLASSIFY = read("GestaltX/HomeTokenCertStatus.swift")
RESOLVER = read("GestaltX/FeatureCapabilityAnnotation.swift")
SIGNALS_VIEW = read("GestaltX/FeatureCapabilityAnnotationView.swift")
SUPPORT = read("GestaltX/FeatureSupport.swift")
GATE = read("GestaltX/CapabilityGate.swift")


class HealthKitClassifyTests(unittest.TestCase):
    def test_missing_key_reads_as_false(self):
        self.assertIn(
            'snap.healthKit = entitlements['
            '"com.apple.developer.healthkit"] as? Bool ?? false',
            CLASSIFY)

    def test_unread_blob_still_returns_before_assignment(self):
        # The nil-entitlements early return must stay ahead of
        # the HealthKit assignment, so an unread blob keeps a
        # nil (cannot judge) instead of a fabricated false.
        guard = CLASSIFY.index("guard let entitlements else { return snap }")
        assignment = CLASSIFY.index("snap.healthKit = entitlements[")
        self.assertLess(guard, assignment)


class SiriSignalConsumptionTests(unittest.TestCase):
    def test_resolver_consumes_siri_entitlement(self):
        self.assertIn("signals.siriEntitlement", RESOLVER)

    def test_siri_preset_carries_the_prerequisite(self):
        self.assertIn("siriDependentPresetIDs", RESOLVER)
        self.assertIn('"preset.siriAIMode"', RESOLVER)
        self.assertIn("ChinaUnlock.siriAIModeID", RESOLVER)
        self.assertIn('satisfied: signals.siriEntitlement', RESOLVER)


class FreePackageDerivationTests(unittest.TestCase):
    def test_signals_carry_measured_facts(self):
        self.assertIn("var signingMethod: HomeSigningMethod? = nil",
                      RESOLVER)
        self.assertIn("var tunnelComponentBundled: Bool? = nil",
                      RESOLVER)

    def test_live_reads_method_and_components(self):
        self.assertIn("signals.signingMethod = own.method", SIGNALS_VIEW)
        self.assertIn("signals.tunnelComponentBundled", SIGNALS_VIEW)
        self.assertIn('"LilaShiftPacketTunnel.appex"', SIGNALS_VIEW)

    def test_centre_derives_instead_of_writing_false(self):
        self.assertNotIn("isFreePackage: false", SUPPORT)
        self.assertIn("signals.signingMethod == .freeOrDev", SUPPORT)
        self.assertIn("signals.tunnelComponentBundled == false", SUPPORT)


class KernelClassSourceTests(unittest.TestCase):
    def test_kernel_ids_come_from_the_kernel_line(self):
        self.assertIn('$0.id == "kernel-channel-window"', SUPPORT)
        self.assertNotIn('$0.id == "system-font-effect-window"', SUPPORT)

    def test_kernel_line_registers_the_lab(self):
        self.assertIn('id: "kernel-channel-window"', GATE)
        self.assertIn('featureIDs: ["page.kernelLab"]', GATE)

    def test_annotation_does_not_pre_empt_the_lab(self):
        self.assertIn('if id == "page.kernelLab"', RESOLVER)
        block = RESOLVER.split('if id == "page.kernelLab"')[1]
        block = block.split("// 9.")[0]
        self.assertIn("return make(.undetermined", block)
        self.assertIn("CapabilityHardLines.line(forFeature: id)", block)

    def test_statement_follows_the_current_rule(self):
        self.assertIn("any device inside that range may open it", GATE)
        self.assertIn("unrecorded pairs are labelled untested", GATE)
        self.assertNotIn("only for exact device/build pairs", GATE)


if __name__ == "__main__":
    unittest.main()
