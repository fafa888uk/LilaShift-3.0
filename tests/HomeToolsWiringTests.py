import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


def read(relative):
    return (ROOT / relative).read_text(encoding="utf-8")


class HomeToolsWiringTests(unittest.TestCase):
    def test_personalization_switches_have_real_rendering_consumers(self):
        # P2-03: every System Personalization switch must land in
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

    def test_home_core_tiers_keep_fixed_order(self):
        home = read("GestaltX/AuroraHomeView.swift")
        home_tiers = home.split("static let tiers", 1)[1][:400]
        self.assertIn('"dash.aiOnly", "dash.esimRegion", "page.launchArtwork"', home_tiers)
        self.assertLess(home_tiers.index("dash.aiOnly"), home_tiers.index("signingID"))
        self.assertLess(home_tiers.index("signingID"), home_tiers.index("page.networkProbe"))
        self.assertIn('"extra.networkHub", "page.dvtLocation"', home_tiers)
        self.assertIn('"page.personalization", moreToolsID', home_tiers)


if __name__ == "__main__":
    unittest.main()
