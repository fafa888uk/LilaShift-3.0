# SPDX-License-Identifier: GPL-3.0-only
"""Wiring guard for the Swift MemberImportVisibility diagnostic.

Xcode 26.5 / the Swift 6 compiler no longer lets a file use another
module's members through a merely transitive import: a file that
touches `UTType` members (`.json`, `.plainText`, `.data`,
`.propertyList`, ...) must import UniformTypeIdentifiers itself,
and a file that defines `@Published` properties must import
Combine itself (the wrapper's `init(wrappedValue:)` and its
enclosing-instance subscript are Combine members; without the
import the enclosing `ObservableObject` conformance fails too).
Codemagic build #121 failed with 13 errors of the UTType class
(plus files the compiler never reached, e.g. BatterTemplate.swift)
and build #122 with the Combine class across the W6 editor files,
so pin both rules here.
"""
import re
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]

REFERENCE = re.compile(
    r"\bUTType\b"
    r"|allowedContentTypes\s*:"
    r"|contentType\s*:"
    r"|exportedContentTypes\b"
    r"|importedContentTypes\b"
)
IMPORT = re.compile(r"^\s*import\s+UniformTypeIdentifiers\b", re.MULTILINE)
SKIP_DIRS = {".git", ".build", "DerivedData", ".swiftpm"}


def swift_files():
    for path in sorted(ROOT.rglob("*.swift")):
        if any(part in SKIP_DIRS for part in path.parts):
            continue
        yield path


class UTTypeImportWiringTests(unittest.TestCase):
    def test_files_referencing_uttype_members_import_uniform_type_identifiers(self):
        offenders = []
        for path in swift_files():
            text = path.read_text(encoding="utf-8", errors="replace")
            if REFERENCE.search(text) and not IMPORT.search(text):
                offenders.append(str(path.relative_to(ROOT)))
        self.assertEqual(offenders, [])


PUBLISHED_DECL = re.compile(r"^\s*@Published\b", re.MULTILINE)
COMBINE_IMPORT = re.compile(r"^\s*import\s+Combine\b", re.MULTILINE)


class CombineImportWiringTests(unittest.TestCase):
    def test_files_defining_published_properties_import_combine(self):
        # Only @Published *declarations* (line-leading, so prose in
        # comments does not count) trigger the Combine member
        # visibility requirement; merely observing a model through
        # SwiftUI's own wrappers (@StateObject/@ObservedObject) does
        # not, and every such file in the tree bears that out.
        offenders = []
        for path in swift_files():
            text = path.read_text(encoding="utf-8", errors="replace")
            if PUBLISHED_DECL.search(text) and not COMBINE_IMPORT.search(text):
                offenders.append(str(path.relative_to(ROOT)))
        self.assertEqual(offenders, [])


if __name__ == "__main__":
    unittest.main()
