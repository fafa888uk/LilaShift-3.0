# SPDX-License-Identifier: GPL-3.0-only
"""Wiring checks for line G2 group 5: the SQLite browser and
editor (W-20c / T-26, audit 1-11), built on
SQLiteSnapshotHelper.

Pins:
- browsing/editing run on an editable clone from the helper
  (sidecars cloned along), never on the original;
- the helper gained editableCopy + quickCheck instead of a
  second parser being started;
- cell edits, inserts and deletes run inside transactions;
- commit order is quick_check -> original backup -> write-back
  -> verify, and a non-empty original -wal refuses the commit
  (the stated sidecar policy);
- CSV export exists and the browser is registered in the hub.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BROWSER = ROOT / "LilaShift" / "W6SQLiteBrowser.swift"
HELPER = ROOT / "LilaShift" / "SQLiteSnapshotHelper.swift"
HUB = ROOT / "LilaShift" / "W6FileViewerHub.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class W6SQLiteBrowserWiringTests(unittest.TestCase):
    def test_helper_extensions(self):
        helper = read(HELPER)
        self.assertIn("static func editableCopy(of dbPath: String) throws -> URL", helper)
        self.assertIn("static func quickCheck(_ db: OpaquePointer) -> Bool", helper)
        self.assertIn('"PRAGMA quick_check;"', helper)
        self.assertIn("discardEditableCopy", helper)

    def test_edits_on_copy_in_transactions(self):
        src = read(BROWSER)
        self.assertIn("SQLiteSnapshotHelper.editableCopy(of: url.path)", src)
        self.assertIn('"BEGIN IMMEDIATE;"', src)
        self.assertIn('"COMMIT;"', src)
        self.assertIn('"ROLLBACK;"', src)
        self.assertIn("func updateCell", src)
        self.assertIn("func deleteRow", src)
        self.assertIn("func insertRow", src)

    def test_browse_surface(self):
        src = read(BROWSER)
        self.assertIn("sqlite_master WHERE type IN ('table','view')", src)
        self.assertIn("PRAGMA table_info", src)
        self.assertIn("func csv(of table: String) -> String", src)

    def test_commit_pipeline_and_sidecar_policy(self):
        src = read(BROWSER)
        commit = src[src.index("func commit() throws"):]
        check = commit.index("SQLiteSnapshotHelper.quickCheck(db)")
        backup = commit.index("W6EditorSafety.backup(originalURL)")
        write = commit.index("W6EditorSafety.writeInPlace(originalURL, data: data)")
        self.assertLess(check, backup)
        self.assertLess(backup, write)
        self.assertIn("originalHasLiveWAL", src)
        self.assertIn('originalURL.path + "-wal"', src)
        self.assertIn("PRAGMA wal_checkpoint(TRUNCATE);", src)

    def test_hub_registration(self):
        hub = read(HUB)
        self.assertIn("W6SQLiteBrowserView(url: url)", hub)
        self.assertIn('"db", "sqlite", "sqlite3"', hub)


if __name__ == "__main__":
    unittest.main()
