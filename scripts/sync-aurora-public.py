#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Refresh public files from the already published Aurora Stable manifest."""
import argparse
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASE = "https://github.com/fafa888uk/LilaShift-3.0/releases/download"
READMES = ("README.md", "README_ZH-CN.md", "README_JA.md")
HISTORY = "ota/aurora/history/releases.json"
CHANNEL = "ota/aurora/channels/stable.json"
FIELDS = ("version", "buildNumber", "channel", "releaseDate", "downloadURL",
          "fileSize", "sha256", "changelog")


def variant(doc):
    """Package variant named by the download filename:
    Free, Full, or the historical Aurora single package.
    An explicit variant field must agree with the filename
    (a legacy Aurora filename may carry free/full)."""
    name = doc["downloadURL"].rsplit("/", 1)[-1]
    match = re.fullmatch(
        r"LilaShift_(Free|Full|Aurora)_" + re.escape(str(doc["version"]))
        + r"_" + re.escape(str(doc["buildNumber"])) + r"_(?:unsigned|resign)\.ipa", name)
    if not match:
        raise ValueError("Download filename does not name this build")
    named = match[1].lower()
    explicit = doc.get("variant")
    if explicit is not None and explicit not in ("free", "full", "aurora"):
        raise ValueError("Unknown package variant")
    if explicit is not None and named != "aurora" and explicit != named:
        raise ValueError("Download filename and variant field disagree")
    return explicit or named


def validate(doc):
    v, b = doc["version"], doc["buildNumber"]
    if (doc["channel"] != "stable" or doc["status"] != "published" or doc["revoked"] is not False
            or doc["bundleIdentifier"] != "com.fafa.lilashift.aurora" or not doc.get("signature")
            or not re.fullmatch(r"\d+\.\d+(?:\.\d+)?", v) or type(b) is not int or b <= 0
            or not re.fullmatch(r"\d+\.\d+(?:\.\d+)?", doc["minimumIOS"])
            or not re.fullmatch(r"[a-f0-9]{64}", doc["sha256"]) or doc["fileSize"] <= 0):
        raise ValueError("Expected the published Aurora Stable unsigned IPA")
    variant(doc)
    name = doc["downloadURL"].rsplit("/", 1)[-1]
    if not name.endswith("_unsigned.ipa"):
        raise ValueError("Expected the published Aurora Stable unsigned IPA")
    if doc["downloadURL"] != f"{BASE}/v{v}/{name}":
        raise ValueError("Expected the published Aurora Stable unsigned IPA")
    return name


def card(source, doc):
    name = validate(doc)
    header, sep, rest = source.partition("SHA-256 · ")
    if not sep or not rest.startswith("`") or "`" not in rest[1:]:
        raise ValueError("Missing release card")
    edits = [
        (r"\*\*\d+\.\d+(?:\.\d+)?\*\* · `\d+`", f"**{doc['version']}** · `{doc['buildNumber']}`"),
        (re.escape(BASE) + r"/[^)\s]+\.ipa", doc["downloadURL"]),
        (r"iOS \d+\.\d+(?:\.\d+)?", "iOS " + doc["minimumIOS"]),
        (r"`LilaShift_(?:Free|Full|Aurora)_[^\n`]+\.ipa` · \d+ bytes", f"`{name}` · {doc['fileSize']} bytes"),
    ]
    for pattern, new in edits:
        header, count = re.subn(pattern, lambda _: new, header)
        if count != 1:
            raise ValueError("Missing or ambiguous release field: " + pattern)
    return header + sep + "`" + doc["sha256"] + "`" + rest[1:].split("`", 1)[1]


def history(data, doc):
    validate(doc)
    previous = data["releases"]
    entry = {key: doc[key] for key in FIELDS}
    if "variant" in doc:
        entry["variant"] = doc["variant"]
    # Free and Full of one build are separate records on
    # separate variant channels: neither replaces the other,
    # and a lagging build is only judged within its variant.
    def key(row):
        return row["channel"], row["buildNumber"], variant(row)
    if any(r["channel"] == "stable" and variant(r) == variant(entry)
           and r["buildNumber"] > entry["buildNumber"] for r in previous):
        raise ValueError("Stable is behind its published history")
    for existing in previous:
        if key(existing) == key(entry):
            if existing["sha256"] != entry["sha256"] or existing["version"] != entry["version"]:
                raise ValueError("Refusing to replace a historical artifact")
            return data
    return {**data, "releases": [entry, *previous]}


def changelog(source, doc, locale):
    title = f"## [{doc['version']}] - Build {doc['buildNumber']} · "
    dated = title + doc["releaseDate"][:10] + (" 正式版" if locale == "zh" else "")
    if dated in source.splitlines():
        return source
    if title in source:
        return re.sub(re.escape(title) + r"[^\n]*", lambda _: dated, source, count=1)
    first = source.index("\n## [")
    notes = "\n".join("- " + line for line in doc["changelog"][locale])
    return source[:first] + "\n" + dated + "\n\n" + notes + "\n" + source[first:]


def outputs(root=ROOT):
    def read(name):
        return (root / name).read_text(encoding="utf-8")
    doc = json.loads(read(CHANNEL))
    result = {name: card(read(name), doc) for name in READMES}
    original = read(HISTORY)
    data = json.loads(original)
    updated = history(data, doc)
    result[HISTORY] = original if updated == data else json.dumps(updated, ensure_ascii=False, indent=2) + "\n"
    for file, locale in (("CHANGELOG.md", "en"), ("CHANGELOG_ZH-CN.md", "zh")):
        result[file] = changelog(read(file), doc, locale)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true", help="update generated fields in the checkout")
    args = parser.parse_args()
    changes = {name: value for name, value in outputs().items()
               if (ROOT / name).read_text(encoding="utf-8") != value}
    if changes and not args.write:
        raise SystemExit("Stale public release data: " + ", ".join(changes))
    for name, body in changes.items():
        (ROOT / name).write_text(body, encoding="utf-8")
