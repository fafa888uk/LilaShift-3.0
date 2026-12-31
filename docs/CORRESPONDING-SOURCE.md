# Corresponding source for the Network Hub Packet Flow core

This document states where the source code corresponding to the Packet
Flow core shipped inside the LilaShift IPA can be obtained, and how that
source relates to the distributed binary.

## What the binary is built from

The Packet Flow core embedded in the IPA (the `HubPacketFlow`
framework used by the Packet Tunnel extension) is built from:

- this repository's own source under `NetworkHubTunnelCore/`, together
  with the Packet Flow bridge and the iOS-side components in
  `NetworkHubPacketTunnel/` and `NetworkHubCore/`; and
- the upstream **sing-box v1.14.11** source, pinned at commit
  `dd41fd809165ededc39f55d8017713cc7a223b30`, as recorded in
  `NetworkHubTunnelCore/go.mod` and authenticated by
  `NetworkHubTunnelCore/go.sum`.

sing-box is licensed under GPL-3.0-or-later with the upstream naming
condition; its license text as distributed by upstream is preserved in
`LilaShift/Licenses/sing-box-GPL-3.0-or-later.txt`.

## Upstream source

The exact sing-box source corresponding to the shipped core is
available from the upstream repository at the pinned commit:

- <https://github.com/SagerNet/sing-box/tree/dd41fd809165ededc39f55d8017713cc7a223b30>
- Archive of the same commit:
  <https://github.com/SagerNet/sing-box/archive/dd41fd809165ededc39f55d8017713cc7a223b30.tar.gz>

The `v1.14.11` tag of that repository points at this same commit.

## This project's own source

The LilaShift parts of the core (the Packet Flow bridge,
`NetworkHubPacketTunnel/` and `NetworkHubCore/`) are part of this
repository and are obtained from it at the Git commit that corresponds
to the distributed version:

- Repository: <https://github.com/fafa888uk/LilaShift-3.0>
- Identify the exact **build number and package variant**, not just the
  marketing version. A release tag can predate a later build or rollback.
  Look for `BUILD-INFO-<build>.json` and match the filename, byte count and
  SHA-256 against the package. Use its full `source_commit` and immutable
  `source_url`, and check the retained build log at `ci_run`. Older
  single-package records may be called `BUILD-INFO.json`.
- If any evidence is missing, ask the maintainer for the original build
  log and source. Do **not** infer a commit from a tag, title, version or
  matching build number. In particular, 58000047, 58000050 and 58000054
  require independent evidence before a historical mapping is asserted.

### Maintainers: prepare a local Full/Free index

For a single build, place both original unsigned packages, both original
`build-manifest*.json` files and the pair's original `SHA256SUMS` in a
separate directory. Confirm the commit and CI run against the retained
build record, then run locally:

```sh
python3 scripts/build-source-index.py "$directory" --source "$recorded_sha" \
  --ci-run "$permanent_run_url" --status candidate
```

Use `recommended` or `historical` only after verifying the distribution
status. The script rechecks both artifacts and their records, rejects
conflicting evidence and never replaces a different existing index.
It does not contact the CI service, prove build provenance independently,
upload files, or modify tags. Keep each build's index and matching source
archive alongside its artifacts, separating historical and recommended
packages in the release notes.

## Embedded modified component: sing-vmess

The build vendors a modified copy of SagerNet sing-vmess. Its
corresponding source, the upstream version it derives from
(`v0.2.9-0.20261130040717-f97239c0f17e`), the upstream address, the
local XTLS Vision pointer correction and the original module checksum
are documented in `NetworkHubTunnelCore/third_party/sing-vmess/UPSTREAM.md`,
and the vendored source itself ships in that same directory.

## Build instructions

The complete build procedure for the core is the script
`.github/scripts/build-network-hub-tunnel.sh` in this repository
(SagerNet gomobile v0.1.13, Go 1.26.11, build tags
`with_gvisor,with_quic,with_utls,with_low_memory` plus the link-mode
tags recorded in the script), with background and dependency notes in
`docs/NETWORK_HUB_PACKET_FLOW.md`.

## How to obtain the corresponding source

Use the source archive for the verified build or retrieve the full
recorded commit from the repository above. Upstream links describe
individual components; they do not identify the app build by themselves.
