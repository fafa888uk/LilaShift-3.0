// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum HubError: String, Error, LocalizedError, Sendable {
    case tooLarge, tooDeep, invalidFormat, unsupportedFormat, invalidNode, invalidReality
    case unsafeYAML, invalidURL, httpFailure, unavailable, storageFailure, unsupportedVersion
    case duplicateSource, missingSource, invalidBackup
    case providerOnlyConfig, htmlResponse, remoteSectionsOnly, managedRemoteOnly, remoteLinkOnly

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
        case .providerOnlyConfig: "这份配置本身不含节点，只有订阅地址（proxy-providers）。请复制其中 provider 的订阅链接，用「HTTPS / sub://」方式导入；或改用服务商提供的完整 Clash 配置文件。"
        case .htmlResponse: "拿到的内容是一个网页（可能是登录页或验证页），不是订阅内容。请确认订阅链接正确、未过期，或向服务商索取原始订阅链接。"
        case .remoteSectionsOnly: "这份配置的节点写在远程订阅引用里，本文件本身不含节点。请复制其中的订阅链接，用「HTTPS / sub://」方式逐个导入。"
        case .managedRemoteOnly: "这份托管配置本身不含节点，节点在远程订阅里。请在原软件里打开该订阅导出节点，或复制订阅链接用「HTTPS / sub://」导入。"
        case .remoteLinkOnly: "这是一个订阅链接（sub:// 或一键导入链接），本身不含节点，需要联网获取。请用「HTTPS / sub://」方式导入。"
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
    // A provider ID is scoped to one feed; never use it as the UUID of a local node.
    var sip008ServerID: UUID?

    public var displayName: String {
        // customName 是用户手填的名字，原样显示，永不解码；只有导入入库的
        // name 做兜底解码，治旧版本存入的字面 %20 等存量坏名。
        if let customName { return customName }
        return Self.decodedPercentEncodedName(name)
    }

    /// 条件百分号解码：仅当字符串含至少一个合法的 %XX 序列、且其中
    /// 每一个 % 后都跟两位十六进制数字时才解码；无 %XX、含非法 %
    /// 序列（如 %ZZ、末尾孤 %）或解码失败时一律保留原文，永不崩溃。
    /// 注意这是单次解码：字面含 %XX 的真实名称会被解一次，这是
    /// 报告 PHASE1-FINDINGS-20270101 第 2 节写明的取舍（概率极低）。
    static func decodedPercentEncodedName(_ value: String) -> String {
        guard value.contains("%") else { return value }
        func isASCIIHexDigit(_ character: Character) -> Bool {
            guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first else { return false }
            return (48...57).contains(scalar.value) || (65...70).contains(scalar.value) || (97...102).contains(scalar.value)
        }
        let characters = Array(value)
        var sawEncodedSequence = false
        var index = 0
        while index < characters.count {
            if characters[index] == "%" {
                guard index + 2 < characters.count,
                      isASCIIHexDigit(characters[index + 1]),
                      isASCIIHexDigit(characters[index + 2]) else { return value }
                sawEncodedSequence = true
                index += 3
            } else {
                index += 1
            }
        }
        guard sawEncodedSequence, let decoded = value.removingPercentEncoding else { return value }
        return decoded
    }

    /// vmess 链接是 base64(JSON) 形态、名称在 JSON 的 `ps` 字段
    /// 里：解开后只替换 `ps`、其余键值原样保留，再按 vmess 惯例
    /// 重新 base64 编码回 `vmess://` 链接。非 vmess 链接、base64
    /// 或 JSON 解不开、解开不是 JSON 对象、或没有字符串 `ps` 时
    /// 一律原样返回，永不崩溃、绝不凭空造字段。重组时 JSON 键序
    /// 改为 sortedKeys 的字典序（vmess 客户端按字段名取值，键序
    /// 无语义），其余字段的值与类型不变。入库回写
    /// （configurationReplacingName 的 .uri 分支）与分享导出
    /// （HubShareLink.uri）共用此函数，不另写第二套。
    static func vmessLinkReplacingName(_ link: String, with newName: String) -> String {
        guard let separator = link.range(of: "://"),
              link[..<separator.lowerBound].lowercased() == "vmess" else { return link }
        let rest = link[separator.upperBound...]
        // base64 字母表不含 ? 与 #，其后若有查询/片段后缀原样保留。
        let suffixStart = rest.firstIndex(where: { $0 == "?" || $0 == "#" }) ?? rest.endIndex
        let payload = String(rest[..<suffixStart])
        let suffix = String(rest[suffixStart...])
        guard let decoded = HubSubscriptionParser.base64(payload),
              let decodedText = String(data: decoded, encoding: .utf8),
              decodedText.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{"),
              var record = try? JSONSerialization.jsonObject(with: decoded) as? [String: Any],
              record["ps"] is String else { return link }
        record["ps"] = newName
        guard let out = try? JSONSerialization.data(
            withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return link }
        return String(link[..<separator.lowerBound]) + "://" + out.base64EncodedString() + suffix
    }

    /// 把模型层名称回写进结构化配置文本的名称字段（Clash 的
    /// `name`、sing-box 的 `tag`/`name`；SIP008 入库时 remarks 已
    /// 落成 sing-box 的 `tag`，同路由）。名称只取模型字段本身：
    /// 配置原文里可能残留的百分号编码名从不被再解码一遍，所以
    /// 不会二次解码。配置里没有名称字段时原样返回，绝不凭空
    /// 造字段；URI 形式的配置即链接本身：vmess 走
    /// vmessLinkReplacingName 重组链接内的 `ps`，其余 URI 链接
    /// （vless/trojan/ss 等名称在片段里、导入时已在链接层处理）
    /// 原样返回。
    static func configurationReplacingName(_ configuration: String,
                                           format: HubNodeFormat,
                                           with newName: String) -> String {
        switch format {
        case .uri:
            return vmessLinkReplacingName(configuration, with: newName)
        case .clash:
            guard let data = configuration.data(using: .utf8),
                  var array = try? JSONSerialization.jsonObject(with: data) as? [Any],
                  var record = array.first as? [String: Any],
                  record["name"] is String else { return configuration }
            record["name"] = newName
            array[0] = record
            guard let out = try? JSONSerialization.data(
                withJSONObject: array, options: [.sortedKeys, .withoutEscapingSlashes])
            else { return configuration }
            return String(decoding: out, as: UTF8.self)
        case .singBox:
            guard let data = configuration.data(using: .utf8),
                  var record = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  record["tag"] is String || record["name"] is String else { return configuration }
            if record["tag"] is String { record["tag"] = newName }
            if record["name"] is String { record["name"] = newName }
            guard let out = try? JSONSerialization.data(
                withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes])
            else { return configuration }
            return String(decoding: out, as: UTF8.self)
        }
    }

    public var export: String {
        // 导出由入库模型生成：名称字段以模型名称（displayName，
        // 与界面显示同源）回写，不直接吐出 configuration 原文里
        // 可能残留的编码名（存量节点同理）。
        let named = Self.configurationReplacingName(configuration, format: format, with: displayName)
        switch format {
        case .uri: return named + "\n"
        case .clash: return "proxies:\n" + named.split(separator: "\n").map { "  " + $0 }.joined(separator: "\n") + "\n"
        case .singBox: return "{\"outbounds\":[" + named + "]}\n"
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
        "hy2", "hysteria", "tuic", "socks", "socks4", "socks5", "http", "https", "anytls", "ssr", "wireguard", "wg",
        "ssh", "naive"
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
        // A subscription URL that returns a login/verification page yields
        // HTML; name that case instead of falling through to the generic
        // "no supported nodes" message. Runs at every recursion level so
        // Base64-wrapped HTML is caught too.
        if looksLikeHTMLPage(text) { throw HubError.htmlResponse }
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("//") }
        if lines.count == 1, let only = lines.first,
           isOneClickLink(only) || only.lowercased().hasPrefix("sub://") {
            throw HubError.remoteLinkOnly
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
        // True only when the candidate came out of a wrapper (sub:// or a
        // one-click link). Wrapper formats commonly append "#名称" as a
        // display name, so a fragment is stripped for those; a directly
        // pasted https URL keeps the strict no-fragment rule.
        var wrapperDerived = false
        for _ in 0..<6 {
            let lowered = raw.lowercased()
            if lowered.hasPrefix("sub://") {
                wrapperDerived = true
                var wrapped = String(raw.dropFirst(6))
                // A "#名称" suffix on the wrapped payload is a display name;
                // leaving it in corrupts the Base64 decode.
                if let hash = wrapped.firstIndex(of: "#") { wrapped = String(wrapped[..<hash]) }
                wrapped = wrapped.trimmingCharacters(in: .whitespacesAndNewlines)
                raw = wrapped.removingPercentEncoding ?? wrapped
                if !raw.lowercased().hasPrefix("https://"),
                   let decoded = base64(raw), let candidate = String(data: decoded, encoding: .utf8) {
                    raw = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                continue
            }
            if let unwrapped = unwrapOneClickLink(raw) { wrapperDerived = true; raw = unwrapped; continue }
            // Bare Base64 of an https/sub:// address (some panels hand the
            // encoded form without the sub:// prefix).
            if !lowered.hasPrefix("https://"),
               let decoded = base64(raw), let candidate = String(data: decoded, encoding: .utf8) {
                let inner = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                let innerLowered = inner.lowercased()
                if innerLowered.hasPrefix("https://") || innerLowered.hasPrefix("sub://") {
                    wrapperDerived = true
                    raw = inner
                    continue
                }
            }
            break
        }
        if wrapperDerived, let hash = raw.firstIndex(of: "#") {
            raw = String(raw[..<hash])
        }
        guard let components = URLComponents(string: raw), components.scheme?.lowercased() == "https",
              let host = components.host, validHost(host), components.user == nil, components.password == nil,
              components.fragment == nil, components.port == nil || (1...65535).contains(components.port ?? 0),
              let url = components.url else { throw HubError.invalidURL }
        return url
    }

    static func looksLikeHTMLPage(_ text: String) -> Bool {
        guard text.first(where: { !$0.isWhitespace }) == "<" else { return false }
        let head = text.prefix(512).lowercased()
        return head.contains("<!doctype") || head.contains("<html")
    }

    static func base64(_ value: String) -> Data? {
        var normalized = value.filter { !$0.isWhitespace }
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = normalized.utf8.count % 4
        guard remainder != 1 else { return nil }
        if remainder != 0 { normalized.append(String(repeating: "=", count: 4 - remainder)) }
        return Data(base64Encoded: normalized)
    }

    static func collect<T: Collection>(_ entries: T, preRejected: Int = 0, parse: (T.Element) throws -> HubNode) throws -> HubParsedSubscription {
        guard entries.count <= nodeLimit else { throw HubError.tooLarge }
        var nodes: [HubNode] = []
        var seen = Set<String>()
        var rejected = preRejected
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
            if invalidReality > 0 { throw HubError.invalidReality }
            // A single entry that failed to parse is a bad node, not an
            // unrecognized format; say so instead of the generic message.
            if entries.count == 1 { throw HubError.invalidNode }
            throw HubError.unsupportedFormat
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
        _ format: HubNodeFormat, _ configuration: String,
        nameIsPercentEncoded: Bool = false
    ) throws -> HubNode {
        guard schemes.contains(scheme), let host, validHost(host),
              let port, let number = UInt16(exactly: port), number > 0 else { throw HubError.invalidNode }
        // 严格版：只有结构化格式（vmess ps、sing-box tag/name、SIP008
        // remarks、Clash name）的调用点传 true 才在此解码；URI 路径的
        // 名称已在链接层解过一轮，传 false，避免 % 本身被二次解码。
        // 解码失败（含非法 % 序列）保留原文，不丢节点。
        let decodedName = nameIsPercentEncoded ? name.map(HubNode.decodedPercentEncodedName) : name
        let label = decodedName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
        let finalName = String((label.flatMap { $0.isEmpty ? nil : $0 } ?? endpoint).prefix(180))
        // 入库模型为准：解码改变了名称时，同步把解码后的最终名称
        // 回写进 configuration 的名称字段，使存量配置、导出与分享
        // 链接里的名字从入库起就与显示一致，而不是留着编码名到
        // 导出端再处理。解码未改变名称时 configuration 原样保留。
        let storedConfiguration: String
        if nameIsPercentEncoded, let rawName = name, decodedName != rawName {
            storedConfiguration = HubNode.configurationReplacingName(
                configuration, format: format, with: finalName)
        } else {
            storedConfiguration = configuration
        }
        return HubNode(name: finalName,
                       scheme: scheme, host: endpoint, port: number, format: format,
                       configuration: storedConfiguration)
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
