# SPDX-License-Identifier: GPL-3.0-only
"""Wiring checks for line G2 group 10: the Mach-O information
viewer (audit 1-12).

Pins:
- the page reuses the IPA audit line's parser and CSBlob
  parser instead of starting a second Mach-O reader; the only
  new parsing is the segment walk, and it goes through the
  same bounds-checked IPAAuditDataReader;
- architecture / signature / entitlements / linked libraries /
  segments all render;
- the viewer is registered in the hub for binary-looking
  files.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MACHO = ROOT / "LilaShift" / "W6MachOInfo.swift"
HUB = ROOT / "LilaShift" / "W6FileViewerHub.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class W6MachOInfoWiringTests(unittest.TestCase):
    def test_reuses_audit_parsers(self):
        src = read(MACHO)
        self.assertIn("IPAAuditMachOParser.parse(data)", src)
        self.assertIn("IPAAuditCSBlobParser.parse(blob)", src)
        self.assertIn("IPAAuditDataReader(data: data)", src)

    def test_sections_render(self):
        src = read(MACHO)
        for token in ("report.architecture", "mergedEntitlements",
                      "report.linkedDylibs", "slice.segments",
                      "isFairPlayEncrypted", "isAdHoc"):
            self.assertIn(token, src)

    def test_segment_walk_bounds(self):
        src = read(MACHO)
        self.assertIn("lcSegment64", src)
        self.assertIn("0xcafe_babe", src)

    def test_hub_registration(self):
        hub = read(HUB)
        self.assertIn("W6MachOInfoView(url: url)", hub)
        self.assertIn('"dylib", "a", "o", "so"', hub)


if __name__ == "__main__":
    unittest.main()
