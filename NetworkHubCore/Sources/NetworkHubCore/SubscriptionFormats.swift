// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CYaml
import Yams

extension HubSubscriptionParser {
    static func parseURI(_ uri: String) throws -> HubNode {
        guard uri.utf8.count <= uriLimit, let separator = uri.range(of: "://") else { throw HubError.invalidNode }
        let scheme = uri[..<separator.lowerBound].lowercased()
        let payload = String(uri[separator.upperBound...])
        if scheme == "vmess", !payload.contains("@"),
           let decoded = base64(payload) {
            try validateJSONDepth(decoded)
            try validateJSONKeys(decoded)
            guard let info = try JSONSerialization.jsonObject(with: decoded) as? [String: Any],
                  let uuid = info["id"] as? String, UUID(uuidString: uuid) != nil else { throw HubError.invalidNode }
            return try makeNode(info["ps"] as? String, scheme, info["add"] as? String,
                                port(info["port"]), .uri, uri)
        }
        let url: URLComponents?
        if ["ss", "shadowsocks"].contains(scheme), !payload.prefix(while: { $0 != "#" }).contains("@") {
            let parts = payload.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            guard let decoded = base64(String(parts[0])), let authority = String(data: decoded, encoding: .utf8),
                  let at = authority.lastIndex(of: "@"), authority[..<at].contains(":") else { throw HubError.invalidNode }
            var normalized = URLComponents(string: "ss://placeholder@" + authority[authority.index(after: at)...])
            if parts.count == 2 { normalized?.fragment = String(parts[1]).removingPercentEncoding }
            url = normalized
        } else {
            url = URLComponents(string: uri)
        }
        guard let url else { throw HubError.invalidNode }
        var query: [String: String] = [:]
        for option in url.queryItems ?? [] {
            let key = option.name.lowercased()
            guard query.updateValue(option.value ?? "", forKey: key) == nil else { throw HubError.invalidNode }
        }
        if scheme == "vless" || scheme == "vmess" {
            guard let user = url.user, UUID(uuidString: user) != nil, url.password == nil else { throw HubError.invalidNode }
        }
        if ["trojan", "hysteria2", "hy2", "tuic", "ss", "shadowsocks", "anytls"].contains(scheme) {
            guard let user = url.user, !user.isEmpty else { throw HubError.invalidNode }
        }
        if scheme == "vless" {
            let security = query["security"]?.lowercased()
            let flow = query["flow"]
            let transport = query["type"]?.lowercased()
            if security == "reality" {
                guard !["1", "true"].contains(query["allowinsecure"]?.lowercased() ?? ""),
                      let fingerprint = query["fp"], !fingerprint.isEmpty else { throw HubError.invalidReality }
                try validateReality(key: query["pbk"], shortID: query["sid"], name: query["sni"], flow: flow, transport: transport)
            } else if query["pbk"] != nil || query["sid"] != nil {
                throw HubError.invalidReality
            } else if let flow, !flow.isEmpty {
                guard flow == "xtls-rprx-vision", security == "tls",
                      transport == nil || transport == "tcp" || transport == "raw" else { throw HubError.invalidReality }
            }
        }
        let implicitPort: Int? = ["https", "trojan", "hysteria2", "hy2", "tuic", "anytls"].contains(scheme) ? 443
            : scheme == "http" ? 80 : nil
        return try makeNode(url.fragment, scheme, url.host, url.port ?? implicitPort, .uri, uri)
    }

    static func validateJSONDepth(_ data: Data) throws {
        var depth = 0
        var quoted = false
        var escaped = false
        for byte in data {
            if quoted {
                if escaped { escaped = false }
                else if byte == 92 { escaped = true }
                else if byte == 34 { quoted = false }
            } else {
                switch byte {
                case 34: quoted = true
                case 91, 123:
                    depth += 1
                    guard depth <= depthLimit else { throw HubError.tooDeep }
                case 93, 125:
                    depth -= 1
                    guard depth >= 0 else { throw HubError.invalidFormat }
                default: break
                }
            }
        }
        guard depth == 0, !quoted else { throw HubError.invalidFormat }
    }

    static func parseJSON(_ text: String) throws -> HubParsedSubscription {
        let data = Data(text.utf8)
        try validateJSONDepth(data)
        guard let root = try? JSONSerialization.jsonObject(with: data) else { throw HubError.invalidFormat }
        try validateJSONKeys(data)
        let records: [[String: Any]]
        if let object = root as? [String: Any], let outbounds = object["outbounds"] as? [[String: Any]] {
            records = outbounds
        } else if let object = root as? [String: Any], object["type"] != nil {
            records = [object]
        } else if let exported = root as? [[String: Any]] {
            records = exported
        } else {
            throw HubError.unsupportedFormat
        }
        return try collect(records) { record in
            guard let kind = (record["type"] as? String)?.lowercased() else { throw HubError.invalidNode }
            if ["vless", "vmess"].contains(kind) {
                guard let uuid = record["uuid"] as? String, UUID(uuidString: uuid) != nil else { throw HubError.invalidNode }
            }
            let tls = record["tls"] as? [String: Any]
            if kind == "vless", let reality = tls?["reality"] as? [String: Any], reality["enabled"] as? Bool == true {
                let utls = tls?["utls"] as? [String: Any]
                guard tls?["enabled"] as? Bool == true, tls?["insecure"] as? Bool != true,
                      utls?["enabled"] as? Bool == true else { throw HubError.invalidReality }
                try validateReality(key: reality["public_key"] as? String, shortID: reality["short_id"] as? String,
                                    name: tls?["server_name"] as? String, flow: record["flow"] as? String,
                                    transport: (record["transport"] as? [String: Any])?["type"] as? String)
            }
            let raw = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes])
            let scheme = kind == "http" && tls?["enabled"] as? Bool == true ? "https" : kind
            return try makeNode(record["tag"] as? String, scheme, record["server"] as? String,
                                port(record["server_port"]), .singBox, String(decoding: raw, as: UTF8.self))
        }
    }

    private static func validateJSONKeys(_ data: Data) throws {
        do { try validateYAML(data) }
        catch HubError.unsafeYAML { throw HubError.invalidFormat }
    }

    static func parseYAML(_ text: String) throws -> HubParsedSubscription {
        try validateYAML(Data(text.utf8))
        let document: Node?
        do { document = try Yams.compose(yaml: text, .default, .default, .utf8) }
        catch { throw HubError.invalidFormat }
        guard let document, let records = document["proxies"]?.sequence ?? document.sequence else {
            throw HubError.unsupportedFormat
        }
        return try collect(records) { record in
            guard let kind = record["type"]?.string?.lowercased() else { throw HubError.invalidNode }
            if ["vless", "vmess"].contains(kind) {
                guard let uuid = record["uuid"]?.string, UUID(uuidString: uuid) != nil else { throw HubError.invalidNode }
            }
            if kind == "vless", let reality = record["reality-opts"] {
                guard record["tls"]?.bool == true, record["skip-cert-verify"]?.bool != true,
                      let fingerprint = record["client-fingerprint"]?.string, !fingerprint.isEmpty else {
                    throw HubError.invalidReality
                }
                try validateReality(key: reality["public-key"]?.string, shortID: reality["short-id"]?.string,
                                    name: record["servername"]?.string, flow: record["flow"]?.string,
                                    transport: record["network"]?.string)
            }
            let raw = try Yams.serialize(node: .sequence(.init([record])))
            let scheme = kind == "http" && record["tls"]?.bool == true ? "https" : kind
            return try makeNode(record["name"]?.string, scheme, record["server"]?.string,
                                record["port"]?.int ?? record["port"]?.string.flatMap(Int.init), .clash, raw)
        }
    }

    /// Check the event stream before constructing a recursive YAML tree. Only
    /// scalar keys are allowed and aliases never reach the composer.
    private static func validateYAML(_ data: Data) throws {
        try data.withUnsafeBytes { buffer in
            var parser = yaml_parser_t()
            guard yaml_parser_initialize(&parser) == 1 else { throw HubError.invalidFormat }
            defer { yaml_parser_delete(&parser) }
            yaml_parser_set_input_string(&parser, buffer.baseAddress?.assumingMemoryBound(to: UInt8.self), buffer.count)
            var frames: [YAMLFrame] = []
            var events = 0
            while true {
                var event = yaml_event_t()
                guard yaml_parser_parse(&parser, &event) == 1 else { throw HubError.invalidFormat }
                defer { yaml_event_delete(&event) }
                events += 1
                guard events <= 250_000 else { throw HubError.tooLarge }
                switch event.type {
                case YAML_STREAM_END_EVENT:
                    return
                case YAML_ALIAS_EVENT:
                    throw HubError.unsafeYAML
                case YAML_MAPPING_START_EVENT, YAML_SEQUENCE_START_EVENT:
                    let isMap = event.type == YAML_MAPPING_START_EVENT
                    if isMap {
                        guard event.data.mapping_start.anchor == nil, event.data.mapping_start.tag == nil else {
                            throw HubError.unsafeYAML
                        }
                    } else {
                        guard event.data.sequence_start.anchor == nil, event.data.sequence_start.tag == nil else {
                            throw HubError.unsafeYAML
                        }
                    }
                    try consume(nil, frames: &frames)
                    guard frames.count < depthLimit else { throw HubError.tooDeep }
                    frames.append(YAMLFrame(expectsKey: isMap, isMap: isMap))
                case YAML_MAPPING_END_EVENT, YAML_SEQUENCE_END_EVENT:
                    _ = frames.popLast()
                case YAML_SCALAR_EVENT:
                    let scalar = event.data.scalar
                    guard scalar.anchor == nil, scalar.tag == nil, let bytes = scalar.value else {
                        throw HubError.unsafeYAML
                    }
                    let value = String(decoding: UnsafeBufferPointer(start: bytes, count: scalar.length), as: UTF8.self)
                    try consume(value, frames: &frames)
                default:
                    break
                }
            }
        }
    }

    private struct YAMLFrame {
        var expectsKey: Bool
        let isMap: Bool
        var keys = Set<String>()
    }

    private static func consume(_ scalar: String?, frames: inout [YAMLFrame]) throws {
        guard let index = frames.indices.last, frames[index].isMap else { return }
        if frames[index].expectsKey {
            guard let scalar, scalar != "<<", frames[index].keys.insert(scalar).inserted else {
                throw HubError.unsafeYAML
            }
        }
        frames[index].expectsKey.toggle()
    }
}
