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
        let outbounds = try XCTUnwrap(config["outbounds"] as? [[String: Any]])
        return try XCTUnwrap(outbounds.first(where: { $0["tag"] as? String == "proxy" }))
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
}
