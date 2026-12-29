#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Read-only inventory of a pre-existing GitHub artifact. Never extract or run it."""
import argparse
from collections import Counter
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path, PurePosixPath
import plistlib
import re
import zipfile


def one(entries, kind):
    if len(entries) != 1:
        raise ValueError(f"expected exactly one {kind}, got {len(entries)}")
    return entries[0]


def package_variant(filename):
    """Free/Full variant named by the package filename, the
    historical Aurora name, or None when unnamed."""
    match = re.fullmatch(
        r"LilaShift_(Free|Full|Aurora)_\d+\.\d+(?:\.\d+)?_\d+_(?:unsigned|resign)\.ipa",
        filename)
    return match[1].lower() if match else None


def inspect_archive(archive, digest):
    outer_hash = sha256(archive).hexdigest()
    if outer_hash != digest:
        raise ValueError("artifact SHA-256 mismatch")
    with zipfile.ZipFile(BytesIO(archive)) as outer:
        items = [i for i in outer.infolist() if i.filename.endswith(".ipa")]
        if len(items) > 1:
            # A dual-package artifact holds exactly the Free
            # and Full IPAs of one build, recorded separately;
            # anything else (duplicates, unnamed extras) is
            # ambiguous evidence and fails closed.
            variants = [package_variant(PurePosixPath(i.filename).name) for i in items]
            if sorted(variants, key=lambda v: v or "") != ["free", "full"]:
                raise ValueError(f"expected exactly one IPA or a Free+Full pair, got {len(items)}")
            records = []
            for item in sorted(items, key=lambda i: package_variant(
                    PurePosixPath(i.filename).name)):
                records.append(_inspect_ipa(outer, item, outer_hash, len(archive)))
            builds = {(r["bundles"][0]["version"], r["bundles"][0]["build"])
                      for r in records}
            if len(builds) != 1:
                raise ValueError("Free and Full packages disagree on version/build")
            return {"records": records, "zipBytes": len(archive),
                    "zipSha256": outer_hash}
        item = one(items, "IPA")
        return _inspect_ipa(outer, item, outer_hash, len(archive))


def _inspect_ipa(outer, item, outer_hash, archive_bytes):
    if not 0 < item.file_size <= 128 * 1024**2:
        raise ValueError("unexpected IPA size")
    payload = outer.read(item)
    filename = PurePosixPath(item.filename).name
    checksum = sha256(payload).hexdigest()
    sidecars = [i for i in outer.infolist() if i.filename == item.filename + ".sha256"]
    if sidecars:
        file = one(sidecars, "checksum")
        if file.file_size > 4096 or outer.read(file).split()[:1] != [checksum.encode()]:
            raise ValueError("embedded checksum mismatch")
    with zipfile.ZipFile(BytesIO(payload)) as ipa:
        names = ipa.namelist()
        if len(set(names)) != len(names):
            raise ValueError("ambiguous archive paths")
        root = one([n for n in names if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n)], "main Info.plist")
        base = root.removesuffix("Info.plist")
        children = sorted(n for n in names if n.startswith(base + "PlugIns/") and n.endswith(".appex/Info.plist"))
        bundles = []
        for info in [root] + children:
            if ipa.getinfo(info).file_size > 2**20:
                raise ValueError("oversize metadata")
            data = plistlib.loads(ipa.read(info))
            bundles.append({
                "id": data["CFBundleIdentifier"],
                "version": str(data["CFBundleShortVersionString"]),
                "build": str(data["CFBundleVersion"]),
                "type": data.get("NSExtension", {}).get("NSExtensionPointIdentifier", "app"),
                "embeddedProfile": info.removesuffix("Info.plist") + "embedded.mobileprovision" in names,
            })
        paths = [n.removeprefix(base) for n in names if n.startswith(base) and not n.endswith("/")]
        suffixes = Counter(PurePosixPath(n).suffix.lower() for n in paths)
        resources = {
            "catalogs": suffixes[".car"],
            "fonts": sum(suffixes[x] for x in [".ttf", ".otf", ".ttc"]),
            "licenses": sum("Licenses/" in n or "license" in n.lower() or "ThirdPartyNotices" in n for n in paths),
            "icons": sum("appicon" in n.lower() and n.endswith(".png") for n in paths),
            "languages": sorted({p[:-6] for n in paths for p in n.split("/") if p.endswith(".lproj")}),
            "strings": suffixes[".strings"],
            "frameworks": len({p for n in paths for p in n.split("/") if p.endswith(".framework")}),
        }
    variant = package_variant(filename)
    bundle_ids = [b["id"] for b in bundles]
    if variant == "free" and any(i.endswith(".PacketTunnel") for i in bundle_ids):
        raise ValueError("Free package embeds the Packet Tunnel extension")
    if variant == "full" and not any(i.endswith(".PacketTunnel") for i in bundle_ids):
        raise ValueError("Full package is missing the Packet Tunnel extension")
    return {"name": filename, "variant": variant, "bytes": len(payload),
            "sha256": checksum, "bundles": bundles,
            "resources": resources, "sidecarVerified": bool(sidecars),
            "zipBytes": archive_bytes, "zipSha256": outer_hash}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("sha256")
    args = parser.parse_args()
    print(json.dumps(inspect_archive(args.archive.read_bytes(), args.sha256), sort_keys=True))
