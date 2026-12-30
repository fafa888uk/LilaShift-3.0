// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Yams

extension HubTunnelConfiguration {
    static func vmessJSONOutbound(_ node: HubNode, data: Data) throws -> [String: Any] {
        guard let values = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HubTunnelConfigurationError.unsupportedNode
        }
        // Tolerance-first: keys beyond the classic vmess share set
        // (extra fields generators add for their own clients) are
        // ignored instead of sinking the node; the ignored names are
        // surfaced by conversionWarnings(for:).
        guard let id = values["id"] as? String, !id.isEmpty else {
            throw HubTunnelConfigurationError.unsupportedParameter("id")
        }
        if ["1", "true"].contains(vmessField("allowInsecure", in: values).lowercased()) {
            throw HubTunnelConfigurationError.unsafeTLS
        }
        let alterID = vmessField("aid", in: values)
        let alter = Int(alterID.isEmpty ? "0" : alterID).flatMap { (0...65_535).contains($0) ? $0 : nil } ?? 0
        let cipher = vmessField("scy", in: values)
        let network = vmessField("net", in: values).lowercased()
        let header = vmessField("type", in: values)
        let path = vmessField("path", in: values)
        let host = vmessField("host", in: values)
        var transportOptions: [String: String] = ["type": network.isEmpty ? "tcp" : network]
        if !header.isEmpty && header != "none" { transportOptions["headertype"] = header }
        if !host.isEmpty { transportOptions["host"] = host }
        if !path.isEmpty { transportOptions[network == "grpc" ? "servicename" : "path"] = path }
        var result: [String: Any] = [
            "type": "vmess", "server": node.host, "server_port": Int(node.port), "uuid": id,
            "alter_id": alter, "security": cipher.isEmpty ? "auto" : cipher
        ]
        result["transport"] = try transport(&transportOptions)
        var tlsOptions: [String: String] = [:]
        for (key, target) in [("tls", "security"), ("sni", "sni"), ("alpn", "alpn"), ("fp", "fp")] {
            let value = vmessField(key, in: values)
            if !value.isEmpty { tlsOptions[target] = value }
        }
        result["tls"] = try tls(&tlsOptions, defaultEnabled: false)
        return result
    }

    /// A field stored with an unexpected JSON type reads as absent
    /// instead of failing the whole node.
    private static func vmessField(_ key: String, in values: [String: Any]) -> String {
        guard let value = values[key] else { return "" }
        if let text = value as? String { return text }
        if key == "allowInsecure", let flag = value as? Bool { return flag ? "true" : "false" }
        if ["aid", "v", "allowInsecure"].contains(key), let number = value as? NSNumber { return number.stringValue }
        return ""
    }

    static func clashOutbound(_ node: HubNode, origin: HubNodeOrigin) throws -> [String: Any] {
        let parsed = try HubSubscriptionParser.parse(Data(node.configuration.utf8))
        guard let verified = parsed.nodes.first, parsed.nodes.count == 1, verified.host == node.host,
              verified.port == node.port,
              let map = try Yams.compose(yaml: node.configuration)?.sequence?.first?.mapping else {
            throw HubTunnelConfigurationError.unsupportedNode
        }
        var fields: [String: Node] = [:]
        for (key, value) in map {
            // Non-string keys are not valid proxy fields; skip them
            // instead of sinking the node.
            guard let name = key.string else { continue }
            fields[name] = value
        }
        guard let type = try clashString("type", fields: &fields) else {
            throw HubTunnelConfigurationError.unsupportedNode
        }
        for key in ["name", "server", "port"] { fields.removeValue(forKey: key) }
        // udp:false is a real instruction (the exit cannot carry
        // UDP, e.g. a TCP-only SOCKS upstream), not an error: it maps
        // to the sing-box outbound "network" restriction below.
        // udp:true is the core default and needs no field.
        let udpDisabled = try clashFlag("udp", fields: &fields) == false
        if fields["dialer-proxy"] != nil { throw HubTunnelConfigurationError.chainedProxy }
        // TCP Fast Open and multipath-TCP are mihomo dialer hints with
        // no per-outbound equivalent in this tunnel build; they do not
        // change the negotiated protocol, so they are consumed here
        // instead of failing the whole node.
        _ = try clashFlag("tfo", fields: &fields)
        _ = try clashFlag("mptcp", fields: &fields)
        var result: [String: Any] = ["server": node.host, "server_port": Int(node.port)]
        switch type {
        case "vless", "vmess":
            result["type"] = type
            guard let uuid = try clashString("uuid", fields: &fields) else {
                throw HubTunnelConfigurationError.unsupportedParameter("uuid")
            }
            result["uuid"] = uuid
            if type == "vless" {
                result["flow"] = try clashString("flow", fields: &fields)
                if let encryption = try clashString("encryption", fields: &fields),
                   !encryption.isEmpty, encryption.lowercased() != "none" {
                    if encryption.lowercased().hasPrefix("mlkem768x25519plus") {
                        throw HubTunnelConfigurationError.unsupportedEncryption
                    }
                    throw HubTunnelConfigurationError.unsupportedParameter("encryption")
                }
            } else {
                result["security"] = try clashString("cipher", fields: &fields) ?? "auto"
                if let alterID = try clashString("alterId", fields: &fields) {
                    // A malformed alterId falls back to the default.
                    if let value = Int(alterID), (0...65_535).contains(value) {
                        result["alter_id"] = value
                    }
                }
            }
            // mihomo's xudp flag is the same switch as the explicit
            // packet-encoding field; the explicit field wins when both
            // are present.
            if let xudp = try clashFlag("xudp", fields: &fields), xudp {
                result["packet_encoding"] = "xudp"
            }
            if let encoding = try clashString("packet-encoding", fields: &fields),
               ["xudp", "packetaddr"].contains(encoding.lowercased()) {
                result["packet_encoding"] = encoding.lowercased()
            }
        case "ss":
            result["type"] = "shadowsocks"
            guard let method = try clashString("cipher", fields: &fields) else {
                throw HubTunnelConfigurationError.unsupportedParameter("cipher")
            }
            guard let ssPassword = try clashString("password", fields: &fields) else {
                throw HubTunnelConfigurationError.unsupportedParameter("password")
            }
            result["method"] = method
            result["password"] = ssPassword
            if let plugin = try clashString("plugin", fields: &fields) {
                let converted = try clashShadowsocksPlugin(plugin, fields: &fields)
                result["plugin"] = converted.0
                result["plugin_opts"] = converted.1
            } else {
                // plugin-opts without its plugin is inert; drop it.
                fields.removeValue(forKey: "plugin-opts")
            }
        case "trojan":
            result["type"] = "trojan"
            guard let trojanPassword = try clashString("password", fields: &fields) else {
                throw HubTunnelConfigurationError.unsupportedParameter("password")
            }
            result["password"] = trojanPassword
        case "hysteria2":
            result["type"] = "hysteria2"
            guard let hy2Password = try clashString("password", fields: &fields) else {
                throw HubTunnelConfigurationError.unsupportedParameter("password")
            }
            result["password"] = hy2Password
            if let obfs = try clashString("obfs", fields: &fields) {
                guard obfs == "salamander",
                      let obfsPassword = try clashString("obfs-password", fields: &fields) else {
                    throw HubTunnelConfigurationError.unsupportedParameter("obfs")
                }
                result["obfs"] = ["type": obfs, "password": obfsPassword]
            } else {
                fields.removeValue(forKey: "obfs-password")
            }
            // mihomo port hopping: ports: "443,8443,20000-30000" with
            // an optional hop-interval, same shape as the URI path.
            if let ports = try clashString("ports", fields: &fields) {
                let ranges = ports.split(separator: ",").map { part -> String in
                    part.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "-", with: ":")
                }.filter { !$0.isEmpty }
                if !ranges.isEmpty { result["server_ports"] = ranges }
            }
            if let hop = try clashString("hop-interval", fields: &fields),
               let duration = singBoxDuration(hop) {
                result["hop_interval"] = duration
            }
            if let up = try clashString("up", fields: &fields), let value = Int(up), value > 0 {
                result["up_mbps"] = value
            }
            if let down = try clashString("down", fields: &fields), let value = Int(down), value > 0 {
                result["down_mbps"] = value
            }
        case "tuic":
            result["type"] = "tuic"
            guard let tuicUUID = try clashString("uuid", fields: &fields) else {
                throw HubTunnelConfigurationError.unsupportedParameter("uuid")
            }
            guard let tuicPassword = try clashString("password", fields: &fields) else {
                throw HubTunnelConfigurationError.unsupportedParameter("password")
            }
            result["uuid"] = tuicUUID
            result["password"] = tuicPassword
            result["congestion_control"] = try clashString("congestion-controller", fields: &fields)
            result["udp_relay_mode"] = try clashString("udp-relay-mode", fields: &fields)
            if let heartbeat = try clashString("heartbeat-interval", fields: &fields) {
                // mihomo's heartbeat-interval is milliseconds; a bare
                // number converts as ms, a unit-suffixed value passes
                // through the duration normalizer.
                if let milliseconds = Int(heartbeat), milliseconds >= 0 {
                    result["heartbeat"] = milliseconds % 1000 == 0
                        ? "\(milliseconds / 1000)s" : "\(milliseconds)ms"
                } else if let duration = singBoxDuration(heartbeat) {
                    result["heartbeat"] = duration
                }
            }
        case "socks5", "http":
            result["type"] = type == "socks5" ? "socks" : "http"
            if type == "socks5" { result["version"] = "5" }
            result["username"] = try clashString("username", fields: &fields)
            result["password"] = try clashString("password", fields: &fields)
        case "wireguard":
            // mihomo wireguard proxy -> sing-box WireGuard
            // endpoint (same shape wireguardEndpoint builds for
            // URI links; outbound() routes it to "endpoints").
            // The import whitelist always accepted these nodes
            // but the converter had no branch, so they imported
            // and then failed at connect time.
            guard let privateKey = try clashString("private-key", fields: &fields),
                  HubSubscriptionParser.base64(privateKey)?.count == 32 else {
                throw HubTunnelConfigurationError.unsupportedParameter("private-key")
            }
            guard let publicKey = try clashString("public-key", fields: &fields),
                  HubSubscriptionParser.base64(publicKey)?.count == 32 else {
                throw HubTunnelConfigurationError.unsupportedParameter("public-key")
            }
            var addresses: [String] = []
            if let ip = try clashString("ip", fields: &fields) { addresses.append(ip) }
            if let ipv6 = try clashString("ipv6", fields: &fields) { addresses.append(ipv6) }
            guard !addresses.isEmpty else {
                throw HubTunnelConfigurationError.unsupportedParameter("ip")
            }
            var peer: [String: Any] = [
                "address": node.host, "port": Int(node.port),
                "public_key": publicKey,
                "allowed_ips": ["0.0.0.0/0", "::/0"]
            ]
            if let interval = fields.removeValue(forKey: "persistent-keepalive") {
                guard let seconds = interval.int ?? Int(interval.string ?? ""), (0...65535).contains(seconds) else {
                    throw HubTunnelConfigurationError.unsupportedParameter("persistent-keepalive")
                }
                peer["persistent_keepalive_interval"] = seconds
            }
            if let psk = try clashString("pre-shared-key", fields: &fields) {
                guard HubSubscriptionParser.base64(psk)?.count == 32 else {
                    throw HubTunnelConfigurationError.unsupportedParameter("pre-shared-key")
                }
                peer["pre_shared_key"] = psk
            }
            if let reservedNode = fields.removeValue(forKey: "reserved") {
                var bytes: [Int] = []
                if let sequence = reservedNode.sequence {
                    for item in sequence {
                        if let value = item.int { bytes.append(value) }
                    }
                } else if let text = reservedNode.string {
                    bytes = text.split(separator: ",").map {
                        Int($0.trimmingCharacters(in: .whitespaces)) ?? -1
                    }
                }
                // A malformed reserved list drops the hint; the
                // peer still connects without it.
                if bytes.count == 3, bytes.allSatisfy({ (0...255).contains($0) }) {
                    peer["reserved"] = bytes
                }
            }
            result.removeValue(forKey: "server")
            result.removeValue(forKey: "server_port")
            result["type"] = "wireguard"
            result["address"] = addresses
            result["private_key"] = privateKey
            result["peers"] = [peer]
            if let mtuNode = fields.removeValue(forKey: "mtu"),
               let value = mtuNode.int, (576...9000).contains(value) {
                result["mtu"] = value
            }
        case "anytls":
            // mihomo anytls proxy -> sing-box anytls outbound
            // (same fields the URI branch consumes). TLS is
            // mandatory for anytls; clashTLS defaults it on
            // for this type below.
            result["type"] = "anytls"
            guard let anytlsPassword = try clashString("password", fields: &fields) else {
                throw HubTunnelConfigurationError.unsupportedParameter("password")
            }
            result["password"] = anytlsPassword
            for (source, target) in [("idle-session-check-interval", "idle_session_check_interval"),
                                     ("idle-session-timeout", "idle_session_timeout")] {
                if let raw = try clashString(source, fields: &fields),
                   let duration = singBoxDuration(raw) {
                    result[target] = duration
                }
            }
            if let raw = try clashString("min-idle-session", fields: &fields),
               let value = Int(raw), value >= 0 {
                result["min_idle_session"] = value
            }
        case "ssh":
            result["type"] = "ssh"
            guard let sshUser = try clashString("username", fields: &fields) else {
                throw HubTunnelConfigurationError.unsupportedParameter("username")
            }
            result["user"] = sshUser
            result["password"] = try clashString("password", fields: &fields)
            result["private_key"] = try clashString("private-key", fields: &fields)
            result["private_key_passphrase"] = try clashString("private-key-passphrase", fields: &fields)
            if let hostKey = fields.removeValue(forKey: "host-key") {
                if let entries = hostKey.sequence {
                    result["host_key"] = entries.compactMap(\.string)
                } else if let single = hostKey.string {
                    result["host_key"] = [single]
                }
            }
        case "naive":
            throw HubTunnelConfigurationError.unsupportedProtocol("NaiveProxy")
        case "ssr":
            throw HubTunnelConfigurationError.unsupportedProtocol("SSR（ShadowsocksR）")
        case "hysteria":
            throw HubTunnelConfigurationError.unsupportedProtocol("Hysteria v1")
        default:
            throw HubTunnelConfigurationError.unsupportedProtocol(type)
        }
        if let smux = fields.removeValue(forKey: "smux"), let multiplex = try clashSMUX(smux) {
            result["multiplex"] = multiplex
        }
        if type != "ss", type != "wireguard", type != "ssh" {
            result["tls"] = try clashTLS(type: type, fields: &fields, origin: origin)
            if ["vless", "vmess", "trojan"].contains(type) {
                result["transport"] = try clashTransport(fields: &fields)
            }
        }
        if udpDisabled { result["network"] = "tcp" }
        // Tolerance-first: fields left over after every branch has
        // consumed what it knows are client-local hints or fields
        // with no sing-box equivalent. They no longer sink the node;
        // conversionWarnings(for:) surfaces their names.
        return result
    }

    /// mihomo smux block -> sing-box multiplex. A disabled block is
    /// inert and dropped. The enabled subset maps field for field,
    /// including brutal rate limiting (sing-box carries it as
    /// multiplex.brutal). Unknown sub-keys and mihomo's only-tcp
    /// hint have no equivalent and are ignored.
    private static func clashSMUX(_ raw: Node) throws -> [String: Any]? {
        guard let map = raw.mapping else { return nil }
        var fields: [String: Node] = [:]
        for (key, value) in map {
            guard let name = key.string else { continue }
            fields[name] = value
        }
        guard try clashFlag("enabled", fields: &fields) == true else { return nil }
        var result: [String: Any] = ["enabled": true]
        if let proto = try clashString("protocol", fields: &fields) {
            guard ["smux", "yamux", "h2mux"].contains(proto.lowercased()) else { return nil }
            result["protocol"] = proto.lowercased()
        }
        for (source, target) in [("max-connections", "max_connections"), ("min-streams", "min_streams"),
                                 ("max-streams", "max_streams")] {
            if let entry = fields.removeValue(forKey: source), let value = entry.int, value > 0 {
                result[target] = value
            }
        }
        if let padding = try clashFlag("padding", fields: &fields) { result["padding"] = padding }
        _ = try clashFlag("statistic", fields: &fields)
        _ = try clashFlag("only-tcp", fields: &fields)
        if let brutal = fields.removeValue(forKey: "brutal-opts"), let brutalMap = brutal.mapping {
            var brutalFields: [String: Node] = [:]
            for (key, value) in brutalMap {
                if let name = key.string { brutalFields[name] = value }
            }
            if try clashFlag("enabled", fields: &brutalFields) == true {
                var converted: [String: Any] = ["enabled": true]
                if let up = brutalFields["up"]?.int { converted["up_mbps"] = up }
                if let down = brutalFields["down"]?.int { converted["down_mbps"] = down }
                result["brutal"] = converted
            }
        }
        return result
    }

    private static func clashTLS(type: String, fields: inout [String: Node], origin: HubNodeOrigin) throws -> [String: Any]? {
        // Scoped allowance (see HubNodeOrigin): a Hysteria2 node owned
        // by the built-in free subscription may keep skip-cert-verify
        // as tls.insecure; every other type and source keeps the
        // refusal. The flag is consumed either way.
        let skipVerify = try clashFlag("skip-cert-verify", fields: &fields) == true
        if skipVerify, !(origin == .presetFreeSubscription && type == "hysteria2") {
            throw HubTunnelConfigurationError.unsafeTLS
        }
        var options: [String: String] = [:]
        // A reality-opts block implies TLS even when the tls flag
        // itself is absent or false in the source config.
        let hasReality = fields["reality-opts"] != nil
        let usesTLS = try clashFlag("tls", fields: &fields)
            ?? (["trojan", "hysteria2", "tuic", "anytls"].contains(type) || hasReality)
        if ["trojan", "hysteria2", "tuic", "anytls"].contains(type) && !usesTLS && !hasReality {
            throw HubTunnelConfigurationError.unsafeTLS
        }
        if usesTLS || hasReality { options["security"] = "tls" }
        // servername and sni are two spellings of the same field;
        // when both appear, servername wins instead of failing.
        let serverName = try clashString("servername", fields: &fields)
        let sni = try clashString("sni", fields: &fields)
        options["sni"] = serverName ?? sni
        options["fp"] = try clashString("client-fingerprint", fields: &fields)
            ?? (try clashString("fingerprint", fields: &fields))
        if let alpn = fields.removeValue(forKey: "alpn") {
            // Accept a sequence or a single (possibly comma-joined)
            // string; empty entries are dropped.
            var entries: [String] = []
            if let sequence = alpn.sequence {
                entries = sequence.compactMap(\.string)
            } else if let single = alpn.string {
                entries = single.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            }
            entries = entries.filter { !$0.isEmpty }
            if !entries.isEmpty { options["alpn"] = entries.joined(separator: ",") }
        }
        if let reality = fields.removeValue(forKey: "reality-opts"), let map = reality.mapping {
            // Extra keys inside reality-opts (generator extensions)
            // are ignored; only public-key / short-id are load-bearing.
            var realityFields: [String: Node] = [:]
            for (key, value) in map {
                if let name = key.string { realityFields[name] = value }
            }
            options["security"] = "reality"
            options["pbk"] = try clashString("public-key", fields: &realityFields)
            options["sid"] = try clashString("short-id", fields: &realityFields)
        }
        var converted = try tls(&options, defaultEnabled: false)
        if skipVerify {
            // Only reachable for the preset Hysteria2 allowance above.
            var value = converted ?? ["enabled": true]
            value["insecure"] = true
            converted = value
        }
        return converted
    }

    private static func clashTransport(fields: inout [String: Node]) throws -> [String: Any]? {
        var options: [String: String] = [:]
        let network = try clashString("network", fields: &fields) ?? "tcp"
        options["type"] = network
        var wsExtraHeaders: [String: String] = [:]
        if let ws = fields.removeValue(forKey: "ws-opts") {
            if network == "ws", let map = ws.mapping {
                var wsFields: [String: Node] = [:]
                for (key, value) in map {
                    if let name = key.string { wsFields[name] = value }
                }
                // Unknown ws-opts sub-keys are ignored, not fatal.
                if wsFields["v2ray-http-upgrade"]?.bool == true {
                    options["type"] = "httpupgrade"
                }
                _ = wsFields.removeValue(forKey: "v2ray-http-upgrade")
                _ = wsFields.removeValue(forKey: "v2ray-http-upgrade-fast-open")
                if let path = wsFields.removeValue(forKey: "path")?.string {
                    options["path"] = path
                }
                if let headers = wsFields.removeValue(forKey: "headers")?.mapping {
                    for (key, value) in headers {
                        guard let name = key.string, let text = value.string else { continue }
                        if name.lowercased() == "host" {
                            options["host"] = text
                        } else {
                            wsExtraHeaders[name] = text
                        }
                    }
                }
                if let early = wsFields.removeValue(forKey: "max-early-data")?.int {
                    options["maxearlydata"] = String(early)
                }
                if let headerName = wsFields.removeValue(forKey: "early-data-header-name")?.string {
                    options["earlydataheadername"] = headerName
                }
            }
        }
        if let h2 = fields.removeValue(forKey: "h2-opts") ?? fields.removeValue(forKey: "http-opts") {
            if ["h2", "http"].contains(network), let map = h2.mapping {
                options["type"] = "http"
                if let path = map.first(where: { $0.key.string == "path" })?.value.string {
                    options["path"] = path
                }
                if let host = map.first(where: { $0.key.string == "host" })?.value {
                    if let entries = host.sequence {
                        let names = entries.compactMap(\.string).filter { !$0.isEmpty }
                        if !names.isEmpty { options["host"] = names.joined(separator: ",") }
                    } else if let value = host.string {
                        options["host"] = value
                    }
                }
            }
        }
        if let grpc = fields.removeValue(forKey: "grpc-opts") {
            if network == "grpc", let map = grpc.mapping {
                // grpc-user-agent has no sing-box equivalent and is
                // dropped; a missing service name uses the default.
                if let name = map.first(where: { $0.key.string == "grpc-service-name" })?.value.string {
                    options["servicename"] = name
                }
            }
        }
        var value = try transport(&options)
        // sing-box ws transports carry arbitrary headers; merge the
        // ones beyond Host that the string-option path cannot hold.
        if !wsExtraHeaders.isEmpty, value?["type"] as? String == "ws" {
            var headers = value?["headers"] as? [String: String] ?? [:]
            for (name, text) in wsExtraHeaders where headers[name] == nil {
                headers[name] = text
            }
            value?["headers"] = headers
        }
        return value
    }

    /// Clash ss plugin form: plugin: obfs|v2ray-plugin with a plugin-opts
    /// map. Converted to the SIP003 strings sing-box expects; unknown
    /// plugins or option keys stay rejected.
    private static func clashShadowsocksPlugin(
        _ plugin: String, fields: inout [String: Node]
    ) throws -> (String, String?) {
        var opts: [String: String] = [:]
        if let raw = fields.removeValue(forKey: "plugin-opts"), let map = raw.mapping {
            for (key, value) in map {
                guard let name = key.string else { continue }
                if let text = value.string { opts[name] = text }
                else if let flag = value.bool { opts[name] = flag ? "true" : "false" }
                else if let number = value.int { opts[name] = String(number) }
            }
        }
        switch plugin.lowercased() {
        case "obfs":
            // Unknown option keys are generator extensions; only
            // mode/host take part in the SIP003 string.
            var parts: [String] = []
            if let mode = opts["mode"], ["http", "tls"].contains(mode) {
                parts.append("obfs=" + mode)
            }
            if let host = opts["host"] { parts.append("obfs-host=" + host) }
            return ("obfs-local", parts.isEmpty ? nil : parts.joined(separator: ";"))
        case "v2ray-plugin":
            if opts["skip-cert-verify"] == "true" { throw HubTunnelConfigurationError.unsafeTLS }
            var parts: [String] = []
            if let mode = opts["mode"] { parts.append("mode=" + mode) }
            if opts["tls"] == "true" { parts.append("tls") }
            if let host = opts["host"] { parts.append("host=" + host) }
            if let path = opts["path"] { parts.append("path=" + path) }
            if let mux = opts["mux"] { parts.append("mux=" + mux) }
            return ("v2ray-plugin", parts.isEmpty ? nil : parts.joined(separator: ";"))
        default:
            // An unknown plugin changes the wire format; refuse by
            // name instead of connecting without the obfuscation.
            throw HubTunnelConfigurationError.unsupportedParameter("plugin")
        }
    }

    /// Reads a scalar field tolerantly: strings pass through, and
    /// numbers/booleans YAML parsed as non-strings (an unquoted
    /// numeric short-id or password is the classic case) are coerced
    /// to their textual form. Empty strings and non-scalar values
    /// read as absent instead of failing the node.
    private static func clashString(_ key: String, fields: inout [String: Node]) throws -> String? {
        guard let entry = fields.removeValue(forKey: key) else { return nil }
        if let value = entry.string { return value.isEmpty ? nil : value }
        if let value = entry.int { return String(value) }
        if let value = entry.bool { return value ? "true" : "false" }
        return nil
    }

    private static func clashFlag(_ key: String, fields: inout [String: Node]) throws -> Bool? {
        guard let entry = fields.removeValue(forKey: key) else { return nil }
        if let value = entry.bool { return value }
        if let value = entry.int { return value != 0 }
        if let value = entry.string {
            if ["true", "1", "yes"].contains(value.lowercased()) { return true }
            if ["false", "0", "no"].contains(value.lowercased()) { return false }
        }
        return nil
    }
}
