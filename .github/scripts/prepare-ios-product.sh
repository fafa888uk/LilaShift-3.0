#!/usr/bin/env bash
# Usage: prepare-ios-product.sh [free|full]   (default: full,
# or $LILASHIFT_VARIANT). Both variants compile the same
# GestaltX target (whose dependencies include the tunnel
# extension), so the Packet Flow core must exist to compile;
# the Free package strips the tunnel appex at packaging time
# and embeds none of it. When the core is already built
# (cache hit or a Full build ran first) it is not rebuilt.
set -euo pipefail
variant="${1:-${LILASHIFT_VARIANT:-full}}"
case "$variant" in
  free|full) ;;
  *) echo "Unknown variant: $variant (expected free or full)" >&2; exit 1 ;;
esac
test -d /Applications/Xcode_27.2.app/Contents/Developer
xcodebuild -version
swift --version

python3 scripts/verify-product-target.py
bash .github/scripts/build-idevice-xcframework.sh
if [[ "${IOS_PACKET_FLOW_CACHE_HIT:-}" == true || -s NetworkHubPacketTunnel/HubPacketFlow.xcframework/Info.plist ]]; then
  test -s NetworkHubPacketTunnel/HubPacketFlow.xcframework/Info.plist
else
  bash .github/scripts/build-network-hub-tunnel.sh
fi
echo "Prepared variant: $variant"
cp .github/locks/xcode-27.2-Package.resolved \
  LilaShift.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
bash .github/scripts/resolve-packages.sh
xcodebuild -list -project LilaShift.xcodeproj
