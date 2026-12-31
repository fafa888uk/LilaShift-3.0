# SPDX-License-Identifier: GPL-3.0-only
"""Line I2 groups 11/12/13/16: reset, danger confirm, tmp registry, auto-respring."""
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
def read(p): return (ROOT/p).read_text(encoding="utf-8")
class T(unittest.TestCase):
    def setUp(self): self.s = read("LilaShift/LineI2Settings.swift")
    def test_danger_confirm(self):
        self.assertIn("DangerLongPressConfirmView", self.s); self.assertIn("holdSeconds: Double = 1.2", self.s)
        self.assertIn("Color.red", self.s)
        self.assertIn("DangerLongPressConfirmView(", read("LilaShift/OneClickRestore.swift"))
    def test_temp_registry(self):
        self.assertIn("enum TempSpaceRegistry", self.s); self.assertIn("sweepExpired", self.s)
        self.assertIn("TempSpaceRegistry.register(directory)", read("LilaShift/TemporaryExport.swift"))
    def test_reset(self):
        self.assertIn("enum AppDataReset", self.s); self.assertIn("performIfScheduled", self.s)
        self.assertIn("AppDataReset.performIfScheduled()", read("LilaShift/LilaShiftApp.swift"))
        self.assertIn("NOT rolled back", self.s)
        self.assertIn("LineI2SettingsSection()", read("LilaShift/SystemSettingsView.swift"))
    def test_auto_respring(self):
        self.assertIn('"lila.autoRespringAfterApply"', self.s)
        self.assertIn("AutoRespringGate.enabled", read("LilaShift/GestaltManager.swift"))
if __name__ == "__main__": unittest.main()
