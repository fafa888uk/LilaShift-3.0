# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for P-01: the process-wide access
route state.

Pins:
- the store exists with the failure latch (automatic attempts
  skip a failed route until an explicit reset or a success);
- DeviceAccessProvider's single existing recording point
  feeds the store (no second recording site to drift);
- route transitions drain into the GestaltManager session
  log on probe settlement;
- the support policy is syntax-plus-probe, fail-closed:
  build strings are never matched against a blessed-build
  whitelist.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STATE = ROOT / "LilaShift" / "AccessRouteState.swift"
MANAGER = ROOT / "LilaShift" / "GestaltManager.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class AccessRouteStateWiringTests(unittest.TestCase):
    def test_store_and_latch_exist(self):
        state = read(STATE)
        self.assertIn("final class AccessRouteState", state)
        self.assertIn("static let shared", state)
        self.assertIn("func automaticAttemptAllowed(for route:", state)
        self.assertIn("func resetLatch(for route:", state)
        self.assertIn("var effectiveRoute", state)

    def test_single_recording_point_feeds_store(self):
        manager = read(MANAGER)
        self.assertIn("AccessRouteState.feed(evidence: evidence)", manager)
        state = read(STATE)
        self.assertIn("static func feed(evidence: String)", state)
        # Per-group fake-success lines must not latch the route.
        self.assertIn("deliberately not latched", state)

    def test_transitions_reach_session_log(self):
        manager = read(MANAGER)
        self.assertIn("func drainAccessRouteTransitions()", manager)
        self.assertIn("drainAccessRouteTransitions()", manager)
        self.assertIn("func appendSessionLog(_ text: String)", manager)
        state = read(STATE)
        self.assertIn("func drainPendingLogLines()", state)

    def test_support_policy_is_syntax_plus_probe(self):
        state = read(STATE)
        self.assertIn("enum AccessSupportPolicy", state)
        self.assertIn("static func buildSyntaxValid", state)
        # Fail-closed verdict mapping from the bounded probe.
        self.assertIn("case .available: return .works", state)
        self.assertIn("case .denied: return .unavailable", state)
        self.assertIn("case .timedOut: return .limited", state)


if __name__ == "__main__":
    unittest.main()
