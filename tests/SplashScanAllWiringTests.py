"""Wiring checks for the splash-ad scan-all orchestration (item 15).

The orchestration must reuse the existing engine/table/
sniffer untouched, surface all three evidence sources
(including the generic matches the lock page used to drop),
pre-select only path-exact hits and sniff hits at 80+, and
keep a registry whose restore reconciles against live
engine status.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCAN = (ROOT / "GestaltX" / "AdLockScanAll.swift").read_text(encoding="utf-8")
LOCK_VIEW = (ROOT / "GestaltX" / "AdLockView.swift").read_text(encoding="utf-8")
ENGINE = (ROOT / "GestaltX" / "AdLockEngine.swift").read_text(encoding="utf-8")


class SplashScanAllTests(unittest.TestCase):
    def test_three_evidence_sources_merged(self):
        self.assertIn("check.matches", SCAN)
        self.assertIn("check.genericMatches", SCAN)
        self.assertIn("AdSniffer.scan", SCAN)
        self.assertIn("case pathTable", SCAN)
        self.assertIn("case genericHint", SCAN)
        self.assertIn("case sniffer", SCAN)

    def test_preselect_tiers(self):
        self.assertIn("static let preselectScore = 80", SCAN)
        self.assertIn("candidate.score >= preselectScore", SCAN)
        # Generic hints never pre-select.
        generic_block = SCAN.split("for match in check.genericMatches")[1].split("let findings")[0]
        self.assertIn("defaultSelected: false", generic_block)

    def test_batch_lock_uses_engine_and_records(self):
        self.assertIn("AdLockEngine.lock(containerRoot:", SCAN)
        self.assertIn("AdLockRegistry.record(", SCAN)
        self.assertIn("AdLockEngine.unlock(containerRoot:", SCAN)

    def test_registry_reconciles_against_live_status(self):
        self.assertIn("AdLockEngine.status(containerRoot:", SCAN)
        self.assertIn("static func reconcile(", SCAN)

    def test_unreachable_apps_stay_visible(self):
        self.assertIn("Could not be checked", SCAN)
        self.assertIn("reachable: false", SCAN)

    def test_entry_wired_from_lock_page(self):
        self.assertIn("AdLockScanAllView()", LOCK_VIEW)


if __name__ == "__main__":
    unittest.main()
