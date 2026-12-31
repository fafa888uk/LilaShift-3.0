# SPDX-License-Identifier: GPL-3.0-only
"""Wiring guards for the Codemagic build #122 compile failures.

Three independent classes, all invisible to the Python suite until
the real compiler reached them:

1. `GestaltFileStore()` was called with no arguments at five app
   call sites (DualVaultBackup x2, MGThreeSourceProbe x2,
   FullBackupPackage x1), but the store's only initializer requires
   deviceURL/backupDirectory/deviceID/acquire/release. The fix is a
   `GestaltFileStore.live()` factory wired exactly like
   GestaltManager's own construction. Pin: no bare construction
   anywhere, every direct construction carries the five required
   labels, and the factory keeps mirroring the manager's wiring
   (device path, persisted installation ID, backups directory,
   DeviceAccessProvider lease points).
2. FeatureCatalog's `page(...)` helper declares chineseTitle /
   chineseSubtitle before destination / symbol; one call site
   passed them after, which Swift rejects. Pin the argument-label
   order of every `page(` call against the declared order.
3. KeyCatalogView filtered entries with `shownEntries.contains($0)`,
   but KeyCatalogEntry is not Equatable (it holds `Any?`), so the
   membership test cannot typecheck; entries are matched by their
   stable `id` instead. Pin that the Equatable-requiring form does
   not come back.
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


def extract_calls(text, callee):
    """Yield the top-level argument labels of each `callee(...)` call.

    Tracks paren depth while skipping string literals (including
    `\\(...)` interpolation), so commas and parens inside argument
    strings do not split or close a call early.
    """
    results = []
    for m in re.finditer(r"(?<![\w.])" + re.escape(callee) + r"\s*\(", text):
        start = m.end()
        depth = 1
        i = start
        segments = []
        seg_start = start
        n = len(text)
        while i < n and depth > 0:
            c = text[i]
            if c == '"':
                i += 1
                while i < n:
                    if text[i] == "\\" and i + 1 < n and text[i + 1] == "(":
                        d = 1
                        i += 2
                        while i < n and d > 0:
                            if text[i] == "(":
                                d += 1
                            elif text[i] == ")":
                                d -= 1
                            elif text[i] == '"':
                                i += 1
                                while i < n and text[i] != '"':
                                    if text[i] == "\\":
                                        i += 1
                                    i += 1
                            i += 1
                        continue
                    if text[i] == "\\":
                        i += 2
                        continue
                    if text[i] == '"':
                        i += 1
                        break
                    i += 1
                continue
            if c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
                if depth == 0:
                    segments.append(text[seg_start:i])
                    break
            elif c == "," and depth == 1:
                segments.append(text[seg_start:i])
                seg_start = i + 1
            i += 1
        labels = []
        for seg in segments:
            lm = re.match(r"\s*([A-Za-z_][A-Za-z0-9_]*)\s*:", seg)
            labels.append(lm.group(1) if lm else None)
        results.append(labels)
    return results


REQUIRED_STORE_LABELS = ["deviceURL", "backupDirectory", "deviceID", "acquire", "release"]


class GestaltFileStoreCallWiringTests(unittest.TestCase):
    def test_no_bare_store_construction_anywhere(self):
        offenders = []
        for path in swift_files():
            text = path.read_text(encoding="utf-8", errors="replace")
            if re.search(r"GestaltFileStore\(\s*\)", text):
                offenders.append(str(path.relative_to(ROOT)))
        self.assertEqual(offenders, [])

    def test_every_store_construction_carries_required_labels(self):
        offenders = []
        for path in swift_files():
            text = path.read_text(encoding="utf-8", errors="replace")
            for labels in extract_calls(text, "GestaltFileStore"):
                missing = [r for r in REQUIRED_STORE_LABELS if r not in labels]
                if missing:
                    offenders.append(
                        "%s: missing %s in GestaltFileStore(%s)"
                        % (path.relative_to(ROOT), ",".join(missing),
                           ",".join(l or "?" for l in labels)))
        self.assertEqual(offenders, [])

    def test_live_factory_mirrors_manager_wiring(self):
        text = (ROOT / "LilaShift" / "GestaltDocument.swift").read_text(
            encoding="utf-8", errors="replace")
        self.assertIn("static func live() -> GestaltFileStore", text)
        for needle in (
            "GestaltKeys.devicePath",
            '"GestaltX.installationID"',
            '"GestaltX/Backups"',
            "DeviceAccessProvider.acquireLiveAccess",
            "DeviceAccessProvider.releaseLiveAccess",
            "DeviceAccessProvider.acquireWritableLiveAccess",
            "DeviceAccessProvider.liveAccessAvailable",
        ):
            self.assertIn(needle, text)
        for rel in (
            "LilaShift/DualVaultBackup.swift",
            "LilaShift/MGThreeSourceProbe.swift",
            "LilaShift/FullBackupPackage.swift",
        ):
            site = (ROOT / rel).read_text(encoding="utf-8", errors="replace")
            self.assertIn("GestaltFileStore.live()", site, rel)


PAGE_LABEL_ORDER = [
    "id", "category", "title", "subtitle",
    "chineseTitle", "chineseSubtitle", "destination", "symbol",
]


class FeatureCatalogPageOrderWiringTests(unittest.TestCase):
    def test_page_call_labels_follow_declared_order(self):
        text = (ROOT / "LilaShift" / "FeatureCatalog.swift").read_text(
            encoding="utf-8", errors="replace")
        offenders = []
        for labels in extract_calls(text, "page"):
            known = [l for l in labels if l in PAGE_LABEL_ORDER]
            positions = [PAGE_LABEL_ORDER.index(l) for l in known]
            if positions != sorted(positions):
                offenders.append(",".join(known))
        self.assertEqual(offenders, [])


class KeyCatalogViewFilterWiringTests(unittest.TestCase):
    def test_group_rows_match_entries_by_id_not_equatable(self):
        text = (ROOT / "LilaShift" / "KeyCatalogView.swift").read_text(
            encoding="utf-8", errors="replace")
        self.assertNotIn("shownEntries.contains($0)", text)
        self.assertIn("shownEntries.contains { $0.id == entry.id }", text)


if __name__ == "__main__":
    unittest.main()
