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


# Distribution records are separate from OTA: a beta can be distributed
# without ever being promoted to the stable or beta update feed.
LEDGER = ROOT.parents[1] / "docs/audit/aurora-builds.json"


def reservation_index(ledger=LEDGER):
    document = json.loads(ledger.read_bytes())
    if document["schema"] != 1 or not document["records"]:
        raise ValueError("Missing or unsupported build ledger")
    identities = {}
    archives, digests = set(), set()
    for item in document["records"]:
        build, version, digest = item["build"], item["version"], item["sha256"]
        if (type(build) is not int or build <= 0 or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version)
                or not re.fullmatch(r"[a-f0-9]{40}", item["source"])
                or not all(re.fullmatch(r"[a-f0-9]{64}", d) for d in (digest, item["zipSha256"]))
                or not all(type(item[k]) is int and item[k] > 0 for k in
                           ("bytes", "zipBytes", "job", "artifact", "run"))
                or item["zipSha256"] == digest or digest in digests or item["artifact"] in archives):
            raise ValueError("Invalid or repeated artifact identity")
        if (not item["bundles"] or item["bundles"][0]["id"] != AURORA
                or any(b["build"] != str(build) or b["version"] != version for b in item["bundles"])
                or not item["name"].startswith(f"LilaShift_Aurora_{version}_{build}_")
                or not item["name"].endswith(".ipa")):
            raise ValueError("Filename or component identity disagrees with the record")
        identities.setdefault(build, []).append(item)
        digests.add(digest)
        archives.add(item["artifact"])
    # Do not let a new exception ride on the original collision.
    collisions = {b: {i["run"] for i in items} for b, items in identities.items() if len(items) > 1}
    if collisions != {57000005: {49667789890, 49739259647, 49747973588}} or len(identities[57000005]) != 3:
        raise ValueError("The historic conflict must be preserved; no new duplicate builds are allowed")
    return identities


def check(root, version, build, ipa=None, ledger=LEDGER):
    identities = published_builds(root)
    records = reservation_index(ledger)
    for number, rows in records.items():
        production = [r for r in rows if r["releaseTag"] == "v" + r["version"] and r["asset"]]
        if len(rows) == 1 and production:
            record = production[0]
            identity = record["version"], record["sha256"], record["bytes"]
            if identities.setdefault(number, identity) != identity:
                raise ValueError("Release and OTA disagree about a build")
        elif number in identities:
            raise ValueError("Reserved or conflicting build found in OTA")

    if ipa is not None:
        with ipa.open("rb") as file:
            digest = hashlib.file_digest(file, "sha256").hexdigest()
        if identities.get(build) == (version, digest, ipa.stat().st_size):
            return  # Historical verification of identical production bytes only.
        if (any(row["sha256"] == digest for group in records.values() for row in group)
                or any(identity[1] == digest for identity in identities.values())):
            raise ValueError("Known IPA bytes cannot be assigned another identity")
    if build <= max(set(identities) | set(records)):
        raise ValueError(f"Aurora build {build} is reserved or older than a recorded build; do not rebuild")


def project_identity():
    project = ROOT.parents[1] / "GestaltX.xcodeproj/project.pbxproj"
    text = project.read_text(encoding="utf-8")
    version, = set(re.findall(r"MARKETING_VERSION = ([^;]+);", text))
    build, = set(re.findall(r"CURRENT_PROJECT_VERSION = ([^;]+);", text))
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("Invalid project version")
    return version, int(build)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("version", nargs="?")
    parser.add_argument("build", type=int, nargs="?")
    parser.add_argument("--project", action="store_true", help="Check the unmodified project identity")
    parser.add_argument("--ipa", type=Path, help="Allow promoting the same previously published IPA")
    args = parser.parse_args()
    try:
        if args.project:
            if args.version or args.build is not None or args.ipa:
                raise ValueError("Use --project alone, without a version or payload")
            args.version, args.build = project_identity()
        if not args.version or args.build is None:
            raise ValueError("Supply the version and build together")
        check(ROOT, args.version, args.build, args.ipa)
    except (OSError, KeyError, TypeError, ValueError) as error:
        parser.exit(1, f"Aurora OTA identity check failed: {error}\n")
    print(f"Aurora OTA identity check passed for {args.version} ({args.build}).")
