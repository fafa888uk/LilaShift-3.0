#!/usr/bin/env bash
# Build a static xcframework from the pinned Go sources for the iOS app extension.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root/NetworkHubTunnelCore"
export GOTOOLCHAIN=local
[[ "$(go env GOVERSION)" == "go1.26.11" ]]

# The runner's route to proxy.golang.org is not reliable (a DNS timeout there
# killed a whole 45-minute attempt). Every network-bound go command below goes
# through retry_go(), which rotates through proxies before falling back to a
# direct VCS fetch.
PROXIES=(
  "https://proxy.golang.org,direct"
  "https://goproxy.io,direct"
  "https://goproxy.cn,direct"
  "direct"
)

retry_go() {
  local label="$1"; shift
  local attempt=1 idx=0 total=6
  while true; do
    export GOPROXY="${PROXIES[$idx]}"
    # stderr: callers pipe stdout (go mod download -json) into a parser,
    # and a banner on stdout corrupts that JSON.
    echo "== ${label} (attempt ${attempt}/${total}, GOPROXY=${GOPROXY}) ==" >&2
    if "$@"; then
      return 0
    fi
    attempt=$((attempt + 1))
    if [ "$attempt" -gt "$total" ]; then
      echo "::error::${label} failed after ${total} attempts" >&2
      return 1
    fi
    idx=$(( (idx + 1) % ${#PROXIES[@]} ))
    sleep $(( attempt * 10 ))
  done
}

retry_go "go mod download" go mod download
retry_go "go mod verify" go mod verify
expected_commit="dd41fd809165ededc39f55d8017713cc7a223b30"
actual_commit="$(retry_go "sing-box origin hash" go mod download -json github.com/sagernet/sing-box | python3 -c 'import json,sys; print((json.load(sys.stdin).get("Origin") or {}).get("Hash",""))')"
if [[ -n "$actual_commit" && "$actual_commit" != "$expected_commit" ]]; then
  echo 'sing-box revision differs from the reviewed release' >&2
  exit 1
fi
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
export GOBIN="$staging/tools"
export PATH="$GOBIN:$PATH"
retry_go "go install gomobile" go install github.com/sagernet/gomobile/cmd/gomobile@v0.1.13
retry_go "go install gobind" go install github.com/sagernet/gomobile/cmd/gobind@v0.1.13
tags='with_gvisor,with_quic,with_utls,with_low_memory,badlinkname,tfogo_checklinkname0'
gomobile bind -target=ios,iossimulator -iosversion=26.0 -tags="$tags" \
  -trimpath -ldflags='-s -w -buildid=' -o "$staging/HubPacketFlow.xcframework" .
out="$root/NetworkHubPacketTunnel/HubPacketFlow.xcframework"
if [[ -d "$out" ]]; then rm -rf "$out"; fi
mv "$staging/HubPacketFlow.xcframework" "$out"
