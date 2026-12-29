"""Partner self-import narrow-exception wiring contracts.

The partner-channel package (full-signed under a certificate's
own exclusive identifier) shares its main identifier with the
already-installed partner build, so the self-package guard in
SigningWorker.importPackage used to reject it with useRenewal
while the only pass — the OTA handoff credential — can never
be issued for it. The fix adds a second, mutually exclusive
narrow exception beside P1-4: no credential + package ID equal
to the installed ID + non-official ID routes to
verifyPartnerSelfImport, whose evidence is the package's own
CMS-verified embedded profile (same ID, same team, device
registered). These pins keep the branch order, the untouched
files and the test-suite coverage from drifting.
"""

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WORKER = "GestaltX/Signing/SigningWorker.swift"
CENTER = "GestaltX/Signing/SigningCenter.swift"
PARTNER = "GestaltX/Signing/PartnerSelfImport.swift"
MODELS = "GestaltX/OTA/OTAModels.swift"
HANDOFF = "GestaltX/OTA/OTAUpdateHandoff.swift"
XCTESTS = "tests/PartnerSelfImportTests.swift"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def section(text, start_marker, end_marker):
    start = text.index(start_marker)
    end = text.index(end_marker, start)
    return text[start:end]


class GuardBranchOrderTests(unittest.TestCase):
    """Branch order inside importPackage: credential first,
    official useRenewal next by construction, partner
    exception last, useRenewal as the fail-closed fallback."""

    def setUp(self):
        self.worker = read(WORKER)
        self.guard = section(self.worker,
                             "private func importPackage",
                             "private func verifyOTAUpdateHandoff")

    def test_credential_branch_stays_first(self):
        self.assertIn("if let handoff", self.guard)
        self.assertLess(self.guard.index("verifyOTAUpdateHandoff"),
                        self.guard.index("PartnerSelfImport.applies"))

    def test_partner_branch_between_credential_and_fallback(self):
        self.assertLess(self.guard.index("PartnerSelfImport.applies"),
                        self.guard.index("verifyPartnerSelfImport"))
        self.assertLess(self.guard.index("verifyPartnerSelfImport"),
                        self.guard.index("throw SigningLocalError.useRenewal"))

    def test_old_credential_only_guard_is_gone(self):
        self.assertNotIn(
            "guard let handoff else { throw SigningLocalError.useRenewal }",
            self.guard)

    def test_partner_verify_reuses_handoff_terms(self):
        verify = section(self.worker,
                         "private func verifyPartnerSelfImport",
                         "/// Main Info.plist of the pending import")
        self.assertIn("PartnerSelfImport.rejection", verify)
        self.assertIn("PartnerInstalledReceipt", verify)
        self.assertIn("OTAHandoffTerms.rejection", verify)
        self.assertIn("PartnerSelfImportError.missingMaterial", verify)
        # The receipt-lite must come from the installed main
        # profile only, never from BundleSigner.receipt (whose
        # per-component profile rule is the C1 failure).
        self.assertIn("embedded.mobileprovision", verify)
        self.assertNotIn("BundleSigner.receipt", verify)


class PartnerUnitShapeTests(unittest.TestCase):
    """The new unit carries the named errors, the pure checks
    and the receipt-lite — and never touches stored material
    (imported profiles/certificates are evidence only)."""

    def setUp(self):
        self.partner = read(PARTNER)

    def test_error_cases_all_named(self):
        for case in ("identityMismatch", "anatomyMismatch", "profileUntrusted",
                     "profileIdentifierMismatch", "installedProfileUnavailable",
                     "teamMismatch", "deviceUnknown", "deviceNotRegistered",
                     "profileExpired", "downgrade", "missingMaterial"):
            self.assertIn(f"case {case}", self.partner)

    def test_pure_checks_present(self):
        for marker in ("static func applies", "static func anatomyMatches",
                       "static func rejection", "static func isDowngrade",
                       "struct PartnerProfileFacts",
                       "struct PartnerInstalledReceipt",
                       "enum PartnerSelfImportError"):
            self.assertIn(marker, self.partner)

    def test_device_check_uses_policy_normalization(self):
        self.assertIn("SigningPolicy.coversDevice", self.partner)

    def test_evidence_never_becomes_material(self):
        # No storage, no archive adoption: the exception only
        # verifies, the pending import is signed later from
        # the user's own saved material.
        self.assertNotIn("SigningStorage", self.partner)
        self.assertNotIn("SigningArchive", self.partner)


class UntouchedSurfaceTests(unittest.TestCase):
    """Files the design forbids changing keep their shape and
    gain no reference to the new exception."""

    def test_ota_models_untouched(self):
        models = read(MODELS)
        self.assertNotIn("PartnerSelfImport", models)
        self.assertIn("installed(componentIDs", models)

    def test_ota_handoff_untouched(self):
        handoff = read(HANDOFF)
        self.assertNotIn("PartnerSelfImport", handoff)
        self.assertIn("case legacyShape", handoff)
        self.assertIn("enum OTAHandoffTerms", handoff)


class CenterMappingTests(unittest.TestCase):
    def test_partner_error_mapped_next_to_handoff(self):
        center = read(CENTER)
        handoff_line = "case let issue as OTAUpdateHandoffError: return issue.userMessage"
        partner_line = "case let issue as PartnerSelfImportError: return issue.userMessage"
        self.assertIn(partner_line, center)
        self.assertLess(center.index(handoff_line), center.index(partner_line))


class XCTestCoverageTests(unittest.TestCase):
    """The XCTest suite pins every item of the design test
    list and is registered in the project."""

    def test_swift_cases_present(self):
        tests = read(XCTESTS)
        for name in (
            "testPartnerFullShapeAccepted",
            "testPartnerFreeShapeAccepted",
            "testPartnerDifferentInstalledIDDoesNotApply",
            "testOfficialIDsNeverApply",
            "testPartnerAnatomyRejectsUnknownComponents",
            "testPartnerProfileUntrusted",
            "testPartnerProfileIdentifierMustEqualPackageID",
            "testPartnerTeamMismatchRejected",
            "testPartnerDeviceNotRegistered",
            "testPartnerProfileExpired",
            "testPartnerDowngradeRejected",
            "testPartnerSameBuildRepairReinstallAccepted",
            "testPartnerTermsFromInstalledReceipt",
            "testPartnerGuardRejectionKeepsPendingUntouched",
        ):
            self.assertIn(f"func {name}", tests)

    def test_swift_suite_registered_in_project(self):
        pbxproj = read("GestaltX.xcodeproj/project.pbxproj")
        self.assertIn("PartnerSelfImportTests.swift in Sources", pbxproj)
        self.assertIn("path = PartnerSelfImportTests.swift", pbxproj)


if __name__ == "__main__":
    unittest.main()
