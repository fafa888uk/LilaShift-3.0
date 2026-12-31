"""Wiring checks for PERF-AUDIT P1-3 (tool group panels).

The tool directory wrapped each whole group grid in one
shadowed glass panel; the panel's shadow rasterized as a
single giant offscreen pass at group boundaries. Group panels
now use the shadowless backdrop form (same fill + rim).
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
TOKENS = (ROOT / "GestaltX" / "NativeDesignTokens.swift").read_text(encoding="utf-8")
TOOLS = (ROOT / "GestaltX" / "AuroraToolDirectory.swift").read_text(encoding="utf-8")


class PerfGroupPanelTests(unittest.TestCase):
    def test_backdrop_form_exists_and_skips_shadow(self):
        self.assertIn("func nativeGlassBackdrop(cornerRadius:", TOKENS)
        self.assertIn("var shadowed: Bool = true", TOKENS)
        self.assertIn("opaque || !shadowed ? 0 : 0.07", TOKENS)

    def test_group_rows_use_backdrop_not_panel(self):
        self.assertIn(".nativeGlassBackdrop(cornerRadius: 22)", TOOLS)
        rows = TOOLS.split("private func rows(_ features: [LilaFeature])")[1]
        rows = rows.split("private var searching")[0]
        self.assertNotIn(".nativeGlassPanel(", rows)


if __name__ == "__main__":
    unittest.main()
