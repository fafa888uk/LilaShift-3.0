# SPDX-License-Identifier: GPL-3.0-only
"""Wiring checks for line G2 group 3: the in-place plist
editor (W-20a / audit 1-10).

Pins:
- the original format is detected from the file header and
  used again when serializing (binary stays binary);
- add / delete / rename / reorder are all wired on the node
  model;
- saving goes backup -> in-place write -> re-read, re-parse
  and deep-compare, in that order;
- the editor is registered in the hub for .plist files only.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EDITOR = ROOT / "LilaShift" / "W6PlistEditor.swift"
HUB = ROOT / "LilaShift" / "W6FileViewerHub.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class W6PlistEditorWiringTests(unittest.TestCase):
    def test_format_detected_and_preserved(self):
        src = read(EDITOR)
        self.assertIn('"bplist00"', src)
        self.assertIn("format == .binary ? .binary : .xml", src)

    def test_node_operations_exist(self):
        src = read(EDITOR)
        self.assertIn("remove(atOffsets:", src)
        self.assertIn("move(fromOffsets:", src)
        self.assertIn("children[index].key = newKey", src)
        self.assertIn("func addItem", src)
        for kind in ("dictionary", "array", "string", "boolean", "integer", "real", "date", "data"):
            self.assertIn(f".{kind}", src)
        self.assertIn("case dictionary, array, string, boolean, integer, real, date, data", src)

    def test_save_pipeline_order(self):
        src = read(EDITOR)
        save = src[src.index("func save() throws"):]
        backup = save.index("W6EditorSafety.backup(url)")
        write = save.index("W6EditorSafety.writeInPlace(url, data: data)")
        verify = save.index("plistEqual(parsed, root.plistValue())")
        self.assertLess(backup, write)
        self.assertLess(write, verify)
        self.assertIn("plist-save", src)

    def test_hub_registration(self):
        hub = read(HUB)
        self.assertIn('pathExtension.lowercased() == "plist"', hub)
        self.assertIn("W6PlistEditorView(url: url)", hub)


if __name__ == "__main__":
    unittest.main()
