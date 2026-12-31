#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Naming ruling (6.4.10): the feature is called Apple 智能
everywhere; 国行强开 survives as the home subtitle and in
the page title Apple 智能（国行强开）. The old standalone
names (China AI as a feature title) are retired through the
localization pipeline, and the previous name stays findable
through search synonyms only.
"""

import json
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
GEN = (ROOT / "scripts" / "generate_localization.py").read_text(encoding="utf-8")
DASH = (ROOT / "GestaltX" / "DashboardV3.swift").read_text(encoding="utf-8")
REGISTRY = (ROOT / "GestaltX" / "AuroraFeatureRegistry.swift").read_text(encoding="utf-8")
ESIM = (ROOT / "GestaltX" / "ESIMWizard.swift").read_text(encoding="utf-8")
CATALOG = json.loads((ROOT / "GestaltX" / "Localizable.xcstrings").read_text(encoding="utf-8"))


def zh(key):
    entry = CATALOG["strings"][key]["localizations"]
    return entry["zh-Hans"]["stringUnit"]["value"]


class AIRenameTests(unittest.TestCase):
    def test_catalog_carries_the_new_names(self):
        self.assertEqual(zh("Apple Intelligence"), "Apple 智能")
        self.assertEqual(zh("China AI"), "Apple 智能（国行强开）")
        self.assertEqual(zh("Enable China AI"), "启用 Apple 智能")

    def test_generator_table_is_the_source(self):
        self.assertIn("Apple Intelligence\tApple 智能", GEN)
        self.assertIn("China AI\tApple 智能（国行强开）", GEN)

    def test_page_title_carries_both_names(self):
        self.assertIn('LilaCopy.localized("Apple 智能（国行强开）", "Apple Intelligence (China Unlock)")', DASH)

    def test_old_name_survives_only_as_a_search_synonym(self):
        self.assertIn('"国行强开", "强开 AI"', REGISTRY)
        self.assertIn("Apple 智能（国行强开）有关", ESIM)


if __name__ == "__main__":
    unittest.main()
