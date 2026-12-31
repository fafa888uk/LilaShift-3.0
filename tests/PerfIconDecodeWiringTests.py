"""Wiring checks for PERF-AUDIT P2-3 (signing icon decode).

The enhance section and the batch page decoded the chosen
icon PNG inside body; the signing center republishes often,
so the decode repeated constantly. The image is now decoded
once per icon change into a state cache.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
VIEW = (ROOT / "GestaltX" / "Signing" / "SigningEnhanceView.swift").read_text(encoding="utf-8")


class PerfIconDecodeTests(unittest.TestCase):
    def test_bodies_no_longer_decode(self):
        self.assertNotIn("let image = UIImage(data: iconPNG)", VIEW)
        # Remaining decodes: the square-icon converter plus the
        # two once-per-change cache fills.
        self.assertEqual(VIEW.count("UIImage(data:"), 3)

    def test_decode_cache_tasks_exist(self):
        self.assertIn("iconPreview = draft.iconPNG.flatMap { UIImage(data: $0) }", VIEW)
        self.assertIn("iconPreview = iconPNG.flatMap { UIImage(data: $0) }", VIEW)
        self.assertEqual(VIEW.count("@State private var iconPreview: UIImage?"), 2)


if __name__ == "__main__":
    unittest.main()
