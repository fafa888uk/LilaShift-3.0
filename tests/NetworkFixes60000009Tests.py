"""60000009 network-line wiring checks (audit-60000009 network-diff).

Pins the fixes for the 11 audited items: EMP reflection
checksums and replay window, VMess `aid`, Clash wireguard /
anytls conversion, Loon [Remote Proxy], SOCKS4 conversion,
named Hysteria v1 refusal on the sing-box path, redirect
validator survival, EMP responder stop wiring, quota reminder
failure surfacing, and per-node unusable marking.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent


def read(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


class NetworkFixes60000009Tests(unittest.TestCase):
    def test_emp_reflection_recomputes_checksums(self):
        emp = read("LilaShift/DVTPort/Core/EMPResponder.swift")
        self.assertIn("reflectIPv4", emp)
        self.assertIn("internetChecksum", emp)
        # The bare address swap is gone from handleTransport.
        body = emp.split("private func handleTransport")[1].split("private static func reflectIPv4")[0]
        self.assertNotIn("packet.swapAt(12, 16)", body)

    def test_emp_replay_window_has_bitmap(self):
        emp = read("LilaShift/DVTPort/Core/EMPResponder.swift")
        self.assertIn("replayBitmap", emp)
        self.assertIn("func isReplay", emp)
        self.assertIn("func recordCounter", emp)
        # Window records only after successful authentication.
        body = emp.split("private func handleTransport")[1].split("private static func reflectIPv4")[0]
        self.assertLess(body.index("aeadOpen"), body.index("recordCounter"))

    def test_vmess_aid_is_consumed(self):
        tunnel = read("NetworkHubCore/Sources/NetworkHubCore/TunnelConfiguration.swift")
        self.assertIn('removeValue(forKey: "aid")', tunnel)

    def test_clash_wireguard_and_anytls_branches(self):
        imported = read("NetworkHubCore/Sources/NetworkHubCore/TunnelImportedOutbounds.swift")
        self.assertIn('case "wireguard":', imported)
        self.assertIn('case "anytls":', imported)
        self.assertIn('"anytls"].contains(type)', imported)

    def test_loon_remote_proxy_counted(self):
        conf = read("NetworkHubCore/Sources/NetworkHubCore/SubscriptionConfFormats.swift")
        self.assertIn('"[remote proxy]"', conf)
        self.assertIn('section == "remote proxy"', conf)

    def test_socks4_converts_with_version_4(self):
        tunnel = read("NetworkHubCore/Sources/NetworkHubCore/TunnelConfiguration.swift")
        self.assertIn('"socks4"', tunnel)
        self.assertIn('result["version"] = "4"', tunnel)

    def test_singbox_hysteria_named_refusal(self):
        tunnel = read("NetworkHubCore/Sources/NetworkHubCore/TunnelConfiguration.swift")
        self.assertIn('unsupportedProtocol("Hysteria v1")', tunnel)

    def test_redirect_keeps_validators(self):
        requests = read("LilaShift/NetworkHub/NetworkHubRequests.swift")
        self.assertIn("sameEndpoint", requests)
        self.assertNotIn("response.url == url", requests)

    def test_emp_stop_is_wired(self):
        vm = read("LilaShift/DVTPort/UI/DVTLocationViewModel.swift")
        self.assertGreaterEqual(vm.count("EMPServer.shared.stop()"), 2)
        page = read("LilaShift/DVTPort/UI/DVTLocationPage.swift")
        copy_button = page.split("复制 WireGuard 配置")[1].split("}")[0]
        self.assertIn("startEMPResponder", page)

    def test_quota_failures_surfaced(self):
        quota = read("LilaShift/NetworkHub/NetworkHubQuotaReminders.swift")
        self.assertIn("failureCountKey", quota)
        self.assertIn("deliveryFailures += 1", quota)
        self.assertNotIn("catch {\n                continue", quota)

    def test_node_page_marks_unusable_nodes(self):
        view = read("LilaShift/NetworkHub/NetworkHubNodesView.swift")
        self.assertIn("HubTunnelConfiguration.conversionIssue(for: node, origin: model.library.origin(of: node))",
                      view)


if __name__ == "__main__":
    unittest.main()
