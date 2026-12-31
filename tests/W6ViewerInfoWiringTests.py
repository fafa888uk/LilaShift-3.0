# SPDX-License-Identifier: GPL-3.0-only
"""Wiring checks for line G2 group 1: the W6 Get Info panel
(W-06 / audit 1-14) and the shared editor safety net.

Pins:
- the info engine stats with lstat and surfaces errno-level
  failure reasons instead of a generic message;
- the SHA-256 comes from BackupEngine.sha256Hex, the one shared
  implementation, never a second digest code path;
- every editor save path in this line goes through a verified
  backup plus an in-place write that preserves the inode, and
  mutations land in the operation log;
- the file-row open menu and tap route files into the viewer
  hub, and Get Info is reachable from the row context menu.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
INFO = ROOT / "LilaShift" / "W6FileInfo.swift"
HUB = ROOT / "LilaShift" / "W6FileViewerHub.swift"
VIEWS = ROOT / "LilaShift" / "W6FileBrowserViews.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class W6ViewerInfoWiringTests(unittest.TestCase):
    def test_info_engine_uses_lstat_and_errno(self):
        info = read(INFO)
        self.assertIn("lstat(path, &info)", info)
        self.assertIn("W6FileInfoError(code: errno", info)
        self.assertIn("strerror(code)", info)
        for field in ("st_ino", "st_uid", "st_gid", "st_birthtimespec", "st_mtimespec", "st_nlink"):
            self.assertIn(field, info)
        self.assertIn("getpwuid", info)
        self.assertIn("getgrgid", info)

    def test_digest_reuses_backup_engine(self):
        info = read(INFO)
        self.assertIn("BackupEngine.sha256Hex", info)
        self.assertNotIn("CryptoKit", info)
        self.assertNotIn("CommonCrypto", info)

    def test_rows_copy_on_tap(self):
        info = read(INFO)
        self.assertIn("UIPasteboard.general.string = value", info)

    def test_safety_net_backup_verifies_and_write_preserves_inode(self):
        info = read(INFO)
        self.assertIn("enum W6EditorSafety", info)
        self.assertIn("backupVerificationFailed", info)
        # In-place write: open the existing file, never move/replace.
        self.assertIn("FileHandle(forWritingTo: url)", info)
        self.assertNotIn("moveItem", info)
        self.assertNotIn("replaceItemAt", info)
        self.assertIn("enum W6OperationLog", info)
        self.assertIn("operations.jsonl", info)

    def test_hub_and_row_wiring(self):
        hub = read(HUB)
        self.assertIn("W6FileInfoView(url: url)", hub)
        views = read(VIEWS)
        self.assertIn("W6FileViewerHubView(entry: entry)", views)
        self.assertIn("viewerEntry = entry", views)
        self.assertIn("onInfo: { infoEntry = entry }", views)
        self.assertIn('Button(L("Get Info")) { onInfo() }', views)
        self.assertIn('Button(L("Open As…")) { onOpen() }', views)


if __name__ == "__main__":
    unittest.main()
