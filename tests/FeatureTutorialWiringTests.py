# SPDX-License-Identifier: GPL-3.0-only
"""Static coverage checks for the feature tutorial "?" button.

Mirrors FeatureTutorialTests.swift for environments without Xcode:
every catalog item (presets + pages) and every registry feature
(dashboard hubs + hand-written extras) must have a complete bundled
tutorial in GestaltX/FeatureTutorials.json, with no orphans.
"""
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def required_ids():
    catalog = read("GestaltX/FeatureCatalog.swift")
    pages = re.findall(r'page\(id: "([^"]+)"', catalog)

    preset_src = read("GestaltX/PresetCatalog.swift")
    presets = set(re.findall(r'"([\w.]+)": PresetContent\(', preset_src))
    presets.update(re.findall(
        r'featureID: "(lockScreenText|preset\.[\w]+)"', preset_src))
    if "FeatureEligibilityEvaluator.wapiFeatureID" in preset_src:
        presets.add("wapi")
    # Excluded from PresetCatalog.all in build(): keep-only / blocked.
    presets.discard("siriOnDevice")
    presets.discard("modelNumber")

    dash_src = read("GestaltX/DashboardV3.swift")
    case_line = re.search(
        r'enum DashboardV3Destination[^{]*\{.*?\n    case ([\w, ]+)\n',
        dash_src, re.S).group(1)
    dash = {"dash." + name.strip() for name in case_line.split(",")}

    registry = read("GestaltX/AuroraFeatureRegistry.swift")
    extras = set(re.findall(r'tutorialID: "([\w.]+)"', registry))

    return set(pages) | presets | dash | extras


class FeatureTutorialWiringTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.doc = json.loads(read("GestaltX/FeatureTutorials.json"))
        cls.tutorials = cls.doc["tutorials"]

    def test_every_feature_has_a_tutorial(self):
        required = required_ids()
        self.assertEqual(required - set(self.tutorials), set(),
                         "features without tutorials")

    def test_no_orphan_tutorials(self):
        self.assertEqual(set(self.tutorials) - required_ids(), set(),
                         "tutorials no feature points at")

    def test_tutorial_sections_complete(self):
        for fid, entry in self.tutorials.items():
            for field in ("title", "purpose", "expected", "troubleshooting"):
                self.assertTrue(entry[field].strip(), f"{fid}.{field}")
            self.assertGreaterEqual(len(entry["steps"]), 2, fid)
            self.assertTrue(all(step.strip() for step in entry["steps"]), fid)

    def test_tutorial_id_is_a_required_registry_field(self):
        registry = read("GestaltX/AuroraFeatureRegistry.swift")
        self.assertIn("let tutorialID: String", registry)
        self.assertIn("tutorialID: item.tutorialID", registry)
        catalog = read("GestaltX/FeatureCatalog.swift")
        self.assertIn("let tutorialID: String", catalog)

    def test_button_wiring(self):
        # Shared entry link (home / tools / search / favorites /
        # profile / beautify / wallpaper) plus the catalog rows.
        root = read("GestaltX/AuroraRootView.swift")
        self.assertIn("LilaTutorialButton(featureID: feature.tutorialID", root)
        catalog_views = read("GestaltX/FeatureCatalogViews.swift")
        self.assertEqual(catalog_views.count("LilaTutorialButton("), 2)
        preset_views = read("GestaltX/PresetCatalogViews.swift")
        self.assertIn("LilaTutorialButton(featureID: entry.featureID", preset_views)
        tutorial = read("GestaltX/FeatureTutorial.swift")
        self.assertIn("presentationDetents([.medium, .large])", tutorial)
        self.assertIn('forResource: "FeatureTutorials"', tutorial)

    def test_button_inside_card_not_floating_beside_it(self):
        # Cards overlay "?" in their own top-trailing corner; only
        # panel rows keep it beside the row. A plain HStack for
        # cards put "?" outside the card in the grid gap.
        root = read("GestaltX/AuroraRootView.swift")
        self.assertIn("ZStack(alignment: .topTrailing)", root)
        self.assertIn("pressKind == .row", root)
        # LilaFeatureCard renders on Home only, and Home cards no
        # longer carry a "?" (58000063), so its chevron no longer
        # reserves the corner for an overlaid button.
        design = read("GestaltX/AuroraDesignSystem.swift")
        self.assertEqual(design.count("disclosure.padding(.trailing, 40)"), 0)

    def test_home_has_no_tutorial_buttons_or_card_summaries(self):
        # 58000063 user request: tutorials live under
        # 我的 → 使用教程, so Home shows icon + name only — no
        # "?" buttons on any home card/row variant and no visible
        # summary line on the home feature card.
        home = read("GestaltX/AuroraHomeView.swift")
        self.assertNotIn("LilaTutorialButton(", home)
        self.assertEqual(home.count("tutorialPlacement: .hidden"), 7)
        self.assertNotIn("padding(.trailing, 40)", home)
        design = read("GestaltX/AuroraDesignSystem.swift")
        self.assertNotIn("Text(feature.summary)", design)
        self.assertIn("accessibilityHint(feature.summary", design)


if __name__ == "__main__":
    unittest.main()
