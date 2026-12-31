"""Wiring checks for PERF-AUDIT P2-4 (liquid glass custom page).

Only the agreed notch: the preview surface drops its live
materials for a pre-composited gradient, and the fine-tuning
sliders commit on release instead of republishing the model
on every drag tick.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
TOOL = (ROOT / "GestaltX" / "Facet" / "App" / "LiquidGlassCustomTool.swift").read_text(encoding="utf-8")


class PerfGlassCustomTests(unittest.TestCase):
    def test_preview_surface_has_no_live_material(self):
        surface = TOOL.split("private func surface(")[1]
        self.assertNotIn(".ultraThinMaterial)", surface)
        self.assertNotIn(".ultraThinMaterial.opacity", surface)
        self.assertIn("Pre-composited frost", surface)

    def test_sliders_commit_on_release(self):
        self.assertIn("private struct GlassSliderRow: View", TOOL)
        self.assertIn("onEditingChanged", TOOL)
        self.assertNotIn("private func sliderRow(", TOOL)
        self.assertEqual(TOOL.count("GlassSliderRow("), 2)


if __name__ == "__main__":
    unittest.main()
