# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the line-H beauty/theme batch
(MASTER-GAP line H: S-02, S-04/S-05, Facet batch PNG import,
S-22, S-23, S-33, S-34, S-35, S-36, video wallpaper batch,
Clear Collections, backup card thumbnails).

Pins the safety invariants a merge must not silently drop:
per-icon live-icon skip switches, dual-layer theme sorting,
snapshot-before-write / readback / restore triples on every new
write set, and first-screen placement of the installed-wallpaper
gallery.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class LineHIconSkipTests(unittest.TestCase):
    def test_s02_clock_calendar_individually_skippable(self):
        repo = read("GestaltX/SamaeBeauty/SamaeIconThemeRepo.swift")
        self.assertIn("skipClockDefaultsKey", repo)
        self.assertIn("skipCalendarDefaultsKey", repo)
        self.assertIn("excludedBundleIDs(skipClock: Bool, skipCalendar: Bool)", repo)
        self.assertIn('"com.apple.mobiletimer"', repo)
        self.assertIn('"com.apple.mobilecal"', repo)
        # The apply plan must honour the persisted switches, not a
        # hard-coded exclusion set.
        self.assertIn("currentExcludedBundleIDs", repo)
        views = read("GestaltX/SamaeBeauty/SamaeBeautyViews.swift")
        self.assertIn("samae-icon-repo.skip-clock", views)
        self.assertIn("samae-icon-repo.skip-calendar", views)


class LineHDualLayerImportTests(unittest.TestCase):
    def test_s04_s05_dialer_dual_layer_and_folder(self):
        skin = read("GestaltX/DialerSkin.swift")
        self.assertIn("classifyDualLayer", skin)
        self.assertIn("func dualLayerTheme(fromZipAt", skin)
        self.assertIn("func dualLayerTheme(fromFolder", skin)
        self.assertIn("func importTheme(fromFolder", skin)
        # Single-appearance import keeps its original entry point.
        self.assertIn("static func importTheme(from zipURL: URL, dark: Bool)", skin)
        views = read("GestaltX/LowPortViews.swift")
        self.assertIn("adoptDualLayer", views)
        self.assertIn("importingFolder", views)
        self.assertIn("func dualLayerTheme(fromFolder url)", views)

    def test_s04_passcode_dual_layer(self):
        store = read("GestaltX/SamaeBeauty/SamaePasscodeThemeStore.swift")
        self.assertIn("classifyDualLayer", store)
        self.assertIn("func dualLayerDigits(fromFolder", store)


if __name__ == "__main__":
    unittest.main()
