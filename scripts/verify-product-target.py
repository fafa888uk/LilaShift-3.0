#!/usr/bin/env python3
"""Structural checks for the shipped product.

The product deliberately includes the upstream GestaltX device-access
engine (worse_query / GXCustomizationAccess): live reading, writing
and restoring of the system MobileGestalt cache are core product
features, exactly as in 5.4.0 and upstream GestaltX. An earlier
"product isolation" revision excluded those sources from the app
target and failed the build if the engine's symbols were present;
on a real device that left every live-access entry point dead while
the UI could only report access unavailable. That isolation was
removed in Build 55000012 after a controlled comparison (upstream
GestaltX 1.1.1, signed identically, reads the same device fine)
traced the failure to the missing engine.

What remains here is structural: the required extensions must be
embedded, no loose source files may ship inside the bundle, and the
device-access engine must actually be linked into the executable.

``--variant free`` checks the Free package shape (share
extension present, Packet Tunnel extension absent);
``--variant full`` (default) requires both extensions.
"""

import argparse
from pathlib import Path
import re
import subprocess


ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "LilaShift.xcodeproj" / "project.pbxproj"
LEGACY = {"worse_query.h", "worse_query.m", "GXCustomizationAccess.m", "GXLaunchServicesDatabase.m"}


def require(condition, message):
    if not condition:
        raise SystemExit(message)


# Embed App Extensions phase entries: share extension,
# Packet Tunnel extension and widgets extension build files.
SHARE_EMBED = "2A78BFEA3F79682B43C6174D"
TUNNEL_EMBED = "B52000000000000000000001"
WIDGETS_EMBED = "C62000000000000000000019"


def package_variant(name):
    """Free/Full/Aurora variant named by a package filename,
    or None for a plain .app path."""
    match = re.fullmatch(
        r"LilaShift_(Free|Full|Aurora)_\d+\.\d+(?:\.\d+)?_\d+_(?:unsigned|resign)\.ipa",
        Path(name).name)
    return match[1].lower() if match else None


def check_sources(variant="full", project=None):
    # The share extension is embedded for both variants; the
    # tunnel extension is only required to be embedded for
    # Full (Free strips it from the staged copy at packaging
    # time, so its absence from the project must not fail a
    # Free-only check, and its presence must not fail either).
    if project is None:
        project = PROJECT.read_text(encoding="utf-8")
    phase = re.search(r'isa = PBXCopyFilesBuildPhase;\s*buildActionMask = \d+;\s*dstPath = "";\s*'
                      r'dstSubfolderSpec = 13;\s*files = \((.*?)\);', project, re.S)
    require(phase and SHARE_EMBED in phase[1],
            "A required extension is not embedded")
    # The widgets extension (Control Center controls) ships in
    # both variants, like the share extension: Free strips only
    # the tunnel at packaging time.
    require(phase and WIDGETS_EMBED in phase[1],
            "A required extension is not embedded")
    if variant == "full":
        require(TUNNEL_EMBED in phase[1],
                "A required extension is not embedded")


def check_bundle(app, variant="full"):
    binary = app / "GestaltX"
    require(binary.is_file(), "Missing expected main executable")
    require((app / "PlugIns" / "GestaltXShare.appex").is_dir(),
            "Missing required embedded extension")
    require((app / "PlugIns" / "LilaShiftWidgets.appex").is_dir(),
            "Missing required embedded extension")
    tunnel = app / "PlugIns" / "LilaShiftPacketTunnel.appex"
    if variant == "full":
        require(tunnel.is_dir(), "Missing required embedded extension")
    else:
        require(not tunnel.exists(),
                "Free package must not embed the Packet Tunnel extension")
    require(not any(path.name in LEGACY for path in app.rglob("*")), "Loose source file embedded in app")
    # The device-access engine must actually be linked: without it the
    # app cannot read, write or restore on a real device (the failure
    # the old isolation enforced). Fail closed if it goes missing again.
    # Debug products are a launcher stub plus <name>.debug.dylib holding
    # the real code, so scan both; release products carry the symbol in
    # the main executable itself.
    candidates = [binary, app / "GestaltX.debug.dylib"]
    linked = False
    for candidate in candidates:
        if not candidate.is_file():
            continue
        result = subprocess.run(
            ["xcrun", "nm", str(candidate)], check=False, capture_output=True, text=True,
        )
        if result.returncode == 0 and re.search(
                r"(?<![A-Za-z0-9_])_worse_query(?![A-Za-z0-9_])", result.stdout):
            linked = True
            break
    require(linked,
            "Device-access engine (worse_query) is not linked into the executable")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path)
    parser.add_argument("--variant", choices=("free", "full"), default="full")
    args = parser.parse_args()
    check_sources(args.variant)
    if args.app is not None:
        check_bundle(args.app, args.variant)
    print("Product checks passed.")
