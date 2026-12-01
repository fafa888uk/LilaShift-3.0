#!/usr/bin/env python3
"""Generate the iOS arm64 proxy dependency inventory and upstream license texts."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
from urllib.parse import quote


ROOT = Path(__file__).resolve().parents[2]
TAGS = "with_gvisor,with_quic,with_utls,with_low_memory,badlinkname,tfogo_checklinkname0"
FORMAT = "{{if .Module}}{{.Module.Path}}|{{.Module.Version}}|{{.Module.Dir}}{{end}}"


def go(*args, ios=False):
    environment = {**os.environ, "GOTOOLCHAIN": "local"}
    if ios:
        environment.update(GOOS="ios", GOARCH="arm64", CGO_ENABLED="1")
    return subprocess.check_output(["go", *args], cwd=ROOT / "NetworkHubTunnelCore", env=environment, text=True)


def license_documents(folder):
    texts = {}
    for path in sorted(folder.iterdir()):
        if path.is_file() and path.name.upper().startswith(("LICENSE", "COPYING", "NOTICE", "PATENTS")):
            texts[path.name] = path.read_bytes()
    if not texts:
        raise SystemExit(f"No upstream license text in {folder.name}")
    return texts


def license_id(content):
    words = " ".join(content.decode("utf-8").lower().split())
    if "mozilla public license, version 2.0" in words[:150]:
        return "MPL-2.0"
    if "apache license" in words and ("version 2.0" in words or "apache.org/licenses/license-2.0" in words):
        return "Apache-2.0"
    if "this is free and unencumbered software released into the public domain" in words:
        return "Unlicense"
    if "permission is hereby granted, free of charge" in words:
        return "MIT"
    if "redistribution and use in source and binary forms" in words:
        return "BSD-3-Clause" if "endorse or promote" in words else "BSD-2-Clause"
    if "any later version" in words and "gnu general public license" in words and "version 3" in words:
        if "no derivative work may use the name" in words:
            return None
        return "GPL-3.0-or-later"
    return None


def main(output):
    output.mkdir(parents=True, exist_ok=True)
    discovered = go("list", "-mod=readonly", "-tags", TAGS, "-deps", "-f", FORMAT, ".", ios=True)
    modules = sorted({tuple(line.split("|")) for line in discovered.splitlines() if "|" in line})
    components = []
    sections = []
    for module, version, directory in modules:
        if not version:
            continue
        documents = license_documents(Path(directory))
        purl = f"pkg:golang/{quote(module, safe='/')}@{quote(version, safe='')}"
        components.append({
            "type": "library", "name": module, "version": version, "purl": purl, "bom-ref": purl,
            "properties": [
                {"name": "lilashift:license-text-sha256:" + name, "value": hashlib.sha256(content).hexdigest()}
                for name, content in documents.items()
            ],
        })
        identified = sorted({
            kind for name, content in documents.items() if name.upper().startswith(("LICENSE", "COPYING"))
            if (kind := license_id(content))
        })
        if identified:
            components[-1]["licenses"] = [{"license": {"id": kind}} for kind in identified]
        elif module == "github.com/sagernet/sing-box":
            components[-1]["licenses"] = [{"license": {"name": "GPL-3.0-or-later with the upstream naming condition"}}]
        changes = Path(directory) / "UPSTREAM.md"
        if changes.is_file():
            components[-1]["pedigree"] = {"notes": changes.read_text(encoding="utf-8")}
        for name, content in documents.items():
            sections.append(f"===== {module} {version} / {name} =====\n" + content.decode("utf-8").rstrip())
    for name, content in license_documents(Path(go("env", "GOROOT").strip())).items():
        sections.append(f"===== Go toolchain / {name} =====\n" + content.decode("utf-8").rstrip())
    (output / "PACKET-FLOW-THIRD-PARTY-LICENSES.txt").write_text("\n\n".join(sections) + "\n", encoding="utf-8")
    (output / "PACKET-FLOW-SBOM.json").write_text(json.dumps({
        "bomFormat": "CycloneDX", "specVersion": "1.6", "version": 1,
        "metadata": {"component": {"type": "application", "name": "LilaShift Packet Flow for iOS arm64", "version": "5.2.0"}},
        "components": components,
    }, indent=2) + "\n", encoding="utf-8")
    print(f"Collected upstream license or notice text for {len(components)} iOS Go dependencies.")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
