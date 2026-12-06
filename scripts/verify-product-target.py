#!/usr/bin/env python3
"""Fail closed if the product could include historical elevation sources."""

import argparse
from pathlib import Path
import re
import subprocess


ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "GestaltX.xcodeproj" / "project.pbxproj"
LEGACY = {"worse_query.h", "worse_query.m", "GXCustomizationAccess.m", "GXLaunchServicesDatabase.m"}
PRODUCT = "3657C2D8303730E800908AE2"
GROUP = "3657C2DB303730E800908AE2"
BLOCK = "F482B1A0FFE244E397BB0A51"


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def check_sources():
    project = PROJECT.read_text(encoding="utf-8")
    block = re.search(rf"(?ms)^\s*{BLOCK}\b[^\n]*\{{(.*?)^\t\t\}};", project)
    group = re.search(rf"(?ms)^\s*{GROUP}\b[^\n]*\{{(.*?)^\t\t\}};", project)
    require(block and group and BLOCK in group[1], "Missing product membership exclusion")
    require(re.search(rf"\btarget = {PRODUCT}\b", block[1]), "Exclusion is not bound to the app target")
    members = re.search(r"membershipExceptions = \((.*?)\);", block[1], re.S)
    excluded = {line.strip().rstrip(",") for line in (members[1] if members else "").splitlines()}
    require(LEGACY <= excluded, "Incomplete historical source exclusion")
    phase = re.search(r'isa = PBXCopyFilesBuildPhase;\s*buildActionMask = \d+;\s*dstPath = "";\s*'
                      r'dstSubfolderSpec = 13;\s*files = \((.*?)\);', project, re.S)
    require(phase and "B52000000000000000000001" in phase[1] and
            "2A78BFEA3F79682B43C6174D" in phase[1], "A required extension is not embedded")
    for folder in ("GestaltX", "Shared", "ShareExtension", "NetworkHubPacketTunnel"):
        for path in (ROOT / folder).rglob("*"):
            if path.suffix not in {".swift", ".h", ".m", ".mm", ".c"} or path.name in excluded:
                continue
            contents = path.read_text(encoding="utf-8-sig")
            # Ignore documentary comments, text strings, and security-audit signatures.
            stripped = re.sub(r'/\*[\s\S]*?\*/|//[^\n]*|"(?:\\.|[^"\\])*"', "", contents)
            require(not re.search(r"\bworse_query\w*\s*\(", stripped), f"Historical grant call: {path.name}")
            require(not re.search(r'^\s*#\s*(?:import|include)\s*[<"]worse_query\.h[>"]', contents, re.M),
                    f"Historical header import: {path.name}")


def check_bundle(app):
    binary = app / "GestaltX"
    require(binary.is_file(), "Missing expected main executable")
    for name in ("GestaltXShare.appex", "LilaShiftPacketTunnel.appex"):
        require((app / "PlugIns" / name).is_dir(), "Missing required embedded extension")
    require(not any(path.name in LEGACY for path in app.rglob("*")), "Historical source embedded in app")
    executables = [binary, app / "PlugIns/GestaltXShare.appex/GestaltXShare",
                   app / "PlugIns/LilaShiftPacketTunnel.appex/LilaShiftPacketTunnel"]
    executables.extend(app.rglob("*.debug.dylib"))
    for executable in executables:
        result = subprocess.run(
            ["xcrun", "nm", str(executable)], check=True, capture_output=True, text=True,
        )
        require(not re.search(r"\b_(?:worse_query\w*|sandbox_extension_consume|sandbox_extension_release)\b", result.stdout),
                "Historical access symbol present in executable")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path)
    args = parser.parse_args()
    check_sources()
    if args.app is not None:
        check_bundle(args.app)
    print("Product isolation checks passed.")
