"""Wiring checks for PERF-AUDIT P2-1 (home header surface).

The home header used to swap a live .regularMaterial in and
out at the scroll threshold, rebuilding the blur chain
mid-scroll. The surface is now permanently mounted with only
its opacity following the scroll position.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
HOME = (ROOT / "GestaltX" / "AuroraHomeView.swift").read_text(encoding="utf-8")


class PerfHeaderTests(unittest.TestCase):
    def test_no_live_material_swap_on_home_header(self):
        header = HOME.split(".safeAreaInset(edge: .top")[1].split(".task(id: searchRequest)")[0]
        self.assertNotIn(".regularMaterial", header)
        self.assertIn(".opacity(scrolledUnderHeader ? 0.92 : 0)", header)


if __name__ == "__main__":
    unittest.main()
