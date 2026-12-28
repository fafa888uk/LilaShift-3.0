// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

/// Conversion matrix for the tolerance-first node converter: every
/// protocol x transport x security combination the bundled sing-box
/// core can run must convert, unknown-but-harmless fields must be
/// ignored (and reported by name), and only the genuinely
/// unsupported shapes (XHTTP, VLESS mlkem, SSR, Hysteria v1,
/// NaiveProxy) may fail — always with a named error. All values are
/// fixtures.
final class NodeConversionMatrixTests: XCTestCase {
    private let uuid = "a4f0665f-8f72-4f9b-b278-f61a2e85e567"
    private var realityKey: String { Data(repeating: 17, count: 32).base64EncodedString() }

    private func node(_ raw: String) throws -> HubNode {
        try XCTUnwrap(HubSubscriptionParser.parse(Data(raw.utf8)).nodes.first)
    }

    private func proxy(_ raw: String) throws -> [String: Any] {
        let data = try HubTunnelConfiguration.make(mode: .proxy, node: try node(raw))
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try Self.nodeOutbound(in: config)
    }

    /// Since the keepalive change, "proxy" is a one-member urltest
    /// wrapping the node's own outbound (or endpoint) so the core
    /// health-checks a single node exactly like an automatic set.
    /// Tests that mean the node's converted form unwrap it.
    static func nodeOutbound(in config: [String: Any]) throws -> [String: Any] {
        let outbounds = try XCTUnwrap(config["outbounds"] as? [[String: Any]])
        let proxy = try XCTUnwrap(outbounds.first(where: { $0["tag"] as? String == "proxy" }))
        guard proxy["type"] as? String == "urltest",
              let member = (proxy["outbounds"] as? [String])?.first else { return proxy }
        if let outbound = outbounds.first(where: { $0["tag"] as? String == member }) {
            return outbound
        }
        let endpoints = try XCTUnwrap(config["endpoints"] as? [[String: Any]])
        return try XCTUnwrap(endpoints.first(where: { $0["tag"] as? String == member }))
    }

    /// The regression that started this work: the house Korea node
    /// is VLESS+REALITY like its US/Japan siblings but ships with
    /// `udp: false` (its exit is a TCP-only SOCKS), which the old
    /// converter rejected as an unrecognized parameter, sinking the
    /// whole subscription. udp:false maps to sing-box's TCP-only
    /// network restriction.
    func testClashKoreaShapeUDPFalseConvertsToTCPOnly() throws {
        let yaml = """
        - name: KR fixture
          type: vless
          server: example.test
          port: 443
          uuid: \(uuid)
          network: tcp
          flow: xtls-rprx-vision
          udp: false
          tls: true
          servername: www.example.test
          client-fingerprint: chrome
          reality-opts: {public-key: \(realityKey), short-id: aa}
        """
        let out = try proxy(yaml)
        XCTAssertEqual(out["type"] as? String, "vless")
        XCTAssertEqual(out["network"] as? String, "tcp")
        XCTAssertEqual(out["flow"] as? String, "xtls-rprx-vision")
        let tls = try XCTUnwrap(out["tls"] as? [String: Any])
        XCTAssertNotNil(tls["reality"])

        let udpEnabled = yaml.replacingOccurrences(of: "udp: false", with: "udp: true")
        let outEnabled = try proxy(udpEnabled)
        XCTAssertNil(outEnabled["network"])
    }

    func testClashSSHConverts() throws {
        let yaml = """
        - {name: SSH fixture, type: ssh, server: example.test, port: 22, username: fixture, password: fixture-pass}
        """
        let out = try proxy(yaml)
        XCTAssertEqual(out["type"] as? String, "ssh")
        XCTAssertEqual(out["user"] as? String, "fixture")
        XCTAssertEqual(out["password"] as? String, "fixture-pass")
    }

    func testClashUnsupportedProtocolsAreNamed() throws {
        for (yaml, marker) in [
            ("- {name: N, type: naive, server: example.test, port: 443, username: fixture, password: fixture}", "NaiveProxy"),
            ("- {name: S, type: ssr, server: example.test, port: 8388, cipher: aes-128-cfb, password: fixture, protocol: origin, obfs: plain}", "SSR"),
            ("- {name: H, type: hysteria, server: example.test, port: 443, auth-str: fixture, up: 10, down: 50}", "Hysteria v1")
        ] {
            let issue = try XCTUnwrap(HubTunnelConfiguration.conversionIssue(for: try node(yaml)))
            XCTAssertTrue(issue.contains(marker), "\(marker): \(issue)")
        }
    }

    func testClashHysteria2PortHoppingAndBandwidth() throws {
        let yaml = """
        - name: HY2 fixture
          type: hysteria2
          server: example.test
          port: 443
          password: fixture
          obfs: salamander
          obfs-password: fixture-obfs
          ports: 443,8443,20000-30000
          hop-interval: 30
          up: 20
          down: 100
          sni: tls.example.test
        """
        let out = try proxy(yaml)
        XCTAssertEqual(out["type"] as? String, "hysteria2")
        XCTAssertEqual(out["server_ports"] as? [String], ["443", "8443", "20000:30000"])
        XCTAssertEqual(out["hop_interval"] as? String, "30s")
        XCTAssertEqual(out["up_mbps"] as? Int, 20)
        XCTAssertEqual(out["down_mbps"] as? Int, 100)
        XCTAssertEqual((out["obfs"] as? [String: Any])?["type"] as? String, "salamander")
    }

    func testClashTUICHeartbeat() throws {
        let yaml = """
        - {name: TUIC fixture, type: tuic, server: example.test, port: 443, uuid: \(uuid), password: fixture, congestion-controller: bbr, udp-relay-mode: native, heartbeat-interval: 10000, sni: tls.example.test}
        """
        let out = try proxy(yaml)
        XCTAssertEqual(out["type"] as? String, "tuic")
        XCTAssertEqual(out["congestion_control"] as? String, "bbr")
        XCTAssertEqual(out["heartbeat"] as? String, "10s")
    }

    func testClashSMUXBrutal() throws {
        let yaml = """
        - name: Brutal fixture
          type: vmess
          server: example.test
          port: 443
          uuid: \(uuid)
          alterId: 0
          cipher: auto
          smux: {enabled: true, protocol: h2mux, brutal-opts: {enabled: true, up: 50, down: 200}}
        """
        let out = try proxy(yaml)
        let multiplex = try XCTUnwrap(out["multiplex"] as? [String: Any])
        XCTAssertEqual(multiplex["protocol"] as? String, "h2mux")
        let brutal = try XCTUnwrap(multiplex["brutal"] as? [String: Any])
        XCTAssertEqual(brutal["enabled"] as? Bool, true)
        XCTAssertEqual(brutal["up_mbps"] as? Int, 50)
        XCTAssertEqual(brutal["down_mbps"] as? Int, 200)
    }

    func testClashRealityNumericShortIDAndServernamePrecedence() throws {
        let yaml = """
        - name: Reality fixture
          type: vless
          server: example.test
          port: 443
          uuid: \(uuid)
          tls: true
          servername: primary.example.test
          sni: secondary.example.test
          reality-opts: {public-key: \(realityKey), short-id: 1234}
        """
        let out = try proxy(yaml)
        let tls = try XCTUnwrap(out["tls"] as? [String: Any])
        XCTAssertEqual(tls["server_name"] as? String, "primary.example.test")
        let reality = try XCTUnwrap(tls["reality"] as? [String: Any])
        XCTAssertEqual(reality["short_id"] as? String, "1234")
    }

    func testURISSHConverts() throws {
        let out = try proxy("ssh://fixture:fixture-pass@example.test:22")
        XCTAssertEqual(out["type"] as? String, "ssh")
        XCTAssertEqual(out["user"] as? String, "fixture")
        XCTAssertEqual(out["password"] as? String, "fixture-pass")
    }

    func testURIUnknownQueryParameterIsIgnoredAndReported() throws {
        let uri = "vless://\(uuid)@example.test:443?security=tls&sni=tls.example.test&future-flag=1"
        let parsed = try node(uri)
        let out = try proxy(uri)
        XCTAssertEqual(out["type"] as? String, "vless")
        XCTAssertEqual(HubTunnelConfiguration.conversionWarnings(for: parsed), ["future-flag"])
    }

    func testURIHysteria2PortHopping() throws {
        let out = try proxy("hysteria2://fixture@example.test:443?sni=tls.example.test&mports=443,8443,20000-30000&hop-interval=45")
        XCTAssertEqual(out["server_ports"] as? [String], ["443", "8443", "20000:30000"])
        XCTAssertEqual(out["hop_interval"] as? String, "45s")
    }

    func testURIVLESSUnknownPacketEncodingIsDropped() throws {
        let out = try proxy("vless://\(uuid)@example.test:443?security=tls&packetEncoding=packetaddr-v3")
        XCTAssertEqual(out["type"] as? String, "vless")
        XCTAssertNil(out["packet_encoding"])
    }

    func testVMessJSONUnknownKeysAreIgnored() throws {
        let json = """
        {"v":"2","ps":"VMess fixture","add":"example.test","port":"443","id":"\(uuid)",
         "aid":"0","net":"ws","type":"none","host":"edge.example.test","path":"/feed",
         "tls":"tls","sni":"tls.example.test","scy":"auto","future-field":"x"}
        """
        let uri = "vmess://" + Data(json.utf8).base64EncodedString()
        let out = try proxy(uri)
        XCTAssertEqual(out["type"] as? String, "vmess")
        let transport = try XCTUnwrap(out["transport"] as? [String: Any])
        XCTAssertEqual(transport["type"] as? String, "ws")
        XCTAssertEqual(HubTunnelConfiguration.conversionWarnings(for: try node(uri)), ["future-field"])
    }

    func testSingBoxJSONSSHOutboundPassesThrough() throws {
        let json = #"{"type":"ssh","server":"example.test","server_port":22,"user":"fixture","password":"fixture-pass"}"#
        let out = try proxy(json)
        XCTAssertEqual(out["type"] as? String, "ssh")
        XCTAssertEqual(out["user"] as? String, "fixture")
    }

    func testSingBoxJSONNaiveIsNamedRefusal() throws {
        let json = #"{"type":"naive","server":"example.test","server_port":443,"username":"fixture","password":"fixture"}"#
        let issue = try XCTUnwrap(HubTunnelConfiguration.conversionIssue(for: try node(json)))
        XCTAssertTrue(issue.contains("NaiveProxy"))
    }

    // MARK: - Preset Hysteria2 insecure allowance (scoped by origin)

    private func proxy(_ raw: String, origin: HubNodeOrigin) throws -> [String: Any] {
        let parsed = try node(raw)
        let data = try HubTunnelConfiguration.make(
            mode: .proxy, node: parsed,
            presetFreeSubscriptionNodeIDs: origin == .presetFreeSubscription ? [parsed.id] : [])
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try Self.nodeOutbound(in: config)
    }

    /// The built-in free subscription's Hysteria2 nodes all carry
    /// insecure=1 (self-signed server certificates). From the preset
    /// source — and only from there — the flag converts to sing-box's
    /// tls.insecure and the node carries the named notice.
    func testPresetHy2InsecureConvertsWithNotice() throws {
        let uri = "hysteria2://fixture@example.test:443?insecure=1&sni=tls.example.test"
        let parsed = try node(uri)
        let out = try proxy(uri, origin: .presetFreeSubscription)
        XCTAssertEqual(out["type"] as? String, "hysteria2")
        let tls = try XCTUnwrap(out["tls"] as? [String: Any])
        XCTAssertEqual(tls["insecure"] as? Bool, true)
        XCTAssertNil(HubTunnelConfiguration.conversionIssue(for: parsed, origin: .presetFreeSubscription))
        XCTAssertEqual(HubTunnelConfiguration.conversionNotices(for: parsed, origin: .presetFreeSubscription),
                       [HubTunnelConfiguration.presetInsecureTLSNotice])
    }

    /// The identical node from any user source keeps the unsafeTLS
    /// refusal, with the default (no origin) behaving the same.
    func testUserHy2InsecureStillRefused() throws {
        let uri = "hysteria2://fixture@example.test:443?insecure=1&sni=tls.example.test"
        let parsed = try node(uri)
        XCTAssertThrowsError(try proxy(uri, origin: .userProvided))
        let issue = try XCTUnwrap(HubTunnelConfiguration.conversionIssue(for: parsed, origin: .userProvided))
        XCTAssertTrue(issue.contains("证书校验"))
        XCTAssertEqual(HubTunnelConfiguration.conversionIssue(for: parsed), issue)
        XCTAssertEqual(HubTunnelConfiguration.conversionNotices(for: parsed, origin: .userProvided), [])
        XCTAssertEqual(HubTunnelConfiguration.conversionNotices(for: parsed), [])
    }

    /// The allowance is Hysteria2-only even for the preset source:
    /// a Trojan link with insecure=1 is refused from either origin.
    func testPresetInsecureAllowanceIsHysteria2Only() throws {
        let uri = "trojan://fixture@example.test:443?insecure=1&sni=tls.example.test"
        let parsed = try node(uri)
        XCTAssertThrowsError(try proxy(uri, origin: .presetFreeSubscription))
        XCTAssertNotNil(HubTunnelConfiguration.conversionIssue(for: parsed, origin: .presetFreeSubscription))
        XCTAssertEqual(HubTunnelConfiguration.conversionNotices(for: parsed, origin: .presetFreeSubscription), [])
    }

    /// Clash spelling of the same allowance: skip-cert-verify on a
    /// preset Hysteria2 node converts; on a user node it refuses.
    func testPresetHy2ClashSkipCertVerifyScopedByOrigin() throws {
        let yaml = """
        - {name: HY2 fixture, type: hysteria2, server: example.test, port: 443, password: fixture, sni: tls.example.test, skip-cert-verify: true}
        """
        let parsed = try node(yaml)
        let out = try proxy(yaml, origin: .presetFreeSubscription)
        XCTAssertEqual(out["type"] as? String, "hysteria2")
        let tls = try XCTUnwrap(out["tls"] as? [String: Any])
        XCTAssertEqual(tls["insecure"] as? Bool, true)
        XCTAssertEqual(HubTunnelConfiguration.conversionNotices(for: parsed, origin: .presetFreeSubscription),
                       [HubTunnelConfiguration.presetInsecureTLSNotice])
        XCTAssertThrowsError(try proxy(yaml, origin: .userProvided))
    }

    /// Certificate overrides stay refused even for preset Hysteria2:
    /// the allowance covers only the insecure boolean.
    func testPresetHy2CertificateOverrideStillRefused() throws {
        let json = #"{"type":"hysteria2","server":"example.test","server_port":443,"password":"fixture","tls":{"enabled":true,"insecure":true,"certificate_path":"/tmp/fixture.pem"}}"#
        let parsed = try node(json)
        XCTAssertNotNil(HubTunnelConfiguration.conversionIssue(for: parsed, origin: .presetFreeSubscription))
        // The plain insecure sing-box shape from the preset converts.
        let plain = #"{"type":"hysteria2","server":"example.test","server_port":443,"password":"fixture","tls":{"enabled":true,"insecure":true,"server_name":"tls.example.test"}}"#
        let out = try proxy(plain, origin: .presetFreeSubscription)
        let tls = try XCTUnwrap(out["tls"] as? [String: Any])
        XCTAssertEqual(tls["insecure"] as? Bool, true)
        XCTAssertThrowsError(try proxy(plain, origin: .userProvided))
    }

    /// Origin is determined by subscription ownership, never by the
    /// node's contents: a library holding the preset subscription
    /// reports its nodes as preset-origin and all others as user.
    func testLibraryOriginComesFromOwningSubscription() throws {
        var library = HubLibrary()
        XCTAssertTrue(library.ensurePresetFreeSubscription())
        let presetNode = try node("hysteria2://fixture@example.test:443?insecure=1")
        library.subscriptions[0].nodes = [presetNode]
        let userNode = try node("hysteria2://fixture@other.example.test:443?insecure=1")
        library.subscriptions.append(HubSubscription(name: "user", source: nil, nodes: [userNode]))
        XCTAssertEqual(library.origin(of: presetNode), .presetFreeSubscription)
        XCTAssertEqual(library.origin(of: userNode), .userProvided)
        XCTAssertEqual(library.presetFreeSubscriptionNodeIDs, [presetNode.id])
    }
}
