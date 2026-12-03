#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Generate synthetic, offline LilaShift workloads in a fresh directory."""
import argparse
import hashlib
import json
import plistlib
import re
import struct
import uuid
import zipfile
import zlib
from pathlib import Path
from urllib.parse import quote

VERSION = 1
SEED = 55000001
DIMENSIONS = ((320, 568), (600, 600), (1080, 1920), (1920, 1080),
              (1200, 2700), (2048, 1536), (3840, 2160), (4096, 3072))
SIZES = (100, 500, 1000, 15000)


def json_file(path, value):
    path.write_bytes((json.dumps(value, ensure_ascii=False, indent=2) + "\n").encode())


def text_file(path, contents):
    path.write_bytes(contents.encode())


def ident(space, index):
    return str(uuid.UUID(int=(SEED << 64) | (space << 32) | index)).upper()


def checksum(data):
    return hashlib.sha256(data).hexdigest()


def png(width, height, index):
    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    shade = (SEED + index * 19) % 256
    palette = bytes((shade + 41 * i + 17 * i * channel) % 256
                    for i in range(8) for channel in range(3))
    rows = [b"\0" + bytes((x // max(1, width // 12) + stripe) % 8 for x in range(width))
            for stripe in range(8)]
    compressor = zlib.compressobj(level=6)
    pixels = b"".join(compressor.compress(rows[y * 16 // height % 8])
                      for y in range(height)) + compressor.flush()
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 3, 0, 0, 0))
            + chunk(b"PLTE", palette) + chunk(b"IDAT", pixels) + chunk(b"IEND", b""))


def wallpapers(root, archives):
    (root / "Wallpapers").mkdir(parents=True)
    if archives:
        (root / "Import").mkdir()
    manifest = []
    for i in range(80):
        width, height = DIMENSIONS[i % len(DIMENSIONS)]
        name = f"Fixture {i + 1:02}"
        folder = root / "Wallpapers" / ident(1, i)
        descriptor = ident(2, i)
        (folder / descriptor).mkdir(parents=True)
        source = folder / descriptor / "Original.png"
        original = png(width, height, i)
        source.write_bytes(original)
        record = {"id": folder.name, "name": name, "installations": [],
                  "descriptors": [{"folder": descriptor, "provider": "collections"}]}
        status = "ready" if i < 64 else "missing" if i < 72 else "corrupt"
        if status != "missing":
            record["preview"] = "Preview.png"
            side = max(width, height)
            (folder / "Preview.png").write_bytes(
                png(max(1, width * 256 // side), max(1, height * 256 // side), i)
                if status == "ready" else b"fixture: not a PNG\n")
        (folder / "Pack.plist").write_bytes(plistlib.dumps(record))
        if archives:
            with zipfile.ZipFile(root / "Import" / f"{name}.zip", "w") as archive:
                entry = zipfile.ZipInfo("descriptors/fixture/Original.png", (2026, 1, 1, 0, 0, 0))
                entry.create_system = 3
                entry.external_attr = 0o100644 << 16
                archive.writestr(entry, original)
        manifest.append({"id": folder.name, "original": source.relative_to(root).as_posix(),
                         "sha256": checksum(original), "width": width, "height": height, "preview": status})
    json_file(root / "manifest.json", manifest)


def node_library(root):
    root.mkdir()
    sizes = []
    for size in SIZES:
        sources = []
        for start in range(0, size, 5000):
            nodes = []
            for i in range(start, min(start + 5000, size)):
                scheme = ("trojan", "socks5", "http")[i % 3]
                host = f"node-{i % 64:02}.fixture.test"
                port = 8000 + i % 8
                name = f"Fixture {i % 25:02}"
                auth = f"dummy-{i}@" if scheme == "trojan" else f"dummy-{i}:fixture@"
                uri = f"{scheme}://{auth}{host}:{port}#{quote(name)}"
                samples = [] if i % 5 == 0 else [
                    {"id": ident(5, i), "date": 800_000_000 + i,
                     **({"failure": "timeout"} if i % 5 == 1 else {"milliseconds": 2 + (i * 17 + SEED) % 300})}
                ]
                nodes.append({"id": ident(3, i), "name": name, "scheme": scheme, "configuration": uri,
                              "host": host, "port": port, "format": "uri", "group": f"Group {i % 12:02}",
                              "favorite": i % 7 == 0, "samples": samples})
            text_file(root / f"nodes-{size}-{start // 5000 + 1}.txt",
                      "\n".join(node["configuration"] for node in nodes) + "\n")
            sources.append({"id": ident(4, start), "name": f"Fixture shard {start // 5000 + 1}",
                            "enabled": True, "quota": {}, "nodes": nodes})
        json_file(root / f"library-{size}.json", {"version": 1, "subscriptions": sources, "events": []})
        sizes.append({"nodes": size, "subscriptions": len(sources), "groups": 12})
    text_file(root / "invalid-nodes.txt", "unknown://fixture.test:443\ntrojan://dummy@fixture.test:0\nnot a URI\n")
    json_file(root / "manifest.json", sizes)


def search_and_logs(root):
    code = Path(__file__).resolve().parents[1] / "GestaltX"
    page_ids = re.findall(r'\bpage\(id: "([^"]+)"', (code / "FeatureCatalog.swift").read_text(encoding="utf-8"))
    capabilities = (code / "Capabilities.swift").read_text(encoding="utf-8")
    capability_block = capabilities.split("static let all: [Self] = [", 1)[1].split("\n    ]", 1)[0]
    preset_code = (code / "PresetCatalog.swift").read_text(encoding="utf-8")
    eligibility = (code / "LilaIntelligence.swift").read_text(encoding="utf-8")
    preset_ids = (re.findall(r'\.init\(id: "([^"]+)"', capability_block)
                  + re.findall(r'static let (?:esim|regionCode|wapi)FeatureID = "([^"]+)"', eligibility)
                  + re.findall(r'\bfeatureID: "([^"]+)"', preset_code))
    registry = (code / "AuroraFeatureRegistry.swift").read_text(encoding="utf-8")
    alias_block = re.search(r"static let aliases:[^=]+=\s*\[(.*?)\n\s*\]", registry, re.DOTALL)
    aliases = re.findall(r'^\s*"([^"]+)": "([^"]+)"', alias_block[1], re.MULTILINE) if alias_block else []
    if len(page_ids) < 45 or len(preset_ids) < 46 or not aliases:
        raise ValueError("Catalog or alias declarations changed; refresh fixture extraction.")
    json_file(root / "search.json", {
        "pages": page_ids, "presets": sorted(set(preset_ids)), "aliases": dict(aliases),
        "coverage": "Swift benchmark adds every live FeatureCatalog and Aurora registry ID",
        "queries": ["", "  ", "壁纸", "WallPaper", "  PAGE.WALLPAPERSTUDIO  ", "Siri",
                    "e\u0301", "网络·中心🔍", "a" * 512, "fixture-no-match-☃"],
        "rapidQueries": ["w", "wa", "wall", "wallp", "wallpaper"],
    })
    kinds = (("info", "readSucceeded"), ("warning", "guardLayoutUnresolved"), ("error", "readFailed"))
    with (root / "structured-logs.jsonl").open("w", encoding="utf-8", newline="\n") as stream:
        for i in range(20000):
            level, kind = kinds[i % 3]
            tag = "malformed input [[[ ☃" if i % 19 == 0 else "duplicate fixture event" if i % 17 == 0 else f"fixture {i % 97}"
            if i % 23 == 0:
                tag += " UniqueDeviceID=00008150-000C0C5A14D2401C serial=AB12CD34EF56"
            record = {"id": ident(6, i), "level": level, "kind": kind,
                      "unixSeconds": 1_800_000_000 + i, "detail": tag}
            stream.write(json.dumps(record, ensure_ascii=False) + "\n")
    json_file(root / "log-filters.json", {"levels": ["info", "warning", "error"], "keyword": "duplicate",
                                         "kind": "readFailed", "unixRange": [1800000000, 1800000099]})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path, help="a new, isolated fixture directory")
    parser.add_argument("--import-archives", action="store_true", help="also create 80 standalone wallpaper import ZIPs")
    args = parser.parse_args()
    try:
        args.output.mkdir(parents=True, exist_ok=False)
    except FileExistsError:
        parser.error("output already exists; choose a new isolated directory")
    wallpapers(args.output / "wallpapers", args.import_archives)
    node_library(args.output / "nodes")
    search_and_logs(args.output)
    files = {path.relative_to(args.output).as_posix(): checksum(path.read_bytes())
             for path in sorted(args.output.rglob("*")) if path.is_file()}
    json_file(args.output / "manifest.json", {"version": VERSION, "seed": SEED, "files": files})
    print(f"Generated fixture v{VERSION}, seed {SEED}: 80 wallpapers, {SIZES} nodes, 20000 logs, {len(files)} files.")


if __name__ == "__main__":
    main()
