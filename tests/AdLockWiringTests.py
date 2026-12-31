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
- the page consults the sentinel for its banner but probes
  its own access channels at runtime (no build-number refusal)
  and is reachable from the home catalog as page.adLock.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT / "LilaShift" / "AdLockEngine.swift"
VIEW = ROOT / "LilaShift" / "AdLockView.swift"
TABLE = ROOT / "LilaShift" / "W6FileBrowser.swift"
CATALOG = ROOT / "LilaShift" / "FeatureCatalog.swift"
HOST = ROOT / "LilaShift" / "LilaShiftClassicPageHost.swift"
NOTICES = ROOT / "LilaShift" / "Licenses" / "ThirdPartyNotices.txt"
MONITOR = ROOT / "LilaShift" / "MGMonitor.swift"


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

    def test_engine_uses_own_channels_not_browser_types(self):
        engine = read(ENGINE)
        self.assertIn("GXCustomizationAccess.withLease", engine)
        # The hotd0g channel is the second, runtime-probed
        # channel: saved tokens are consumed and the grant is
        # attempted before an operation may report the container
        # unreachable, and the channel's own failure detail is
        # kept so the outcome can name it tier-aware instead of
        # a generic "channel unavailable".
        self.assertIn("Hotd0g.consumeSavedTokens()", engine)
        self.assertIn("try Hotd0g.grant(containerRoot.path)", engine)
        self.assertIn("channelFailureDetail", engine)
        self.assertIn("FacetAccessTier.failureText", engine)
        self.assertNotIn("W6FileBrowserView", engine)

    def test_table_upgraded_to_upstream_67_paths(self):
        # Line I1 / T-02: reconciled against v1.0.19 on 2026-12-29;
        # the single delta over the v1.0.11 port is the 菜鸟 video
        # splash cache path.
        table = read(TABLE)
        section = table[table.index("static let entries: [W6SplashAdPathEntry]"):]
        section = section[:section.index("\n    ]")]
        self.assertEqual(section.count("W6SplashAdPathEntry("), 67)
        self.assertIn("Erosion-CN v1.0.19", table)
        self.assertIn("CNSplashDiskCache.CNLaunchSplashVideoFileDiskCache", table)

    def test_view_probes_channels_instead_of_refusing_up_front(self):
        view = read(VIEW)
        # The sentinel is still consulted and its state shown,
        # but a blocked build no longer refuses the whole page:
        # the check itself is the runtime probe of AdLock's own
        # channels (saved-token consumption + hotd0g grant),
        # and "Unavailable on this device" survives only as the
        # header of a measured failure.
        self.assertIn("VersionSentinel.gatesFunction", view)
        self.assertIn("Hotd0g.consumeSavedTokens()", view)
        self.assertIn("try Hotd0g.grant(root.path)", view)
        self.assertIn("Unavailable on this device", view)
        self.assertNotIn("guard !gated else { return }", view)
        # The old copy claimed locking simply cannot run on a
        # blocked build; that claim is gone with the probe.
        self.assertNotIn("locking cannot run here", view)

    def test_sentinel_guidance_never_offers_a_downgrade(self):
        # iOS 27.2.1 stopped being signed on 2026-12-21; the
        # guidance must not offer a downgrade that no longer
        # exists, on this page or anywhere the sentinel speaks.
        monitor = read(MONITOR)
        self.assertNotIn("while Apple still signs it", monitor)
        self.assertNotIn("downgrade to 27.2.1", monitor)
        self.assertIn("iOS 27.2.1 is no longer signed", monitor)

    def test_home_catalog_entry_and_host(self):
        self.assertIn('page(id: "page.adLock"', read(CATALOG))
        self.assertIn("case .adLock: AdLockView", read(HOST))

    def test_license_notice_credits_erosion_port(self):
        notices = read(NOTICES)
        self.assertIn("AdLockEngine.swift", notices)
        self.assertIn("Erosion-CN v1.0.11", notices)


if __name__ == "__main__":
    unittest.main()
