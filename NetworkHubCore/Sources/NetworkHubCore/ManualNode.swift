// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum HubManualProtocol: String, CaseIterable, Identifiable, Sendable {
    case vless, vmess, trojan, shadowsocks, hysteria2, tuic, socks, http
    public var id: Self { self }
    public var label: String { self == .socks ? "SOCKS5" : rawValue.uppercased() }
    public var requiresUUID: Bool { self == .vless || self == .vmess || self == .tuic }
    public var supportsTransport: Bool { self == .vless || self == .vmess || self == .trojan }
    public var requiresTLS: Bool { self == .trojan || self == .hysteria2 || self == .tuic }
}

public struct HubManualNode: Sendable {
    public var kind: HubManualProtocol = .vless
    public var name = ""
    public var server = ""
    public var port = "443"
    public var uuid = ""
    public var username = ""
    public var password = ""
    public var cipher = "aes-128-gcm"
    public var tlsEnabled = true
    public var sni = ""
    public var alpn = ""
    public var fingerprint = ""
    public var realityKey = ""
    public var shortID = ""
    public var vision = false
    public var transport = "tcp"
    public var transportPath = ""
    public var transportHost = ""

    public init() {}

    static func validateSSCredentials(cipher: String, password: String) throws {
        let allowed = ["aes-128-gcm", "aes-256-gcm", "chacha20-ietf-poly1305",
                       "2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm", "2022-blake3-chacha20-poly1305"]
        guard allowed.contains(cipher), !password.isEmpty else { throw HubError.invalidNode }
        if cipher.hasPrefix("2022-") {
            let keys = password.split(separator: ":", omittingEmptySubsequences: false)
            let length = cipher.contains("128-gcm") ? 16 : 32
            guard !keys.isEmpty, keys.allSatisfy({ Data(base64Encoded: String($0))?.count == length }) else {
                throw HubError.invalidNode
            }
        }
    }

    public func encoded() throws -> Data {
        let server = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !server.contains("["), HubSubscriptionParser.validHost(server),
              let port = UInt16(port), port > 0 else { throw HubError.invalidNode }
        let nodeName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var record: [String: Any] = ["type": kind.rawValue, "tag": nodeName.isEmpty ? server : nodeName,
                                     "server": server, "server_port": Int(port)]
        if kind.requiresUUID {
            guard UUID(uuidString: uuid) != nil else { throw HubError.invalidNode }
            record["uuid"] = uuid
        }
        switch kind {
        case .vless: break
        case .vmess: record["security"] = "auto"
        case .shadowsocks:
            try Self.validateSSCredentials(cipher: cipher, password: password)
            record["method"] = cipher
            record["password"] = password
        case .trojan, .hysteria2, .tuic:
            guard !password.isEmpty else { throw HubError.invalidNode }
            record["password"] = password
        case .socks, .http:
            if kind == .socks { record["version"] = "5" }
            if username.isEmpty != password.isEmpty { throw HubError.invalidNode }
            if !username.isEmpty { record["username"] = username; record["password"] = password }
        }
        if kind.supportsTransport && transport != "tcp" {
            switch transport {
            case "ws":
                var settings: [String: Any] = ["type": "ws", "path": transportPath.isEmpty ? "/" : transportPath]
                if !transportHost.isEmpty { settings["headers"] = ["Host": transportHost] }
                record["transport"] = settings
            case "grpc":
                guard !transportPath.isEmpty else { throw HubError.invalidNode }
                record["transport"] = ["type": "grpc", "service_name": transportPath]
            case "http":
                var settings: [String: Any] = ["type": "http", "path": transportPath.isEmpty ? "/" : transportPath]
                if !transportHost.isEmpty { settings["host"] = [transportHost] }
                record["transport"] = settings
            default: throw HubError.invalidNode
            }
        }
        let usesTLS = kind.requiresTLS || (tlsEnabled && kind != .socks && kind != .shadowsocks)
        if kind == .vless && vision {
            guard usesTLS, transport == "tcp" else { throw HubError.invalidReality }
            record["flow"] = "xtls-rprx-vision"
        }
        if usesTLS {
            var tls: [String: Any] = ["enabled": true]
            if !sni.isEmpty {
                guard HubSubscriptionParser.validHost(sni) else { throw HubError.invalidNode }
                tls["server_name"] = sni
            }
            if !alpn.isEmpty { tls["alpn"] = alpn.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
            if !fingerprint.isEmpty { tls["utls"] = ["enabled": true, "fingerprint": fingerprint] }
            if kind == .vless && !realityKey.isEmpty {
                guard let key = HubSubscriptionParser.base64(realityKey), key.count == 32, !fingerprint.isEmpty else {
                    throw HubError.invalidReality
                }
                try HubSubscriptionParser.validateReality(key: realityKey, shortID: shortID, name: sni,
                                                          flow: record["flow"] as? String, transport: transport)
                tls["reality"] = [
                    "enabled": true, "short_id": shortID,
                    "public_key": key.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                        .replacingOccurrences(of: "/", with: "_").trimmingCharacters(in: CharacterSet(charactersIn: "="))
                ]
            }
            record["tls"] = tls
        } else if kind == .vless && !realityKey.isEmpty {
            throw HubError.invalidReality
        }
        let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        _ = try HubSubscriptionParser.parse(data)
        return data
    }
}
