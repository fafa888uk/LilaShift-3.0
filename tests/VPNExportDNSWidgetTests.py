# SPDX-License-Identifier: GPL-3.0-only
"""Wiring checks for roadmap batch 3 items 26/27/28.

Item 26 (QR export): node and subscription detail surfaces export
the single link the import pipeline accepts back, decided by the
pure HubQRExport payload (HubShareLink / the saved subscription
source); over-capacity content is named and offered as text
sharing, never truncated into a partial QR code.
Item 27 (DNS): the leak verdict is the pure HubDNSLeakCheck
assessment fed by the live tunnel state, the active session
settings and the existing checkIP egress probe; the resolver
benchmark really queries every HubTunnelDNSProvider over the
existing dnsOverHTTPS path and one-tap apply writes only the
saved settings through the controller's remember path.
Item 28 (Shortcuts/widgets): connect / disconnect / switch-node
App Intents drive the existing NetworkHubTunnelController
pipeline; no WidgetKit extension target exists in the project,
and the UI says so instead of pretending a widget ships.
Swift behaviour is pinned by the NetworkHubCore XCTest additions
(HubQRExportTests, HubDNSLeakCheckTests in HubQRExportTests.swift);
these checks pin the wiring a merge could silently drop.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "NetworkHubCore" / "Sources" / "NetworkHubCore"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class QRExportTests(unittest.TestCase):
    def test_payload_decision_is_pure_and_capacity_bound(self):
        source = (CORE / "HubQRExport.swift").read_text(encoding="utf-8")
        self.assertIn("HubShareLink.uri(for: node)", source)
        self.assertIn("subscription.source", source)
        self.assertIn("case tooLong(link: String, bytes: Int)", source)
        self.assertIn("byteCapacity = 2331", source)
        self.assertIn(".notExpressible", source)

    def test_node_detail_offers_export_with_named_overflow(self):
        source = read("GestaltX/NetworkHub/NetworkHubNodesView.swift")
        self.assertIn("HubQRExport.payload(for: node)", source)
        self.assertIn("导出二维码", source)
        self.assertIn("超过二维码容量上限", source)
        self.assertIn("不会截断", source)
        self.assertIn("分享链接文本", source)
        # The old format-gated QR (uri-only, raw stored configuration)
        # must not survive as a second, divergent export path.
        self.assertNotIn("NetworkHubNodeQR(payload: node.configuration)", source)
        self.assertNotIn("node.configuration.utf8.count <= 1800", source)

    def test_qr_sheet_is_shared_and_generated_with_core_image(self):
        source = read("GestaltX/NetworkHub/NetworkHubNodesView.swift")
        self.assertIn("struct NetworkHubQRCodeSheet", source)
        self.assertIn("CIFilter.qrCodeGenerator()", source)

    def test_subscription_editor_offers_export_with_named_overflow(self):
        source = read("GestaltX/NetworkHub/NetworkHubSubscriptionsView.swift")
        self.assertIn("HubQRExport.payload(for: subscription)", source)
        self.assertIn("导出二维码", source)
        self.assertIn("超过二维码容量上限", source)
        self.assertIn("分享订阅地址文本", source)
        self.assertIn("NetworkHubQRCodeSheet", source)


class DNSLeakAndBenchmarkTests(unittest.TestCase):
    def test_verdict_logic_is_pure_and_three_state(self):
        source = (CORE / "HubDNSLeakCheck.swift").read_text(encoding="utf-8")
        for case in ("case throughTunnel", "case suspectedLeak", "case notConnected"):
            self.assertIn(case, source)
        self.assertIn("settings.mode == .direct", source)
        self.assertIn("egressMatchesNode", source)

    def test_dns_page_feeds_real_evidence_into_the_assessment(self):
        source = read("GestaltX/NetworkHub/NetworkHubDNSView.swift")
        self.assertIn("HubDNSLeakCheck.assess(", source)
        self.assertIn("model.checkIP()", source)
        self.assertIn("tunnel.activeSettings ?? tunnel.settings", source)
        self.assertIn("DNS 经隧道", source)
        self.assertIn("疑似泄漏", source)
        self.assertIn("未连接，无法检测", source)

    def test_benchmark_measures_every_provider_over_existing_doh(self):
        source = read("GestaltX/NetworkHub/NetworkHubDNSView.swift")
        self.assertIn("HubTunnelDNSProvider.allCases", source)
        self.assertIn("NetworkHubRequests.dnsOverHTTPS(endpoint, question: question)", source)
        self.assertIn("测速全部公共 DNS", source)

    def test_one_tap_apply_only_remembers_saved_settings(self):
        source = read("GestaltX/NetworkHub/NetworkHubDNSView.swift")
        self.assertIn("updated.proxyDNS = provider", source)
        self.assertIn("tunnel.remember(updated)", source)
        # Apply must never start/stop a live connection.
        apply_body = source.split("private func applyBenchmark")[1]
        self.assertNotIn("tunnel.start(", apply_body)
        self.assertNotIn("tunnel.stop(", apply_body)

    def test_dns_page_receives_model_and_tunnel(self):
        source = read("GestaltX/NetworkHub/NetworkHubProtectionView.swift")
        self.assertIn("NetworkHubDNSView(model: model, tunnel: tunnel)", source)


class VPNIntentTests(unittest.TestCase):
    def test_intents_drive_the_existing_tunnel_controller(self):
        source = read("GestaltX/NetworkHub/NetworkHubVPNIntents.swift")
        for intent in ("ConnectVPNIntent", "DisconnectVPNIntent", "SwitchVPNNodeIntent"):
            self.assertIn(f"struct {intent}: AppIntent", source)
        self.assertIn("await tunnel.start(settings: settings, node: node, automaticNodes: candidates,", source)
        self.assertIn("tunnel.stop()", source)
        self.assertIn("replacingNode(node.id)", source)
        self.assertIn("HubDefaultRules.rulesText", source)
        self.assertIn("model.loadLocalLibrary()", source)

    def test_connect_and_disconnect_are_registered_shortcuts(self):
        source = read("GestaltX/NetworkHub/NetworkHubShortcuts.swift")
        self.assertIn("intent: ConnectVPNIntent()", source)
        self.assertIn("intent: DisconnectVPNIntent()", source)
        # The parameterized switch intent cannot be an AppShortcut
        # (no default for its node parameter) and must not be faked.
        self.assertNotIn("intent: SwitchVPNNodeIntent()", source)

    def test_no_widget_target_exists_and_ui_says_so(self):
        project = read("GestaltX.xcodeproj/project.pbxproj")
        targets = set(re.findall(r"/\* (\w+) \*/ = \{\s*isa = PBXNativeTarget", project))
        self.assertFalse(any("widget" in name.lower() for name in targets), targets)
        self.assertNotIn("WidgetKit", project)
        page = read("GestaltX/Shortcuts/ShortcutsActionsView.swift")
        self.assertIn("没有小组件扩展 target", page)
        intents = read("GestaltX/NetworkHub/NetworkHubVPNIntents.swift")
        self.assertIn("no WidgetKit extension target", intents)


if __name__ == "__main__":
    unittest.main()
