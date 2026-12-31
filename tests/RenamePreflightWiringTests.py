# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the rename dialog pre-flight.

The dialog used to offer a rename confirmation that was already
known to fail: with a single-identifier profile, every extension
of the package stays at .wrongIdentifier after the rename, and
the install gate blocks it after the user confirms. Pins:

- PendingRename carries the per-candidate blocked-extension
  counts and derives which candidates stay confirmable;
- the centre computes those counts by running the component
  check with each candidate applied, before the dialog appears;
- the view only renders confirm buttons for confirmable
  candidates and explains the block when none are.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CENTER = (ROOT / "GestaltX/AppStore/AppSourceCenter.swift").read_text(encoding="utf-8")
VIEW = (ROOT / "GestaltX/AppStore/AppSourceView.swift").read_text(encoding="utf-8")


class RenamePreflightTests(unittest.TestCase):
    def test_pending_rename_carries_block_counts(self):
        self.assertIn("var blockedExtensions: [String: Int]", CENTER)
        self.assertIn("var confirmableCandidates: [String]", CENTER)
        self.assertIn("firstBlockedExtensionCount", CENTER)

    def test_centre_preflights_each_candidate(self):
        self.assertIn("renameExtensionBlock", CENTER)
        self.assertIn("componentChecks(", CENTER)
        self.assertIn("$0.status == .wrongIdentifier", CENTER)
        self.assertIn("blockedExtensions: renameExtensionBlock(", CENTER)

    def test_view_only_confirms_confirmable_candidates(self):
        self.assertIn("rename.confirmableCandidates", VIEW)
        self.assertIn("rename.firstBlockedExtensionCount", VIEW)
        self.assertIn("这份描述文件签不了它们", VIEW)


if __name__ == "__main__":
    unittest.main()
