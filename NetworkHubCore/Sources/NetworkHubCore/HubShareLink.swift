// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Outbound sharing: turn stored nodes and subscriptions back into the
/// link forms other clients (Shadowrocket, v2rayN, Xray) accept on
/// paste — the reverse direction of the import parser.
public enum HubShareLink {
    /// A standard Xray URI for one node (vless://uuid@host:port?…#name),
    /// or nil when the stored form cannot be expressed as a single
    /// standard link.
    public static func uri(for node: HubNode) -> String? {
        switch node.format {
        case .uri:
            let link = node.configuration.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !link.isEmpty, !link.contains(where: \.isNewline) else { return nil }
            // vmess 的名称在 base64(JSON) 的 ps 里：与入库回写共用
            // 同一个重组函数，按模型 displayName 替换 ps 后再分享，
            // 存量节点（configuration 里仍是编码名）同样只带解码名；
            // 非 vmess 的 URI 链接由该函数原样返回。
            return HubNode.vmessLinkReplacingName(link, with: node.displayName)
        case .clash:
            guard let data = node.configuration.data(using: .utf8),
                  let array = try? JSONSerialization.jsonObject(with: data) as? [Any],
                  let record = array.first as? [String: Any] else { return nil }
            return clashURI(record, modelName: node.displayName)
        case .singBox:
            guard let data = node.configuration.data(using: .utf8),
                  let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return singBoxURI(record, modelName: node.displayName)
        }
    }

    /// sub:// wrapper (Base64 of the https address): Shadowrocket's
    /// native subscription import form.
    public static func subLink(for url: URL) -> String {
        "sub://" + Data(url.absoluteString.utf8).base64EncodedString()
    }

    // MARK: - Field accessors (records are stored as JSON values)

    private static func string(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }

    private static func int(_ value: Any?) -> Int? {
        if let number = value as? Int { return number }
        if let number = value as? Double { return Int(number) }
        if let text = value as? String { return Int(text) }
        return nil
    }

    private static func bool(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let text = value as? String { return ["true", "1"].contains(text.lowercased()) }
        return false
    }

    private static func assemble(scheme: String, user: String?, password: String?,
                                 host: String, port: Int, name: String?,
                                 query: [(String, String)]) -> String? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
        components.port = port
        if let user, !user.isEmpty { components.user = user }
        if let password, !password.isEmpty { components.password = password }
        if !query.isEmpty {
            // URLComponents' queryItems setter percent-encodes "=" in
            // values, which mangles base64 credentials in exported
            // share links (a Reality pbk comes out as `pbk=…%3D`
            // instead of the standard `pbk=…=` every other client
            // emits and expects). Build the query with "=" kept raw —
            // splitting a pair on its first "=" stays unambiguous —
            // while "&" and "+" stay encoded so values cannot break
            // the pair structure or be misread as spaces.
            let allowed = CharacterSet.urlQueryAllowed
                .subtracting(CharacterSet(charactersIn: "&+"))
            components.percentEncodedQuery = query.map { pair in
                let name = pair.0.addingPercentEncoding(withAllowedCharacters: allowed) ?? pair.0
                let value = pair.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? pair.1
                return "\(name)=\(value)"
            }.joined(separator: "&")
        }
        if let name, !name.isEmpty { components.fragment = name }
        return components.string
    }

    // MARK: - Clash records

    private static func clashURI(_ record: [String: Any], modelName: String? = nil) -> String? {
        guard let type = (record["type"] as? String)?.lowercased(),
              let server = string(record["server"]),
              let port = int(record["port"]), (1...65535).contains(port) else { return nil }
        // 名称以入库模型为准（与显示同源、已解码）：配置原文里的
        // 编码名不再被取用，更不会被再编码一次造成 %2520。
        // assemble 对这个已解码名只做一次百分号编码。
        let name = record["name"] is String ? (modelName ?? record["name"] as? String)
                                            : record["name"] as? String
        var query: [(String, String)] = []
        func add(_ key: String, _ value: String?) {
            if let value, !value.isEmpty { query.append((key, value)) }
        }
        func transport() {
            let network = (record["network"] as? String)?.lowercased()
            switch network {
            case nil, "", "tcp": break
            case "ws", "websocket":
                add("type", "ws")
                let options = record["ws-opts"] as? [String: Any]
                add("path", options?["path"] as? String)
                add("host", (options?["headers"] as? [String: Any])?["Host"] as? String)
            case "grpc":
                add("type", "grpc")
                add("serviceName", (record["grpc-opts"] as? [String: Any])?["grpc-service-name"] as? String)
            default:
                add("type", network)
            }
        }
        let sni = string(record["servername"]) ?? string(record["sni"])
        switch type {
        case "vless":
            guard let uuid = string(record["uuid"]) else { return nil }
            add("encryption", string(record["encryption"]) ?? "none")
            if let reality = record["reality-opts"] as? [String: Any], let key = string(reality["public-key"]) {
                add("security", "reality")
                add("pbk", key)
                add("sid", reality["short-id"] as? String)
            } else if bool(record["tls"]) {
                add("security", "tls")
            }
            add("sni", sni)
            add("fp", record["client-fingerprint"] as? String)
            add("flow", record["flow"] as? String)
            add("packet-encoding", record["packet-encoding"] as? String)
            if let alpn = record["alpn"] as? [Any] {
                add("alpn", alpn.compactMap { $0 as? String }.joined(separator: ","))
            }
            transport()
            if bool(record["skip-cert-verify"]) { add("allowInsecure", "1") }
            return assemble(scheme: "vless", user: uuid, password: nil, host: server, port: port, name: name, query: query)
        case "vmess":
            guard let uuid = string(record["uuid"]) else { return nil }
            add("encryption", string(record["cipher"]) ?? "auto")
            if bool(record["tls"]) { add("security", "tls") }
            add("sni", sni)
            if let alter = int(record["alterId"]), alter > 0 { add("aid", String(alter)) }
            transport()
            if bool(record["skip-cert-verify"]) { add("allowInsecure", "1") }
            return assemble(scheme: "vmess", user: uuid, password: nil, host: server, port: port, name: name, query: query)
        case "trojan":
            guard let password = string(record["password"]) else { return nil }
            add("sni", sni)
            transport()
            if bool(record["skip-cert-verify"]) { add("allowInsecure", "1") }
            return assemble(scheme: "trojan", user: password, password: nil, host: server, port: port, name: name, query: query)
        case "ss", "shadowsocks":
            guard let method = string(record["cipher"]), let password = string(record["password"]) else { return nil }
            let user = Data("\(method):\(password)".utf8).base64EncodedString()
            if let plugin = string(record["plugin"]) {
                if plugin == "obfs", let options = record["plugin-opts"] as? [String: Any] {
                    var value = "obfs-local;obfs=\(string(options["mode"]) ?? "http")"
                    if let host = string(options["host"]) { value += ";obfs-host=\(host)" }
                    add("plugin", value)
                } else if plugin == "v2ray-plugin", let options = record["plugin-opts"] as? [String: Any] {
                    var value = "v2ray-plugin;mode=\(string(options["mode"]) ?? "websocket")"
                    if let host = string(options["host"]) { value += ";host=\(host)" }
                    if let path = string(options["path"]) { value += ";path=\(path)" }
                    if bool(options["tls"]) { value += ";tls" }
                    add("plugin", value)
                } else {
                    add("plugin", plugin)
                }
            }
            return assemble(scheme: "ss", user: user, password: nil, host: server, port: port, name: name, query: query)
        case "hysteria2", "hy2":
            guard let password = string(record["password"]) else { return nil }
            add("sni", sni)
            add("obfs", record["obfs"] as? String)
            add("obfs-password", record["obfs-password"] as? String)
            if bool(record["skip-cert-verify"]) { add("insecure", "1") }
            return assemble(scheme: "hysteria2", user: password, password: nil, host: server, port: port, name: name, query: query)
        case "tuic":
            guard let uuid = string(record["uuid"]) else { return nil }
            add("sni", sni)
            add("congestion_control", record["congestion-controller"] as? String)
            add("udp_relay_mode", record["udp-relay-mode"] as? String)
            if let alpn = record["alpn"] as? [Any] {
                add("alpn", alpn.compactMap { $0 as? String }.joined(separator: ","))
            }
            if bool(record["skip-cert-verify"]) { add("allowInsecure", "1") }
            return assemble(scheme: "tuic", user: uuid, password: record["password"] as? String,
                            host: server, port: port, name: name, query: query)
        case "anytls":
            guard let password = string(record["password"]) else { return nil }
            add("sni", sni)
            if bool(record["skip-cert-verify"]) { add("insecure", "1") }
            return assemble(scheme: "anytls", user: password, password: nil, host: server, port: port, name: name, query: query)
        case "socks5", "socks":
            return assemble(scheme: "socks5", user: record["username"] as? String, password: record["password"] as? String,
                            host: server, port: port, name: name, query: query)
        case "http":
            return assemble(scheme: bool(record["tls"]) ? "https" : "http",
                            user: record["username"] as? String, password: record["password"] as? String,
                            host: server, port: port, name: name, query: query)
        default:
            return nil
        }
    }

    // MARK: - sing-box records

    private static func singBoxURI(_ record: [String: Any], modelName: String? = nil) -> String? {
        guard let type = (record["type"] as? String)?.lowercased(),
              let server = string(record["server"]),
              let port = int(record["server_port"]), (1...65535).contains(port) else { return nil }
        // 同 clashURI：名称取入库模型名（已解码），assemble 只编码一次。
        let storedName = (record["tag"] as? String) ?? (record["name"] as? String)
        let name = storedName == nil ? nil : (modelName ?? storedName)
        let tls = record["tls"] as? [String: Any]
        let tlsEnabled = bool(tls?["enabled"])
        let sni = tls.flatMap { string($0["server_name"]) }
        var query: [(String, String)] = []
        func add(_ key: String, _ value: String?) {
            if let value, !value.isEmpty { query.append((key, value)) }
        }
        func transport() {
            guard let transport = record["transport"] as? [String: Any],
                  let kind = (transport["type"] as? String)?.lowercased() else { return }
            switch kind {
            case "ws":
                add("type", "ws")
                add("path", transport["path"] as? String)
                add("host", (transport["headers"] as? [String: Any])?["Host"] as? String)
            case "grpc":
                add("type", "grpc")
                add("serviceName", transport["service_name"] as? String)
            default:
                add("type", kind)
            }
        }
        func tlsParameters(realityAllowed: Bool) {
            guard tlsEnabled else { return }
            if realityAllowed,
               let reality = tls?["reality"] as? [String: Any], bool(reality["enabled"]),
               let key = string(reality["public_key"]) {
                add("security", "reality")
                add("pbk", key)
                add("sid", reality["short_id"] as? String)
            } else {
                add("security", "tls")
            }
            add("sni", sni)
            if let utls = tls?["utls"] as? [String: Any], bool(utls["enabled"]) {
                add("fp", utls["fingerprint"] as? String)
            }
            if bool(tls?["insecure"]) { add("allowInsecure", "1") }
        }
        switch type {
        case "vless":
            guard let uuid = string(record["uuid"]) else { return nil }
            add("encryption", "none")
            tlsParameters(realityAllowed: true)
            add("flow", record["flow"] as? String)
            transport()
            return assemble(scheme: "vless", user: uuid, password: nil, host: server, port: port, name: name, query: query)
        case "vmess":
            guard let uuid = string(record["uuid"]) else { return nil }
            add("encryption", string(record["security"]) ?? "auto")
            tlsParameters(realityAllowed: false)
            if let alter = int(record["alter_id"]), alter > 0 { add("aid", String(alter)) }
            transport()
            return assemble(scheme: "vmess", user: uuid, password: nil, host: server, port: port, name: name, query: query)
        case "trojan":
            guard let password = string(record["password"]) else { return nil }
            add("sni", sni)
            if bool(tls?["insecure"]) { add("allowInsecure", "1") }
            transport()
            return assemble(scheme: "trojan", user: password, password: nil, host: server, port: port, name: name, query: query)
        case "shadowsocks", "ss":
            guard let method = string(record["method"]), let password = string(record["password"]) else { return nil }
            let user = Data("\(method):\(password)".utf8).base64EncodedString()
            if let plugin = string(record["plugin"]) {
                // sing-box carries the options as one
                // ";"-separated k=v string, which is exactly
                // the tail of the standard ss plugin value.
                let options = string(record["plugin_opts"])
                add("plugin", options.map { "\(plugin);\($0)" } ?? plugin)
            }
            return assemble(scheme: "ss", user: user, password: nil, host: server, port: port, name: name, query: query)
        case "hysteria2", "hy2":
            guard let password = string(record["password"]) else { return nil }
            add("sni", sni)
            if let obfs = record["obfs"] as? [String: Any] {
                add("obfs", obfs["type"] as? String)
                add("obfs-password", obfs["password"] as? String)
            }
            if bool(tls?["insecure"]) { add("insecure", "1") }
            return assemble(scheme: "hysteria2", user: password, password: nil, host: server, port: port, name: name, query: query)
        case "tuic":
            guard let uuid = string(record["uuid"]) else { return nil }
            add("sni", sni)
            add("congestion_control", record["congestion_control"] as? String)
            add("udp_relay_mode", record["udp_relay_mode"] as? String)
            if bool(tls?["insecure"]) { add("allowInsecure", "1") }
            return assemble(scheme: "tuic", user: uuid, password: record["password"] as? String,
                            host: server, port: port, name: name, query: query)
        case "anytls":
            guard let password = string(record["password"]) else { return nil }
            add("sni", sni)
            if bool(tls?["insecure"]) { add("insecure", "1") }
            return assemble(scheme: "anytls", user: password, password: nil, host: server, port: port, name: name, query: query)
        case "socks":
            return assemble(scheme: "socks5", user: record["username"] as? String, password: record["password"] as? String,
                            host: server, port: port, name: name, query: query)
        case "http":
            return assemble(scheme: tlsEnabled ? "https" : "http",
                            user: record["username"] as? String, password: record["password"] as? String,
                            host: server, port: port, name: name, query: query)
        default:
            return nil
        }
    }
}
