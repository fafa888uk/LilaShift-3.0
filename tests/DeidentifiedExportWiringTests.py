# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the de-identified public export
(LS-AUDIT-0001, Batch 1 of the 6.1.0 stability fix).

The old export was a denylist: it removed three identity keys
at the top level (plus one level inside CacheExtra) and passed
everything else through, so identity values nested in arrays,
deep CacheExtra dictionaries, unknown fields and Data blobs
reached the shared file. The fix is an allowlist-first public
report. These checks pin the invariants so a merge cannot
silently weaken them back into a denylist:

- the public report is built from an explicit allowlist of
  diagnostic fields derived from the known key table, not by
  deleting a handful of bad keys;
- filtering recurses through dictionaries and arrays at any
  depth, with hard limits on depth, node count and output
  size, and fails by throwing -- never by falling back to
  sharing the original bytes;
- the finished file is re-read and verified (identity keys,
  harvested identity values, UDID-shaped strings) before it
  is returned for sharing;
- the module stays a pure Foundation function: no SwiftUI,
  no reference to the manager type (mirrors the Swift
  module-boundary test).
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "LilaShift" / "DeidentifiedExport.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class DeidentifiedExportWiringTests(unittest.TestCase):
    def test_public_report_is_allowlist_first(self):
        source = read(SOURCE)
        # The allowed diagnostic fields come from the known
        # MobileGestalt key table, classified by plain name --
        # not from a hand-kept denylist of bad keys.
        self.assertIn("AppleWikiKeyTable", source)
        self.assertIn("allowedPlainNames", source)
        self.assertIn("isAllowedKey", source)

    def test_filtering_recurses_through_arrays_and_dictionaries(self):
        source = read(SOURCE)
        self.assertIn("filterDictionary", source)
        self.assertIn("filterValue", source)
        # Arrays are walked element by element, so a dictionary
        # buried in an array is filtered like any other level.
        self.assertIn("[Any]", source)

    def test_limits_fail_closed(self):
        source = read(SOURCE)
        for limit in ("maximumDepth", "maximumNodeCount",
                      "maximumInputBytes", "maximumOutputBytes"):
            self.assertIn(limit, source)
        # Limit breaches and malformed input throw; the export
        # never catches its own failure and returns the input.
        self.assertIn("throw DeidentifiedExportError", source)
        self.assertNotIn("return (data,", source)

    def test_output_is_verified_before_sharing(self):
        source = read(SOURCE)
        # Defined once, called from strip: the definition plus
        # the call site.
        self.assertGreaterEqual(source.count("verifyPublicReport"), 2)
        self.assertIn("try verifyPublicReport", source)
        # Verification scans the serialized bytes for the
        # identity values harvested from the input.
        self.assertIn("forbiddenValues", source)

    def test_module_stays_pure_foundation(self):
        source = read(SOURCE)
        self.assertNotIn("import SwiftUI", source)
        self.assertNotIn("import UIKit", source)
        self.assertNotIn("GestaltManager", source)


if __name__ == "__main__":
    unittest.main()
