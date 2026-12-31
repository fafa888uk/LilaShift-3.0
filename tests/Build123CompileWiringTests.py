# SPDX-License-Identifier: GPL-3.0-only
"""Wiring guards for the three compile-error classes of build #123.

Build #123 (commit d4e36813, ci-evidence/xcodebuild-test.log)
failed in the iOS XCTest step with eight errors in three classes,
none of them visible to the local Python suites:

1. `NetworkHubTunnelView.swift` declared the HubConnectionIntent
   members twice — the whole 74-line block (intentContainerURLs,
   loadConnectionIntent, recordConnectionIntent,
   armOnDemandFromPersistedIntentIfNeeded and
   restoredProfileGeneration) had been pasted a second time,
   byte-identical except one leading space in a doc comment, so
   the compiler reported invalid redeclarations. Pin each member
   to exactly one declaration, and pin the store calls so the fix
   cannot degenerate into deleting both copies.
2. `W6CustomInspectors.swift` wrote `.system(.caption, design:
   .monospaced())` — `Font.Design.monospaced` is a plain enum case
   with no associated values, so the call form does not compile.
   The same holds for the other `Font.Design` cases, so pin the
   `design: .<case>()` shape repo-wide. (`.caption.monospaced()`
   etc. are the unrelated, valid `Font.monospaced()` method and
   are not matched.)
3. `CacheCleanCustom.swift` called the static
   `CacheCleanCustomRuleStore.rules(forBundleID:in:)` from inside
   `alwaysSelectedPaths`, whose own parameter is also named
   `rules` — the parameter shadows the method, so the call bound
   to the `[CacheCleanCustomRule]` array value. The call must stay
   `Self.`-qualified.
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


TUNNEL_VIEW = ROOT / "LilaShift/NetworkHub/NetworkHubTunnelView.swift"

INTENT_DECLARATIONS = [
    "private static var intentContainerURLs",
    "private func loadConnectionIntent()",
    "private func recordConnectionIntent(wanted:",
    "private func armOnDemandFromPersistedIntentIfNeeded()",
    "private static func restoredProfileGeneration(from",
]


class TunnelIntentUniquenessTests(unittest.TestCase):
    def test_intent_members_declared_exactly_once(self):
        src = TUNNEL_VIEW.read_text(encoding="utf-8")
        for decl in INTENT_DECLARATIONS:
            self.assertEqual(
                src.count(decl), 1,
                f"{decl!r} must be declared exactly once in "
                f"NetworkHubTunnelView.swift")

    def test_intent_store_calls_survive(self):
        # The dedup must keep one working copy: the persisted
        # intent load / record / should-arm path stays wired.
        src = TUNNEL_VIEW.read_text(encoding="utf-8")
        self.assertIn("HubConnectionIntentStore.load(", src)
        self.assertIn("HubConnectionIntentStore.record(", src)
        self.assertIn("HubConnectionIntent.shouldArmOnDemand(", src)


DESIGN_CASE_CALL = re.compile(
    r"design:\s*\.(?:default|rounded|serif|monospaced)\s*\(\)")


class FontDesignCaseWiringTests(unittest.TestCase):
    def test_font_design_cases_are_not_called(self):
        offenders = []
        for path in swift_files():
            text = path.read_text(encoding="utf-8", errors="replace")
            if DESIGN_CASE_CALL.search(text):
                offenders.append(str(path.relative_to(ROOT)))
        self.assertEqual(offenders, [])


CACHE_CUSTOM = ROOT / "LilaShift/CacheCleanCustom.swift"
QUALIFIED_CALL = "Self.rules(forBundleID: bundleID, in: rules)"
SHADOWED_CALL = re.compile(
    r"^\s+rules\(forBundleID: bundleID, in: rules\)", re.MULTILINE)


class CacheCleanRuleStoreWiringTests(unittest.TestCase):
    def test_rules_call_is_self_qualified(self):
        src = CACHE_CUSTOM.read_text(encoding="utf-8")
        self.assertEqual(src.count(QUALIFIED_CALL), 1)
        self.assertIsNone(
            SHADOWED_CALL.search(src),
            "unqualified rules(forBundleID:in:) call is shadowed by "
            "the `rules` parameter in alwaysSelectedPaths")

    def test_always_selected_semantics_survive(self):
        src = CACHE_CUSTOM.read_text(encoding="utf-8")
        self.assertIn(".filter { $0.mode == .alwaysSelect }", src)
        self.assertIn(r".map(\.relativePath)", src)


if __name__ == "__main__":
    unittest.main()
