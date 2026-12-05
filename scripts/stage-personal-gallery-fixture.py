#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Adapt the existing Aurora 80-wallpaper fixture to isolated WallpaperLibraryStore input."""
import argparse
import datetime
import hashlib
import json
import plistlib
import shutil
import uuid
from pathlib import Path


def stage(fixtures: Path, destination: Path) -> dict:
    source = (fixtures / "wallpapers").resolve(strict=True)
    records = json.loads((source / "manifest.json").read_bytes())
    if len(records) != 80:
        raise ValueError("Expected the 80-image Aurora synthetic wallpaper fixture.")
    images = []
    for index, record in enumerate(records):
        id_ = str(uuid.UUID(record["id"])).upper()
        relative = Path(record["original"])
        original = (source / relative).resolve(strict=True)
        original.relative_to(source)
        if relative.parts[:2] != ("Wallpapers", id_) or len(relative.parts) != 4:
            raise ValueError(f"Unexpected source layout for {id_}")
        data = original.read_bytes()
        if hashlib.sha256(data).hexdigest() != record["sha256"]:
            raise ValueError(f"Original checksum mismatch: {id_}")
        status = record["preview"]
        if status not in ("ready", "missing", "corrupt"):
            raise ValueError(f"Unexpected preview status: {status}")
        preview = None
        if status != "missing":
            preview = (original.parent.parent / "Preview.png").resolve(strict=True)
            preview.relative_to(source)
        entry = dict(id=id_, name=f"Fixture {index + 1:02d}", category="abstract", isFavorite=False,
                     format="png", width=record["width"], height=record["height"], byteCount=len(data),
                     sha256=record["sha256"], createdAt=datetime.datetime(2026, 1, 1) + datetime.timedelta(seconds=index))
        images.append((entry, data, preview, status))
    if len({entry["id"] for entry, _, _, _ in images}) != len(images):
        raise ValueError("Duplicate fixture IDs.")
    counts = {name: sum(status == name for _, _, _, status in images) for name in ("ready", "missing", "corrupt")}
    if counts != {"ready": 64, "missing": 8, "corrupt": 8}:
        raise ValueError(f"Unexpected preview counts: {counts}")

    destination.mkdir(parents=True, exist_ok=False)
    for entry, data, preview, _status in images:
        folder = destination / entry["id"]
        folder.mkdir()
        (folder / "Original.png").write_bytes(data)
        (folder / "Entry.plist").write_bytes(plistlib.dumps(entry))
        if preview is not None:
            shutil.copyfile(preview, folder / "Thumbnail.png")
    return counts


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fixtures", type=Path, required=True, help="existing output of generate-aurora55-perf-fixtures.py")
    parser.add_argument("--output", type=Path, required=True, help="new, isolated output directory (not an app's existing library)")
    args = parser.parse_args()
    try:
        print(json.dumps(stage(args.fixtures, args.output), sort_keys=True))
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
