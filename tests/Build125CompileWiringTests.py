# SPDX-License-Identifier: GPL-3.0-only
r"""Wiring guards for the two compile errors of build #125.

Build #125 (commit 72560538, ci-evidence/xcodebuild-test.log)
failed in the iOS XCTest step with two unique errors, both in
`LilaShift/ControlCenterLayout.swift`, neither visible to the
local Python suites:

1. `reorderedLayout` bound its plist root with `guard let root`
   and then wrote `var root = root` to get a mutable copy. A
   guard binding is declared in the enclosing scope itself (it
   must stay visible after the guard), so the second line is an
   invalid redeclaration — unlike the many legal `var x = x`
   lines elsewhere in the repo, which shadow a function or
   closure parameter from a nested scope. The fix binds the
   guard with `guard var root` directly — the same idiom the
   sibling `applyingModules` in the same file already uses —
   and drops the extra line. Pin both halves: the mutable
   binding form, and the repo-wide rule that no name bound by a
   `guard let/var` is self-redeclared later in the same scope.
2. `pages[index].controls.map(\.id)` could not infer the key
   path root type in the (already error-poisoned) expression.
   The element type is `ControlCenterControl`; the call now
   spells the key path as `\ControlCenterControl.id`, which is
   the same key path with its root made explicit. Pin the
   explicit form so the ambiguous one cannot creep back.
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


LAYOUT = ROOT / "LilaShift/ControlCenterLayout.swift"

GUARD_DECL = re.compile(r"^(\s*)guard (?:let|var) (\w+)\b")
SELF_DECL = re.compile(r"^(\s*)(?:var|let) (\w+) = \2\s*$")


def guard_self_redeclarations(path):
    """Lines where a guard-bound name is self-redeclared in scope.

    A guard binding lives in the enclosing scope, so a later
    `var x = x` / `let x = x` at the same or deeper indentation
    (before any dedent past the guard's level closes that scope)
    redeclares it. Parameter and closure shadowing never matches:
    those names were not bound by a guard.
    """
    offenders = []
    guards = {}  # name -> indent of its guard declaration
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    for number, line in enumerate(lines, 1):
        stripped = line.strip()
        if not stripped:
            continue
        indent = len(line) - len(line.lstrip())
        # A dedent past a guard's level means its scope has closed.
        guards = {name: level for name, level in guards.items()
                  if level <= indent or indent == 0 and level == 0}
        guard = GUARD_DECL.match(line)
        if guard:
            guards[guard.group(2)] = len(guard.group(1))
            continue
        decl = SELF_DECL.match(line)
        if decl and decl.group(2) in guards:
            offenders.append(
                f"{path.relative_to(ROOT)}:{number}: "
                f"{decl.group(2)!r} self-redeclared after guard binding")
    return offenders


class GuardSelfRedeclarationWiringTests(unittest.TestCase):
    def test_no_guard_bound_name_is_self_redeclared_repo_wide(self):
        offenders = []
        for path in swift_files():
            offenders.extend(guard_self_redeclarations(path))
        self.assertEqual(offenders, [])

    def test_reordered_layout_binds_a_mutable_root(self):
        src = LAYOUT.read_text(encoding="utf-8")
        self.assertIn(
            "guard var root = try? PropertyListSerialization.propertyList(",
            src)
        self.assertNotIn("var root = root", src)

    def test_reordered_layout_mutation_semantics_survive(self):
        # The mutable binding exists so the function can rewrite
        # the layout in place; both writes must stay.
        src = LAYOUT.read_text(encoding="utf-8")
        self.assertIn('root["iconLists"] = try pages.indices.map', src)
        self.assertIn('root["listMetadata"] = metadata', src)


class ControlCenterKeyPathWiringTests(unittest.TestCase):
    def test_previous_ids_use_explicit_key_path_root(self):
        src = LAYOUT.read_text(encoding="utf-8")
        self.assertIn(
            r"pages[index].controls.map(\ControlCenterControl.id)", src)
        self.assertNotIn("pages[index].controls.map(\\.id)", src)


if __name__ == "__main__":
    unittest.main()
