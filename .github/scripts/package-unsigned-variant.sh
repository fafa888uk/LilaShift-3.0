#!/usr/bin/env bash
# Package one unsigned LilaShift variant IPA.
#
# Usage:
#   .github/scripts/package-unsigned-variant.sh <free|full> [output-dir]
#
# Free embeds the share extension only (the Packet Tunnel
# appex is stripped from the staged copy and the verifier
# asserts its absence); Full embeds both extensions and the
# verifier asserts their presence. Version and build come
# from Configuration/AuroraCandidate.json, cross-checked
# against the Xcode project, so packaging never depends on
# a hard-coded workflow build number.
#
# Set LILASHIFT_APP_PATH to a prebuilt GestaltX.app to skip
# the xcodebuild step (CI builds once, packages both
# variants from the same product).
set -euo pipefail

variant="${1:-}"
case "$variant" in
  free|full) ;;
  *) echo "Usage: $0 <free|full> [output-dir]" >&2; exit 1 ;;
esac
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root"
out="${2:-$root/build/unsigned/$variant}"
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
python3 scripts/check-aurora-ota-identity.py "$version" "$build" --variant "$variant"
echo "==> Packaging $variant $version ($build)"

if [[ -n "${LILASHIFT_APP_PATH:-}" ]]; then
  app_product="$LILASHIFT_APP_PATH"
else
  build_root="$(mktemp -d)"
  trap 'rm -rf "$build_root"' EXIT
  git show -s --format=%cs HEAD | tr -d '\n' > LilaShift/BuildDate.txt
  python3 scripts/generate_localization.py
  xcodebuild -quiet -project LilaShift.xcodeproj -target GestaltX \
    -configuration Release -sdk iphoneos \
    -disableAutomaticPackageResolution SYMROOT="$build_root" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" build
  app_product="$build_root/Release-iphoneos/GestaltX.app"
fi
test -d "$app_product"

stage="$(mktemp -d)"
trap 'rm -rf "$stage" "${build_root:-}"' EXIT
mkdir -p "$stage/Payload"
ditto "$app_product" "$stage/Payload/GestaltX.app"
app="$stage/Payload/GestaltX.app"

if [[ "$variant" == free ]]; then
  rm -rf "$app/PlugIns/LilaShiftPacketTunnel.appex"
fi
python3 scripts/verify-product-target.py --app "$app" --variant "$variant"
if [[ "$variant" == full ]]; then
  test -d "$app/PlugIns/LilaShiftPacketTunnel.appex" || {
    echo 'LilaShiftPacketTunnel.appex missing from Full package' >&2; exit 1; }
  test -x "$app/PlugIns/LilaShiftPacketTunnel.appex/LilaShiftPacketTunnel"
else
  test ! -e "$app/PlugIns/LilaShiftPacketTunnel.appex" || {
    echo 'LilaShiftPacketTunnel.appex present in Free package' >&2; exit 1; }
fi

while IFS= read -r -d '' item; do
  if [[ "$(/usr/bin/file -b "$item")" == *Mach-O* ]] \
      && /usr/bin/codesign -dv "$item" >/dev/null 2>&1; then
    /usr/bin/codesign --remove-signature "$item"
    if /usr/bin/codesign -dv "$item" >/dev/null 2>&1; then
      echo "A Mach-O signature remains in the staged app." >&2
      exit 1
    fi
  fi
done < <(find "$app" -type f -print0)
find "$app" -type d -name _CodeSignature -prune -exec rm -rf {} +
find "$app" -name embedded.mobileprovision -type f -delete

label="Free"
[[ "$variant" == full ]] && label="Full"
ipa="$out/LilaShift_${label}_${version}_${build}_unsigned.ipa"
rm -f "$ipa"
(cd "$stage" && zip -qry "$ipa" Payload)
python3 scripts/verify-aurora-unsigned.py "$ipa" --variant "$variant" \
  --version "$version" --build "$build" \
  --source "$(git rev-parse HEAD)" --xcode "$(xcodebuild -version)"
echo "==> Wrote $ipa"
