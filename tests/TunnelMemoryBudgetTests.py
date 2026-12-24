// SPDX-License-Identifier: GPL-3.0-only
"""Tunnel memory-budget wiring tests (60000011).

The packet-tunnel extension lives under the iOS jetsam limit
(~50 MB, documented in core.go). The Go heap cap is only part of
resident memory — runtime, stacks, gVisor buffers and the Swift
host sit outside it — so the budget must keep a wide margin.
42 MB was still jetsam-killed after ~20 minutes of active use
(user report 2026-12-24: the VPN switch turned itself off and
needed a manual reconnect). These tests pin the tightened
budget and the pressure-relief wiring so neither regresses.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


class TunnelMemoryBudgetTests(unittest.TestCase):
    def test_heap_cap_keeps_wide_margin_under_jetsam_limit(self):
        core = read("NetworkHubTunnelCore/core.go")
        match = re.search(r"debug\.SetMemoryLimit\((\d+) << 20\)", core)
        self.assertIsNotNone(match, "the Go heap cap must stay explicit")
        cap_mb = int(match.group(1))
        self.assertLessEqual(
            cap_mb, 32,
            "heap cap must leave room for non-heap resident memory "
            "under the ~50 MB extension jetsam limit")

    def test_gc_target_stays_aggressive(self):
        core = read("NetworkHubTunnelCore/core.go")
        match = re.search(r"debug\.SetGCPercent\((\d+)\)", core)
        self.assertIsNotNone(match)
        self.assertLessEqual(int(match.group(1)), 30)

    def test_memory_pressure_still_trims(self):
        provider = read("NetworkHubPacketTunnel/PacketTunnelProvider.swift")
        self.assertIn("trimMemory()", provider)
        core = read("NetworkHubTunnelCore/core.go")
        self.assertIn("debug.FreeOSMemory()", core)


if __name__ == "__main__":
    unittest.main()
