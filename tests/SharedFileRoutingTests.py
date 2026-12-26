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
        self.assertIn("SharedFileKind.classify(name: name", source)
        self.assertIn("SharedRoutedInbox.stage(url, kind: kind, name: name)", source)
        self.assertIn("case .unknown:", source)
        self.assertIn("throw SharedRoutedInbox.InboxError.unsupported", source)
        # The plist inbox is only reached from the plist/wallpaper arm.
        self.assertIn("case .mobileGestaltPlist, .wallpaper:", source)

    def test_direct_open_dispatches_and_legacy_queue_is_guarded(self):
        source = read("GestaltX/AuroraDocumentIntake.swift")
        self.assertIn("switch SharedFileKind.classify(name: url.lastPathComponent)", source)
        self.assertIn("captureRouted(url)", source)
        self.assertIn("guard queuedKind == .mobileGestaltPlist else", source)
        self.assertIn("presentRoutedImports()", source)

    def test_destination_pages_claim_routed_entries(self):
        signing = read("GestaltX/Signing/SigningView.swift")
        self.assertIn("claimRoutedImports()", signing)
        self.assertIn("handlePick(kind: .profiles, urls: profiles)", signing)
        location = read("GestaltX/DVTPort/UI/DVTLocationPage.swift")
        self.assertIn("claimRoutedGPX()", location)
        self.assertIn("viewModel.importGPX(from: claimed.file)", location)
        model = read("GestaltX/NetworkHub/NetworkHubModel.swift")
        self.assertIn("sharedRoutedConfiguration", model)
        self.assertIn("acceptRoutedConfiguration(routed)", model)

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
        project = read("GestaltX.xcodeproj/project.pbxproj")
        self.assertGreaterEqual(project.count("B57000000000000000000103"), 4)


class ProductionWiringAuditTests(unittest.TestCase):
    """The four 57000010 fixes are wired into production paths, not
    only tests or dead code."""

    def test_vpn_bootstrap_dns_and_registry(self):
        config = read("NetworkHubCore/Sources/NetworkHubCore/TunnelConfiguration.swift")
        self.assertIn('udpResolver("bootstrap", server: "223.5.5.5")', config)
        self.assertIn('udpResolver("bootstrap-backup", server: "119.29.29.29")', config)
        tunnel = read("GestaltX/NetworkHub/NetworkHubTunnelView.swift")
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
        root = read("GestaltX/AuroraRootView.swift")
        self.assertIn("SharedLocalization.migrateLanguage(in: .standard, domain: domain)", root)
        self.assertIn("LilaLanguage.locale(for: appLanguage)", root)

    def test_install_never_silent_and_rename_bound(self):
        view = read("GestaltX/Signing/SigningView.swift")
        # A profile suggestion must not opt the user into a bundle-ID change.
        self.assertIn("@State private var renameEnabled = false", view)
        self.assertNotIn("renameEnabled = true", view)
        self.assertIn("isOn: $renameEnabled", view)
        self.assertIn("renameEnabled ? renameTarget : nil", view)
        self.assertIn("certificateID: taskCertificate?.id, renameTarget: target", view)
        self.assertIn("renameExplanation(original: pending.bundleID,", view)
        self.assertIn("await center.installPending(", view)
        self.assertIn("enhancements: enhanceDraft.enhancements,", view)
        self.assertIn("pluginIDs: selectedPluginIDStrings,", view)
        center = read("GestaltX/Signing/SigningCenter.swift")
        # Every busy guard reports instead of returning silently.
        self.assertNotIn("guard !busy else { return false }", center)
        self.assertNotIn("guard !busy else { return }", center)

    def test_probe_detail_redacted(self):
        probe = read("NetworkHubTunnelCore/probe.go")
        self.assertIn("redactProbeDetail(err.Error())", probe)
        self.assertIn("probeUUIDPattern", probe)


if __name__ == "__main__":
    unittest.main()
