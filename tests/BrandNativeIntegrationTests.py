# SPDX-License-Identifier: GPL-3.0-only
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1] / "GestaltX"
def read(path):
    return (ROOT / path).read_text(encoding="utf-8")

class BrandNativeIntegrationTests(unittest.TestCase):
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

    def test_unverified_ui_does_not_claim_reconnect_or_assistant_support(self):
        for file in ("NetworkHub/NetworkHubTunnelView.swift", "NetworkHub/NetworkHubView.swift"):
            self.assertIn("tunnel.autoReconnectText", read(file))
        for file in ("SiriLLMView.swift", "AuroraFeatureRegistry.swift"):
            self.assertIn("Siri Model Endpoint Check", read(file))
        self.assertIn("Siri conversations are not connected", read("SiriLLMView.swift"))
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

    def test_single_watch_session_and_system_handled_watch_faces(self):
        self.assertIn("WatchGestaltView {", read("AuroraClassicPageHost.swift"))
        watch = read("WatchGestalt/WatchGestaltView.swift")
        self.assertIn("try await CLKWatchFaceLibrary().addWatchFace(at: url)", watch)
        self.assertNotIn("sendImmediate(", watch)
        self.assertIn("WatchGestaltTransport.shared", read("HealthCenterView.swift"))
        self.assertNotIn("session.delegate =", read("HealthCenterView.swift"))
        self.assertIn("sessionWatchStateDidChange", read("WatchGestalt/WatchGestaltWire.swift"))
