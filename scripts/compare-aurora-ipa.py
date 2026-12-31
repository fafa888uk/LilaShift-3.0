#!/usr/bin/env python3
"""Compare the unsigned candidate with the published 5.5.1 and 5.6.0 binaries without executing either."""
import hashlib
import json
import plistlib
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

BASE = "dc62d903f441f506d7dc949130f4c9354e142d07b5dbdcff5a5ff81ab5e191ac"
BASE_560 = "20164a1fba9a65f04a67f9f386b23708f3b09e10af2e160166c8cbd7b27d0386"
ENTITLEMENTS = {
    "LilaShift/GestaltX.entitlements": "c16695c7f2c27c7211244b5223b505c8fddc131f",
    "NetworkHubPacketTunnel/PacketTunnel.entitlements": "ca0edd87d21d6fa2c5d8e5c3fb6d0229ae0927a0",
    "ShareExtension/GestaltXShare.entitlements": "eac7d73f55bee0ebffe2e324168a0682112266e3"
}
APP = "Payload/GestaltX.app"
BUNDLES = [APP, APP + "/PlugIns/GestaltXShare.appex", APP + "/PlugIns/LilaShiftPacketTunnel.appex"]


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check(reference, candidate, version="5.5.1"):
    expected = {"5.5.1": BASE, "5.6.0": BASE_560}[version]
    require(hashlib.sha256(reference.read_bytes()).hexdigest() == expected, f"Unexpected {version} reference")
    result = {"baselineVersion": version, "baselineSHA256": expected, "entitlementSources": {}, "bundles": []}
    for file, known in ENTITLEMENTS.items():
        sha = subprocess.check_output(["git", "hash-object", file], text=True).strip()
        require(sha == known, f"Signing requirements differ from 5.5.1 in {file}")
        result["entitlementSources"][file] = sha
    with zipfile.ZipFile(reference) as base, zipfile.ZipFile(candidate) as ipa, tempfile.TemporaryDirectory() as temp:
        for folder in BUNDLES:
            old = plistlib.loads(base.read(folder + "/Info.plist"))
            new = plistlib.loads(ipa.read(folder + "/Info.plist"))
            for key in ("CFBundleIdentifier", "CFBundleExecutable", "MinimumOSVersion", "CFBundleDisplayName"):
                require(new.get(key) == old.get(key), f"{folder} differs in {key}")
            name = folder + "/" + new["CFBundleExecutable"]
            binary = ipa.read(name)
            previous = base.read(name)
            file = Path(temp) / "executable"
            file.write_bytes(binary)
            arch = subprocess.check_output(["xcrun", "lipo", "-archs", str(file)], text=True).split()
            require("arm64" in arch, f"{folder} missing arm64")
            commands = subprocess.check_output(["xcrun", "otool", "-l", str(file)], text=True)
            require("LC_CODE_SIGNATURE" not in commands, f"{folder} still signed")
            report = {"id": new["CFBundleIdentifier"], "architectures": arch, "unsigned": True,
                      "minimumOS": new.get("MinimumOSVersion"), "displayName": new.get("CFBundleDisplayName"),
                      "version": new["CFBundleShortVersionString"], "build": new["CFBundleVersion"]}
            if folder == APP:
                require(new.get("MinimumOSVersion") == "26.0", "Unexpected deployment target")
                require(new.get("LilaReleaseType") == "Validation Build", "Candidate type missing")
                report["type"] = new["LilaReleaseType"]
                modules = ["GestaltManager", "NetworkHubModel", "RestoreEngine", "OTAUpdateCenter",
                           "DVTLocationViewModel", "_worse_query"]
                evidence = [key for key in modules if key.encode() in previous]
                require(all(key.encode() in binary for key in evidence), f"Missing product markers from {version}")
                report["baselineMarkers"] = evidence
            result["bundles"].append(report)
        required = {n for n in base.namelist() if n.endswith(("/Assets.car", ".strings", ".stringsdict",
                                                             ".framework/Info.plist", ".dylib"))}
        require(APP + "/Assets.car" in required, "No baseline asset catalog")
        missing = sorted(required - set(ipa.namelist()))
        require(not missing, f"Missing resources or frameworks: {missing}")
        result["comparedResources"] = len(required)
    result["sha256"] = hashlib.sha256(candidate.read_bytes()).hexdigest()
    result["size"] = candidate.stat().st_size
    print(json.dumps(result, ensure_ascii=False, sort_keys=True))


if __name__ == "__main__":
    check(Path(sys.argv[1]), Path(sys.argv[2]), *sys.argv[3:])
