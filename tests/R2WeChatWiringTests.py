# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for round-2 line 4 (WeChat insert + Duo
search reconciliation + sideload update tracking).

The Swift engine tests live in tests/WeChatExptInsertTests.swift
and tests/SideloadUpdateCoreTests.swift and need Xcode; these
checks run anywhere and pin the registration steps, the insert
path's safety invariants, the single Duo-search key, the license
registration and the badge state-machine wording so a merge
cannot silently drop them.
"""
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class WeChatInsertWiringTests(unittest.TestCase):
    def test_engine_insert_is_separate_from_write(self):
        engine = read("LilaShift/Facet/AppGlass/WeChatExptEngine.swift")
        self.assertIn("static func insert(key: String, value: String,", engine)
        self.assertIn("case alreadyPresent(String)", engine)
        self.assertIn("static let insertExptId: UInt32 = 0x7FFF_FFF0", engine)
        self.assertIn("static func verifyInsertion(", engine)
        # The regular write path keeps its own strategies.
        self.assertIn('strategy: "created dedicated item"', engine)
        self.assertIn('strategy: "inserted new item"', engine)

    def test_store_insert_backs_up_verifies_and_rolls_back(self):
        store = read("LilaShift/Facet/AppGlass/AppGlassStore.swift")
        self.assertIn("insertWeChatLiquidGlass", store)
        self.assertIn("backupWeChatFilesForInsert", store)
        self.assertIn("weChatExptDirectoriesIncludingUnstarted", store)
        self.assertIn("verifyInsertion(", store)

    def test_insert_ui_is_separate_and_labelled_experimental(self):
        view = read("LilaShift/Facet/AppGlass/AppGlassView.swift")
        self.assertIn("func insertWeChat()", view)
        self.assertIn("Insert for Accounts Without the Experiment (Experimental)", view)


class DuoSearchReconciliationTests(unittest.TestCase):
    KEY = "clicfg_ios_websearch_duo_new_style"

    def test_key_present_exactly_once_as_own_lab_feature(self):
        lab = read("LilaShift/Facet/AppGlass/WeChatLab.swift")
        self.assertEqual(lab.count(self.KEY), 2)  # feature id + its single key
        self.assertIn(f'WeChatLabFeature(id: "{self.KEY}"', lab)
        # It is not bundled into the liquid-glass feature's keys.
        glass = re.search(
            r'id: "clicfg_ios26_redesign_enabled".*?keys: \[([^\]]+)\]', lab, re.S)
        self.assertNotIn(self.KEY, glass.group(1))


class SideloadUpdatesWiringTests(unittest.TestCase):
    def test_page_registered_in_all_four_steps(self):
        self.assertIn('page(id: "page.sideloadUpdates"', read("LilaShift/FeatureCatalog.swift"))
        self.assertIn("case sideloadUpdates", read("LilaShift/LilaShiftDestination.swift"))
        host = read("LilaShift/LilaShiftClassicPageHost.swift")
        self.assertIn("case .sideloadUpdates:", host)
        self.assertIn("SideloadUpdateView()", host)
        self.assertIn('"page.sideloadUpdates"',
                      read("LilaShift/LilaShiftToolDirectory.swift"))

    def test_core_files_exist_with_state_machine_rules(self):
        core = read("LilaShift/SideloadUpdateCore.swift")
        for needle in ("matchesChannel", "classify(tag:", "buildUnverified",
                       "nightlyUnverified", "notifiedReleases",
                       "PendingSideloadInstall", "verifiedPackage",
                       "api.github.com/repos/", "releases.atom",
                       "X-RateLimit-Reset"):
            self.assertIn(needle, core)
        view = read("LilaShift/SideloadUpdateView.swift")
        for needle in ("UNUserNotificationCenter", "BGAppRefreshTask",
                       "confirmInstalled", "downloadAndHandOver"):
            self.assertIn(needle, view)

    def test_no_upstream_product_names_in_user_facing_copy(self):
        for path in ("LilaShift/SideloadUpdateCore.swift",
                     "LilaShift/SideloadUpdateView.swift",
                     "LilaShift/FeatureCatalog.swift"):
            text = read(path)
            for banned in ("SideStore", "Feather", "IPA Watch"):
                self.assertNotIn(banned, text, f"{banned} leaked into {path}")

    def test_license_registered_in_both_notices(self):
        for path in ("THIRD_PARTY_NOTICES.md",
                     "LilaShift/Licenses/ThirdPartyNotices.txt"):
            text = read(path)
            self.assertIn("Copyright (c) 2026 IPA Watch contributors", text)
            self.assertIn("Sideload update tracking", text)
        self.assertEqual(read("THIRD_PARTY_NOTICES.md"),
                         read("LilaShift/Licenses/ThirdPartyNotices.txt"))

    def test_localization_pipeline_covers_new_page(self):
        script = read("scripts/generate_localization.py")
        self.assertIn("Sideload Updates\t侧载更新追踪", script)
        catalog = json.loads(read("LilaShift/Localizable.xcstrings"))
        entry = catalog["strings"]["Sideload Updates"]
        self.assertEqual(len(entry["localizations"]), 10)


if __name__ == "__main__":
    unittest.main()
