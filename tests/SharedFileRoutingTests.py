from pathlib import Path
import plistlib
import unittest

ROOT = Path(__file__).resolve().parents[1]


def read(relative):
    return (ROOT / relative).read_text(encoding="utf-8")


class SharedFileRoutingTests(unittest.TestCase):
    """Shared/opened files dispatch by kind; only a MobileGestalt
    plist may reach MobileGestalt verification."""

    def test_classifier_table(self):
        source = read("Shared/SharedFileRouting.swift")
        for fragment in [
            'case "plist", "xml": return .mobileGestaltPlist',
            'case "ipa": return .ipa',
            'case "p12", "pfx", "cer": return .certificate',
            'case "mobileprovision", "provisionprofile": return .profile',
            'case "p8": return .teamKey',
            'case "gpx": return .gpx',
            'case "yaml", "yml", "json", "txt", "lilanodes", "conf": return .network',
            "return .unknown",
        ]:
            self.assertIn(fragment, source)

    def test_share_extension_dispatches_before_plist_inbox(self):
        source = read("ShareExtension/ShareViewController.swift")
        self.assertIn("SharedFileKind.resolve(suggestedName: suggestedName", source)
        self.assertIn("fileName: url.lastPathComponent", source)
        self.assertIn("SharedRoutedInbox.stage(url, kind: kind, name: name)", source)
        self.assertIn("case .unknown:", source)
        self.assertIn("throw SharedRoutedInbox.InboxError.unsupported", source)
        # The plist inbox is only reached from the plist/wallpaper arm.
        self.assertIn("case .mobileGestaltPlist, .wallpaper:", source)

    def test_direct_open_dispatches_and_legacy_queue_is_guarded(self):
        source = read("LilaShift/LilaShiftDocumentIntake.swift")
        self.assertIn("switch SharedFileKind.classify(name: url.lastPathComponent)", source)
        self.assertIn("captureRouted(url)", source)
        self.assertIn("guard queuedKind == .mobileGestaltPlist else", source)
        self.assertIn("presentRoutedImports()", source)

    def test_discard_dialog_messages_bind_the_presented_file(self):
        for path, presented in (("LilaShift/DVTPort/UI/DVTLocationPage.swift", "routeToDiscard"),
                                ("LilaShift/Signing/SigningView.swift", "pendingDiscard")):
            with self.subTest(path=path):
                dialog = read(path).split("presenting: " + presented + ")", 1)[1]
                actions, message = dialog.split("} message:", 1)
                self.assertIn("SharedRoutedInbox.discard(entry)", actions)
                self.assertRegex(message, r"^\s*\{\s*entry in\s*Text\(verbatim: entry\.name\)")

    def test_destination_pages_claim_routed_entries(self):
        signing = read("LilaShift/Signing/SigningView.swift")
        self.assertIn("claimRoutedImports()", signing)
        self.assertIn("handlePick(kind: .profiles, urls: [file])", signing)
        self.assertIn("accepted = await center.importIPA(file)", signing)
        self.assertIn("if accepted && !SharedRoutedInbox.discard(entry)", signing)
        self.assertIn("shared copy remains", signing)
        self.assertNotIn("SharedRoutedInbox.claimOldest", signing)
        location = read("LilaShift/DVTPort/UI/DVTLocationPage.swift")
        self.assertIn("claimRoutedGPX()", location)
        self.assertIn("viewModel.importGPX(from: file, routedEntry: entry)", location)
        vm = read("LilaShift/DVTPort/UI/DVTLocationViewModel.swift")
        self.assertLess(vm.index("self.applyGPX(parsed"), vm.index("SharedRoutedInbox.discard(routedEntry)"))
        model = read("LilaShift/NetworkHub/NetworkHubModel.swift")
        self.assertIn("sharedRoutedConfiguration", model)
        self.assertIn("acceptRoutedConfiguration(routed)", model)
        routed = model.split("private func acceptRoutedConfiguration(", 1)[1].split("func runDueRefresh", 1)[0]
        self.assertIn("SharedRoutedInbox.payload(for: entry)", routed)
        self.assertNotIn("claimOldest", routed)
        self.assertLess(routed.index("try await self.importSharedPayload"), routed.index("SharedRoutedInbox.discard(entry)"))

    def test_new_document_suffixes_are_registered_in_the_main_app(self):
        info = plistlib.loads((ROOT / "Configuration/App-Info.plist").read_bytes())
        claimed = {k for t in info["CFBundleDocumentTypes"] for k in t["LSItemContentTypes"]}
        registered = {ext: t["UTTypeIdentifier"] for t in info["UTImportedTypeDeclarations"]
                      for ext in t["UTTypeTagSpecification"]["public.filename-extension"]}
        for ext in ("ipa", "cer", "pfx", "p12", "mobileprovision", "provisionprofile", "p8", "gpx", "conf"):
            self.assertIn(registered[ext], claimed)
        self.assertNotEqual(registered["cer"], registered["p12"])

    def test_cold_start_scans_routes_before_reading_and_serializes_sheets(self):
        src = read("LilaShift/LilaShiftDocumentIntake.swift")
        launch = src.split("private func autoRead()", 1)[1].split("private var canPresentSharedImport", 1)[0]
        self.assertLess(launch.index("await presentRoutedImports()"), launch.index("readAutomaticallyIfNeeded"))
        self.assertIn("if scanningRouted { rescanRouted = true; return true }", src)
        self.assertIn("NotificationCenter.default.post(name: SharedRoutedInbox.notification", src)
        self.assertEqual(src.count("onDismiss: routedSheetClosed"), 2)

    def test_home_keeps_status_rows_readable_on_narrow_devices(self):
        src = read("LilaShift/LilaShiftHomeView.swift")
        overview = src.split("private var deviceOverviewCard:", 1)[1].split("private var permissionSummary:", 1)[0]
        self.assertEqual(overview.count('accessibilityIdentifier("home-signing-permissions")'), 1)
        self.assertEqual(overview.count('accessibilityIdentifier("home-device-read")'), 1)
        self.assertIn("ViewThatFits(in: .horizontal)", overview.split("private func accessItem", 1)[1])
        metrics = src.split("private func metric(", 1)[1].split("private var deviceReadStatus", 1)[0]
        self.assertIn(".accessibilityValue(value)", metrics)
        self.assertIn("deviceMetrics", overview)

    def test_home_separates_installed_signing_and_read_results(self):
        home = read("LilaShift/LilaShiftHomeView.swift")
        status = read("LilaShift/HomeTokenCertStatus.swift")
        expiry = home.split("private var installedRemaining:", 1)[1].split("private var savedMaterialStatus:", 1)[0]
        self.assertIn("signing.overview.installed?.expiry", expiry)
        self.assertIn("signing.overviewStale", expiry)
        self.assertNotIn("certificateExpiry", expiry)
        self.assertIn("model.lastLiveReadAt", home)
        self.assertIn("model.readGatePending", home)
        self.assertIn("model.lastReadAttemptMilliseconds", home)
        self.assertIn("model.changeCount != 0 || (model.hasDocument && !model.sourceIsDevice)", home)
        self.assertIn("SigningCapabilityView()", home)
        self.assertIn("GXEntitlementsReader.effectiveEntitlementValue", status)
        self.assertIn("options: .mappedIfSafe", status)
        self.assertNotIn("SigningWorker().overview()", status)

    def test_network_inbox_never_writes_to_the_legacy_literal_and_retries_preparation(self):
        inbox = read("Shared/SharedNetworkInbox.swift")
        stage = inbox.split("static func stage(", 1)[1].split("static func oldest(", 1)[0]
        publish = inbox.split("static func publish(", 1)[1].split("static func stage(", 1)[0]
        for code in (publish, stage):
            self.assertIn("for folder in directories", code)
            self.assertNotIn("readableDirectories", code)
        self.assertIn("previous == current", inbox)
        self.assertIn("guard published else", publish)
        model = read("LilaShift/NetworkHub/NetworkHubModel.swift")
        self.assertIn("if sharingUnavailable", model)
        self.assertNotIn("try? await self.vault.prepareShare()", model)
        self.assertIn("if model.sharingUnavailable", read("LilaShift/NetworkHub/NetworkHubView.swift"))
        vault = read("LilaShift/NetworkHub/NetworkHubVault.swift")
        self.assertIn("SharedRoutedInbox.clearPendingNetworks()", vault)
        erase = inbox.split("static func discardAll()", 1)[1].split("static func open(", 1)[0]
        self.assertNotIn("readableDirectories", erase)
        self.assertIn("scan(folder, strict: true)", erase)
        self.assertIn("try SharedNetworkInbox.discardAll()", vault)

    def test_home_can_recheck_signature_and_is_not_owned_by_a_lazy_child(self):
        home = read("LilaShift/LilaShiftHomeView.swift")
        status = read("LilaShift/HomeTokenCertStatus.swift")
        self.assertIn("await certificate.recheckSignature()", home)
        self.assertIn("certificate.start()", home)
        self.assertIn("certificate.stop()", home)
        self.assertNotIn("model.stop()", status)
        self.assertIn("cachedSigningFacts = nil", status)
        self.assertIn("if revision == self.signatureRevision", status)
        self.assertNotIn("static let fixed: FixedSigningFacts", status)
        self.assertIn("result.append(restoringLegacySuffix(entry))", read("Shared/SharedFileRouting.swift"))

    def test_home_checks_the_actual_embedded_component_names_and_groups(self):
        project = read("LilaShift.xcodeproj/project.pbxproj")
        status = read("LilaShift/HomeTokenCertStatus.swift")
        key = "com.apple.security.application-groups"
        def groups(path):
            with (ROOT / path).open("rb") as handle:
                return {v for v in plistlib.load(handle)[key] if v.startswith("group.")}
        extensions = [
            ("GestaltXShare", "ShareExtension/GestaltXShare.entitlements"),
            ("LilaShiftWidgets", "LilaShiftWidgets/LilaShiftWidgets.entitlements"),
            ("LilaShiftPacketTunnel", "NetworkHubPacketTunnel/PacketTunnel.entitlements"),
        ]
        for free in (False, True):
            host = groups("LilaShift/GestaltXFree.entitlements" if free else "LilaShift/GestaltX.entitlements")
            for name, path in extensions[:2 if free else 3]:
                self.assertIn(f"path = {name}.appex;", project)
                self.assertIn(f'component("{name}.appex")', status)
                self.assertTrue(host.intersection(groups(path)), (free, name))

    def test_document_types_no_longer_claim_everything(self):
        with open(ROOT / "Configuration/App-Info.plist", "rb") as handle:
            info = plistlib.load(handle)
        claimed = [t for entry in info["CFBundleDocumentTypes"]
                   for t in entry["LSItemContentTypes"]]
        self.assertNotIn("public.data", claimed)
        for expected in ["com.fafa.lilashift.ipa", "com.fafa.lilashift.pkcs12",
                         "com.fafa.lilashift.mobileprovision",
                         "com.fafa.lilashift.gpx",
                         "com.fafa.lilashift.network-config"]:
            self.assertIn(expected, claimed)

    def test_routing_file_in_both_targets(self):
        project = read("LilaShift.xcodeproj/project.pbxproj")
        self.assertGreaterEqual(project.count("B57000000000000000000103"), 4)


class ProductionWiringAuditTests(unittest.TestCase):
    """The four 57000010 fixes are wired into production paths, not
    only tests or dead code."""

    def test_vpn_bootstrap_dns_and_registry(self):
        config = read("NetworkHubCore/Sources/NetworkHubCore/TunnelConfiguration.swift")
        self.assertIn('udpResolver("bootstrap", server: "223.5.5.5")', config)
        self.assertIn('udpResolver("bootstrap-backup", server: "119.29.29.29")', config)
        tunnel = read("LilaShift/NetworkHub/NetworkHubTunnelView.swift")
        self.assertIn("HubTunnelConfiguration.make(", tunnel)
        registry = read("NetworkHubTunnelCore/registry.go")
        self.assertIn("transport.RegisterUDP(resolver)", registry)
        self.assertIn("packetCoreContext(", read("NetworkHubTunnelCore/core.go"))
        # MeasureProxy classification reaches the UI.
        self.assertIn("result.failureText", tunnel)
        self.assertIn("tunnel.measurementFailure", tunnel)

    def test_grandslam_srp_and_anisette_failover(self):
        source = read("SigningEngine/Sources/SigningEngine/AppleIDSigning.swift")
        self.assertIn('x = SHA256(salt || SHA256(":" || P))', source)
        self.assertIn('return sha256(salt, sha256(Data(":".utf8), derived))', source)
        self.assertIn("static func signIn(username:", source)
        self.assertIn("GrandSlam.signIn(username: username, password: password,", source)
        self.assertIn("failoverOrder(current:", source)

    def test_language_global_domain_on_startup_path(self):
        shared = read("Shared/SharedAppGroups.swift")
        self.assertIn("kCFPreferencesAnyApplication", shared)
        self.assertIn("effectiveCode(stored: code, preferences: systemPreferences)", shared)
        root = read("LilaShift/LilaShiftRootView.swift")
        self.assertIn("SharedLocalization.migrateLanguage(in: .standard, domain: domain)", root)
        self.assertIn("LilaLanguage.locale(for: appLanguage)", root)

    def test_install_never_silent_and_rename_bound(self):
        view = read("LilaShift/Signing/SigningView.swift")
        self.assertNotIn("isOn: $renameEnabled", view)
        self.assertIn("center.overview.pendingRenameCandidates", view)
        self.assertIn("center.exportLocalIPA(request.pending, renameTarget: request.renameTarget)", view)
        self.assertIn("renameExplanation(original: pending.bundleID,", view)
        self.assertIn("await center.installPending(", view)
        self.assertIn("enhancements: enhanceDraft.enhancements,", view)
        self.assertIn("pluginIDs: selectedPluginIDStrings,", view)
        center = read("LilaShift/Signing/SigningCenter.swift")
        # Every busy guard reports instead of returning silently.
        self.assertNotIn("guard !busy else { return false }", center)
        self.assertNotIn("guard !busy else { return }", center)

    def test_probe_detail_redacted(self):
        probe = read("NetworkHubTunnelCore/probe.go")
        self.assertIn("redactProbeDetail(err.Error())", probe)
        self.assertIn("probeUUIDPattern", probe)


if __name__ == "__main__":
    unittest.main()
