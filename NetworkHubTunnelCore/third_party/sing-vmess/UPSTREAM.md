# sing-vmess source and LilaShift changes

The source is from SagerNet sing-vmess `v0.2.9-0.20261130040717-f97239c0f17e` and retains its upstream GPL-3.0-or-later license and copyright. The vendored files are required for the mobile build.

In `vless/vision.go` and `vless/vision_utls.go`, LilaShift preserves the Go pointer for XTLS Vision buffer accesses, uses `unsafe.Add` for interior pointers and checks the buffer field types before access. Passing a pointer address through an integer previously failed Go's checkptr validation with the race detector enabled. Vision still relies on the upstream Go and uTLS buffer layout. The pinned toolchain and loopback compatibility tests track this dependency.

[Upstream source](https://github.com/SagerNet/sing-vmess/tree/f97239c0f17e)

The original Go module content had checksum `h1:jrWUeEsBpvIs3fSVfXUfLy3UbN0jPfgEqZbpptaLTiA=`. The vendored revision and local patch are covered by this repository’s Git tree.
