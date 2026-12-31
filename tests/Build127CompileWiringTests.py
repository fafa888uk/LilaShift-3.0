# SPDX-License-Identifier: GPL-3.0-only
r"""Wiring guards for the three compile errors of build #127.

Build #127 (commit 335d386e, ci-evidence/xcodebuild-test.log)
failed in the iOS XCTest step with exactly three errors, all in
LilaShift/NetworkHub/NetworkHubTunnelView.swift:

    378:35: error: cannot find 'activeOrigin' in scope
    673:25: error: cannot find 'origin' in scope
    725:35: error: cannot find 'activeOrigin' in scope

Root cause, from git history: the origin-marking design (audit
P2-6) was created by 07c16cf9 on the audit line — the
`HubConnectionOrigin` enum, the controller's `activeOrigin`
property read back from the saved profile, the `origin`
parameter on `start`, the marker written into every profile's
providerConfiguration, and the unlock wizard passing
`.unlockWizard`. The audit line's keepalive commit (42ec3312)
descends from 07c16cf9, so the references compiled there. The
keepalive port to this branch (50cf03f9) does NOT descend from
07c16cf9: it brought the three references but none of the
declarations — the file at 50cf03f9 already referenced
`activeOrigin` with zero declarations of it. (The build #123
dedupe, 72560538, is excluded by the same evidence: it removed
a duplicated *use* inside the duplicated intent block, never a
declaration.)

The fix restores the 07c16cf9 declarations verbatim, plus its
wizard caller and the `replacingModeAndNode` settings helper
(audit P2-5) the caller is written against. Anything less —
a default property with no profile marker, no read-back and no
wizard caller — would compile while silently treating the
wizard's temporary profile as a hub connection: it would record
a "wanted" intent and arm on-demand for a profile that must
never revive (P2-6). These tests pin the restored forms so the
declarations cannot be lost again without a local failure.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = "LilaShift/NetworkHub/NetworkHubTunnelView.swift"
WIZARD = "LilaShift/ContentView.swift"
SESSION = "NetworkHubCore/Sources/NetworkHubCore/HubTunnelSession.swift"


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


def function_slice(src, start_marker, end_marker):
    start = src.index(start_marker)
    return src[start:src.index(end_marker, start)]


class OriginTypeWiringTests(unittest.TestCase):
    def test_origin_enum_declared_with_both_cases(self):
        src = read(APP)
        self.assertIn("enum HubConnectionOrigin: String, Sendable", src)
        self.assertIn("case networkHub", src)
        self.assertIn("case unlockWizard", src)

    def test_marker_key_and_readback_default(self):
        src = read(APP)
        self.assertIn(
            'static let providerConfigurationKey = "LilaShift.connectionOrigin"', src)
        read_fn = function_slice(
            src, "static func read(from providerConfiguration",
            "\n    }\n}")
        self.assertIn("HubConnectionOrigin(rawValue: raw)", read_fn)
        self.assertIn("return .networkHub", read_fn,
                      "profiles written before the marker existed are hub profiles")


class ActiveOriginWiringTests(unittest.TestCase):
    def test_active_origin_declared_exactly_once(self):
        src = read(APP)
        self.assertEqual(
            src.count("private(set) var activeOrigin: HubConnectionOrigin = .networkHub"),
            1)
        self.assertIn("var hasWizardConfiguration: Bool", src)
        self.assertIn("activeOrigin == .unlockWizard && (managerPresent ?? false)", src)

    def test_reload_reads_origin_back_from_saved_profile(self):
        src = read(APP)
        reload_block = function_slice(
            src, "private func reloadManager()", "var statusText: String")
        self.assertIn("activeOrigin = HubConnectionOrigin.read(", reload_block)
        self.assertIn("providerConfiguration", reload_block,
                      "the origin must come from the saved profile, not memory")

    def test_use_sites_survive(self):
        src = read(APP)
        self.assertEqual(src.count("isWizardOrigin: activeOrigin == .unlockWizard"), 2,
                         "both arming decisions must consult the active origin")
        self.assertIn("recordConnectionIntent(\n                wanted: origin == .networkHub",
                      src)


class StartOriginWiringTests(unittest.TestCase):
    def test_start_takes_origin_with_hub_default(self):
        src = read(APP)
        signature = function_slice(src, "func start(", ") async {")
        self.assertIn("origin: HubConnectionOrigin = .networkHub", signature,
                      "hub callers keep the default; only the wizard overrides it")

    def test_marker_written_into_every_profile(self):
        src = read(APP)
        start = function_slice(src, "func start(", "/// Enable on-demand auto-reconnect")
        self.assertIn(
            "profileConfiguration[HubConnectionOrigin.providerConfigurationKey] = origin.rawValue",
            start)
        marker_at = start.index("profileConfiguration[HubConnectionOrigin.providerConfigurationKey]")
        assign_at = start.index("manager.protocolConfiguration = proto")
        self.assertLess(marker_at, assign_at,
                        "the marker must be merged before the profile is handed to the manager")

    def test_successful_save_adopts_the_origin(self):
        src = read(APP)
        start = function_slice(src, "func start(", "/// Enable on-demand auto-reconnect")
        self.assertIn("activeOrigin = origin", start)


class WizardCallerWiringTests(unittest.TestCase):
    def test_wizard_marks_its_connection(self):
        src = read(WIZARD)
        connect = function_slice(src, "private func connectAIDownloadVPN()",
                                 "\n    }\n}")
        self.assertIn("origin: .unlockWizard", connect)
        self.assertIn("hub.tunnel.settings.replacingModeAndNode(.rules, node.id)", connect,
                      "the wizard must derive from the user's saved settings (audit P2-5)")
        self.assertNotIn("HubTunnelSessionSettings(mode: .rules, nodeID: node.id)", connect,
                         "a fresh default settings value silently reset the user's saved choices")

    def test_replacing_mode_and_node_exists_in_core(self):
        src = read(SESSION)
        helper = function_slice(
            src, "public func replacingModeAndNode(_ mode: HubTunnelMode, _ nodeID: UUID?) -> Self",
            "public func replacingCandidates")
        self.assertIn("copy.mode = mode", helper)
        self.assertIn("copy.nodeID = nodeID", helper)
        self.assertIn("copy.automatic = false", helper)
        self.assertIn("copy.candidateIDs = []", helper)


if __name__ == "__main__":
    unittest.main()
