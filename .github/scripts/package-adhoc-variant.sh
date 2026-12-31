#!/usr/bin/env bash
# Package the ad-hoc pre-signed Full variant from the unsigned Full IPA.
#
# Usage:
#   .github/scripts/package-adhoc-variant.sh <unsigned-full-ipa> [output-dir]
#
# GestaltX's official package ships ad-hoc signed with its
# entitlements embedded, so re-signing tools (AltStore, SideStore,
# and the domestic signing tools) can detect the App Groups and
# mach-lookup exceptions the app needs and carry them into the
# re-signed install. The 58000063 primary package was the fully
# unsigned variant: no embedded entitlements at all, so the final
# signature was decided entirely by the certificate's provisioning
# profile. This script closes that gap for the Full variant: it
# takes the already-produced unsigned Full IPA (same built product,
# verified by package-unsigned-variant.sh), signs every bundle
# ad-hoc from the inside out with the project's own entitlement
# files, and asserts the embedded declarations by reading them
# back out of the signatures (scripts/verify-adhoc-ipa.py).
#
# The Packet Tunnel extension stays in the package with its
# entitlements: unlike the degraded ad-hoc Free package in
# build-ipa.sh (which is a final install), this Full package is a
# re-signing carrier — the tunnel is formally issued by the
# re-signer's provisioning profile, exactly as with the unsigned
# carrier before it.
set -euo pipefail

unsigned_ipa="${1:-}"
if [[ -z "$unsigned_ipa" || ! -f "$unsigned_ipa" ]]; then
  echo "Usage: $0 <unsigned-full-ipa> [output-dir]" >&2
  exit 1
fi
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root"
unsigned_ipa="$(cd "$(dirname "$unsigned_ipa")" && pwd)/$(basename "$unsigned_ipa")"
out="${2:-$root/build/adhoc/full}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"

read -r version build <<EOF
$(python3 - <<'PY'
import json, pathlib, re
cfg = json.loads(pathlib.Path("Configuration/AuroraCandidate.json").read_text())
project = pathlib.Path("LilaShift.xcodeproj/project.pbxproj").read_text()
for key, setting in (("version", "MARKETING_VERSION"), ("build", "CURRENT_PROJECT_VERSION")):
    entries = re.findall(r"^\s*" + setting + r"\s*=\s*([^;]+);", project, re.M)
    if not entries or set(entries) != {cfg[key]}:
        raise SystemExit(f"Candidate identity mismatch for {key}: {entries} vs {cfg[key]}")
print(cfg["version"], cfg["build"])
PY
)
EOF
echo "==> Ad-hoc pre-signing Full $version ($build) from $unsigned_ipa"

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/unpacked"
ditto -x -k "$unsigned_ipa" "$stage/unpacked"
app="$stage/unpacked/Payload/GestaltX.app"
test -d "$app"
share="$app/PlugIns/GestaltXShare.appex"
widgets="$app/PlugIns/LilaShiftWidgets.appex"
tunnel="$app/PlugIns/LilaShiftPacketTunnel.appex"
test -d "$share"
test -d "$widgets"
test -d "$tunnel"

echo "==> Signing nested code, extensions, then the app (ad-hoc)"
while IFS= read -r -d '' item; do
  codesign -f -s - "$item"
done < <(find "$app" -depth \( -name '*.framework' -o -name '*.dylib' \) -print0)
codesign -f -s - --entitlements ShareExtension/GestaltXShare.entitlements "$share"
codesign -f -s - --entitlements LilaShiftWidgets/LilaShiftWidgets.entitlements "$widgets"
codesign -f -s - --entitlements NetworkHubPacketTunnel/PacketTunnel.entitlements "$tunnel"
codesign -f -s - --entitlements LilaShift/GestaltX.entitlements "$app"

ipa="$out/LilaShift_Full_${version}_${build}_resign.ipa"
rm -f "$ipa"
(cd "$stage/unpacked" && zip -qry "$ipa" Payload)
python3 scripts/verify-adhoc-ipa.py "$ipa" \
  --version "$version" --build "$build" \
  --source "$(git rev-parse HEAD)"
echo "==> Wrote $ipa"
