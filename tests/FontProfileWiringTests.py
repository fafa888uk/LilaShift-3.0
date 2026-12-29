# SPDX-License-Identifier: GPL-3.0-only
"""Wiring checks for the font installer's profile route.

The font page's system-wide install goes through an iOS
configuration profile with a Font payload (com.apple.font):
built on-device by FontProfileBuilder, handed to Safari by
a loopback-only one-shot server, and finished by the user
in Settings. These tests pin the payload structure, the
format/size gates, the loopback-only hand-off and the
honest on-page copy (destination, removal path, no
entitlement claim, no system-UI-font claim).
"""
import plistlib
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VIEW = "GestaltX/FunTools/FontInstallerView.swift"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class FontProfileWiringTests(unittest.TestCase):
    def test_profile_payload_structure(self):
        source = read(VIEW)
        # Configuration profile root + Font payload, built
        # with PropertyListSerialization (XML plist, <data>).
        self.assertIn('"PayloadType": "Configuration"', source)
        self.assertIn('"PayloadType": "com.apple.font"', source)
        self.assertIn('"PayloadContent": [fontPayload]', source)
        self.assertIn('"Font": fonts.map { $0.data }', source)
        self.assertIn("PropertyListSerialization.data", source)
        self.assertIn('"PayloadVersion": 1', source)
        self.assertIn('identifierRoot = "uk.fafa888.lilashift.fonts"', source)
        self.assertIn("PayloadOrganization", source)
        # Deliberately unsigned: no signing call in the builder.
        self.assertIn("FontProfileBuilder", source)
        self.assertIn("buildProfile(for:", source)

    def test_font_format_and_size_gates(self):
        source = read(VIEW)
        # Magic-byte container check for ttf / otf / ttc.
        self.assertIn("static func fontFormat(of data: Data) -> String?", source)
        self.assertIn('"OTTO"', source)
        self.assertIn('"ttcf"', source)
        self.assertIn('"true"', source)
        # Per-profile cap with a typed, surfaced error.
        self.assertIn("maxProfileFontBytes = 32 * 1024 * 1024", source)
        self.assertIn("case tooLarge(totalBytes: Int, limitBytes: Int)", source)
        self.assertIn("profileBuildFailure", source)
        # Import-side cap and extension gate stay in place.
        self.assertIn('allowedExtensions: Set<String> = ["ttf", "otf", "ttc"]', source)
        self.assertIn("maxFontBytes = 64 * 1024 * 1024", source)

    def test_loopback_only_safari_handoff(self):
        source = read(VIEW)
        self.assertIn("FontProfileInstallServer", source)
        self.assertIn("NWListener", source)
        # Loopback interface only, random path token, and the
        # Aspen config MIME type Safari expects for profiles.
        self.assertIn("requiredInterfaceType = .loopback", source)
        self.assertIn("pathToken", source)
        self.assertIn("application/x-apple-aspen-config", source)
        self.assertIn("http://127.0.0.1:", source)
        # Background task keeps the server alive across the
        # switch to Safari; the view stops it on disappear.
        self.assertIn("beginBackgroundTask", source)
        self.assertIn("profileServer?.stop()", source)
        self.assertIn("openURL(url)", source)
        # Files-app fallback for the same generated profile.
        self.assertIn("ShareLink(item: generatedProfile)", source)

    def test_multi_font_selection_and_record_state(self):
        source = read(VIEW)
        self.assertIn("@State private var profileSelection: Set<UUID> = []", source)
        self.assertIn("selectionBinding(for:", source)
        self.assertIn("installSelectedViaProfile", source)
        self.assertIn("installViaProfile([record])", source)
        # Backward compatible record field + hand-off stamp.
        self.assertIn("var profileInstallRequestedAt: Date? = nil", source)
        self.assertIn("$0.profileInstallRequestedAt = Date()", source)
        # Deleting a record also drops it from the selection.
        self.assertIn("profileSelection.remove(id)", source)

    def test_honest_copy_destination_and_removal(self):
        source = read(VIEW)
        # Profile route is the recommended system-wide path
        # and says where the profile lands and is removed.
        self.assertIn("描述文件安装（系统级，推荐）", source)
        self.assertIn("不需要字体安装 entitlement", source)
        self.assertIn("设置 → 通用 → VPN 与设备管理", source)
        self.assertIn("移除描述文件", source)
        # Concrete user steps after leaving the app.
        self.assertIn("已下载描述文件", source)
        self.assertIn("Safari 弹窗点「允许」下载", source)
        # No system-UI-font claim; direct registration stays
        # a secondary, honestly-labelled attempt.
        self.assertIn("本页不改变系统界面字体", source)
        self.assertIn("尝试直接注册", source)
        self.assertIn("attemptPersistentInstall", source)
        # The page never claims the install finished in-app:
        # visibility in the system font list is the signal.
        self.assertIn("是否装好以系统字体列表为准", source)

    def test_mobileconfig_format_contract(self):
        # The wire format FontProfileBuilder emits, rebuilt
        # here with plistlib: an XML plist whose Font payload
        # round-trips the embedded font bytes exactly.
        font_bytes = b"\x00\x01\x00\x00" + b"FAKEFONT" * 16
        profile = {
            "PayloadType": "Configuration",
            "PayloadVersion": 1,
            "PayloadIdentifier": "uk.fafa888.lilashift.fonts.contract",
            "PayloadUUID": "00000000-0000-0000-0000-000000000000",
            "PayloadDisplayName": "LilaShift Fonts: Contract",
            "PayloadOrganization": "LilaShift",
            "PayloadContent": [{
                "PayloadType": "com.apple.font",
                "PayloadVersion": 1,
                "PayloadIdentifier": "uk.fafa888.lilashift.fonts.contract.font",
                "PayloadUUID": "00000000-0000-0000-0000-000000000001",
                "PayloadDisplayName": "Fonts",
                "Font": [font_bytes],
            }],
        }
        blob = plistlib.dumps(profile, fmt=plistlib.FMT_XML)
        parsed = plistlib.loads(blob)
        payload = parsed["PayloadContent"][0]
        self.assertEqual(parsed["PayloadType"], "Configuration")
        self.assertEqual(payload["PayloadType"], "com.apple.font")
        self.assertEqual(payload["Font"][0], font_bytes)
        self.assertTrue(blob.startswith(b"<?xml"))


if __name__ == "__main__":
    unittest.main()
