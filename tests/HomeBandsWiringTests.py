#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Home bands (item 7, 6.4.10): direction-A structure with
the direction-one visual language.

Band one (core, fixed, directly under the hero): eSIM
writing, Apple Intelligence, one-tap unlock — large cards.
Band two (supplement, user-sortable): model spoofing first,
then VPN, signing, location, signing health, network probe,
beautify, cloud backup, local backup, software update, node
subscriptions. Watch settings and the health centre hold no
static home slots. Visuals: monochrome line glyphs from one
refined symbol table, no per-item tint; Apple Intelligence
keeps the only gradient; the hero gains a suggestion slot
(pending states are not permanent warning rows); two
static aurora pools sit behind the content.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
HOME = (ROOT / "GestaltX" / "AuroraHomeView.swift").read_text(encoding="utf-8")
REGISTRY = (ROOT / "GestaltX" / "AuroraFeatureRegistry.swift").read_text(encoding="utf-8")
DEST = (ROOT / "GestaltX" / "AuroraDestination.swift").read_text(encoding="utf-8")
HOST = (ROOT / "GestaltX" / "AuroraClassicPageHost.swift").read_text(encoding="utf-8")
BRAND = (ROOT / "GestaltX" / "LilaBrandUI.swift").read_text(encoding="utf-8")


class HomeBandStructureTests(unittest.TestCase):
    def test_core_band_is_the_three_highest_weight_features(self):
        core = HOME.split('Section(id: "core"')[1].split("]),")[0]
        self.assertIn('"page.esimWizard", "dash.aiOnly", "dash.unlock"', core)

    def test_supplement_band_matches_the_ruling_order(self):
        band = HOME.split('Section(id: "common"')[1].split("]),")[0]
        expected = ["extra.modelSpoof", "extra.networkHub", "page.dvtLocation",
                    "page.signingHealth", "page.networkProbe", "page.beautify",
                    "extra.cloudBackup", "page.backups", "extra.otaUpdateCenter"]
        positions = [band.index('"%s"' % item) for item in expected]
        self.assertEqual(positions, sorted(positions))
        self.assertIn("signingID", band)

    def test_watch_and_health_hold_no_static_home_slots(self):
        sections = HOME.split("static var sections")[1].split("]\n    }")[0]
        self.assertNotIn("page.watchPairing", sections)
        self.assertNotIn("page.healthHub", sections)

    def test_bands_render_under_the_hero(self):
        body = HOME.split("Direction A: the status hero first")[1].split("installationCard")[0]
        self.assertIn("coreBand(core)", body)
        self.assertIn("commonBand(common)", body)

    def test_node_subscription_closes_the_band_as_a_labelled_shortcut(self):
        # extra.nodeSubscription is a registry alias of the
        # hub, so the band renders it as a titled shortcut row
        # into the hub instead of a second feature row.
        band = HOME.split("private func commonBand")[1].split("private func coreCategory")[0]
        self.assertIn("aurora-home-commonband.extra.nodeSubscription", band)
        self.assertIn('LilaCopy.localized("节点订阅", "Node Subscriptions")', band)

    def test_cloud_backup_and_model_spoof_registered_and_routed(self):
        self.assertIn('id: "extra.cloudBackup"', REGISTRY)
        self.assertIn('id: "extra.modelSpoof"', REGISTRY)
        self.assertIn('case "extra.cloudBackup": return .cloudBackup', DEST)
        self.assertIn('case "extra.modelSpoof": return .modelSpoof', DEST)
        self.assertIn("case .cloudBackup:\n            CloudBackupView()", HOST)


class HomeBandVisualTests(unittest.TestCase):
    def test_refined_line_symbols(self):
        for token in ['case "page.esimWizard": return "simcard"',
                      'case "dash.aiOnly": return "sparkles"',
                      'case "dash.unlock": return "lock.open"']:
            self.assertIn(token, HOME)

    def test_single_ink_with_one_gradient_exception(self):
        self.assertIn("appleIntelligenceGradient", HOME)
        glyph = HOME.split("private func bandGlyph")[1].split("/// Band one")[0]
        self.assertIn("LilaColors.ink", glyph)
        self.assertIn('entry.id == "dash.aiOnly"', glyph)

    def test_band_titles_and_the_ai_subtitle(self):
        self.assertIn('case "page.esimWizard": return LilaCopy.localized("eSIM 写卡", "eSIM Writing")', HOME)
        subtitle = HOME.split('case "dash.aiOnly":\n            // Naming ruling')[1].split("case \"page.esimWizard\"")[0]
        self.assertIn("国行强开", subtitle)

    def test_hero_suggestion_slot_replaces_the_warning_row(self):
        self.assertIn("heroPermissionIssue", HOME)
        self.assertIn("heroSuggestionRow", HOME)
        self.assertIn('LilaCopy.localized("有待处理项", "Action needed")', HOME)
        self.assertIn('accessibilityIdentifier("home-hero-suggestion")', HOME)
        slot = HOME.split("private var heroSuggestionRow")[1].split("private var permissionSummary")[0] \
            if "private var permissionSummary" in HOME.split("private var heroSuggestionRow")[1] \
            else HOME.split("private var heroSuggestionRow")[1][:1200]
        self.assertIn("PermissionOverviewView()", slot)

    def test_static_aurora_pools_behind_the_content(self):
        self.assertIn("struct LilaHomeAuroraBackdrop", BRAND)
        backdrop = BRAND.split("struct LilaHomeAuroraBackdrop")[1].split("struct LilaHomePanel")[0]
        self.assertIn("RadialGradient", backdrop)
        self.assertNotIn(".blur(", backdrop)
        self.assertIn(".background { LilaHomeAuroraBackdrop() }", HOME)


if __name__ == "__main__":
    unittest.main()
