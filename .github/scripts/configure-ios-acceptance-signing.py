#!/usr/bin/env python3
"""Prepare ephemeral per-target signing for a reviewed acceptance build."""
import base64
from datetime import datetime, timezone
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import uuid

PROFILES = {
    "com.fafa.lilashift.aurora": "IOS_MAIN_PROVISIONING_PROFILE_BASE64",
    "com.fafa.lilashift.aurora.ShareExtension": "IOS_SHARE_PROVISIONING_PROFILE_BASE64",
    "com.fafa.lilashift.aurora.PacketTunnel": "IOS_PACKET_TUNNEL_PROVISIONING_PROFILE_BASE64",
}
MAIN_BUNDLE = "com.fafa.lilashift.aurora"
MOBILEGESTALT_GROUP = "systemgroup.com.apple.mobilegestaltcache"
GROUPS = "com.apple.security.application-groups"
INPUTS = (*PROFILES.values(), "IOS_CERTIFICATE_P12_BASE64", "IOS_CERTIFICATE_PASSWORD",
          "APPLE_TEAM_ID", "IOS_EXPORT_METHOD")


def fail(message):
    raise SystemExit(message)


def secure_write(path, data):
    path.touch(mode=0o600, exist_ok=False)
    path.write_bytes(data)


def main(temp):
    missing = [key for key in INPUTS if not os.environ.get(key)]
    if missing:
        fail("Unconfigured signing inputs: " + ", ".join(missing))
    team, method = os.environ["APPLE_TEAM_ID"], os.environ["IOS_EXPORT_METHOD"]
    if not re.fullmatch(r"[A-Z0-9]{10}", team):
        fail("Invalid Apple team format")
    if method not in {"debugging", "release-testing"}:
        fail("Choose the device-install export method authorized by the profiles")
    development = method == "debugging"
    identity = "Apple Development" if development else "Apple Distribution"
    secure_write(temp / "identity.p12",
                 base64.b64decode(os.environ["IOS_CERTIFICATE_P12_BASE64"], validate=True))
    profiles = {}
    uuids = {}
    prefixes = set()
    main_entitlements = None
    for bundle, name in PROFILES.items():
        source = temp / (bundle + ".mobileprovision")
        secure_write(source, base64.b64decode(os.environ[name], validate=True))
        profile = plistlib.loads(subprocess.run(
            ["security", "cms", "-D", "-i", str(source)], check=True, capture_output=True,
        ).stdout)
        claims = profile["Entitlements"]
        if bundle.endswith(".PacketTunnel") or bundle == "com.fafa.lilashift.aurora":
            if "packet-tunnel-provider" not in claims.get("com.apple.developer.networking.networkextension", []):
                fail("The profile lacks Packet Tunnel authorization for " + bundle)
        if not bundle.endswith(".PacketTunnel"):
            if "group.com.fafa.lilashift.aurora" not in claims.get(GROUPS, []):
                fail("The profile lacks the Aurora App Group for " + bundle)
        if bundle == MAIN_BUNDLE and MOBILEGESTALT_GROUP not in claims.get(GROUPS, []):
            entitlements = plistlib.loads(Path("LilaShift/GestaltX.entitlements").read_bytes())
            entitlements[GROUPS] = [group for group in entitlements[GROUPS] if group != MOBILEGESTALT_GROUP]
            main_entitlements = temp / "Aurora.entitlements"
            secure_write(main_entitlements, plistlib.dumps(entitlements))
            print("The main profile does not authorize the MobileGestalt system group. File import remains available.")
        app_id = claims["application-identifier"]
        suffix = "." + bundle
        if team not in profile["TeamIdentifier"] or not app_id.endswith(suffix):
            fail("Profile team or application identifier does not match " + bundle)
        if "*" in app_id or app_id[:-len(suffix)] not in profile["ApplicationIdentifierPrefix"]:
            fail("Expected an explicit profile for " + bundle)
        if profile["ExpirationDate"].replace(tzinfo=timezone.utc) <= datetime.now(timezone.utc):
            fail("Expired profile for " + bundle)
        if not profile.get("ProvisionedDevices") or claims.get("get-task-allow", False) != development:
            fail("The selected export method is incompatible with the profile for " + bundle)
        prefixes.add(app_id[:-len(suffix)])
        uuids[bundle] = str(uuid.UUID(profile["UUID"])).upper()
        profiles[bundle] = source
    if len(prefixes) != 1:
        fail("Profiles do not have a common App ID prefix")

    project = Path("LilaShift.xcodeproj/project.pbxproj")
    changed = dict.fromkeys(PROFILES, 0)
    properties = {"CODE_SIGN_STYLE", "CODE_SIGN_IDENTITY", "DEVELOPMENT_TEAM", "PROVISIONING_PROFILE_SPECIFIER"}

    def configure(match):
        opening, fields, closing = match.groups()
        match_id = re.search(r"(?m)^\t{4}PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);$", fields)
        if match_id is None or match_id[1] not in PROFILES:
            return match[0]
        bundle = match_id[1]
        changed[bundle] += 1
        settings = properties
        if bundle == MAIN_BUNDLE and main_entitlements:
            settings = settings | {"CODE_SIGN_ENTITLEMENTS"}
        fields = "".join(l for l in fields.splitlines(keepends=True) if l.strip().split(" =", 1)[0] not in settings)
        if "CODE_SIGN_ENTITLEMENTS" in settings:
            fields += f'\t\t\t\tCODE_SIGN_ENTITLEMENTS = "{main_entitlements}";\n'
        return opening + fields + (
            f'\t\t\t\tCODE_SIGN_STYLE = Manual;\n'
            f'\t\t\t\tDEVELOPMENT_TEAM = {team};\n'
            f'\t\t\t\tCODE_SIGN_IDENTITY = "{identity}";\n'
            f'\t\t\t\tPROVISIONING_PROFILE_SPECIFIER = "{uuids[bundle]}";\n'
        ) + closing

    modified = re.sub(r"(?ms)(^\t{3}buildSettings = \{\n)(.*?)(^\t{3}\};)", configure,
                      project.read_text(encoding="utf-8"))
    if any(count != 2 for count in changed.values()):
        fail("Signing configuration does not match the expected app and two extensions")
    secure_write(temp / "ExportOptions.plist", plistlib.dumps({
        "method": method, "teamID": team, "signingStyle": "manual",
        "signingCertificate": identity, "provisioningProfiles": uuids, "destination": "export",
    }))
    parents = (Path.home() / "Library/MobileDevice/Provisioning Profiles",
               Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles")
    # The runner is ephemeral. Refuse to replace a pre-existing profile.
    paths = [parent / (uuids[bundle] + ".mobileprovision") for parent in parents for bundle in PROFILES]
    if any(path.exists() for path in paths):
        fail("An expected provisioning UUID is already installed on this runner")
    manifest = temp / "installed-profiles.txt"
    with manifest.open("w", encoding="utf-8") as installed:
        for parent in parents:
            parent.mkdir(parents=True, exist_ok=True)
            for bundle in PROFILES:
                path = parent / (uuids[bundle] + ".mobileprovision")
                secure_write(path, profiles[bundle].read_bytes())
                installed.write(str(path) + "\n")
                installed.flush()
    project.write_text(modified, encoding="utf-8")


if __name__ == "__main__":
    try:
        main(Path(sys.argv[1]))
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError, plistlib.InvalidFileException):
        fail("Could not prepare signing. Check credential formats and profiles.")
