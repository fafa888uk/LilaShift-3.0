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
