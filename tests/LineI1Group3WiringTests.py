# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for Line I1 group 3 (T-03/2-30, 2-31,
T-08/2-32).

- The sniffer is read-only, scores exact SDK folder names and
  extensionless media magic, and never descends the AdLock
  never-touch components; confirmed candidates become custom
  rules that merge into the table lookup used by the lock page.
- Custom rules round-trip through JSON import/export with
  merge (not replace) semantics.
- Deep slimming guards databases / executables / protected
  names at scan AND at the point of deletion, backs every file
  up with a hash manifest before deleting, verifies the freed
  bytes by re-measurement, and carries a restore path. The
  upstream Documents business-path specs are absent.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SNIFFER = ROOT / "LilaShift" / "AdSniffer.swift"
SLIM = ROOT / "LilaShift" / "DeepSlim.swift"
TABLE = ROOT / "LilaShift" / "W6FileBrowser.swift"
LOCKVIEW = ROOT / "LilaShift" / "AdLockView.swift"
FUNVIEWS = ROOT / "LilaShift" / "FunTools" / "FunToolsViews.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class LineI1Group3WiringTests(unittest.TestCase):
    def test_sniffer_fingerprints_and_magic(self):
        src = read(SNIFFER)
        for token in ("ksadsdk", "buadsdk", "gdtmobsdk", "panglesdk",
                      "AdSnifferFingerprint", "substringTokens"):
            self.assertIn(token, src)
        # Magic classes: JPEG, PNG, GIF, WebP, ISO-BMFF.
        for magic in ("0xFF", "0x89", "0x47", "0x52", "0x66"):
            self.assertIn(magic, src)
        self.assertIn("AdMediaMagic.classify", src)

    def test_sniffer_read_only_and_guarded(self):
        src = read(SNIFFER)
        self.assertIn("neverTouchOrDescend", src)
        self.assertNotIn("removeItem", src)
        self.assertNotIn("AdLockEngine.lock", src)

    def test_custom_rules_merge_into_table_lookup(self):
        table = read(TABLE)
        self.assertIn("AdCustomRuleStore.load()", table)
        src = read(SNIFFER)
        self.assertIn("importJSON", src)
        self.assertIn("exportJSON", src)
        self.assertIn("lilashift.adRules", src)

    def test_sniffer_page_linked_from_lock_page(self):
        self.assertIn("AdSnifferView()", read(LOCKVIEW))

    def test_deep_slim_guards(self):
        src = read(SLIM)
        for token in ("isProtectedDatabaseFamily", "isMachOOrELFMagic",
                      "protectedExactNames", "minimumStaticTargetBytes"):
            self.assertIn(token, src)
        # Guard is re-checked inside clean(), not only at scan.
        clean = src[src.index("static func clean"):]
        self.assertIn("isGuarded", clean)
        self.assertIn("isMachOOrELFMagic", clean)

    def test_deep_slim_three_piece_set(self):
        src = read(SLIM)
        self.assertIn("BackupManifest", src)
        self.assertIn("sha256", src)
        self.assertIn("static func restore", src)
        self.assertIn("freed", src)

    def test_deep_slim_no_documents_business_paths(self):
        src = read(SLIM)
        # No static target may point into Documents (the upstream
        # business-path specs live there); the header comment may
        # name them as excluded, the target table may not use them.
        table = src[src.index("staticCacheTargets"):]
        table = table[:table.index("]\n")]
        self.assertNotIn('"Documents/', table)
        for banned in ('"Documents/MMResourceMgr"', '"Documents/IESVideoCache"',
                       '"Documents/contents/miniapp"', '"Documents/Gecko"'):
            self.assertNotIn(banned, src)

    def test_deep_slim_linked_from_cache_cleaner(self):
        self.assertIn("DeepSlimView()", read(FUNVIEWS))


if __name__ == "__main__":
    unittest.main()
