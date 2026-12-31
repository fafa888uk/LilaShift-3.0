#!/usr/bin/env python3
"""Check Aurora build identity without changing or signing OTA manifests."""

import argparse
import hashlib
import json
from pathlib import Path
import re


AURORA = "com.fafa.lilashift.aurora"
ROOT = Path(__file__).resolve().parents[1] / "ota" / "aurora"
# Free and Full are two packages of one build; Aurora is the
# historical single-package name and stays valid for old
# records. A build may therefore appear once per variant,
# never twice for the same variant.
VARIANTS = ("free", "full", "aurora")
PACKAGE_NAME = re.compile(
    r"LilaShift_(Free|Full|Aurora)_(\d+\.\d+(?:\.\d+)?)_(\d+)_(?:unsigned|resign)\.ipa")


def package_variant(name, version=None, build=None):
    """Variant named by a package filename, or None."""
    match = PACKAGE_NAME.fullmatch(name.rsplit("/", 1)[-1])
    if not match:
        return None
    if version is not None and match[2] != version:
        return None
    if build is not None and int(match[3]) != build:
        return None
    return match[1].lower()


def entry_variant(entry, version, build):
    """Variant of an OTA/ledger entry: explicit field wins,
    otherwise the download/package filename decides. The
    legacy Aurora filename may carry an explicit free/full
    variant; a Free/Full filename must agree with it."""
    named = package_variant(
        entry.get("downloadURL") or entry.get("name") or "", version, build)
    explicit = entry.get("variant")
    if explicit is not None and explicit not in VARIANTS:
        raise ValueError(f"Unknown package variant: {explicit}")
    if named is None:
        if explicit is None:
            raise ValueError("Package filename does not name a variant")
        return explicit
    if explicit is not None and named != "aurora" and explicit != named:
        raise ValueError("Package filename and variant field disagree")
    return explicit or named


def published_builds(root):
    history = json.loads((root / "history/releases.json").read_text(encoding="utf-8"))
    entries = list(history["releases"])
    for path in sorted((root / "channels").glob("*.json")):
        entry = json.loads(path.read_text(encoding="utf-8"))
        if entry.get("schemaVersion") != 2 or entry.get("bundleIdentifier") != AURORA:
            raise ValueError(f"Unexpected Aurora channel identity in {path.name}")
        # Channel files are either the legacy Aurora single
        # package (<channel>.json, read by old clients) or a
        # per-variant file (<channel>-free.json /
        # <channel>-full.json). A variant file must carry a
        # manifest of exactly that variant; the legacy file
        # keeps the historical Aurora package for migration.
        stem = path.stem
        base, _, suffix = stem.rpartition("-")
        if suffix in ("free", "full") and base:
            if entry.get("channel") != base:
                raise ValueError(f"Channel name does not match {path.name}")
            if entry_variant(entry, entry["version"],
                             entry["buildNumber"]) != suffix:
                raise ValueError(f"Variant file {path.name} carries another variant")
        elif entry.get("channel") != stem:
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
        key = (build, entry_variant(entry, version, build))
        if identities.setdefault(key, identity) != identity:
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
        variant = entry_variant(item, version, build)
        item["variant"] = variant
        # CI records carry run/job/artifact plus the outer ZIP
        # identity; a release-only record (published asset with
        # no surviving CI artifact) leaves all five null and
        # must instead name its release tag and asset id.
        ci_fields = ("zipBytes", "job", "artifact", "run")
        ci_present = [item[k] is not None for k in ci_fields] + [item["zipSha256"] is not None]
        if any(ci_present) and not all(ci_present):
            raise ValueError("Partial CI artifact identity")
        if not any(ci_present) and not (item.get("releaseTag") and type(item.get("asset")) is int
                                        and item["asset"] > 0):
            raise ValueError("Release-only record must name its release asset")
        if (type(build) is not int or build <= 0 or not re.fullmatch(r"[0-9]+\.[0-9]+(?:\.[0-9]+)?", version)
                or not re.fullmatch(r"[a-f0-9]{40}", item["source"])
                or not re.fullmatch(r"[a-f0-9]{64}", digest)
                or (item["zipSha256"] is not None
                    and not re.fullmatch(r"[a-f0-9]{64}", item["zipSha256"]))
                or type(item["bytes"]) is not int or item["bytes"] <= 0
                or not all(type(item[k]) is int and item[k] > 0 for k in ci_fields
                           if item[k] is not None)
                or item["zipSha256"] == digest or digest in digests
                or (item["artifact"] is not None and item["artifact"] in archives)):
            raise ValueError("Invalid or repeated artifact identity")
        bundle_ids = [b["id"] for b in item["bundles"]]
        if (not item["bundles"] or item["bundles"][0]["id"] != AURORA
                or any(b["build"] != str(build) or b["version"] != version for b in item["bundles"])
                or package_variant(item["name"], version, build) is None
                or (variant == "free" and AURORA + ".PacketTunnel" in bundle_ids)
                or (variant == "full" and AURORA + ".PacketTunnel" not in bundle_ids)):
            raise ValueError("Filename or component identity disagrees with the record")
        identities.setdefault(build, []).append(item)
        digests.add(digest)
        if item["artifact"] is not None:
            archives.add(item["artifact"])
    # One build, at most one record per variant. The only
    # same-variant repeat is the historic 57000005 collision,
    # which must be preserved exactly; Free+Full of one build
    # is the dual-package shape, not a collision.
    for build, items in identities.items():
        variants = [i["variant"] for i in items]
        if len(items) == 1:
            continue
        if build == 57000005 and len(items) == 3 and set(variants) == {"aurora"}:
            if {i["run"] for i in items} != {49667789890, 49739259647, 49747973588}:
                raise ValueError("The historic conflict must be preserved")
            continue
        if sorted(variants) == ["free", "full"]:
            continue
        raise ValueError(f"Duplicate {variants} records for build {build}")
    if 57000005 in identities and len(identities[57000005]) != 3:
        raise ValueError("The historic conflict must be preserved; no new duplicate builds are allowed")
    return identities


def check(root, version, build, ipa=None, ledger=LEDGER, variant=None):
    if variant is not None and variant not in VARIANTS:
        raise ValueError(f"Unknown package variant: {variant}")
    identities = published_builds(root)
    records = reservation_index(ledger)
    for number, rows in records.items():
        for record in rows:
            key = (number, record["variant"])
            production = record["releaseTag"] == "v" + record["version"] and record["asset"]
            if production:
                identity = record["version"], record["sha256"], record["bytes"]
                if key in identities and identities[key] != identity:
                    raise ValueError("Release and OTA disagree about a build")
            elif key in identities:
                raise ValueError("Reserved or conflicting build found in OTA")

    if ipa is not None:
        with ipa.open("rb") as file:
            digest = hashlib.file_digest(file, "sha256").hexdigest()
        named = variant or package_variant(ipa.name, version, build)
        if named and identities.get((build, named)) == (version, digest, ipa.stat().st_size):
            return  # Historical verification of identical production bytes only.
        if (any(row["sha256"] == digest for group in records.values() for row in group)
                or any(identity[1] == digest for identity in identities.values())):
            raise ValueError("Known IPA bytes cannot be assigned another identity")
    known_builds = {number for number, _ in identities} | set(records)
    if build > max(known_builds):
        return
    # Dual-package completion: the newest build may still be
    # packaged for the other variant when only its sibling
    # (Free vs Full) is recorded/published, at the same
    # version. Same-variant reuse and older builds stay barred.
    if variant in ("free", "full") and build == max(known_builds):
        sibling = "full" if variant == "free" else "free"
        recorded = {row["variant"] for row in records.get(build, [])}
        published = {name for number, name in identities if number == build}
        versions = {row["version"] for row in records.get(build, [])}
        versions |= {identities[(build, name)][0] for name in published}
        if recorded | published == {sibling} and versions == {version}:
            return
    raise ValueError(f"Aurora build {build} is reserved or older than a recorded build; do not rebuild")


def project_identity():
    project = ROOT.parents[1] / "LilaShift.xcodeproj/project.pbxproj"
    text = project.read_text(encoding="utf-8")
    version, = set(re.findall(r"MARKETING_VERSION = ([^;]+);", text))
    build, = set(re.findall(r"CURRENT_PROJECT_VERSION = ([^;]+);", text))
    if not re.fullmatch(r"[0-9]+\.[0-9]+(?:\.[0-9]+)?", version):
        raise ValueError("Invalid project version")
    return version, int(build)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("version", nargs="?")
    parser.add_argument("build", type=int, nargs="?")
    parser.add_argument("--project", action="store_true", help="Check the unmodified project identity")
    parser.add_argument("--ipa", type=Path, help="Allow promoting the same previously published IPA")
    parser.add_argument("--variant", choices=VARIANTS,
                        help="Package variant being built (Free/Full dual package)")
    args = parser.parse_args()
    try:
        if args.project:
            if args.version or args.build is not None or args.ipa or args.variant:
                raise ValueError("Use --project alone, without a version or payload")
            args.version, args.build = project_identity()
        if not args.version or args.build is None:
            raise ValueError("Supply the version and build together")
        check(ROOT, args.version, args.build, args.ipa, variant=args.variant)
    except (OSError, KeyError, TypeError, ValueError) as error:
        parser.exit(1, f"Aurora OTA identity check failed: {error}\n")
    print(f"Aurora OTA identity check passed for {args.version} ({args.build}).")
