# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the session-log display cleanup
of access-route lines.

Pins:
- the transition line generated in `AccessRouteState.record`
  names the route by its neutral `displayName` and sanitizes
  the detail through the shared log-display helper — the
  route `rawValue` never reaches the session log there;
- the helper maps the internal route values (longest literal
  first) and the other upstream names covered defensively;
- the evidence strings themselves are untouched: `feed` still
  parses the internal prefixes and `recordAcquireRoute` still
  records the original evidence strings;
- the writability verdict in GestaltManager renders its
  diagnostics `mode` through the same display mapping, since
  that evidence reaches the access probe's session-log line
  via the recorded failure text.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STATE = ROOT / "GestaltX" / "AccessRouteState.swift"
MANAGER = ROOT / "GestaltX" / "GestaltManager.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class AccessRouteLogDisplayWiringTests(unittest.TestCase):
    def test_log_line_uses_display_name_and_sanitized_detail(self):
        state = read(STATE)
        self.assertIn("Access route \\(route.displayName):", state)
        self.assertIn("AccessRouteKind.logDisplayText(detail)", state)
        self.assertNotIn("Access route \\(route.rawValue):", state)

    def test_helper_maps_internal_values_longest_first(self):
        state = read(STATE)
        helper = state.split("static func logDisplayText", 1)[1]
        helper = helper.split("\n    }\n", 1)[0]
        self.assertLess(helper.index('"splork+legacy"'),
                        helper.index('"splork"'))
        for token in ('"worse_query"', '"mgcache"', '"hotd0g"',
                      '"NeoSpring"'):
            self.assertIn(token, helper, token)
        self.assertIn("static func displayName(forDiagnosticsValue value: String)",
                      state)
        self.assertIn('case "splork", "mgcache":', state)
        self.assertIn('case "worse_query":', state)
        self.assertIn('case "splork+legacy":', state)

    def test_evidence_parsing_and_recording_unchanged(self):
        state = read(STATE)
        self.assertIn('evidence.hasPrefix("route=mgcache")', state)
        self.assertIn('evidence.hasPrefix("route=worse_query")', state)
        self.assertIn('evidence.hasPrefix("route=none granted")', state)
        manager = read(MANAGER)
        self.assertIn('recordAcquireRoute("route=worse_query, group=', manager)
        self.assertIn('recordAcquireRoute("route=mgcache, via=fallback after worse_query',
                      manager)

    def test_writability_mode_uses_same_display_mapping(self):
        manager = read(MANAGER)
        self.assertIn(
            'fields.append("mode=\\(AccessRouteKind.displayName(forDiagnosticsValue: mode))")',
            manager)
        self.assertNotIn('fields.append("mode=\\(mode)")', manager)


if __name__ == "__main__":
    unittest.main()
