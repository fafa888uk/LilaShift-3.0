#!/usr/bin/env bash
# Build a static xcframework from the pinned Go sources for the iOS app extension.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root/NetworkHubTunnelCore"
export GOTOOLCHAIN=local
[[ "$(go env GOVERSION)" == "go1.26.11" ]]
go mod download
go mod verify
expected_commit="36c518d82febfc36a2ce65ab5557ab14948e9afa"
actual_commit="$(go mod download -json github.com/sagernet/sing-box | python3 -c 'import json,sys; print((json.load(sys.stdin).get("Origin") or {}).get("Hash",""))')"
if [[ -n "$actual_commit" && "$actual_commit" != "$expected_commit" ]]; then
  echo 'sing-box revision differs from the reviewed release' >&2
  exit 1
fi
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
export GOBIN="$staging/tools"
export PATH="$GOBIN:$PATH"
go install github.com/sagernet/gomobile/cmd/gomobile@v0.1.13
go install github.com/sagernet/gomobile/cmd/gobind@v0.1.13
tags='with_gvisor,with_quic,with_utls,with_low_memory,badlinkname,tfogo_checklinkname0'
gomobile bind -target=ios,iossimulator -iosversion=26.0 -tags="$tags" \
  -trimpath -ldflags='-s -w -buildid=' -o "$staging/HubPacketFlow.xcframework" .
out="$root/NetworkHubPacketTunnel/HubPacketFlow.xcframework"
if [[ -d "$out" ]]; then rm -rf "$out"; fi
mv "$staging/HubPacketFlow.xcframework" "$out"
