# SPDX-License-Identifier: GPL-3.0-only
"""Line I2 group 10: PlistStore rollback failure is explicit."""
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
def read(p): return (ROOT/p).read_text(encoding="utf-8")
class T(unittest.TestCase):
    def test_rollback_failure_explicit(self):
        s = read("LilaShift/Facet/Core/PlistStore.swift")
        self.assertIn("rollbackFailed", s); self.assertIn("Restore failed:", s)
        # byte-equality deviation comment retained
        self.assertIn("cfprefsd may normalize the file", s)
if __name__ == "__main__": unittest.main()
