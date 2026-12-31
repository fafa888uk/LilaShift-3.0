#!/usr/bin/env bash
# Build LilaShift and package an ad-hoc signed IPA with the entitlements of the
# app and its share extension embedded. Re-signing tools such as AltStore and
# SideStore read the entitlements from the existing signature to decide which
# App Groups to register, so an unsigned IPA ends up without an App Group.
#
# Usage: .github/scripts/build-ipa.sh [output-dir]   (default: build/ipa)
#
# Set BUILD_DATE (YYYY-MM-DD) to write it to GestaltX/BuildDate.txt, which the
# About page shows. Every package includes a SHA-256 checksum and a manifest
# recording its actual source commit, dependencies, toolchain and bundle versions.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
out="$(mkdir -p "${1:-$root/build/ipa}" && cd "${1:-$root/build/ipa}" && pwd)"
cd "$root"
# This ad-hoc package is the Free variant (main app + share
# extension). The Network Hub packet tunnel is NOT part of it: an
# NE provider only activates from a build signed with matching Apple
# development profiles (see .github/scripts/build-network-hub-tunnel.sh).
# The staged app copy below has the embedded tunnel extension removed,
# and the package verification asserts its absence — shipping an
# ad-hoc-signed tunnel would produce an extension that can never run.

# Every target must share one marketing version and build number.
version="$(sed -n 's/^[[:space:]]*MARKETING_VERSION = \(.*\);/\1/p' GestaltX.xcodeproj/project.pbxproj | sort -u)"
if [[ -z "$version" || "$(wc -l <<< "$version")" -ne 1 ]]; then
  echo "Error: expected one MARKETING_VERSION, found: ${version:-none}" >&2
  exit 1
fi
build="$(sed -n 's/^[[:space:]]*CURRENT_PROJECT_VERSION = \(.*\);/\1/p' GestaltX.xcodeproj/project.pbxproj | sort -u)"
if [[ -z "$build" || "$(wc -l <<< "$build")" -ne 1 ]]; then
  echo "Error: expected one CURRENT_PROJECT_VERSION, found: ${build:-none}" >&2
  exit 1
fi
source_commit="$(git rev-parse HEAD)"
main_id="$(sed -n 's/^[[:space:]]*PRODUCT_BUNDLE_IDENTIFIER = \([^;]*\);/\1/p' GestaltX.xcodeproj/project.pbxproj | sort -u | grep -E '^(com\.huami\.gestultx|com\.fafa\.lilashift\.aurora)$')"
if [[ "$main_id" == "com.fafa.lilashift.aurora" ]]; then
  python3 scripts/verify-product-target.py
fi
echo "==> Building $main_id $version ($build) from $source_commit"

if [[ -n "${BUILD_DATE:-}" ]]; then
  printf '%s' "$BUILD_DATE" > GestaltX/BuildDate.txt
fi

# Locale JSON files must be compiled into the catalog used by both targets.
if [[ -f scripts/generate_localization.py ]]; then
  python3 scripts/generate_localization.py
fi

bash .github/scripts/resolve-packages.sh

# Building the app target also builds the embedded share extension
xcodebuild -quiet \
  -project GestaltX.xcodeproj \
  -target GestaltX \
  -configuration Release \
  -sdk iphoneos \
  -disableAutomaticPackageResolution \
  SYMROOT="$root/build" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  DEVELOPMENT_TEAM="" \
  build

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/Payload" "$out"
cp -R "$root/build/Release-iphoneos/GestaltX.app" "$stage/Payload/"
app="$stage/Payload/GestaltX.app"
appex="$app/PlugIns/GestaltXShare.appex"

if [[ "$main_id" == "com.fafa.lilashift.aurora" ]]; then
  python3 scripts/verify-product-target.py --app "$app"
  test -d "$appex"
fi

if [[ -d "$app/PlugIns/LilaShiftPacketTunnel.appex" ]]; then
  rm -rf "$app/PlugIns/LilaShiftPacketTunnel.appex"
  echo "==> Excluded LilaShiftPacketTunnel.appex from the ad-hoc package (requires a profile-signed build)"
fi

echo "==> Signing with entitlements"
# Sign nested code from the inside out: frameworks and dylibs, then the
# extension, then the app
while IFS= read -r -d '' item; do
  codesign -f -s - "$item"
done < <(find "$app" -depth \( -name '*.framework' -o -name '*.dylib' \) -print0)

# Older versions have no share extension
bundles=()
if [[ -d "$appex" ]]; then
  codesign -f -s - --entitlements ShareExtension/GestaltXShare.entitlements "$appex"
  bundles+=("$appex")
fi
widgets="$app/PlugIns/LilaShiftWidgets.appex"
if [[ -d "$widgets" ]]; then
  codesign -f -s - --entitlements LilaShiftWidgets/LilaShiftWidgets.entitlements "$widgets"
  bundles+=("$widgets")
fi
app_entitlements=GestaltX/GestaltX.entitlements
if [[ "$main_id" == "com.fafa.lilashift.aurora" ]]; then
  # Free variant entitlements: App Groups only, no Network
  # Extension request. Kept as a source file so the unsigned
  # verifier and this script agree byte for byte.
  app_entitlements=GestaltX/GestaltXFree.entitlements
fi
codesign -f -s - --entitlements "$app_entitlements" "$app"
bundles+=("$app")

# Check the actual embedded signature, not just the entitlement source files.
python3 - "$main_id" "${bundles[@]}" <<'VERIFY_ENTITLEMENTS'
import plistlib, subprocess, sys
common = None
main_id = sys.argv[1]
for bundle in sys.argv[2:]:
    subprocess.run(["codesign", "--verify", "--strict", bundle], check=True)
    result = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", bundle], capture_output=True, check=True)
    entitlements = plistlib.loads(result.stdout)
    groups = entitlements.get("com.apple.security.application-groups", [])
    if not isinstance(groups, list) or not groups or not all(isinstance(group, str) and group for group in groups):
        raise SystemExit("Missing usable App Group entitlements in a signed bundle")
    if main_id == "com.fafa.lilashift.aurora":
        aurora_group = "group." + main_id
        if bundle.endswith(".appex"):
            # The share extension keeps exactly its single Aurora group.
            if groups != [aurora_group]:
                raise SystemExit("Expected the Aurora App Group in the share extension signature")
        else:
            # The main app must carry the Aurora group and may additionally
            # claim the MobileGestalt cache system group so MG-signed
            # installs can read the cache directly (Tier C). No other
            # application groups are allowed in the main app signature.
            allowed_groups = {aurora_group, "systemgroup.com.apple.mobilegestaltcache"}
            if aurora_group not in groups or not set(groups) <= allowed_groups:
                raise SystemExit("Expected the Aurora App Group in the ad-hoc signature")
        if "com.apple.developer.networking.networkextension" in entitlements:
            raise SystemExit("Ad-hoc Aurora must not request Packet Tunnel authorization")
    if entitlements.get("com.apple.developer.team-identifier"):
        raise SystemExit("A developer Team ID must not be embedded in the ad-hoc package")
    metadata = subprocess.run(["codesign", "-dvv", bundle], capture_output=True, text=True, check=True).stderr
    if "Signature=adhoc" not in metadata or "TeamIdentifier=not set" not in metadata:
        raise SystemExit("Expected an ad-hoc signature without a developer identity")
    common = set(groups) if common is None else common.intersection(groups)
if not common:
    raise SystemExit("The app and share extension do not have a common App Group")
print("App and embedded extensions retain common App Groups with ad-hoc signatures.")
VERIFY_ENTITLEMENTS

filename="LilaShift_$version.ipa"
if [[ "$main_id" == "com.fafa.lilashift.aurora" ]]; then
  filename="LilaShift_Aurora_${version}_${build}_resign.ipa"
fi
ipa="$out/$filename"
checksum="$ipa.sha256"
manifest="$out/build-manifest.json"
staged_ipa="$stage/$filename"
# Keep an existing package until the replacement has passed archive and version checks.
(cd "$stage" && zip -qry "$staged_ipa" Payload)
python3 - "$staged_ipa" "$version" "$build" "$source_commit" "$main_id" <<'VERIFY_PACKAGE'
import datetime
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import zipfile

ipa = Path(sys.argv[1])
version, build, source_commit, main_id = sys.argv[2:]
bundles = []
with zipfile.ZipFile(ipa) as archive:
    invalid_entry = archive.testzip()
    if invalid_entry:
        raise SystemExit(f"Invalid IPA ZIP entry: {invalid_entry}")
    info_paths = sorted(
        name for name in archive.namelist()
        if re.fullmatch(r"Payload/[^/]+\.app/(?:PlugIns/[^/]+\.appex/)?Info\.plist", name)
    )
    main_apps = [path for path in info_paths if "/PlugIns/" not in path]
    if len(main_apps) != 1:
        raise SystemExit("Expected exactly one app Info.plist in the IPA")
    if main_id == "com.fafa.lilashift.aurora" and len(info_paths) != 3:
        raise SystemExit("Expected one Aurora app, one share extension and one widgets extension")
    extension_ids = {"GestaltXShare.appex": ".ShareExtension",
                     "LilaShiftWidgets.appex": ".Widgets"}
    for path in info_paths:
        info = plistlib.loads(archive.read(path))
        if info.get("CFBundleShortVersionString") != version or str(info.get("CFBundleVersion")) != build:
            raise SystemExit(f"Packaged version/build does not match project: {path}")
        if "/PlugIns/" in path:
            suffix = extension_ids.get(path.split("/")[-2])
            if suffix is None:
                raise SystemExit(f"Unexpected extension in package: {path}")
            expected_id = main_id + suffix
        else:
            expected_id = main_id
        if info.get("CFBundleIdentifier") != expected_id:
            raise SystemExit(f"Unexpected Bundle ID: {path}")
        if main_id == "com.fafa.lilashift.aurora":
            if info.get("CFBundleDisplayName") not in ("紫序 Aurora", "紫序测试版"):
                raise SystemExit(f"Unexpected Aurora display name: {path}")
            if "/PlugIns/" not in path:
                schemes = [scheme for row in info.get("CFBundleURLTypes", [])
                           for scheme in row.get("CFBundleURLSchemes", [])]
                if schemes != ["lilashiftaurora"]:
                    raise SystemExit("Unexpected Aurora URL schemes")
        bundles.append({
            "path": path.rsplit("/", 1)[0],
            "bundle_identifier": info["CFBundleIdentifier"],
            "version": info["CFBundleShortVersionString"],
            "build": str(info["CFBundleVersion"]),
        })

if any("PacketTunnel" in bundle["path"] for bundle in bundles):
    raise SystemExit("Ad-hoc package must not contain the packet-tunnel extension")

digest = hashlib.sha256()
with ipa.open("rb") as handle:
    for chunk in iter(lambda: handle.read(1024 * 1024), b""):
        digest.update(chunk)
sha256 = digest.hexdigest()
lockfile = Path("GestaltX.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
lock = json.loads(lockfile.read_text(encoding="utf-8")) if lockfile.is_file() else {}
repository = os.environ.get("GITHUB_REPOSITORY")
run_id = os.environ.get("GITHUB_RUN_ID")
server = os.environ.get("GITHUB_SERVER_URL", "https://github.com")
manifest = {
    "schema_version": 1,
    "app": "LilaShift",
    "marketing_version": version,
    "build": build,
    "source_commit": source_commit,
    "source_repository": repository,
    "source_ref": os.environ.get("REF") or os.environ.get("GITHUB_REF"),
    "built_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "build_date": os.environ.get("BUILD_DATE"),
    "xcode_version": subprocess.check_output(["xcodebuild", "-version"], text=True).strip(),
    "runner_image": os.environ.get("ImageOS"),
    "runner_image_version": os.environ.get("ImageVersion"),
    "workflow_run_url": f"{server}/{repository}/actions/runs/{run_id}" if repository and run_id else None,
    "package_pins": lock.get("pins", []),
    "package_origin_hash": lock.get("originHash"),
    "ipa": {"file": ipa.name, "sha256": sha256, "size_bytes": ipa.stat().st_size},
    "bundles": bundles,
    "signature": "ad-hoc",
    "variant": "free",
    "packet_tunnel_included": False,
    "app_groups_verified": True,
}
ipa.with_name("build-manifest.json").write_text(
    json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
)
ipa.with_suffix(".ipa.sha256").write_text(f"{sha256}  {ipa.name}\n", encoding="utf-8")
print(f"Verified IPA bundle versions and ZIP integrity; SHA-256 {sha256}")
VERIFY_PACKAGE

mv -f "$staged_ipa" "$ipa"
mv -f "$staged_ipa.sha256" "$checksum"
mv -f "$stage/build-manifest.json" "$manifest"
echo "==> Wrote $ipa"

# Dual-variant packaging: when the requested ref ends in -full or
# -free, also package that unsigned variant from the same built
# product and make it the primary output, so one Build IPA
# dispatch per variant uploads LilaShift_Full/Free_<version>_
# <build>_unsigned.ipa. Without the suffix the ad-hoc Free
# resign package above stays the primary output (legacy).
variant=""
case "${REF:-}" in
  *-full) variant="full" ;;
  *-free) variant="free" ;;
esac
if [[ -n "$variant" && "$main_id" == "com.fafa.lilashift.aurora" ]]; then
  mkdir -p "$out/$variant"
  LILASHIFT_APP_PATH="$root/build/Release-iphoneos/GestaltX.app" \
    bash .github/scripts/package-unsigned-variant.sh "$variant" "$out/$variant"
  label="Free"; [[ "$variant" == full ]] && label="Full"
  ipa="$out/$variant/LilaShift_${label}_${version}_${build}_unsigned.ipa"
  test -f "$ipa"
  checksum="$ipa.sha256"
  (cd "$(dirname "$ipa")" && shasum -a 256 "$(basename "$ipa")" > "$checksum")
  manifest="$out/$variant/build-manifest.json"
  python3 - "$ipa" "$variant" "$version" "$build" "$source_commit" "$manifest" <<'VARIANT_MANIFEST'
import hashlib, json, sys
from pathlib import Path
ipa, variant, version, build, source_commit, manifest = sys.argv[1:]
data = Path(ipa).read_bytes()
Path(manifest).write_text(json.dumps({
    "schema_version": 1,
    "app": "LilaShift",
    "variant": variant,
    "marketing_version": version,
    "build": build,
    "source_commit": source_commit,
    "packet_tunnel_included": variant == "full",
    "ipa": {"file": Path(ipa).name,
            "sha256": hashlib.sha256(data).hexdigest(),
            "size_bytes": len(data)},
}, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
VARIANT_MANIFEST
  echo "==> Primary output is the $variant unsigned variant: $ipa"
  if [[ "$variant" == full ]]; then
    # 58000064: the Full primary output is the ad-hoc pre-signed
    # carrier (GestaltX's distribution shape), derived from the
    # unsigned package above. The unsigned package stays in the
    # artifact for reference; the resign package is what ships.
    unsigned_ipa="$ipa"
    unsigned_name="$(basename "$unsigned_ipa")"
    unsigned_sha="$(shasum -a 256 "$unsigned_ipa" | awk '{print $1}')"
    bash .github/scripts/package-adhoc-variant.sh "$unsigned_ipa" "$out/$variant"
    ipa="$out/$variant/LilaShift_Full_${version}_${build}_resign.ipa"
    test -f "$ipa"
    checksum="$ipa.sha256"
    (cd "$(dirname "$ipa")" && shasum -a 256 "$(basename "$ipa")" > "$checksum")
    manifest="$out/$variant/build-manifest.json"
    python3 - "$ipa" "$version" "$build" "$source_commit" "$manifest" "$unsigned_name" "$unsigned_sha" <<'ADHOC_MANIFEST'
import hashlib, json, sys
from pathlib import Path
ipa, version, build, source_commit, manifest, unsigned_name, unsigned_sha = sys.argv[1:]
data = Path(ipa).read_bytes()
Path(manifest).write_text(json.dumps({
    "schema_version": 1,
    "app": "LilaShift",
    "variant": "full",
    "marketing_version": version,
    "build": build,
    "source_commit": source_commit,
    "signature": "ad-hoc",
    "packet_tunnel_included": True,
    "derived_from": {"file": unsigned_name, "sha256": unsigned_sha},
    "ipa": {"file": Path(ipa).name,
            "sha256": hashlib.sha256(data).hexdigest(),
            "size_bytes": len(data)},
}, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
ADHOC_MANIFEST
    python3 scripts/verify-adhoc-ipa.py "$ipa" \
      --version "$version" --build "$build" --manifest "$manifest" \
      --source "$source_commit"
    echo "==> Primary output is the full ad-hoc pre-signed variant: $ipa"
  fi
fi

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  {
    echo "version=$version"
    echo "build=$build"
    echo "ipa=$ipa"
    echo "checksum=$checksum"
    echo "manifest=$manifest"
    echo "source_commit=$source_commit"
  } >> "$GITHUB_OUTPUT"
fi
