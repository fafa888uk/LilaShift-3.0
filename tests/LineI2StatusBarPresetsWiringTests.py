# SPDX-License-Identifier: GPL-3.0-only
"""Line I2 groups 3-4: status bar presets + settings transfer."""
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
def read(p): return (ROOT/p).read_text(encoding="utf-8")
class T(unittest.TestCase):
    def test_presets_store(self):
        s = read("LilaShift/Facet/Core/StatusBarPresets.swift")
        self.assertIn("enum StatusBarPresetStore", s); self.assertIn("statusBar-presets.json", s)
        self.assertIn("static func delete(id: UUID)", s)
    def test_transfer_validation(self):
        s = read("LilaShift/Facet/Core/StatusBarPresets.swift")
        self.assertIn("maxBytes = 2 * 1024 * 1024", s); self.assertIn("currentFormatVersion = 1", s)
        self.assertIn("unknownTweakKey", s); self.assertIn("applyTweakPreferences", s)
    def test_ui_wiring(self):
        v = read("LilaShift/Facet/App/StatusBarTool.swift")
        self.assertIn("Save as Preset", v); self.assertIn("PortableSettingsCodec.validate(data)", v)
        self.assertIn("fileExporter", v); self.assertIn("fileImporter", v)
if __name__ == "__main__": unittest.main()
