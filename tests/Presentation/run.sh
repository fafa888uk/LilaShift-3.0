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
# Produce the two simulator test apps with an explicit build action. A
# combined "test" action need not leave an .xctestrun file after a failed
# assertion, even when both apps compiled and ran. Never use that file's
# presence as a proxy for whether we can collect the tablet results.
xcodebuild build-for-testing "${options[@]}" \
  -destination "platform=iOS Simulator,id=$device" \
  -derivedDataPath "$RUNNER_TEMP/SwiftUI" -parallel-testing-enabled NO
phone_status=0
# Simulator event synthesis occasionally times out on loaded runners
# (tap/query timeouts with no assertion failure). Retry only the failed
# tests once; every assertion must still pass for the run to succeed.
retry_options=()
if xcodebuild -help 2>&1 | grep -F -- '-retry-tests-on-failure' >/dev/null; then
  retry_options=(-retry-tests-on-failure -test-iterations 2)
fi
xcodebuild test-without-building "${options[@]}" ${retry_options[@]+"${retry_options[@]}"} \
  -destination "platform=iOS Simulator,id=$device" \
  -derivedDataPath "$RUNNER_TEMP/SwiftUI" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -resultBundlePath "$RUNNER_TEMP/presentation.xcresult" || phone_status=$?
echo "Phone test result: $phone_status"

# Reuse this exact simulator build for the same eight screens on iPad.
# This second run has an independent result bundle and attachment manifest.
xcrun simctl shutdown "$device" 2>/dev/null || xcrun simctl list devices | grep -F "$device) (Shutdown)"
xcrun simctl list devicetypes --json > "$RUNNER_TEMP/device-types.json"
tablet_type="$(python3 - "$RUNNER_TEMP/device-types.json" <<'PY'
import json, pathlib, sys
items = json.loads(pathlib.Path(sys.argv[1]).read_text())["devicetypes"]
for model in ("iPad Air 11-inch (M4)", "iPad Air 11-inch (M3)", "iPad Pro 11-inch (M5)", "iPad Pro 11-inch (M4)", "iPad (A16)"):
    if match := next((x for x in items if x["name"] == model), None):
        print(match["identifier"])
        break
else:
    raise SystemExit("No supported iPad simulator type in the selected Xcode")
PY
)"
echo "iPad simulator $tablet_type"
tablet="$(xcrun simctl create 'Aurora iPad interface' "$tablet_type" com.apple.CoreSimulator.SimRuntime.iOS-26-5)"
xcodebuild test-without-building "${options[@]}" ${retry_options[@]+"${retry_options[@]}"} \
  -destination "platform=iOS Simulator,id=$tablet" \
  -derivedDataPath "$RUNNER_TEMP/SwiftUI" -parallel-testing-enabled NO \
  -only-testing:PresentationTests/PresentationTests/testFiveTabScreensAndPreferenceDetails \
  -testLanguage zh-Hans -testRegion CN \
  -resultBundlePath "$RUNNER_TEMP/ipad.xcresult"
exit "$phone_status"
