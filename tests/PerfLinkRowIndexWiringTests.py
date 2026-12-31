"""Wiring checks for PERF-AUDIT P3-2 (app-source link rows).

Each auto-update row used to linear-scan signedApps; the
section now builds a bundleID index once and passes the
record down.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
VIEW = (ROOT / "GestaltX" / "AppStore" / "AppSourceView.swift").read_text(encoding="utf-8")


class PerfLinkRowIndexTests(unittest.TestCase):
    def test_section_builds_index_once(self):
        self.assertIn("recordsByBundleID[link.installedBundleID]", VIEW)
        self.assertIn("Dictionary(", VIEW)

    def test_row_no_longer_scans(self):
        row = VIEW.split("private func linkRow")[1].split("private func")[0]
        self.assertNotIn("signedApps.first", row)
        self.assertIn("record: SignedAppRecord?", VIEW)


if __name__ == "__main__":
    unittest.main()
