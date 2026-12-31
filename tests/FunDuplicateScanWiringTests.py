# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the duplicate-file scan honesty fix
(LS-AUDIT-0008).

The old scan stopped silently at the 20,000-entry budget and the
page then announced "no identical duplicate files found" for what
was only a partial walk. These checks pin the repaired contract:

- the scan returns a structured report (counts, bytes, skipped,
  failed, limit/cancelled/completeness) instead of a bare list;
- the completeness status distinguishes complete / partial /
  limit / cancelled / failed, and the absolute "no duplicates"
  wording is only reachable from the complete-no-duplicates
  status;
- enumeration failures are counted (errorHandler), not swallowed;
- hashing is staged (partial digest first, full SHA-256 only for
  partial collisions) and streamed, never whole-file loads;
- the app's own backup directory is excluded from its own
  Documents / container scans;
- deletion re-verifies size + SHA-256 before removing a file and
  still refuses to delete every copy of a group;
- the view offers cancel, drops late results after leaving the
  page, and marks stale results instead of trusting them.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "LilaShift" / "FunTools" / "FunToolsCore.swift"
VIEWS = ROOT / "LilaShift" / "FunTools" / "FunToolsViews.swift"


def read(path):
    return path.read_text(encoding="utf-8")


def duplicates_core_section(core):
    # The duplicate finder is the final section of FunToolsCore.
    start = core.index("// MARK: - Duplicate file finder")
    return core[start:]


def duplicates_view_section(views):
    start = views.index("struct FunDuplicatesView")
    end = views.index("// MARK: - 9. Wi-Fi file sharing")
    return views[start:end]


class FunDuplicateScanWiringTests(unittest.TestCase):
    def test_structured_report_and_status_exist(self):
        core = read(CORE)
        for token in ("struct FunDuplicateScanReport",
                      "enum FunDuplicateScanStatus",
                      "case completeNoDuplicates",
                      "case completeWithDuplicates",
                      "case partialIncomplete",
                      "case limitReached",
                      "case cancelled",
                      "case failed",
                      "var scannedFileCount", "var scannedByteCount",
                      "var skippedFileCount", "var failedFileCount",
                      "var hitFileLimit", "var isComplete"):
            self.assertIn(token, core, token)

    def test_scan_no_longer_breaks_silently_at_budget(self):
        section = duplicates_core_section(read(CORE))
        # The old silent pattern must be gone from the scan code.
        self.assertNotIn("if count > maxFiles { break }", section)
        # The limit must be recorded on the report.
        self.assertIn("hitFileLimit = true", section)

    def test_enumeration_failures_are_counted(self):
        section = duplicates_core_section(read(CORE))
        self.assertIn("errorHandler", section)
        self.assertIn("failedFileCount += 1", section)

    def test_hashing_is_staged_and_streamed(self):
        section = duplicates_core_section(read(CORE))
        self.assertIn("partialDigest", section)
        # Full-file in-memory loads are banned in the scan section.
        self.assertNotIn("Data(contentsOf:", section)

    def test_own_backup_directory_is_excluded(self):
        section = duplicates_core_section(read(CORE))
        self.assertIn("excludedDirectoryPaths", section)
        self.assertIn("FunToolsPaths.backups", section)
        self.assertIn("skipDescendants", section)

    def test_cancellation_token_wired(self):
        core = read(CORE)
        views = read(VIEWS)
        self.assertIn("final class FunDuplicateScanControl", core)
        section = duplicates_view_section(views)
        self.assertIn("scanControl?.cancel()", section)
        self.assertIn("onDisappear", section)
        # Late results must be dropped via a generation guard.
        self.assertIn("scanGeneration", section)

    def test_absolute_no_duplicates_wording_is_gated(self):
        section = duplicates_view_section(read(VIEWS))
        # The bare absolute sentence may only be produced from the
        # complete-no-duplicates status, never from "groups is
        # empty" alone.
        self.assertIn("case .completeNoDuplicates", section)
        self.assertNotIn("result.groups.isEmpty\n                ? ft(\"已扫描",
                         section)
        self.assertNotIn("found.isEmpty\n                ? ft(\"没有找到完全相同的重复文件。\"",
                         section)

    def test_delete_reverifies_before_removing(self):
        section = duplicates_core_section(read(CORE))
        self.assertIn("verifyForDeletion", section)
        # Survivor rule from the original implementation stays.
        self.assertIn("survivors.isEmpty", section)


if __name__ == "__main__":
    unittest.main()
