import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


def read(relative):
    return (ROOT / relative).read_text(encoding="utf-8")


# Renderer contracts, not another source of menu order. Distinguish pages
# that use a shared host (e.g. the three modes of W7AppleLensCard).
LEAVES = {
    "diagnostic": {
        "deviceDiagnostics": "DeviceDiagnosticsCard", "structuredLog": "StructuredLogView",
        "networkProbe": "NetworkProbeCard", "reportLens": "W7AppleLensCard(tool: .report)",
        "faultTranslator": "W7AppleLensCard(tool: .translator)", "egressProbe": "W7AppleLensCard(tool: .probe)",
        "lilaIntelligence": "LilaIntelligenceCard", "healthScore": "SystemHealthScoreCard",
        "dependencyAnalyzer": "DependencyAnalyzerCard", "faultDiagnosis": "SmartFaultDiagnosisCard",
        "diagnosticsExpansion": "DiagnosticsExpansionCard",
        "accessProbe": "AccessProbeCard",
    },
    "document": {
        "backups": "BackupsView", "fileBrowser": "W6FileBrowserHomeView",
        "launchArtwork": "AuroraLaunchArtworkPage", "safePatch": "SafePatchCard",
        "deviceFingerprint": "DeviceFingerprintCard", "acceptance": "PostModificationAcceptanceCard",
        "restoreIntelligence": "RestoreIntelligenceCard", "modifiedValues": "ModifiedValuesCard",
        "personalization": "AuroraToolsCustomization",
        "keyCatalog": "KeyCatalogView", "keyCatalogSettingsPhone": "KeyCatalogView",
    },
    "official": {
        "brightnessWrite": "BrightnessWriteView", "intelligenceReport": "W7IntelligenceReportView",
        "resourceMonitor": "W8ResourceMonitorView", "liveCharts": "W8LiveChartsView",
        "networkCheck": "NetworkCheckView", "plistWorkspace": "LocalPlistWorkspaceView",
        "sessionLog": "UnifiedOperationLogView", "passcodeTheme": "W10PasscodeThemeView",
        "facetStatusBar": "StatusBarTool", "facetIconTheme": "IconThemeTool",
        "facetBadges": "BadgeTool", "facetWalletCard": "WalletCardTool",
        "facetRespring": "RespringTool", "facetBackups": "FacetBackupsView",
        "oneClickRestore": "OneClickRestoreView",
        "appGlass": "AppGlassView", "liquidGlassCustom": "LiquidGlassCustomView",
        "wechatLab": "WeChatLabView", "batteryPower": "BatteryPowerView",
        "wallpaperCatalog": "WallpaperCatalogView", "funRingtone": "FunRingtoneView",
        "funContainers": "FunContainersView", "funCacheClean": "FunCacheCleanView",
        "funCameraPro": "FunCameraProView", "funMetalHUD": "FunMetalHUDView",
        "funClockFreeze": "FunClockFreezeView", "funDataMigration": "FunMigrationView",
        "funDuplicates": "FunDuplicatesView", "funWiFiShare": "FunWiFiShareView",
        "funCallTone": "FunCallToneView", "funSpringBoard": "FunSpringBoardView",
        "funHomeLayout": "FunHomeLayoutView", "funFontInstaller": "FunFontInstallerView",
        "systemOverwrite": "SystemOverwriteView",
        "duoAdaptation": "DuoAdaptationView", "carrier5G": "Carrier5GView",
        "globalRefresh": "GlobalRefreshView",
        "systemTweaks": "SystemTweaksView", "signingHealth": "SigningHealthView",
        "autoRestore": "AutoRestoreView", "siriLLM": "SiriLLMView", "healthCenter": "HealthCenterView",
        "systemAdjust": "SystemAdjustView", "dialerTheme": "DialerSkinView",
        "homePreset": "SamaeHomePresetView", "iconThemeRepo": "SamaeIconThemeRepoView",
        "pluginInject": "PluginInjectView", "appSourceStore": "AppSourceView",
        "shortcutsActions": "ShortcutsActionsView", "carPlayWallpaper": "CarPlayWallpaperView",
        "adLock": "AdLockView", "esimWizard": "ESIMWizardView", "customResolution": "ResolutionView",
        "profilesTool": "R2ProfilesView", "otaBlock": "R2OTABlockView",
        "screenTime": "R2ScreenTimeView", "airDrop": "R2AirDropView",
        "watchPairing": "R2WatchPairingView",
        "uiKitKeys": "R2UIKitKeysView", "systemApps": "R2SystemAppsView",
        "xInAppGlass": "R2XInAppGlassView", "homeOrganizer": "R2HomeOrganizerView",
        "appSounds": "AuroraAppSoundPage", "siriAISpoof": "R2SiriAISpoofView",
        "stageManager": "StageManagerToolView",
        "sideloadUpdates": "SideloadUpdateView", "probeMode": "ProbeModeView",
        "posterBoard": "PosterBoardView",
        "controlCenterLayout": "ControlCenterLayoutView",
        "installedWallpapers": "InstalledWallpaperGalleryView",
    },
    "creative": {
        "wallpaperStudio": "W9WallpaperStudioView", "camloMorph": "CamloMorphView",
        "camloParallax": "CamloParallaxView", "camloCutout": "CamloCutoutView",
        "camloParticles": "CamloParticlesView", "camloVideo": "CamloVideoView",
        "camloDayNight": "CamloDayNightView", "camloPreview": "CamloPreviewView",
        "camloInstalled": "CamloInstalledView", "camloXray": "CamloXRayView",
    },
}

DIRECT = {
    "home.signing": ("signing", "SigningView"),
    "classic.fields": ("fields", "AuroraMGControlPage"),
    "classic.about": ("about", "AboutView"),
    "extra.networkHub": ("networkHub", "NetworkHubProtectedRoot"),
    "extra.otaUpdateCenter": ("softwareUpdate", "OTAUpdateView"),
    "page.appearance": ("settings", "AuroraSettingsView"),
    "page.ipaAudit": ("ipaAudit", "IPAAuditView"),
    "page.dvtLocation": ("dvt", "DVTLocationPage"),
    "page.beautify": ("beautify", "AuroraBeautifyView"),
}

OVERVIEWS = {
    "unlock": "ChinaUnlockCard", "aiOnly": "ChinaAIOnlyCard", "siriAIMode": "ChinaSiriAIModeCard",
    "esimRegion": "ChinaESIMRegionCard", "diagnostics": "DeviceDiagnosticsCard",
    "restore": "RestoreIntelligenceCard", "presets": "FeatureCatalogView",
    "advanced": "AuroraAdvancedToolsView", "officialTools": "OfficialToolsPage",
}


def case_body(source, name):
    # Look inside the specific switch arm, not just anywhere in the file.
    source = re.sub(r"//[^\n]*", "", source)
    match = re.search(r"^( *)case \." + re.escape(name) + r":", source, re.M)
    if not match:
        raise AssertionError(f"missing case .{name}")
    boundary = r"^ {0,%d}(?:case |default:|})" % len(match[1])
    return re.split(boundary, source[match.end():], maxsplit=1, flags=re.M)[0]


def directory_groups():
    directory = read("LilaShift/LilaShiftToolDirectory.swift")
    table = directory.split("var orderedIDs:", 1)[1].split("private static let membership", 1)[0]
    return {name: re.findall(r'"([\w.]+)"', ids) for name, ids in
            re.findall(r"case \.(\w+):\s*return \[([^\]]+)\]", table)}


class HomeToolsWiringTests(unittest.TestCase):
    def test_personalization_switches_have_real_rendering_consumers(self):
        # P2-03: every 工具排序 (Tool Sorting) switch must land in
        # real rendering, not just persist. The More Tools page is
        # the consumer for group visibility and diagnostics order.
        host = read("LilaShift/LilaShiftClassicPageHost.swift")
        self.assertIn("PersonalizationCenter.visibleToolCardIDs(settings)", host)
        self.assertIn("HomeDiagnosticsSectionID.orderedVisibleSections(settings)", host)
        self.assertIn("personalizationSettingsDidChange", host)
        views = read("LilaShift/PersonalizationCenterViews.swift")
        # Visible feedback for sort/favorites and both visibility sets.
        self.assertIn("Catalog preview:", views)
        self.assertEqual(views.count("%d of %d shown"), 2)

    def test_diagnostic_sorting_and_move_buttons_share_the_complete_order(self):
        ids = read("LilaShift/HomeDiagnosticsSection.swift")
        view = read("LilaShift/PersonalizationCenterViews.swift")
        self.assertIn("(known + defaultOrder).filter { seen.insert($0).inserted }", ids)
        self.assertIn("orderedSections(settings).filter", ids)
        self.assertIn("var order = orderedSections(settings)", ids)
        self.assertIn("HomeDiagnosticsSectionID.orderedSections(settings)", view)
        self.assertEqual(view.count("HomeDiagnosticsSectionID.movedOrder(settings,"), 2)
        self.assertNotIn("settings.homeSectionOrder", view)

    def test_home_core_categories_keep_fixed_order(self):
        home = read("LilaShift/LilaShiftHomeView.swift")
        sections = home.split("static var sections", 1)[1].split(
            "static var orderedIDs", 1)[0]
        titles = ("常用工具", "签名与安装", "设备增强", "网络诊断", "美化",
                  "清理与工具", "系统与适配", "自动化与 Siri", "应用与声音", "实验功能")
        positions = [sections.index(title) for title in titles]
        self.assertEqual(positions, sorted(positions))
        # 60000009: the experimental section's explanatory note
        # was removed (standing rule: no explanatory small print
        # on Home); the section title itself carries the label.
        self.assertNotIn("实验性功能，效果因机型与系统版本而异", sections)
        # Six primary tools, then Watch, signing health and local backup;
        # the live network service is rendered separately, never as a tenth tile.
        common = ['"dash.aiOnly"', '"dash.esimRegion"', "signingID",
                  '"page.dvtLocation"', '"page.networkProbe"', '"page.beautify"',
                  '"page.watchPairing"', '"page.signingHealth"', '"page.backups"']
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
        self.assertNotIn("home.moreTools", home)
        self.assertEqual(home.count("selectCategory(.tools)"), 1)
        self.assertNotIn('"dash.advanced"', home)
        self.assertIn("NavigationLink { AuroraToolsView() }", home)
        for text in ("Text(entry.displayName)", "AuroraFeatureLink(feature: entry,",
                     "LazyVStack(alignment: .leading, spacing: 0)",
                     "!AuroraHomeCore.featureIDs.contains($0.id)"):
            self.assertIn(text, home, text)

    def test_all_canonical_routes_have_one_directory_position(self):
        # Resolve registrations from their source tables, including native
        # and dashboard routes, rather than counting strings in the UI.
        registry = read("LilaShift/LilaShiftFeatureRegistry.swift")
        extras = registry.split("private static var extraFeatures:", 1)[1]
        native = re.findall(r'LilaFeature\(\s*id: "([\w.]+)"', extras)
        pages = re.findall(r'page\(id: "([\w.]+)"', read("LilaShift/FeatureCatalog.swift"))
        dashboard = read("LilaShift/DashboardV3.swift").split("enum DashboardV3Destination:", 1)[1]
        dash = ["dash." + name.strip() for name in
                re.search(r"^    case (.+)$", dashboard, re.M).group(1).split(",")]
        aliases = registry.split("static let aliases:", 1)[1].split("\n    ]", 1)[0]
        aliases = dict(re.findall(r'"([\w.]+)": "([\w.]+)"', aliases))
        all_ids = native + pages + dash
        expected = set(all_ids).difference(aliases)
        self.assertEqual(len(set(all_ids)), len(all_ids))
        self.assertTrue(set(aliases.values()) <= expected)

        directory = read("LilaShift/LilaShiftToolDirectory.swift")
        groups = directory.split("var orderedIDs:", 1)[1].split("private static let membership", 1)[0]
        listed = re.findall(r'"([\w.]+)"', groups)
        self.assertCountEqual(listed, expected)
        self.assertTrue(set(aliases).issubset(all_ids))
        self.assertTrue({"page.deviceDiagnostics", "page.watchPairing", "extra.networkHub"} <= expected)
        self.assertNotIn("page.watchGestalt", all_ids)
        self.assertIn(r"LilaFeatureRegistry.visible.map(\.id)", directory)
        self.assertIn("LilaFeatureRegistry.canonicalIDs", directory)
        self.assertEqual(directory.count("ForEach(listing.groups)"), 2)
        self.assertIn("listing.resolved(filter)", directory)
        self.assertNotIn("flatOrder", directory)

        home = read("LilaShift/LilaShiftHomeView.swift").split("static var sections:", 1)[1]
        arrays = re.findall(r'entryIDs: \[([^\]]+)\]', home.split("static var orderedIDs", 1)[0])
        entries = [re.findall(r'"([\w.]+)"', group.replace("signingID", '"home.signing"'))
                   for group in arrays]
        self.assertEqual(entries[0], ["dash.aiOnly", "dash.esimRegion", "home.signing",
                                     "page.dvtLocation", "page.networkProbe", "page.beautify",
                                     "page.watchPairing", "page.signingHealth", "page.backups", "extra.networkHub"])
        flat = [name for group in entries for name in group]
        self.assertTrue({"page.globalRefresh", "page.appGlass", "page.carrier5G", "page.funCacheClean",
                         "page.customResolution", "page.stageManager"} <= set(flat))
        self.assertEqual(len(set(flat)), len(flat))
        self.assertTrue(set(flat) <= expected)
        self.assertTrue(all(entries))

    def test_each_home_group_is_an_ordered_subset_of_its_directory_category(self):
        home = read("LilaShift/LilaShiftHomeView.swift").split("static var sections:", 1)[1]
        home = home.split("static var orderedIDs", 1)[0].replace("signingID", '"home.signing"')
        sections = re.findall(r'Section\(id: "(\w+)".*?entryIDs: \[([^\]]+)\]', home, re.S)
        groups = directory_groups()
        self.assertEqual(list(groups), ["system", "backup", "signing", "network", "device",
                                        "display", "automation", "apps", "personalization", "creative",
                                        "files", "maintenance", "diagnostics", "experimental", "more"])
        self.assertIn("page.watchPairing", groups["device"])
        self.assertIn("page.profilesTool", groups["maintenance"])
        self.assertIn("page.globalRefresh", groups["display"])
        self.assertIn("page.appSounds", groups["apps"])
        self.assertEqual(groups["signing"][:2], ["home.signing", "page.signingHealth"])
        # 58000062: Home is grouped by user scenario, so a section
        # may draw from several directory categories. Each section
        # pins its exact membership here; sections stay mutually
        # disjoint (a Common-pinned feature is never repeated).
        expected = {
            "signing": ["page.appSourceStore", "page.pluginInject", "page.ipaAudit", "page.sideloadUpdates"],
            "device": ["page.esimWizard", "page.healthCenter", "page.batteryPower",
                       "page.globalRefresh", "page.carrier5G", "page.customResolution", "page.stageManager"],
            "network": ["page.networkCheck", "page.egressProbe"],
            "beauty": ["page.appGlass", "page.facetIconTheme", "page.facetWalletCard",
                       "page.wallpaperStudio", "page.wallpaperCatalog",
                       "page.liquidGlassCustom", "page.facetStatusBar",
                       "page.facetBadges", "page.passcodeTheme",
                       "page.dialerTheme", "page.homePreset",
                       "page.iconThemeRepo", "page.funHomeLayout",
                       "page.funFontInstaller", "page.launchArtwork",
                       "page.carPlayWallpaper"],
            "files": ["page.funCacheClean", "page.adLock", "page.fileBrowser",
                      "page.funContainers", "page.funDuplicates",
                      "page.funDataMigration", "page.funWiFiShare"],
            "system": ["page.systemAdjust", "page.duoAdaptation", "page.funSpringBoard",
                       "page.facetRespring", "page.systemTweaks"],
            "automation": ["page.autoRestore", "page.shortcutsActions", "page.siriLLM"],
            "enhance": ["page.wechatLab", "page.funCallTone", "page.funRingtone"],
            "experimental": ["page.funCameraPro", "page.funMetalHUD", "page.funClockFreeze"],
        }
        self.assertEqual([name for name, _ in sections],
                         ["common", "signing", "device", "network", "beauty", "files",
                          "system", "automation", "enhance", "experimental"])
        for section, ids in sections[1:]:  # Common is a deliberately mixed shortlist.
            entries = re.findall(r'"([\w.]+)"', ids)
            self.assertEqual(entries, expected[section], section)
        # Sections that draw from a single directory category keep
        # that category's relative order (same feature, same name,
        # same order in Home and in the tool directory).
        signing_group = [item for item in groups["signing"] if item not in {"home.signing", "page.signingHealth"}]
        self.assertEqual(signing_group, expected["signing"])
        network_group = [item for item in groups["network"]
                         if item in expected["network"]]
        self.assertEqual(network_group, expected["network"])
        system_group = [item for item in groups["display"] + groups["maintenance"]
                        if item in expected["system"]]
        self.assertEqual(system_group, expected["system"])

    def test_every_page_routes_to_its_own_renderer_not_just_a_valid_id(self):
        destination = read("LilaShift/LilaShiftDestination.swift")
        resolver = destination.split("static func resolve(", 1)[1].split("var identifier:", 1)[0]
        self.assertIn("let id = LilaFeatureRegistry.canonicalID(id)", resolver)
        self.assertIn('id.hasPrefix("dash.")', resolver)
        self.assertIn("return .dashboard(dashboard)", resolver)
        self.assertIn('id.hasPrefix("page.")', resolver)
        direct = re.findall(r'case "([\w.]+)": return \.(\w+)', resolver)
        self.assertCountEqual(direct, [(key, route) for key, (route, _) in DIRECT.items()])
        host = read("LilaShift/LilaShiftClassicPageHost.swift")
        targets = []
        for key, (route, view) in DIRECT.items():
            with self.subTest(key=key):
                self.assertIn(view + "(", case_body(host, route))
            targets.append(key)
        retired = {"walletCardSkin", "pairingFile", "devicePairingGuide", "notificationSoundCaptureGuide"}
        for kind, leaves in LEAVES.items():
            enum = "Aurora" + kind.capitalize() + "Page" + ("ID" if kind == "document" else "")
            block = destination.split("enum " + enum + ":", 1)[1].split("\n}", 1)[0]
            cases = re.findall(r"^    case (\w+)", block, re.M)
            self.assertCountEqual(cases, list(leaves) + (list(retired) if kind == "official" else []))
            self.assertIn(f"{enum}(rawValue: key) {{ return .{kind}(page) }}", resolver)
            self.assertRegex(host, rf"case \.{kind}\(let tool\):\s*{kind}\(tool\)")
            renderer = host.split("private func " + kind + "(", 1)[1].split("\n    }", 1)[0]
            for name, view in leaves.items():
                with self.subTest(kind=kind, name=name):
                    suffix = "" if view.endswith(")") else r"(?:\(|\s*\{)"
                    self.assertRegex(case_body(renderer, name), r"\b" + re.escape(view) + suffix)
                targets.append("page." + name)
        dash = read("LilaShift/SharedDashboardDestination.swift")
        overview = host.split("struct AuroraDashboardPage:", 1)[1]
        self.assertIn("SharedDashboardDestination(destination: destination", overview)
        for name, view in OVERVIEWS.items():
            self.assertIn(view, case_body(overview if name == "advanced" else dash, name), name)
            targets.append("dash." + name)
        # Aliased leaves still need real compatibility renderers (verified above)
        # and one entry for their canonical destination, not two visible tools.
        raw = read("LilaShift/LilaShiftFeatureRegistry.swift").split("static let aliases:", 1)[1].split("\n    ]", 1)[0]
        aliases = dict(re.findall(r'"([\w.]+)": "([\w.]+)"', raw))
        self.assertEqual(len(set(targets)), len(targets))
        for target in targets:
            if target in aliases:
                self.assertIn(aliases[target], targets)
        visible = [target for target in targets if target not in aliases]
        self.assertCountEqual(visible, [item for group in directory_groups().values() for item in group])

    def test_aliases_and_cross_tab_links_use_the_canonical_target(self):
        registry = read("LilaShift/LilaShiftFeatureRegistry.swift")
        aliases = registry.split("static let aliases:", 1)[1].split("\n    ]", 1)[0]
        self.assertCountEqual(re.findall(r'"([\w.]+)": "([\w.]+)"', aliases), [
            ("dash.dvtLocation", "page.dvtLocation"), ("classic.backups", "page.backups"),
            ("extra.nodeSubscription", "extra.networkHub"), ("extra.studio", "page.wallpaperStudio"),
            ("page.liveCharts", "page.resourceMonitor")])
        monitor = read("LilaShift/W8ResourceMonitorView.swift")
        self.assertIn("W8TrendSections(store: store, network: network)", monitor)
        self.assertIn("W8ResourceMonitorView(startOnTrends: true)", read("LilaShift/W8LiveChartsView.swift"))
        self.assertNotIn("W8LiveChartsView()", read("LilaShift/OfficialToolsPage.swift"))
        self.assertNotIn("@StateObject private var liveChartsStore", read("LilaShift/LilaShiftApp.swift"))
        tabs = read("LilaShift/LilaShiftRootView.swift")
        self.assertIn("navigation.openAllTools()", tabs)
        self.assertIn("toolsRequest: request", tabs)
        links = tabs.split("struct AuroraFeatureLink<", 1)[1].split(".contextMenu", 1)[0]
        self.assertLess(links.index("openNetworkHub()"), links.index("NavigationLink(value:"))
        self.assertIn("AuroraFeatureRouteView(feature: feature)", links)
        self.assertIn("AuroraCatalogRoute(featureID: feature.id)", links)
        directory = read("LilaShift/LilaShiftToolDirectory.swift")
        self.assertIn("AuroraFeatureLink(feature: feature)", directory)
        self.assertIn("networkTools(query)", directory)
        self.assertIn("category: .network).filter { $0.auroraDestination != .networkHub }", directory)

    def test_sort_links_open_the_directory_editor_before_legacy_preferences(self):
        root = read("LilaShift/LilaShiftRootView.swift")
        settings = root.split("struct AuroraSettingsView:", 1)[1].split("\n}", 1)[0]
        self.assertEqual(settings.count('feature(id: "page.personalization")'), 1)
        self.assertNotIn("AuroraToolsCustomization()", settings)
        host = case_body(read("LilaShift/LilaShiftClassicPageHost.swift"), "personalization")
        self.assertRegex(host, r"AuroraToolsCustomization\s*\{\s*AuroraDocumentSessionPage\(usesDiagnostics: true\)")
        self.assertIn("PersonalizationCenterCard()", host)
        directory = read("LilaShift/LilaShiftToolDirectory.swift")
        self.assertIn("NavigationLink { preferences() }", directory)
        self.assertIn("order = LilaUsageStore.encode(ids)", directory)
        self.assertIn("hidden = LilaUsageStore.encode(updated.sorted())", directory)
        self.assertIn("listing.members[group]", directory)

    def test_home_and_directory_search_share_titles_and_ordering(self):
        registry = read("LilaShift/LilaShiftFeatureRegistry.swift")
        for key, title in {"appGlass": "应用液态玻璃", "networkProbe": "网络环境检测",
                           "wallpaperStudio": "壁纸与视频壁纸", "batteryPower": "充电速率",
                           "personalization": "整理工具"}.items():
            self.assertIn(f'case "page.{key}": ("{title}",', registry)
        self.assertIn("item.chineseName, item.englishTitle", registry)
        for name in ("LilaShiftHomeView", "LilaShiftRootView", "LilaShiftToolDirectory"):
            self.assertIn("LilaToolDirectory.search(query, order:", read("LilaShift/" + name + ".swift"))
        self.assertIn("return exact + related", registry)

    def test_four_page_deadline_includes_tap_and_keeps_failure_evidence(self):
        ui = read("UITests/LilaShiftNavigationUITests.swift").split("func testSamaeBeautyPagesOpenDirectly()", 1)[1]
        ui = ui.split("func testSigningPageReachableFromHome()", 1)[0]
        # Per-stage budgets (builds 6b2c165-6b2c2c51: the shared
        # 4 s total charged the runner's post-tap idle wait to
        # the page): title, hittable and enabled each get their
        # own 4 s clock via the stage helper, and a failed stage
        # keeps its screenshot evidence.
        self.assertIn('stage("title"', ui)
        self.assertIn('stage("hittable"', ui)
        self.assertIn('stage("enabled"', ui)
        self.assertIn("title.waitForExistence(timeout: 4)", ui)
        self.assertIn(r"control.wait(for: \.isHittable, toEqual: true, timeout: 4)", ui)
        self.assertIn(r"control.wait(for: \.isEnabled, toEqual: true, timeout: 4)", ui)
        self.assertIn("evidence.lifetime = .keepAlways", ui)
        self.assertNotIn("cache-status", ui)
        for name, file in [("passcode.choose-photo", "LilaShiftCardPreviewViews"),
                           ("dialer.refresh", "LowPortViews"),
                           ("preset.name", "SamaeBeauty/SamaeBeautyViews"),
                           ("icon-repo.load", "SamaeBeauty/SamaeBeautyViews")]:
            identifier = "samae-" + name
            self.assertIn(identifier, ui)
            self.assertIn(f'.accessibilityIdentifier("{identifier}")', read(f"LilaShift/{file}.swift"))

    def test_home_priorities_before_status_and_custom_actions(self):
        home = read("LilaShift/LilaShiftHomeView.swift").split("var body: some View", 1)[1]
        # 2026-12-22 device feedback: device + version/token cards pin
        # to the very top, ahead of common/quick actions.
        self.assertLess(home.index("deviceOverviewCard"), home.index("homeStatusCard"))
        self.assertLess(home.index("homeStatusCard"), home.index("coreCategory(common,"))
        for later in ("quickActionsSection", "smartStatusSection"):
            self.assertLess(home.index("coreCategory(common,"), home.index(later))
        self.assertIn("aurora-home-all-tools", home)
        # Priorities still resolve through AuroraHomeCore.Layout
        # from the same four preference inputs; since the P1-1 #6
        # memoization, body feeds those inputs to LayoutCache and
        # the cache performs the construction. Both halves pinned.
        self.assertIn("layoutCache.layout(for:", home)
        for input_name in ("gridEnabled: gridEnabled", "shortcuts: shortcutIDs",
                           "favoriteIDs:", "recentIDs:"):
            self.assertIn(input_name, home)
        whole = read("LilaShift/LilaShiftHomeView.swift")
        self.assertIn("AuroraHomeCore.Layout(gridEnabled: key.gridEnabled", whole)
        self.assertIn("layout.remaining.enumerated()", home)

    def test_directory_includes_home_while_keeping_tab_ownership(self):
        registry = read("LilaShift/LilaShiftFeatureRegistry.swift")
        # Home-owned entries file under .home; 工具排序 under .profile.
        self.assertIn('"page.facetStatusBar", "page.facetIconTheme", "page.facetBadges"',
                      registry)
        self.assertIn("return .home", registry)
        self.assertIn('"page.backups", "page.appearance", "page.personalization"',
                      registry)
        self.assertIn('case "page.personalization": ("整理工具", "Organize Tools")', registry)
        directory = read("LilaShift/LilaShiftToolDirectory.swift")
        for entry in ("dash.aiOnly", "dash.esimRegion", "page.dvtLocation",
                      "page.facetStatusBar", "page.launchArtwork"):
            self.assertIn(f'"{entry}"', directory)
        # 工具排序 stays reachable from the preferences.
        root = read("LilaShift/LilaShiftRootView.swift")
        self.assertIn('feature(id: "page.personalization")', root)
        self.assertIn("aurora-settings-tool-sorting", root)


if __name__ == "__main__":
    unittest.main()
