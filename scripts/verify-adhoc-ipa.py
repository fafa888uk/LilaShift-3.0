#!/usr/bin/env python3
"""Verify the ad-hoc pre-signed Full Aurora IPA.

The Full variant's primary package since 58000064 is an ad-hoc
signed re-signing carrier (see .github/scripts/package-adhoc-
variant.sh): every bundle is signed with ``codesign -s -`` and the
project's entitlement files embedded, so re-signing tools can
detect the App Groups and mach-lookup exceptions from the existing
signature — the same distribution shape as GestaltX's official
package. This verifier reads the declarations back out of the
actual signatures; it never compares against the entitlement
source files, so a packaging step that silently dropped a
declaration fails here instead of shipping.

Checks (any failure aborts):
- ZIP integrity; exactly one GestaltX.app in Payload, containing
  GestaltXShare.appex, LilaShiftWidgets.appex and
  LilaShiftPacketTunnel.appex;
- every bundle passes ``codesign --verify --strict`` and reports
  ``Signature=adhoc`` with ``TeamIdentifier=not set`` and no
  embedded team-identifier entitlement;
- main app embedded entitlements: both App Groups present, both
  mach-lookup exception names present, networkextension is exactly
  [packet-tunnel-provider], HealthKit enabled;
- share extension groups are exactly the Aurora group; the
  widgets extension groups are exactly the Aurora group too
  (its mach-lookup exceptions are not group-checked here); the
  packet tunnel carries both groups and packet-tunnel-provider;
- bundle identities (Bundle ID, marketing version, build) match
  the requested values; the filename is the resign name for them;
  the only other bundles allowed inside the app are the pinned
  third-party ones in KNOWN_EXTRA_IDS (the SigningEngine package's
  OpenSSL XCFramework and ZIPFoundation's resource bundle), whose
  own versions are not the project's and are not compared;
- with ``--manifest``, the sidecar build manifest agrees:
  project, variant, marketing version, build, optional expected source,
  signature "ad-hoc", packet_tunnel_included true, and the IPA
  file name, size and SHA-256 recorded there match the package.
"""

import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile


BUNDLE = "com.fafa.lilashift.aurora"
SHARE_ID = BUNDLE + ".ShareExtension"
TUNNEL_ID = BUNDLE + ".PacketTunnel"
WIDGETS_ID = BUNDLE + ".Widgets"
AURORA_GROUP = "group." + BUNDLE
MG_GROUP = "systemgroup.com.apple.mobilegestaltcache"
MACH_LOOKUP = {"com.apple.siri.VoiceShortcuts.xpc", "com.apple.siriactionsd.xpc"}
# Bundles that legitimately ride inside GestaltX.app without being
# project bundles: the OpenSSL binary XCFramework linked by the
# SigningEngine package, and the ZIPFoundation package's resource
# bundle. Their identities are pinned exactly — any other extra
# bundle, or one of these disappearing, fails the set check below.
OPENSSL_ID = "com.github.krzyzanowskim.OpenSSL"
ZIPFOUNDATION_RESOURCES_ID = "zipfoundation.ZIPFoundation.resources"
KNOWN_EXTRA_IDS = {OPENSSL_ID, ZIPFOUNDATION_RESOURCES_ID}


def fail(message):
    raise SystemExit(f"verify-adhoc-ipa: {message}")


def codesign_entitlements(bundle):
    result = subprocess.run(
        ["codesign", "-d", "--entitlements", "-", "--xml", str(bundle)],
        capture_output=True)
    if result.returncode != 0:
        fail(f"codesign could not read entitlements from {bundle}")
    try:
        return plistlib.loads(result.stdout)
    except Exception as error:  # noqa: BLE001 - surface as a clean failure
        fail(f"unparsable embedded entitlements in {bundle}: {error}")


def check_bundle(bundle, expected_id):
    verify = subprocess.run(["codesign", "--verify", "--strict", str(bundle)],
                            capture_output=True, text=True)
    if verify.returncode != 0:
        fail(f"codesign --verify --strict failed for {bundle}: {verify.stderr.strip()}")
    detail = subprocess.run(["codesign", "-dvv", str(bundle)],
                            capture_output=True, text=True)
    metadata = detail.stderr + detail.stdout
    if "Signature=adhoc" not in metadata:
        fail(f"{bundle} is not ad-hoc signed")
    if "TeamIdentifier=not set" not in metadata:
        fail(f"{bundle} carries a Team ID; expected an ad-hoc signature")
    entitlements = codesign_entitlements(bundle)
    if entitlements.get("com.apple.developer.team-identifier"):
        fail(f"{bundle} embeds a developer team identifier")
    return entitlements


def verify_manifest_identity(manifest, version, build, expected_source=None):
    if not isinstance(manifest, dict):
        fail("Manifest must be a JSON object")
    expected = {"app": "LilaShift", "variant": "full",
                "marketing_version": version, "build": build}
    for field, value in expected.items():
        if manifest.get(field) != value:
            fail(f"Manifest {field} does not match the expected build")
    source = manifest.get("source_commit")
    if not isinstance(source, str) or not re.fullmatch(r"[0-9a-f]{40}", source):
        fail("Manifest source_commit must be a full Git commit ID")
    if expected_source is not None and source != expected_source:
        fail("Manifest source_commit differs from --source")


def inspect(ipa, version, build, manifest_path=None, expected_source=None):
    if expected_source is not None and manifest_path is None:
        fail("--source requires --manifest")
    if manifest_path is not None:
        try:
            manifest = json.loads(Path(manifest_path).read_text(encoding="utf-8"))
        except (OSError, ValueError) as error:
            fail(f"Could not read manifest: {error}")
        verify_manifest_identity(manifest, version, build, expected_source)
    if shutil.which("codesign") is None:
        fail("codesign is required to verify an ad-hoc signed IPA")
    expected_name = f"LilaShift_Full_{version}_{build}_resign.ipa"
    if ipa.name != expected_name:
        fail(f"Package filename differs: {ipa.name} != {expected_name}")
    with zipfile.ZipFile(ipa) as archive:
        if archive.testzip() is not None:
            fail("IPA ZIP integrity check failed")
        names = set(archive.namelist())
        apps = {p.split("/")[1] for p in names
                if p.startswith("Payload/") and len(p.split("/")) > 2
                and p.split("/")[1].endswith(".app")}
        if apps != {"GestaltX.app"}:
            fail("Expected exactly one GestaltX.app in Payload")
        for required in ("Payload/GestaltX.app/PlugIns/GestaltXShare.appex/Info.plist",
                         "Payload/GestaltX.app/PlugIns/LilaShiftWidgets.appex/Info.plist",
                         "Payload/GestaltX.app/PlugIns/LilaShiftPacketTunnel.appex/Info.plist"):
            if required not in names:
                fail(f"Missing embedded extension: {required}")
        identities = {}
        for path in sorted(n for n in names if n.endswith("/Info.plist")
                           and ("/GestaltX.app/" in n or n.startswith("Payload/GestaltX.app/"))):
            info = plistlib.loads(archive.read(path))
            identities[info.get("CFBundleIdentifier")] = info
    expected_ids = {BUNDLE, SHARE_ID, TUNNEL_ID, WIDGETS_ID}
    if set(identities) != expected_ids | KNOWN_EXTRA_IDS:
        fail(f"Unexpected bundle set: {sorted(identities)}")
    # Version/build are the project's own; the known third-party
    # bundles above carry their own versions and are not compared.
    for bundle_id in sorted(expected_ids):
        info = identities[bundle_id]
        if info.get("CFBundleShortVersionString") != version \
                or str(info.get("CFBundleVersion")) != build:
            fail(f"Packaged version/build does not match project: {bundle_id}")

    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(["ditto", "-x", "-k", str(ipa), tmp], check=True)
        app = Path(tmp) / "Payload" / "GestaltX.app"
        main_ent = check_bundle(app, BUNDLE)
        share_ent = check_bundle(app / "PlugIns" / "GestaltXShare.appex", SHARE_ID)
        widgets_ent = check_bundle(app / "PlugIns" / "LilaShiftWidgets.appex", WIDGETS_ID)
        tunnel_ent = check_bundle(app / "PlugIns" / "LilaShiftPacketTunnel.appex", TUNNEL_ID)

    groups = set(main_ent.get("com.apple.security.application-groups", []))
    if not {AURORA_GROUP, MG_GROUP} <= groups:
        fail(f"Main app App Groups incomplete in the embedded signature: {sorted(groups)}")
    lookup = set(main_ent.get("com.apple.security.exception.mach-lookup.global-name", []))
    if not MACH_LOOKUP <= lookup:
        fail(f"Main app mach-lookup exceptions incomplete: {sorted(lookup)}")
    if main_ent.get("com.apple.developer.networking.networkextension") != ["packet-tunnel-provider"]:
        fail("Main app networkextension is not exactly [packet-tunnel-provider]")
    if main_ent.get("com.apple.developer.healthkit") is not True:
        fail("Main app HealthKit entitlement is not enabled")
    if share_ent.get("com.apple.security.application-groups") != [AURORA_GROUP]:
        fail("Share extension groups are not exactly the Aurora group")
    if widgets_ent.get("com.apple.security.application-groups") != [AURORA_GROUP]:
        fail("Widgets extension groups are not exactly the Aurora group")
    tunnel_groups = set(tunnel_ent.get("com.apple.security.application-groups", []))
    if not {AURORA_GROUP, MG_GROUP} <= tunnel_groups:
        fail(f"Packet tunnel App Groups incomplete: {sorted(tunnel_groups)}")
    if tunnel_ent.get("com.apple.developer.networking.networkextension") != ["packet-tunnel-provider"]:
        fail("Packet tunnel networkextension is not [packet-tunnel-provider]")

    with ipa.open("rb") as package:
        hasher = hashlib.sha256()
        for chunk in iter(lambda: package.read(1024 * 1024), b""):
            hasher.update(chunk)
        digest = hasher.hexdigest()
    if manifest_path is not None:
        if manifest.get("signature") != "ad-hoc":
            fail("Manifest signature is not \"ad-hoc\"")
        if manifest.get("packet_tunnel_included") is not True:
            fail("Manifest packet_tunnel_included is not true")
        recorded = manifest.get("ipa", {})
        if (not isinstance(recorded, dict) or recorded.get("file") != ipa.name
                or recorded.get("size_bytes") != ipa.stat().st_size
                or recorded.get("sha256") != digest):
            fail("Manifest IPA record does not match the package")
    print(f"Verified ad-hoc Full IPA {ipa.name}; SHA-256 {digest}")
    return digest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--source", default=None,
                        help="expected source commit ID; requires --manifest")
    parser.add_argument("--manifest", type=Path, default=None)
    args = parser.parse_args()
    inspect(args.ipa, args.version, args.build, args.manifest, args.source)


if __name__ == "__main__":
    main()
