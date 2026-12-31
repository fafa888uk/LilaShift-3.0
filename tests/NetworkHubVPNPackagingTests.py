"""Static contract tests for the Network Hub VPN entry points and packaging.

These guard the regressions found in the 5.7.0 VPN audit: a QR scanner that
only reacted to taps, subscription URLs parsed as node text, a degraded
package silently hiding the VPN entry, and the Codemagic complete-package
workflow masking the packet-tunnel core build failure.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(relative):
    return (ROOT / relative).read_text(encoding="utf-8")


class NetworkHubVPNPackagingTests(unittest.TestCase):
    def test_qr_scanner_recognizes_without_tap_and_delivers_once(self):
        source = read("LilaShift/NetworkHub/NetworkHubImportView.swift")
        self.assertIn("didAdd addedItems", source)
        self.assertIn("didUpdate updatedItems", source)
        self.assertIn("didTapOn item", source)
        self.assertIn("guard !delivered", source)

    def test_scanner_entry_point_is_never_silently_hidden(self):
        source = read("LilaShift/NetworkHub/NetworkHubImportView.swift")
        self.assertNotIn(
            "if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {\n"
            "                        Button",
            source,
        )
        self.assertIn("相机仅用于扫描节点及订阅二维码", source)
        info = read("Configuration/App-Info.plist")
        self.assertIn("NSCameraUsageDescription", info)
        # 120Hz ProMotion: without this key iOS caps app animations at 60Hz.
        self.assertIn("CADisableMinimumFrameDurationOnPhone", info)
        self.assertIn("扫描节点及订阅二维码", info)

    def test_subscription_url_always_imports_as_remote(self):
        source = read("LilaShift/NetworkHub/NetworkHubImportView.swift")
        self.assertNotIn("if remote && (prefix ==", source)
        self.assertIn("remote = true\n            address = trimmed", source)

    def test_degraded_package_explains_missing_tunnel_and_entitlement(self):
        view = read("LilaShift/NetworkHub/NetworkHubView.swift")
        self.assertIn("此包未包含隧道扩展", view)
        self.assertIn("packet-tunnel-provider", view)
        self.assertIn("免费 Apple ID（Personal Team）没有该权限", view)
        tunnel = read("LilaShift/NetworkHub/NetworkHubTunnelView.swift")
        self.assertIn("packet-tunnel-provider", tunnel)
        self.assertIn("NETunnelProviderManager.loadAllFromPreferences", tunnel)
        self.assertIn("stopVPNTunnel", tunnel)

    def test_entry_name_subtitle_and_node_switching(self):
        view = read("LilaShift/NetworkHub/NetworkHubView.swift")
        self.assertIn('hubText("VPN 连接", "VPN connection")', view)
        self.assertIn("导入订阅，一键连接，随时切换", view)
        self.assertNotIn("代理连接", view)
        tunnel = read("LilaShift/NetworkHub/NetworkHubTunnelView.swift")
        self.assertIn('hubText("VPN 连接", "VPN connection")', tunnel)
        self.assertNotIn("代理连接", tunnel)
        self.assertIn("切换节点并重新连接", tunnel)
        self.assertIn("HubNodePresentation.tcpSample", tunnel)

    def test_codemagic_unsigned_builds_tunnel_core_without_masking(self):
        codemagic = read("codemagic.yaml")
        unsigned = codemagic.split("lilashift-unsigned:", 1)[1]
        self.assertNotIn("build-network-hub-tunnel.sh || true", unsigned)
        self.assertIn("go1.26.11.darwin-arm64.tar.gz", unsigned)
        self.assertIn("HubPacketFlow.xcframework/Info.plist", unsigned)
        self.assertIn("PlugIns/LilaShiftPacketTunnel.appex", unsigned)
        script = read(".github/scripts/package-unsigned-variant.sh")
        self.assertIn("verify-aurora-unsigned.py", script)
        self.assertIn('--variant "$variant"', script)

    def test_codemagic_build_number_matches_project(self):
        # Codemagic reads the build from AuroraCandidate.json
        # via the packaging script instead of hard-coding it;
        # the candidate must match the project build.
        codemagic = read("codemagic.yaml")
        unsigned = codemagic.split("lilashift-unsigned:", 1)[1]
        self.assertNotIn("AURORA_BUILD:", unsigned)
        self.assertIn("package-unsigned-variant.sh free", unsigned)
        self.assertIn("package-unsigned-variant.sh full", unsigned)
        candidate = read("Configuration/AuroraCandidate.json")
        declared = re.search(r'"build": "(\d+)"', candidate).group(1)
        project = read("LilaShift.xcodeproj/project.pbxproj")
        builds = set(re.findall(r"CURRENT_PROJECT_VERSION = (\d+);", project))
        self.assertEqual(builds, {declared})

    def test_degraded_package_still_excludes_tunnel_by_design(self):
        script = read(".github/scripts/build-ipa.sh")
        self.assertIn('rm -rf "$app/PlugIns/LilaShiftPacketTunnel.appex"', script)
        self.assertIn('"packet_tunnel_included": False', script)
        verifier = read("scripts/verify-aurora-unsigned.py")
        self.assertIn('"LilaShiftPacketTunnel.appex"', verifier)
        self.assertIn("com.apple.networkextension.packet-tunnel", verifier)


if __name__ == "__main__":
    unittest.main()
