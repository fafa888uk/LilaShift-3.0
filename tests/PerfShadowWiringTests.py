"""Wiring checks for PERF-AUDIT P1-2 (scroll shadow grade).

Every glass card funnels into NativeGlassPanel. Panels inside
a scrolling container now render the list-grade shadow
(radius 3 / y 1) instead of the standing wide shadow
(radius 12 / y 5); the home and tools scroll paths opt in.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
TOKENS = (ROOT / "GestaltX" / "NativeDesignTokens.swift").read_text(encoding="utf-8")
HOME = (ROOT / "GestaltX" / "AuroraHomeView.swift").read_text(encoding="utf-8")
TOOLS = (ROOT / "GestaltX" / "AuroraToolDirectory.swift").read_text(encoding="utf-8")


class PerfShadowTests(unittest.TestCase):
    def test_shadow_grade_branches_on_scroll_scope(self):
        self.assertIn("radius: scrollingCards ? 3 : 12, y: scrollingCards ? 1 : 5", TOKENS)
        self.assertIn("@Environment(\\.lilaScrollingCards) private var scrollingCards", TOKENS)

    def test_scroll_scope_environment_exists(self):
        self.assertIn("func lilaScrollingCards() -> some View", TOKENS)
        self.assertIn("LilaScrollingCardsKey", TOKENS)

    def test_home_and_tools_opt_in(self):
        self.assertIn(".lilaScrollingCards()", HOME)
        self.assertIn(".lilaScrollingCards()", TOOLS)


if __name__ == "__main__":
    unittest.main()
