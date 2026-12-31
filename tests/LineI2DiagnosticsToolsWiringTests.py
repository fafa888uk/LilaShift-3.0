# SPDX-License-Identifier: GPL-3.0-only
"""Line I2 groups 9/14/15: advanced path tool, jailbreak check, paged reader."""
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
def read(p): return (ROOT/p).read_text(encoding="utf-8")
class T(unittest.TestCase):
    def setUp(self): self.s = read("LilaShift/LineI2DiagnosticsTools.swift")
    def test_path_tool(self):
        self.assertIn("Hotd0g.grant(path)", self.s); self.assertIn("Hotd0g.listDirectory(path)", self.s)
        self.assertIn("presetPaths", self.s); self.assertIn("High risk", self.s)
        self.assertIn("FacetLog.shared.append", self.s)
    def test_jailbreak(self):
        self.assertIn("enum JailbreakDetector", self.s); self.assertIn("suspiciousPaths", self.s)
    def test_reader(self):
        self.assertIn("pageSize = 6000", self.s); self.assertIn("localOnly", self.s)
    def test_wired_in_diagnostics_centre(self):
        v = read("LilaShift/DiagnosticsCentreView.swift")
        self.assertIn("AdvancedPathToolView(share: share)", v); self.assertIn("DiagnosticReaderView", v)
if __name__ == "__main__": unittest.main()
