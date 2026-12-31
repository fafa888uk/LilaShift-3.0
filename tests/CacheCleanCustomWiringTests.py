# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the cache-cleaner enhancements
(W-22): custom folders added by long-press in two modes and
stored per app identity, the Large Caches / Select All /
Invert / None selection sets, and the per-app cleaning log.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CUSTOM = ROOT / "LilaShift" / "CacheCleanCustom.swift"
VIEW = ROOT / "LilaShift" / "CacheCleanView.swift"
W6VIEWS = ROOT / "LilaShift" / "W6FileBrowserViews.swift"
NOTICES = ROOT / "THIRD_PARTY_NOTICES.md"


def read(path):
    return path.read_text(encoding="utf-8")


class CacheCleanCustomWiringTests(unittest.TestCase):
    def test_rule_stores_app_identity_not_absolute_path(self):
        custom = read(CUSTOM)
        self.assertIn("enum CacheCleanCustomMode", custom)
        self.assertIn("case alwaysSelect", custom)
        self.assertIn("case selectByHand", custom)
        self.assertIn("struct CacheCleanCustomRule", custom)
        self.assertIn("let bundleID: String", custom)
        self.assertIn("let relativePath: String", custom)
        # Rules resolve the container from the bundle ID at use
        # time, so a container move cannot strand them.
        view = read(VIEW)
        self.assertIn("first(where: { $0.bundleID == rule.bundleID })", view)
        self.assertIn("alwaysSelectedPaths", view)

    def test_long_press_entry_in_cross_app_browser(self):
        views = read(W6VIEWS)
        self.assertIn("Menu(L(\"Add to Cache Cleaner\"))", views)
        self.assertIn('L("Always select")', views)
        self.assertIn('L("Select by hand")', views)
        self.assertIn("CacheCleanCustomRuleStore.add(CacheCleanCustomRule(", views)
        self.assertIn(".contextMenu", views)

    def test_selection_sets(self):
        custom = read(CUSTOM)
        self.assertIn("static let largeCacheThresholdBytes: Int64 = 50 * 1024 * 1024",
                      custom)
        self.assertIn("static func largeCaches(totals:", custom)
        self.assertIn("static func invert(ids:", custom)
        self.assertIn("static func selectAll(ids:", custom)
        self.assertIn("static func selectNone()", custom)
        view = read(VIEW)
        for key in ("Select All", "Invert selection", "Clear selection",
                    "Large caches over 50 MB", "Clean selected"):
            self.assertIn(f'L("{key}")', view)
        # Always-select apps join the selection after a scan;
        # by-hand folders never auto-join.
        self.assertIn("selection.insert(app.bundleID)", view)

    def test_cleaning_log_per_app(self):
        custom = read(CUSTOM)
        self.assertIn("struct CacheCleanLogEntry", custom)
        self.assertIn("let freedBytes: Int64", custom)
        self.assertIn("enum CacheCleanLogStore", custom)
        self.assertIn("static func freedTotalsByApp", custom)
        view = read(VIEW)
        self.assertIn('L("Cleaning log")', view)
        self.assertIn("CacheCleanLogStore.append(CacheCleanLogEntry(", view)
        # Custom-folder cleans go through the engine's tiered
        # path, not a new delete path.
        self.assertIn("CacheCleanEngine.cleanFolder(", view)

    def test_custom_section_and_notices(self):
        view = read(VIEW)
        self.assertIn('L("Custom cache folders")', view)
        self.assertIn('L("No custom cache folders yet.', view)
        self.assertIn("CacheCleanCustom.swift", read(NOTICES))


if __name__ == "__main__":
    unittest.main()
