// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Yams

extension HubTunnelConfiguration {
    static func vmessJSONOutbound(_ node: HubNode, data: Data) throws -> [String: Any] {
        guard let values = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HubTunnelConfigurationError.unrecognizedParameter
        }
        if let extra = Set(values.keys).subtracting(["v", "ps", "add", "port", "id", "aid", "net", "type",
                                                     "host", "path", "tls", "sni", "alpn", "fp", "scy",
                                                     "allowInsecure"]).sorted().first {
            throw HubTunnelConfigurationError.unsupportedParameter(extra)
        }
        guard let id = values["id"] as? String,
              ["", "2"].contains(try vmessField("v", in: values)),
              ["", "false", "0"].contains(try vmessField("allowInsecure", in: values)) else {
            throw HubTunnelConfigurationError.unrecognizedParameter
        }
        let alterID = try vmessField("aid", in: values)
        guard let alter = Int(alterID.isEmpty ? "0" : alterID), (0...65_535).contains(alter) else {
            throw HubTunnelConfigurationError.unrecognizedParameter
        }
        let cipher = try vmessField("scy", in: values)
        let network = try vmessField("net", in: values).lowercased()
        let header = try vmessField("type", in: values)
        let path = try vmessField("path", in: values)
        let host = try vmessField("host", in: values)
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
            let value = try vmessField(key, in: values)
            if !value.isEmpty { tlsOptions[target] = value }
        }
        result["tls"] = try tls(&tlsOptions, defaultEnabled: false)
        guard transportOptions.isEmpty, tlsOptions.isEmpty else {
            throw HubTunnelConfigurationError.unrecognizedParameter
        }
        return result
    }

    private static func vmessField(_ key: String, in values: [String: Any]) throws -> String {
        guard let value = values[key] else { return "" }
        if let text = value as? String { return text }
        if key == "allowInsecure", let flag = value as? Bool { return flag ? "true" : "false" }
        if ["aid", "v", "allowInsecure"].contains(key), let number = value as? NSNumber { return number.stringValue }
        throw HubTunnelConfigurationError.unrecognizedParameter
    }

    static func clashOutbound(_ node: HubNode) throws -> [String: Any] {
        let parsed = try HubSubscriptionParser.parse(Data(node.configuration.utf8))
        guard let verified = parsed.nodes.first, parsed.nodes.count == 1, verified.host == node.host,
              verified.port == node.port,
              let map = try Yams.compose(yaml: node.configuration)?.sequence?.first?.mapping else {
            throw HubTunnelConfigurationError.unsupportedNode
        }
        var fields: [String: Node] = [:]
        for (key, value) in map {
            guard let name = key.string else { throw HubTunnelConfigurationError.unrecognizedParameter }
            fields[name] = value
        }
        guard let type = try clashString("type", fields: &fields) else {
            throw HubTunnelConfigurationError.unsupportedNode
        }
        for key in ["name", "server", "port"] { fields.removeValue(forKey: key) }
        // This preference disables UDP on some Clash clients and cannot be dropped.
        if fields["udp"] != nil, try clashFlag("udp", fields: &fields) != true {
            throw HubTunnelConfigurationError.unrecognizedParameter
        }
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
            result["uuid"] = try clashString("uuid", fields: &fields)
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
                    guard let value = Int(alterID), (0...65_535).contains(value) else {
                        throw HubTunnelConfigurationError.unrecognizedParameter
                    }
                    result["alter_id"] = value
                }
            }
            // mihomo's xudp flag is the same switch as the explicit
            // packet-encoding field; the explicit field wins when both
            // are present.
            if let xudp = try clashFlag("xudp", fields: &fields), xudp {
                result["packet_encoding"] = "xudp"
            }
            if let encoding = try clashString("packet-encoding", fields: &fields) {
                guard ["xudp", "packetaddr"].contains(encoding.lowercased()) else {
                    throw HubTunnelConfigurationError.unrecognizedParameter
                }
                result["packet_encoding"] = encoding.lowercased()
            }
        case "ss":
            result["type"] = "shadowsocks"
            result["method"] = try clashString("cipher", fields: &fields)
            result["password"] = try clashString("password", fields: &fields)
            if let plugin = try clashString("plugin", fields: &fields) {
                let converted = try clashShadowsocksPlugin(plugin, fields: &fields)
                result["plugin"] = converted.0
                result["plugin_opts"] = converted.1
            } else if fields["plugin-opts"] != nil {
                throw HubTunnelConfigurationError.unrecognizedParameter
            }
        case "trojan":
            result["type"] = "trojan"
            result["password"] = try clashString("password", fields: &fields)
        case "hysteria2":
            result["type"] = "hysteria2"
            result["password"] = try clashString("password", fields: &fields)
            if let obfs = try clashString("obfs", fields: &fields) {
                guard obfs == "salamander",
                      let obfsPassword = try clashString("obfs-password", fields: &fields) else {
                    throw HubTunnelConfigurationError.unrecognizedParameter
                }
                result["obfs"] = ["type": obfs, "password": obfsPassword]
            } else if fields["obfs-password"] != nil {
                throw HubTunnelConfigurationError.unrecognizedParameter
            }
        case "tuic":
            result["type"] = "tuic"
            result["uuid"] = try clashString("uuid", fields: &fields)
            result["password"] = try clashString("password", fields: &fields)
            result["congestion_control"] = try clashString("congestion-controller", fields: &fields)
            result["udp_relay_mode"] = try clashString("udp-relay-mode", fields: &fields)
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
                        guard let value = item.int else {
                            throw HubTunnelConfigurationError.unsupportedParameter("reserved")
                        }
                        bytes.append(value)
                    }
                } else if let text = reservedNode.string {
                    bytes = text.split(separator: ",").map {
                        Int($0.trimmingCharacters(in: .whitespaces)) ?? -1
                    }
                }
                guard bytes.count == 3, bytes.allSatisfy({ (0...255).contains($0) }) else {
                    throw HubTunnelConfigurationError.unsupportedParameter("reserved")
                }
                peer["reserved"] = bytes
            }
            result.removeValue(forKey: "server")
            result.removeValue(forKey: "server_port")
            result["type"] = "wireguard"
            result["address"] = addresses
            result["private_key"] = privateKey
            result["peers"] = [peer]
            if let mtuNode = fields.removeValue(forKey: "mtu") {
                guard let value = mtuNode.int, (576...9000).contains(value) else {
                    throw HubTunnelConfigurationError.unsupportedParameter("mtu")
                }
                result["mtu"] = value
            }
        case "anytls":
            // mihomo anytls proxy -> sing-box anytls outbound
            // (same fields the URI branch consumes). TLS is
            // mandatory for anytls; clashTLS defaults it on
            // for this type below.
            result["type"] = "anytls"
            result["password"] = try clashString("password", fields: &fields)
            for (source, target) in [("idle-session-check-interval", "idle_session_check_interval"),
                                     ("idle-session-timeout", "idle_session_timeout")] {
                if let raw = try clashString(source, fields: &fields) {
                    guard let duration = singBoxDuration(raw) else {
                        throw HubTunnelConfigurationError.unsupportedParameter(target)
                    }
                    result[target] = duration
                }
            }
            if let raw = try clashString("min-idle-session", fields: &fields) {
                guard let value = Int(raw), value >= 0 else {
                    throw HubTunnelConfigurationError.unsupportedParameter("min_idle_session")
                }
                result["min_idle_session"] = value
            }
        default:
            throw HubTunnelConfigurationError.unsupportedNode
        }
        if let smux = fields.removeValue(forKey: "smux"), let multiplex = try clashSMUX(smux) {
            result["multiplex"] = multiplex
        }
        if type != "ss", type != "wireguard" {
            result["tls"] = try clashTLS(type: type, fields: &fields)
            if ["vless", "vmess", "trojan"].contains(type) {
                result["transport"] = try clashTransport(fields: &fields)
            }
        }
        guard fields.isEmpty else {
            throw HubTunnelConfigurationError.unsupportedParameter(fields.keys.sorted().first ?? "")
        }
        return result
    }

    /// mihomo smux block -> sing-box multiplex. A disabled block is
    /// inert and dropped. The enabled subset maps field for field;
    /// brutal-opts (rate-limited smux) and only-tcp have no sing-box
    /// equivalent and are rejected by name instead of being silently
    /// dropped, which would change the connection's behaviour.
    private static func clashSMUX(_ raw: Node) throws -> [String: Any]? {
        guard let map = raw.mapping else { throw HubTunnelConfigurationError.unrecognizedParameter }
        var fields: [String: Node] = [:]
        for (key, value) in map {
            guard let name = key.string else { throw HubTunnelConfigurationError.unrecognizedParameter }
            fields[name] = value
        }
        let known: Set<String> = ["enabled", "protocol", "max-connections", "min-streams", "max-streams",
                                  "padding", "statistic", "only-tcp", "brutal-opts"]
        if let unknown = fields.keys.filter({ !known.contains($0) }).sorted().first {
            throw HubTunnelConfigurationError.unsupportedParameter("smux.\(unknown)")
        }
        guard try clashFlag("enabled", fields: &fields) == true else { return nil }
        var result: [String: Any] = ["enabled": true]
        if let proto = try clashString("protocol", fields: &fields) {
            guard ["smux", "yamux", "h2mux"].contains(proto.lowercased()) else {
                throw HubTunnelConfigurationError.unsupportedParameter("smux.protocol")
            }
            result["protocol"] = proto.lowercased()
        }
        for (source, target) in [("max-connections", "max_connections"), ("min-streams", "min_streams"),
                                 ("max-streams", "max_streams")] {
            if let entry = fields.removeValue(forKey: source) {
                guard let value = entry.int, value > 0 else {
                    throw HubTunnelConfigurationError.unsupportedParameter("smux.\(source)")
                }
                result[target] = value
            }
        }
        if let padding = try clashFlag("padding", fields: &fields) { result["padding"] = padding }
        _ = try clashFlag("statistic", fields: &fields)
        if let onlyTCP = try clashFlag("only-tcp", fields: &fields), onlyTCP {
            throw HubTunnelConfigurationError.unsupportedParameter("smux.only-tcp")
        }
        if let brutal = fields.removeValue(forKey: "brutal-opts") {
            guard brutal.mapping != nil,
                  brutal.mapping?.contains(where: { $0.key.string == "enabled" && $0.value.bool == true }) != true else {
                throw HubTunnelConfigurationError.unsupportedParameter("smux.brutal-opts")
            }
        }
        return result
    }

    private static func clashTLS(type: String, fields: inout [String: Node]) throws -> [String: Any]? {
        if try clashFlag("skip-cert-verify", fields: &fields) == true { throw HubTunnelConfigurationError.unsafeTLS }
        let usesTLS = try clashFlag("tls", fields: &fields) ?? (["trojan", "hysteria2", "tuic", "anytls"].contains(type))
        if ["trojan", "hysteria2", "tuic", "anytls"].contains(type) && !usesTLS {
            throw HubTunnelConfigurationError.unsafeTLS
        }
        var options: [String: String] = [:]
        if usesTLS { options["security"] = "tls" }
        let serverName = try clashString("servername", fields: &fields)
        let sni = try clashString("sni", fields: &fields)
        guard serverName == nil || sni == nil || serverName == sni else {
            throw HubTunnelConfigurationError.unrecognizedParameter
        }
        options["sni"] = serverName ?? sni
        options["fp"] = try clashString("client-fingerprint", fields: &fields)
        if let alpn = fields.removeValue(forKey: "alpn") {
            guard let entries = alpn.sequence, !entries.isEmpty, entries.allSatisfy({ $0.string?.isEmpty == false }) else {
                throw HubTunnelConfigurationError.unrecognizedParameter
            }
            options["alpn"] = entries.compactMap(\.string).joined(separator: ",")
        }
        if let reality = fields.removeValue(forKey: "reality-opts") {
            guard usesTLS, let map = reality.mapping,
                  map.allSatisfy({ ["public-key", "short-id"].contains($0.key.string ?? "") }) else {
                throw HubTunnelConfigurationError.unrecognizedParameter
            }
            options["security"] = "reality"
            options["pbk"] = reality["public-key"]?.string
            if let shortID = reality["short-id"] {
                guard let value = shortID.string else { throw HubTunnelConfigurationError.unrecognizedParameter }
                options["sid"] = value
            }
        }
        let value = try tls(&options, defaultEnabled: false)
        guard options.isEmpty else { throw HubTunnelConfigurationError.unrecognizedParameter }
        return value
    }

    private static func clashTransport(fields: inout [String: Node]) throws -> [String: Any]? {
        var options: [String: String] = [:]
        let network = try clashString("network", fields: &fields) ?? "tcp"
        options["type"] = network
        if let ws = fields.removeValue(forKey: "ws-opts") {
            guard network == "ws", let map = ws.mapping,
                  map.allSatisfy({ ["path", "headers", "max-early-data", "early-data-header-name",
                                    "v2ray-http-upgrade", "v2ray-http-upgrade-fast-open"].contains($0.key.string ?? "") }) else {
                throw HubTunnelConfigurationError.unrecognizedParameter
            }
            if let upgrade = ws["v2ray-http-upgrade"] {
                guard let flag = upgrade.bool else { throw HubTunnelConfigurationError.unrecognizedParameter }
                if flag { options["type"] = "httpupgrade" }
            }
            if let fastOpen = ws["v2ray-http-upgrade-fast-open"] {
                guard fastOpen.bool != nil else { throw HubTunnelConfigurationError.unrecognizedParameter }
            }
            if let path = ws["path"] {
                guard let value = path.string else { throw HubTunnelConfigurationError.unrecognizedParameter }
                options["path"] = value
            }
            if let headers = ws["headers"] {
                guard let map = headers.mapping, map.count == 1, let entry = map.first,
                      entry.key.string?.lowercased() == "host", let host = entry.value.string else {
                    throw HubTunnelConfigurationError.unrecognizedParameter
                }
                options["host"] = host
            }
            if let early = ws["max-early-data"] {
                guard let count = early.int, (0...65_535).contains(count) else {
                    throw HubTunnelConfigurationError.unrecognizedParameter
                }
                options["maxearlydata"] = String(count)
            }
            if let headerName = ws["early-data-header-name"] {
                guard let value = headerName.string, !value.isEmpty else {
                    throw HubTunnelConfigurationError.unrecognizedParameter
                }
                options["earlydataheadername"] = value
            }
        }
        if let h2 = fields.removeValue(forKey: "h2-opts") ?? fields.removeValue(forKey: "http-opts") {
            guard ["h2", "http"].contains(network), let map = h2.mapping,
                  map.allSatisfy({ ["host", "path"].contains($0.key.string ?? "") }) else {
                throw HubTunnelConfigurationError.unrecognizedParameter
            }
            options["type"] = "http"
            if let path = h2["path"] {
                guard let value = path.string else { throw HubTunnelConfigurationError.unrecognizedParameter }
                options["path"] = value
            }
            if let host = h2["host"] {
                if let entries = host.sequence {
                    guard !entries.isEmpty, entries.allSatisfy({ $0.string?.isEmpty == false }) else {
                        throw HubTunnelConfigurationError.unrecognizedParameter
                    }
                    options["host"] = entries.compactMap(\.string).joined(separator: ",")
                } else if let value = host.string {
                    options["host"] = value
                } else {
                    throw HubTunnelConfigurationError.unrecognizedParameter
                }
            }
        }
        if let grpc = fields.removeValue(forKey: "grpc-opts") {
            guard network == "grpc", let map = grpc.mapping,
                  map.allSatisfy({ ["grpc-service-name", "grpc-user-agent"].contains($0.key.string ?? "") }),
                  let name = grpc["grpc-service-name"]?.string else {
                throw HubTunnelConfigurationError.unrecognizedParameter
            }
            options["servicename"] = name
        }
        let value = try transport(&options)
        guard options.isEmpty else { throw HubTunnelConfigurationError.unrecognizedParameter }
        return value
    }

    /// Clash ss plugin form: plugin: obfs|v2ray-plugin with a plugin-opts
    /// map. Converted to the SIP003 strings sing-box expects; unknown
    /// plugins or option keys stay rejected.
    private static func clashShadowsocksPlugin(
        _ plugin: String, fields: inout [String: Node]
    ) throws -> (String, String?) {
        var opts: [String: String] = [:]
        if let raw = fields.removeValue(forKey: "plugin-opts") {
            guard let map = raw.mapping else { throw HubTunnelConfigurationError.unrecognizedParameter }
            for (key, value) in map {
                guard let name = key.string else { throw HubTunnelConfigurationError.unrecognizedParameter }
                if let text = value.string { opts[name] = text }
                else if let flag = value.bool { opts[name] = flag ? "true" : "false" }
                else { throw HubTunnelConfigurationError.unrecognizedParameter }
            }
        }
        switch plugin.lowercased() {
        case "obfs":
            guard Set(opts.keys).isSubset(of: ["mode", "host"]) else {
                throw HubTunnelConfigurationError.unrecognizedParameter
            }
            var parts: [String] = []
            if let mode = opts["mode"] {
                guard ["http", "tls"].contains(mode) else {
                    throw HubTunnelConfigurationError.unrecognizedParameter
                }
                parts.append("obfs=" + mode)
            }
            if let host = opts["host"] { parts.append("obfs-host=" + host) }
            return ("obfs-local", parts.isEmpty ? nil : parts.joined(separator: ";"))
        case "v2ray-plugin":
            guard Set(opts.keys).isSubset(of: ["mode", "host", "path", "tls", "mux", "skip-cert-verify"]) else {
                throw HubTunnelConfigurationError.unrecognizedParameter
            }
            if opts["skip-cert-verify"] == "true" { throw HubTunnelConfigurationError.unsafeTLS }
            var parts: [String] = []
            if let mode = opts["mode"] { parts.append("mode=" + mode) }
            if opts["tls"] == "true" { parts.append("tls") }
            if let host = opts["host"] { parts.append("host=" + host) }
            if let path = opts["path"] { parts.append("path=" + path) }
            if let mux = opts["mux"] { parts.append("mux=" + mux) }
            return ("v2ray-plugin", parts.isEmpty ? nil : parts.joined(separator: ";"))
        default:
            throw HubTunnelConfigurationError.unrecognizedParameter
        }
    }

    private static func clashString(_ key: String, fields: inout [String: Node]) throws -> String? {
        guard let entry = fields.removeValue(forKey: key) else { return nil }
        guard let value = entry.string, !value.isEmpty else { throw HubTunnelConfigurationError.unrecognizedParameter }
        return value
    }

    private static func clashFlag(_ key: String, fields: inout [String: Node]) throws -> Bool? {
        guard let entry = fields.removeValue(forKey: key) else { return nil }
        guard let value = entry.bool else { throw HubTunnelConfigurationError.unrecognizedParameter }
        return value
    }
}
