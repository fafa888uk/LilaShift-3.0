#!/usr/bin/env bash
set -euo pipefail
umask 077
expected="$(sed -n 's/^[[:space:]]*CURRENT_PROJECT_VERSION = \([0-9]*\);/\1/p' GestaltX.xcodeproj/project.pbxproj | sort -u)"
test "$CONFIRMED_BUILD" = "$expected" || { echo "Confirmed build differs from the project"; exit 1; }
test "$(git rev-parse HEAD)" = "$SOURCE_SHA"
python3 scripts/verify-product-target.py
python3 scripts/check-aurora-ota-identity.py 5.5.0 "$CONFIRMED_BUILD"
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
  git restore -- GestaltX.xcodeproj/project.pbxproj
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
xcodebuild archive -project GestaltX.xcodeproj -scheme GestaltX -configuration Release \
  -destination 'generic/platform=iOS' -disableAutomaticPackageResolution \
  -archivePath "$archive" 2>&1 | tee "$out/archive.log"
python3 scripts/verify-product-target.py --app "$archive/Products/Applications/GestaltX.app"
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$RUNNER_TEMP/exported" \
  -exportOptionsPlist "$signing/ExportOptions.plist" 2>&1 | tee "$out/export.log"
ipas=("$RUNNER_TEMP/exported/"*.ipa)
[[ ${#ipas[@]} -eq 1 && -f "${ipas[0]}" ]] || { echo 'Expected exactly one exported IPA'; exit 1; }
ipa="$out/LilaShift_5.5.0.ipa"
cp "${ipas[0]}" "$ipa"
verified="$RUNNER_TEMP/ipa-inspect"
mkdir "$verified"
python3 - "$ipa" "$verified" <<'PY'
from pathlib import PurePosixPath
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as ipa:
    for entry in ipa.infolist():
        path = PurePosixPath(entry.filename)
        if path.is_absolute() or ".." in path.parts or "\\" in entry.filename:
            raise SystemExit("Unsafe IPA entry")
        if (entry.external_attr >> 16) & 0o170000 == 0o120000:
            raise SystemExit("Unexpected link in IPA")
    if ipa.testzip() is not None:
        raise SystemExit("IPA integrity failure")
PY
ditto -x -k "$ipa" "$verified"
app="$verified/Payload/GestaltX.app"
test "$(find "$verified/Payload" -maxdepth 1 -type d -name '*.app' | wc -l | tr -d ' ')" = 1
python3 scripts/verify-product-target.py --app "$app"
codesign --verify --deep --strict "$app"
python3 scripts/verify-network-hub-signing.py --aurora "$app"
python3 - "$app" "$ipa" "$out/build-info.json" <<'PY'
import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys

app, ipa, report = map(Path, sys.argv[1:])
with (app / "Info.plist").open("rb") as f:
    info = plistlib.load(f)
assert info["CFBundleIdentifier"] == "com.fafa.lilashift.aurora"
assert info["CFBundleShortVersionString"] == "5.5.0"
assert info["CFBundleVersion"] == os.environ["CONFIRMED_BUILD"]
for child in (app / "PlugIns").glob("*.appex"):
    with (child / "Info.plist").open("rb") as f:
        ci = plistlib.load(f)
    assert ci["CFBundleVersion"] == info["CFBundleVersion"]
    assert ci["CFBundleShortVersionString"] == info["CFBundleShortVersionString"]
with ipa.open("rb") as f:
    digest = hashlib.file_digest(f, "sha256").hexdigest()
report.write_text(json.dumps({
    "source": os.environ["SOURCE_SHA"], "version": info["CFBundleShortVersionString"],
    "build": info["CFBundleVersion"], "bundleID": info["CFBundleIdentifier"],
    "sha256": digest, "bytes": ipa.stat().st_size, "ipa": ipa.name,
    "xcode": subprocess.check_output(["xcodebuild", "-version"], text=True).splitlines(),
    "realDeviceUpgradeVerified": False,
}, indent=2) + "\n")
verified_claims = {}
for bundle in [app, *sorted((app / "PlugIns").glob("*.appex"))]:
    bundle_id = plistlib.loads((bundle / "Info.plist").read_bytes())["CFBundleIdentifier"]
    result = subprocess.run(
        ["codesign", "-d", "--entitlements", "-", "--xml", str(bundle)], check=True, capture_output=True,
    )
    entitlements = plistlib.loads(result.stdout)
    profile = plistlib.loads(subprocess.check_output(
        ["security", "cms", "-D", "-i", str(bundle / "embedded.mobileprovision")],
        stderr=subprocess.DEVNULL,
    ))
    verified_claims[bundle_id] = {
        "entitlements": entitlements,
        "teamIdentifier": profile["TeamIdentifier"],
        "appIdPrefix": profile["ApplicationIdentifierPrefix"],
        "profileExpires": profile["ExpirationDate"].isoformat(),
    }
report.with_name("signing-report.json").write_text(json.dumps(verified_claims, indent=2) + "\n")
PY
(cd "$out" && shasum -a 256 LilaShift_5.5.0.ipa > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
