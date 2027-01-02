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
        "barkPush": "BarkPushView",
        "systemOverwrite": "SystemOverwriteView",
        "duoAdaptation": "DuoAdaptationView", "carrier5G": "Carrier5GView",
        "globalRefresh": "GlobalRefreshView",
        "systemTweaks": "SystemTweaksView", "signingHealth": "SigningHealthView",
        "autoRestore": "AutoRestoreView", "healthCenter": "HealthCenterView",
        "systemAdjust": "SystemAdjustView", "dialerTheme": "DialerSkinView",
        "homePreset": "SamaeHomePresetView", "iconThemeRepo": "SamaeIconThemeRepoView",
        "pluginInject": "PluginInjectView", "appSourceStore": "AppSourceView",
        "shortcutsActions": "ShortcutsActionsView", "carPlayWallpaper": "CarPlayWallpaperView",
        "adLock": "AdLockView", "esimWizard": "ESIMWizardView", "customResolution": "ResolutionView",
        "kernelLab": "KernelChannelLabView",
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
    "extra.cloudBackup": ("cloudBackup", "CloudBackupView"),
    "extra.modelSpoof": ("modelSpoof", "AuroraDashboardPage"),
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
    directory = read("GestaltX/AuroraToolDirectory.swift")
    table = directory.split("var orderedIDs:", 1)[1].split("private static let membership", 1)[0]
    return {name: re.findall(r'"([\w.]+)"', ids) for name, ids in
            re.findall(r"case \.(\w+):\s*return \[([^\]]+)\]", table)}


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

    def test_diagnostic_sorting_and_move_buttons_share_the_complete_order(self):
        ids = read("GestaltX/HomeDiagnosticsSection.swift")
        view = read("GestaltX/PersonalizationCenterViews.swift")
        self.assertIn("(known + defaultOrder).filter { seen.insert($0).inserted }", ids)
        self.assertIn("orderedSections(settings).filter", ids)
        self.assertIn("var order = orderedSections(settings)", ids)
        self.assertIn("HomeDiagnosticsSectionID.orderedSections(settings)", view)
        self.assertEqual(view.count("HomeDiagnosticsSectionID.movedOrder(settings,"), 2)
        self.assertNotIn("settings.homeSectionOrder", view)

    def test_home_core_categories_keep_fixed_order(self):
        home = read("GestaltX/AuroraHomeView.swift")
        sections = home.split("static var sections", 1)[1].split(
            "static var orderedIDs", 1)[0]
        # 6.4.11 rollback ruling: Home is back to the 6.4.9
        # compact single section — the five headline features
        # in the owner's order plus the model-spoofing row that
        # joined Home in 6.4.10 — plus the characteristics
        # panel; every other feature lives on the Tools page.
        # The old scenario sections (58000062) stay retired.
        titles = ("主要功能",)
        positions = [sections.index(title) for title in titles]
        self.assertEqual(positions, sorted(positions))
        self.assertNotIn("实验性功能，效果因机型与系统版本而异", sections)
        core = ['"dash.aiOnly"', '"page.esimWizard"', '"page.dvtLocation"',
                '"page.beautify"', '"extra.modelSpoof"']
        positions = [sections.index(entry) for entry in core]
        self.assertEqual(positions, sorted(positions))
        self.assertNotIn('"dash.unlock"', sections)
        # Nothing beyond the two bands is curated onto Home;
        # watch settings and the health centre in particular
        # hold no static home slots.
        for entry in ("page.wallpaperStudio",
                      "page.funCacheClean", "page.funContainers", "page.fileBrowser",
                      "page.funCallTone", "page.watchPairing", "page.healthCenter",
                      "page.funHomeLayout", "page.funFontInstaller",
                      "page.funSpringBoard", "page.ipaAudit"):
            self.assertNotIn(f'"{entry}"', sections, entry)
        self.assertNotIn('id: "newFeatures"', sections)
        self.assertNotIn("page.personalization", sections)
        self.assertNotIn("home.moreTools", home)
        # One header implementation offers the tools jump (the
        # single compact section's header); it lands on the
        # same tools page.
        self.assertEqual(home.count("selectCategory(.tools)"), 1)
        self.assertNotIn('"dash.advanced"', home)
        self.assertIn("NavigationLink { AuroraToolsView() }", home)
        # The characteristics panel is part of Home's showcase.
        self.assertIn("aurora-home-highlights", home)
        self.assertIn("紫序的特点", home)
        for text in ("Text(entry.displayName)", "AuroraFeatureLink(feature: entry,",
                     "LazyVStack(alignment: .leading, spacing: 0)",
                     "!AuroraHomeCore.featureIDs.contains($0.id)"):
            self.assertIn(text, home, text)

    def test_all_canonical_routes_have_one_directory_position(self):
        # Resolve registrations from their source tables, including native
        # and dashboard routes, rather than counting strings in the UI.
        registry = read("GestaltX/AuroraFeatureRegistry.swift")
        extras = registry.split("private static var extraFeatures:", 1)[1]
        native = re.findall(r'LilaFeature\(\s*id: "([\w.]+)"', extras)
        pages = re.findall(r'page\(id: "([\w.]+)"', read("GestaltX/FeatureCatalog.swift"))
        dashboard = read("GestaltX/DashboardV3.swift").split("enum DashboardV3Destination:", 1)[1]
        dash = ["dash." + name.strip() for name in
                re.search(r"^    case (.+)$", dashboard, re.M).group(1).split(",")]
        aliases = registry.split("static let aliases:", 1)[1].split("\n    ]", 1)[0]
        aliases = dict(re.findall(r'"([\w.]+)": "([\w.]+)"', aliases))
        all_ids = native + pages + dash
        expected = set(all_ids).difference(aliases)
        self.assertEqual(len(set(all_ids)), len(all_ids))
        self.assertTrue(set(aliases.values()) <= expected)

        directory = read("GestaltX/AuroraToolDirectory.swift")
        groups = directory.split("var orderedIDs:", 1)[1].split("private static let membership", 1)[0]
        listed = re.findall(r'"([\w.]+)"', groups)
        self.assertCountEqual(listed, expected)
        # Alias keys are real registrations: catalog / native /
        # dashboard ids, or destination-only leaf ids (an
        # AuroraOfficialPage case with a real renderer but no
        # catalog page of its own — page.walletCardSkin, whose
        # alias folds the W10 wallet page into the Facet one).
        destination = read("GestaltX/AuroraDestination.swift")
        leaf_ids = set()
        for enum_name in ("AuroraDiagnosticPage", "AuroraDocumentPageID",
                          "AuroraOfficialPage", "AuroraCreativePage"):
            block = destination.split("enum " + enum_name, 1)[1].split("\n}", 1)[0]
            leaf_ids.update("page." + name
                            for name in re.findall(r"^    case (\w+)", block, re.M))
        self.assertTrue(set(aliases).issubset(set(all_ids) | leaf_ids))
        self.assertTrue({"page.deviceDiagnostics", "page.watchPairing", "extra.networkHub"} <= expected)
        self.assertNotIn("page.watchGestalt", all_ids)
        self.assertIn(r"LilaFeatureRegistry.visible.map(\.id)", directory)
        self.assertIn("LilaFeatureRegistry.canonicalIDs", directory)
        self.assertEqual(directory.count("ForEach(listing.groups)"), 2)
        self.assertIn("listing.resolved(filter)", directory)
        self.assertNotIn("flatOrder", directory)

        home = read("GestaltX/AuroraHomeView.swift").split("static var sections:", 1)[1]
        arrays = re.findall(r'entryIDs: \[([^\]]+)\]', home.split("static var orderedIDs", 1)[0])
        entries = [re.findall(r'"([\w.]+)"', group.replace("signingID", '"home.signing"'))
                   for group in arrays]
        # 6.4.11 rollback ruling: the single compact section
        # holds the five headline features in the 6.4.9 order,
        # with model spoofing kept as its last compact row.
        self.assertEqual(entries, [["dash.aiOnly", "page.esimWizard", "page.dvtLocation",
                                    "home.signing", "page.beautify", "extra.modelSpoof"]])
        flat = [name for group in entries for name in group]
        self.assertEqual(len(set(flat)), len(flat))
        self.assertTrue(set(flat) <= expected)
        self.assertTrue(all(entries))

    def test_each_home_group_is_an_ordered_subset_of_its_directory_category(self):
        home = read("GestaltX/AuroraHomeView.swift").split("static var sections:", 1)[1]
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
        # 6.4.11 rollback ruling: Home has exactly the one
        # compact section; everything else lives in the tool
        # directory, whose group order and membership are
        # pinned by the directory assertions above.
        self.assertEqual([name for name, _ in sections], ["common"])
        band = re.findall(r'"([\w.]+)"', sections[0][1])
        self.assertEqual(band, ["dash.aiOnly", "page.esimWizard", "page.dvtLocation",
                                "home.signing", "page.beautify", "extra.modelSpoof"])

    def test_every_page_routes_to_its_own_renderer_not_just_a_valid_id(self):
        destination = read("GestaltX/AuroraDestination.swift")
        resolver = destination.split("static func resolve(", 1)[1].split("var identifier:", 1)[0]
        self.assertIn("let id = LilaFeatureRegistry.canonicalID(id)", resolver)
        self.assertIn('id.hasPrefix("dash.")', resolver)
        self.assertIn("return .dashboard(dashboard)", resolver)
        self.assertIn('id.hasPrefix("page.")', resolver)
        direct = re.findall(r'case "([\w.]+)": return \.(\w+)', resolver)
        self.assertCountEqual(direct, [(key, route) for key, (route, _) in DIRECT.items()])
        host = read("GestaltX/AuroraClassicPageHost.swift")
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
        dash = read("GestaltX/SharedDashboardDestination.swift")
        overview = host.split("struct AuroraDashboardPage:", 1)[1]
        self.assertIn("SharedDashboardDestination(destination: destination", overview)
        for name, view in OVERVIEWS.items():
            self.assertIn(view, case_body(overview if name == "advanced" else dash, name), name)
            targets.append("dash." + name)
        # Aliased leaves still need real compatibility renderers (verified above)
        # and one entry for their canonical destination, not two visible tools.
        raw = read("GestaltX/AuroraFeatureRegistry.swift").split("static let aliases:", 1)[1].split("\n    ]", 1)[0]
        aliases = dict(re.findall(r'"([\w.]+)": "([\w.]+)"', raw))
        self.assertEqual(len(set(targets)), len(targets))
        for target in targets:
            if target in aliases:
                self.assertIn(aliases[target], targets)
        visible = [target for target in targets if target not in aliases]
        self.assertCountEqual(visible, [item for group in directory_groups().values() for item in group])

    def test_aliases_and_cross_tab_links_use_the_canonical_target(self):
        registry = read("GestaltX/AuroraFeatureRegistry.swift")
        aliases = registry.split("static let aliases:", 1)[1].split("\n    ]", 1)[0]
        self.assertCountEqual(re.findall(r'"([\w.]+)": "([\w.]+)"', aliases), [
            ("dash.dvtLocation", "page.dvtLocation"), ("classic.backups", "page.backups"),
            ("extra.nodeSubscription", "extra.networkHub"), ("extra.studio", "page.wallpaperStudio"),
            ("page.liveCharts", "page.resourceMonitor"),
            # Consolidation (2027-01-02): health data lives in
            # the Watch area; the old health id opens the Watch
            # hub instead of standing as its own entry.
            ("page.healthCenter", "page.watchPairing"),
            # Consolidation (2027-01-02): the W10 wallet-card
            # page folds into the Facet wallet-card page — one
            # wallet entry, not two implementations.
            ("page.walletCardSkin", "page.facetWalletCard")])
        monitor = read("GestaltX/W8ResourceMonitorView.swift")
        self.assertIn("W8TrendSections(store: store, network: network)", monitor)
        self.assertIn("W8ResourceMonitorView(startOnTrends: true)", read("GestaltX/W8LiveChartsView.swift"))
        self.assertNotIn("W8LiveChartsView()", read("GestaltX/OfficialToolsPage.swift"))
        self.assertNotIn("@StateObject private var liveChartsStore", read("GestaltX/GestaltXApp.swift"))
        tabs = read("GestaltX/AuroraRootView.swift")
        self.assertIn("navigation.openAllTools()", tabs)
        self.assertIn("toolsRequest: request", tabs)
        links = tabs.split("struct AuroraFeatureLink<", 1)[1].split(".contextMenu", 1)[0]
        self.assertLess(links.index("openNetworkHub()"), links.index("NavigationLink(value:"))
        self.assertIn("AuroraFeatureRouteView(feature: feature)", links)
        self.assertIn("AuroraCatalogRoute(featureID: feature.id)", links)
        directory = read("GestaltX/AuroraToolDirectory.swift")
        self.assertIn("AuroraFeatureLink(feature: feature)", directory)
        self.assertIn("networkTools(query)", directory)
        self.assertIn("category: .network).filter { $0.auroraDestination != .networkHub }", directory)

    def test_sort_links_open_the_directory_editor_before_legacy_preferences(self):
        root = read("GestaltX/AuroraRootView.swift")
        settings = root.split("struct AuroraSettingsView:", 1)[1].split("\n}", 1)[0]
        self.assertEqual(settings.count('feature(id: "page.personalization")'), 1)
        self.assertNotIn("AuroraToolsCustomization()", settings)
        host = case_body(read("GestaltX/AuroraClassicPageHost.swift"), "personalization")
        self.assertRegex(host, r"AuroraToolsCustomization\s*\{\s*AuroraDocumentSessionPage\(usesDiagnostics: true\)")
        self.assertIn("PersonalizationCenterCard()", host)
        directory = read("GestaltX/AuroraToolDirectory.swift")
        self.assertIn("NavigationLink { preferences() }", directory)
        self.assertIn("order = LilaUsageStore.encode(ids)", directory)
        self.assertIn("hidden = LilaUsageStore.encode(updated.sorted())", directory)
        self.assertIn("listing.members[group]", directory)

    def test_home_and_directory_search_share_titles_and_ordering(self):
        registry = read("GestaltX/AuroraFeatureRegistry.swift")
        for key, title in {"appGlass": "应用液态玻璃", "networkProbe": "网络环境检测",
                           "wallpaperStudio": "壁纸与视频壁纸", "batteryPower": "充电速率",
                           "personalization": "整理工具"}.items():
            self.assertIn(f'case "page.{key}": ("{title}",', registry)
        self.assertIn("item.chineseName, item.englishTitle", registry)
        for name in ("AuroraHomeView", "AuroraRootView", "AuroraToolDirectory"):
            self.assertIn("LilaToolDirectory.search(query, order:", read("GestaltX/" + name + ".swift"))
        self.assertIn("return exact + related", registry)

    def test_four_page_deadline_includes_tap_and_keeps_failure_evidence(self):
        ui = read("UITests/AuroraNavigationUITests.swift").split("func testSamaeBeautyPagesOpenDirectly()", 1)[1]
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
        for name, file in [("passcode.choose-photo", "W10AirCardViews"),
                           ("dialer.refresh", "LowPortViews"),
                           ("preset.name", "SamaeBeauty/SamaeBeautyViews"),
                           ("icon-repo.load", "SamaeBeauty/SamaeBeautyViews")]:
            identifier = "samae-" + name
            self.assertIn(identifier, ui)
            self.assertIn(f'.accessibilityIdentifier("{identifier}")', read(f"GestaltX/{file}.swift"))

    def test_home_priorities_before_status_and_custom_actions(self):
        home = read("GestaltX/AuroraHomeView.swift").split("var body: some View", 1)[1]
        # 2026-12-22 device feedback: device + version/token cards pin
        # to the very top, ahead of common/quick actions.
        self.assertLess(home.index("deviceOverviewCard"), home.index("homeStatusCard"))
        self.assertLess(home.index("homeStatusCard"), home.index("coreCategory(common"))
        for later in ("quickActionsSection", "smartStatusSection"):
            self.assertLess(home.index("coreCategory(common"), home.index(later))
        self.assertIn("aurora-home-all-tools", home)
        # Priorities still resolve through AuroraHomeCore.Layout
        # from the same four preference inputs; since the P1-1 #6
        # memoization, body feeds those inputs to LayoutCache and
        # the cache performs the construction. Both halves pinned.
        self.assertIn("layoutCache.layout(for:", home)
        for input_name in ("gridEnabled: gridEnabled", "shortcuts: shortcutIDs",
                           "favoriteIDs:", "recentIDs:"):
            self.assertIn(input_name, home)
        whole = read("GestaltX/AuroraHomeView.swift")
        self.assertIn("AuroraHomeCore.Layout(gridEnabled: key.gridEnabled", whole)
        self.assertIn("layout.remaining.enumerated()", home)

    def test_directory_includes_home_while_keeping_tab_ownership(self):
        registry = read("GestaltX/AuroraFeatureRegistry.swift")
        # Home-owned entries file under .home; 工具排序 under .profile.
        self.assertIn('"page.facetStatusBar", "page.facetIconTheme", "page.facetBadges"',
                      registry)
        self.assertIn("return .home", registry)
        self.assertIn('"page.backups", "page.appearance", "page.personalization"',
                      registry)
        self.assertIn('case "page.personalization": ("整理工具", "Organize Tools")', registry)
        directory = read("GestaltX/AuroraToolDirectory.swift")
        for entry in ("dash.aiOnly", "dash.esimRegion", "page.dvtLocation",
                      "page.facetStatusBar", "page.launchArtwork"):
            self.assertIn(f'"{entry}"', directory)
        # 工具排序 stays reachable from the preferences.
        root = read("GestaltX/AuroraRootView.swift")
        self.assertIn('feature(id: "page.personalization")', root)
        self.assertIn("aurora-settings-tool-sorting", root)


if __name__ == "__main__":
    unittest.main()
