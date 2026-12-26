// SPDX-License-Identifier: GPL-3.0-only
import Foundation

extension HubSubscriptionParser {
    // MARK: - One-click import links

    static func isOneClickLink(_ text: String) -> Bool {
        unwrapOneClickLink(text) != nil
    }

    /// shadowrocket://add/…, surge:///install-config?url=…, clash://…,
    /// stash/loon/quantumult-x/sing-box/v2rayng equivalents. Returns the
    /// embedded subscription address, if any.
    static func unwrapOneClickLink(_ text: String) -> String? {
        let lowered = text.lowercased()
        let prefixes = ["shadowrocket://", "surge://", "clash://", "clashmeta://", "stash://",
                        "loon://", "quantumult-x://", "quantumultx://", "sing-box://", "singbox://",
                        "v2rayng://", "v2ray://", "streisand://", "hiddify://", "karing://", "nekobox://"]
        guard prefixes.contains(where: { lowered.hasPrefix($0) }) else { return nil }
        if let components = URLComponents(string: text),
           let item = components.queryItems?.first(where: {
               ["url", "subscription", "sub", "config", "link"].contains($0.name.lowercased())
           }), let value = item.value, !value.isEmpty {
            return value
        }
        // shadowrocket://add/sub://… or …/add/https://…
        for marker in ["add/", "install-config/", "import/"] {
            if let range = lowered.range(of: marker) {
                let rest = String(text[range.upperBound...])
                let decoded = rest.removingPercentEncoding ?? rest
                if decoded.lowercased().hasPrefix("sub://") || decoded.lowercased().hasPrefix("https://") {
                    return decoded
                }
            }
        }
        return nil
    }

    // MARK: - Shadowrocket / Surge / Loon / Egern / Quantumult X conf

    static func looksLikeConf(_ text: String) -> Bool {
        // Section headers only count as whole lines: a JSON document can
        // contain "[proxy]" inside a string, but never as a bare line.
        let sections = ["[proxy]", "[server_local]", "[server_remote]", "[proxy group]",
                        "[remote proxy]"]
        if text.split(whereSeparator: \.isNewline).contains(where: { line in
            sections.contains(line.trimmingCharacters(in: .whitespaces).lowercased())
        }) {
            return true
        }
        return text.split(whereSeparator: \.isNewline).contains { line in
            let value = line.lowercased()
            return value.contains("= ss,") || value.contains("=ss,") || value.contains("= vmess,")
                || value.contains("= vless,") || value.contains("= trojan,")
                || value.contains("= anytls,") || value.contains("=anytls,")
                || value.hasPrefix("shadowsocks=") || value.hasPrefix("vmess=")
                || value.hasPrefix("trojan=") || value.hasPrefix("socks5=")
                || value.hasPrefix("anytls=")
        }
    }

    static func parseConf(_ text: String) throws -> HubParsedSubscription {
        var section = ""
        var entries: [String] = []
        var remoteReferences = 0
        var groupRemoteReferences = 0
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") || line.hasPrefix("//") { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                section = line.dropFirst().dropLast().lowercased()
                continue
            }
            if section == "server_remote" || section == "remote proxy" {
                // Quantumult X server_remote lines and Loon
                // [Remote Proxy] lines are subscription URLs,
                // not nodes; count them so an all-remote file
                // gets a named error and a mixed file reports
                // them as not imported. (The Loon section was
                // previously unrecognised entirely: its nodes
                // vanished silently and a remote-only Loon file
                // fell through to a generic unsupported error.)
                if line.lowercased().hasPrefix("http") { remoteReferences += 1 }
                continue
            }
            if section == "proxy group" {
                let lowered = line.lowercased()
                if lowered.contains("policy-path=") || lowered.contains("http://") || lowered.contains("https://") {
                    groupRemoteReferences += 1
                }
                continue
            }
            if section.isEmpty || section == "proxy" || section == "server_local" {
                entries.append(line)
            }
        }
        guard !entries.isEmpty else {
            if remoteReferences > 0 { throw HubError.remoteSectionsOnly }
            if groupRemoteReferences > 0 || text.uppercased().contains("#!MANAGED-CONFIG") {
                throw HubError.managedRemoteOnly
            }
            throw HubError.unsupportedFormat
        }
        return try collect(entries, preRejected: remoteReferences) { entry in
            try parseURI(confEntryToURI(entry))
        }
    }

    /// One conf proxy line -> node URI, reusing the URI validator/tunnel
    /// conversion. Unknown parameters are dropped only when they are
    /// client-local preferences (udp-relay, tfo, test-url, …).
    static func confEntryToURI(_ entry: String) throws -> String {
        guard let equals = entry.firstIndex(of: "=") else { throw HubError.invalidNode }
        var name = String(entry[..<equals]).trimmingCharacters(in: .whitespaces)
        let body = String(entry[entry.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
        let fields = splitConfFields(body)
        guard let first = fields.first else { throw HubError.invalidNode }
        var params: [String: String] = [:]
        var positional: [String] = []
        for field in fields.dropFirst() {
            if let split = field.firstIndex(of: "=") {
                let key = String(field[..<split]).trimmingCharacters(in: .whitespaces).lowercased()
                params[key] = String(field[field.index(after: split)...]).trimmingCharacters(in: .whitespaces)
            } else {
                positional.append(field)
            }
        }
        var type = first.lowercased()
        var host = ""
        var portText = ""
        // Quantumult X: shadowsocks=host:port, method=…, password=…, tag=…
        if first.contains(":"), positional.isEmpty {
            type = name.lowercased()
            let hostPort = splitHostPort(first)
            host = hostPort.0; portText = hostPort.1
            name = params["tag"] ?? params["remark"] ?? type
        } else {
            guard positional.count >= 2 else { throw HubError.invalidNode }
            host = positional[0]; portText = positional[1]
            // Surge ss positional: method, password may follow host/port.
            if positional.count > 2, params["password"] == nil {
                params["encrypt-method"] = params["encrypt-method"] ?? positional[2]
            }
            if positional.count > 3, params["password"] == nil {
                params["password"] = positional[3]
            }
        }
        guard let port = Int(portText), (1...65535).contains(port), !host.isEmpty else {
            throw HubError.invalidNode
        }
        func value(_ keys: [String]) -> String? {
            for key in keys { if let found = params[key], !found.isEmpty { return found } }
            return nil
        }
        var query: [(String, String)] = []
        func addQuery(_ key: String, _ val: String?) {
            if let val, !val.isEmpty { query.append((key, val)) }
        }
        let tls = ["true", "1", "tls"].contains((value(["tls", "over-tls", "obfs"]) ?? "").lowercased())
            || params["sni"] != nil
        let user: String
        let scheme: String
        switch type {
        case "ss", "shadowsocks":
            scheme = "ss"
            let method = value(["encrypt-method", "method", "cipher"]) ?? "aes-128-gcm"
            let password = value(["password"]) ?? ""
            user = Data("\(method):\(password)".utf8).base64EncodedString()
            if let plugin = value(["plugin", "obfs"]) {
                addQuery("plugin", plugin)
            }
        case "vmess", "vless":
            scheme = type
            user = value(["username", "uuid", "password", "id"]) ?? ""
            addQuery("encryption", value(["encryption"]) ?? (type == "vmess" ? "auto" : "none"))
            if tls || value(["security"]) == "tls" { addQuery("security", "tls") }
            if value(["security"]) == "reality" { addQuery("security", "reality") }
            // Shadowrocket writes Reality lines as tls=true + public-key
            // without security=reality; a public key only exists in
            // Reality, so emit it (appended last, it wins in parseURI's
            // last-value-wins query map).
            if type == "vless", value(["security"]) == nil,
               value(["pbk", "public-key", "publickey"]) != nil {
                addQuery("security", "reality")
            }
            addQuery("flow", value(["flow"]))
            if type == "vmess" {
                // VMess alterId (conf spellings alterId/aid): mapped
                // like the URI, VMess JSON, Clash and Xray paths so
                // conversion fills alter_id; dropping it silently
                // made alterId>0 conf nodes fail authentication.
                addQuery("alterId", value(["alterid", "alter-id", "aid"]))
            }
            addQuery("sni", value(["sni", "peer", "tls-host", "servername"]))
            addQuery("fp", value(["fp", "fingerprint", "client-fingerprint"]))
            addQuery("pbk", value(["pbk", "public-key", "publickey"]))
            addQuery("sid", value(["sid", "short-id", "shortid"]))
            let transport = (value(["transport", "network", "obfs"]) ?? "tcp").lowercased()
            addQuery("type", transport == "websocket" ? "ws" : transport)
            addQuery("host", value(["ws-host", "host", "obfs-host"]))
            addQuery("path", value(["ws-path", "path", "obfs-uri"]))
            addQuery("serviceName", value(["grpc-service-name", "servicename"]))
        case "trojan":
            scheme = "trojan"
            user = value(["password"]) ?? ""
            addQuery("sni", value(["sni", "peer", "tls-host", "servername"]))
            addQuery("type", value(["transport", "network"]))
            addQuery("host", value(["ws-host", "host"]))
            addQuery("path", value(["ws-path", "path"]))
        case "hysteria2", "hy2":
            scheme = "hysteria2"
            user = value(["password", "auth"]) ?? ""
            addQuery("sni", value(["sni", "peer"]))
            addQuery("obfs", value(["obfs"]))
            addQuery("obfs-password", value(["obfs-password"]))
        case "tuic":
            scheme = "tuic"
            let uuid = value(["uuid", "username"]) ?? ""
            let password = value(["password"]) ?? ""
            user = password.isEmpty ? uuid : "\(uuid):\(password)"
            addQuery("sni", value(["sni", "peer"]))
            addQuery("congestion_control", value(["congestion-controller", "congestion_control"]))
        case "socks", "socks5", "socks5-tls":
            scheme = type == "socks5-tls" ? "socks5" : "socks5"
            let username = value(["username"]) ?? ""
            let password = value(["password"]) ?? ""
            user = username.isEmpty ? "" : (password.isEmpty ? username : "\(username):\(password)")
        case "http", "https":
            scheme = tls || type == "https" ? "https" : "http"
            let username = value(["username"]) ?? ""
            let password = value(["password"]) ?? ""
            user = username.isEmpty ? "" : (password.isEmpty ? username : "\(username):\(password)")
            addQuery("sni", value(["sni", "peer"]))
        case "wireguard", "wg":
            scheme = "wireguard"
            user = value(["private-key", "privatekey", "secret-key"]) ?? ""
            addQuery("publickey", value(["public-key", "publickey"]))
            addQuery("address", value(["address", "ip", "ipv4"]))
            addQuery("mtu", value(["mtu"]))
            addQuery("presharedkey", value(["preshared-key", "presharedkey"]))
        case "anytls":
            scheme = "anytls"
            user = value(["password"]) ?? ""
            addQuery("sni", value(["sni", "peer"]))
        default:
            throw HubError.invalidNode
        }
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = port
        if !user.isEmpty {
            if let colon = user.firstIndex(of: ":"), scheme != "ss" {
                components.user = String(user[..<colon])
                components.password = String(user[user.index(after: colon)...])
            } else {
                components.user = user
            }
        }
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        }
        components.fragment = name
        guard let uri = components.string else { throw HubError.invalidNode }
        return uri
    }

    private static func splitConfFields(_ body: String) -> [String] {
        var fields: [String] = []
        var current = ""
        var quoted = false
        for character in body {
            if character == "\"" { quoted.toggle(); continue }
            if character == ",", !quoted {
                fields.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty {
            fields.append(current.trimmingCharacters(in: .whitespaces))
        }
        return fields
    }

    private static func splitHostPort(_ value: String) -> (String, String) {
        if value.hasPrefix("["), let close = value.firstIndex(of: "]") {
            let host = String(value[...close])
            let rest = value[value.index(after: close)...]
            return (host, rest.hasPrefix(":") ? String(rest.dropFirst()) : "")
        }
        guard let colon = value.lastIndex(of: ":") else { return (value, "") }
        return (String(value[..<colon]), String(value[value.index(after: colon)...]))
    }
}
