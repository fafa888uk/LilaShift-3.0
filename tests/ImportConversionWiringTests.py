# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the 60000007 import-conversion coverage.

The Swift conversion tests live in
NetworkHubCore/Tests/NetworkHubCoreTests and need Xcode; these checks
run anywhere and pin the facts a merge could silently drop: the
Chinese named-parameter errors, the spiderX/client-local-field
consumption, the anytls/wireguard core registration, and the
import-time conversion check wired into the model's announce().
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "NetworkHubCore" / "Sources" / "NetworkHubCore"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class ImportConversionWiringTests(unittest.TestCase):
    def test_old_english_generic_message_is_gone(self):
        source = read("NetworkHubCore/Sources/NetworkHubCore/TunnelConfiguration.swift")
        self.assertNotIn("cannot be safely converted", source)
        self.assertNotIn("This node format cannot be connected", source)

    def test_named_error_cases_exist_with_chinese_copy(self):
        source = read("NetworkHubCore/Sources/NetworkHubCore/TunnelConfiguration.swift")
        for case in ["unsupportedParameter", "unsupportedTransport", "unsupportedEncryption",
                     "unsupportedProtocol", "chainedProxy"]:
            self.assertIn("case " + case, source)
        self.assertIn("mlkem768x25519plus", source)
        self.assertIn("节点带有无法转换的参数", source)

    def test_spiderx_is_consumed_in_tls(self):
        source = read("NetworkHubCore/Sources/NetworkHubCore/TunnelConfiguration.swift")
        self.assertIn('options.removeValue(forKey: "spx")', source)

    def test_anytls_and_wireguard_reach_the_core(self):
        registry = read("NetworkHubTunnelCore/registry.go")
        self.assertIn("anytls.RegisterOutbound", registry)
        self.assertIn("wireguard.RegisterEndpoint", registry)
        source = read("NetworkHubCore/Sources/NetworkHubCore/TunnelConfiguration.swift")
        self.assertIn('"anytls", "wireguard"', source)
        self.assertIn('"endpoints"', source)

    def test_clash_client_local_fields_are_consumed(self):
        source = read("NetworkHubCore/Sources/NetworkHubCore/TunnelImportedOutbounds.swift")
        self.assertIn('clashFlag("tfo", fields: &fields)', source)
        self.assertIn('clashFlag("mptcp", fields: &fields)', source)
        self.assertIn('clashFlag("xudp", fields: &fields)', source)
        self.assertIn("clashSMUX", source)
        self.assertIn("chainedProxy", source)

    def test_import_time_check_is_wired_into_announce(self):
        model = read("LilaShift/NetworkHub/NetworkHubModel.swift")
        self.assertIn("HubTunnelConfiguration.conversionIssue(for:", model)
        self.assertIn("conversionIssue(for: $0, origin: origin)", model)
        core = read("NetworkHubCore/Sources/NetworkHubCore/TunnelConfiguration.swift")
        self.assertIn("public static func conversionIssue(for node: HubNode, origin: HubNodeOrigin = .userProvided) -> String?",
                      core)


if __name__ == "__main__":
    unittest.main()
