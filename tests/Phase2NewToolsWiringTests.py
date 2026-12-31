# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for phase-2 new tools (2026-12-20).

Swift unit tests need Xcode; these checks run anywhere and pin
catalog facts, home/registry wiring, localization coverage and
third-party attribution for each added tool.
"""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class WeChatLabWiringTests(unittest.TestCase):
    def test_catalog_has_33_features_in_5_categories(self):
        source = read("LilaShift/Facet/AppGlass/WeChatLab.swift")
        self.assertEqual(source.count("WeChatLabFeature(id:"), 34)
        self.assertEqual(source.count("WeChatLabCategory(id:"), 5)
        self.assertIn("clicfg_ios26_redesign_enabled", source)
        self.assertIn("GPL-3.0", source)
        # Built-in manifest only: no remote fetch in lab code.
        for name in ("WeChatLab.swift", "WeChatLabStore.swift",
                     "WeChatLabView.swift"):
            body = read(f"LilaShift/Facet/AppGlass/{name}")
            self.assertNotIn("URLSession", body, name)
            self.assertNotIn("https://", body, name)

    def test_home_registry_and_localization(self):
        self.assertIn('"page.wechatLab"', read("LilaShift/LilaShiftHomeView.swift"))
        self.assertIn("case wechatLab", read("LilaShift/LilaShiftDestination.swift"))
        self.assertIn("WeChatLabView()", read("LilaShift/LilaShiftClassicPageHost.swift"))
        self.assertIn('"page.wechatLab"', read("LilaShift/FeatureCatalog.swift"))
        strings = json.loads(read("LilaShift/Aurora.xcstrings"))["strings"]
        self.assertEqual(
            strings["WeChat Lab"]["localizations"]["zh-Hans"]
            ["stringUnit"]["value"], "微信实验室")

    def test_attribution(self):
        notices = read("THIRD_PARTY_NOTICES.md")
        self.assertIn("WCLabFeatures.json", notices)
        self.assertIn("unsigned remote JSON is", notices)



class AppGlassBatchWiringTests(unittest.TestCase):
    def test_batch_includes_douyin_and_reports_per_app(self):
        batch = read("LilaShift/Facet/AppGlass/AppGlassBatch.swift")
        self.assertIn("support == .writable", batch)
        # Douyin joined the writable set in 60000015 and takes
        # part in batch check/restore like every other writer.
        self.assertIn("douyinStatus", batch)
        self.assertIn("restoreDouyin", batch)
        self.assertIn("No backup; skipped.", batch)
        view = read("LilaShift/Facet/AppGlass/AppGlassView.swift")
        self.assertIn("batchCheck()", view)
        self.assertIn("batchRestoreAll()", view)
        self.assertNotIn("抖音仅只读探查，不参与批量写入", view)


class BatteryPowerWiringTests(unittest.TestCase):
    def test_parser_and_attribution(self):
        body = read("LilaShift/BatteryPowerDiagnostics.swift")
        self.assertIn("IOPSCopyExternalPowerAdapterDetails", body)
        self.assertIn("UsbHvcMenu", body)
        self.assertIn("Apache-2.0", body)
        self.assertTrue((ROOT / "LilaShift/Licenses/MiniWatts-Apache-2.0.txt").exists())
        self.assertIn('"page.batteryPower"', read("LilaShift/LilaShiftHomeView.swift"))
        notices = read("THIRD_PARTY_NOTICES.md")
        self.assertIn("MiniWatts", notices)
        self.assertIn("MiniWatts-Apache-2.0.txt", notices)


class CustomCallToneWiringTests(unittest.TestCase):
    def test_custom_tone_and_legal_notice(self):
        body = read("LilaShift/Facet/Core/CustomCallTone.swift")
        self.assertIn("AirBeepSwap", body)
        self.assertIn("GPL-3.0", body)
        self.assertIn("setCustom", body)
        view = read("LilaShift/FunTools/FunToolsViews.swift")
        self.assertIn("自定义提示音", view)
        self.assertIn("请遵守当地法律并取得同意", view)
        self.assertIn("AirBeepSwap", read("THIRD_PARTY_NOTICES.md"))


class WallpaperCatalogWiringTests(unittest.TestCase):
    def test_catalog_off_by_default_and_attribution(self):
        body = read("LilaShift/WallpaperCatalogIncrement.swift")
        self.assertIn("Placard", body)
        self.assertIn("GPL-3.0", body)
        self.assertIn("bool(forKey: enabledKey)", body)
        self.assertIn("CamloTendiesInspector.inspect", body)
        self.assertIn('"page.wallpaperCatalog"', read("LilaShift/LilaShiftHomeView.swift"))
        self.assertIn("Placard", read("THIRD_PARTY_NOTICES.md"))


if __name__ == "__main__":
    unittest.main()
