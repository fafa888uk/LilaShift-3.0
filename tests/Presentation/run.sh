#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
: "${RESULT_ROOT:?}" "${RUNNER_TEMP:?}"
root="$(pwd)"
package="$RUNNER_TEMP/simulator-checks/AuroraPresentation"
python3 tests/Presentation/stage.py "$package" > "$RESULT_ROOT/inputs.json"
cd "$package"
swift package resolve
python3 - "$root" <<'PY'
import json, pathlib, sys
actual = json.loads(pathlib.Path("Package.resolved").read_text())["pins"]
pinned = json.loads((pathlib.Path(sys.argv[1]) / "GestaltX.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved").read_text())["pins"]
expected = {p["identity"]: p["state"]["revision"] for p in pinned if p["identity"] in ("yams", "zipfoundation")}
resolved = {p["identity"]: p["state"]["revision"] for p in actual}
if len(expected) != 2 or expected != resolved:
    raise SystemExit("UI test library dependency lock differs from the application")
print("Matched production dependency revisions", resolved)
PY
host="$RUNNER_TEMP/simulator-checks/Host"
cd "$host"
lock="PresentationRunner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
mkdir -p "$(dirname "$lock")"
cp "$package/Package.resolved" "$lock"
xcodebuild -project PresentationRunner.xcodeproj -list -json > "$RESULT_ROOT/schemes.json"
python3 - "$package/Package.resolved" "$lock" <<'PY'
import json, pathlib, sys
def pins(path):
    return {p["identity"]: p["state"]["revision"] for p in json.loads(pathlib.Path(path).read_text())["pins"]}
if pins(sys.argv[1]) != pins(sys.argv[2]):
    raise SystemExit("Test host and interface library pins differ")
PY
cat "$RESULT_ROOT/schemes.json"
device="$(xcrun simctl create 'Aurora view tests' com.apple.CoreSimulator.SimDeviceType.iPhone-17 com.apple.CoreSimulator.SimRuntime.iOS-26-5)"
# Xcode boots the chosen simulator when it actually launches the test bundle.
# Collect diagnostics from independent compilation batches on supported IDEs.
options=(-quiet -project PresentationRunner.xcodeproj -scheme PresentationRunner -disableAutomaticPackageResolution)
if xcodebuild -help 2>&1 | grep -F -- '-continueBuildingAfterErrors' >/dev/null; then
  options+=(-continueBuildingAfterErrors)
fi
xcodebuild test "${options[@]}" \
  -destination "platform=iOS Simulator,id=$device" \
  -derivedDataPath "$RUNNER_TEMP/SwiftUI" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -resultBundlePath "$RUNNER_TEMP/presentation.xcresult"
