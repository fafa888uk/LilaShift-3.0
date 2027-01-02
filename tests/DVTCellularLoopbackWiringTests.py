# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the cellular-only loopback verdict.

Device evidence (2027-01-02, iPhone18,4 / iOS 27.0.1, 6.4.13):
on Wi-Fi the built-in loopback chain completes; on cellular
data the tunnel stage connects ("loopback connected, waiting
for service") but the probe stage reports port 49152 silent
and Bonjour discovery finding no candidate, so pair-verify
never runs. The three stages are one chain and the failure
is one root cause cascading, not three faults.

Verdict pinned here: mechanism ceiling, not an app gap.
Candidate ports come only from the Bonjour browse of
`_remotepairing._tcp` (mDNS is link-local and runs only on
LAN interfaces, which a cellular-only path lacks), and the
service itself does not answer on cellular either. The fix
is attribution: the view model flags the exact cellular-only
shape and the page explains the whole chain and asks for
Wi-Fi.

Pins:
- the ceiling verdict is written down next to the probe and
  the discovery code, in our own words;
- the transport reading reuses the existing OTA network
  monitor's cellular-only query instead of a second
  implementation;
- the flag is set only on the failure path, gated on the
  built-in provider + interface-up + discovery-ran shape,
  and cleared when a check starts, on provider switch;
- the generic Wi-Fi failure copy is untouched, so a Wi-Fi
  failure with the same probe shape is never relabelled;
- the page renders the three-stage explanation only when
  the flag is set, and the recovery hint switches to the
  Wi-Fi guidance in that state.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROBE = ROOT / "GestaltX" / "DVTPort" / "UI" / "DVTVPNProbe.swift"
DISCOVERY = ROOT / "GestaltX" / "DVTPort" / "Core" / "DVTPairingPortDiscovery.swift"
VIEW_MODEL = ROOT / "GestaltX" / "DVTPort" / "UI" / "DVTLocationViewModel.swift"
PAGE = ROOT / "GestaltX" / "DVTPort" / "UI" / "DVTLocationPage.swift"
OTA_DOWNLOADER = ROOT / "GestaltX" / "OTA" / "OTADownloader.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class DVTCellularLoopbackWiringTests(unittest.TestCase):
    def test_ceiling_verdict_written_next_to_the_probe(self):
        probe = read(PROBE)
        self.assertIn("CELLULAR-ONLY CEILING", probe)
        self.assertIn("device-verified 2027-01-02", probe)
        self.assertIn("serviceBlockedByCellularOnly", probe)

    def test_discovery_remains_the_only_candidate_source(self):
        discovery = read(DISCOVERY)
        self.assertIn("ONLY source of non-default", discovery)
        self.assertIn("searchForServices", discovery)
        self.assertIn('ofType: "_remotepairing._tcp."', discovery)

    def test_transport_reading_reuses_ota_monitor(self):
        ota = read(OTA_DOWNLOADER)
        self.assertIn("func isCellularOnly() async -> Bool", ota)
        self.assertIn("!path.usesInterfaceType(.wifi)", ota)
        self.assertIn("path.usesInterfaceType(.cellular)", ota)
        vm = read(VIEW_MODEL)
        self.assertIn("OTANetworkMonitor().isCellularOnly()", vm)
        # No second path-classifier grows inside the DVT files.
        self.assertNotIn("NWPathMonitor", read(PROBE))
        self.assertNotIn("NWPathMonitor", vm)

    def test_flag_declared_and_cleared(self):
        vm = read(VIEW_MODEL)
        self.assertIn(
            "@Published private(set) var serviceBlockedByCellularOnly = false", vm)
        # Cleared when a check starts and on provider switch:
        # once in checkVPN's prologue, once in selectTunnel.
        self.assertGreaterEqual(vm.count("serviceBlockedByCellularOnly = false"), 2)

    def test_flag_set_only_on_the_exact_failure_shape(self):
        vm = read(VIEW_MODEL)
        self.assertIn(
            "if provider == .builtIn, report.result == .interfaceOnly, report.discoveryRan {",
            vm)
        self.assertIn(
            "serviceBlockedByCellularOnly = await OTANetworkMonitor().isCellularOnly()",
            vm)
        # The attribution lands in the diagnostic line itself.
        self.assertIn("当前为蜂窝网络，本机服务在蜂窝下不广播、也不应答", vm)

    def test_wifi_failure_copy_untouched(self):
        vm = read(VIEW_MODEL)
        # The pre-existing probe-stage detail and the generic
        # needs-service hint stay exactly as they were, so a
        # Wi-Fi failure keeps its original wording.
        self.assertIn("服务发现未找到候选端口（本机服务可能未广播）", vm)
        self.assertIn("解锁设备，核对本地网络权限，点「重新检查」。无需再打开其他 VPN。", vm)

    def test_recovery_hint_switches_only_under_the_flag(self):
        vm = read(VIEW_MODEL)
        hint = vm[vm.index("var recoveryHint: String"):]
        flag_at = hint.index("if serviceBlockedByCellularOnly {")
        generic_at = hint.index("解锁设备，核对本地网络权限")
        self.assertLess(flag_at, generic_at)
        self.assertIn("连接 WiFi 后点「重新检查通道和配对」", hint)

    def test_page_explains_the_whole_chain(self):
        page = read(PAGE)
        self.assertIn("if viewModel.serviceBlockedByCellularOnly {", page)
        self.assertIn('"dvt-cellular-block"', page)
        # All three stages are named in the explanation, plus
        # the Wi-Fi remedy and the pairing record's validity.
        self.assertIn("内置回环（隧道）已经连上", page)
        self.assertIn("本机服务靠 WiFi 本地网络广播和响应", page)
        self.assertIn("配对验证要等本机服务响应后才能进行", page)
        self.assertIn("配对记录不用重做", page)


if __name__ == "__main__":
    unittest.main()
