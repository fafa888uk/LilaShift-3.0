#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Home layout rollback (6.4.11): the 6.4.10 direction-A
bands are reverted to the 6.4.9 compact single section.

The five headline features return in the 6.4.9 order inside
one compact glass list rendered by coreCategory/coreRows —
no large core cards (no 74pt rows, no per-card glass panels
for the core three), no supplement band, no aurora backdrop
pools behind the content. Content that landed in 6.4.10
stays: the Apple 智能 naming (国行强开 as subtitle), model
spoofing as one compact row in the section, the permission
overview entry (hero suggestion slot), and the computed
support badges on the compact rows.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
HOME = (ROOT / "GestaltX" / "AuroraHomeView.swift").read_text(encoding="utf-8")
REGISTRY = (ROOT / "GestaltX" / "AuroraFeatureRegistry.swift").read_text(encoding="utf-8")
DEST = (ROOT / "GestaltX" / "AuroraDestination.swift").read_text(encoding="utf-8")
HOST = (ROOT / "GestaltX" / "AuroraClassicPageHost.swift").read_text(encoding="utf-8")
BRAND = (ROOT / "GestaltX" / "LilaBrandUI.swift").read_text(encoding="utf-8")
DIRECTORY = (ROOT / "GestaltX" / "AuroraToolDirectory.swift").read_text(encoding="utf-8")


class HomeRollbackStructureTests(unittest.TestCase):
    def test_single_compact_section_is_the_649_five_plus_spoof(self):
        section = HOME.split('Section(id: "common"')[1].split("]),")[0]
        self.assertIn('"dash.aiOnly", "page.esimWizard", "page.dvtLocation"', section)
        self.assertIn('"page.beautify", "extra.modelSpoof"', section)
        self.assertNotIn('Section(id: "core"', HOME)

    def test_no_supplement_band_entries_remain_on_home(self):
        sections = HOME.split("static var sections")[1].split("]\n    }")[0]
        for entry in ("dash.unlock", "page.signingHealth", "page.networkProbe",
                      "extra.cloudBackup", "page.backups", "extra.otaUpdateCenter"):
            self.assertNotIn('"%s"' % entry, sections)

    def test_watch_and_health_hold_no_static_home_slots(self):
        sections = HOME.split("static var sections")[1].split("]\n    }")[0]
        self.assertNotIn("page.watchPairing", sections)
        self.assertNotIn("page.healthHub", sections)

    def test_compact_section_renders_beside_or_under_the_hero(self):
        body = HOME.split("Model name opens diagnostics")[1].split("installationCard")[0]
        self.assertIn("coreCategory(common, entranceIndex: 1)", body)
        self.assertNotIn("coreBand", body)
        self.assertNotIn("commonBand", body)

    def test_no_large_card_band_renderers_survive(self):
        self.assertNotIn("private func coreBand", HOME)
        self.assertNotIn("private func commonBand", HOME)
        self.assertNotIn("minHeight: 74", HOME)
        self.assertNotIn("bandGlyph", HOME)

    def test_cloud_backup_entry_restored_in_tool_directory_backup_group(self):
        # AUDIT-6411-APP P2-5 placement ruling: in 6.4.9 (326bd915)
        # cloud backup held no home-section row and no directory
        # slot — its only Home presence was the status-card link,
        # which the rollback never touched and which still stands.
        # The independent entry was new in 6.4.10, so under the
        # 6.4.9-first ruling it is restored in the tool directory's
        # backup group, NOT as a home-section row.
        backup = DIRECTORY.split("var orderedIDs", 1)[1].split("case .backup:")[1].split("]")[0]
        self.assertIn('"page.backups", "extra.cloudBackup"', backup)
        sections = HOME.split("static var sections")[1].split("]\n    }")[0]
        self.assertNotIn('"extra.cloudBackup"', sections)
        # The 6.4.9-era status-card entry is still wired to the
        # real cloud backup page.
        self.assertIn("NavigationLink { CloudBackupView() }", HOME)
        self.assertIn('accessibilityIdentifier("aurora-home-cloud")', HOME)

    def test_cloud_backup_and_model_spoof_registered_and_routed(self):
        self.assertIn('id: "extra.cloudBackup"', REGISTRY)
        self.assertIn('id: "extra.modelSpoof"', REGISTRY)
        self.assertIn('case "extra.cloudBackup": return .cloudBackup', DEST)
        self.assertIn('case "extra.modelSpoof": return .modelSpoof', DEST)
        self.assertIn("case .cloudBackup:\n            CloudBackupView()", HOST)


class HomeRollbackVisualTests(unittest.TestCase):
    def test_compact_rows_use_the_shared_min_tap_target(self):
        rows = HOME.split("private func coreRows")[1].split("private func coreCard")[0]
        self.assertIn("LilaGlassCard {", rows)
        self.assertIn("Divider().padding(.leading, 44)", rows)

    def test_support_badges_stay_on_the_compact_rows(self):
        self.assertIn("FeatureSupportBadgeView(featureID: entry.id)", HOME)

    def test_band_titles_and_the_ai_subtitle(self):
        self.assertIn('LilaCopy.localized("主要功能", "Main Features")', HOME)
        self.assertIn('case "extra.modelSpoof": return LilaCopy.localized("伪装机型", "Model Spoofing")', HOME)
        subtitle = HOME.split('case "dash.aiOnly":\n            // Naming ruling')[1].split("case AuroraHomeCore.signingID")[0]
        self.assertIn("国行强开", subtitle)

    def test_hero_suggestion_slot_replaces_the_warning_row(self):
        self.assertIn("heroPermissionIssue", HOME)
        self.assertIn("heroSuggestionRow", HOME)
        self.assertIn('LilaCopy.localized("有待处理项", "Action needed")', HOME)
        self.assertIn('accessibilityIdentifier("home-hero-suggestion")', HOME)
        slot = HOME.split("private var heroSuggestionRow")[1][:1200]
        self.assertIn("PermissionOverviewView()", slot)

    def test_no_aurora_pools_behind_the_content(self):
        self.assertNotIn("struct LilaHomeAuroraBackdrop", BRAND)
        self.assertNotIn("LilaHomeAuroraBackdrop()", HOME)


if __name__ == "__main__":
    unittest.main()
