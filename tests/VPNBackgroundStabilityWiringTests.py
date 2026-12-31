# SPDX-License-Identifier: GPL-3.0-only
"""Background-stability wiring tests for the packet tunnel (6.1.1 F line).

User report: the built-in VPN drops after ten-plus minutes in the
background / locked. Source-level review of the extension and the
app-side controller confirmed three defects and one missing facility:

1. The extension's path signature was only the path status plus the
   interface *types* in order. Moving between two networks that expose
   the same interface types (Wi-Fi to another Wi-Fi, an interface-name
   change) produced the identical signature, so the core's
   ResetNetwork (NetworkHubTunnelCore NetworkChanged) never fired and
   the core kept dead NAT/session state while the system status still
   read connected.
2. A debounced network reset scheduled on a good path was not
   cancelled when the path went unsatisfied; the stale work item
   fired later against a dead path.
3. The controller's stop() deferred every side effect (preferences
   save, stopVPNTunnel, clearing the persisted publication and
   generation) into an unguarded Task. A quick reconnect let that
   stale task stop the *new* tunnel and clear its configuration, and
   the window before the task ran let a late .connected notification
   re-arm on-demand after the user had already pressed Disconnect.
4. stopTunnel ignored NEProviderStopReason and neither side kept any
   local diagnostic timeline, so a background death left no evidence.

These tests pin the fixes at the source level; device behaviour is
covered by the on-device acceptance matrix, not by this file.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EXT = "NetworkHubPacketTunnel/PacketTunnelProvider.swift"
APP = "LilaShift/NetworkHub/NetworkHubTunnelView.swift"


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


def function_slice(src, start_marker, end_marker=None):
    start = src.index(start_marker)
    if end_marker is None:
        return src[start:]
    return src[start:src.index(end_marker, start)]


class ExtensionPathSignatureTests(unittest.TestCase):
    def test_signature_includes_interface_names(self):
        src = read(EXT)
        self.assertIn("$0.name", src,
                      "path signature must include interface names, not only types")

    def test_signature_still_includes_status_and_types(self):
        src = read(EXT)
        self.assertIn("path.status", src)
        self.assertIn("$0.type", src)

    def test_pending_reset_cancelled_when_path_unsatisfied(self):
        src = read(EXT)
        handler = function_slice(src, "monitor.pathUpdateHandler", "monitor.start(queue:")
        self.assertIn("path.status != .satisfied", handler)
        unsatisfied_branch = handler.split("path.status != .satisfied", 1)[1]
        self.assertIn("pendingReset?.cancel()", unsatisfied_branch,
                      "a stale debounced reset must be cancelled when the path drops")

    def test_reset_work_item_rechecks_path_before_firing(self):
        src = read(EXT)
        self.assertIn("isPathSatisfied", src,
                      "the debounced reset must re-verify the path is satisfied before firing")


class ExtensionDiagnosticsTests(unittest.TestCase):
    def test_stop_reason_is_recorded(self):
        src = read(EXT)
        stop = function_slice(src, "override func stopTunnel", "override func handleAppMessage")
        self.assertIn("reason.rawValue", stop,
                      "stopTunnel must record the NEProviderStopReason, not drop it")

    def test_diagnostics_file_and_caps_present(self):
        src = read(EXT)
        self.assertIn("lilashift-tunnel-diagnostics.jsonl", src)
        self.assertIn("maxEvents = 300", src)
        self.assertIn("maxBytes = 131_072", src)

    def test_extension_adopts_app_session_code(self):
        src = read(EXT)
        self.assertIn('options?["LilaShift.diagnosticsSession"]', src)

    def test_loopback_reflection_can_be_stopped(self):
        src = read(EXT)
        self.assertIn("loopbackActive", src,
                      "the loopback packet reflection loop must stop when the tunnel stops")


class AppControllerLifecycleTests(unittest.TestCase):
    def test_stop_clears_persistence_state_synchronously(self):
        src = read(APP)
        stop = function_slice(src, "func stop() {", "func readTraffic()")
        task_at = stop.index("Task { @MainActor in")
        self.assertLess(stop.index("persistenceGeneration = nil"), task_at,
                        "stop() must invalidate the persisted generation before any async work")
        self.assertLess(stop.index("publication = nil"), task_at,
                        "stop() must drop the publication before any async work")

    def test_lifecycle_epoch_bumped_by_start_and_stop(self):
        src = read(APP)
        self.assertGreaterEqual(src.count("lifecycleEpoch += 1"), 2,
                                "both start() and stop() must advance the lifecycle epoch")

    def test_stop_task_guards_on_epoch(self):
        src = read(APP)
        stop = function_slice(src, "func stop() {", "func readTraffic()")
        self.assertIn("guard self.lifecycleEpoch == epoch", stop,
                      "the deferred stop work must abandon if a newer lifecycle began")

    def test_enable_autoreconnect_task_guards_on_epoch(self):
        src = read(APP)
        enable = function_slice(
            src, "private func enableAutoReconnectIfNeeded()",
            "/// startTunnel returning only means iOS accepted the request.")
        self.assertIn("let epoch = lifecycleEpoch", enable)
        task = enable.split("Task { @MainActor in", 1)[1]
        self.assertIn("guard self.lifecycleEpoch == epoch", task,
                      "a superseded auto-reconnect save must not apply side effects")

    def test_start_options_carry_diagnostics_session(self):
        src = read(APP)
        self.assertIn('"LilaShift.diagnosticsSession"', src)


class DiagnosticsPrivacyTests(unittest.TestCase):
    FORBIDDEN = ('"address"', '"ip"', '"domain"', '"url"', '"config"', '"server"')

    def test_app_diagnostics_field_allowlist_excludes_identifiers(self):
        src = read(APP)
        self.assertIn("lilashift-tunnel-diagnostics.jsonl", src)
        self.assertIn("maxEvents = 300", src)
        self.assertIn("maxBytes = 131_072", src)
        allowlist = function_slice(src, "allowedFieldKeys", "]")
        for key in self.FORBIDDEN:
            self.assertNotIn(key, allowlist)

    def test_diagnostics_constants_match_between_app_and_extension(self):
        app, ext = read(APP), read(EXT)
        for token in ("lilashift-tunnel-diagnostics.jsonl", "maxEvents = 300", "maxBytes = 131_072"):
            self.assertIn(token, app)
            self.assertIn(token, ext)

    def test_probe_diagnostic_records_category_not_address(self):
        src = read(APP)
        measure = function_slice(src, "func runProxyMeasurement()", "private func message(")
        self.assertIn("HubTunnelDiagnostics", measure)
        # Every diagnostics call in the measurement path must record
        # only the failure category / latency: the egress address the
        # probe returns must never appear inside a record call.
        calls = measure.split("HubTunnelDiagnostics.record(")[1:]
        self.assertGreaterEqual(len(calls), 3)
        for call in calls:
            self.assertNotIn("address", call[:300],
                             "a diagnostics record call must not carry the egress address")
            self.assertIn('"category"', call[:300])


if __name__ == "__main__":
    unittest.main()
