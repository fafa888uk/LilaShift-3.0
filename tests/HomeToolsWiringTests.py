import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


def read(relative):
    return (ROOT / relative).read_text(encoding="utf-8")


class HomeToolsWiringTests(unittest.TestCase):
    def test_personalization_switches_have_real_rendering_consumers(self):
        # P2-03: every 工具排序 (Tool Sorting) switch must land in
        # real rendering, not just persist. The More Tools page is
        # the consumer for group visibility and diagnostics order.
        host = read("GestaltX/AuroraClassicPageHost.swift")
        self.assertIn("PersonalizationCenter.visibleToolCardIDs(settings)", host)
        self.assertIn("HomeDiagnosticsSectionID.orderedVisibleSections(settings)", host)
        self.assertIn("personalizationSettingsDidChange", host)
        views = read("GestaltX/PersonalizationCenterViews.swift")
        # Visible feedback for sort/favorites and both visibility sets.
        self.assertIn("Catalog preview:", views)
        self.assertEqual(views.count("%d of %d shown"), 2)

    def test_home_core_categories_keep_fixed_order(self):
        home = read("GestaltX/AuroraHomeView.swift")
        sections = home.split("static var sections", 1)[1].split(
            "static var orderedIDs", 1)[0]
        # 核心解锁 / 签名与网络 / 定位与个性化, in this order.
        for title in ("核心解锁", "签名与网络", "定位与个性化"):
            self.assertIn(title, sections)
        self.assertLess(sections.index("核心解锁"), sections.index("签名与网络"))
        self.assertLess(sections.index("签名与网络"), sections.index("定位与个性化"))
        self.assertIn('"dash.aiOnly", "dash.esimRegion"', sections)
        self.assertIn('[signingID, "extra.networkHub", "page.networkProbe", "page.siriLLM"]', sections)
        facet_order = [
            "page.dvtLocation", "page.facetStatusBar", "page.facetIconTheme",
            "page.facetBadges", "page.facetWalletCard", "page.facetRespring",
            "page.launchArtwork",
        ]
        positions = [sections.index(entry) for entry in facet_order]
        self.assertEqual(positions, sorted(positions))
        # 系统个性化 no longer sits on Home; 更多工具 is the trailing row.
        self.assertNotIn("page.personalization", sections)
        self.assertIn("sections.flatMap { $0.entryIDs } + [moreToolsID]", home)

    def test_home_entries_not_duplicated_and_sorting_renamed(self):
        registry = read("GestaltX/AuroraFeatureRegistry.swift")
        # Home-owned entries file under .home; 工具排序 under .profile.
        self.assertIn('"page.facetStatusBar", "page.facetIconTheme", "page.facetBadges"',
                      registry)
        self.assertIn("return .home", registry)
        self.assertIn('"page.backups", "page.appearance", "page.personalization"',
                      registry)
        self.assertIn('LilaCopy.localized("工具排序", "Tool Sorting")', registry)
        directory = read("GestaltX/AuroraToolDirectory.swift")
        for entry in ("dash.aiOnly", "dash.esimRegion", "page.dvtLocation",
                      "page.facetStatusBar", "page.launchArtwork"):
            self.assertNotIn(f'"{entry}"', directory)
        # 工具排序 stays reachable from the preferences.
        root = read("GestaltX/AuroraRootView.swift")
        self.assertIn('feature(id: "page.personalization")', root)
        self.assertIn("aurora-settings-tool-sorting", root)


if __name__ == "__main__":
    unittest.main()
