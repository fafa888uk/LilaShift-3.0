# SPDX-License-Identifier: GPL-3.0-only
"""Verify XCTest membership without requiring Xcode on the runner."""
from collections import Counter
from pathlib import Path
import plistlib
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


class TestTargetMembershipTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        project = (ROOT / "LilaShift.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
        target = re.search(
            r"/\* GestaltXTests \*/ = \{\s*isa = PBXNativeTarget;.*?"
            r"buildPhases = \((.*?)\);", project, re.S
        ).group(1)
        phase = re.search(r"(\w+) /\* Sources \*/", target).group(1)
        entries = re.search(
            rf"^\s*{phase} /\* Sources \*/ = \{{\s*isa = PBXSourcesBuildPhase;"
            r".*?files = \((.*?)\);", project, re.M | re.S
        ).group(1)
        # Resolve object IDs, not just filenames in comments or the navigator.
        builds = dict(re.findall(
            r"^\s*(\w+) /\* [^\n]+? \*/ = \{isa = PBXBuildFile; fileRef = (\w+)",
            project, re.M))
        files = dict(re.findall(
            r'^\s*(\w+) /\* [^\n]+? \*/ = \{isa = PBXFileReference; [^\n]*?path = "?([^";]+)',
            project, re.M))
        cls.members = Counter()
        for entry in re.findall(r"^\s*(\w+)\s*(?:/\*.*?\*/)?\s*,", entries, re.M):
            name = Path(files[builds[entry]]).name
            cls.members[name] += 1
        cls.swift = {p.name: p.read_text(encoding="utf-8") for p in (ROOT / "tests").glob("*.swift")}

        # The iOS workflow must execute the same signing-policy fixtures
        # as swift test, not a copy that can silently diverge again.
        cls.engine = {
            p.name: p.read_text(encoding="utf-8")
            for p in (ROOT / "SigningEngine/Tests/SigningEngineTests").glob("*.swift")
        }

    def test_signing_package_xctest_sources_compiled_once(self):
        self.assertIn("PolicyTests.swift", self.engine)
        self.assertTrue(self.swift.keys().isdisjoint(self.engine.keys()))
        for name, body in self.engine.items():
            if re.search(r"\bfunc\s+test\w+\s*\(", body):
                with self.subTest(file=name):
                    self.assertEqual(self.members[name], 1, f"SigningEngine membership: {name}")

    def test_packet_tunnel_declared_only_by_the_two_full_components(self):
        key = "com.apple.developer.networking.networkextension"
        roles = {
            "LilaShift/GestaltX.entitlements": True,
            "NetworkHubPacketTunnel/PacketTunnel.entitlements": True,
            "LilaShift/GestaltXFree.entitlements": False,
            "ShareExtension/GestaltXShare.entitlements": False,
            "LilaShiftWidgets/LilaShiftWidgets.entitlements": False,
        }
        for path, needs_tunnel in roles.items():
            with self.subTest(path=path):
                grants = plistlib.loads((ROOT / path).read_bytes())
                if needs_tunnel:
                    self.assertEqual(grants.get(key), ["packet-tunnel-provider"])
                else:
                    self.assertNotIn(key, grants)
                self.assertTrue(grants.get("com.apple.security.application-groups"))

    def test_all_xctest_files_compiled_once(self):
        separate = (ROOT / ".github/workflows/next-features.yml").read_text(encoding="utf-8")
        self.assertIn("tests/RoutePreviewTests.swift", separate)
        for name, code in self.swift.items():
            if name != "RoutePreviewTests.swift" and re.search(r"\bfunc\s+test\w+\s*\(", code):
                with self.subTest(file=name):
                    self.assertEqual(self.members[name], 1, f"GestaltXTests membership: {name}")

    def test_no_duplicate_xctest_case_names(self):
        declared = {}
        for name, code in {**self.swift, **self.engine}.items():
            if not self.members[name]:
                continue
            for case in re.findall(r"\bclass\s+(\w+)\s*:\s*XCTestCase\b", code):
                self.assertNotIn(case, declared, f"{case}: {name} and {declared.get(case)}")
                declared[case] = name
        self.assertIn("PreferenceBackupTests", declared)
