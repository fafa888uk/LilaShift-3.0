// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CYaml
import Yams

extension HubSubscriptionParser {
    static func parseURI(_ uri: String) throws -> HubNode {
        guard uri.utf8.count <= uriLimit, let separator = uri.range(of: "://") else { throw HubError.invalidNode }
        let scheme = uri[..<separator.lowerBound].lowercased()
        let payload = String(uri[separator.upperBound...])
        if scheme == "ssr" { return try parseSSR(uri, payload: payload) }
        if scheme == "vmess", !payload.contains("@"),
           let decoded = base64(payload),
           let decodedText = String(data: decoded, encoding: .utf8),
           decodedText.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") {
            try validateJSONDepth(decoded)
            try validateJSONKeys(decoded)
            guard let info = try JSONSerialization.jsonObject(with: decoded) as? [String: Any],
                  let uuid = info["id"] as? String, UUID(uuidString: uuid) != nil else { throw HubError.invalidNode }
            return try makeNode(info["ps"] as? String, scheme, info["add"] as? String,
                                port(info["port"]), .uri, uri, nameIsPercentEncoded: true)
        }
        // v2rayN / Shadowrocket encoded-authority links carry
        // base64([method:]uuid@host:port) instead of a plain authority.
        if scheme == "vless" || scheme == "vmess",
           let legacy = try parseEncodedAuthorityURI(scheme: scheme, uri: uri, payload: payload) {
            return legacy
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
            url = URLComponents(string: uri) ?? URLComponents(string: repairedFragmentEncoding(uri))
        }
        guard let url else { throw HubError.invalidNode }
        var query: [String: String] = [:]
        for option in url.queryItems ?? [] {
            let key = option.name.lowercased()
            query[key] = option.value ?? ""
        }
        if scheme == "vless" || scheme == "vmess" {
            guard let user = url.user, UUID(uuidString: user) != nil, url.password == nil else { throw HubError.invalidNode }
        }
        if ["trojan", "hysteria2", "hy2", "tuic", "ss", "shadowsocks", "anytls", "wireguard", "wg", "ssh", "naive"].contains(scheme) {
            guard let user = url.user, !user.isEmpty else { throw HubError.invalidNode }
        }
        if scheme == "vless" {
            let security = query["security"]?.lowercased()
            let flow = query["flow"]
            let transport = query["type"]?.lowercased()
            if security == "reality" {
                // The uTLS fingerprint is optional at import time:
                // Xray treats it as an optional hint and conversion
                // fills the chrome default when it is absent.
                guard !["1", "true"].contains(query["allowinsecure"]?.lowercased() ?? "") else {
                    throw HubError.invalidReality
                }
                try validateReality(key: query["pbk"], shortID: query["sid"], name: query["sni"], flow: flow, transport: transport)
            } else if query["pbk"] != nil || query["sid"] != nil {
                throw HubError.invalidReality
            } else if let flow, !flow.isEmpty {
                guard flow == "xtls-rprx-vision", security == "tls",
                      transport == nil || transport == "tcp" || transport == "raw" else { throw HubError.invalidReality }
            }
        }
        let implicitPort: Int? = ["https", "trojan", "hysteria2", "hy2", "tuic", "anytls", "naive"].contains(scheme) ? 443
            : scheme == "http" ? 80
            : scheme == "ssh" ? 22
            : ["wireguard", "wg"].contains(scheme) ? 51820
            : scheme == "hysteria" ? 443 : nil
        let normalized = scheme == "wg" ? "wireguard" : scheme
        return try makeNode(url.fragment, normalized, url.host, url.port ?? implicitPort, .uri, uri)
    }

    /// URLComponents refuses a fragment containing a bare "%" or spaces
    /// (common in hand-copied names like "100%直连"); escape only the
    /// fragment so the rest of the link parses untouched.
    static func repairedFragmentEncoding(_ uri: String) -> String {
        guard let hash = uri.firstIndex(of: "#") else { return uri }
        let head = uri[..<hash]
        let fragment = Array(uri[uri.index(after: hash)...])
        var out = ""
        var index = 0
        while index < fragment.count {
            let character = fragment[index]
            if character == "%" {
                let ok = index + 2 < fragment.count
                    && fragment[index + 1].isHexDigit && fragment[index + 2].isHexDigit
                out += ok ? "%" : "%25"
            } else if character == " " {
                out += "%20"
            } else {
                out.append(character)
            }
            index += 1
        }
        return String(head) + "#" + out
    }

    /// v2rayN / Shadowrocket "encoded authority" links:
    /// `vless://base64([method:]uuid@host:port)?tls=1&peer=…&xtls=2&pbk=…`
    /// The whole authority is one Base64 blob and the query uses v2rayN
    /// parameter names (remarks, tls, peer, xtls, pbk, sid, fingerprint).
    /// Returns nil when the link is not this shape so the standard path
    /// proceeds; throws when the shape matches but the decoded authority
    /// or parameters are invalid (a malformed encoded authority is
    /// rejected, never treated as a hostname). On success the link is
    /// rewritten to the standard URI form and parsed by the normal path,
    /// so the stored configuration is the standard link.
    static func parseEncodedAuthorityURI(scheme: String, uri: String, payload: String) throws -> HubNode? {
        // Split payload into authority / query / fragment manually:
        // URLComponents would claim the Base64 blob as the host.
        var rest = payload
        var fragment: String?
        if let hash = rest.firstIndex(of: "#") {
            fragment = String(rest[rest.index(after: hash)...]).removingPercentEncoding
            rest = String(rest[..<hash])
        }
        var authority = rest
        var queryText: String?
        if let mark = rest.firstIndex(of: "?") {
            authority = String(rest[..<mark])
            queryText = String(rest[rest.index(after: mark)...])
        }
        guard !authority.contains("@"), !authority.isEmpty,
              let decoded = base64(authority), let decodedText = String(data: decoded, encoding: .utf8),
              !decodedText.trimmingCharacters(in: .whitespaces).hasPrefix("{"),
              decodedText.contains("@") else { return nil }
        // Decoded form: [method:]uuid@host:port
        guard let at = decodedText.firstIndex(of: "@") else { throw HubError.invalidNode }
        let credentials = decodedText[..<at]
        let endpoint = decodedText[decodedText.index(after: at)...]
        let method: String?
        let uuid: String
        if let colon = credentials.firstIndex(of: ":") {
            method = String(credentials[..<colon]).lowercased()
            uuid = String(credentials[credentials.index(after: colon)...])
        } else {
            method = nil
            uuid = String(credentials)
        }
        guard UUID(uuidString: uuid) != nil else { throw HubError.invalidNode }
        let host: String
        let portText: String
        if endpoint.hasPrefix("[") {
            guard let close = endpoint.firstIndex(of: "]"),
                  endpoint.index(after: close) < endpoint.endIndex,
                  endpoint[endpoint.index(after: close)] == ":" else { throw HubError.invalidNode }
            host = String(endpoint[...close])
            portText = String(endpoint[endpoint.index(close, offsetBy: 2)...])
        } else {
            guard let colon = endpoint.lastIndex(of: ":") else { throw HubError.invalidNode }
            host = String(endpoint[..<colon])
            portText = String(endpoint[endpoint.index(after: colon)...])
        }
        guard validHost(host), let port = Int(portText), (1...65535).contains(port) else { throw HubError.invalidNode }
        var query: [String: String] = [:]
        for pair in (queryText ?? "").split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let key = parts.first, !key.isEmpty else { continue }
            let value = parts.count > 1 ? (String(parts[1]).removingPercentEncoding ?? String(parts[1])) : ""
            query[String(key).lowercased()] = value
        }
        // Security: an explicit security= wins; a Reality public key
        // implies Reality; tls=1 means plain TLS; no marker at all means
        // plaintext (encoded-authority links default to no TLS).
        let hasRealityKey = !(query["pbk"] ?? "").isEmpty
        if scheme == "vmess", hasRealityKey || query["security"]?.lowercased() == "reality" {
            throw HubError.invalidNode // VMess has no Reality form.
        }
        let security: String
        switch query["security"]?.lowercased() {
        case "reality": security = "reality"
        case "tls": security = "tls"
        case "none": security = "none"
        default:
            if hasRealityKey { security = "reality" }
            else if ["1", "true"].contains(query["tls"]?.lowercased() ?? "") { security = "tls" }
            else { security = "none" }
        }
        // Flow: xtls=2 is XTLS Vision; xtls=1 was the retired XTLS Direct
        // and unknown values are rejected rather than guessed.
        var flow: String?
        if let explicit = query["flow"], !explicit.isEmpty {
            flow = explicit
        } else if let xtls = query["xtls"], !xtls.isEmpty, xtls != "0" {
            guard xtls == "2" else { throw HubError.invalidNode }
            flow = "xtls-rprx-vision"
        }
        // Transport: obfs=websocket/grpc in this format family.
        var transport: String?
        var transportHost: String?
        var transportPath: String?
        var serviceName: String?
        let declaredType = query["type"]?.lowercased()
        let transportKind = declaredType == "websocket" ? "ws" : (declaredType ?? query["obfs"]?.lowercased())
        switch transportKind {
        case nil, "", "tcp", "none", "raw": break
        case "ws", "websocket":
            transport = "ws"
            transportHost = query["obfsparam"] ?? query["host"]
            transportPath = query["path"]
        case "grpc":
            transport = "grpc"
            serviceName = query["path"] ?? query["servicename"]
        default:
            throw HubError.invalidNode
        }
        var components = URLComponents()
        components.scheme = scheme
        components.user = uuid
        components.host = host.hasPrefix("[") ? String(host.dropFirst().dropLast()) : host
        components.port = port
        var items: [URLQueryItem] = []
        func add(_ name: String, _ value: String?) {
            if let value, !value.isEmpty { items.append(URLQueryItem(name: name, value: value)) }
        }
        if scheme == "vless" {
            add("encryption", (method == nil || method == "auto") ? "none" : method)
        } else {
            guard method == nil || method == "auto" || method == "aes-128-gcm" else { throw HubError.invalidNode }
            add("encryption", method ?? "auto")
        }
        add("security", security)
        add("sni", query["sni"] ?? query["peer"])
        add("fp", query["fp"] ?? query["fingerprint"])
        if security == "reality" {
            add("pbk", query["pbk"])
            add("sid", query["sid"])
            add("spx", query["spx"])
        }
        add("flow", flow)
        add("type", transport)
        add("host", transportHost)
        add("path", transportPath)
        add("serviceName", serviceName)
        if !items.isEmpty { components.queryItems = items }
        let name = (fragment?.isEmpty == false ? fragment : nil) ?? query["remark"] ?? query["remarks"]
        components.fragment = name
        guard let normalized = components.string else { throw HubError.invalidNode }
        return try parseURI(normalized)
    }

    /// Arrays whose elements are not all dictionaries must not fail the
    /// whole import: non-dictionary elements become empty records, which
    /// the per-record parser then counts as rejected while valid
    /// siblings are kept.
    static func tolerantRecords(_ value: Any?) -> [[String: Any]]? {
        guard let list = value as? [Any] else { return nil }
        return list.map { ($0 as? [String: Any]) ?? [:] }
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

    // SIP008 v1: import supported standalone nodes only. Never forward feed metadata,
    // plugin directives or arbitrary custom fields into the tunnel configuration.
    private static func parseSIP008(_ servers: [[String: Any]]) throws -> HubParsedSubscription {
        var seen = Set<UUID>()
        return try collect(servers) { entry in
            guard entry["type"] == nil, let rawID = entry["id"] as? String,
                  let id = UUID(uuidString: rawID), !seen.contains(id),
                  let host = entry["server"] as? String, !host.contains("["), !host.contains("]"),
                  entry["server_port"] is NSNumber, let number = port(entry["server_port"]),
                  let method = entry["method"] as? String, let password = entry["password"] as? String,
                  let remarks = entry["remarks"] as? String,
                  entry["plugin"] == nil || entry["plugin"] as? String == "",
                  entry["plugin_opts"] == nil || entry["plugin_opts"] as? String == ""
            else { throw HubError.invalidNode }
            try HubManualNode.validateSSCredentials(cipher: method, password: password)
            let label = String(remarks.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180))
            let record: [String: Any] = [
                "type": "shadowsocks", "server": host, "server_port": number, "method": method,
                "password": password, "tag": label.isEmpty ? host : label
            ]
            let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes])
            var node = try makeNode(label, "shadowsocks", host, number, .singBox, String(decoding: data, as: UTF8.self),
                                    nameIsPercentEncoded: true)
            node.sip008ServerID = id
            seen.insert(id)
            return node
        }
    }

    static func parseJSON(_ text: String) throws -> HubParsedSubscription {
        let data = Data(text.utf8)
        try validateJSONDepth(data)
        guard let root = try? JSONSerialization.jsonObject(with: data) else { throw HubError.invalidFormat }
        try validateJSONKeys(data)
        if let strings = root as? [String] {
            return try collect(strings) { try parseURI($0) }
        }
        if let object = root as? [String: Any],
           let outbounds = tolerantRecords(object["outbounds"]),
           outbounds.contains(where: { $0["protocol"] != nil }) {
            return try collect(outbounds) { try parseXrayOutbound($0) }
        }
        if let object = root as? [String: Any], object["protocol"] != nil {
            return try collect([object]) { try parseXrayOutbound($0) }
        }
        if let object = root as? [String: Any], object["proxies"] == nil, object["outbounds"] == nil,
           let servers = tolerantRecords(object["servers"]),
           servers.contains(where: { $0["type"] == nil && $0["method"] != nil }) {
            guard object["version"] is NSNumber, port(object["version"]) == 1 else { throw HubError.unsupportedFormat }
            return try parseSIP008(servers)
        }
        let records: [[String: Any]]
        if let object = root as? [String: Any], let outbounds = tolerantRecords(object["outbounds"]) {
            var all = outbounds
            if let endpoints = tolerantRecords(object["endpoints"]) { all += endpoints }
            records = all
        } else if let object = root as? [String: Any],
                  let proxies = tolerantRecords(object["proxies"] ?? object["servers"] ?? object["nodes"]) {
            records = proxies
        } else if let object = root as? [String: Any], object["type"] != nil {
            records = [object]
        } else if let exported = tolerantRecords(root) {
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
                guard tls?["enabled"] as? Bool == true, tls?["insecure"] as? Bool != true else {
                    throw HubError.invalidReality
                }
                try validateReality(key: reality["public_key"] as? String, shortID: reality["short_id"] as? String,
                                    name: tls?["server_name"] as? String, flow: record["flow"] as? String,
                                    transport: (record["transport"] as? [String: Any])?["type"] as? String)
            }
            let raw = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes])
            // Structured formats keep the protocol's canonical type name
            // as the scheme ("shadowsocks"); only URI links use "ss".
            // The tunnel converters accept both spellings.
            let scheme = kind == "http" && tls?["enabled"] as? Bool == true ? "https" : kind
            let peer = (record["peers"] as? [[String: Any]])?.first
            return try makeNode((record["tag"] ?? record["name"]) as? String, scheme,
                                (record["server"] ?? record["address"] ?? peer?["address"]) as? String,
                                port(record["server_port"] ?? record["port"] ?? peer?["port"]),
                                .singBox, String(decoding: raw, as: UTF8.self), nameIsPercentEncoded: true)
        }
    }

    static func hasProxyProviders(_ object: [String: Any]) -> Bool {
        guard let providers = object["proxy-providers"] as? [String: Any], !providers.isEmpty else { return false }
        return providers.values.contains { value in
            guard let provider = value as? [String: Any], let url = provider["url"] as? String else { return false }
            return !url.isEmpty
        }
    }

    static func validateJSONKeys(_ data: Data) throws {
        do { try validateYAML(data, strictKeys: true) }
        catch HubError.unsafeYAML { throw HubError.invalidFormat }
    }

    static func parseYAML(_ text: String) throws -> HubParsedSubscription {
        try validateYAML(Data(text.utf8), strictKeys: false)
        var document: Node?
        var sawDuplicateKeys = false
        do { document = try Yams.compose(yaml: text, .default, .default, .utf8) }
        catch {
            sawDuplicateKeys = isDuplicatedKeysError(error)
            // Tolerate custom tags (!foo) by stripping tag tokens and retrying.
            let stripped = text.replacingOccurrences(
                of: "(^|[\\s:\\[,])![A-Za-z0-9_/-]+[ ]*", with: "$1", options: .regularExpression)
            do { document = try Yams.compose(yaml: stripped, .default, .default, .utf8) }
            catch {
                sawDuplicateKeys = sawDuplicateKeys || isDuplicatedKeysError(error)
                if !sawDuplicateKeys { throw HubError.invalidFormat }
            }
            if document == nil, !sawDuplicateKeys { throw HubError.invalidFormat }
        }
        let root: Any
        if let document {
            root = yamlValue(document, depth: 0)
        } else if sawDuplicateKeys {
            // Yams >= 5.2 refuses duplicate mapping keys outright
            // (YamlError.duplicatedKeysInMapping), but subscription
            // imports promise last-wins semantics, so rebuild the value
            // tree from the raw libyaml event stream instead.
            root = try YAMLEventValueBuilder().run(Data(text.utf8))
        } else {
            throw HubError.unsupportedFormat
        }
        let records: [[String: Any]]
        if let object = root as? [String: Any] {
            let proxies = tolerantRecords(object["proxies"] ?? object["proxy"] ?? object["servers"])
            if let proxies, !proxies.isEmpty {
                records = proxies
            } else if hasProxyProviders(object) {
                // Airport-style Clash configs often ship only
                // proxy-providers (remote subscription references) and no
                // inline nodes; name that instead of "no supported nodes".
                throw HubError.providerOnlyConfig
            } else if let proxies {
                records = proxies
            } else {
                throw HubError.unsupportedFormat
            }
        } else if let list = tolerantRecords(root) {
            records = list
        } else {
            throw HubError.unsupportedFormat
        }
        return try collect(records) { record in
            guard let kind = (record["type"] as? String)?.lowercased() else { throw HubError.invalidNode }
            if ["vless", "vmess"].contains(kind) {
                guard let uuid = record["uuid"] as? String, UUID(uuidString: uuid) != nil else { throw HubError.invalidNode }
            }
            if kind == "vless", let reality = record["reality-opts"] as? [String: Any] {
                guard record["tls"] as? Bool == true, record["skip-cert-verify"] as? Bool != true else {
                    throw HubError.invalidReality
                }
                try validateReality(key: reality["public-key"] as? String, shortID: reality["short-id"] as? String,
                                    name: record["servername"] as? String, flow: record["flow"] as? String,
                                    transport: record["network"] as? String)
            }
            // Anchors/aliases/merge keys are already expanded; store the
            // record as a JSON array (valid YAML) so re-import and tunnel
            // conversion never see alias syntax again.
            let raw = try JSONSerialization.data(withJSONObject: [record],
                                                 options: [.sortedKeys, .withoutEscapingSlashes])
            let scheme = kind == "http" && record["tls"] as? Bool == true ? "https" : kind
            return try makeNode(record["name"] as? String, scheme, record["server"] as? String,
                                port(record["port"]), .clash, String(decoding: raw, as: UTF8.self),
                                nameIsPercentEncoded: true)
        }
    }

    private static func isDuplicatedKeysError(_ error: Error) -> Bool {
        guard let yamlError = error as? YamlError else { return false }
        if case .duplicatedKeysInMapping = yamlError { return true }
        return false
    }

    /// Yams node -> Foundation value with merge keys (<<) expanded,
    /// duplicate keys keeping the last value and complex keys skipped.
    static func yamlValue(_ node: Node, depth: Int) -> Any {
        guard depth <= depthLimit else { return NSNull() }
        if let mapping = node.mapping {
            var result: [String: Any] = [:]
            for pair in mapping {
                guard let key = pair.key.string else { continue }
                if key == "<<" {
                    let merged = yamlValue(pair.value, depth: depth + 1)
                    let sources = (merged as? [[String: Any]]) ?? [merged as? [String: Any]].compactMap { $0 }
                    for source in sources {
                        for (mergedKey, mergedValue) in source where result[mergedKey] == nil {
                            result[mergedKey] = mergedValue
                        }
                    }
                } else {
                    result[key] = yamlValue(pair.value, depth: depth + 1)
                }
            }
            return result
        }
        if let sequence = node.sequence {
            return sequence.map { yamlValue($0, depth: depth + 1) }
        }
        if let flag = node.bool { return flag }
        if let integer = node.int { return integer }
        if let float = node.float { return Double(float) }
        return node.string ?? ""
    }

    /// Check the event stream before constructing a recursive YAML tree:
    /// depth/event/alias bounds only. Anchors, aliases, tags, duplicate
    /// keys, merge keys and complex keys are accepted for YAML.
    private static func validateYAML(_ data: Data, strictKeys: Bool) throws {
        try data.withUnsafeBytes { buffer in
            var parser = yaml_parser_t()
            guard yaml_parser_initialize(&parser) == 1 else { throw HubError.invalidFormat }
            defer { yaml_parser_delete(&parser) }
            yaml_parser_set_input_string(&parser, buffer.baseAddress?.assumingMemoryBound(to: UInt8.self), buffer.count)
            var frames: [YAMLFrame] = []
            var events = 0
            var aliases = 0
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
                    // Anchors/aliases are normal in Clash configs. Bound
                    // expansion work instead of rejecting them.
                    aliases += 1
                    guard aliases <= 10_000 else { throw HubError.tooLarge }
                    try consume(nil, frames: &frames, strictKeys: strictKeys)
                case YAML_MAPPING_START_EVENT, YAML_SEQUENCE_START_EVENT:
                    let isMap = event.type == YAML_MAPPING_START_EVENT
                    try consume(nil, frames: &frames, strictKeys: strictKeys)
                    guard frames.count < depthLimit else { throw HubError.tooDeep }
                    frames.append(YAMLFrame(expectsKey: isMap, isMap: isMap))
                case YAML_MAPPING_END_EVENT, YAML_SEQUENCE_END_EVENT:
                    _ = frames.popLast()
                case YAML_SCALAR_EVENT:
                    let scalar = event.data.scalar
                    guard let bytes = scalar.value else { throw HubError.invalidFormat }
                    let value = String(decoding: UnsafeBufferPointer(start: bytes, count: scalar.length), as: UTF8.self)
                    try consume(value, frames: &frames, strictKeys: strictKeys)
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

    private static func consume(_ scalar: String?, frames: inout [YAMLFrame], strictKeys: Bool) throws {
        guard let index = frames.indices.last, frames[index].isMap else { return }
        if frames[index].expectsKey, strictKeys {
            // JSON only: duplicate/complex keys stay rejected there.
            guard let scalar, scalar != "<<", frames[index].keys.insert(scalar).inserted else {
                throw HubError.invalidFormat
            }
        }
        frames[index].expectsKey.toggle()
    }
}

/// Builds the same Foundation value tree `yamlValue` produces from a
/// composed Yams Node, but straight from the libyaml event stream.
/// Used only when Yams.compose rejects a document for duplicate keys:
/// merge keys (<<) expand into missing keys only, duplicate keys keep
/// the last value, complex (non-scalar) keys are skipped and plain
/// scalars resolve bool/int/float with Yams' rules. Anchors that are
/// still under construction (recursive aliases) yield NSNull, matching
/// the depth-bounded behaviour of the composed path.
private final class YAMLEventValueBuilder {
    private var parser = yaml_parser_t()
    private var anchors: [String: Any] = [:]
    private var building: Set<String> = []

    private struct Event {
        var type: yaml_event_type_t
        var scalar = ""
        var style: yaml_scalar_style_t = YAML_PLAIN_SCALAR_STYLE
        var tag: String?
        var anchor: String?
    }

    func run(_ data: Data) throws -> Any {
        try data.withUnsafeBytes { buffer in
            guard yaml_parser_initialize(&parser) == 1 else { throw HubError.invalidFormat }
            defer { yaml_parser_delete(&parser) }
            yaml_parser_set_input_string(&parser, buffer.baseAddress?.assumingMemoryBound(to: UInt8.self), buffer.count)
            while true {
                let event = try nextEvent()
                switch event.type {
                case YAML_STREAM_START_EVENT, YAML_DOCUMENT_START_EVENT:
                    continue
                case YAML_STREAM_END_EVENT:
                    throw HubError.unsupportedFormat
                default:
                    return try buildValue(first: event, depth: 0)
                }
            }
        }
    }

    private func nextEvent() throws -> Event {
        var event = yaml_event_t()
        guard yaml_parser_parse(&parser, &event) == 1 else { throw HubError.invalidFormat }
        defer { yaml_event_delete(&event) }
        var result = Event(type: event.type)
        switch event.type {
        case YAML_SCALAR_EVENT:
            let scalar = event.data.scalar
            if let bytes = scalar.value {
                result.scalar = String(decoding: UnsafeBufferPointer(start: bytes, count: scalar.length), as: UTF8.self)
            }
            result.style = scalar.style
            result.tag = cString(scalar.tag)
            result.anchor = cString(scalar.anchor)
        case YAML_ALIAS_EVENT:
            result.anchor = cString(event.data.alias.anchor)
        case YAML_SEQUENCE_START_EVENT:
            result.tag = cString(event.data.sequence_start.tag)
            result.anchor = cString(event.data.sequence_start.anchor)
        case YAML_MAPPING_START_EVENT:
            result.tag = cString(event.data.mapping_start.tag)
            result.anchor = cString(event.data.mapping_start.anchor)
        default:
            break
        }
        return result
    }

    private func cString(_ pointer: UnsafeMutablePointer<yaml_char_t>?) -> String? {
        guard let pointer else { return nil }
        var bytes: [UInt8] = []
        var current = pointer
        while current.pointee != 0 {
            bytes.append(current.pointee)
            current += 1
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func skipValue(first event: Event) throws {
        switch event.type {
        case YAML_SEQUENCE_START_EVENT, YAML_MAPPING_START_EVENT:
            var open = 1
            while open > 0 {
                let next = try nextEvent()
                switch next.type {
                case YAML_SEQUENCE_START_EVENT, YAML_MAPPING_START_EVENT:
                    open += 1
                case YAML_SEQUENCE_END_EVENT, YAML_MAPPING_END_EVENT:
                    open -= 1
                default:
                    break
                }
            }
        default:
            break
        }
    }

    private func buildValue(first event: Event, depth: Int) throws -> Any {
        switch event.type {
        case YAML_SCALAR_EVENT:
            let value = resolveScalar(event)
            if let anchor = event.anchor { anchors[anchor] = value }
            return value
        case YAML_ALIAS_EVENT:
            guard let anchor = event.anchor, !building.contains(anchor),
                  let value = anchors[anchor] else { return NSNull() }
            return value
        case YAML_SEQUENCE_START_EVENT:
            guard depth <= HubSubscriptionParser.depthLimit else {
                try skipValue(first: event)
                return NSNull()
            }
            if let anchor = event.anchor { building.insert(anchor) }
            var values: [Any] = []
            while true {
                let next = try nextEvent()
                if next.type == YAML_SEQUENCE_END_EVENT { break }
                values.append(try buildValue(first: next, depth: depth + 1))
            }
            if let anchor = event.anchor {
                building.remove(anchor)
                anchors[anchor] = values
            }
            return values
        case YAML_MAPPING_START_EVENT:
            guard depth <= HubSubscriptionParser.depthLimit else {
                try skipValue(first: event)
                return NSNull()
            }
            if let anchor = event.anchor { building.insert(anchor) }
            var result: [String: Any] = [:]
            while true {
                let keyEvent = try nextEvent()
                if keyEvent.type == YAML_MAPPING_END_EVENT { break }
                // Scalar keys are used verbatim, like Node.string; any
                // other key shape is consumed and the pair skipped.
                let keyText = keyEvent.type == YAML_SCALAR_EVENT ? keyEvent.scalar : nil
                _ = try buildValue(first: keyEvent, depth: depth + 1)
                let valueEvent = try nextEvent()
                if keyText == "<<" {
                    let merged = try buildValue(first: valueEvent, depth: depth + 1)
                    let sources = (merged as? [[String: Any]]) ?? [merged as? [String: Any]].compactMap { $0 }
                    for source in sources {
                        for (mergedKey, mergedValue) in source where result[mergedKey] == nil {
                            result[mergedKey] = mergedValue
                        }
                    }
                } else if let keyText {
                    result[keyText] = try buildValue(first: valueEvent, depth: depth + 1)
                } else {
                    _ = try buildValue(first: valueEvent, depth: depth + 1)
                }
            }
            if let anchor = event.anchor {
                building.remove(anchor)
                anchors[anchor] = result
            }
            return result
        default:
            return NSNull()
        }
    }

    /// Plain-scalar resolution mirroring the order yamlValue applies to
    /// a composed Node: bool, then int, then float, else the raw string.
    /// Quoted/literal scalars and custom-tagged scalars stay strings.
    private func resolveScalar(_ event: Event) -> Any {
        let coreTags: Set<String?> = [nil, "!", "tag:yaml.org,2002:str", "tag:yaml.org,2002:bool",
                                      "tag:yaml.org,2002:int", "tag:yaml.org,2002:float"]
        guard event.style == YAML_PLAIN_SCALAR_STYLE, coreTags.contains(event.tag) else {
            return event.scalar
        }
        let value = event.scalar
        switch value {
        case "y", "Y", "yes", "Yes", "YES", "true", "True", "TRUE", "on", "On", "ON":
            return true
        case "n", "N", "no", "No", "NO", "false", "False", "FALSE", "off", "Off", "OFF":
            return false
        default:
            break
        }
        if let integer = yamlInteger(value) { return integer }
        if let float = yamlFloat(value) { return float }
        return value
    }

    private func yamlInteger(_ value: String) -> Int? {
        let cleaned = value.replacingOccurrences(of: "_", with: "")
        var body = cleaned
        var sign = 1
        if body.hasPrefix("-") {
            sign = -1
            body.removeFirst()
        } else if body.hasPrefix("+") {
            body.removeFirst()
        }
        guard !body.isEmpty else { return nil }
        let parsed: Int?
        if body.hasPrefix("0b") {
            parsed = Int(body.dropFirst(2), radix: 2)
        } else if body.hasPrefix("0x") {
            parsed = Int(body.dropFirst(2), radix: 16)
        } else if body.count > 1, body.hasPrefix("0") {
            parsed = Int(body, radix: 8)
        } else {
            parsed = Int(body)
        }
        return parsed.map { $0 * sign }
    }

    private func yamlFloat(_ value: String) -> Double? {
        switch value {
        case ".inf", ".Inf", ".INF", "+.inf", "+.Inf", "+.INF":
            return .infinity
        case "-.inf", "-.Inf", "-.INF":
            return -.infinity
        case ".nan", ".NaN", ".NAN":
            return .nan
        default:
            break
        }
        // Yams only resolves plain forms that carry a fraction point;
        // bare digit strings stay ints or strings, never floats.
        guard value.contains(".") else { return nil }
        return Double(value.replacingOccurrences(of: "_", with: ""))
    }
}
