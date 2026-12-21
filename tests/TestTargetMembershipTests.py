# SPDX-License-Identifier: GPL-3.0-only
"""Verify XCTest membership without requiring Xcode on the runner."""
from collections import Counter
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


class TestTargetMembershipTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        project = (ROOT / "GestaltX.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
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

    def test_all_xctest_files_compiled_once(self):
        separate = (ROOT / ".github/workflows/next-features.yml").read_text(encoding="utf-8")
        self.assertIn("tests/RoutePreviewTests.swift", separate)
        for name, code in self.swift.items():
            if name != "RoutePreviewTests.swift" and re.search(r"\bfunc\s+test\w+\s*\(", code):
                with self.subTest(file=name):
                    self.assertEqual(self.members[name], 1, f"GestaltXTests membership: {name}")

    def test_no_duplicate_xctest_case_names(self):
        declared = {}
        for name, code in self.swift.items():
            if not self.members[name]:
                continue
            for case in re.findall(r"\bclass\s+(\w+)\s*:\s*XCTestCase\b", code):
                self.assertNotIn(case, declared, f"{case}: {name} and {declared.get(case)}")
                declared[case] = name
        self.assertIn("PreferenceBackupTests", declared)
