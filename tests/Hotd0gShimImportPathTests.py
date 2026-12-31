# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the Hotd0gShim GXHotd0gAccess import path.

Codemagic build #34 failed compiling the GestaltX app target with
"Hotd0gShim.m:28:9: error: 'Splork/GXHotd0gAccess.h' file not found".
Quoted imports resolve relative to the importing file's directory
first: every other `"Splork/..."` import in the tree sits in a file at
LilaShift/ root, where the path resolves to LilaShift/Splork/. The
six-fix batch (463bd16) added the same import form to Hotd0gShim.m,
which lives two levels deeper at LilaShift/Facet/Access/, where
"Splork/..." resolves to a nonexistent LilaShift/Facet/Access/Splork/.
These checks pin the ../../ form for Hotd0gShim and forbid bare
"Splork/" imports anywhere under LilaShift/Facet/.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SHIM = ROOT / "LilaShift" / "Facet" / "Access" / "Hotd0gShim.m"
FACET = ROOT / "LilaShift" / "Facet"
HEADER = ROOT / "LilaShift" / "Splork" / "GXHotd0gAccess.h"


class Hotd0gShimImportPathTests(unittest.TestCase):
    def test_shim_uses_relative_import_that_resolves(self):
        text = SHIM.read_text(encoding="utf-8")
        self.assertIn('#import "../../Splork/GXHotd0gAccess.h"', text)
        self.assertNotIn('#import "Splork/GXHotd0gAccess.h"', text)
        self.assertTrue(HEADER.exists())

    def test_no_bare_splork_imports_under_facet(self):
        offenders = []
        for path in FACET.rglob("*"):
            if path.suffix in (".m", ".h", ".mm"):
                if '#import "Splork/' in path.read_text(
                    encoding="utf-8", errors="ignore"
                ):
                    offenders.append(str(path.relative_to(ROOT)))
        self.assertEqual(offenders, [])


if __name__ == "__main__":
    unittest.main()
