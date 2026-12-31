# SPDX-License-Identifier: GPL-3.0-only
"""Keepalive wiring tests for the packet tunnel (2026-12-29).

User report: the built-in VPN drops after a few minutes of use and
does not come back; the requirement is that it stays connected
until the user disconnects it, and stays disconnected afterwards.

A source-level audit of the baseline found the revival machinery
(on-demand arming, path monitoring, memory budget) present but
five gaps behind the symptom:

1. The extension had no sleep()/wake() handling and did not set
   disconnectOnSleep explicitly: a core or NAT state that died
   during sleep was never re-checked on wake.
2. The extension never called setReasserting: with an unchanged
   path signature (same Wi-Fi rejoining, NAT state expiring
   silently) the data plane could be dead while the system status
   still read connected, and nothing noticed.
3. There was no watchdog: a hung core (process alive, no packets)
   was never restarted, and never cancelled so on-demand could
   revive a fresh extension.
4. Single-node configurations carried no health checking at all
   (the urltest probe existed only for the automatic set), so the
   core had no liveness signal for its only outbound.
5. The user's intent lived only in controller memory: after the
   app was killed, a relaunch could not re-arm on-demand for a
   tunnel it did not start, and a failed on-demand save was never
   retried (the attempted generation was recorded on first try).

These tests pin the fixes at the source level; device behaviour is
covered by the on-device acceptance matrix, not by this file.
"""

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EXT = "NetworkHubPacketTunnel/PacketTunnelProvider.swift"
APP = "LilaShift/NetworkHub/NetworkHubTunnelView.swift"
LOOPBACK = "LilaShift/DVTPort/UI/DVTLocationViewModel.swift"
CORE = "NetworkHubCore/Sources/NetworkHubCore/TunnelConfiguration.swift"
INTENT = "NetworkHubCore/Sources/NetworkHubCore/HubConnectionIntent.swift"


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


def function_slice(src, start_marker, end_marker):
    start = src.index(start_marker)
    return src[start:src.index(end_marker, start)]


class ExtensionSleepWakeTests(unittest.TestCase):
    def test_sleep_and_wake_are_overridden(self):
        src = read(EXT)
        self.assertIn("override func sleep(completionHandler:", src,
                      "the provider must handle sleep explicitly")
        self.assertIn("override func wake()", src,
                      "the provider must re-check the core on wake")
        wake = function_slice(src, "override func wake()", "override func handleAppMessage")
        self.assertIn("resumeFromWake", wake,
                      "wake must run the session liveness check")

    def test_disconnect_on_sleep_lives_on_app_side_protocols(self):
        # disconnectOnSleep is a member of NEVPNProtocol — the
        # app-side protocol configuration — not of the extension's
        # NEPacketTunnelNetworkSettings. 50cf03f9 wrote it on the
        # extension settings and build #117 failed to compile
        # ("NEPacketTunnelNetworkSettings has no member
        # 'disconnectOnSleep'"). It must be set, explicitly false,
        # exactly where each profile for this extension is
        # assembled app-side — the hub profile and the loopback
        # profile, one source each — and never in the extension.
        ext = read(EXT)
        self.assertNotIn(".disconnectOnSleep", ext,
                         "the extension's network settings have no disconnectOnSleep member")
        for rel in (APP, LOOPBACK):
            src = read(rel)
            assembly = function_slice(src, "let proto = NETunnelProviderProtocol()",
                                      "manager.protocolConfiguration = proto")
            self.assertIn("proto.disconnectOnSleep = false", assembly,
                          f"{rel} must opt its profile out of disconnect-on-sleep explicitly")
            self.assertEqual(src.count("proto.disconnectOnSleep = false"), 1,
                             f"{rel} must carry exactly one disconnectOnSleep source")

    def test_sleep_cancels_pending_reset(self):
        src = read(EXT)
        suspend = function_slice(src, "func suspendForSleep()", "func resumeFromWake()")
        self.assertIn("pendingReset?.cancel()", suspend)


class ExtensionReassertingWatchdogTests(unittest.TestCase):
    def test_provider_callback_uses_reasserting_property(self):
        # NEPacketTunnelProvider exposes the state as the
        # `reasserting` property; it has no setReasserting method
        # (build #117: "reference to member 'setReasserting'
        # cannot be resolved without a contextual type").
        # PacketSession's own private setReasserting funnel is a
        # different, session-side function and must keep existing
        # unchanged, ending at this provider callback.
        src = read(EXT)
        self.assertNotIn("self?.setReasserting(", src,
                         "the provider has no setReasserting method to call")
        self.assertIn("self?.reasserting = reasserting", src,
                      "the session's reasserting state must reach the provider property")
        self.assertIn("private func setReasserting(_ value: Bool)", src,
                      "the session-private funnel is unchanged")

    def test_reasserting_raised_on_path_loss_and_cleared_on_recovery(self):
        src = read(EXT)
        self.assertIn("setReasserting(true)", src)
        handler = function_slice(src, "monitor.pathUpdateHandler", "monitor.start(queue:")
        unsatisfied = handler.split("path.status != .satisfied", 1)[1]
        self.assertIn("setReasserting(true)", unsatisfied,
                      "losing the path must raise the reasserting state")
        activity = function_slice(src, "private func notePacketActivity()", "private func setReasserting")
        self.assertIn("onReassertingChange(false)", activity,
                      "packets moving again is what clears reasserting")

    def test_watchdog_escalates_reset_probe_restart_giveup(self):
        src = read(EXT)
        for token in ("watchdogReset", "watchdogProbeOK", "watchdogRestart", "watchdogGiveUp"):
            self.assertIn(token, src, f"watchdog stage {token} must be diagnosed")
        self.assertIn("func restartCore()", src,
                      "a proven-dead core must be restartable in place")
        self.assertIn("cancelTunnelWithError", src,
                      "a stall surviving a restart must hand the tunnel to on-demand revival")

    def test_watchdog_probes_before_escalating(self):
        src = read(EXT)
        tick = function_slice(src, "private func watchdogTick()", "func start()")
        self.assertIn("probeCore", tick,
                      "escalation beyond the cheap reset requires a real core probe")
        probe = function_slice(src, "private func probeCore(", "private func watchdogTick()")
        self.assertIn("measureProxy", probe,
                      "the probe is the core's own egress measurement, not a guess")

    def test_watchdog_never_resets_on_silence_alone(self):
        # Second-round audit discipline: the pre-episode branch may
        # only probe; the network reset lives inside the failed-
        # probe path, so the first probeCore call in the tick must
        # precede the only networkChanged() call, and the reset
        # must sit behind the probe's failure branch.
        src = read(EXT)
        tick = function_slice(src, "private func watchdogTick()", "func start()")
        self.assertLess(tick.index("probeCore"), tick.index("networkChanged()"),
                        "the probe must run before any network reset is reachable")
        self.assertEqual(tick.count("networkChanged()"), 1,
                         "the tick has exactly one reset site, inside the proven-dead path")
        reset = function_slice(tick, '"watchdogReset"', "currentCore().networkChanged()")
        self.assertIn("Proven dead", tick[:tick.index('"watchdogReset"')],
                      "the reset must be documented as proof-gated")

    def test_watchdog_successful_probe_rearms_silence_window(self):
        # A healthy idle tunnel is probed at most once per silence
        # threshold: the silence reference includes the last
        # successful probe, and a successful probe stamps it.
        src = read(EXT)
        tick = function_slice(src, "private func watchdogTick()", "func start()")
        self.assertIn("lastProbeOKUptime", tick,
                      "the silence window must be measured from the last successful probe too")
        self.assertGreaterEqual(src.count("lastProbeOKUptime"), 3,
                                "the probe stamp must be declared, read and written")

    def test_watchdog_records_memory_snapshot(self):
        src = read(EXT)
        for token in ("watchdogReset", "watchdogRestart", "watchdogGiveUp"):
            stage = function_slice(src, f'"{token}"', "]")
            self.assertIn("memoryBytes", stage,
                          f"{token} must carry the resident-memory snapshot for device triage")
        for rel in (EXT, APP):
            self.assertIn('"memoryBytes"', read(rel),
                          "the diagnostics allow-list must include memoryBytes on both sides")


class SingleNodeHealthCheckTests(unittest.TestCase):
    def test_single_node_wrapped_in_urltest_with_automatic_parameters(self):
        src = read(CORE)
        single = function_slice(src, "if automaticNodes.isEmpty {", "} else {")
        self.assertIn('"type": "urltest", "tag": "proxy", "outbounds": [tag]', single,
                      "a single node must be health-checked by a one-member urltest")
        self.assertEqual(src.count('"interval": "5m"'), 2,
                         "single-node and automatic urltest must share the probe interval")
        self.assertEqual(src.count('"url": "https://www.gstatic.com/generate_204"'), 2)


class PersistedIntentTests(unittest.TestCase):
    def test_intent_type_lives_in_network_hub_core(self):
        src = read(INTENT)
        self.assertIn("public struct HubConnectionIntent", src)
        self.assertIn("case wanted", src)
        self.assertIn("case stopped", src)
        self.assertIn("generation", src)
        self.assertIn("public static func shouldArmOnDemand", src)
        self.assertIn("HubConnectionIntentStore", src)

    def test_start_records_intent_from_origin(self):
        src = read(APP)
        self.assertIn("recordConnectionIntent(\n                wanted: origin == .networkHub", src,
                      "connecting must persist wanted for hub connections and stopped for the wizard")
        start = function_slice(src, "func start(", "/// Enable on-demand auto-reconnect")
        intent_at = start.index("recordConnectionIntent(")
        start_tunnel_at = start.index("try session.startTunnel")
        self.assertLess(intent_at, start_tunnel_at,
                        "the intent must be written before startTunnel so no status callback can outrun it")

    def test_stop_and_failures_record_stopped(self):
        src = read(APP)
        stop = function_slice(src, "func stop() {", "func readTraffic()")
        self.assertIn("recordConnectionIntent(wanted: false)", stop,
                      "a manual stop must clear the persisted intent synchronously")
        outcome = function_slice(src, "private func waitForOutcome", "func stop()")
        self.assertIn("recordConnectionIntent(wanted: false)", outcome,
                      "a failed start must not leave a wanted intent behind")

    def test_reload_rearms_from_persisted_intent(self):
        src = read(APP)
        self.assertIn("armOnDemandFromPersistedIntentIfNeeded()", src)
        reload_block = function_slice(src, "private func reloadManager()", "var statusText: String")
        self.assertIn("armOnDemandFromPersistedIntentIfNeeded()", reload_block,
                      "every preferences reload must offer the restored-arming path")
        arm = function_slice(src, "private func armOnDemandFromPersistedIntentIfNeeded()",
                             "/// Identity token for a connection")
        self.assertIn("shouldArmOnDemand", arm)
        self.assertIn("restoredProfileGeneration", arm)

    def test_restored_arming_never_commits_a_nil_publication(self):
        src = read(APP)
        enable = function_slice(src, "private func enableAutoReconnectIfNeeded()",
                                "/// startTunnel returning only means iOS accepted the request.")
        self.assertIn("if let publication", enable,
                      "commit(nil) would sweep the live generation file of a restored profile")

    def test_on_demand_save_retries_are_bounded(self):
        src = read(APP)
        self.assertIn("autoReconnectMaxAttempts = 3", src)
        self.assertNotIn("autoReconnectAttemptedGeneration", src,
                         "the one-shot attempted-generation guard was the no-retry defect")
        enable = function_slice(src, "private func enableAutoReconnectIfNeeded()",
                                "/// startTunnel returning only means iOS accepted the request.")
        self.assertIn("autoReconnectAttemptCount", enable)
        self.assertIn("shouldArmOnDemand", enable,
                      "arming decisions must consult the persisted intent")


class ExtensionTargetBoundaryTests(unittest.TestCase):
    # Same-class sweep behind the #117 fix: app-side-only
    # NetworkExtension surface must never appear inside an
    # extension target. Managers, protocol-configuration
    # construction, on-demand rules and preferences writes all
    # belong to the app; the extension only receives the saved
    # profile. (ShareExtension's responder-chain UIApplication
    # cast is a different, extension-safe pattern and is not in
    # this list.)
    FORBIDDEN = (
        "NETunnelProviderManager", "NEVPNManager", "NEOnDemandRule",
        "NETunnelProviderProtocol(", "NEVPNProtocol",
        "loadAllFromPreferences", "saveToPreferences",
        "removeFromPreferences", ".disconnectOnSleep",
    )
    DIRS = ("NetworkHubPacketTunnel", "ShareExtension", "LilaShiftWidgets")

    def test_no_app_side_network_extension_api_in_extensions(self):
        offenders = []
        for rel_dir in self.DIRS:
            for path in sorted((ROOT / rel_dir).rglob("*.swift")):
                text = path.read_text(encoding="utf-8")
                for token in self.FORBIDDEN:
                    if token in text:
                        offenders.append(f"{path.relative_to(ROOT)}: {token}")
        self.assertEqual(offenders, [],
                         "app-side-only NetworkExtension API inside an extension target")


if __name__ == "__main__":
    unittest.main()
