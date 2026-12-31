#!/usr/bin/env bash
set -euo pipefail
test -d /Applications/Xcode_27.2.app/Contents/Developer
xcodebuild -version
swift --version
xcodebuild -list -project LilaShift.xcodeproj
python3 scripts/verify-product-target.py
bash .github/scripts/build-idevice-xcframework.sh
if [[ "${IOS_PACKET_FLOW_CACHE_HIT:-}" == true ]]; then
  test -s NetworkHubPacketTunnel/HubPacketFlow.xcframework/Info.plist
else
  bash .github/scripts/build-network-hub-tunnel.sh
fi
cp .github/locks/xcode-27.2-Package.resolved \
  LilaShift.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
bash .github/scripts/resolve-packages.sh
