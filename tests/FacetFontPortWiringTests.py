# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the Facet font computation port.

Pins:
- the subsetter (FacetFontSubset), the identity/metrics patcher
  (FontPatcher), the four system-font name tables and the Swift
  bridge (FacetFontEngine) are present under GestaltX/Facet/Core/
  with their GPL-3.0-only SPDX headers intact;
- the name tables are well-formed name-record lists and carry a
  provenance note (they have no license header of their own);
- the files are registered in the Xcode project the way every other
  GestaltX/Facet file is: the GestaltX folder is a file-system
  synchronized root group of the GestaltX target, no exception set
  excludes the new files, and the project file stays structurally
  parseable;
- the bridging header exposes both C engines to Swift;
- the Swift bridge wraps every public C entry point, and the apply
  channel (FacetSystemFontApplying) is declaration-only: exactly one
  file names it, nothing conforms to it, and the TODO marker for the
  unported write channel is in place — no fake implementation may
  pretend a prepared font can be installed;
- the bridge carries no user-visible copy at all, so no upstream
  name can leak through it.
"""
import hashlib
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "GestaltX" / "Facet" / "Core"
PROJECT = ROOT / "GestaltX.xcodeproj" / "project.pbxproj"
BRIDGING = ROOT / "GestaltX" / "GestaltX-Bridging-Header.h"
BRIDGE = CORE / "FacetFontEngine.swift"
FONT_LINE = ROOT / "GestaltX" / "FunTools" / "FontInstallerView.swift"
NOTICES = ROOT / "THIRD_PARTY_NOTICES.md"

ENGINE_FILES = ("FacetFontSubset.h", "FacetFontSubset.m",
                "FontPatcher.h", "FontPatcher.m")
NAME_TABLES = ("PingFangUI-names.json",
               "HiraginoKakuGothic-names.json",
               "AppleSDGothicNeo-names.json",
               "CJKSymbolsFallback-names.json")


def read(path):
    return path.read_text(encoding="utf-8")


class PortedFileTests(unittest.TestCase):
    def test_files_present(self):
        for name in ENGINE_FILES + NAME_TABLES:
            self.assertTrue((CORE / name).is_file(), name)
        self.assertTrue(BRIDGE.is_file())
        self.assertTrue((CORE / "FontNameTables-SOURCE-NOTE.md").is_file())

    def test_spdx_headers_intact(self):
        for name in ENGINE_FILES:
            self.assertTrue(
                read(CORE / name).startswith(
                    "// SPDX-License-Identifier: GPL-3.0-only"),
                name)
        self.assertTrue(read(BRIDGE).startswith(
            "// SPDX-License-Identifier: GPL-3.0-only"))

    def test_public_interfaces_complete(self):
        subset_h = read(CORE / "FacetFontSubset.h")
        for token in ("FacetFontSubsetTTF", "FacetFontEdit",
                      "FacetFontAllCodepoints", "FacetFontOverlayGlyphs",
                      "FacetFontLayoutMatches", "FacetFontScriptCodepoints",
                      "FacetFontScriptCoverage"):
            self.assertIn(token, subset_h, token)
        patcher_h = read(CORE / "FontPatcher.h")
        for token in ("fontpatch_needed", "fontpatch_source_usable",
                      "fontpatch_is_adapted", "fontpatch_family_name",
                      "fontpatch_adapt"):
            self.assertIn(token, patcher_h, token)

    def test_collection_overlay_uses_each_template_face(self):
        patcher = read(CORE / "FontPatcher.m")
        engine = read(CORE / "FacetFontEngine.swift")
        self.assertIn("fontpatch_overlay_collection", read(CORE / "FontPatcher.h"))
        self.assertIn("fontpatch_overlay_collection(template, imported,", engine)
        self.assertIn("FacetFontLayoutMatches(template, result)", engine)
        self.assertIn("fp_overlay_face(target, i, source,", patcher)
        overlay = patcher.split("*fp_overlay_face(", 1)[1]
        self.assertIn("fp_face_tables(target, index, why)", overlay)
        self.assertIn("fp_assemble(original)", overlay)
        self.assertIn("FacetFontOverlayGlyphs(single, source,", overlay)
        self.assertIn("error.code == FacetFontOverlayNoCompatibleGlyphs", overlay)
        self.assertIn("if (!changed)", overlay)
        self.assertIn("fp_assemble_collection(faces)", overlay)
        self.assertIn("testCollectionKeepsDistinctMapsAndLeavesDisjointFacesInPlace",
                      read(ROOT / "tests" / "FacetFontEngineTests.swift"))

    def test_engines_are_pure_computation(self):
        # No file writes, no system paths, no channel references may
        # sneak into the ported engines: data in, data out.
        for name in ("FacetFontSubset.m", "FontPatcher.m"):
            body = read(CORE / name)
            for forbidden in ("writeToFile", "NSFileManager",
                              "/System/Library", "FacetKRWFile",
                              "RemoteCall", "Terminus"):
                self.assertNotIn(forbidden, body, (name, forbidden))

    def test_name_tables_wellformed(self):
        # Structure: one entry per font face, each a list of `name`
        # table records (platformID / platEncID / langID / nameID /
        # value) for that face.
        for name in NAME_TABLES:
            faces = json.loads(read(CORE / name))
            self.assertIsInstance(faces, list, name)
            self.assertGreater(len(faces), 0, name)
            for face in faces:
                self.assertIsInstance(face, list, name)
                self.assertGreater(len(face), 0, name)
                for record in face:
                    for key in ("platformID", "platEncID", "langID",
                                "nameID", "value"):
                        self.assertIn(key, record, (name, key))

    def test_name_table_contents_match_provenance(self):
        note = read(CORE / "FontNameTables-SOURCE-NOTE.md")
        pins = re.findall(r"^([0-9a-f]{64})  ([\w.-]+\.json)$", note, re.M)
        self.assertCountEqual([name for _, name in pins], NAME_TABLES)
        for expected, name in pins:
            data = (CORE / name).read_bytes().replace(b"\r\n", b"\n")
            self.assertEqual(hashlib.sha256(data).hexdigest(), expected, name)

    def test_name_table_provenance_note(self):
        note = read(CORE / "FontNameTables-SOURCE-NOTE.md")
        for name in NAME_TABLES:
            self.assertIn(name, note, name)
        self.assertIn("Chinese slot", note)  # PingFangUI entry present


class ProjectRegistrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.project = read(PROJECT)

    def test_overlay_regressions_in_test_target(self):
        name = "FacetFontEngineTests.swift"
        self.assertTrue((ROOT / "tests" / name).is_file())
        self.assertIn(name + " in Sources", self.project)
        self.assertIn("prepareOverlay", read(ROOT / "tests" / name))

    def test_pbxproj_structurally_parseable(self):
        text = self.project
        # OpenStep plist sanity: balanced delimiters outside of
        # quoted strings and /* */ comments.
        stripped = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
        stripped = re.sub(r'"(?:\\.|[^"\\])*"', '""', stripped)
        for open_c, close_c in (("{", "}"), ("(", ")")):
            self.assertEqual(stripped.count(open_c),
                             stripped.count(close_c), open_c)
        self.assertIn("rootObject", text)

    def test_gestaltx_folder_is_synchronized_root_group(self):
        # This is how every GestaltX/Facet file is registered in this
        # project: folder membership in the synchronized root group
        # of the GestaltX target (no per-file PBXBuildFile entries).
        self.assertIn("isa = PBXFileSystemSynchronizedRootGroup;",
                      self.project)
        self.assertRegex(
            self.project,
            r"PBXFileSystemSynchronizedRootGroup;[^}]*path = GestaltX;")
        target = re.search(
            r"3657C2D8303730E800908AE2 /\* GestaltX \*/ = \{(.*?)\n\t\t\};",
            self.project, re.S)
        self.assertIsNotNone(target)
        self.assertIn("fileSystemSynchronizedGroups", target.group(1))
        self.assertIn("3657C2DB303730E800908AE2 /* GestaltX */",
                      target.group(1))

    def test_no_exception_set_excludes_the_port(self):
        for match in re.finditer(
                r"PBXFileSystemSynchronizedBuildFileExceptionSet.*?\};",
                self.project, re.S):
            for name in ENGINE_FILES + NAME_TABLES:
                self.assertNotIn(name, match.group(0), name)

    def test_ported_files_live_under_the_synchronized_folder(self):
        for name in ENGINE_FILES + NAME_TABLES:
            entry = (CORE / name).resolve(strict=True)
            self.assertTrue(entry.is_file(), name)
            self.assertIn((ROOT / "GestaltX").resolve(strict=True), entry.parents, name)


class BridgeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.bridge = read(BRIDGE)

    def test_bridging_header_exposes_engines(self):
        header = read(BRIDGING)
        self.assertIn('#import "Facet/Core/FacetFontSubset.h"', header)
        self.assertIn('#import "Facet/Core/FontPatcher.h"', header)

    def test_bridge_wraps_every_entry_point(self):
        for token in ("FacetFontSubsetTTF", "FacetFontEdit",
                      "FacetFontAllCodepoints", "FacetFontOverlayGlyphs",
                      "FacetFontLayoutMatches", "FacetFontScriptCodepoints",
                      "FacetFontScriptCoverage",
                      "fontpatch_needed", "fontpatch_source_usable",
                      "fontpatch_is_adapted", "fontpatch_family_name",
                      "fontpatch_adapt"):
            self.assertIn(token, self.bridge, token)

    def test_bridge_exposes_name_table_resources(self):
        for token in ("PingFangUI-names",
                      "HiraginoKakuGothic-names",
                      "AppleSDGothicNeo-names",
                      "CJKSymbolsFallback-names"):
            self.assertIn(token, self.bridge, token)

    def test_apply_channel_is_declaration_only(self):
        self.assertIn("protocol FacetSystemFontApplying", self.bridge)
        self.assertIn("TODO(facet-font-channel)", self.bridge)
        # Nothing in the app sources may conform to or reference the
        # channel yet — a conformance would be a fake implementation
        # until the write channel exists.
        gestaltx = ROOT / "GestaltX"
        for path in gestaltx.rglob("*"):
            if path.is_file() and path != BRIDGE:
                try:
                    body = path.read_text(encoding="utf-8")
                except (UnicodeDecodeError, OSError):
                    continue
                self.assertNotIn("FacetSystemFontApplying", body,
                                 str(path))

    def test_bridge_has_no_user_visible_copy(self):
        for forbidden in ("Text(", "LilaCopy.localized", "fontText("):
            self.assertNotIn(forbidden, self.bridge, forbidden)

    def test_bridge_anchors_to_the_font_line(self):
        self.assertTrue(FONT_LINE.is_file())
        self.assertIn("FontInstallerView", self.bridge)

    def test_notices_record_the_port(self):
        notices = read(NOTICES)
        self.assertIn("FacetFontSubset.{h,m} updated from", notices)
        self.assertIn("FacetFontSubset", notices)
        self.assertIn("NOT transplanted", notices)


if __name__ == "__main__":
    unittest.main()
