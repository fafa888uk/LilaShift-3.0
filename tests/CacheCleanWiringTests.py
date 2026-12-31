# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the cache cleaner + storage
analysis (WQ Files design reference).

Pins the honesty and safety invariants so a merge cannot
silently weaken them:
- the write engine is its own type sharing only the lease
  channel, not bolted onto the read-only W6 browser types;
- the tier policy hard-excludes the never-touch list and the
  system data container in code, with no override path;
- cleaning measures before AND after (read-back) and only
  the read-back difference counts as freed space;
- crash-log cleaning covers the stable CrashReporter path;
- the 27.3 capability is labelled experimental, not gated
  away and not presented as fully supported;
- scanning is batched (pageSize) so the list cannot repeat
  the app-source catalog's giant-list stall;
- the page stays reachable as page.funCacheClean with the
  host still on FunCacheCleanView, and WQ Files is credited.
"""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT / "LilaShift" / "CacheCleanEngine.swift"
VIEW = ROOT / "LilaShift" / "CacheCleanView.swift"
FUNVIEWS = ROOT / "LilaShift" / "FunTools" / "FunToolsViews.swift"
CATALOG = ROOT / "LilaShift" / "FeatureCatalog.swift"
HOST = ROOT / "LilaShift" / "LilaShiftClassicPageHost.swift"
NOTICES = ROOT / "LilaShift" / "Licenses" / "ThirdPartyNotices.txt"


def read(path):
    return path.read_text(encoding="utf-8")


class CacheCleanWiringTests(unittest.TestCase):
    def test_engine_is_independent_and_uses_lease(self):
        engine = read(ENGINE)
        self.assertIn("enum CacheCleanEngine", engine)
        self.assertIn("GXCustomizationAccess.withLease", engine)
        self.assertNotIn("W6FileBrowserView", engine)
        self.assertNotIn("struct FunCacheCleaner", engine)

    def test_tier_policy_hard_exclusions(self):
        engine = read(ENGINE)
        self.assertIn("enum CacheCleanPolicy", engine)
        self.assertIn('safeRoots: [String] = ["Library/Caches", "tmp"]', engine)
        for token in ("spotlight", "keychain", "cloudkit", "cookies",
                      "httpstorages", "preferences", "database"):
            self.assertIn(f'"{token}"', engine)
        # The system data container is refused by absolute prefix.
        self.assertIn('"/var/containers/Data/System"', engine)
        self.assertIn("The system data container is never cleaned.", engine)
        # Tier classification exists and never-touch wins.
        self.assertIn("static func tier(forRelativePath", engine)
        self.assertIn("case neverTouch", engine)

    def test_clean_verifies_by_readback(self):
        engine = read(ENGINE)
        # Freed space only exists as before-minus-after.
        self.assertIn("var freedBytes: Int64", engine)
        self.assertIn("bytesBefore - bytesAfter", engine)
        self.assertIn("Read-back of %@ failed after cleaning.", engine)
        # Symlinks are never followed during purge.
        self.assertIn("lstat", engine)

    def test_crash_log_scope_is_the_stable_path(self):
        engine = read(ENGINE)
        self.assertIn('"/var/mobile/Library/Logs/CrashReporter"', engine)
        self.assertIn("static func cleanCrashLogs()", engine)

    def test_capability_labels_273_experimental(self):
        engine = read(ENGINE)
        self.assertIn("enum CacheCleanCapability", engine)
        self.assertIn("case experimental(String)", engine)
        self.assertIn("VersionSentinel.gatesFunction", engine)
        view = read(VIEW)
        self.assertIn("Experimental on this iOS version", view)
        self.assertIn("capability.isExperimental", view)

    def test_scan_is_batched_and_ranked(self):
        view = read(VIEW)
        self.assertIn("static let pageSize = 15", view)
        self.assertIn("Scan more apps", view)
        self.assertIn("totalCleanable", view)
        # Ranking is by measured size, descending.
        self.assertIn("total(of: $0) > total(of: $1)", view)

    def test_clean_actions_are_confirmed(self):
        view = read(VIEW)
        self.assertIn('L("Clean this app\'s cache?")', view)
        self.assertIn('L("Clean crash logs?")', view)
        self.assertIn("confirmationDialog", view)
        self.assertIn("Freed %@ (verified by read-back).", view)

    def test_media_directories_are_never_touched(self):
        # WQFiles v0.9.94 media protection: camera roll and
        # media-library stores are user data, not cache.
        engine = read(ENGINE)
        for token in ("dcim", "photodata", "itunes_control"):
            self.assertIn(f'"{token}"', engine)

    def test_minimum_size_filter(self):
        # WQFiles v0.9.95: apps below the selected size
        # threshold are hidden and never offered for cleaning.
        engine = read(ENGINE)
        self.assertIn("minimumSizeOptionsMB: [Int64] = [0, 1, 10, 50, 100, 500]",
                      engine)
        self.assertIn("static func passesMinimumSize", engine)
        view = read(VIEW)
        self.assertIn("Hide apps smaller than", view)
        self.assertIn("passesMinimumSize", view)
        self.assertIn("hiddenByMinimumSize", view)

    def test_page_wiring_unchanged_host(self):
        self.assertIn('page(id: "page.funCacheClean"', read(CATALOG))
        self.assertIn("case .funCacheClean: FacetToolHost", read(HOST))
        self.assertIn("FunCacheCleanView()", read(HOST))
        # The new sections are embedded in the existing page.
        self.assertIn("CacheCleanSections()", read(FUNVIEWS))

    def test_license_credit(self):
        # The tutorial half of this test went away with the
        # in-app tutorial removal (item 8); the WQ Files license
        # credit below is independent and stays.
        notices = read(NOTICES)
        self.assertIn("WQ Files", notices)
        self.assertIn("CacheCleanEngine.swift", notices)
        self.assertIn("kolbicz", notices)


if __name__ == "__main__":
    unittest.main()
