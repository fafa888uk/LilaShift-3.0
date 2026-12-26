# SPDX-License-Identifier: GPL-3.0-only
"""Wiring checks for the roadmap VPN trio (items 20/21/22).

Item 22 (AnyTLS): the anytls:// link -> HubNode -> sing-box
type=anytls outbound chain must stay closed in every subscription
container (URI list, Base64, Clash YAML, Surge/QX conf, sing-box
JSON), in manual node entry, and in share-link export.
Item 21 (QR import): both scan entries stay visible in the import
view, every scanned shape routes through the single
HubImportClassifier -> accept() -> model.importText pipeline (no
parallel parser), the camera usage string is Simplified Chinese
and states the purpose, and failure copy is explicit Chinese.
Item 20 (VPN layout): the network hub first screen carries a tunnel
card with status, current node and the connect/disconnect switch
calling the existing controller, and the tunnel page groups
status / current node / switch above mode and DNS settings.
Swift behaviour is pinned by the NetworkHubCore XCTest additions;
these checks pin the wiring a merge could silently drop.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "NetworkHubCore" / "Sources" / "NetworkHubCore"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class AnyTLSChainTests(unittest.TestCase):
    def test_uri_parser_accepts_anytls_with_default_port(self):
        source = (CORE / "SubscriptionFormats.swift").read_text(encoding="utf-8")
        self.assertIn('"anytls"', source)
        self.assertIn('"tuic", "anytls", "naive"', source)  # implicit 443 group

    def test_parser_scheme_table_includes_anytls(self):
        source = (CORE / "Subscription.swift").read_text(encoding="utf-8")
        self.assertIn('"https", "anytls", "ssr"', source)

    def test_tunnel_conversion_has_anytls_branch_and_allowlist(self):
        source = (CORE / "TunnelConfiguration.swift").read_text(encoding="utf-8")
        self.assertIn('case "anytls":', source)
        self.assertIn('result["type"] = "anytls"', source)
        self.assertIn('"anytls", "wireguard", "ssh"', source)

    def test_conf_sniffer_recognises_anytls_only_files(self):
        # An anytls-only Quantumult X / Surge file without a section
        # header must still be detected as conf, not fall through to
        # the YAML parser and lose its nodes.
        source = (CORE / "SubscriptionConfFormats.swift").read_text(encoding="utf-8")
        self.assertIn('value.contains("= anytls,")', source)
        self.assertIn('value.hasPrefix("anytls=")', source)
        self.assertIn('case "anytls":', source)

    def test_manual_node_entry_offers_anytls(self):
        source = (CORE / "ManualNode.swift").read_text(encoding="utf-8")
        self.assertIn("case vless, vmess, trojan, shadowsocks, hysteria2, tuic, socks, http, anytls",
                      source)
        self.assertIn("self == .anytls", source)  # requiresTLS
        self.assertIn("case .trojan, .hysteria2, .tuic, .anytls:", source)

    def test_share_link_exports_anytls_from_both_record_forms(self):
        source = (CORE / "HubShareLink.swift").read_text(encoding="utf-8")
        # One case in clashURI, one in singBoxURI.
        self.assertEqual(source.count('case "anytls":'), 2)
        self.assertEqual(source.count('scheme: "anytls"'), 2)

    def test_conversion_warnings_know_anytls_fields(self):
        source = (CORE / "HubConversionWarnings.swift").read_text(encoding="utf-8")
        self.assertIn('case "anytls":', source)


class QRImportRoutingTests(unittest.TestCase):
    def test_both_scan_entries_are_in_the_import_view(self):
        source = read("GestaltX/NetworkHub/NetworkHubImportView.swift")
        self.assertIn("扫描二维码", source)
        self.assertIn("识别相册二维码", source)
        self.assertIn("HubQRScanner", source)
        self.assertIn("PhotosPicker", source)
        self.assertIn("VNDetectBarcodesRequest", source)

    def test_scans_route_through_the_single_classifier_pipeline(self):
        source = read("GestaltX/NetworkHub/NetworkHubImportView.swift")
        self.assertIn("HubImportClassifier.classify(value)", source)
        self.assertIn("model.importText", source)
        # No parallel parsing pipeline in the import view.
        self.assertNotIn("HubSubscriptionParser.parse(", source)

    def test_classifier_covers_the_four_scanned_shapes(self):
        source = (CORE / "HubImportIntent.swift").read_text(encoding="utf-8")
        self.assertIn('lowered.hasPrefix("sub://")', source)
        self.assertIn("isOneClickLink", source)
        self.assertIn("case ambiguousHTTPS", source)
        self.assertIn("case remoteSubscription", source)
        self.assertIn("case localText", source)
        swift_tests = read("NetworkHubCore/Tests/NetworkHubCoreTests/HubImportIntentTests.swift")
        self.assertIn("testScannedShapesRouteThroughTheClassifier", swift_tests)
        self.assertIn("anytls://fixture-password@example.test", swift_tests)

    def test_camera_usage_string_is_simplified_chinese_with_purpose(self):
        info = read("Configuration/App-Info.plist")
        self.assertIn("NSCameraUsageDescription", info)
        self.assertIn("扫描节点及订阅二维码", info)
        self.assertIn("不会拍照、录像或上传任何画面", info)

    def test_scan_failure_copy_is_explicit_chinese(self):
        source = read("GestaltX/NetworkHub/NetworkHubImportView.swift")
        self.assertIn("照片中未识别到二维码", source)
        self.assertIn("照片中有多个二维码，无法确定要导入哪一个", source)
        self.assertIn("相机扫码不可用", source)
        self.assertIn("相机仅用于扫描节点及订阅二维码", source)


class VPNLayoutTests(unittest.TestCase):
    def test_hub_first_screen_has_tunnel_quick_card(self):
        source = read("GestaltX/NetworkHub/NetworkHubView.swift")
        self.assertIn("tunnelQuickCard", source)
        self.assertIn('"network-tunnel-quick"', source)
        self.assertIn("连接状态", source)
        self.assertIn("当前节点", source)
        # The switch calls the existing controller methods only.
        self.assertIn("tunnel.stop()", source)
        self.assertIn("await tunnel.start(settings: settings, node: node", source)
        # Quick start mirrors the tunnel page: persisted settings,
        # shared rule/filter storage, default-rules fallback.
        self.assertIn("tunnel.settings", source)
        self.assertIn("HubDefaultRules.rulesText", source)
        self.assertIn("NetworkHubLocalSettings.rules", source)

    def test_tunnel_page_groups_status_node_switch_above_settings(self):
        source = read("GestaltX/NetworkHub/NetworkHubTunnelView.swift")
        section = source.split("private var connectionSection")[1].split("private var currentNodeRow")[0]
        status_at = section.index('hubText("状态", "Status")')
        node_at = section.index("currentNodeRow")
        switch_at = section.index('hubText("连接", "Connect")')
        mode_at = section.index('hubText("模式", "Mode")')
        dns_at = section.index('hubText("加密 DNS", "Encrypted DNS")')
        self.assertLess(status_at, node_at)
        self.assertLess(node_at, switch_at)
        self.assertLess(switch_at, mode_at)
        self.assertLess(switch_at, dns_at)
        # Exactly one Connect and one Disconnect action remain.
        self.assertEqual(source.count('hubText("连接", "Connect"), systemImage: "power"'), 1)
        self.assertEqual(source.count('hubText("断开", "Disconnect"), systemImage: "stop.circle"'), 1)


if __name__ == "__main__":
    unittest.main()
