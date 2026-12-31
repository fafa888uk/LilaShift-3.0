"""Wiring checks for the 6.4.10 IPA audit size-limit rework.

The audit used to abort the whole scan when one entry crossed
the 256 MiB per-entry cap. It now shares the signing import
pipeline's 2 GiB per-entry limit, skips (and names) entries
beyond it, tolerates broken non-main Info.plists, and keeps
unsafe paths and bomb declarations as hard rejections.
"""

import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCANNER = (ROOT / "GestaltX" / "IPAAuditScanner.swift").read_text(encoding="utf-8")
REPORT = (ROOT / "GestaltX" / "IPAAuditReport.swift").read_text(encoding="utf-8")
ARCHIVE = (ROOT / "GestaltX" / "Signing" / "SigningArchive.swift").read_text(encoding="utf-8")


class IPAAuditLimitTests(unittest.TestCase):
    def test_audit_entry_limit_follows_signing_import_limit(self):
        self.assertIn("maxIndexedEntrySize: UInt64 = SigningArchive.maxIPAEntryBytes", SCANNER)
        self.assertNotIn("CustomizationFiles.maximumFile", SCANNER)
        self.assertIn("maxIPAEntryBytes: UInt64 = 2 << 30", ARCHIVE)
        self.assertIn("maxIPATotalBytes: UInt64 = 4 << 30", ARCHIVE)

    def test_oversized_entry_is_skipped_not_thrown(self):
        body = SCANNER.split("entry.uncompressedSize <= maxIndexedEntrySize else {")[1]
        block = body.split("if entry.uncompressedSize > 1_048_576")[0]
        self.assertIn("skipped.append", block)
        self.assertNotIn("throw", block)

    def test_unsafe_path_and_bomb_stay_hard_rejections(self):
        self.assertIn("try IPAEntryPath.parse(entry)", SCANNER)
        bomb = SCANNER.split("maxCompressionRatio {")[1].split("}")[0]
        self.assertIn("throw IPAAuditError", bomb)

    def test_report_carries_skipped_entries(self):
        self.assertIn("struct IPAAuditSkippedEntry", REPORT)
        self.assertIn("let skippedEntries: [IPAAuditSkippedEntry]", REPORT)
        self.assertIn("Skipped entries", REPORT)

    def test_swift_regression_tests_exist(self):
        tests = (ROOT / "tests" / "IPAAuditTests.swift").read_text(encoding="utf-8")
        for name in (
            "testEntryAboveOldPerEntryCapIsAudited",
            "testEntryAboveTwoGiBIsSkippedAndNamed",
            "testBrokenExtensionPlistIsSkippedAndNamed",
        ):
            self.assertIn(name, tests)


if __name__ == "__main__":
    unittest.main()
