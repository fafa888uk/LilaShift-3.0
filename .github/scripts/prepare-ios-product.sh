#!/usr/bin/env bash
set -euo pipefail
test -d /Applications/Xcode_27.2.app/Contents/Developer
xcodebuild -version
swift --version
xcodebuild -list -project GestaltX.xcodeproj
python3 scripts/verify-product-target.py
bash .github/scripts/build-idevice-xcframework.sh
bash .github/scripts/build-network-hub-tunnel.sh
cp .github/locks/xcode-27.2-Package.resolved \
  GestaltX.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
bash .github/scripts/resolve-packages.sh
