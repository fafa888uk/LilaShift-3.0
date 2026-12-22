// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum HubError: String, Error, LocalizedError, Sendable {
    case tooLarge, tooDeep, invalidFormat, unsupportedFormat, invalidNode, invalidReality
    case unsafeYAML, invalidURL, httpFailure, unavailable, storageFailure, unsupportedVersion
    case duplicateSource, missingSource, invalidBackup

    public var errorDescription: String? {
        switch self {
        case .tooLarge: "输入超过大小或节点数量上限。"
        case .tooDeep: "配置嵌套层级超过上限。"
        case .invalidFormat: "订阅内容格式无效，无法识别为节点列表或配置文件。"
        case .unsupportedFormat: "未找到支持的节点：请确认是 Clash YAML、Shadowrocket/Surge/Loon/Quantumult X 配置、sing-box/V2Ray JSON、Base64 订阅或节点链接。"
        case .invalidNode: "节点协议不支持，或服务器、端口、凭据无效。"
        case .invalidReality: "VLESS Reality 节点的 TLS、传输或 Vision 参数无效或不支持。"
        case .unsafeYAML: "YAML 内容不安全或无法展开，已拒绝导入。"
        case .invalidURL: "请输入有效的 HTTPS 订阅地址（不能带账号密码）。"
        case .httpFailure: "订阅服务器返回了失败响应。"
        case .unavailable: "网络请求未完成，请检查连接后重试。"
        case .storageFailure: "无法访问受保护的存储。"
        case .unsupportedVersion: "此数据需要更新版本的紫序。"
        case .duplicateSource: "该订阅已存在。"
        case .missingSource: "该订阅已不存在。"
        case .invalidBackup: "备份无效或恢复密钥不正确。"
        }
    }
}

public enum HubNodeFormat: String, Codable, Sendable {
    case uri, clash, singBox

    public var fileExtension: String {
        switch self {
        case .uri: "txt"
        case .clash: "yaml"
        case .singBox: "json"
        }
    }
}

public struct HubNode: Codable, Identifiable, Sendable {
    public var id = UUID()
    public let name: String
    public let scheme: String
    public let host: String
    public let port: UInt16
    public let format: HubNodeFormat
    public let configuration: String
    public var customName: String?
    public var group: String?
    public var favorite = false
    public var samples: [HubProbeSample] = []

    public var displayName: String { customName ?? name }
    public var export: String {
        switch format {
        case .uri: configuration + "\n"
        case .clash: "proxies:\n" + configuration.split(separator: "\n").map { "  " + $0 }.joined(separator: "\n") + "\n"
        case .singBox: "{\"outbounds\":[" + configuration + "]}\n"
        }
    }

    var identity: String {
        [format.rawValue, scheme, host.lowercased(), String(port), configuration].joined(separator: "\u{0}")
    }
}

public struct HubParsedSubscription: Sendable {
    public let nodes: [HubNode]
    public let rejected: Int
    public let invalidReality: Int
}

public enum HubSubscriptionParser {
    public static let byteLimit = 4 * 1024 * 1024
    public static let nodeLimit = 10_000
    static let depthLimit = 32
    static let uriLimit = 16 * 1024
    static let schemes: Set<String> = [
        "vless", "vmess", "ss", "shadowsocks", "trojan", "hysteria2",
        "hy2", "hysteria", "tuic", "socks", "socks4", "socks5", "http", "https", "anytls", "ssr", "wireguard", "wg"
    ]

    public static func parse(_ data: Data) throws -> HubParsedSubscription {
        try Task.checkCancellation()
        guard data.count <= byteLimit else { throw HubError.tooLarge }
        guard let value = String(data: data, encoding: .utf8) else { throw HubError.invalidFormat }
        let text = value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        return try parse(text, allowBase64: true)
    }

    private static func parse(_ text: String, allowBase64: Bool) throws -> HubParsedSubscription {
        try Task.checkCancellation()
        guard !text.isEmpty else { throw HubError.invalidFormat }
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("//") }
        if lines.count == 1, let only = lines.first, isOneClickLink(only) {
            throw HubError.unsupportedFormat
        }
        let uriLines = lines.filter { line in
            guard let separator = line.range(of: "://") else { return false }
            return schemes.contains(line[..<separator.lowerBound].lowercased())
        }
        if !uriLines.isEmpty, uriLines.count * 2 >= lines.count {
            guard lines.count <= nodeLimit else { throw HubError.tooLarge }
            // Lines that are not node URIs (unknown schemes, stray text)
            // count as rejected instead of being silently dropped.
            return try collect(lines) { try parseURI($0) }
        }
        // Conf files open with an INI section header ("[Proxy]"), so the
        // conf check must run before the "[" JSON prefix check.
        if looksLikeConf(text) { return try parseConf(text) }
        if text.hasPrefix("{") || text.hasPrefix("[") { return try parseJSON(text) }
        if allowBase64, let decoded = base64(text), let decodedText = String(data: decoded, encoding: .utf8) {
            return try parse(decodedText.trimmingCharacters(in: .whitespacesAndNewlines), allowBase64: false)
        }
        return try parseYAML(text)
    }

    public static func subscriptionURL(_ text: String) throws -> URL {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.utf8.count <= uriLimit else { throw HubError.tooLarge }
        for _ in 0..<4 {
            let lowered = raw.lowercased()
            if lowered.hasPrefix("sub://") {
                let wrapped = String(raw.dropFirst(6))
                raw = wrapped.removingPercentEncoding ?? wrapped
                if !raw.lowercased().hasPrefix("https://"),
                   let decoded = base64(raw), let candidate = String(data: decoded, encoding: .utf8) {
                    raw = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                continue
            }
            if let unwrapped = unwrapOneClickLink(raw) { raw = unwrapped; continue }
            break
        }
        guard let components = URLComponents(string: raw), components.scheme?.lowercased() == "https",
              let host = components.host, validHost(host), components.user == nil, components.password == nil,
              components.fragment == nil, components.port == nil || (1...65535).contains(components.port ?? 0),
              let url = components.url else { throw HubError.invalidURL }
        return url
    }

    static func base64(_ value: String) -> Data? {
        var normalized = value.filter { !$0.isWhitespace }
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = normalized.utf8.count % 4
        guard remainder != 1 else { return nil }
        if remainder != 0 { normalized.append(String(repeating: "=", count: 4 - remainder)) }
        return Data(base64Encoded: normalized)
    }

    static func collect<T: Collection>(_ entries: T, parse: (T.Element) throws -> HubNode) throws -> HubParsedSubscription {
        guard entries.count <= nodeLimit else { throw HubError.tooLarge }
        var nodes: [HubNode] = []
        var seen = Set<String>()
        var rejected = 0
        var invalidReality = 0
        for entry in entries {
            try Task.checkCancellation()
            do {
                let node = try parse(entry)
                if seen.insert(node.identity).inserted { nodes.append(node) }
            } catch HubError.invalidReality {
                invalidReality += 1
            } catch {
                rejected += 1
            }
        }
        try Task.checkCancellation()
        guard !nodes.isEmpty else {
            throw invalidReality > 0 ? HubError.invalidReality : HubError.unsupportedFormat
        }
        return HubParsedSubscription(nodes: nodes, rejected: rejected, invalidReality: invalidReality)
    }

    static func validHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.utf8.count <= 253 else { return false }
        let valid = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_:[]")
        return host.unicodeScalars.allSatisfy(valid.contains)
    }

    static func makeNode(
        _ name: String?, _ scheme: String, _ host: String?, _ port: Int?,
        _ format: HubNodeFormat, _ configuration: String
    ) throws -> HubNode {
        guard schemes.contains(scheme), let host, validHost(host),
              let port, let number = UInt16(exactly: port), number > 0 else { throw HubError.invalidNode }
        let label = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
        return HubNode(name: String((label.flatMap { $0.isEmpty ? nil : $0 } ?? endpoint).prefix(180)),
                       scheme: scheme, host: endpoint, port: number, format: format, configuration: configuration)
    }

    static func port(_ value: Any?) -> Int? {
        if let string = value as? String { return Int(string) }
        guard let number = value as? NSNumber,
              String(cString: number.objCType) != "c",
              number.doubleValue.rounded() == number.doubleValue else { return nil }
        return Int(exactly: number.doubleValue)
    }

    static func validateReality(key: String?, shortID: String?, name: String?, flow: String?, transport: String?) throws {
        let validID = shortID.map { value in
            value.utf8.count <= 16 && value.utf8.count.isMultiple(of: 2) && value.utf8.allSatisfy {
                (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
            }
        } ?? true
        guard let key, base64(key)?.count == 32, let name, validHost(name), validID,
              flow == nil || flow == "" || flow == "xtls-rprx-vision",
              flow != "xtls-rprx-vision" || transport == nil || transport == "tcp" || transport == "raw" else {
            throw HubError.invalidReality
        }
    }
}

public struct HubQuota: Codable, Equatable, Sendable {
    public let upload: UInt64?
    public let download: UInt64?
    public let total: UInt64?
    public let expiration: Date?

    public var remaining: UInt64? {
        guard let total, total > 0, let upload, let download else { return nil }
        return download >= total || upload >= total - download ? 0 : total - download - upload
    }

    public init(header: String?) {
        var values: [String: UInt64] = [:]
        for part in (header ?? "").split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pair.count == 2, let value = UInt64(pair[1]), pair[1].utf8.allSatisfy({ (48...57).contains($0) }) {
                values[pair[0].lowercased()] = value
            }
        }
        upload = values["upload"]
        download = values["download"]
        total = values["total"]
        expiration = values["expire"].flatMap { (1...253_402_300_799).contains($0) ? Date(timeIntervalSince1970: Double($0)) : nil }
    }
}
