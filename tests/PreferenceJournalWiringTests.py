# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the preference-restore journal
close-out (LS-AUDIT-0009, Batch 5 of the 6.1.1 stability fix).

The defect (third-round T3 evidence, PF-corrupt / PF-other-journal):
when current preferences already matched the backup, restore()
closed the journal with `try?` and returned a plain false. A
damaged journal (close-out throws unreadable) and a journal
belonging to a different restore (close-out throws stale) were
both folded into "already matching; nothing was written", so the
user was never told a record was still outstanding.

These checks pin the fixed contract at the source level (the
Swift behaviour tests live in BackupRestorePipelineTests.swift
and run on the Codemagic verification branch):

- restore() reports a typed outcome, and a plain
  .alreadyMatching is only reachable when the journal close-out
  actually completed (no journal, or this restore's journal
  removed and verified gone);
- the close-out classifies instead of throwing away the reason:
  damaged journal and another restore's journal are distinct
  outcomes, and both leave the journal bytes untouched;
- the view presents the journal-pending outcome with its own
  copy instead of the plain no-op message.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "LilaShift" / "LilaShiftPreferencesBackup.swift"
VIEW = ROOT / "LilaShift" / "LilaShiftPreferencesBackupView.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class PreferenceJournalWiringTests(unittest.TestCase):
    def test_restore_reports_typed_outcome(self):
        source = read(SOURCE)
        self.assertIn("enum LilaPreferenceRestoreOutcome", source)
        for case in (".applied", ".alreadyMatching",
                     ".alreadyMatchingJournalPending"):
            self.assertIn(case, source)
        self.assertIn(
            "func restore(_ preview: LilaPreferencePreview) "
            "async throws -> LilaPreferenceRestoreOutcome", source)

    def test_no_change_path_never_swallows_close_out(self):
        source = read(SOURCE)
        start = source.index("if currentSnapshot == target {")
        end = source.index("guard currentSnapshot == before", start)
        branch = source[start:end]
        self.assertNotIn("try?", branch,
                         "No-change branch still swallows journal "
                         "close-out failures")
        self.assertIn("closeJournal(matching:", branch)

    def test_close_out_classifies_and_preserves_foreign_journals(self):
        source = read(SOURCE)
        self.assertIn("enum JournalCloseOutcome", source)
        for case in ("case noJournal", "case closed",
                     "case unreadableJournal",
                     "case belongsToOtherRestore",
                     "case cleanupFailed"):
            self.assertIn(case, source)
        start = source.index("func closeJournal(matching targetDigest: String)")
        end = source.index("/// The user confirmed", start)
        body = source[start:end]
        # The mismatch check must precede any removal, and a
        # damaged journal must be classified before it can be
        # removed: order of first occurrences in the body.
        self.assertLess(body.index("belongsToOtherRestore"),
                        body.index("removeItem"))
        self.assertLess(body.index("unreadableJournal"),
                        body.index("removeItem"))
        # Close-out verifies the file is actually gone.
        self.assertIn("fileExists(atPath: journalURL.path)", body)

    def test_finish_restore_keeps_its_throwing_contract(self):
        source = read(SOURCE)
        start = source.index("func finishRestore(targetDigest: String)")
        end = source.index("func closeJournal", start)
        body = source[start:end]
        self.assertIn("throw LilaPreferenceError.stale", body)
        self.assertIn("throw LilaPreferenceError.journalCleanup", body)

    def test_view_presents_journal_pending_distinctly(self):
        view = read(VIEW)
        self.assertIn("case .alreadyMatchingJournalPending", view)
        self.assertIn("journalPendingNotice", view)
        # The plain no-op copy stays reserved for the true no-op.
        self.assertIn('case .alreadyMatching:', view)


if __name__ == "__main__":
    unittest.main()
