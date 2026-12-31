# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for P-02: the one-page access probe.

Pins:
- the probe is explicit-tap only (a run performs one real
  acquisition attempt; nothing fires it from a view refresh);
- the run resets the P-01 latches first (the tap is the
  explicit retry), settles through the bounded probe and the
  syntax-plus-probe policy, and reads the diagnostics that
  already exist instead of inventing parallel ones;
- results are written to the session log;
- the probe never writes to the device (no write API is
  referenced);
- the page is registered end to end.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VIEW = ROOT / "LilaShift" / "AccessProbeView.swift"
CATALOG = ROOT / "LilaShift" / "FeatureCatalog.swift"
DEST = ROOT / "LilaShift" / "LilaShiftDestination.swift"
HOST = ROOT / "LilaShift" / "LilaShiftClassicPageHost.swift"
DIRECTORY = ROOT / "LilaShift" / "LilaShiftToolDirectory.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class AccessProbeWiringTests(unittest.TestCase):
    def test_probe_channels(self):
        view = read(VIEW)
        for token in ("GXEntitlementsReader.signedAppGroups()",
                      "GXEntitlementsReader.effectiveAppGroups()",
                      "AccessSupportPolicy.buildSyntaxValid",
                      "DeviceAccessProvider.probeLiveAccess()",
                      "AccessSupportPolicy.verdict(build:",
                      "GXMGTokenAccess.diagnostics()",
                      "GXHotd0gAccess.diagnostics()",
                      "DeviceAccessProvider.access()",
                      "GXCustomizationAccess.selectedAccessRoute()"):
            self.assertIn(token, view, token)

    def test_explicit_retry_resets_latches(self):
        view = read(VIEW)
        self.assertIn("resetLatch(for: .worseQuery)", view)
        self.assertIn("resetLatch(for: .mgCache)", view)

    def test_results_land_in_session_log(self):
        view = read(VIEW)
        self.assertIn("model.appendSessionLog", view)
        self.assertIn("model.drainAccessRouteTransitions()", view)

    def test_probe_is_read_only_for_the_device(self):
        view = read(VIEW)
        for forbidden in ("PlistStore.shared.write", "setValue", "apply(",
                          "GXCustomizationAccess.withLease"):
            self.assertNotIn(forbidden, view, forbidden)

    def test_page_registration(self):
        self.assertIn('page(id: "page.accessProbe"', read(CATALOG))
        self.assertIn("case accessProbe", read(DEST))
        self.assertIn("AccessProbeCard()", read(HOST))
        self.assertIn('"page.accessProbe"', read(DIRECTORY))


if __name__ == "__main__":
    unittest.main()
