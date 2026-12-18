// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Yams

extension HubTunnelConfiguration {
    static func vmessJSONOutbound(_ node: HubNode, data: Data) throws -> [String: Any] {
        guard let values = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(values.keys).isSubset(of: ["v", "ps", "add", "port", "id", "aid", "net", "type",
                                           "host", "path", "tls", "sni", "alpn", "fp", "scy", "allowInsecure"]),
              let id = values["id"] as? String,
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
        var result: [String: Any] = ["server": node.host, "server_port": Int(node.port)]
        switch type {
        case "vless", "vmess":
            result["type"] = type
            result["uuid"] = try clashString("uuid", fields: &fields)
            if type == "vless" {
                result["flow"] = try clashString("flow", fields: &fields)
            } else {
                result["security"] = try clashString("cipher", fields: &fields) ?? "auto"
                if let alterID = try clashString("alterId", fields: &fields) {
                    guard let value = Int(alterID), (0...65_535).contains(value) else {
                        throw HubTunnelConfigurationError.unrecognizedParameter
                    }
                    result["alter_id"] = value
                }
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
        default:
            throw HubTunnelConfigurationError.unsupportedNode
        }
        if type != "ss" {
            result["tls"] = try clashTLS(type: type, fields: &fields)
            if ["vless", "vmess", "trojan"].contains(type) {
                result["transport"] = try clashTransport(fields: &fields)
            }
        }
        guard fields.isEmpty else { throw HubTunnelConfigurationError.unrecognizedParameter }
        return result
    }

    private static func clashTLS(type: String, fields: inout [String: Node]) throws -> [String: Any]? {
        if try clashFlag("skip-cert-verify", fields: &fields) == true { throw HubTunnelConfigurationError.unsafeTLS }
        let usesTLS = try clashFlag("tls", fields: &fields) ?? (["trojan", "hysteria2", "tuic"].contains(type))
        if ["trojan", "hysteria2", "tuic"].contains(type) && !usesTLS {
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
                  map.allSatisfy({ ["path", "headers", "max-early-data", "early-data-header-name"].contains($0.key.string ?? "") }) else {
                throw HubTunnelConfigurationError.unrecognizedParameter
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
            guard network == "grpc", let map = grpc.mapping, map.count == 1,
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
