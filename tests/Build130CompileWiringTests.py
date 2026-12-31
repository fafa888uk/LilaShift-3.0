# SPDX-License-Identifier: GPL-3.0-only
r"""Wiring guards for the single compile error of build #130.

Build #130 (commit 072feb60, ci-evidence/xcodebuild-test.log)
failed in the iOS XCTest step with exactly one unique error:

    GestaltX/SystemOverwrite/SystemOverwriteView.swift:131:65:
        error: value of type 'URL' has no member 'first'

    .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { result in
        if case .success(let urls) = result, let url = urls.first {

SwiftUI ships two `fileImporter` overloads: with an explicit
`allowsMultipleSelection:` argument the completion is
`Result<[URL], Error>`; without it the completion is
`Result<URL, Error>` (single pick). SystemOverwriteView omitted
the argument but handled the result as an array, so the
compiler resolved the single-URL overload and `urls.first`
did not exist. The picker only ever chooses one source file,
so the fix binds the single URL directly; the security-scoped
read that follows is untouched.

Sweep of every `fileImporter` in GestaltX (all sites checked
against their signature, build #130):

* explicit `allowsMultipleSelection: false`, array result —
  correct as-is: Facet/App/IconBatchImport.swift,
  Facet/App/WalletCardTool.swift, LowPortViews.swift (x2),
  SamaeBeauty/SamaeBeautyViews.swift (x2),
  SideloadUpdateView.swift, AppArchiveViews.swift,
  DVTPort/UI/DVTMapView.swift, IPAAuditView.swift,
  W6FileBrowserViews.swift (folder import).
* explicit `allowsMultipleSelection: true`, array result —
  correct as-is: OTA/LiveLibraryView.swift,
  PosterBoardView.swift, W6FileBrowserViews.swift (file import).
* no `allowsMultipleSelection`, single-URL result — correct
  as-is everywhere else; SystemOverwriteView was the only
  site that mixed the two shapes.
* `fileExporter` completions are `Result<URL, Error>` in
  every overload and no site treats one as an array.

The generic guard below re-runs that classification so a
future mixed-shape call site fails locally instead of on the
build machine.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TARGET = "GestaltX/SystemOverwrite/SystemOverwriteView.swift"

ARRAY_USES = (".first", ".count", ".isEmpty", ".map(", ".filter(", ".forEach(")


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


def importer_sites(src):
    """Yield (header, closure_body) for each `.fileImporter(...)` call.

    The header runs from the call to the closing paren of its
    argument list (paren-balanced, so nested calls such as
    `UTType(filenameExtension:)` are handled); the body is the
    brace-balanced trailing closure, or "" when there is none.
    """
    sites = []
    for match in re.finditer(r"\.fileImporter\s*\(", src):
        i = match.end()
        depth = 1
        while i < len(src) and depth:
            if src[i] == "(":
                depth += 1
            elif src[i] == ")":
                depth -= 1
            i += 1
        header = src[match.start():i]
        j = i
        while j < len(src) and src[j] in " \t\n":
            j += 1
        body = ""
        if j < len(src) and src[j] == "{":
            depth = 0
            k = j
            while k < len(src):
                if src[k] == "{":
                    depth += 1
                elif src[k] == "}":
                    depth -= 1
                    if depth == 0:
                        break
                k += 1
            body = src[j:k + 1]
        sites.append((header, body))
    return sites


def array_style_bindings(header, body):
    """Success-binding names a closure treats as an array even
    though its call never pinned the [URL] overload."""
    if "allowsMultipleSelection" in header:
        return []
    offenders = []
    for name in re.findall(r"\.success\(let\s+(\w+)\)", body):
        uses = [u for u in ARRAY_USES if f"{name}{u}" in body]
        if uses or re.search(rf"\b{name}\s*\[", body) or \
                re.search(rf"\bfor\s+\w+\s+in\s+{name}\b", body):
            offenders.append(name)
    return offenders


class SystemOverwriteImporterTests(unittest.TestCase):
    def test_result_binds_the_single_url(self):
        src = read(TARGET)
        self.assertIn(
            ".fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { result in",
            src)
        self.assertIn("if case .success(let url) = result {", src,
                      "without allowsMultipleSelection the completion is "
                      "Result<URL, Error>; bind the URL itself")
        self.assertNotIn("urls.first", src,
                         "the single-URL result has no .first; this is "
                         "the build #130 error coming back")

    def test_source_read_logic_untouched(self):
        src = read(TARGET)
        self.assertIn("let scoped = url.startAccessingSecurityScopedResource()", src)
        self.assertIn("if let data = try? Data(contentsOf: url) {", src)
        self.assertIn("sourceData = data", src)
        self.assertIn("sourceName = url.lastPathComponent", src)
        self.assertIn('LilaCopy.localized("源文件读取失败。", '
                      '"Could not read the source file.")', src)


class FileImporterShapeSweepTests(unittest.TestCase):
    def test_no_importer_mixes_single_signature_with_array_handling(self):
        all_swift = sorted(path for source_dir in (ROOT / "GestaltX", ROOT / "LilaShift")
                           for path in source_dir.rglob("*.swift"))
        self.assertTrue(all_swift, "importer sweep must not be vacuous")
        site_count = 0
        offenders = []
        for path in all_swift:
            src = path.read_text(encoding="utf-8")
            for header, body in importer_sites(src):
                site_count += 1
                for name in array_style_bindings(header, body):
                    offenders.append(
                        f"{path.relative_to(ROOT)}: binds {name} as an "
                        "array but never passes allowsMultipleSelection")
        self.assertGreaterEqual(site_count, 40,
                                "importer sweep must cover the whole app")
        self.assertEqual(offenders, [],
                         "a fileImporter without allowsMultipleSelection "
                         "delivers one URL; either bind the URL or pin "
                         "the array overload explicitly")


if __name__ == "__main__":
    unittest.main()
