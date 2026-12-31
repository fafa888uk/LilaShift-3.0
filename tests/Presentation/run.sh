#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
: "${RESULT_ROOT:?}" "${RUNNER_TEMP:?}"
root="$(pwd)"
suite="$(python3 tests/Presentation/verify_screens.py --print-mode)"
source_sha="$(git rev-parse HEAD)"
[[ "$source_sha" == "${GITHUB_SHA:-$source_sha}" ]]
echo "Selected $suite on $source_sha"
printf '%s\n' "$source_sha" > "$RESULT_ROOT/source.txt"
package="$RUNNER_TEMP/simulator-checks/AuroraPresentation"
python3 SigningEngine/prepare.py
python3 tests/Presentation/stage.py "$package" > "$RESULT_ROOT/inputs.json"
cd "$package"
swift package resolve
python3 - "$root" <<'PY'
import json, pathlib, sys
actual = json.loads(pathlib.Path("Package.resolved").read_text())["pins"]
pinned = json.loads((pathlib.Path(sys.argv[1]) / "LilaShift.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved").read_text())["pins"]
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
# Confirm simulator boot separately from XCTest event and query timings.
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
# Three independent first attempts. Every failure is retained and is fatal
# even when later attempts or the complete suite pass.
focus_status=0
if [[ "$suite" == all || "$suite" == focus ]]; then
  for pass in 1 2 3; do
    report="$RESULT_ROOT/focus-$pass"
    mkdir -p "$report"
    focus="$(xcrun simctl create "Aurora journeys $pass" com.apple.CoreSimulator.SimDeviceType.iPhone-17 com.apple.CoreSimulator.SimRuntime.iOS-26-5)"
    printf '%s\n' "$source_sha" > "$report/source.txt"
    printf '%s\n' "$focus" > "$report/simulator.txt"
    xcrun simctl bootstatus "$focus" -b
    result="$RUNNER_TEMP/focus-$pass.xcresult"
    python3 "$root/tests/Presentation/record_journeys.py" "$focus" "$report/journeys.mov" \
      xcodebuild test-without-building "${options[@]}" \
      -destination "platform=iOS Simulator,id=$focus" \
      -derivedDataPath "$RUNNER_TEMP/SwiftUI" -parallel-testing-enabled NO \
      -only-testing:InterfaceJourneyTests/InterfaceJourneyTests/testCustomHomeShortcutReturnsToTheSingleNetworkRoot \
      -only-testing:InterfaceJourneyTests/InterfaceJourneyTests/testLocalPreferenceCopyCanBeSavedReviewedAndKept \
      -testLanguage zh-Hans -testRegion CN -resultBundlePath "$result" || focus_status=1
    if [[ ! -d "$result" ]]; then
      echo "No XCTest result for focus-$pass"
      focus_status=1
      xcrun simctl shutdown "$focus" 2>/dev/null || xcrun simctl list devices | grep -F "$focus) (Shutdown)" >/dev/null || focus_status=1
      continue
    fi
    xcrun xcresulttool get test-results summary --path "$result" > "$report/summary.json" || focus_status=1
    xcrun xcresulttool get test-results tests --path "$result" > "$report/tests.json" || focus_status=1
    xcrun xcresulttool export attachments --path "$result" --output-path "$report/attachments" || focus_status=1
    python3 - "$report" <<'PY' || focus_status=1
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])
data = json.loads((root / "summary.json").read_text())
tests = (root / "tests.json").read_text()
print(root.name, {k: data.get(k) for k in ("result","passedTests","skippedTests","failedTests","totalTestCount")})
expected = ["testCustomHomeShortcutReturnsToTheSingleNetworkRoot", "testLocalPreferenceCopyCanBeSavedReviewedAndKept"]
if (data.get("result") != "Passed" or data.get("passedTests") != 2 or data.get("totalTestCount") != 2
        or data.get("skippedTests") or data.get("failedTests") or any(name not in tests for name in expected)):
    raise SystemExit("Both original journeys must pass independently")
PY
    xcrun simctl shutdown "$focus" 2>/dev/null || xcrun simctl list devices | grep -F "$focus) (Shutdown)" >/dev/null || focus_status=1
  done
fi
if [[ "$suite" == focus ]]; then exit "$focus_status"; fi
phone_status=0
if [[ "$suite" != ipad ]]; then
printf '%s\n' "$device" > "$RESULT_ROOT/simulator.txt"
xcrun simctl bootstatus "$device" -b
xcodebuild test-without-building "${options[@]}" \
  -destination "platform=iOS Simulator,id=$device" \
  -derivedDataPath "$RUNNER_TEMP/SwiftUI" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -resultBundlePath "$RUNNER_TEMP/presentation.xcresult" || phone_status=$?
fi
echo "Phone test result: $phone_status"
if [[ "$suite" == phone ]]; then exit "$phone_status"; fi

# Reuse this exact simulator build for the same eight screens on iPad.
# This second run has an independent result bundle and attachment manifest.
if [[ "$suite" != ipad ]]; then
  xcrun simctl shutdown "$device" 2>/dev/null || xcrun simctl list devices | grep -F "$device) (Shutdown)"
fi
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
mkdir -p "$RESULT_ROOT/ipad"
printf '%s\n' "$source_sha" > "$RESULT_ROOT/ipad/source.txt"
printf '%s\n' "$tablet" > "$RESULT_ROOT/ipad/simulator.txt"
xcrun simctl bootstatus "$tablet" -b
xcodebuild test-without-building "${options[@]}" \
  -destination "platform=iOS Simulator,id=$tablet" \
  -derivedDataPath "$RUNNER_TEMP/SwiftUI" -parallel-testing-enabled NO \
  -only-testing:PresentationTests/PresentationTests/testFiveTabScreensAndPreferenceDetails \
  -testLanguage zh-Hans -testRegion CN \
  -resultBundlePath "$RUNNER_TEMP/ipad.xcresult"
if [[ "$focus_status" != 0 ]]; then exit "$focus_status"; fi
exit "$phone_status"
