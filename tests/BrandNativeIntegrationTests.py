# SPDX-License-Identifier: GPL-3.0-only
from pathlib import Path
import plistlib
import unittest

ROOT = Path(__file__).resolve().parents[1] / "GestaltX"
def read(path):
    return (ROOT / path).read_text(encoding="utf-8")

class BrandNativeIntegrationTests(unittest.TestCase):
    def test_theme_reaches_native_window_not_just_the_snapshot_host(self):
        info = plistlib.loads((ROOT.parent / "Configuration/App-Info.plist").read_bytes())
        self.assertEqual(info.get("UIUserInterfaceStyle", "Automatic"), "Automatic")
        source = read("AuroraRootView.swift")
        self.assertIn(".preferredColorScheme(theme.mode.preferredScheme)", source)
        self.assertIn('accessibilityIdentifier("aurora-appearance")', source)
        self.assertIn("LilaThemeMode.appearanceChoices", source)
        self.assertIn("@AppStorage(LilaThemeMode.storageKey)", source)
        self.assertNotIn('Text(L("Native"))', source)

    def test_motion_and_pairing_controls_use_appearance_aware_surfaces(self):
        card = read("DVTPort/UI/DVTLocationPage.swift").split("private var motionControls:", 1)[1].split("private var canStart:", 1)[0]
        self.assertIn(".background(Color.lilaOpaqueSurface", card)
        self.assertNotIn(".background(.white", card)
        pairing = read("DVTPort/UI/DVTPairingView.swift")
        self.assertIn(".foregroundStyle(NativeDesign.onTint)", pairing)
        self.assertIn(".background(Color.gestaltAccent, in: Circle())", pairing)

    def test_studio_import_and_core_primary_actions_have_readable_contrast_pairs(self):
        studio = read("WallpaperLibraryViews.swift").split("private var galleryHeading:", 1)[1].split('accessibilityIdentifier("studio-import")', 1)[0]
        self.assertIn(".foregroundStyle(NativeDesign.onTint)", studio)
        self.assertIn(".background(LilaColors.brand", studio)
        for filename in ("AuroraHomeView.swift", "Signing/SigningView.swift", "CloudBackupView.swift",
                         "NetworkHub/NetworkHubSubscriptionsView.swift", "NetworkHub/NetworkHubProtectionView.swift",
                         "BackupsViews.swift"):
            with self.subTest(file=filename):
                body = read(filename)
                count = body.count(".buttonStyle(.borderedProminent)")
                self.assertGreater(count, 0)
                self.assertEqual(count, body.count(".tint(NativeDesign.prominentFill)"))

    def test_install_checks_record_and_inventory_before_starting_work(self):
        worker = read("Signing/SigningWorker.swift")
        install = worker.split("func signAndInstall(task:", 1)[1]
        self.assertLess(install.index("try Self.requireInstallPairing(store)"), install.index("try workDirectory()"))
        check = worker.split("static func requireInstallPairing", 1)[1].split("func overview()", 1)[0]
        self.assertIn("try store.hasPairingFile()", check)
        self.assertNotIn("loadPeerDevice", check)
        inventory = worker.split("let inventory = try SigningImportStepError.run(", 1)[1]
        self.assertLess(inventory.index("try BundleSigner.componentIdentifiers(in: app)"),
                        inventory.index("try pendingStore.save("))
        self.assertIn("identifiers.first == info.bundleID", inventory)
        self.assertIn("componentIDs: inventory", inventory)
        self.assertIn("if handoff != nil", inventory.split("try pendingStore.save(", 1)[0])
        self.assertIn("try SigningStorage.loadAccountIfPresent()", worker)
        self.assertIn("guard try key(create: false) == newKey", read("Signing/SigningStorage.swift"))

    def test_version_labels_explicitly_import_the_variant_module(self):
        # Xcode 27 member import visibility: importing SigningCenter transitively
        # is not enough for enum cases declared in the package.
        for source in ("AuroraRootView.swift", "AuroraHomeView.swift"):
            body = read(source)
            self.assertIn("import SigningEngine", body.split("struct ", 1)[0])
            self.assertIn("let variant = signing.overview.displayVariant", body)
            self.assertIn("variant == .full", body)
            self.assertIn("overviewStale", body)

    def test_display_roles_never_authorize_renewal_or_guess_free_for_registration(self):
        worker = read("Signing/SigningWorker.swift")
        self.assertIn("variant ?? installedLayout?.variant", worker)
        renewal = worker.split("var renewalIDs:",1)[1].split("var capabilities:",1)[0]
        self.assertIn("guard let variant else { return [] }", renewal)
        self.assertNotIn("displayVariant", renewal)
        request = worker.split("func installedComponentIDs()",1)[1].split("static func requireInstallPairing",1)[0]
        self.assertIn("BundleSigner.installedComponentIDs", request)
        self.assertIn("throw SigningPackageIssue.installedIdentity", request)
        self.assertNotIn("BuildVariant.free.componentIDs", request)
        self.assertIn("let coversComponents = overview.variant != nil && !componentProfiles.isEmpty", worker)

    def test_pull_refresh_reads_only_summary_and_never_overwrites_a_document(self):
        home = read("AuroraHomeView.swift")
        self.assertIn(".refreshable { await refreshSummary() }", home)
        pull = home.split("private func refreshSummary()", 1)[1].split("private func refreshStorageIfNeeded", 1)[0]
        for required in ("refreshStorageIfNeeded(force: true)", "refreshPairingStatus()",
                         "refreshBattery()", "certificate.recheckSignature()", "vpnRevision &+= 1"):
            self.assertIn(required, pull)
        for side_effect in ("model.connect(", "checkForUpdates(", "tunnel.start(", "tunnel.stop("):
            self.assertNotIn(side_effect, pull)
        self.assertIn("HomeSummaryRefresh.run(", pull)
        self.assertLess(pull.index("await signing.readOverview()"), pull.index("await certificate.recheckSignature()"))
        self.assertIn("lastSummaryDuration = elapsed", pull)
        self.assertIn('accessibilityIdentifier("home-local-refresh-duration")', home)
        self.assertIn("certificate.refreshOnForeground()", home)
        self.assertIn("Task.detached", home.split("private func refreshPairingStatus()", 1)[1].split("private func probeSmartStatus()", 1)[0])

    def test_network_surfaces_only_poll_local_counters_for_the_same_session(self):
        detail = read("NetworkHub/NetworkHubTunnelView.swift")
        hub = read("NetworkHub/NetworkHubView.swift")
        for page in [hub, detail]:
            self.assertIn("HubLiveReadings(tunnel: tunnel)", page)
            self.assertIn("await tunnel.pollVisibleTraffic()", page)
        sample = detail.split("func readTraffic() async", 1)[1].split("func runProxyMeasurement()", 1)[0]
        for value in ["request == trafficRequest", "connectedAt == sessionStart", "await message(1)",
                      "clearTraffic(unavailable: true)", "while !Task.isCancelled, state == .connected"]:
            self.assertIn(value, sample)
        self.assertNotIn("message(2", sample)
        self.assertIn("state != .connected || previousStart != connectedAt", detail)
        self.assertIn("latestLiveSample", detail)
        self.assertIn("tunnel.refreshFromSystem()", hub.split(".refreshable {", 1)[1])

    def test_retired_thermal_action_has_no_mutating_switch_or_search_alias(self):
        tweaks = read("SystemTweaksView.swift")
        view = tweaks.split("struct SystemTweaksView:", 1)[1].split("struct SigningHealthView:", 1)[0]
        self.assertNotIn("thermal", view.lower())
        self.assertNotIn("setThermalDisabled", tweaks)
        self.assertNotIn("thermalKey: true", tweaks)
        self.assertIn("guard thermalNeedsRestore, let record", tweaks)
        self.assertIn('guard let record = backupRecord("thermal.plist")', tweaks)
        for name in ("AuroraFeatureRegistry.swift", "FeatureCatalog.swift"):
            for retired in ("移除温控", "Thermal & Updates"):
                self.assertNotIn(retired, read(name))

    def test_brand_front_door_uses_real_controls_not_preview_data(self):
        home = read("AuroraHomeView.swift")
        self.assertIn("NavigationLink { CloudBackupView() }", home)
        self.assertIn("confirmedUploadKey", home)
        self.assertIn("LilaBrandCanvas()", home)
        self.assertIn("LilaToolGem(", home)
        self.assertIn("essentialsOrder = LilaUsageStore.encode(ids)", home)
        for fn in ("CloudBackup.swift", "CloudBackupView.swift"):
            body = read(fn)
            self.assertEqual(body.count("removeObject(forKey: CloudBackupAuto.digestDefaultsKey)"),
                             body.count("removeObject(forKey: CloudBackupAuto.confirmedUploadKey)"))
        tunnel = read("NetworkHub/NetworkHubTunnelView.swift")
        self.assertIn("if stopAllowed { tunnel.stop() }", tunnel)
        self.assertIn("else if launchAllowed", tunnel)
        self.assertIn("!tunnel.measurementIsStale", tunnel)
        self.assertIn("LilaVPNOrbit(", tunnel)

    def test_vpn_choice_changes_remain_drafts_until_start_and_clear_with_network_data(self):
        src = read("NetworkHub/NetworkHubTunnelView.swift")
        draft = src.split(".onChange(of: form)", 1)[1].split(".onChange(of: tunnel.activeSettings)", 1)[0]
        self.assertLess(draft.index("guard configurationPanel == .edit"), draft.index("tunnel.remember(updated)"))
        self.assertIn("choice: choice.persistedForm", src)
        self.assertIn("record.choice.ruleSources.isEmpty", src)
        self.assertIn("record.generation == generation", src)
        start = src.split("func start(", 1)[1].split("await waitForOutcome(", 1)[0]
        self.assertLess(start.rindex("try session.startTunnel("), start.index("HubLastAppliedChoice.encode("))
        clear = src.split("static func eraseRoutingSettings()", 1)[1].split("HubRuleSourceKeychain.erase()", 1)[0]
        self.assertIn("lastAppliedChoice", clear)
        view = src.split("private var connectionSection: some View", 1)[1].split("private var displayedSettings", 1)[0]
        unavailable = view.split("else if configurationPanel == .unavailable {", 1)[1].split("else if configurationPanel == .current", 1)[0]
        self.assertIn("SigningHealthView()", unavailable)
        self.assertNotIn("activeSummary", unavailable)
        self.assertNotIn("tunnel.status == .connected", view)
        self.assertNotIn("现有连接不受影响", view)

    def test_unverified_ui_does_not_claim_reconnect_or_assistant_support(self):
        for file in ("NetworkHub/NetworkHubTunnelView.swift", "NetworkHub/NetworkHubView.swift"):
            self.assertIn("tunnel.autoReconnectText", read(file))
        # The in-app Siri model endpoint check was removed as a
        # product decision (2027-01-01); its entry points stay gone.
        self.assertNotIn("Siri Model Endpoint Check", read("AuroraFeatureRegistry.swift"))
        self.assertNotIn("page.siriLLM", read("AuroraFeatureRegistry.swift"))
        self.assertIn("scrolledUnderHeader", read("AuroraHomeView.swift"))
        self.assertIn("signingAction(", read("Signing/SigningView.swift"))

    def test_scroll_identifier_does_not_overwrite_safe_area_children(self):
        marker = '.accessibilityIdentifier("aurora-screen-home")'
        self.assertNotIn(marker, read("AuroraRootView.swift"))
        home = read("AuroraHomeView.swift")
        self.assertEqual(home.count(marker), 1)
        self.assertLess(home.index(marker), home.index(".safeAreaInset(edge: .top"))
        for label in ("wordmark", "open-search", "settings", "search-field", "search-close"):
            self.assertEqual(home.count('.accessibilityIdentifier("aurora-home-' + label + '")'), 1)

    def test_signing_options_are_explicit_per_ipa_and_recheck_actual_grants(self):
        ui = read("Signing/SigningView.swift")
        self.assertIn("@State private var showsSigningOptions = false", ui)
        change = ui.split(".onChange(of: center.overview.pendingImport)", 1)[1].split(".onAppear", 1)[0]
        for flag in ("installConfirmation = nil", "showsSigningOptions = false", "selectedPluginIDs = []",
                     "pluginWeakDowngrade = false", "enhanceDraft = SigningEnhanceDraft()"):
            self.assertIn(flag, change)
        options = ui.split("private func signingOptions(", 1)[1].split("private var otherAppsSection:", 1)[0]
        expanded = options.split("if showsSigningOptions {", 1)[1].split("} else if changed", 1)[0]
        self.assertIn("SigningEnhanceSection(", expanded)
        self.assertIn("PluginSelectionSection(", expanded)
        self.assertIn("signing-options-summary", options)
        selection = read("PluginInject/PluginInjectView.swift").split("struct PluginSelectionSection:", 1)[1]
        self.assertNotIn("selectedIDs = enabledRecords.map", selection)
        self.assertIn("selectedIDs = selectedIDs.filter", selection)
        enhancement = read("Signing/SigningEnhanceView.swift")
        self.assertIn(".task(id: center.overview.pendingImport)", enhancement)
        self.assertIn("item == photoItem, pending == center.overview.pendingImport", enhancement)
        self.assertIn("pendingMemoryGrant(for: pending, renameTarget: confirmedRenameTarget)", expanded)
        self.assertIn("requiresIncreasedMemory: enhancements.increasedMemory", read("Signing/SigningCenter.swift"))

    def test_single_watch_session_and_system_handled_watch_faces(self):
        self.assertIn("WatchGestaltView {", read("AuroraClassicPageHost.swift"))
        watch = read("WatchGestalt/WatchGestaltView.swift")
        self.assertIn("try await CLKWatchFaceLibrary().addWatchFace(at: url)", watch)
        self.assertNotIn("sendImmediate(", watch)
        self.assertIn("WatchGestaltTransport.shared", read("HealthCenterView.swift"))
        self.assertNotIn("session.delegate =", read("HealthCenterView.swift"))
        self.assertIn("sessionWatchStateDidChange", read("WatchGestalt/WatchGestaltWire.swift"))
