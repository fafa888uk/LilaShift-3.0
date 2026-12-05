#!/usr/bin/env python3
"""Check Aurora build identity without changing or signing OTA manifests."""

import argparse
import hashlib
import json
from pathlib import Path
import re


AURORA = "com.fafa.lilashift.aurora"
ROOT = Path(__file__).resolve().parents[1] / "ota" / "aurora"


def published_builds(root):
    history = json.loads((root / "history/releases.json").read_text(encoding="utf-8"))
    entries = list(history["releases"])
    for path in sorted((root / "channels").glob("*.json")):
        entry = json.loads(path.read_text(encoding="utf-8"))
        if entry.get("schemaVersion") != 2 or entry.get("bundleIdentifier") != AURORA:
            raise ValueError(f"Unexpected Aurora channel identity in {path.name}")
        if entry.get("channel") != path.stem:
            raise ValueError(f"Channel name does not match {path.name}")
        entries.append(entry)

    identities = {}
    for entry in entries:
        # Pre-existing Aurora history rows omit the bundle identifier.
        if entry.get("bundleIdentifier", AURORA) != AURORA:
            raise ValueError("Unexpected app identity in Aurora history")
        build, version, digest, size = (
            entry["buildNumber"], entry["version"], entry["sha256"], entry["fileSize"]
        )
        if (type(build) is not int or build <= 0 or type(size) is not int or size <= 0
                or not re.fullmatch(r"[0-9a-f]{64}", digest)):
            raise ValueError("Invalid Aurora release build, digest, or file size")
        identity = (version, digest, size)
        if identities.setdefault(build, identity) != identity:
            raise ValueError(f"Aurora build {build} has conflicting published artifacts")
    return identities


def check(root, version, build, ipa=None):
    identities = published_builds(root)
    if build > max(identities, default=0):
        return
    if ipa is not None and build in identities:
        with ipa.open("rb") as file:
            digest = hashlib.file_digest(file, "sha256").hexdigest()
        if identities[build] == (version, digest, ipa.stat().st_size):
            return
    raise ValueError(f"Aurora build {build} must be newer than the recorded builds or use the exact published IPA")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("version")
    parser.add_argument("build", type=int)
    parser.add_argument("--ipa", type=Path, help="Allow promoting the same previously published IPA")
    args = parser.parse_args()
    try:
        check(ROOT, args.version, args.build, args.ipa)
    except (OSError, KeyError, TypeError, ValueError) as error:
        parser.exit(1, f"Aurora OTA identity check failed: {error}\n")
    print(f"Aurora OTA identity check passed for {args.version} ({args.build}).")
