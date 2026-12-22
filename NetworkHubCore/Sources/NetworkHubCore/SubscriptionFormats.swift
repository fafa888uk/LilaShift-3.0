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
            query[key] = option.value ?? ""
        }
        if scheme == "vless" || scheme == "vmess" {
            guard let user = url.user, UUID(uuidString: user) != nil, url.password == nil else { throw HubError.invalidNode }
        }
        if ["trojan", "hysteria2", "hy2", "tuic", "ss", "shadowsocks", "anytls", "wireguard", "wg"].contains(scheme) {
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
            : scheme == "http" ? 80
            : ["wireguard", "wg"].contains(scheme) ? 51820
            : scheme == "hysteria" ? 443 : nil
        let normalized = scheme == "wg" ? "wireguard" : scheme
        return try makeNode(url.fragment, normalized, url.host, url.port ?? implicitPort, .uri, uri)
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
        if let strings = root as? [String] {
            return try collect(strings) { try parseURI($0) }
        }
        if let object = root as? [String: Any],
           let outbounds = object["outbounds"] as? [[String: Any]],
           outbounds.contains(where: { $0["protocol"] != nil }) {
            return try collect(outbounds) { try parseXrayOutbound($0) }
        }
        if let object = root as? [String: Any], object["protocol"] != nil {
            return try collect([object]) { try parseXrayOutbound($0) }
        }
        let records: [[String: Any]]
        if let object = root as? [String: Any], let outbounds = object["outbounds"] as? [[String: Any]] {
            var all = outbounds
            if let endpoints = object["endpoints"] as? [[String: Any]] { all += endpoints }
            records = all
        } else if let object = root as? [String: Any],
                  let proxies = (object["proxies"] ?? object["servers"] ?? object["nodes"]) as? [[String: Any]] {
            records = proxies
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
            // Structured formats keep the protocol's canonical type name
            // as the scheme ("shadowsocks"); only URI links use "ss".
            // The tunnel converters accept both spellings.
            let scheme = kind == "http" && tls?["enabled"] as? Bool == true ? "https" : kind
            let peer = (record["peers"] as? [[String: Any]])?.first
            return try makeNode((record["tag"] ?? record["name"]) as? String, scheme,
                                (record["server"] ?? record["address"] ?? peer?["address"]) as? String,
                                port(record["server_port"] ?? record["port"] ?? peer?["port"]),
                                .singBox, String(decoding: raw, as: UTF8.self))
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
        if let object = root as? [String: Any],
           let proxies = (object["proxies"] ?? object["proxy"] ?? object["servers"]) as? [[String: Any]] {
            records = proxies
        } else if let list = root as? [[String: Any]] {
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
                guard record["tls"] as? Bool == true, record["skip-cert-verify"] as? Bool != true,
                      let fingerprint = record["client-fingerprint"] as? String, !fingerprint.isEmpty else {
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
                                port(record["port"]), .clash, String(decoding: raw, as: UTF8.self))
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
