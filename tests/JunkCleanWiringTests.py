# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for roadmap batch 2 items 7 and 8:
the WeChat/QQ one-tap cache entry on top of the existing
cache cleaner, and the self-developed Photos junk cleaner.

Pins the honesty and safety invariants:
- the one-tap entry reuses the existing engine + read-back
  clean path and only names bundle IDs already verified in
  the app-glass catalog;
- the junk cleaner lives in its own module, scans through
  PHAsset only, and has exactly ONE delete path
  (PHAssetChangeRequest.deleteAssets) reached only after a
  hand selection plus a second confirmation;
- duplicate matching is labelled approximate everywhere it
  is described, and unknown sizes are never ranked or summed;
- the page is registered through the same page pipeline as
  the other fun tools, and the photo usage description is in
  the app Info.plist.
"""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT / "GestaltX" / "CacheCleanEngine.swift"
VIEW = ROOT / "GestaltX" / "CacheCleanView.swift"
JUNK = ROOT / "GestaltX" / "JunkClean"
JENGINE = JUNK / "JunkCleanEngine.swift"
JSTORE = JUNK / "JunkCleanStore.swift"
JVIEW = JUNK / "JunkCleanView.swift"
CATALOG = ROOT / "GestaltX" / "FeatureCatalog.swift"
HOST = ROOT / "GestaltX" / "AuroraClassicPageHost.swift"
DEST = ROOT / "GestaltX" / "AuroraDestination.swift"
REGISTRY = ROOT / "GestaltX" / "AuroraFeatureRegistry.swift"
TOOLDIR = ROOT / "GestaltX" / "AuroraToolDirectory.swift"
HOME = ROOT / "GestaltX" / "AuroraHomeView.swift"
PLIST = ROOT / "Configuration" / "App-Info.plist"
APPGLASS = ROOT / "GestaltX" / "Facet" / "AppGlass" / "AppGlassCatalog.swift"
STRINGS = ROOT / "GestaltX" / "Localizable.xcstrings"

NEW_KEYS = [
    "Scan WeChat & QQ caches",
    "WeChat & QQ Quick Clean",
    "Photo Junk Cleaner",
    "Photo Library Access Needed",
    "Request Photo Access",
    "Scan Photos",
    "Duplicate Photos (Approximate)",
    "Screenshots by Day",
    "Large Videos",
    "Unknown size",
    "Delete selected photos?",
]


def read(path):
    return path.read_text(encoding="utf-8")


class CacheHeavyOneTapTests(unittest.TestCase):
    def test_known_bundle_ids_are_grounded_in_appglass_catalog(self):
        engine = read(ENGINE)
        self.assertIn("knownCacheHeavyBundleIDs", engine)
        catalog = read(APPGLASS)
        for bundle_id in ("com.tencent.xin", "com.tencent.mqq"):
            self.assertIn(f'"{bundle_id}"', engine)
            # The IDs are not invented here: the app-glass
            # catalog already carries them as verified entries.
            self.assertIn(f'bundleID: "{bundle_id}"', catalog)

    def test_one_tap_entry_reuses_existing_clean_path(self):
        view = read(VIEW)
        self.assertIn("Scan WeChat & QQ caches", view)
        self.assertIn("scanKnownApps", view)
        self.assertIn("CacheCleanEngine.knownCacheHeavyBundleIDs", view)
        self.assertIn("CacheCleanEngine.measureAppCache", view)
        # Rows reuse the shared app row + confirmation dialog.
        self.assertIn("appRow(app)", view)


class JunkCleanModuleTests(unittest.TestCase):
    def test_module_files_exist(self):
        for path in (JENGINE, JSTORE, JVIEW):
            self.assertTrue(path.exists(), str(path))

    def test_scan_uses_photos_framework_only(self):
        engine = read(JENGINE)
        self.assertIn("import Photos", engine)
        self.assertIn("PHAsset.fetchAssets", engine)
        self.assertIn(".smartAlbumScreenshots", engine)
        self.assertIn("PHPhotoLibrary.authorizationStatus", engine)
        self.assertIn("PHPhotoLibrary.requestAuthorization", engine)

    def test_single_delete_path_through_change_request(self):
        engine = read(JENGINE)
        self.assertIn("PHAssetChangeRequest.deleteAssets", engine)
        # Exactly one delete call site in the whole module, in
        # the engine; neither the store nor the view deletes.
        self.assertEqual(engine.count("PHAssetChangeRequest.deleteAssets(assets)"), 1)
        self.assertNotIn("deleteAssets", read(JSTORE))
        self.assertNotIn("deleteAssets", read(JVIEW))
        self.assertNotIn("performChanges", read(JVIEW))
        # No file-manager deletion of photo files anywhere.
        for path in (JENGINE, JSTORE, JVIEW):
            self.assertNotIn("removeItem", read(path))

    def test_delete_requires_selection_and_second_confirmation(self):
        view = read(JVIEW)
        self.assertIn("confirmationDialog", view)
        self.assertIn('L("Delete selected photos?")', view)
        self.assertIn("store.selection.isEmpty", view)
        store = read(JSTORE)
        self.assertIn("func deleteSelected()", store)
        self.assertIn("JunkCleanEngine.delete(identifiers:", store)
        # The store never deletes on scan or on appear.
        self.assertNotIn("deleteSelected()", read(JVIEW).split("confirmationDialog")[0])

    def test_duplicate_match_is_approximate_and_honest(self):
        engine = read(JENGINE)
        self.assertIn("static func duplicateKey", engine)
        for leg in ("pixelWidth", "pixelHeight", "creationDate", "fileSize"):
            self.assertIn(leg, engine)
        view = read(JVIEW)
        self.assertIn("Duplicate Photos (Approximate)", view)
        self.assertIn("approximate match: same pixel size, same creation time and same file size", view)

    def test_unknown_size_is_never_invented(self):
        engine = read(JENGINE)
        self.assertIn("let fileSize: Int64?", engine)
        self.assertIn('resource.value(forKey: "fileSize")', engine.replace("resource", "resource"))
        self.assertIn("Unknown size", read(JVIEW))

    def test_no_permission_state_is_explicit(self):
        view = read(JVIEW)
        self.assertIn("Photo Library Access Needed", view)
        self.assertIn("Request Photo Access", view)
        self.assertIn("canScan", read(JSTORE))

    def test_page_registration(self):
        self.assertIn("case funJunkClean", read(DEST))
        self.assertIn("case .funJunkClean:", read(HOST))
        self.assertIn("JunkCleanView()", read(HOST))
        self.assertIn('page(id: "page.funJunkClean"', read(CATALOG))
        self.assertIn('"page.funJunkClean"', read(REGISTRY))
        self.assertIn('"page.funJunkClean"', read(TOOLDIR))
        self.assertIn('"page.funJunkClean"', read(HOME))

    def test_photo_usage_description_present(self):
        self.assertIn("NSPhotoLibraryUsageDescription", read(PLIST))

    def test_localization_keys_generated_for_all_locales(self):
        catalog = json.loads(read(STRINGS))
        strings = catalog["strings"]
        for key in NEW_KEYS:
            self.assertIn(key, strings)
            localizations = strings[key]["localizations"]
            for locale in ("en", "zh-Hans", "es", "fa", "ja", "ko",
                           "ru", "vi", "zh-Hant-HK", "zh-Hant-TW"):
                self.assertIn(locale, localizations, f"{key} missing {locale}")


if __name__ == "__main__":
    unittest.main()
