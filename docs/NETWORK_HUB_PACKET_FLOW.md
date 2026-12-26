# Network Hub Packet Flow validation branch

This branch adds an opt-in iOS packet-tunnel target to the existing Network Hub. The standard 5.2.0 beta branch builds the basic compatibility app. The Packet Flow job compiles a separate candidate for development and device acceptance.

## Network path

1. The app constructs a bounded configuration from a selected node and a routing mode. The profile saved by `NETunnelProviderManager` contains the extension identifier. The node configuration travels in the launch options and the extension does not write it to disk.
2. `NEPacketTunnelProvider` applies public IPv4, IPv6 and DNS settings. `NEPacketTunnelFlow.readPackets` and `writePackets` move raw IP packets between the operating system and a bounded userspace queue.
3. The pinned sing-box core routes the packets using gVisor and native protocol implementations. The app reads connection status from `NEVPNConnection`. The traffic screen requests measured packet counters and resident memory from the extension while visible. The core separately counts direct and proxy payload bytes and accepted rule matches. Counters hold no destination, address, credential or matched rule text.
4. The provider observes network path changes and resets existing core network state when a different usable path is reported. iOS decides when to disconnect or relaunch an extension. A new start requires a configuration from the app.

### Signing and device validation

Use matching Apple development profiles that grant `com.apple.developer.networking.networkextension` with `packet-tunnel-provider` for both the app and `com.huami.gestultx.PacketTunnel`. The original share extension still uses the main app’s authorized App Group. Identifiers must match the profiles, including when re-signing. The offline signature verifier checks each signed bundle, signing certificate, authorized entitlements and provisioning profile with macOS tools. A re-signing identity change can make the previous installation’s Keychain unavailable. Create an encrypted backup before reinstalling with a new identity. Its local fixtures exercise the entitlement, group and expiration checks. The build workflow compiles the candidate with signing disabled to check source and linkage. Only a signed device can validate permission, public packet forwarding and transition behavior. [Apple capability table](https://developer.apple.com/help/account/reference/supported-capabilities-ios/) · [Packet Tunnel Provider](https://developer.apple.com/documentation/networkextension/nepackettunnelprovider)

### Supported configuration inputs

The Go core registers VLESS, VMess, Trojan, Shadowsocks, Hysteria2, TUIC, SOCKS and HTTP outbounds. Import a supported sing-box JSON outbound to preserve protocol-specific fields. The initial URI converter also accepts common VLESS including Reality and Vision, Base64 VMess, Trojan, Shadowsocks, Hysteria2, TUIC, SOCKS5 and HTTP(S) configurations. Parameters outside the implemented conversion set produce an error. Common Clash/Mihomo YAML nodes for VLESS, VMess, Shadowsocks, Trojan, SOCKS5 and HTTP also convert when all connection options can be preserved. Native JSON configuration validation rejects custom trust material and untrusted detours.

The route builder provides global direct, global proxy and a built-in domain list for rules. The rules preset routes private addresses, selected domestic services, selected banking and payments domains and Apple services directly. Custom domain and CIDR rules take priority over the built-in domain rules. Users can choose DoH or DoT and select direct and proxy resolvers from six providers. Bootstrap hostname queries use direct Cloudflare DoH. The rules preset sends queries for protected services to the selected direct resolver, and other queries to the selected proxy resolver. The resolver and affected connections receive relevant network data. Rule matching is based on observable domains and addresses. Encrypted traffic is forwarded without interception.

### HTTPS rule sources

In Smart Rules, enter up to four source lines using `name=https://host/path.json`. Add `RULE-SET, name, DIRECT` to priority rules and connect. `GEOIP` accepts a CIDR-only source and `GEOSITE` accepts a domain-only source. A source must use the sing-box JSON source format and can contain domain, suffix, keyword and IPv4 or IPv6 CIDR rules. Each file is limited to 128 KiB and the core configuration must fit the 256 KiB launch message. Unsupported fields, duplicate IDs and unresolved references stop the connection setup with an error. Source URLs are held in the current screen and the app fetches them over HTTPS when connecting. The source receives that request’s egress IP.

在「智能分流」的「HTTPS 规则集来源」中，每行填写 `名称=https://地址/规则.json`，最多四个。在优先规则中填写 `RULE-SET, 名称, DIRECT` 等规则。GEOIP 使用只含 CIDR 的来源，GEOSITE 使用只含域名的来源。连接时刷新选定源，源站可见本次请求的出口 IP。域名、后缀、关键词、IPv4 和 IPv6 CIDR 可用。

### Evidence and remaining work

Linux integration tests exercise real TCP and UDP echo traffic through each side of the packet bridge using IPv4 and IPv6 and verify restart. Local protocol fixtures verify SOCKS5, HTTP, HTTPS, VLESS, Reality + Vision, VMess, Trojan, Shadowsocks, Shadowsocks 2022, Hysteria2 and TUIC. A TLS DNS fixture checks that blocked names stay local, allow-listed names reach the resolver and cached answers avoid a new upload. A loopback reachability fixture verifies that automatic routing prefers the working candidate. An authenticated SOCKS fixture verifies the explicit HTTPS probe fails when proxy credentials are wrong. These are host tests. A 500-round Linux run of the lifecycle and IPv4/IPv6 TCP/UDP fixtures completed in 32.025 seconds at 33,268 KiB peak Linux process RSS. Device-level IPv4 and IPv6 routing, VPN permissions, DoH leak testing, interoperability with real remote servers and application-specific checks remain separate acceptance items. The DNS filter accepts local domain allow and block lists. Allow-listed and protected domains take precedence. It handles queries arriving on the tunnel’s DNS path. Other encrypted DNS paths and in-app content require separate testing. From the active proxy view, an explicit check dials the selected proxy outbound to contact ipify.org and measures the HTTPS request. The service sees the proxy IP. The separate user-triggered HTTPS bandwidth tool samples the current system network path with 1 MB per upload or download request to Cloudflare. A rate requires a completed transfer and measured URLSession timing.

The basic tools also accept manually entered nodes and supported configuration files shared through the original Share extension. The app must open Network Hub once to publish its share recipient key. Shared payloads are encrypted before writing to the App Group and kept for at most 24 hours. Device authentication can lock Network Hub on backgrounding. HTTPS refreshes use ETag or Last-Modified when the provider supplies them.

Optional automatic selection accepts two to eight user-selected nodes. The core uses HTTPS reachability and measured latency with a 100 ms tolerance. It checks candidates at startup, after connection failures, and every five minutes while active. These are HTTPS samples, so they do not establish UDP service quality or a composite throughput score.

Scheduled rule and node subscription updates, regional and throughput ranking, system DNS leak checks and On-Demand credentials are pending.

### Dependencies and redistribution

| Dependency | Pin | License |
| --- | --- | --- |
| sing-box | v1.14.11, commit `dd41fd809165ededc39f55d8017713cc7a223b30` | GPL-3.0-or-later with the upstream name and association condition |
| Go mobile binding tools | SagerNet gomobile v0.1.13 | BSD-3-Clause |
| Go runtime | Go 1.26.11 | BSD-3-Clause |
| sing-tun and gVisor | Exact releases in `NetworkHubTunnelCore/go.mod` and authenticated content in `go.sum` | GPL-3.0-or-later for sing-tun and Apache-2.0 for gVisor |

`build-network-hub-tunnel.sh` verifies dependency checksums before generating the device and simulator slices. The inventory job writes a CycloneDX BOM and unmodified license or notice texts for all Go modules selected for iOS arm64, together with the Go toolchain notice. The distribution must include corresponding source and build instructions and preserve upstream notices. The inventory includes MPL-2.0 for yamux and Unlicense for aurora, as well as GPL, Apache, BSD and MIT constituents. It keeps the separate sing-box naming condition in the license text. This branch does not publish a full-mode binary. [Upstream notices](https://github.com/SagerNet/sing-box/blob/v1.14.11/LICENSE)

The pinned core dependency scan found zero reachable advisories and zero advisories in packages it imports. Go reported one module-level OpenPGP advisory in an unused package. See [GO-2026-5932](https://pkg.go.dev/vuln/GO-2026-5932).

The iOS core uses a small [sing-vmess correction](../NetworkHubTunnelCore/third_party/sing-vmess/UPSTREAM.md) for a pointer check failure encountered in the XTLS Vision fixture.

The IP diagnostics page can optionally check the public Tor Project exit list once an IPv4 egress address has been measured. It compares the downloaded list locally and labels the source and time. Other network classes and IP risk attributes require separate sources.

The candidate registers an Open Network Hub action in Shortcuts and routes it through the same app tab. It continues to require device authentication when Network Hub lock is enabled.

Subscription users may opt in to local notifications based on the most recent quota from the provider. The app schedules expiry notices and warns at 10% remaining data when measured values are available. The notification content omits subscription names and configuration. iOS controls delivery. Provider updates remain subject to the app’s foreground refresh behavior.
