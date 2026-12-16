#!/usr/bin/env python3
"""Verify signed LilaShift app bundles or IPA files on macOS before device testing.

``--variant free`` verifies the Free package (share
extension only, no Packet Tunnel extension and no signed
packet-tunnel entitlement on the main app); ``--variant
full`` (default) keeps the complete-package checks.
``--share-only`` remains as a legacy alias for free.
"""

import argparse
from contextlib import ExitStack
from datetime import datetime, timezone
from fnmatch import fnmatchcase
import hashlib
import json
from pathlib import Path, PurePosixPath
import plistlib
import re
import stat
import subprocess
import sys
import tempfile
import zipfile


CAPABILITY = "com.apple.developer.networking.networkextension"
GROUPS = "com.apple.security.application-groups"
KEYCHAIN = "keychain-access-groups"
PACKET_PROVIDER = "packet-tunnel-provider"
AURORA_ID = "com.fafa.lilashift.aurora"


def verify_digest(ipa, expected):
    if not re.fullmatch(r"[0-9a-fA-F]{64}", expected):
        raise ValueError("Expected SHA-256 must be a 64-character hex value")
    with ipa.open("rb") as file:
        actual = hashlib.file_digest(file, "sha256").hexdigest()
    if actual != expected.lower():
        raise ValueError("IPA SHA-256 does not match the supplied release digest")


def verify_archive(ipa):
    with zipfile.ZipFile(ipa) as archive:
        paths = set()
        for entry in archive.infolist():
            path = PurePosixPath(entry.filename)
            if not path.parts or path.is_absolute() or ".." in path.parts or "\\" in entry.filename:
                raise ValueError("Unsafe IPA entry")
            key = str(path).casefold()
            if key in paths:
                raise ValueError("Duplicate IPA entry")
            paths.add(key)
            mode = stat.S_IFMT(entry.external_attr >> 16)
            if mode not in (0, stat.S_IFDIR, stat.S_IFREG):
                raise ValueError("Unexpected link or special file in IPA")
        if archive.testzip() is not None:
            raise ValueError("IPA integrity failure")


def app_bundle(path, stack):
    if path.is_dir() and path.suffix.lower() == ".app":
        return path
    if path.suffix.lower() != ".ipa":
        raise ValueError("Expected an IPA archive or .app bundle")
    verify_archive(path)
    directory = Path(stack.enter_context(tempfile.TemporaryDirectory(prefix="aurora-signing-")))
    subprocess.run(["ditto", "-x", "-k", str(path), str(directory)], check=True, capture_output=True)
    payload = directory / "Payload"
    apps = [bundle for bundle in payload.glob("*.app") if bundle.is_dir() and not bundle.is_symlink()]
    if len(apps) != 1:
        raise ValueError("Expected exactly one application in the IPA Payload")
    return apps[0]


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


def inspect_bundle(bundle, require_tunnel, *, allow_expired=False):
    if not (bundle / "embedded.mobileprovision").is_file():
        raise ValueError(f"{bundle.name} has no embedded provisioning profile")
    subprocess.run(["codesign", "--verify", "--strict", str(bundle)], check=True, capture_output=True)
    signed = command_plist("codesign", "-d", "--entitlements", "-", "--xml", str(bundle))
    profile = command_plist("security", "cms", "-D", "-i", str(bundle / "embedded.mobileprovision"))
    permitted = profile["Entitlements"]
    expiration = profile["ExpirationDate"]
    if expiration.tzinfo is None:
        expiration = expiration.replace(tzinfo=timezone.utc)
    if not allow_expired and expiration <= datetime.now(timezone.utc):
        raise ValueError(f"{bundle.name} profile has expired")
    team = signed["com.apple.developer.team-identifier"]
    if team not in profile["TeamIdentifier"]:
        raise ValueError(f"{bundle.name} profile team differs from the signing team")
    info = metadata(bundle)
    bundle_id = info["CFBundleIdentifier"]
    application_id = signed["application-identifier"]
    suffix = "." + bundle_id
    if not application_id.endswith(suffix) or not fnmatchcase(application_id, permitted["application-identifier"]):
        raise ValueError(f"{bundle.name} Bundle ID is not covered by its profile")
    prefixes = profile.get("ApplicationIdentifierPrefix")
    if prefixes is not None and application_id[:-len(suffix)] not in prefixes:
        raise ValueError(f"{bundle.name} App ID prefix is not covered by its profile")
    if require_tunnel and (PACKET_PROVIDER not in signed.get(CAPABILITY, []) or PACKET_PROVIDER not in permitted.get(CAPABILITY, [])):
        raise ValueError(f"{bundle.name} lacks an authorized Packet Tunnel entitlement")
    for entitlement, label in [(GROUPS, "App Group"), (KEYCHAIN, "Keychain Access Group")]:
        configured = signed.get(entitlement, [])
        authorized = permitted.get(entitlement, [])
        if any(not any(fnmatchcase(group, pattern) for pattern in authorized) for group in configured):
            raise ValueError(f"{bundle.name} has a {label} that its profile does not authorize")
    if signed_certificate(bundle) not in profile.get("DeveloperCertificates", []):
        raise ValueError(f"{bundle.name} uses a certificate that its profile does not authorize")
    return {
        "bundle_id": bundle_id,
        "team": team,
        "application_id": application_id,
        "app_groups": set(signed.get(GROUPS, [])),
        "keychain_groups": set(signed.get(KEYCHAIN, [])),
        "default_keychain_group": next(iter(signed.get(KEYCHAIN, [])), application_id),
        "build": info.get("CFBundleVersion"),
        "version": info.get("CFBundleShortVersionString"),
        "extension_point": info.get("NSExtension", {}).get("NSExtensionPointIdentifier"),
        "signing_report": {
            "entitlements": signed,
            "teamIdentifier": profile["TeamIdentifier"],
            "appIdPrefix": profile.get("ApplicationIdentifierPrefix", []),
            "profileExpires": expiration.isoformat(),
        },
    }


def verify_bundle(bundle, require_tunnel):
    identity = inspect_bundle(bundle, require_tunnel)
    return identity["team"], identity["app_groups"]


def inspect_installation(app, require_packet, *, allow_expired=False, variant=None):
    if variant is None:
        variant = "full" if require_packet else "free"
    root = inspect_bundle(app, require_tunnel=require_packet, allow_expired=allow_expired)
    plugins = app / "PlugIns"
    extensions = {}
    for bundle in sorted(plugins.glob("*.appex")):
        if bundle.is_symlink() or not bundle.is_dir():
            raise ValueError("An embedded extension is not a regular bundle directory")
        point = metadata(bundle).get("NSExtension", {}).get("NSExtensionPointIdentifier")
        is_packet = point == "com.apple.networkextension.packet-tunnel"
        info = inspect_bundle(bundle, require_tunnel=is_packet, allow_expired=allow_expired)
        if (not info["bundle_id"].startswith(root["bundle_id"] + ".")
                or info["bundle_id"] in extensions):
            raise ValueError("An embedded extension has an unrelated or duplicate Bundle ID")
        if info["team"] != root["team"]:
            raise ValueError("The app and extensions use different signing teams")
        if (not root["version"] or not root["build"]
                or (info["version"], info["build"]) != (root["version"], root["build"])):
            raise ValueError("An extension does not match its app version and build")
        extensions[info["bundle_id"]] = info

    shares = [i for i in extensions.values() if i["extension_point"] == "com.apple.share-services"]
    if len(shares) != 1:
        raise ValueError("The installation needs exactly one share extension")
    # Full keeps the shared-group contract. Free signs with
    # the group only when the profile grants it, so a missing
    # common group is reported by the capability check, not
    # a packaging failure here.
    if variant == "full" and not shares[0]["app_groups"].intersection(root["app_groups"]):
        raise ValueError("The installation needs one share extension with a common signed App Group")
    packets = [i for i in extensions.values() if i["extension_point"] == "com.apple.networkextension.packet-tunnel"]
    if variant == "full" and len(packets) != 1:
        raise ValueError("The candidate needs exactly one provisioned Packet Tunnel extension")
    if variant == "free" and packets:
        raise ValueError("The Free package must not contain a Packet Tunnel extension")
    if variant == "free":
        signed = root["signing_report"]["entitlements"]
        if PACKET_PROVIDER in signed.get(CAPABILITY, []):
            raise ValueError(
                "The Free package must not carry a signed packet-tunnel entitlement")
    return root, extensions


def compare_installation_identity(previous, candidate):
    previous_root, previous_extensions = previous
    root, extensions = candidate
    fields = {
        "bundle_id": "Bundle ID",
        "team": "signing team",
        "application_id": "application-identifier",
        "app_groups": "App Groups",
        "keychain_groups": "Keychain Access Groups",
        "default_keychain_group": "default Keychain Access Group",
        "extension_point": "extension point",
    }
    def compare(before, after, role):
        for field, label in fields.items():
            if before[field] != after[field]:
                raise ValueError(f"{role}: {label} changed")

    compare(previous_root, root, "Main app")
    for identity, before in previous_extensions.items():
        if identity not in extensions:
            raise ValueError("An extension present in the installed baseline is missing")
        compare(before, extensions[identity], "Embedded extension")
    builds = [str(i["build"] or "") for i in (previous_root, root)]
    if not all(b.isascii() and b.isdecimal() and len(b) <= 12 for b in builds):
        raise ValueError("Expected numeric release build numbers on both apps")
    if int(builds[1]) <= int(builds[0]):
        raise ValueError("The candidate build number must exceed the baseline")


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("app", type=Path, help="Path to the signed IPA or app bundle")
    args.add_argument("--upgrade-from", type=Path,
                      help="Compare against an existing signed IPA or app bundle")
    args.add_argument("--share-only", action="store_true",
                      help="Legacy alias for --variant free")
    args.add_argument("--variant", choices=("free", "full"),
                      help="Package variant to verify (default: full)")
    args.add_argument("--aurora", action="store_true",
                      help="Require the source Aurora identities and App Group")
    args.add_argument("--sha256", help="Verify an IPA against the previously recorded release digest")
    args.add_argument("--version", help="Require the supplied marketing version")
    args.add_argument("--build", help="Require the supplied Build number")
    args.add_argument("--team", help="Require the supplied signing Team ID")
    args.add_argument("--product-isolation", action="store_true",
                      help="Check the Aurora product and its embedded executables against the current source")
    args.add_argument("--report", type=Path, help="Write the signed entitlements and profile metadata to JSON")
    options = args.parse_args()
    try:
        with ExitStack() as stack:
            if options.sha256:
                verify_digest(options.app, options.sha256)
            app = app_bundle(options.app.resolve(), stack)
            if options.app.suffix.lower() == ".ipa":
                subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)],
                               check=True, capture_output=True)
            if options.product_isolation:
                checker = Path(__file__).with_name("verify-product-target.py")
                subprocess.run([sys.executable, str(checker), "--app", str(app)], check=True, capture_output=True)
            variant = options.variant or ("free" if options.share_only else "full")
            if options.share_only and options.variant == "full":
                raise ValueError("--share-only and --variant full disagree")
            candidate = inspect_installation(
                app, require_packet=variant == "full", variant=variant)
            if options.upgrade_from is not None:
                previous = inspect_installation(app_bundle(options.upgrade_from.resolve(), stack),
                                                require_packet=False, allow_expired=True)
                compare_installation_identity(previous, candidate)
        root, extensions = candidate
        for field, expected_value in (("version", options.version), ("build", options.build), ("team", options.team)):
            if expected_value is not None and root[field] != expected_value:
                raise ValueError(f"Signed app {field} differs from the expected value")
        expected = {root["bundle_id"] + ".ShareExtension": "com.apple.share-services"}
        if variant == "full":
            expected[root["bundle_id"] + ".PacketTunnel"] = "com.apple.networkextension.packet-tunnel"
        actual = {bundle: info["extension_point"] for bundle, info in extensions.items()}
        if actual != expected:
            raise ValueError("The signature report has unexpected embedded extension identities")
        if options.aurora:
            if root["bundle_id"] != AURORA_ID:
                raise ValueError("Expected the Aurora main Bundle ID")
            if variant == "full":
                share = extensions[AURORA_ID + ".ShareExtension"]
                if any("group." + AURORA_ID not in bundle["app_groups"] for bundle in (root, share)):
                    raise ValueError("The app and share extension must retain the Aurora App Group")
        if options.report is not None:
            report = {part["bundle_id"]: part["signing_report"] for part in [root, *extensions.values()]}
            options.report.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    except (ValueError, OSError, KeyError, subprocess.CalledProcessError, plistlib.InvalidFileException,
            zipfile.BadZipFile) as error:
        # Never print subprocess output or provisioning profile data.
        message = str(error) if isinstance(error, ValueError) else type(error).__name__
        print(f"Signing verification failed: {message}", file=sys.stderr)
        return 1
    print("Signed bundle IDs, teams, profiles and shared App Group verified.")
    if options.upgrade_from is not None:
        print("Read-only upgrade identity comparison passed. Device installation remains unverified.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
