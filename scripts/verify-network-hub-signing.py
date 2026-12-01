#!/usr/bin/env python3
"""Verify local, signed LilaShift app bundles on macOS before device testing."""

import argparse
from datetime import datetime, timezone
from fnmatch import fnmatchcase
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile


CAPABILITY = "com.apple.developer.networking.networkextension"
GROUPS = "com.apple.security.application-groups"
KEYCHAIN = "keychain-access-groups"
PACKET_PROVIDER = "packet-tunnel-provider"


def command_plist(*args):
    result = subprocess.run(args, check=True, capture_output=True)
    return plistlib.loads(result.stdout)


def metadata(bundle):
    with (bundle / "Info.plist").open("rb") as file:
        return plistlib.load(file)


def signed_certificate(bundle):
    with tempfile.TemporaryDirectory() as directory:
        prefix = Path(directory) / "certificate"
        subprocess.run(
            ["codesign", "-d", f"--extract-certificates={prefix}", str(bundle)],
            check=True, capture_output=True,
        )
        return prefix.with_name(prefix.name + "0").read_bytes()


def verify_bundle(bundle, require_tunnel):
    if not (bundle / "embedded.mobileprovision").is_file():
        raise ValueError(f"{bundle.name} has no embedded provisioning profile")
    subprocess.run(["codesign", "--verify", "--strict", str(bundle)], check=True, capture_output=True)
    signed = command_plist("codesign", "-d", "--entitlements", "-", "--xml", str(bundle))
    profile = command_plist("security", "cms", "-D", "-i", str(bundle / "embedded.mobileprovision"))
    permitted = profile["Entitlements"]
    expiration = profile["ExpirationDate"]
    if expiration.tzinfo is None:
        expiration = expiration.replace(tzinfo=timezone.utc)
    if expiration <= datetime.now(timezone.utc):
        raise ValueError(f"{bundle.name} profile has expired")
    team = signed["com.apple.developer.team-identifier"]
    if team not in profile["TeamIdentifier"]:
        raise ValueError(f"{bundle.name} profile team differs from the signing team")
    bundle_id = metadata(bundle)["CFBundleIdentifier"]
    application_id = signed["application-identifier"]
    if not application_id.endswith("." + bundle_id) or not fnmatchcase(application_id, permitted["application-identifier"]):
        raise ValueError(f"{bundle.name} Bundle ID is not covered by its profile")
    if require_tunnel and (PACKET_PROVIDER not in signed.get(CAPABILITY, []) or PACKET_PROVIDER not in permitted.get(CAPABILITY, [])):
        raise ValueError(f"{bundle.name} lacks an authorized Packet Tunnel entitlement")
    for entitlement, label in [(GROUPS, "App Group"), (KEYCHAIN, "Keychain Access Group")]:
        configured = signed.get(entitlement, [])
        authorized = permitted.get(entitlement, [])
        if any(not any(fnmatchcase(group, pattern) for pattern in authorized) for group in configured):
            raise ValueError(f"{bundle.name} has a {label} that its profile does not authorize")
    if signed_certificate(bundle) not in profile.get("DeveloperCertificates", []):
        raise ValueError(f"{bundle.name} uses a certificate that its profile does not authorize")
    return team, set(signed.get(GROUPS, []))


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("app", type=Path, help="Path to the signed GestaltX.app bundle")
    app = args.parse_args().app.resolve()
    extension = app / "PlugIns" / "LilaShiftPacketTunnel.appex"
    share = app / "PlugIns" / "GestaltXShare.appex"
    try:
        if metadata(extension)["NSExtension"]["NSExtensionPointIdentifier"] != "com.apple.networkextension.packet-tunnel":
            raise ValueError("The embedded extension has the wrong extension point")
        if not metadata(extension)["CFBundleIdentifier"].startswith(metadata(app)["CFBundleIdentifier"] + "."):
            raise ValueError("The Packet Tunnel Bundle ID must extend the parent app’s Bundle ID")
        app_team, app_groups = verify_bundle(app, require_tunnel=True)
        tunnel_team, _ = verify_bundle(extension, require_tunnel=True)
        share_team, share_groups = verify_bundle(share, require_tunnel=False)
        if len({app_team, tunnel_team, share_team}) != 1:
            raise ValueError("The app and extensions use different signing teams")
        if not app_groups.intersection(share_groups):
            raise ValueError("The app and share extension lack a common signed App Group")
    except (ValueError, OSError, KeyError, subprocess.CalledProcessError, plistlib.InvalidFileException) as error:
        # Never print subprocess output or provisioning profile data.
        message = str(error) if isinstance(error, ValueError) else type(error).__name__
        print(f"Signing verification failed: {message}", file=sys.stderr)
        return 1
    print("Signed bundle IDs, teams, profiles, shared App Group and Packet Tunnel entitlements verified.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
