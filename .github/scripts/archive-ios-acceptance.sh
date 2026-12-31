#!/usr/bin/env bash
set -euo pipefail
umask 077
expected="$(sed -n 's/^[[:space:]]*CURRENT_PROJECT_VERSION = \([0-9]*\);/\1/p' LilaShift.xcodeproj/project.pbxproj | sort -u)"
test "$CONFIRMED_BUILD" = "$expected" || { echo "Confirmed build differs from the project"; exit 1; }
test "$(git rev-parse HEAD)" = "$SOURCE_SHA"
python3 scripts/verify-product-target.py
python3 scripts/check-aurora-ota-identity.py 6.0.0 "$CONFIRMED_BUILD"
out="$RUNNER_TEMP/ios-acceptance"
signing="$(mktemp -d "$RUNNER_TEMP/ios-signing.XXXXXX")"
keychain="$signing/build.keychain-db"
mkdir -p "$out"
cleanup() {
  security delete-keychain "$keychain" >/dev/null 2>&1 || true
  if [[ -f "$signing/installed-profiles.txt" ]]; then
    while IFS= read -r profile; do rm -f "$profile"; done < "$signing/installed-profiles.txt"
  fi
  rm -f "$signing/identity.p12" "$signing/"*.mobileprovision \
    "$signing/ExportOptions.plist" "$signing/installed-profiles.txt" \
    "$signing/Aurora.entitlements"
  git restore -- LilaShift.xcodeproj/project.pbxproj
}
trap cleanup EXIT
python3 .github/scripts/configure-ios-acceptance-signing.py "$signing"
pass="$(openssl rand -hex 24)"
security create-keychain -p "$pass" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$pass" "$keychain"
security import "$signing/identity.p12" -k "$keychain" -P "$IOS_CERTIFICATE_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" "$HOME/Library/Keychains/login.keychain-db"

archive="$RUNNER_TEMP/LilaShift.xcarchive"
xcodebuild archive -project LilaShift.xcodeproj -scheme GestaltX -configuration Release \
  -destination 'generic/platform=iOS' -disableAutomaticPackageResolution \
  -archivePath "$archive" 2>&1 | tee "$out/archive.log"
python3 scripts/verify-product-target.py --app "$archive/Products/Applications/GestaltX.app"
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$RUNNER_TEMP/exported" \
  -exportOptionsPlist "$signing/ExportOptions.plist" 2>&1 | tee "$out/export.log"
ipas=("$RUNNER_TEMP/exported/"*.ipa)
[[ ${#ipas[@]} -eq 1 && -f "${ipas[0]}" ]] || { echo 'Expected exactly one exported IPA'; exit 1; }
ipa="$out/LilaShift_${CONFIRMED_BUILD}.ipa"
cp "${ipas[0]}" "$ipa"
(cd "$out" && shasum -a 256 "$(basename "$ipa")" > SHA256SUMS)
digest="$(cut -d ' ' -f 1 "$out/SHA256SUMS")"
python3 scripts/verify-network-hub-signing.py "$ipa" --aurora --product-isolation \
  --version 6.0.0 --build "$CONFIRMED_BUILD" --team "$APPLE_TEAM_ID" \
  --sha256 "$digest" --report "$out/signing-report.json"
python3 - "$ipa" "$digest" "$out/build-info.json" <<'PY'
import json
import os
from pathlib import Path
import subprocess
import sys

ipa = Path(sys.argv[1])
digest = sys.argv[2]
report = Path(sys.argv[3])
report.write_text(json.dumps({
    "source": os.environ["SOURCE_SHA"], "version": "6.0.0",
    "build": os.environ["CONFIRMED_BUILD"], "bundleID": "com.fafa.lilashift.aurora",
    "sha256": digest, "bytes": ipa.stat().st_size, "ipa": ipa.name,
    "xcode": subprocess.check_output(["xcodebuild", "-version"], text=True).splitlines(),
    "realDeviceUpgradeVerified": False,
}, indent=2) + "\n")
PY
(cd "$out" && shasum -a 256 -c SHA256SUMS)
