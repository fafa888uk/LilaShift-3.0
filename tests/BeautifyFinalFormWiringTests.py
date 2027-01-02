# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the Beautify Centre final form
(2027-01-02 design, executed the same day).

The design's verdicts pinned here:
- ONE name everywhere: 美化中心 (registry name, page title,
  home grid title; the tools row reads the registry name).
- The directory is six groups / thirty rows in static order:
  app glass 3, system appearance switches 10 (seven preset
  anchors + global refresh + Duo + SpringBoard), status bar
  & home 10 (wallet card face LAST), lock screen & dialer 2,
  sounds & fonts 4, wallpaper & creation 1.
- The seven preset anchors land on their OWN switch: target
  dash.presets with a presetQuery equal to the preset's
  normalized chineseName in PresetCatalog.
- Row badges come from the single support source: the shared
  FeatureSupportCenter (its states fed by the probe's
  measured verdicts), never a page-local badge; anchor rows
  use the centre's translation of the evaluator verdict.
- The wallpaper group is ONE row jumping to the Create tab;
  the wallet has ONE entry (the Facet page), with the W10 id
  aliased to it.
- The installed-apps probe row is gone (all three URL-scheme
  reads with it), the status band is one summary line + a
  details link, and the probe is cached across opens.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BEAUTIFY = ROOT / "GestaltX" / "BeautifyCenter.swift"
REGISTRY = ROOT / "GestaltX" / "AuroraFeatureRegistry.swift"
HOME = ROOT / "GestaltX" / "AuroraHomeView.swift"
ROOT_VIEW = ROOT / "GestaltX" / "AuroraRootView.swift"
SUPPORT = ROOT / "GestaltX" / "FeatureSupport.swift"
ANNOTATION = ROOT / "GestaltX" / "FeatureCapabilityAnnotation.swift"
ANNOTATION_VIEW = ROOT / "GestaltX" / "FeatureCapabilityAnnotationView.swift"
PRESETS = ROOT / "GestaltX" / "PresetCatalog.swift"


def read(path):
    return path.read_text(encoding="utf-8")


def catalog_groups(source):
    """[(group_id, [entry_ids in order])] from BeautifyCatalog."""
    catalog = source.split("enum BeautifyCatalog", 1)[1]
    catalog = catalog.split("static var allEntries", 1)[0]
    groups = []
    for chunk in catalog.split('BeautifyGroup(id: "')[1:]:
        group_id = chunk.split('"', 1)[0]
        entry_ids = re.findall(r'BeautifyEntry\(id: "([\w.]+)"', chunk)
        groups.append((group_id, entry_ids))
    return groups


def catalog_entries(source):
    """{entry_id: entry_block} for every catalog entry."""
    entries = {}
    for match in re.finditer(r'BeautifyEntry\(id: "([\w.]+)"(.*?)\),?\n', source, re.S):
        entries[match.group(1)] = match.group(2)
    return entries


class BeautifyFinalFormNamingTests(unittest.TestCase):
    def test_one_name_four_surfaces(self):
        registry = read(REGISTRY)
        # Registry registration name.
        beautify = registry.split('id: "page.beautify"', 1)[1].split("LilaFeature(", 1)[0]
        self.assertIn('"美化中心", "Beautify Center"', beautify)
        # Page title.
        beautify_src = read(BEAUTIFY)
        self.assertIn('.navigationTitle(LilaCopy.localized("美化中心", "Beautify Center"))',
                      beautify_src)
        self.assertNotIn('LilaCopy.localized("美化", "Beautify")', beautify_src)
        # Home grid title.
        home = read(HOME)
        self.assertIn('case "page.beautify": return LilaCopy.localized("美化中心", "Beautify Center")',
                      home)
        self.assertNotIn("设备美化", home)
        # Tools row: the personalization group lists the hub
        # and the row name comes from the registry feature.
        directory = read(ROOT / "GestaltX" / "AuroraToolDirectory.swift")
        self.assertIn('"page.beautify"', directory)


class BeautifyFinalFormCatalogTests(unittest.TestCase):
    def test_six_groups_thirty_rows_static(self):
        groups = catalog_groups(read(BEAUTIFY))
        self.assertEqual([g for g, _ in groups],
                         ["appGlass", "systemAppearance", "statusBarHome",
                          "lockScreen", "soundFont", "wallpaper"])
        expected = {
            "appGlass": ["beauty.appGlass", "beauty.liquidGlassCustom",
                         "beauty.xInAppGlass"],
            "systemAppearance": ["beauty.dynamicIsland", "beauty.aod",
                                 "beauty.lockScreenText", "beauty.parallax",
                                 "beauty.hdrPhotoDisplay", "beauty.liquidGlass",
                                 "beauty.bootChime", "beauty.globalRefresh",
                                 "beauty.duoAdaptation", "beauty.funSpringBoard"],
            "statusBarHome": ["beauty.facetStatusBar", "beauty.homePreset",
                              "beauty.facetIconTheme", "beauty.iconThemeRepo",
                              "beauty.facetBadges", "beauty.controlCenterLayout",
                              "beauty.homeOrganizer", "beauty.funHomeLayout",
                              "beauty.facetRespring", "beauty.facetWalletCard"],
            "lockScreen": ["beauty.passcodeTheme", "beauty.dialerTheme"],
            "soundFont": ["beauty.funRingtone", "beauty.appSounds",
                          "beauty.funCallTone", "beauty.funFontInstaller"],
            "wallpaper": ["beauty.creationStudio"],
        }
        self.assertEqual(dict(groups), expected)
        self.assertEqual(sum(len(ids) for _, ids in groups), 30)
        # The page renders catalog order — no availability sort.
        src = read(BEAUTIFY)
        self.assertNotIn("BeautifyEvaluator.sorted(visible", src)

    def test_seven_preset_anchors_land_on_their_own_switch(self):
        src = read(BEAUTIFY)
        entries = catalog_entries(src)
        presets = read(PRESETS)
        anchors = {
            "beauty.dynamicIsland": "灵动岛",
            "beauty.aod": "常亮显示",
            "beauty.lockScreenText": "锁屏文字",
            "beauty.parallax": "壁纸视差",
            "beauty.hdrPhotoDisplay": "HDR 照片显示",
            "beauty.liquidGlass": "液态玻璃低功耗渲染",
            "beauty.bootChime": "开关机提示音",
        }
        self.assertEqual(len(anchors), 7)
        for entry_id, query in anchors.items():
            block = entries[entry_id]
            self.assertIn('targetID: "dash.presets"', block, entry_id)
            self.assertIn(f'presetQuery: "{query}"', block, entry_id)
            # The query is the preset's own normalized name.
            self.assertIn(f'chineseName: "{query}"', presets, entry_id)
        # No catalog row targets the anchor-less shared page.
        self.assertNotIn('targetID: "dash.advanced"', src)
        # The link carries the match into the feature route.
        self.assertIn("linked.presetMatch = LilaFeature.PresetMatch(", src)

    def test_removed_rows_stay_removed(self):
        src = read(BEAUTIFY)
        for gone in ("beauty.aodVibrancy", "beauty.aodHighLuminance",
                     "beauty.aodFlipbook", "beauty.funClockFreeze",
                     "beauty.funCameraPro", "beauty.facetBackups",
                     "beauty.installedWallpaperGallery", "beauty.camloMorph",
                     "beauty.carPlayWallpaper", "beauty.launchArtwork"):
            self.assertNotIn(gone, src)


class BeautifyFinalFormStateTests(unittest.TestCase):
    def test_badges_come_from_the_single_support_source(self):
        src = read(BEAUTIFY)
        # Ordinary rows render the centre's badge for the target.
        self.assertIn("FeatureSupportBadgeView(featureID: entry.targetID)", src)
        # Anchor rows render the centre-translated state.
        self.assertIn("FeatureSupportBadgeView(state: FeatureSupportResolver.state(", src)
        self.assertIn("forBeautifyAvailability: availability", src)
        # The page-local badge is gone.
        self.assertNotIn("availabilityBadge", src)
        self.assertNotIn("func beautifyBadge", src)
        # The translation lives in the centre layer.
        support = read(SUPPORT)
        self.assertIn("static func state(forBeautifyAvailability availability: BeautifyAvailability)",
                      support)
        self.assertIn("init(state: FeatureSupportState)", support)

    def test_probe_verdicts_feed_the_centre(self):
        src = read(BEAUTIFY)
        self.assertIn("supportCenter.noteBeautifyProbe(", src)
        self.assertIn("facetAccessAvailable: probe.environment.facetAccessAvailable", src)
        self.assertIn("containerAccessAvailable: probe.environment.containerAccessAvailable", src)
        support = read(SUPPORT)
        self.assertIn("func noteBeautifyProbe(facetAccessAvailable: Bool?,", support)
        self.assertIn("beautifyFacetAccessAvailable: beautifyFacetAccess", support)
        self.assertIn("beautifyContainerAccessAvailable: beautifyContainerAccess", support)
        # The signals carry the measurements into the resolver.
        annotation = read(ANNOTATION)
        self.assertIn("var beautifyFacetAccessAvailable: Bool? = nil", annotation)
        self.assertIn("var beautifyContainerAccessAvailable: Bool? = nil", annotation)
        self.assertIn("facetMeasuredOverlay", annotation)
        self.assertIn('id == "page.dialerTheme" || id == "page.installedWallpapers"',
                      annotation)
        view = read(ANNOTATION_VIEW)
        self.assertIn("beautifyFacetAccessAvailable: Bool? = nil", view)
        self.assertIn("signals.beautifyContainerAccessAvailable = beautifyContainerAccessAvailable",
                      view)


class BeautifyFinalFormSectionsTests(unittest.TestCase):
    def test_favorites_and_recent_show_beautify_only(self):
        src = read(BEAUTIFY)
        # The hub exclusion stays exactly twice (HubSelfReference
        # pins the count); the beautify filter rides on top of
        # the same entry point in both sections.
        self.assertEqual(src.count("excludingDestination: .beautify"), 2)
        self.assertEqual(
            src.count(".filter { Self.beautifyTargetIDs.contains($0.id) }"), 2)
        self.assertIn(
            "private static let beautifyTargetIDs = Set(BeautifyCatalog.allEntries.map(\\.targetID))",
            src)

    def test_wallpaper_group_is_a_single_create_tab_row(self):
        src = read(BEAUTIFY)
        groups = dict(catalog_groups(src))
        self.assertEqual(groups["wallpaper"], ["beauty.creationStudio"])
        entries = catalog_entries(src)
        self.assertIn("opensCategory: .studio", entries["beauty.creationStudio"])
        # The tab-jump channel is provided at the tab root.
        root = read(ROOT_VIEW)
        self.assertIn("auroraSelectCategory", root)
        self.assertIn("navigation.selectCategory(category)", root)
        self.assertIn("@Environment(\\.auroraSelectCategory) private var selectCategory", src)

    def test_wallet_has_one_entry_and_the_w10_id_is_an_alias(self):
        src = read(BEAUTIFY)
        groups = dict(catalog_groups(src))
        # Wallet card face is the LAST row of its group, once.
        self.assertEqual(groups["statusBarHome"][-1], "beauty.facetWalletCard")
        self.assertEqual(src.count("beauty.facetWalletCard"), 1)
        self.assertNotIn("walletCardSkin", src)
        registry = read(REGISTRY)
        aliases = registry.split("static let aliases:", 1)[1].split("\n    ]", 1)[0]
        self.assertIn('"page.walletCardSkin": "page.facetWalletCard"', aliases)


class BeautifyFinalFormProbeTests(unittest.TestCase):
    def test_installed_apps_row_and_scheme_reads_are_gone(self):
        src = read(BEAUTIFY)
        self.assertNotIn("installedAppsSummary", src)
        self.assertNotIn("weixin://", src)
        self.assertNotIn("mqq://", src)
        self.assertNotIn("douyinInstalled", src)
        self.assertNotIn("weChatInstalled", src)
        self.assertNotIn("qqInstalled", src)

    def test_status_band_is_a_summary_line_plus_details_link(self):
        src = read(BEAUTIFY)
        self.assertIn("private var statusSummary: String", src)
        self.assertIn('accessibilityIdentifier("beautify-status-details")', src)
        self.assertIn('LilaFeatureRegistry.feature(id: "page.deviceDiagnostics")', src)
        # The duplicated detail rows are gone from the band.
        self.assertNotIn("DisclosureGroup", src)
        self.assertNotIn('detectionRow("Apple Watch"', src)
        self.assertNotIn("entitlementSummary", src)
        self.assertNotIn("tokenSummary", src)
        self.assertNotIn("localDevVPNSummary", src)

    def test_probe_is_cached_across_opens(self):
        src = read(BEAUTIFY)
        self.assertIn("enum BeautifyProbeStore", src)
        self.assertIn("BeautifyProbeStore.freshProbe(", src)
        self.assertIn("BeautifyProbeStore.store(measured, at: lastProbeTime)", src)
        # Manual re-check remains the always-probe path.
        self.assertIn('accessibilityIdentifier("beautify-recheck")', src)

    def test_pinned_wiring_survives(self):
        src = read(BEAUTIFY)
        self.assertIn("mark(probe.containerAccessAvailable)", src)
        self.assertIn("BeautifyEvaluator.coreWriteBanner(in: probe.environment)", src)
        self.assertEqual(src.count(".lilaRefreshRateHint()"), 1)


if __name__ == "__main__":
    unittest.main()
