# Network Hub Packet Flow validation branch

This branch adds an opt-in iOS packet-tunnel target to the existing Network Hub. The standard 5.2.0 beta branch builds the basic compatibility app. The Packet Flow job compiles a separate candidate for development and device acceptance.

## Network path

1. The app constructs a bounded configuration from a selected node and a routing mode. The profile saved by `NETunnelProviderManager` contains the extension identifier. The node configuration travels in the launch options and the extension does not write it to disk.
2. `NEPacketTunnelProvider` applies public IPv4, IPv6 and DNS settings. `NEPacketTunnelFlow.readPackets` and `writePackets` move raw IP packets between the operating system and a bounded userspace queue.
3. The pinned sing-box core routes the packets using gVisor and native protocol implementations. The app reads connection status from `NEVPNConnection`. The traffic screen requests the extension’s measured counters while visible.
4. The provider observes network path changes and resets existing core network state when a different usable path is reported. iOS decides when to disconnect or relaunch an extension. A new start requires a configuration from the app.

### Signing and device validation

Use matching Apple development profiles that grant `com.apple.developer.networking.networkextension` with `packet-tunnel-provider` for both the app and `com.huami.gestultx.PacketTunnel`. The original share extension still uses the main app’s authorized App Group. Identifiers must match the profiles, including when re-signing. The build workflow compiles the candidate with signing disabled to check source and linkage. Only a signed device can validate permission, public packet forwarding and transition behavior. [Apple capability table](https://developer.apple.com/help/account/reference/supported-capabilities-ios/) · [Packet Tunnel Provider](https://developer.apple.com/documentation/networkextension/nepackettunnelprovider)

### Supported configuration inputs

The Go core registers VLESS, VMess, Trojan, Shadowsocks, Hysteria2, TUIC, SOCKS and HTTP outbounds. Import a supported sing-box JSON outbound to preserve protocol-specific fields. The initial URI converter also accepts common VLESS including Reality and Vision, Trojan, Shadowsocks, Hysteria2, TUIC, SOCKS5 and HTTP(S) configurations. Parameters outside the implemented conversion set produce an error. Clash/Mihomo nodes remain available for library management and export. Native JSON configuration validation rejects custom trust material and untrusted detours.

The route builder provides global direct, global proxy and a built-in domain list for rules. The rules preset routes private addresses, selected domestic services, selected banking and payments domains and Apple services directly. Custom domain and CIDR rules take priority over the built-in domain rules. Users can select DoH or DoT for DNS, with a direct DoH hostname bootstrap and a separately configured DNS path in proxy mode. The resolver and affected connections receive relevant network data. Rule matching is based on observable domains and addresses. Encrypted traffic is forwarded without interception.

### Evidence and remaining work

Linux integration tests exercise real TCP and UDP echo traffic through each side of the packet bridge using IPv4 and IPv6 and verify restart. These are host tests. Device-level IPv4 and IPv6 routing, VPN permissions, DoH leak testing, interoperability with real remote servers and application-specific checks remain separate acceptance items. Remote rule subscriptions, DNS filtering lists, automatic node ranking and failover are pending.

### Dependencies and redistribution

| Dependency | Pin | License |
| --- | --- | --- |
| sing-box | v1.14.7, commit `36c518d82febfc36a2ce65ab5557ab14948e9afa` | GPL-3.0-or-later with the upstream name and association condition |
| Go mobile binding tools | SagerNet gomobile v0.1.13 | BSD-3-Clause |
| Go runtime | Go 1.26.0 | BSD-3-Clause |
| sing-tun and gVisor | Exact releases in `NetworkHubTunnelCore/go.mod` and authenticated content in `go.sum` | GPL-3.0-or-later for sing-tun and Apache-2.0 for gVisor |

`build-network-hub-tunnel.sh` verifies dependency checksums before generating the device and simulator slices. A distribution of the full mode requires the corresponding source and build instructions, upstream notices, and a complete license audit for the actual linked dependency set. This branch does not publish a full-mode binary. [Upstream notices](https://github.com/SagerNet/sing-box/blob/v1.14.7/LICENSE)
