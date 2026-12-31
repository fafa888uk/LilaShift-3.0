# SPDX-License-Identifier: GPL-3.0-only
"""Check physical paths without changing the app's build or runtime identity."""
from pathlib import Path
import re
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
WORKSPACE = ROOT / "LilaShift.xcworkspace"
PROJECT = ROOT / "LilaShift.xcodeproj"
SOURCE = ROOT / "LilaShift"


class LilaShiftWorkspaceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.project = (PROJECT / "project.pbxproj").read_text(encoding="utf-8")
        cls.objects = dict(re.findall(
            r"^\t\t(\w+) (?:/\* [^\n]*? \*/ )?= \{\n(.*?)^\t\t\};",
            cls.project, re.M | re.S))
        cls.app_id, = [oid for oid, obj in cls.objects.items()
                       if 'productType = "com.apple.product-type.application";' in obj]
        cls.app = cls.objects[cls.app_id]

    def test_workspace_uses_the_project_package_pins(self):
        refs = ET.parse(WORKSPACE / "contents.xcworkspacedata").findall("./FileRef")
        self.assertEqual([r.get("location") for r in refs], ["group:" + PROJECT.name])
        pins = Path("xcshareddata/swiftpm/Package.resolved")
        self.assertEqual((WORKSPACE / pins).read_bytes(),
                         (PROJECT / "project.xcworkspace" / pins).read_bytes())

    def test_shared_scheme_still_builds_the_same_targets(self):
        scheme = PROJECT / "xcshareddata/xcschemes/GestaltX.xcscheme"
        refs = ET.parse(scheme).findall(".//BuildableReference")
        self.assertIn(self.app_id, [r.get("BlueprintIdentifier") for r in refs])
        for ref in refs:
            self.assertEqual(ref.get("ReferencedContainer"), "container:" + PROJECT.name)
            target = self.objects[ref.attrib["BlueprintIdentifier"]]
            self.assertIn("isa = PBXNativeTarget;", target)
            self.assertIn("name = " + ref.attrib["BlueprintName"] + ";", target)
            if ref.attrib["BlueprintIdentifier"] == self.app_id:
                self.assertEqual(ref.attrib["BuildableName"], "GestaltX.app")
        self.assertIn("productName = GestaltX;", self.app)

    def test_application_has_one_merged_source_root(self):
        roots = [oid for oid, obj in self.objects.items()
                 if "isa = PBXFileSystemSynchronizedRootGroup;" in obj
                 and re.search(r"\bpath = LilaShift;", obj)]
        self.assertEqual(len(roots), 1)
        members = re.search(r"fileSystemSynchronizedGroups = \((.*?)\);", self.app, re.S)
        self.assertEqual(re.findall(r"\b[0-9A-F]{24}\b", members[1]), roots)
        self.assertFalse((ROOT / "GestaltX").exists())
        self.assertFalse((ROOT / ("GestaltX" + PROJECT.suffix)).exists())
        for name in ("ContentView.swift", "LilaShiftUnifiedStyles.swift", "Localizable.xcstrings"):
            self.assertTrue((SOURCE / name).is_file(), name)

    def test_target_input_paths_exist(self):
        settings = re.findall(
            r'^\s*(?:SWIFT_OBJC_BRIDGING_HEADER|CODE_SIGN_ENTITLEMENTS) = "?([^";]+)"?;',
            self.project, re.M)
        self.assertIn("LilaShift/GestaltX.entitlements", settings)
        self.assertIn("LilaShift/GestaltX-Bridging-Header.h", settings)
        for path in settings:
            self.assertTrue((ROOT / path).is_file(), path)

    def test_build_scripts_do_not_target_the_retired_project(self):
        files = [ROOT / "codemagic.yaml"]
        for folder in (ROOT / ".github", ROOT / "scripts"):
            files.extend(p for p in folder.rglob("*")
                         if p.suffix in {".yml", ".yaml", ".sh", ".py"} and p.is_file())
        for path in files:
            with self.subTest(path=path.relative_to(ROOT)):
                text = path.read_text(encoding="utf-8").replace(r"\.", ".")
                self.assertNotIn("GestaltX" + PROJECT.suffix, text)

    def test_classic_page_host_compatibility_copy(self):
        legacy = SOURCE / "AuroraClassicPageHost.swift"
        canonical = SOURCE / "LilaShiftClassicPageHost.swift"
        self.assertEqual(legacy.read_bytes(), canonical.read_bytes())
        group, = [obj for obj in self.objects.values()
                  if "isa = PBXFileSystemSynchronizedRootGroup;" in obj
                  and "path = LilaShift;" in obj]
        ids = re.search(r"exceptions = \((.*?)\);", group, re.S)[1]
        exception_id, = re.findall(r"\b[0-9A-F]{24}\b", ids)
        exception = self.objects[exception_id]
        self.assertIn("isa = PBXFileSystemSynchronizedBuildFileExceptionSet;", exception)
        self.assertIn("target = " + self.app_id + " ", exception)
        self.assertRegex(exception, r"membershipExceptions = \(\s*AuroraClassicPageHost\.swift,\s*\);")
        for path in (legacy, canonical):
            self.assertNotIn(path.name + " in Sources", self.project)


if __name__ == "__main__":
    unittest.main()
