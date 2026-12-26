// SPDX-License-Identifier: GPL-3.0-only
import Foundation

extension HubSubscriptionParser {
    /// ssr://base64(host:port:protocol:method:obfs:base64(password)/?remarks=base64&…)
    static func parseSSR(_ uri: String, payload: String) throws -> HubNode {
        let body = payload.split(separator: "#", maxSplits: 1).first.map(String.init) ?? payload
        guard let decoded = base64(body), let text = String(data: decoded, encoding: .utf8) else {
            throw HubError.invalidNode
        }
        let main = text.components(separatedBy: "/?").first ?? text
        let parts = main.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 6, let port = Int(parts[1]) else { throw HubError.invalidNode }
        var name: String?
        if let queryStart = text.firstIndex(of: "?") {
            for pair in text[text.index(after: queryStart)...].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2, kv[0] == "remarks",
                   let data = base64(kv[1]), let value = String(data: data, encoding: .utf8) {
                    name = value
                }
            }
        }
        return try makeNode(name, "ssr", parts[0], port, .uri, uri)
    }

    /// V2Ray/Xray outbound object -> node URI.
    static func parseXrayOutbound(_ record: [String: Any]) throws -> HubNode {
        guard let kind = (record["protocol"] as? String)?.lowercased() else { throw HubError.invalidNode }
        let settings = record["settings"] as? [String: Any] ?? [:]
        let stream = record["streamSettings"] as? [String: Any] ?? [:]
        let name = (record["tag"] as? String) ?? kind
        var query: [(String, String)] = []
        func add(_ key: String, _ value: String?) {
            if let value, !value.isEmpty { query.append((key, value)) }
        }
        // Scalar helpers for fields Xray writes as numbers/booleans
        // as often as strings (alterId, allowInsecure).
        func scalarText(_ value: Any?) -> String? {
            if let text = value as? String { return text }
            if let number = value as? NSNumber,
               String(cString: number.objCType) != "c" { return number.stringValue }
            return nil
        }
        func truthy(_ value: Any?) -> Bool {
            if let flag = value as? Bool { return flag }
            if let number = value as? NSNumber { return number.doubleValue != 0 }
            if let text = value as? String { return ["true", "1", "yes"].contains(text.lowercased()) }
            return false
        }
        func alpnText(_ value: Any?) -> String? {
            if let list = value as? [Any] {
                let entries = list.compactMap { scalarText($0) }.filter { !$0.isEmpty }
                return entries.isEmpty ? nil : entries.joined(separator: ",")
            }
            return scalarText(value)
        }
        let network = (stream["network"] as? String)?.lowercased()
        let security = (stream["security"] as? String)?.lowercased()
        // Chained proxy, Xray spellings: streamSettings.sockopt
        // .dialerProxy and the outbound-level proxySettings tag.
        // Carried into the node URI so tunnel conversion refuses it
        // by name (chainedProxy), exactly like the Clash dialer-proxy
        // and sing-box detour paths — never silently dropped into a
        // direct connection.
        let sockopt = stream["sockopt"] as? [String: Any]
        let proxySettings = record["proxySettings"] as? [String: Any]
        let chainedVia = [scalarText(sockopt?["dialerProxy"]),
                          scalarText(record["dialerProxy"]),
                          scalarText(proxySettings?["tag"])]
            .compactMap { $0 }.first { !$0.isEmpty }
        if let chainedVia { add("dialerProxy", chainedVia) }
        if let tls = stream["tlsSettings"] as? [String: Any] {
            add("sni", tls["serverName"] as? String)
            add("fp", tls["fingerprint"] as? String)
            // allowInsecure=true rides into the URI so conversion
            // refuses it by name (unsafeTLS), matching the URI and
            // VMess JSON paths, instead of silently converting as a
            // certificate-verifying node. alpn maps straight onto
            // the sing-box tls.alpn the URI converter already fills.
            if truthy(tls["allowInsecure"]) { add("allowInsecure", "1") }
            add("alpn", alpnText(tls["alpn"]))
        }
        if let reality = stream["realitySettings"] as? [String: Any] {
            add("sni", reality["serverName"] as? String)
            add("fp", reality["fingerprint"] as? String)
            add("pbk", reality["publicKey"] as? String)
            add("sid", reality["shortId"] as? String)
            if truthy(reality["allowInsecure"]) { add("allowInsecure", "1") }
            add("alpn", alpnText(reality["alpn"]))
        }
        if let ws = stream["wsSettings"] as? [String: Any] {
            add("path", ws["path"] as? String)
            add("host", (ws["headers"] as? [String: Any])?["Host"] as? String)
        }
        if let grpc = stream["grpcSettings"] as? [String: Any] {
            add("serviceName", grpc["serviceName"] as? String)
        }
        func uri(scheme: String, user: String, host: String?, portValue: Any?) throws -> String {
            guard let host, let port = port(portValue), (1...65535).contains(port) else {
                throw HubError.invalidNode
            }
            var components = URLComponents()
            components.scheme = scheme
            components.host = host
            components.port = port
            if let colon = user.firstIndex(of: ":"), scheme != "ss" {
                components.user = String(user[..<colon])
                components.password = String(user[user.index(after: colon)...])
            } else if !user.isEmpty {
                components.user = user
            }
            if !query.isEmpty {
                components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
            }
            components.fragment = name
            guard let value = components.string else { throw HubError.invalidNode }
            return value
        }
        switch kind {
        case "vless", "vmess":
            guard let server = (settings["vnext"] as? [[String: Any]])?.first,
                  let user = (server["users"] as? [[String: Any]])?.first,
                  let uuid = user["id"] as? String else { throw HubError.invalidNode }
            add("type", network ?? "tcp")
            add("security", security ?? "none")
            add("flow", user["flow"] as? String)
            add("encryption", (user["encryption"] as? String) ?? (kind == "vmess" ? "auto" : "none"))
            if kind == "vmess" {
                // VMess alterId (Xray spelling; "aid" is the share
                // spelling): mapped into the URI so conversion fills
                // alter_id, like the URI, VMess JSON and Clash paths
                // already do. Dropping it silently made every
                // alterId>0 node fail authentication with no warning.
                add("alterId", scalarText(user["alterId"]) ?? scalarText(user["aid"]))
            }
            return try parseURI(uri(scheme: kind, user: uuid,
                                    host: server["address"] as? String, portValue: server["port"]))
        case "trojan", "shadowsocks", "socks", "http":
            guard let server = (settings["servers"] as? [[String: Any]])?.first else {
                throw HubError.invalidNode
            }
            let scheme = kind
            let user: String
            if kind == "shadowsocks" {
                let method = (server["method"] as? String) ?? "aes-128-gcm"
                let password = (server["password"] as? String) ?? ""
                user = Data("\(method):\(password)".utf8).base64EncodedString()
            } else if kind == "trojan" {
                user = (server["password"] as? String) ?? ""
                add("type", network)
            } else {
                let username = (server["user"] as? String) ?? ""
                let password = (server["pass"] as? String) ?? ""
                user = username.isEmpty ? "" : "\(username):\(password)"
            }
            return try parseURI(uri(scheme: scheme, user: user,
                                    host: server["address"] as? String, portValue: server["port"]))
        case "wireguard":
            guard let peer = (settings["peers"] as? [[String: Any]])?.first,
                  let endpoint = peer["endpoint"] as? String else { throw HubError.invalidNode }
            let hostPort = endpoint.split(separator: ":", omittingEmptySubsequences: false)
            guard hostPort.count >= 2 else { throw HubError.invalidNode }
            add("publickey", peer["publicKey"] as? String)
            add("address", (settings["address"] as? [String])?.first)
            add("mtu", (settings["mtu"] as? NSNumber)?.stringValue)
            return try parseURI(uri(scheme: "wireguard",
                                    user: (settings["secretKey"] as? String) ?? "",
                                    host: String(hostPort.dropLast().joined(separator: ":")),
                                    portValue: String(hostPort.last ?? "")))
        default:
            throw HubError.invalidNode
        }
    }
}
