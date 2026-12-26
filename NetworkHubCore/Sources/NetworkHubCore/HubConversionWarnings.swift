// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Yams

extension HubTunnelConfiguration {
    /// Names of stored fields the converter does not consume for this
    /// node: client-local hints (another client's dialer options) and
    /// fields with no sing-box equivalent. Conversion ignores them and
    /// the node still connects; this list exists so the UI can tell the
    /// user exactly what was left behind instead of failing the node.
    ///
    /// Computed by diffing the stored configuration's field names
    /// against the set the converters consume. The diff is deliberately
    /// one-directional: if a consumed field is ever missing from the
    /// tables below, the worst outcome is a missing note, never a
    /// failed connection. sing-box JSON nodes pass through untouched,
    /// so they never produce warnings.
    public static func conversionWarnings(for node: HubNode) -> [String] {
        switch node.format {
        case .singBox:
            return []
        case .uri:
            return uriWarnings(for: node)
        case .clash:
            return clashWarnings(for: node)
        }
    }

    /// The notice recorded on a node whose conversion used the scoped
    /// preset allowance: it states plainly that the server certificate
    /// is not verified, so the allowance is never silent.
    public static let presetInsecureTLSNotice =
        "该节点使用自签证书，连接时不校验证书；已按内置免费订阅策略放行。"

    /// Non-blocking notices about a node's conversion, as full
    /// sentences (unlike `conversionWarnings`, which names dropped
    /// fields). Today the only notice is the preset Hysteria2
    /// insecure allowance; it is reported for exactly the nodes the
    /// converter lets through under that allowance — preset origin,
    /// Hysteria2, and an insecure flag in the stored configuration —
    /// and for no others.
    public static func conversionNotices(for node: HubNode, origin: HubNodeOrigin = .userProvided) -> [String] {
        guard origin == .presetFreeSubscription, presetInsecureRequested(node) else { return [] }
        return [presetInsecureTLSNotice]
    }

    /// Whether the node's stored configuration asks to skip TLS
    /// certificate verification, in whichever spelling its format
    /// uses. Mirrors the converter's own truthiness rules.
    private static func presetInsecureRequested(_ node: HubNode) -> Bool {
        switch node.format {
        case .uri:
            guard ["hysteria2", "hy2"].contains(node.scheme),
                  let components = URLComponents(string: node.configuration) else { return false }
            return (components.queryItems ?? []).contains { item in
                guard ["allowinsecure", "allow_insecure", "insecure"].contains(item.name.lowercased()) else {
                    return false
                }
                let value = item.value ?? ""
                return value != "0" && value.lowercased() != "false"
            }
        case .clash:
            guard node.scheme == "hysteria2",
                  let map = try? Yams.compose(yaml: node.configuration)?.sequence?.first?.mapping else {
                return false
            }
            for (key, value) in map where key.string == "skip-cert-verify" {
                return value.bool == true
            }
            return false
        case .singBox:
            guard let raw = try? JSONSerialization.jsonObject(with: Data(node.configuration.utf8)) as? [String: Any],
                  raw["type"] as? String == "hysteria2",
                  let tls = raw["tls"] as? [String: Any] else { return false }
            return tls["insecure"] as? Bool == true
        }
    }

    // MARK: - URI links

    // dialerproxy is consumed by the converter's chainedProxy named
    // refusal (it never converts), so it is known here and must not
    // also be reported as a merely-dropped field.
    private static let uriGlobalOptions: Set<String> = ["allowinsecure", "allow_insecure", "insecure",
                                                        "dialerproxy", "dialer-proxy"]
    private static let uriTLSOptions: Set<String> = [
        "security", "sni", "fp", "alpn", "pbk", "sid", "spx"
    ]
    private static let uriTransportOptions: Set<String> = [
        "type", "headertype", "host", "path", "maxearlydata", "earlydataheadername",
        "mode", "servicename", "packetencoding"
    ]
    private static let vmessJSONKeys: Set<String> = [
        "v", "ps", "add", "port", "id", "aid", "net", "type",
        "host", "path", "tls", "sni", "alpn", "fp", "scy", "allowinsecure"
    ]

    private static func uriKnownOptions(for scheme: String) -> Set<String> {
        var known = uriGlobalOptions
        switch scheme {
        case "vless":
            known.formUnion(uriTLSOptions)
            known.formUnion(uriTransportOptions)
            known.formUnion(["encryption", "flow"])
        case "vmess":
            known.formUnion(uriTLSOptions)
            known.formUnion(uriTransportOptions)
            known.formUnion(["encryption", "alterid", "aid"])
        case "trojan":
            known.formUnion(uriTLSOptions)
            known.formUnion(uriTransportOptions)
            known.insert("peer")
        case "hysteria2", "hy2":
            known.formUnion(uriTLSOptions)
            known.formUnion(["obfs", "obfs-password", "mports", "ports",
                             "hop-interval", "hopinterval", "up", "down"])
        case "tuic":
            known.formUnion(uriTLSOptions)
            known.formUnion(["congestion_control", "udp_relay_mode"])
        case "ss", "shadowsocks":
            known.insert("plugin")
        case "https":
            known.formUnion(uriTLSOptions)
        case "anytls":
            known.formUnion(uriTLSOptions)
            known.formUnion(["idle_session_check_interval", "idle-session-check-interval",
                             "idle_session_timeout", "idle-session-timeout",
                             "min_idle_session", "min-idle-session"])
        case "wireguard", "wg":
            known.formUnion(["publickey", "address", "presharedkey", "reserved",
                             "keepalive", "mtu", "dns"])
        case "ssh":
            known.formUnion(["privatekey", "passphrase"])
        default:
            break
        }
        return known
    }

    private static func uriWarnings(for node: HubNode) -> [String] {
        if node.scheme == "vmess", let payload = node.configuration.components(separatedBy: "://").last,
           !payload.contains("@"), let data = HubSubscriptionParser.base64(payload),
           let values = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return Set(values.keys).subtracting(vmessJSONKeys).sorted()
        }
        guard let components = URLComponents(string: node.configuration) else { return [] }
        let present = Set((components.queryItems ?? []).map { $0.name.lowercased() })
        return present.subtracting(uriKnownOptions(for: node.scheme)).sorted()
    }

    // MARK: - Clash YAML

    private static let clashKnownFields: Set<String> = [
        "name", "server", "port", "type", "uuid", "flow", "encryption",
        "cipher", "alterId", "password", "username", "network", "tls",
        "udp", "tfo", "mptcp", "xudp", "packet-encoding", "servername",
        "sni", "client-fingerprint", "fingerprint", "alpn", "reality-opts",
        "skip-cert-verify", "ws-opts", "h2-opts", "http-opts", "grpc-opts",
        "smux", "dialer-proxy", "plugin", "plugin-opts", "obfs",
        "obfs-password", "ports", "hop-interval", "up", "down",
        "congestion-controller", "udp-relay-mode", "heartbeat-interval",
        "private-key", "public-key", "pre-shared-key", "ip", "ipv6",
        "reserved", "mtu", "idle-session-check-interval",
        "idle-session-timeout", "min-idle-session", "private-key-passphrase",
        "host-key"
    ]

    private static func clashWarnings(for node: HubNode) -> [String] {
        guard let map = try? Yams.compose(yaml: node.configuration)?.sequence?.first?.mapping else {
            return []
        }
        let present = Set(map.compactMap { $0.key.string })
        return present.subtracting(clashKnownFields).sorted()
    }
}
