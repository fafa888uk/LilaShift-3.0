# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the scoped preset Hysteria2 insecure
allowance.

The Swift behaviour tests live in NetworkHubCore/Tests and need
Xcode; these checks run anywhere and pin the shape a merge could
silently widen: the allowance exists only behind the preset-origin
gate, the strict refusal stays the default for every other source,
certificate overrides stay refused for all sources, and every app
call site threads the origin in from the owning subscription.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "NetworkHubCore" / "Sources" / "NetworkHubCore"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class PresetInsecureTLSTests(unittest.TestCase):
    def test_origin_type_and_library_determination(self):
        preset = (CORE / "HubPresetSubscription.swift").read_text(encoding="utf-8")
        self.assertIn("public enum HubNodeOrigin", preset)
        self.assertIn("case presetFreeSubscription", preset)
        self.assertIn("case userProvided", preset)
        self.assertIn("presetFreeSubscriptionNodeIDs", preset)
        self.assertIn("func origin(of node: HubNode) -> HubNodeOrigin", preset)
        # Identity is the subscription source, via the existing check.
        self.assertIn("isPresetSource", preset)

    def test_conversion_defaults_to_user_origin(self):
        config = (CORE / "TunnelConfiguration.swift").read_text(encoding="utf-8")
        self.assertIn("origin: HubNodeOrigin = .userProvided", config)
        self.assertIn("presetFreeSubscriptionNodeIDs: Set<UUID> = []", config)
        # The unsafeTLS error text itself is unchanged.
        self.assertIn('"节点试图关闭证书校验或覆盖隧道的信任与路由设置，已拒绝。"', config)

    def test_uri_allowance_is_preset_and_hysteria2_only(self):
        config = (CORE / "TunnelConfiguration.swift").read_text(encoding="utf-8")
        self.assertIn('guard origin == .presetFreeSubscription, ["hysteria2", "hy2"].contains(node.scheme)',
                      config)
        # The flag lands on the TLS block as sing-box's insecure key.
        self.assertIn('tls["insecure"] = true', config)
        # The post-check exemption is named and protocol-scoped, and
        # the certificate-override refusal remains unconditional.
        self.assertIn("presetHy2Insecure", config)
        self.assertIn('result["type"] as? String == "hysteria2"', config)
        self.assertIn('!untrusted.contains(where: { tls[$0] != nil })', config)

    def test_clash_allowance_is_preset_and_hysteria2_only(self):
        imported = (CORE / "TunnelImportedOutbounds.swift").read_text(encoding="utf-8")
        self.assertIn("origin: HubNodeOrigin", imported)
        self.assertIn('!(origin == .presetFreeSubscription && type == "hysteria2")', imported)
        self.assertIn('value["insecure"] = true', imported)

    def test_notice_channel_exists_and_is_origin_gated(self):
        warnings = (CORE / "HubConversionWarnings.swift").read_text(encoding="utf-8")
        self.assertIn("conversionNotices(for node: HubNode, origin: HubNodeOrigin = .userProvided)",
                      warnings)
        self.assertIn("presetInsecureTLSNotice", warnings)
        self.assertIn("guard origin == .presetFreeSubscription", warnings)
        self.assertIn("自签证书", warnings)

    def test_app_call_sites_thread_origin_from_library(self):
        tunnel = read("LilaShift/NetworkHub/NetworkHubTunnelView.swift")
        # The current implementation captures the library and selected IDs
        # before dispatch; the same snapshot must reach the connection call.
        preset = tunnel.index("let preset = model.library.presetFreeSubscriptionNodeIDs")
        task = tunnel.index("Task {", preset)
        self.assertIn("presetFreeSubscriptionNodeIDs: preset,", tunnel[task:task + 900])
        self.assertIn("origin: model.library.origin(of: node)", tunnel)
        nodes = read("LilaShift/NetworkHub/NetworkHubNodesView.swift")
        self.assertIn("origin: model.library.origin(of: node)", nodes)
        self.assertIn("conversionNotices(for: node, origin:", nodes)
        model = read("LilaShift/NetworkHub/NetworkHubModel.swift")
        self.assertIn("announce(parsed, origin:", model)
        self.assertIn("HubPresetSubscription.isPresetSource(url)", model)

    def test_swift_behaviour_tests_cover_both_directions(self):
        tests = read("NetworkHubCore/Tests/NetworkHubCoreTests/NodeConversionMatrixTests.swift")
        for marker in ("testPresetHy2InsecureConvertsWithNotice",
                       "testUserHy2InsecureStillRefused",
                       "testPresetInsecureAllowanceIsHysteria2Only",
                       "testPresetHy2ClashSkipCertVerifyScopedByOrigin",
                       "testPresetHy2CertificateOverrideStillRefused",
                       "testLibraryOriginComesFromOwningSubscription"):
            self.assertIn(marker, tests)


if __name__ == "__main__":
    unittest.main()
