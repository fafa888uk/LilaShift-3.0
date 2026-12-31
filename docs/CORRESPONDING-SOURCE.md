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
- the upstream **sing-box v1.14.7** source, pinned at commit
  `36c518d82febfc36a2ce65ab5557ab14948e9afa`, as recorded in
  `NetworkHubTunnelCore/go.mod` and authenticated by
  `NetworkHubTunnelCore/go.sum`.

sing-box is licensed under GPL-3.0-or-later with the upstream naming
condition; its license text as distributed by upstream is preserved in
`LilaShift/Licenses/sing-box-GPL-3.0-or-later.txt`.

## Upstream source

The exact sing-box source corresponding to the shipped core is
available from the upstream repository at the pinned commit:

- <https://github.com/SagerNet/sing-box/tree/36c518d82febfc36a2ce65ab5557ab14948e9afa>
- Archive of the same commit:
  <https://github.com/SagerNet/sing-box/archive/36c518d82febfc36a2ce65ab5557ab14948e9afa.tar.gz>

The `v1.14.7` tag of that repository points at this same commit.

## This project's own source

The LilaShift parts of the core (the Packet Flow bridge,
`NetworkHubPacketTunnel/` and `NetworkHubCore/`) are part of this
repository and are obtained from it at the Git commit that corresponds
to the distributed version:

- Repository: <https://github.com/fafa888uk/LilaShift-3.0>
- To find the commit for a given distributed version: open the
  matching release on that repository — its tag names the version and
  the release's `BUILD-INFO.json` attachment records the exact
  `source_commit`; the same commit is also reachable from the tag with
  `git log -1 <tag>` in a clone of the repository.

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

The corresponding source is provided with the release attachments on
the repository above, or can be freely downloaded from the addresses
in this document. Both routes provide the source that strictly
corresponds to the distributed binary.
