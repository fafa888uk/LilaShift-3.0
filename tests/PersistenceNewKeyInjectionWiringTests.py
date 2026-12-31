# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the line-E persistence audit (item 2):
no write path may inject a key the MobileGestalt cache does not
already hold — above all RegionInfo, a non-cached key whose
creation on iOS 27 can trigger a whole-cache reset at boot.

Pins:
- GestaltDocument.applyRegion creates ONLY the legacy sysconfig
  suffix on iOS 27 when neither sales key is present, and the
  guard no longer depends on the caller passing the skip flag;
- the Watch Siri-AI region linkage writes LL/A only onto keys
  already present in the watch cache (the both-absent case must
  not create RegionInfo);
- the top-level editor still refuses to create new top-level
  keys (stageTopLevel requires an existing value).
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


class PersistenceNewKeyInjectionWiringTests(unittest.TestCase):
    def test_apply_region_never_creates_region_info_on_ios27(self):
        doc = read("LilaShift/GestaltDocument.swift")
        start = doc.index("mutating func applyRegion(code:")
        body = doc[start:start + 2200]
        # The iOS 27 branch is unconditional now: it must not be
        # gated on the caller-supplied skip flag any more.
        self.assertNotIn("skipCreatingRegionInfoOnModernOS &&", body)
        self.assertIn("majorVersion >= 27", body)
        self.assertIn("set(salesSuffix, for: GestaltKeys.legacyRegionInfo)", body)

    def test_watch_linkage_only_writes_existing_sales_keys(self):
        catalog = read("LilaShift/WatchGestalt/WatchGestaltCatalog.swift")
        start = catalog.index("static func writes(watchRegionCode:")
        body = catalog[start:start + 1500]
        self.assertIn("if watchExtra[regionInfoKey] != nil {", body)
        self.assertIn("if watchExtra[legacyRegionInfoKey] != nil {", body)
        # The both-absent creation rule must be gone.
        self.assertNotIn("watchExtra[legacyRegionInfoKey] == nil", body)

    def test_top_level_editor_requires_existing_key(self):
        manager = read("LilaShift/GestaltManager.swift")
        self.assertIn("doc.topLevelValue(for: originalKey) != nil", manager)


if __name__ == "__main__":
    unittest.main()
