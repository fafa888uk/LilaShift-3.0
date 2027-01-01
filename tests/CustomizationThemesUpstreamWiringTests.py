#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Upstream GestaltX 45a16b7 transplant wiring (AUDIT-6411-UPSTREAM
small item one): CustomizationThemes gains the two defensive
behaviours for legacy .tendies packs carrying macOS metadata —
descriptor discovery skips the __MACOSX tree, and randomize
creates the descriptor.identifier marker when it is missing so
the marker, Wallpaper.plist and userInfo share one generated
value. Both hunks are verbatim against the upstream clone; the
behavioural coverage lives in CamloStudioTests.swift."""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
THEMES = (ROOT / "GestaltX" / "CustomizationThemes.swift").read_text(encoding="utf-8")


def function_body(source, signature):
    start = source.index(signature)
    rest = source[start:]
    end = rest.index("\n    static func ", 1) if "\n    static func " in rest[1:] else len(rest)
    return rest[:end]


class CustomizationThemesUpstreamTests(unittest.TestCase):
    def test_descriptor_discovery_skips_macosx_tree(self):
        body = function_body(THEMES, "static func descriptors(in root: URL)")
        self.assertIn('if folder.lastPathComponent == "__MACOSX" {', body)
        skip = body.index('if folder.lastPathComponent == "__MACOSX"')
        self.assertIn("iterator.skipDescendants()", body[skip:skip + 200])
        self.assertIn("continue", body[skip:skip + 200])
        # The skip sits before the folder's contents are read, so an
        # AppleDouble mirror is never classified as a descriptor.
        self.assertLess(skip, body.index("contentsOfDirectory"))

    def test_randomize_creates_missing_descriptor_marker(self):
        body = function_body(THEMES, "static func randomize(_ folder: URL)")
        self.assertIn('let marker = folder.appendingPathComponent('
                      '"com.apple.posterkit.provider.descriptor.identifier")', body)
        self.assertIn("if !FileManager.default.fileExists(atPath: marker.path) {", body)
        self.assertIn("try Data(String(number).utf8).write(to: marker, options: .atomic)", body)
        # The marker is created before the rewrite walk, with the
        # same generated number the walk stamps into the plists.
        self.assertLess(body.index("let marker"), body.index("enumerator(at: folder"))


if __name__ == "__main__":
    unittest.main()
