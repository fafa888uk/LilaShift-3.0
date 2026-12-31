# SPDX-License-Identifier: GPL-3.0-only
"""Check the LilaShift Xcode entry and app source roots without building an IPA."""

from pathlib import Path
import re
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
WORKSPACE = ROOT / "LilaShift.xcworkspace"


class LilaShiftWorkspaceTests(unittest.TestCase):
    def setUp(self):
        workspace = ET.parse(WORKSPACE / "contents.xcworkspacedata")
        refs = workspace.findall("./FileRef")
        self.assertEqual(len(refs), 1)
        kind, path = refs[0].attrib["location"].split(":", 1)
        self.assertEqual(kind, "group")
        self.project = ROOT / path
        self.assertTrue((self.project / "project.pbxproj").is_file())

    def test_workspace_uses_the_project_package_pins(self):
        pins = Path("xcshareddata/swiftpm/Package.resolved")
        self.assertEqual((WORKSPACE / pins).read_bytes(),
                         (self.project / "project.xcworkspace" / pins).read_bytes())

    def test_both_source_directories_belong_to_the_application_target(self):
        project = (self.project / "project.pbxproj").read_text(encoding="utf-8")
        objects = re.findall(
            r"^\s*([0-9A-F]{24}) /\* [^\n]*? \*/ = \{\n"
            r"(.*?)(?=^\t\t\};)", project, re.M | re.S)
        source_dirs = {}
        for identifier, body in objects:
            if "isa = PBXFileSystemSynchronizedRootGroup;" in body:
                path = re.search(r"\bpath = (\w+);", body).group(1)
                source_dirs[path] = identifier
        application = next(body for _, body in objects if "isa = PBXNativeTarget;" in body
                           and 'productType = "com.apple.product-type.application";' in body)
        member_list = re.search(r"fileSystemSynchronizedGroups = \((.*?)\);",
                                application, re.S).group(1)
        members = re.findall(r"\b[0-9A-F]{24}\b", member_list)
        for folder in ("GestaltX", "LilaShift"):
            with self.subTest(folder=folder):
                self.assertTrue(any((ROOT / folder).rglob("*.swift")))
                self.assertEqual(members.count(source_dirs[folder]), 1)


    def test_classic_page_host_compatibility_copy(self):
        legacy = "AuroraClassicPageHost.swift"
        canonical = "LilaShiftClassicPageHost.swift"
        source = ROOT / "GestaltX"
        self.assertEqual((source / canonical).read_bytes(), (source / legacy).read_bytes())
        project = (self.project / "project.pbxproj").read_text(encoding="utf-8")
        exception = re.search(
            r"([0-9A-F]{24}) /\* Historical source name \*/ = \{\s*"
            r"isa = PBXFileSystemSynchronizedBuildFileExceptionSet;\s*"
            r"membershipExceptions = \(\s*AuroraClassicPageHost\.swift,\s*\);\s*"
            r"target = ([0-9A-F]{24}) /\* GestaltX \*/;",
            project)
        self.assertIsNotNone(exception)
        self.assertRegex(project, r"exceptions = \(\s*" + exception[1] +
                         r" /\* Historical source name \*/,\s*\);\s*path = GestaltX;")
        self.assertIn(exception[2] + " /* GestaltX */ = {\n\t\t\tisa = PBXNativeTarget;", project)


if __name__ == "__main__":
    unittest.main()
