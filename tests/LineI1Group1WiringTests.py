# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for Line I1 group 1 (T-01, T-02, T-04).

- T-01: ringtone import/delete maintain the Ringtones.plist
  index with the three-piece write set (backup, merged write
  preserving the root dictionary, read-back verification) and
  the result reports the index step honestly.
- T-02: the splash-ad path table is reconciled to v1.0.19
  (67 entries; the 菜鸟 video splash path present).
- T-04: the LaunchServices parser carries the 0x260 record
  family after the 0x25c family.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MAPPING = ROOT / "GestaltX" / "RingtoneLibraryMapping.swift"
CORE = ROOT / "GestaltX" / "FunTools" / "FunToolsCore.swift"
PARSER = ROOT / "GestaltX" / "GXLaunchServicesParser.m"
TABLE = ROOT / "GestaltX" / "W6FileBrowser.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class LineI1Group1WiringTests(unittest.TestCase):
    def test_ringtone_mapping_three_piece_set(self):
        src = read(MAPPING)
        self.assertIn("iTunes_Control/iTunes/Ringtones.plist", src)
        # Root dictionary and unrelated entries preserved.
        self.assertIn("mergedPlist", src)
        self.assertIn("removingFromPlist", src)
        # Backup before write, binary format, read-back verify.
        self.assertIn("Ringtones-\\(stamp).plist.bak", src)
        self.assertIn("format: .binary", src)
        self.assertIn("writeAndVerify", src)
        # Entry shape from the spec: GUID / Name / Total Time.
        for key in ('"GUID"', '"Name"', '"Total Time"'):
            self.assertIn(key, src)

    def test_ringtone_import_delete_hooks(self):
        core = read(CORE)
        self.assertIn("RingtoneLibraryMapping.register(", core)
        self.assertIn("RingtoneLibraryMapping.unregister(", core)
        self.assertIn("plistUpdated", core)

    def test_ad_table_reconciled_v1019(self):
        table = read(TABLE)
        section = table[table.index("static let entries: [W6SplashAdPathEntry]"):]
        section = section[:section.index("\n    ]")]
        self.assertEqual(section.count("W6SplashAdPathEntry("), 67)
        self.assertIn("Erosion-CN v1.0.19", table)
        self.assertIn('tableVersion = "2026-12-29"', table)

    def test_ls_parser_0260_family(self):
        parser = read(PARSER)
        self.assertIn("{0x260,0x0c,0x70,0x78,0x6c,0}", parser)
        # Appended after the 0x25c family so earlier tie-break
        # order is unchanged.
        self.assertLess(parser.index("{0x25c,0x10,0x70,0x78,0x6c,0}"),
                        parser.index("{0x260,0x0c,0x70,0x78,0x6c,0}"))


if __name__ == "__main__":
    unittest.main()
