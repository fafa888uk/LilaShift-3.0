#!/usr/bin/env python3
"""Materialize the compiled-in Arabic tables as real `ar.lproj` resources.

Why this exists
---------------
`LilaArabicCatalog` (Shared/SharedAppGroups.swift) serves every lookup that
goes through `L()` or `LilaCopy`: those call our own resolver, which consults
the compiled-in Base64 tables first. But SwiftUI's `Text("literal")`,
`Label("literal", ...)`, `Button("literal")`, `.navigationTitle("literal")`
and friends are `LocalizedStringKey`s: SwiftUI resolves them against the
bundle's `.lproj` tables at render time and never asks our enum. So every
literal written directly in the source — most of Network Hub, the desktop
layout backup and the font installer — kept its Chinese source text even
though the same sentence existed in Arabic in the compiled-in table.

Writing the same tables out as `ar.lproj/*.strings` closes that path: with an
`ar` localization present, SwiftUI finds the Arabic value for the literal.

Usage:  write_ar_lproj.py <App.app> [extras.json]

The extras file adds keys that only exist as literals in the source (their
source sentence is Chinese, not English), merged into `Localizable`.
"""
import base64
import json
import os
import plistlib
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(REPO, "Shared", "SharedAppGroups.swift")
EXTRAS = os.path.join(REPO, "scripts", "ar_extras.json")


def read_tables():
    src = open(CATALOG, encoding="utf-8").read()
    start = src.index("private static let chunks")
    mid = src.index("private static let patternChunks")
    segment = src[start:mid]
    chunks = re.findall(r'"([A-Za-z0-9+/=]+)"', segment)
    if not chunks:
        raise SystemExit("no Arabic table chunks found in SharedAppGroups.swift")
    # Every literal inside the array is a chunk. Do not filter by length: the
    # tail chunk of the payload is whatever is left over and is often far
    # shorter than 200 characters — dropping it truncated the JSON and made
    # the whole table unreadable.
    return json.loads(base64.b64decode("".join(chunks)))


def escape(value):
    out = []
    for ch in value:
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\t":
            out.append("\\t")
        else:
            out.append(ch)
    return "".join(out)


PAIR = re.compile(r'"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;')


def parse_text_strings(text):
    """Minimal reader for the text `.strings` format (plistlib cannot)."""
    def unescape(value):
        return value.replace('\\n', '\n').replace('\\t', '\t').replace('\\"', '"').replace('\\\\', '\\')

    return {unescape(k): unescape(v) for k, v in PAIR.findall(text)}


def write_strings(path, table):
    """Write/merge one `.strings` file.

    Xcode already ships `ar.lproj/InfoPlist.strings` (the permission prompts
    live in `InfoPlist.xcstrings`), so an existing table is merged instead of
    replaced: the compiled-in entries win, everything already on disk stays.
    """
    existing = {}
    if os.path.exists(path):
        try:
            with open(path, "rb") as handle:
                raw = handle.read()
            if raw[:8] == b"bplist00":
                existing = plistlib.loads(raw)
            else:
                existing = parse_text_strings(raw.decode("utf-8"))
        except Exception:
            existing = {}
    merged = dict(existing)
    for key, value in table.items():
        if isinstance(value, str):
            merged.setdefault(key, value)
    with open(path, "w", encoding="utf-8") as handle:
        for key in sorted(merged):
            handle.write('"%s" = "%s";\n' % (escape(key), escape(merged[key])))
    return len(merged)


def merge_extras(tables, extras_path):
    if not extras_path or not os.path.exists(extras_path):
        return 0
    payload = json.load(open(extras_path, encoding="utf-8"))
    added = 0
    for name, entries in payload.items():
        table = tables.setdefault(name, {})
        for key, value in entries.items():
            if key not in table:
                table[key] = value
                added += 1
    return added


def install(bundle, tables, only=None):
    written = {}
    targets = [bundle]
    plugins = os.path.join(bundle, "PlugIns")
    if os.path.isdir(plugins):
        for name in sorted(os.listdir(plugins)):
            if name.endswith(".appex"):
                targets.append(os.path.join(plugins, name))
    for target in targets:
        folder = os.path.join(target, "ar.lproj")
        os.makedirs(folder, exist_ok=True)
        for name, table in tables.items():
            if only and name not in only:
                continue
            count = write_strings(os.path.join(folder, name + ".strings"), table)
            written.setdefault(name, count)
        # iOS reads InfoPlist.strings for app-visible names/permission text;
        # it is tiny, so every target gets it when present.
    return written, targets


def main(argv):
    if len(argv) < 2:
        raise SystemExit(__doc__)
    bundle = argv[1]
    extras = [EXTRAS]
    for extra in argv[2:]:
        if not extra.startswith("--"):
            extras.append(extra)
    if not os.path.isdir(bundle):
        raise SystemExit("not a bundle: %s" % bundle)
    tables = read_tables()
    added = 0
    for extras_path in extras:
        added += merge_extras(tables, extras_path)
    written, targets = install(bundle, tables)
    total = sum(len(v) for v in tables.values())
    print("arabic tables: %d keys (%d added from %s)"
          % (total, added, ", ".join(os.path.basename(p) for p in extras)))
    print("targets: %d (%s)" % (len(targets), ", ".join(os.path.basename(t) for t in targets)))
    for name, count in sorted(written.items()):
        print("  ar.lproj/%s.strings: %d keys" % (name, count))
    localizable = os.path.join(bundle, "ar.lproj", "Localizable.strings")
    if not os.path.exists(localizable) or os.path.getsize(localizable) < 1000:
        raise SystemExit("Localizable.strings missing or tiny: %s" % localizable)
    with open(localizable, "rb") as handle:
        if handle.read(8) == b"bplist00":
            raise SystemExit("Localizable.strings came out as a binary plist; expected UTF-8 text")
    print("ok")


if __name__ == "__main__":
    main(sys.argv)
