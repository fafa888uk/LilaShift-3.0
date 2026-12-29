# SPDX-License-Identifier: GPL-3.0-only
"""Preview-only labelling coverage for Live library kinds (audit2 lane C).

Second-round audit finding C-legacy-4: of the 15 LiveResource kinds,
only five media kinds have a real apply path (feature pages pick them
through LibraryPickerButton). Batch 4 labelled artwork/ringtone
preview-only, but the eight non-media kinds (network, dns,
compatibility, recommendation, status, announcement, issue, tutorial)
carried no label even though they are dead data: the schema forbids
them from carrying files and no module reads them back, so a category
name like "network rules" or "DNS templates" implied an effect that
never happens.

Fix pinned here: LiveLibraryView derives previewOnly as !hasApplyPath,
so every kind without an apply path is labelled in the list row and
explained on the detail page, and the label can never silently drift
from the set of kinds that actually have consumers.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LIBRARY = "GestaltX/OTA/LiveLibraryView.swift"

APPLY_KINDS = ["wallpaper", "icon", "wallet", "dialer", "lock"]
NON_MEDIA_KINDS = [
    "network", "dns", "compatibility", "recommendation",
    "status", "announcement", "issue", "tutorial",
]


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


class LivePreviewOnlyCoverageTests(unittest.TestCase):
    def test_preview_only_is_derived_from_missing_apply_path(self):
        source = read(LIBRARY)
        self.assertIn("var previewOnly: Bool { !hasApplyPath }", source)
        match = re.search(
            r"var hasApplyPath: Bool \{\s*switch self \{\s*case ([^:]+): return true",
            source,
        )
        self.assertIsNotNone(match, "hasApplyPath true-case not found")
        listed = sorted(re.findall(r"\.(\w+)", match.group(1)))
        self.assertEqual(listed, sorted(APPLY_KINDS))

    def test_each_apply_kind_has_a_real_picker_consumer_outside_ota(self):
        for kind in APPLY_KINDS:
            hits = []
            for path in (ROOT / "GestaltX").rglob("*.swift"):
                if "OTA" in path.parts:
                    continue
                if f"LibraryPickerButton(kind: .{kind})" in path.read_text(encoding="utf-8"):
                    hits.append(path.name)
            self.assertTrue(hits, f"kind .{kind} claims an apply path but no picker consumer exists")

    def test_non_media_kinds_stay_out_of_the_apply_set(self):
        source = read(LIBRARY)
        match = re.search(
            r"var hasApplyPath: Bool \{\s*switch self \{\s*case ([^:]+): return true",
            source,
        )
        listed = set(re.findall(r"\.(\w+)", match.group(1)))
        for kind in NON_MEDIA_KINDS + ["artwork", "ringtone"]:
            self.assertNotIn(kind, listed)

    def test_label_renders_on_list_rows_and_detail_page(self):
        source = read(LIBRARY)
        self.assertIn('item.kind.previewOnly', source)
        self.assertIn('" · 仅预览"', source)
        self.assertIn('entry.kind.previewOnly', source)
        self.assertIn("不会写入系统", source)


if __name__ == "__main__":
    unittest.main()
