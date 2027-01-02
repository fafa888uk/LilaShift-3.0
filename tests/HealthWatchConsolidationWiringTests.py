# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the health-into-Watch consolidation.

User decision (2027-01-02 21:08): health features live
inside the Watch area; the health center no longer stands
as an independent entry scattered elsewhere.

Shape pinned here:
- the standalone entries are gone — the tool directory's
  Device & Health group no longer lists page.healthCenter,
  and the default home shortcuts no longer default to it;
- the Watch area hosts the health content as its own
  named section ("健康" / "Health") whose row opens the
  health page — health items stay grouped together inside
  the Watch area, in the area's existing section style;
- old references keep landing: page.healthCenter stays
  registered (its FeatureCatalog entry keeps generating
  it, so its health keywords fold into the Watch entry's
  search terms) and a registry alias maps the old id to
  page.watchPairing, so search, favorites, recent use,
  stored shortcuts and stored tool orders holding the old
  id resolve to the Watch hub instead of a dead route;
- the Watch area's top-level route id stays
  page.watchPairing — that is the id a future first-level
  home entry references to open this area.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REGISTRY = ROOT / "GestaltX" / "AuroraFeatureRegistry.swift"
FEATURE_CATALOG = ROOT / "GestaltX" / "FeatureCatalog.swift"
TOOL_DIRECTORY = ROOT / "GestaltX" / "AuroraToolDirectory.swift"
CLASSIC_HOST = ROOT / "GestaltX" / "AuroraClassicPageHost.swift"
WATCH_VIEW = ROOT / "GestaltX" / "WatchGestalt" / "WatchGestaltView.swift"
HEALTH_VIEW = ROOT / "GestaltX" / "HealthCenterView.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class HealthWatchConsolidationWiringTests(unittest.TestCase):
    def test_old_health_id_aliases_to_the_watch_hub(self):
        registry = read(REGISTRY)
        start = registry.index("static let aliases")
        alias_block = registry[start:registry.index("\n    ]", start)]
        self.assertIn('"page.healthCenter": "page.watchPairing"', alias_block)

    def test_tool_directory_drops_the_standalone_health_row(self):
        directory = read(TOOL_DIRECTORY)
        device = directory[directory.index("case .device:"):]
        device = device[:device.index("case .display:")]
        self.assertNotIn('"page.healthCenter"', device)
        self.assertIn('"page.watchPairing"', device)

    def test_default_home_shortcuts_drop_the_health_entry(self):
        registry = read(REGISTRY)
        line = next(line for line in registry.splitlines()
                    if "static let recommended" in line)
        self.assertNotIn("page.healthCenter", line)
        self.assertIn("page.watchPairing", line)

    def test_health_registration_and_keywords_survive(self):
        # The catalog entry keeps generating the (now aliased)
        # feature, and its synonym set keeps the health search
        # terms available to fold into the Watch entry.
        self.assertIn('page(id: "page.healthCenter"', read(FEATURE_CATALOG))
        registry = read(REGISTRY)
        self.assertIn('case "page.healthCenter": return [', registry)
        self.assertIn("步数", registry)

    def test_watch_area_hosts_a_named_health_section(self):
        watch = read(WATCH_VIEW)
        self.assertIn('LilaCopy.localized("健康", "Health")', watch)
        self.assertIn("NavigationLink { HealthCenterView() }", watch)
        self.assertIn('"watch-health-center"', watch)

    def test_health_page_still_exists_and_is_hosted(self):
        self.assertIn("struct HealthCenterView", read(HEALTH_VIEW))
        self.assertIn("case .healthCenter: HealthCenterView()",
                      read(CLASSIC_HOST))

    def test_watch_top_level_route_id_is_stable(self):
        # The id a first-level home entry will reference.
        registry = read(REGISTRY)
        self.assertIn('case "page.watchPairing":', registry)
        host = read(CLASSIC_HOST)
        self.assertIn("case .watchPairing:", host)
        self.assertIn("WatchGestaltView {", host)


if __name__ == "__main__":
    unittest.main()
