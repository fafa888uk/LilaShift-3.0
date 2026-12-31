# SPDX-License-Identifier: GPL-3.0-only
"""Wiring checks for line G2 group 4: the hex viewer/editor
(W-20b).

Pins:
- paging goes through a FileHandle at an offset (flat memory
  for any file size), with page navigation and offset jump;
- find covers hex patterns and text, scanning in chunks with
  an overlap carry so boundary matches are found;
- edits are an overlay highlighted in the grid; save is
  backup -> in-place range writes -> read-back of every range
  plus an explicit size-unchanged check;
- the editor is registered in the hub for files.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HEX = ROOT / "LilaShift" / "W6HexEditor.swift"
HUB = ROOT / "LilaShift" / "W6FileViewerHub.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class W6HexEditorWiringTests(unittest.TestCase):
    def test_paged_reading(self):
        src = read(HEX)
        self.assertIn("FileHandle(forReadingFrom: url)", src)
        self.assertIn("static let pageSize = 512", src)
        self.assertIn("func goToPage", src)
        self.assertIn("func jump(toOffset", src)
        self.assertNotIn("Data(contentsOf: url)", src)

    def test_find_hex_and_text_with_carry(self):
        src = read(HEX)
        self.assertIn("parseHexPattern", src)
        self.assertIn("findAsText", src)
        self.assertIn("window.suffix(pattern.count - 1)", src)

    def test_save_pipeline_and_size_guard(self):
        src = read(HEX)
        save = src[src.index("func save() throws"):]
        backup = save.index("W6EditorSafety.backup(url)")
        write = save.index("W6EditorSafety.writeRangeInPlace")
        verify = save.index("readback == range.bytes")
        self.assertLess(backup, write)
        self.assertLess(write, verify)
        self.assertIn("W6HexSaveError.sizeChanged", src)
        self.assertIn("edits[absoluteOffset] = value", src)
        self.assertIn("isChanged(offset) ? .red", src)

    def test_hub_registration(self):
        hub = read(HUB)
        self.assertIn("W6HexEditorView(url: url)", hub)


if __name__ == "__main__":
    unittest.main()
