"""Wiring checks for the permission overview (item 14).

The overview's verdicts must come from measured readings
only: the installed package's effective grants and the saved
material's measured capabilities, merged by one builder. The
cloud-backup item must reuse the backup gate's own family
rule, and the guidance card must exist with its three
actions and no forced gating.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
CORE = (ROOT / "GestaltX" / "Signing" / "PermissionOverview.swift").read_text(encoding="utf-8")
SIGNING_VIEW = (ROOT / "GestaltX" / "Signing" / "SigningView.swift").read_text(encoding="utf-8")
HEALTH = (ROOT / "GestaltX" / "SystemTweaksView.swift").read_text(encoding="utf-8")


class PermissionOverviewTests(unittest.TestCase):
    def test_builder_reads_measured_inputs_only(self):
        self.assertIn("HomeTokenCertSnapshot", CORE)
        self.assertIn("SigningPolicy.Capabilities?", CORE)
        self.assertIn("HomeInstalledGrants", CORE)

    def test_cloud_backup_uses_the_gates_own_rule(self):
        self.assertIn("CloudBackupSigningScope.isOurs(signedGroups:", CORE)
        self.assertIn("CloudBackupSigningScope.partnerFamilyPrefix(signedGroups:", CORE)

    def test_all_seven_topics_present(self):
        for token in ('id: "vpn"', 'id: "groups.share"', 'id: "groups.tunnel"',
                      'id: "groups.widget"', 'id: "profileType"', 'id: "certExpiry"',
                      'id: "material.deviceCoverage"', 'id: "material.appSigning"',
                      'id: "material.selfRenewal"', 'id: "cloudBackup"'):
            self.assertIn(token, CORE)

    def test_unread_maps_to_unknown_never_granted(self):
        self.assertIn("case .unread: state = .unknown", CORE)
        self.assertIn("PermissionState", CORE)

    def test_guidance_card_three_actions(self):
        self.assertIn("PermissionGuidanceCard", CORE)
        self.assertIn("联系开发者购买证书", CORE)
        self.assertIn("导入自己的证书", CORE)
        self.assertIn("知道了", CORE)
        # Guidance shows only when something is missing.
        self.assertIn("items.contains(where: { $0.state == .missing })", CORE)

    def test_entries_wired(self):
        self.assertIn('accessibilityIdentifier("signing-permission-overview")', SIGNING_VIEW)
        self.assertIn('accessibilityIdentifier("signing-capability-to-overview")', SIGNING_VIEW)
        self.assertIn('accessibilityIdentifier("signing-health-to-overview")', HEALTH)


if __name__ == "__main__":
    unittest.main()
