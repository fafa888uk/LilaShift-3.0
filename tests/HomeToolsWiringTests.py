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
        # 常用 / 网络与代理 / 美化与系统 / 文件与清理 / 实用工具 /
        # 实验功能, practical first, experimental last and labelled.
        titles = ("常用", "解锁与适配", "应用增强", "签名与安装",
                  "网络与代理", "美化与系统", "文件与清理", "实验功能")
        positions = [sections.index(title) for title in titles]
        self.assertEqual(positions, sorted(positions))
        self.assertIn("实验性功能，效果因机型与系统版本而异", sections)
        # Common section leads with the first-screen 常用 8:
        # 国行 AI / eSIM / 签名续签 / 备份恢复 / 网络环境 / 美化 /
        # 全局高刷 / 应用玻璃 (58000049).
        common = ['"dash.aiOnly"', '"dash.esimRegion"', "signingID",
                  '"page.backups"', '"page.networkProbe"', '"page.beautify"',
                  '"page.globalRefresh"', '"page.appGlass"']
        positions = [sections.index(entry) for entry in common]
        self.assertEqual(positions, sorted(positions))
        # Practical features all on Home; no flat 新功能 bucket.
        for entry in ("page.networkProbe", "page.siriLLM", "page.wallpaperStudio",
                      "page.funCacheClean", "page.funContainers", "page.fileBrowser",
                      "page.backups", "page.dvtLocation", "page.funCallTone",
                      "page.funHomeLayout", "page.funFontInstaller",
                      "page.funSpringBoard", "page.ipaAudit"):
            self.assertIn(f'"{entry}"', sections, entry)
        self.assertNotIn('id: "newFeatures"', sections)
        self.assertNotIn("page.personalization", sections)
        self.assertIn("sections.flatMap { $0.entryIDs } + [moreToolsID]", home)
        # Direct home names + lazy rendering (no eager full list).
        for text in ("液态玻璃", "网络环境检测", "壁纸与视频壁纸",
                     "LazyVStack(alignment: .leading, spacing: 0)",
                     "!AuroraHomeCore.featureIDs.contains($0.id)"):
            self.assertIn(text, home, text)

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
