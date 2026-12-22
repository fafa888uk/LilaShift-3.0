# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the Erosion-CN splash-ad lock port (P0).

Pins the honesty and safety invariants of the port so a merge
cannot silently weaken them:
- the engine is its own type, not bolted onto the read-only W6
  browser types (ModuleBoundaryTests guard that boundary);
- lock/unlock verify by read-back (mode + placeholder) and a
  failed verification is a failure outcome, never success;
- the safety list and symlink/owner refusals are present;
- the dedicated path table carries the full upstream upgrade
  (66 paths) with pending-verification status;
- the page is sentinel-gated (no actions on blocked builds) and
  reachable from the home catalog as page.adLock.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT / "GestaltX" / "AdLockEngine.swift"
VIEW = ROOT / "GestaltX" / "AdLockView.swift"
TABLE = ROOT / "GestaltX" / "W6FileBrowser.swift"
CATALOG = ROOT / "GestaltX" / "FeatureCatalog.swift"
HOST = ROOT / "GestaltX" / "AuroraClassicPageHost.swift"
NOTICES = ROOT / "GestaltX" / "Licenses" / "ThirdPartyNotices.txt"


def read(path):
    return path.read_text(encoding="utf-8")


class AdLockWiringTests(unittest.TestCase):
    def test_engine_is_independent_and_verified(self):
        engine = read(ENGINE)
        self.assertIn("enum AdLockEngine", engine)
        self.assertIn('placeholderName = ".erosion_adlock"', engine)
        # Read-back verification after both operations.
        self.assertIn("Lock verification failed", engine)
        self.assertIn("Restore verification failed", engine)
        # POSIX modes of the upstream design.
        self.assertIn("0o555", engine)
        self.assertIn("0o444", engine)
        self.assertIn("0o755", engine)
        self.assertIn("0o644", engine)

    def test_engine_safety_gates_present(self):
        engine = read(ENGINE)
        for token in ("neverTouchOrDescend", "splashboard", "webkit",
                      "cookies", "preferences", "S_IFLNK", "getpwuid"):
            self.assertIn(token, engine)

    def test_engine_uses_lease_channel_not_browser_types(self):
        engine = read(ENGINE)
        self.assertIn("GXCustomizationAccess.withLease", engine)
        self.assertNotIn("W6FileBrowserView", engine)

    def test_table_upgraded_to_upstream_66_paths(self):
        table = read(TABLE)
        section = table[table.index("static let entries: [W6SplashAdPathEntry]"):]
        section = section[:section.index("\n    ]")]
        self.assertEqual(section.count("W6SplashAdPathEntry("), 66)
        self.assertIn("Erosion-CN v1.0.11", table)

    def test_view_is_sentinel_gated(self):
        view = read(VIEW)
        self.assertIn("VersionSentinel.gatesFunction", view)
        self.assertIn("Unavailable on this device", view)

    def test_home_catalog_entry_and_host(self):
        self.assertIn('page(id: "page.adLock"', read(CATALOG))
        self.assertIn("case .adLock: AdLockView", read(HOST))

    def test_license_notice_credits_erosion_port(self):
        notices = read(NOTICES)
        self.assertIn("AdLockEngine.swift", notices)
        self.assertIn("Erosion-CN v1.0.11", notices)


if __name__ == "__main__":
    unittest.main()
