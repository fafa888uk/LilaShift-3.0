# SPDX-License-Identifier: GPL-3.0-only
r"""Wiring guards for the single compile error of build #128.

Build #128 (commit 57b4c68e, ci-evidence/xcodebuild-test.log)
failed in the iOS XCTest step with exactly one unique error:

    GestaltX/W6SQLiteBrowser.swift:413:13: error:
        'W6ShareSheet' is inaccessible due to 'private' protection level
    GestaltX/W6FileBrowserViews.swift:898:16: note:
        'W6ShareSheet' declared here
        private struct W6ShareSheet: UIViewControllerRepresentable {

`W6ShareSheet` is the shared activity-sheet wrapper for the W6
file tools: the file browser presents it for its own exports
(W6FileBrowserViews.swift) and the SQLite browser presents it
for query-result exports (W6SQLiteBrowser.swift). It was
declared `private` in the browser file, which made the SQLite
browser's use site un-compilable. The fix drops the `private`
modifier so the declaration is internal like the rest of the
shared W6 components; the implementation is untouched.

A sweep of every file-scope `private` type declaration in the
GestaltX/W6*.swift files found exactly one cross-file use —
this one. The other eight private types in
W6FileBrowserViews.swift (W6HomeRow, W6EntryRow, W6BatchBar,
W6BatchBarText, W6ImportReportText, W6CrossAppFolderView,
W6SentinelBanner, W6SplashMatchRow) are used only inside their
own file and keep their `private`. The generic guard below
re-runs that sweep so a future cross-file use of a file-private
W6 type fails locally instead of on the build machine.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DECLARING = "GestaltX/W6FileBrowserViews.swift"
SQLITE = "GestaltX/W6SQLiteBrowser.swift"

PRIVATE_TYPE_DECL = re.compile(
    r"^private (?:struct|class|enum|actor|protocol) ([A-Za-z0-9_]+)",
    re.MULTILINE)


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


class ShareSheetVisibilityTests(unittest.TestCase):
    def test_share_sheet_declared_internal_exactly_once(self):
        src = read(DECLARING)
        self.assertEqual(
            src.count("struct W6ShareSheet: UIViewControllerRepresentable {"), 1)
        self.assertNotIn("private struct W6ShareSheet", src,
                         "W6ShareSheet is shared across W6 files; "
                         "file-private makes the SQLite browser un-compilable")

    def test_share_sheet_implementation_untouched(self):
        src = read(DECLARING)
        self.assertIn("let urls: [URL]", src)
        self.assertIn(
            "UIActivityViewController(activityItems: urls, applicationActivities: nil)",
            src)

    def test_cross_file_use_sites_survive(self):
        self.assertIn("W6ShareSheet(urls: shareURLs)", read(DECLARING),
                      "the file browser's own share sheet must stay wired")
        self.assertIn("W6ShareSheet(urls: shareURLs)", read(SQLITE),
                      "the SQLite browser's export share sheet must stay wired")


class W6PrivateTypeSweepTests(unittest.TestCase):
    def test_no_file_private_w6_type_is_used_from_another_file(self):
        app_dir = ROOT / "GestaltX"
        w6_files = sorted(app_dir.glob("W6*.swift"))
        self.assertTrue(w6_files, "W6 file sweep must not be vacuous")
        all_swift = {p: p.read_text(encoding="utf-8")
                     for source_dir in (app_dir, ROOT / "LilaShift")
                     for p in source_dir.rglob("*.swift")}
        offenders = []
        for path in w6_files:
            for name in PRIVATE_TYPE_DECL.findall(all_swift[path]):
                for other, text in all_swift.items():
                    if other != path and re.search(rf"\b{re.escape(name)}\b", text):
                        offenders.append(f"{name} ({path.name} -> {other.name})")
        self.assertEqual(offenders, [],
                         "file-private W6 types must not be referenced "
                         "from another file; make the shared one internal")


if __name__ == "__main__":
    unittest.main()
