# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the folder deep-analysis page
(2-36): recursive statistics plus a standalone Top 100
largest-files ranking page, distinct from the browser's
in-place largest list.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ANALYSIS = ROOT / "LilaShift" / "FolderAnalysis.swift"
W6VIEWS = ROOT / "LilaShift" / "W6FileBrowserViews.swift"
NOTICES = ROOT / "THIRD_PARTY_NOTICES.md"


def read(path):
    return path.read_text(encoding="utf-8")


class FolderAnalysisWiringTests(unittest.TestCase):
    def test_analysis_shape(self):
        source = read(ANALYSIS)
        self.assertIn("struct FolderAnalysisReport", source)
        self.assertIn("static let topLimit = 100", source)
        self.assertIn("let largest: [LargestFile]", source)
        self.assertIn("let folderCount: Int", source)
        # Bounded walk, symlinks never followed, truncation
        # reported rather than hidden.
        self.assertIn("static let maximumFiles = 100_000", source)
        self.assertIn("values.isSymbolicLink != true", source)
        self.assertIn("truncated = true", source)
        # Unreadable roots fall back to the leased measurement
        # for totals and leave the ranking honestly empty.
        self.assertIn("leasedDirectoryMeasurement", source)
        self.assertIn("usedLeaseFallback", source)

    def test_page_wiring(self):
        source = read(ANALYSIS)
        self.assertIn("struct FolderAnalysisView: View", source)
        self.assertIn('L("Folder Analysis")', source)
        self.assertIn('L("Top 100 largest files")', source)
        self.assertIn('L("Analyze folder")', source)
        self.assertIn("FolderAnalysisView()", read(W6VIEWS))

    def test_notices(self):
        notices = read(NOTICES)
        self.assertIn("Folder deep analysis (design reference, GPL-3.0)", notices)
        self.assertIn("FolderAnalysis.swift", notices)


if __name__ == "__main__":
    unittest.main()
