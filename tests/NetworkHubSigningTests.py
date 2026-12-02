"""Fixture tests for the offline signature and profile checks."""

from datetime import datetime, timedelta, timezone
import importlib.util
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "verify-network-hub-signing.py"
SPEC = importlib.util.spec_from_file_location("network_hub_signing", SCRIPT)
SIGNING = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(SIGNING)


class NetworkHubSigningTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.bundle = Path(temp.name) / "Fixture.appex"
        self.bundle.mkdir()
        (self.bundle / "embedded.mobileprovision").touch()
        with (self.bundle / "Info.plist").open("wb") as handle:
            plistlib.dump({"CFBundleIdentifier": "com.example.fixture"}, handle)
        self.signed = {
            "application-identifier": "FIXTURE.com.example.fixture",
            "com.apple.developer.team-identifier": "FIXTURE",
            SIGNING.CAPABILITY: [SIGNING.PACKET_PROVIDER],
            SIGNING.GROUPS: ["group.com.example.fixture"],
            SIGNING.KEYCHAIN: ["FIXTURE.com.example.fixture"],
        }
        self.profile = {
            "Entitlements": dict(self.signed),
            "TeamIdentifier": ["FIXTURE"],
            "DeveloperCertificates": [b"fixture-certificate"],
            "ExpirationDate": datetime.now(timezone.utc) + timedelta(days=1),
        }

    def run_fixture(self):
        with (
            patch.object(SIGNING.subprocess, "run"),
            patch.object(SIGNING, "command_plist", side_effect=[self.signed, self.profile]),
            patch.object(SIGNING, "signed_certificate", return_value=b"fixture-certificate"),
        ):
            return SIGNING.verify_bundle(self.bundle, require_tunnel=True)

    def test_valid_profile(self):
        self.assertEqual(self.run_fixture(), ("FIXTURE", {"group.com.example.fixture"}))

    def test_app_cannot_claim_an_entitlement_absent_from_the_profile(self):
        del self.profile["Entitlements"][SIGNING.CAPABILITY]
        with self.assertRaisesRegex(ValueError, "authorized Packet Tunnel"):
            self.run_fixture()

    def test_expired_profile_is_rejected(self):
        self.profile["ExpirationDate"] = datetime.now(timezone.utc) - timedelta(days=1)
        with self.assertRaisesRegex(ValueError, "profile has expired"):
            self.run_fixture()

    def test_unlisted_app_group_is_rejected(self):
        self.profile["Entitlements"][SIGNING.GROUPS] = ["group.com.example.other"]
        with self.assertRaisesRegex(ValueError, "App Group"):
            self.run_fixture()


    def test_keychain_group_must_match_profile(self):
        self.profile["Entitlements"][SIGNING.KEYCHAIN] = ["OTHER.*"]
        with self.assertRaisesRegex(ValueError, "Keychain Access Group"):
            self.run_fixture()

    def test_certificate_must_match_profile(self):
        self.profile["DeveloperCertificates"] = [b"other-certificate"]
        with self.assertRaisesRegex(ValueError, "uses a certificate"):
            self.run_fixture()


if __name__ == "__main__":
    unittest.main()
