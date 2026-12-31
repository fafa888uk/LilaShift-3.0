# SPDX-License-Identifier: GPL-3.0-only
import json
import pathlib
import plistlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class AltSourceTests(unittest.TestCase):
    def setUp(self):
        catalog = json.loads((ROOT / "Distribution/AltSource.json").read_bytes())
        self.assertEqual(len(catalog["apps"]), 1)
        self.app = catalog["apps"][0]

    def test_source_references_only_the_accepted_stable_ipa(self):
        self.assertEqual(self.app["bundleIdentifier"], "com.fafa.lilashift.aurora")
        self.assertEqual([v["version"] for v in self.app["versions"]], ["5.6.0"])
        item = self.app["versions"][0]
        self.assertEqual(item["size"], 23567691)
        self.assertEqual(item["sha256"], "20164a1fba9a65f04a67f9f386b23708f3b09e10af2e160166c8cbd7b27d0386")
        self.assertEqual(item["downloadURL"], "https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.6.0/LilaShift_Aurora_5.6.0_56000001_unsigned.ipa")

    def test_source_discloses_app_and_extension_permissions(self):
        permissions = self.app["appPermissions"]
        entitlements = set()
        privacy = set()
        for path in ("LilaShift/GestaltX.entitlements", "NetworkHubPacketTunnel/PacketTunnel.entitlements",
                     "ShareExtension/GestaltXShare.entitlements"):
            entitlements.update(plistlib.loads((ROOT / path).read_bytes()))
        for path in ("Configuration/App-Info.plist", "NetworkHubPacketTunnel/Info.plist", "ShareExtension/Info.plist"):
            info = plistlib.loads((ROOT / path).read_bytes())
            privacy.update(key for key in info if key.startswith("NS") and key.endswith("UsageDescription"))
        self.assertEqual(set(permissions["entitlements"]), entitlements)
        self.assertEqual(set(permissions["privacy"]), privacy)
        self.assertTrue(all(value.strip() for value in permissions["privacy"].values()))
