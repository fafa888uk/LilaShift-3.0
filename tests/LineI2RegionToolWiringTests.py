# SPDX-License-Identifier: GPL-3.0-only
"""Line I2 group 8: Region tool page (1-3) + EU eligibility (3-13)."""
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
def read(p): return (ROOT/p).read_text(encoding="utf-8")
class T(unittest.TestCase):
    def test_fifteen_countries(self):
        c = read("LilaShift/Capabilities.swift")
        for code in ('"US"','"JP"','"CN"','"HK"','"TW"','"KR"','"UK"','"DE"','"FR"','"CA"','"AU"','"SG"','"IN"','"VN"','"AE"'):
            self.assertIn(f'id: {code}', c)
    def test_page(self):
        v = read("LilaShift/RegionToolView.swift")
        self.assertIn("RegionToolOriginalStore", v); self.assertIn("model.regionID = preset.id", v)
        self.assertIn("Unavailable", v)  # EU eligibility honestly labelled
        self.assertIn("RegionToolView()", read("LilaShift/ContentView.swift"))
if __name__ == "__main__": unittest.main()
