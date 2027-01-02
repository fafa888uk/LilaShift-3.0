# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the hub self-reference rule.

Device evidence (2027-01-02 21:05, iPhone18,4 / iOS 27.0.1):
the Beautify hub page listed "美化中心" (Beautify Center)
inside its own Recent section, and tapping it pushed another
copy of the same page, nesting without bound.

Verdict pinned here: the hub's own catalog was never the
problem — BeautifyCatalog holds no entry targeting the hub.
The self-reference came from the hub's shortcut sections
(Favorites / Recent), which resolved the shared usage stores
verbatim. Opening the hub records the hub's own id in the
recent store (the classic host records every opened
destination), so the hub assembled itself as its own child.

Fix pinned here: the exclusion lives in the registry's
assembly layer — `features(ids:excludingDestination:)`
filters by destination, so the hub's own id and any alias
resolving to the hub are dropped — and the beautify hub's
two shortcut sections resolve through it. The writer side
(recording use) is deliberately untouched: the hub must keep
appearing in Home's and Tools' recent lists, just never in
its own.

Sweep pins for the other hubs checked in the same pass:
- the network catalog already excludes its own root
  (`.networkHub`) and keeps doing so;
- the Watch area links only to child pages, never to
  itself;
- the creation-studio shelf (which legitimately lists the
  wallpaper studio) stays gated to the Create tab, so the
  studio page itself never renders it.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REGISTRY = ROOT / "GestaltX" / "AuroraFeatureRegistry.swift"
BEAUTIFY = ROOT / "GestaltX" / "BeautifyCenter.swift"
TOOL_DIRECTORY = ROOT / "GestaltX" / "AuroraToolDirectory.swift"
CLASSIC_HOST = ROOT / "GestaltX" / "AuroraClassicPageHost.swift"
WATCH_VIEW = ROOT / "GestaltX" / "WatchGestalt" / "WatchGestaltView.swift"
WALLPAPER_LIBRARY = ROOT / "GestaltX" / "WallpaperLibraryViews.swift"
STUDIO_VIEW = ROOT / "GestaltX" / "W9WallpaperStudioView.swift"


def read(path):
    return path.read_text(encoding="utf-8")


def aliases(registry_text):
    """Parse the registry's alias map (old id -> canonical id)."""
    start = registry_text.index("static let aliases")
    end = registry_text.index("\n    ]", start)
    block = registry_text[start:end]
    return dict(re.findall(r'"([^"]+)":\s*"([^"]+)"', block))


def canonical(aliases_map, feature_id):
    return aliases_map.get(feature_id, feature_id)


class HubSelfReferenceWiringTests(unittest.TestCase):
    def test_registry_assembly_excludes_by_destination(self):
        registry = read(REGISTRY)
        self.assertIn(
            "static func features(ids: [String], excludingDestination destination: AuroraDestination?)",
            registry)
        self.assertIn(
            "return resolved.filter { $0.auroraDestination != destination }",
            registry)

    def test_beautify_shortcut_sections_use_the_exclusion(self):
        beautify = read(BEAUTIFY)
        favorites = beautify[beautify.index("private var favoritesSection"):]
        favorites = favorites[:favorites.index("private var recentSection")]
        recent = beautify[beautify.index("private var recentSection"):]
        recent = recent[:recent.index("private func featureRows")]
        for section in (favorites, recent):
            self.assertIn("LilaFeatureRegistry.features(", section)
            self.assertIn("excludingDestination: .beautify", section)
        self.assertGreaterEqual(
            beautify.count("excludingDestination: .beautify"), 2)

    def test_beautify_catalog_has_no_self_target(self):
        beautify = read(BEAUTIFY)
        alias_map = aliases(read(REGISTRY))
        targets = re.findall(r'targetID:\s*"([^"]+)"', beautify)
        self.assertGreater(len(targets), 20)
        for target in targets:
            self.assertNotEqual(canonical(alias_map, target), "page.beautify",
                                f"BeautifyCatalog entry targets the hub itself: {target}")

    def test_recording_use_writer_side_untouched(self):
        # The fix is on the assembly side; opening a page must
        # keep recording it, or Home/Tools recent lists break.
        host = read(CLASSIC_HOST)
        self.assertIn("LilaUsageStore.recordingUse(of: id, in: recentRaw)", host)

    def test_network_catalog_keeps_its_own_root_exclusion(self):
        directory = read(TOOL_DIRECTORY)
        self.assertIn(
            "LilaFeatureRegistry.search(query, category: .network).filter { $0.auroraDestination != .networkHub }",
            directory)

    def test_watch_area_never_links_to_itself(self):
        watch = read(WATCH_VIEW)
        # The only mention of the view's own name is its
        # declaration; no row navigates back into it.
        self.assertEqual(watch.count("WatchGestaltView"), 1)
        self.assertIn("struct WatchGestaltView", watch)

    def test_studio_shelf_stays_tab_only(self):
        library = read(WALLPAPER_LIBRARY)
        self.assertIn("guard showsStudioTools else { return [] }", library)
        self.assertIn("showsStudioTools: true", library)
        studio = read(STUDIO_VIEW)
        self.assertIn("never to another copy of the studio tab", studio)
        self.assertNotIn("LilaStudioShelf", studio)


if __name__ == "__main__":
    unittest.main()
