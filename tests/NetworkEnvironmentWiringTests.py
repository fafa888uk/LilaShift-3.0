# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the ping0-style network environment
check: honest scoring labels, leak checks present, card wiring."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class NetworkEnvironmentWiringTests(unittest.TestCase):
    def test_honest_score_labelling(self):
        source = read("GestaltX/NetworkEnvironmentCheck.swift")
        self.assertIn("非 ping0/cleanip 官方分", source)
        self.assertIn("极度纯净", source)
        self.assertIn("家庭宽带 IP", source)
        self.assertIn("IDC 机房 IP", source)
        self.assertIn("原生 IP", source)
        self.assertIn("广播 IP", source)

    def test_leak_checks_present(self):
        source = read("GestaltX/NetworkEnvironmentCheck.swift")
        self.assertIn("o-o.myaddr.l.google.com", source)
        self.assertIn("stun.l.google.com", source)
        self.assertIn("api6.ipify.org", source)
        self.assertIn("zen.spamhaus.org", source)
        self.assertIn("DNS 泄露", source)
        self.assertIn("WebRTC / STUN 泄露", source)

    def test_card_wiring(self):
        views = read("GestaltX/W5NetworkProbeViews.swift")
        self.assertIn("NetworkEnvironmentSection()", views)


if __name__ == "__main__":
    unittest.main()
