# SPDX-License-Identifier: GPL-3.0-only
"""Wiring checks for line G2 group 6: the text viewer/editor
(W-20d / audit 1-8).

Pins:
- line numbers are rendered in view mode;
- highlighting is extension-driven with per-language keyword
  sets, comment and string handling;
- non-UTF-8 and oversized files are read-only, never silently
  truncated;
- save is backup -> in-place write -> exact read-back compare;
- the editor is registered in the hub by extension.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TEXT = ROOT / "LilaShift" / "W6TextEditor.swift"
HUB = ROOT / "LilaShift" / "W6FileViewerHub.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class W6TextEditorWiringTests(unittest.TestCase):
    def test_language_families_and_highlight(self):
        src = read(TEXT)
        self.assertIn("case swift, cLike, python, json, shell, markup, plain", src)
        for family in ("swift", "cLike", "python", "json", "shell", "markup"):
            self.assertIn(f"return .{family}", src)
        self.assertIn("case .swift, .cLike, .json: return \"//\"", src)
        self.assertIn("W6SyntaxHighlighter.highlight", src)
        self.assertIn("lineComment", src)

    def test_line_numbers(self):
        src = read(TEXT)
        self.assertIn('Text("\\(index + 1)")', src)
        self.assertIn("document.lines.enumerated()", src)

    def test_readonly_guards(self):
        src = read(TEXT)
        self.assertIn("editLimit = 4 * 1024 * 1024", src)
        self.assertIn("usedLatin1", src)
        self.assertIn("W6TextSaveError.readOnly", src)

    def test_save_pipeline(self):
        src = read(TEXT)
        save = src[src.index("func save() throws"):]
        self.assertLess(save.index("W6EditorSafety.backup(url)"),
                        save.index("W6EditorSafety.writeInPlace(url, data: data)"))
        self.assertIn("guard reread == data", save)
        self.assertIn("text-save", src)

    def test_hub_registration(self):
        hub = read(HUB)
        self.assertIn("W6TextEditorView(url: url)", hub)
        self.assertIn("textExtensions", hub)


if __name__ == "__main__":
    unittest.main()
