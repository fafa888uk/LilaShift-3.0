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
xcodebuild -list -json > "$RESULT_ROOT/schemes.json"
cat "$RESULT_ROOT/schemes.json"
device="$(xcrun simctl create 'Aurora view tests' com.apple.CoreSimulator.SimDeviceType.iPhone-17 com.apple.CoreSimulator.SimRuntime.iOS-26-5)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcodebuild test -quiet -scheme AuroraPresentation \
  -destination "platform=iOS Simulator,id=$device" \
  -derivedDataPath "$RUNNER_TEMP/SwiftUI" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -resultBundlePath "$RUNNER_TEMP/presentation.xcresult"
