#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Compile shipping string catalogs in isolation and compare real table values."""
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


def check(table, out):
    source = json.loads(table.read_bytes())
    expected = {}
    for key, row in source["strings"].items():
        localizations = row.get("localizations", {})
        if "zh-Hans" not in localizations or not any(k.startswith("zh-Hant") for k in localizations):
            raise ValueError(f"Missing Chinese localization in {table.name} for {key!r}")
        for locale, record in localizations.items():
            unit = record["stringUnit"]
            if unit["state"] != "translated" or not unit["value"]:
                raise ValueError(f"Empty or unreviewed translation in {table.name} for {locale} {key!r}")
            expected.setdefault(locale, {})[key] = unit["value"]
    subprocess.run(["xcrun", "xcstringstool", "compile", "--output-directory", str(out), str(table)], check=True)
    for language, rows in sorted(expected.items()):
        compiled = out / f"{language}.lproj" / (table.stem + ".strings")
        values = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", "--", str(compiled)]))
        changed = [key for key, value in rows.items() if values.get(key) != value]
        if changed:
            raise ValueError(f"{compiled.name} {language}: {len(changed)} missing or changed values, including {changed[:3]}")
        print(f"{table.name} {language}: {len(rows)} translations matched compiled output")
    return sum(len(rows) for rows in expected.values())


if __name__ == "__main__":
    catalogs = sorted((Path(__file__).resolve().parents[2] / "LilaShift").glob("*.xcstrings"))
    if not catalogs:
        raise SystemExit("No string catalogs found")
    with TemporaryDirectory() as directory:
        count = sum(check(table, Path(directory)) for table in catalogs)
    print(f"Verified {count} translated values across {len(catalogs)} catalogs before packaging")
