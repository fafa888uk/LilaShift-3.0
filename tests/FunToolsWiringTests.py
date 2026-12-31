# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the nine Fun Tools home entries."""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IDS = [
    "page.funRingtone", "page.funContainers", "page.funCacheClean",
    "page.funCameraPro", "page.funMetalHUD", "page.funClockFreeze",
    "page.funDataMigration", "page.funDuplicates", "page.funWiFiShare",
]
VIEWS = [
    "FunRingtoneView", "FunContainersView", "FunCacheCleanView",
    "FunCameraProView", "FunMetalHUDView", "FunClockFreezeView",
    "FunMigrationView", "FunDuplicatesView", "FunWiFiShareView",
]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class FunToolsWiringTests(unittest.TestCase):
    def test_catalog_home_registry_route_wiring(self):
        catalog = read("LilaShift/FeatureCatalog.swift")
        home = read("LilaShift/LilaShiftHomeView.swift")
        registry = read("LilaShift/LilaShiftFeatureRegistry.swift")
        dest = read("LilaShift/LilaShiftDestination.swift")
        host = read("LilaShift/LilaShiftClassicPageHost.swift")
        for page_id in IDS:
            self.assertIn(f'page(id: "{page_id}"', catalog, page_id)
            self.assertIn(f'"{page_id}"', home, page_id)
            self.assertIn(f'"{page_id}"', registry, page_id)
            self.assertIn("case " + page_id.split(".")[1], dest, page_id)
        for view in VIEWS:
            self.assertIn(view + "()", host, view)
        self.assertIn('"page.appGlass"', home)
        self.assertIn('id: "experimental"', home)

    def test_safety_invariants_present(self):
        core = read("LilaShift/FunTools/FunToolsCore.swift")
        views = read("LilaShift/FunTools/FunToolsViews.swift")
        server = read("LilaShift/FunTools/FunWiFiServer.swift")
        # Cache cleaning only ever touches cache roots + protection.
        self.assertIn('cacheRoots = ["Library/Caches", "tmp"]', core)
        self.assertIn("protectedNameFragments", core)
        # Migration: manifest hash, backup, rollback.
        self.assertIn("sha256", core)
        self.assertIn("rolled back", core)
        # Duplicates: never delete every copy.
        self.assertIn("survivors.isEmpty", core)
        # Ringtone honesty: appearance not guaranteed.
        self.assertIn("not guaranteed", views)
        # Deletions confirm in UI; Wi-Fi PIN gate + stop on disappear.
        self.assertGreaterEqual(views.count("confirmationDialog"), 6)
        self.assertIn("PIN required", server)
        self.assertIn("server.stop()", views)
        # Preference switches reuse catalogued keys via PlistStore.
        for key in ("CAMUserPreferenceEnableHistogram", "MetalForceHudEnabled",
                    "SBDisableClockIconSecondsHand"):
            self.assertIn(key, core)

    def test_library_grant_and_toggle_rollback(self):
        # Regression (2026-12-21 device): Metal HUD / clock
        # freeze toggles failed with "Library grant failed:
        # the sandbox extension could not be consumed" and the
        # switch stayed showing on. Grant must consume saved
        # tokens first, cache granted roots (an extension can
        # only be consumed once), and toggles must roll back.
        hotd0g = read("LilaShift/Facet/Core/Hotd0g.swift")
        shim = read("LilaShift/Facet/Access/Hotd0gShim.m")
        plist = read("LilaShift/Facet/Core/PlistStore.swift")
        views = read("LilaShift/FunTools/FunToolsViews.swift")
        adjust = read("LilaShift/SystemAdjust/SystemAdjust.swift")
        self.assertIn("consumeSavedTokens()", hotd0g.split("static func grant")[1])
        self.assertIn("grantedRoots", hotd0g)
        self.assertIn("lastConsumedSignature", hotd0g)
        self.assertIn("HasGrantedAncestor", shim)
        self.assertIn("already accessible", shim)
        self.assertIn("Hotd0g.write(path, data)", plist)
        self.assertIn("授权阶段", plist)
        self.assertIn("states[item.key] = previous", views)
        self.assertIn("states[item.key] = previous", adjust)

    def test_localization_covers_catalog_titles(self):
        strings = json.loads(read("LilaShift/Localizable.xcstrings"))["strings"]
        for title in ("System Ringtone Import", "App Container Manager",
                      "True Cache Cleaner", "Camera Pro Switches",
                      "Metal Performance HUD", "Freeze Clock Second Hand",
                      "App Data Migration", "Duplicate File Finder",
                      "Wi-Fi File Sharing"):
            self.assertIn(title, strings, title)
            loc = strings[title]["localizations"]
            for lang in ("en", "zh-Hans", "zh-Hant-TW", "ja", "ko",
                         "es", "vi", "ru", "fa"):
                self.assertIn(lang, loc, (title, lang))


if __name__ == "__main__":
    unittest.main()
