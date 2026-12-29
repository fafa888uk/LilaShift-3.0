# SPDX-License-Identifier: GPL-3.0-only
"""Legacy OTA resource packs offline pins (audit2 C2-P2-2; R4).

The OTAResourceEngine pipeline (15 categories) genuinely downloads,
verifies and stores ota/resources/<category>.json files, but the
second-round audit verified - and this change re-verified on the 6.3
base - that nothing outside GestaltX/OTA/ reads the synced output:
localFileURL, resourcesDirectory and every category raw value have
zero consumers in feature modules (the one 'ad-rules.json' hit in
AdSniffer is an unrelated temp export filename). Three categories
(announcements, localization, feature-flags) never even had index
entries; they run on separate pipelines.

Handling: the settings entry and the page stay, because the same
page hosts LiveSections - the Live pipeline UI, which is real and
consumed. Only the legacy pack sections (refresh / update all /
per-row rollback & restore / history) are offline, replaced by a
'not open yet' note. The engine and all synced data files stay.
"""

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VIEW = "GestaltX/OTA/OTAResourceCenterView.swift"
ENGINE = "GestaltX/OTA/OTAResourceEngine.swift"

CATEGORIES = [
    "networkRules", "dnsTemplates", "adRules", "wallpapers",
    "deviceDatabase", "mgKeys", "compatibility", "tutorials", "faq",
    "announcements", "localization", "featureFlags", "themes",
    "diagnosticsRules", "recommendations",
]


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


class OTAResourceCenterOfflineTests(unittest.TestCase):
    def test_live_sections_stay_on_the_page(self):
        self.assertIn("LiveSections()", read(VIEW))

    def test_legacy_sync_actions_are_offline(self):
        source = read(VIEW)
        for symbol in (
            "refreshResources", "syncResources", "rollbackResource",
            "restoreDefaultResource", "resourceIndex", "resourceRecords",
            "resourceHistory",
        ):
            self.assertNotIn(symbol, source, symbol)

    def test_not_open_yet_note_is_shown(self):
        source = read(VIEW)
        self.assertIn("暂未开放", source)
        self.assertIn("不会改变应用行为", source)

    def test_settings_entry_still_opens_the_page(self):
        self.assertIn("OTAResourceCenterView()", read("GestaltX/OTA/OTASettingsSections.swift"))

    def test_engine_and_all_categories_preserved(self):
        source = read(ENGINE)
        for name in CATEGORIES:
            self.assertIn(f"case {name}", source, name)
        self.assertIn("func localFileURL", source)


if __name__ == "__main__":
    unittest.main()
