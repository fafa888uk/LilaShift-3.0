#!/usr/bin/env python3
"""Verify the Aurora device IPA and its artifact metadata without signing it.

Two package variants share one source tree: Free embeds the
share extension only and must not contain the Packet Tunnel
extension; Full embeds both. ``--variant`` selects the exact
component set and signing requirements; the default stays
Full so existing callers keep the strict complete-package
check. Filenames are LilaShift_Free_<version>_<build>_unsigned.ipa
and LilaShift_Full_<version>_<build>_unsigned.ipa, with the
legacy LilaShift_Aurora_ name still accepted for Full.
"""

import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import plistlib
import stat
import zipfile


ROOT = Path(__file__).resolve().parents[1]
APP = "Payload/GestaltX.app"
BUNDLE = "com.fafa.lilashift.aurora"
SHARE = ("GestaltXShare.appex", BUNDLE + ".ShareExtension", "com.apple.share-services")
TUNNEL = ("LilaShiftPacketTunnel.appex", BUNDLE + ".PacketTunnel",
          "com.apple.networkextension.packet-tunnel")
VARIANTS = {
    "free": {
        "plugins": {SHARE[0]: SHARE[1:]},
        "entitlements": {
            BUNDLE: "GestaltX/GestaltXFree.entitlements",
            BUNDLE + ".ShareExtension": "ShareExtension/GestaltXShare.entitlements",
        },
        "names": ("LilaShift_Free_{version}_{build}_unsigned.ipa",),
    },
    "full": {
        "plugins": {SHARE[0]: SHARE[1:], TUNNEL[0]: TUNNEL[1:]},
        "entitlements": {
            BUNDLE: "GestaltX/GestaltX.entitlements",
            BUNDLE + ".ShareExtension": "ShareExtension/GestaltXShare.entitlements",
            BUNDLE + ".PacketTunnel": "NetworkHubPacketTunnel/PacketTunnel.entitlements",
        },
        "names": ("LilaShift_Full_{version}_{build}_unsigned.ipa",
                  "LilaShift_Aurora_{version}_{build}_unsigned.ipa"),
    },
}
# Backwards-compatible aliases for the complete package.
PLUGINS = VARIANTS["full"]["plugins"]
ENTITLEMENT_FILES = VARIANTS["full"]["entitlements"]


def inspect(ipa, version, build, source, variant="full"):
    spec = VARIANTS[variant]
    expected_names = {name.format(version=version, build=build) for name in spec["names"]}
    if ipa.name not in expected_names:
        raise ValueError("Package filename, variant and requested build differ")
    with zipfile.ZipFile(ipa) as archive:
        names = set()
        folded = set()
        for item in archive.infolist():
            path = PurePosixPath(item.filename)
            mode = stat.S_IFMT(item.external_attr >> 16)
            if (not path.parts or path.parts[0] != "Payload" or ".." in path.parts
                    or "\\" in item.filename or mode not in (0, stat.S_IFDIR, stat.S_IFREG)):
                raise ValueError(f"Invalid IPA entry: {item.filename}")
            key = str(path)
            if key.casefold() in folded:
                raise ValueError(f"Duplicate IPA entry: {key}")
            folded.add(key.casefold())
            names.add(key)
            if "_CodeSignature" in path.parts or path.name == "embedded.mobileprovision":
                raise ValueError(f"Signing material remains in the unsigned IPA: {key}")
        if archive.testzip() is not None:
            raise ValueError("IPA ZIP integrity check failed")

        apps = {p.split("/")[1] for p in names if p.startswith("Payload/") and len(p.split("/")) > 1}
        if apps != {"GestaltX.app"}:
            raise ValueError("Expected exactly one app in Payload")
        prefix = f"{APP}/PlugIns/"
        plugins = {p.removeprefix(prefix).split("/")[0] for p in names if p.startswith(prefix)}
        if plugins != spec["plugins"].keys():
            if variant == "free":
                raise ValueError(
                    "The Free IPA must contain exactly the Share extension "
                    "and no Packet Tunnel extension")
            raise ValueError("The IPA must contain the Aurora Share and Packet Tunnel extensions")

        def read_bundle(path, bundle_id, extension_point=None):
            info = plistlib.loads(archive.read(f"{path}/Info.plist"))
            if (info["CFBundleIdentifier"], info["CFBundleShortVersionString"], str(info["CFBundleVersion"])) != (
                    bundle_id, version, build):
                raise ValueError(f"Unexpected release identity: {path}")
            if info.get("CFBundleSupportedPlatforms") != ["iPhoneOS"]:
                raise ValueError(f"Expected an iPhoneOS bundle: {path}")
            executable = info["CFBundleExecutable"]
            if f"{path}/{executable}" not in names:
                raise ValueError(f"Missing bundle executable: {path}")
            if extension_point and info.get("NSExtension", {}).get("NSExtensionPointIdentifier") != extension_point:
                raise ValueError(f"Incorrect extension type: {path}")
            return {"path": path, "bundleID": bundle_id, "executable": executable}

        app = read_bundle(APP, BUNDLE)
        extensions = [read_bundle(prefix + name, *identity)
                      for name, identity in spec["plugins"].items()]
        frameworks = sorted(p for p in names if p.endswith(".framework"))

    with ipa.open("rb") as contents:
        digest = hashlib.file_digest(contents, "sha256").hexdigest()
    return {
        "variant": variant,
        "sourceCommit": source,
        "version": version,
        "build": build,
        "bundleID": BUNDLE,
        "signature": "unsigned",
        "installableWithoutSigning": False,
        "app": app,
        "extensions": extensions,
        "frameworks": frameworks,
        "sha256": digest,
        "file": ipa.name,
        "sizeBytes": ipa.stat().st_size,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--source", required=True)
    parser.add_argument("--xcode", help="Write metadata for this verified toolchain")
    parser.add_argument("--variant", choices=sorted(VARIANTS), default="full",
                        help="Package variant to verify (default: full)")
    args = parser.parse_args()
    try:
        result = inspect(args.ipa, args.version, args.build, args.source, args.variant)
        checksum = f"{result['sha256']}  {args.ipa.name}\n"
        manifest = args.ipa.with_name("build-manifest.json")
        sums = args.ipa.with_name("SHA256SUMS")
        if args.xcode:
            requirements = {bundle: plistlib.loads((ROOT / path).read_bytes())
                            for bundle, path in VARIANTS[args.variant]["entitlements"].items()}
            if args.variant == "free":
                for bundle, values in requirements.items():
                    if "com.apple.developer.networking.networkextension" in values:
                        raise ValueError(
                            f"Free signing requirements for {bundle} must not "
                            "request a Network Extension")
            groups = requirements[BUNDLE]["com.apple.security.application-groups"]
            groups.remove("systemgroup.com.apple.mobilegestaltcache")
            result.update({
                "xcode": args.xcode,
                "signingRequirements": requirements,
                "optionalSystemGroupRequiresEffectiveAuthorization": "systemgroup.com.apple.mobilegestaltcache",
            })
            manifest.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
            sums.write_text(checksum, encoding="utf-8")
        else:
            published = json.loads(manifest.read_text(encoding="utf-8"))
            if any(published.get(key) != value for key, value in result.items()) or sums.read_text() != checksum:
                raise ValueError("IPA metadata or SHA-256 differs from the artifact record")
    except (KeyError, ValueError, OSError, zipfile.BadZipFile, plistlib.InvalidFileException) as error:
        parser.exit(1, f"{error}\n")
    print(checksum, end="")
