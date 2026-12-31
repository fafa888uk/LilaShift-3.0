# SPDX-License-Identifier: GPL-3.0-only
"""Line I2 group 2: Gester items wiring."""
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
def read(p): return (ROOT/p).read_text(encoding="utf-8")
class T(unittest.TestCase):
    def test_custom_subtype(self):
        v = read("LilaShift/ContentView.swift")
        self.assertIn("customSubtypeText", v); self.assertIn("model.subtype = value", v)
    def test_store_demo_preset(self):
        c = read("LilaShift/Capabilities.swift")
        self.assertIn('"storeDemo"', c); self.assertIn("aadL+4GFBDe6DdsUD2HGGw", c)
if __name__ == "__main__": unittest.main()
