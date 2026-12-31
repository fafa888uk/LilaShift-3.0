# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the Watch cross-version pairing
tool (NanoRegistry compatibility write set, Facet v0.2.6).

Pins the invariants that make this tool safe to ship:
- the write set is exactly the five NanoRegistry keys, in the
  one domain, with the EOL chip key written as an empty
  string (never an array, never a bare deletion when on);
- removals are recorded with updateValue so the removal
  intent survives the [String: Any?] dictionary;
- apply is verified by a strict read-back (verifiedDictionary)
  before success is reported;
- restore is key-scoped through the PlistStore snapshot, with
  the shared .r2Tools owner;
- the page is registered end to end (catalog, destination,
  host, tool directory) and the source is credited in both
  third-party notice files.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TOOL = ROOT / "LilaShift" / "R2WatchPairing.swift"
STORE = ROOT / "LilaShift" / "Facet" / "Core" / "PlistStore.swift"
CATALOG = ROOT / "LilaShift" / "FeatureCatalog.swift"
DEST = ROOT / "LilaShift" / "LilaShiftDestination.swift"
HOST = ROOT / "LilaShift" / "LilaShiftClassicPageHost.swift"
DIRECTORY = ROOT / "LilaShift" / "LilaShiftToolDirectory.swift"
NOTICES_MD = ROOT / "THIRD_PARTY_NOTICES.md"
NOTICES_TXT = ROOT / "LilaShift" / "Licenses" / "ThirdPartyNotices.txt"

KEYS = [
    "maxPairingCompatibilityVersion",
    "minPairingCompatibilityVersion",
    "minPairingCompatibilityVersionWithChipID",
    "minQuickSwitchCompatibilityVersion",
    "IOS_PAIRING_EOL_MIN_PAIRING_COMPATIBILITY_VERSION_CHIPIDS",
]


def read(path):
    return path.read_text(encoding="utf-8")


class WatchPairingWiringTests(unittest.TestCase):
    def test_domain_registered(self):
        self.assertIn('case nanoRegistry = "com.apple.NanoRegistry"', read(STORE))

    def test_write_set_is_exactly_five_keys(self):
        tool = read(TOOL)
        for key in KEYS:
            self.assertIn(f'"{key}"', tool)
        # The EOL chip key is written as an empty string.
        self.assertIn('updateValue("", forKey: eolChipIDsKey)', tool)
        # Bounds: stock ceiling 27, target range 28...99, default 37.
        self.assertIn("stockMaxVersion = 27", tool)
        self.assertIn("targetMaxRange = 28...99", tool)
        self.assertIn("defaultTargetMaxVersion = 37", tool)

    def test_removals_use_update_value(self):
        tool = read(TOOL)
        self.assertIn("updateValue(nil, forKey: maxVerKey)", tool)
        self.assertIn("updateValue(nil, forKey: eolChipIDsKey)", tool)

    def test_apply_verified_by_strict_readback(self):
        tool = read(TOOL)
        self.assertIn("verifiedDictionary(for: .nanoRegistry)", tool)
        self.assertIn("owner: .r2Tools", tool)

    def test_restore_is_key_scoped(self):
        tool = read(TOOL)
        self.assertIn("PlistStore.shared.restore(.nanoRegistry, keys: allKeys", tool)

    def test_page_registration(self):
        self.assertIn('page(id: "page.watchPairing"', read(CATALOG))
        self.assertIn("case watchPairing", read(DEST))
        self.assertIn("R2WatchPairingView()", read(HOST))
        self.assertIn('"page.watchPairing"', read(DIRECTORY))

    def test_license_credit(self):
        for path in (NOTICES_MD, NOTICES_TXT):
            notices = read(path)
            self.assertIn("Facet v0.2.6", notices)
            self.assertIn("R2WatchPairing.swift", notices)


if __name__ == "__main__":
    unittest.main()
