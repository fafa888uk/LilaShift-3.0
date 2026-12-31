# SPDX-License-Identifier: GPL-3.0-only
r"""Wiring guards for the single compile error of build #126.

Build #126 (commit 4a8a6795, ci-evidence/xcodebuild-test.log)
failed in the iOS XCTest step with exactly one unique error:

    LilaShift/W6FileOrganization.swift:223:20: error:
    value of type 'FileManager.DirectoryEnumerator' has no
    member 'maxDepth'

`W6RecursiveSearch.search` tried to bound its walk by assigning
`enumerator.maxDepth = maximumDepth`. `DirectoryEnumerator` has
no settable depth limit on iOS (its real surface is
`nextObject()`, `fileAttributes`, `directoryAttributes`,
`level`, `skipDescendants()` / `skipDescendents()`), so the cap
is now applied by hand inside the loop: a directory whose
`enumerator.level` reaches `maximumDepth` is yielded and
matched/collected as usual, then `skipDescendants()` stops the
descent, so nothing deeper than the cap is ever produced —
exactly the result set (and the visited count) a depth limit
defines. `level` counts from the enumeration root: its direct
children are level 1.

Pins:
1. The `.maxDepth` assignment form is gone from the file and
   from every enumerator-shaped variable repo-wide.
2. The manual depth-control form (level comparison against
   `maximumDepth`, gated on the entry being a directory, plus
   the `skipDescendants()` call) is in place.
3. The surrounding search semantics survive: the depth constant
   itself, the symlink guard, the visited/results caps.
4. Repo-wide, member accesses on variables named like a
   directory enumerator stay inside the type's real API
   surface, so the next imagined property is caught locally
   instead of in CI.
"""
import re
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
SKIP_DIRS = {".git", ".build", "DerivedData", ".swiftpm"}


def swift_files():
    for path in sorted(ROOT.rglob("*.swift")):
        if any(part in SKIP_DIRS for part in path.parts):
            continue
        yield path


ORG = ROOT / "LilaShift/W6FileOrganization.swift"

ENUMERATOR_MEMBER = re.compile(r"\b(?:enumerator|iterator|walker)\.(\w+)")
# The real `FileManager.DirectoryEnumerator` surface.
REAL_MEMBERS = {
    "nextObject",
    "fileAttributes",
    "directoryAttributes",
    "level",
    "skipDescendants",
    "skipDescendents",  # deprecated spelling, still a real member
}


class MaxDepthRemovalWiringTests(unittest.TestCase):
    def test_file_has_no_maxdepth_member_access(self):
        src = ORG.read_text(encoding="utf-8")
        self.assertNotIn(".maxDepth", src)

    def test_no_enumerator_variable_uses_maxdepth_repo_wide(self):
        offenders = []
        for path in swift_files():
            for number, line in enumerate(
                    path.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
                if any(m.group(1) == "maxDepth"
                       for m in ENUMERATOR_MEMBER.finditer(line)):
                    offenders.append(f"{path.relative_to(ROOT)}:{number}: {line.strip()}")
        self.assertEqual(offenders, [])


class ManualDepthCapWiringTests(unittest.TestCase):
    def test_level_check_and_skip_descendants_in_place(self):
        src = ORG.read_text(encoding="utf-8")
        self.assertIn("enumerator.level >= maximumDepth", src)
        self.assertIn("enumerator.skipDescendants()", src)

    def test_skip_is_gated_on_directories(self):
        # Only a directory can be descended into, so only a
        # directory at the cap may trigger the skip; files at
        # the cap must flow through untouched.
        src = ORG.read_text(encoding="utf-8")
        self.assertIn(
            "if values.isDirectory == true, enumerator.level >= maximumDepth {",
            src)

    def test_search_semantics_survive(self):
        src = ORG.read_text(encoding="utf-8")
        self.assertIn("static let maximumDepth = 12", src)
        self.assertIn("values.isSymbolicLink != true", src)
        self.assertIn("if visited > maximumVisited { truncated = true; break }", src)
        self.assertIn("if found.count >= maximumResults { truncated = true; break }", src)


class EnumeratorSurfaceWiringTests(unittest.TestCase):
    def test_enumerator_member_accesses_stay_on_the_real_api(self):
        offenders = []
        for path in swift_files():
            for number, line in enumerate(
                    path.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
                for match in ENUMERATOR_MEMBER.finditer(line):
                    if match.group(1) not in REAL_MEMBERS:
                        offenders.append(
                            f"{path.relative_to(ROOT)}:{number}: "
                            f".{match.group(1)} is not a DirectoryEnumerator member")
        self.assertEqual(offenders, [])


if __name__ == "__main__":
    unittest.main()
