#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Collect a local, build-specific Full/Free source index. Never publish or move tags."""

import argparse
import json
from pathlib import Path
import plistlib
import re
import runpy
import zipfile
from urllib.parse import urlsplit


REPO = "https://github.com/fafa888uk/LilaShift-3.0"
verifier = runpy.run_path(str(Path(__file__).with_name("verify-aurora-unsigned.py")))


def collect(directory, source, ci_run, status="candidate"):
    """Source and run must come from the retained build log, never the version tag."""
    if not re.fullmatch(r"[a-f0-9]{40}", source) or source == "0" * 40:
        raise ValueError("Provide the full recorded source commit")
    url = urlsplit(ci_run)
    if url.scheme != "https" or not url.hostname or url.username or url.password or url.query or url.fragment:
        raise ValueError("Expected a permanent HTTPS run URL without credentials or query")
    if status not in {"candidate", "recommended", "historical"}:
        raise ValueError("Unknown distribution status")
    records = {}
    paths = sorted(directory.glob("build-manifest*.json"))
    if len(paths) != 2:
        raise ValueError("Use an isolated directory with exactly two original manifests")
    for path in paths:
        record = json.loads(path.read_text(encoding="utf-8"))
        variant = record["variant"]
        if variant not in {"free", "full"} or variant in records:
            raise ValueError("Expected one Full and one Free record")
        if record["sourceCommit"] != source:
            raise ValueError("Source commit differs from the recorded build")
        version, build, name = record["version"], record["build"], record["file"]
        if not re.fullmatch(r"\d+\.\d+(?:\.\d+)?", version) or not re.fullmatch(r"\d+", build):
            raise ValueError("Invalid version/build")
        if Path(name).name != name or "/" in name or "\\" in name:
            raise ValueError("Expected the original package filename only")
        ipa = directory / name
        if ipa.is_symlink() or not ipa.is_file() or verifier["record_manifest"](ipa, variant) != path:
            raise ValueError("Original package and variant record must be present side by side")
        measured = verifier["inspect"](ipa, version, build, source, variant)
        verifier["verify_record"](ipa, measured)
        records[variant] = measured

    pair = list(records.values())
    if len({(r["version"], r["build"]) for r in pair}) != 1:
        raise ValueError("Mismatched build identities")
    sums = (directory / "SHA256SUMS").read_text(encoding="utf-8").splitlines()
    if sorted(sums) != sorted(f"{r['sha256']}  {r['file']}" for r in pair):
        raise ValueError("Checksum list must cover exactly this pair")
    return {
        "version": pair[0]["version"], "build": pair[0]["build"],
        "status": status, "source_commit": source, "source_url": f"{REPO}/tree/{source}",
        "ci_run": ci_run,
        "artifacts": [{key: records[v][key] for key in ("variant", "file", "sizeBytes", "sha256")}
                      for v in ("full", "free")],
    }


def write_index(directory, source, ci_run, status="candidate"):
    result = collect(directory, source, ci_run, status)
    out = directory / f"BUILD-INFO-{result['build']}.json"
    data = (json.dumps(result, sort_keys=True, indent=2) + "\n").encode()
    if out.exists():
        if out.read_bytes() != data:
            raise ValueError(f"Existing index differs: {out.name}")
        return out
    with out.open("xb") as stream:
        stream.write(data)
    return out


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--source", required=True)
    parser.add_argument("--ci-run", required=True)
    parser.add_argument("--status", choices=("candidate", "recommended", "historical"), default="candidate")
    args = parser.parse_args()
    try:
        print(write_index(args.directory, args.source, args.ci_run, args.status))
    except (OSError, KeyError, TypeError, ValueError, zipfile.BadZipFile,
            plistlib.InvalidFileException) as error:
        parser.exit(1, f"{error}\n")
