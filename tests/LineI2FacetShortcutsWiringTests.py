# SPDX-License-Identifier: GPL-3.0-only
"""Line I2 groups 5-6: Facet shortcut intents + file gate keys."""
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
def read(p): return (ROOT/p).read_text(encoding="utf-8")
class T(unittest.TestCase):
    def test_four_intents(self):
        s = read("LilaShift/Shortcuts/FacetBadgeShortcuts.swift")
        for name in ("ClearAllAppBadgesIntent","ClearAppBadgeIntent","RefreshSpringBoardIntent","ClearBadgesAndRespringIntent"):
            self.assertIn(f"struct {name}: AppIntent", s)
        self.assertIn("BadgeStore.shared.clearAllBadges", s); self.assertIn("BadgeStore.shared.setBadge", s)
        self.assertIn("RefreshSpringBoardRequest.key", s)
    def test_provider_and_consumer(self):
        self.assertIn("ClearBadgesAndRespringIntent()", read("LilaShift/NetworkHub/NetworkHubShortcuts.swift"))
        self.assertIn("module.respring()", read("LilaShift/Facet/App/FacetModule.swift"))
    def test_file_gate(self):
        s = read("LilaShift/Shortcuts/FacetBadgeShortcuts.swift")
        self.assertIn('"lila.shortcuts.fileReadEnabled"', s); self.assertIn('"lila.shortcuts.fileWriteEnabled"', s)
        self.assertIn("FileShortcutGate.readKey", read("LilaShift/Shortcuts/ShortcutsActionsView.swift"))
if __name__ == "__main__": unittest.main()
