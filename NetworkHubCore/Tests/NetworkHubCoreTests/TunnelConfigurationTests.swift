// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class TunnelConfigurationTests: XCTestCase {
    func testRealityVisionPreservesPublicKeySNIAndFingerprint() throws {
        let key = Data(repeating: 17, count: 32).base64EncodedString()
        let uri = "vless://a4f0665f-8f72-4f9b-b278-f61a2e85e567@example.test:443?security=reality&type=tcp&flow=xtls-rprx-vision&fp=chrome&sni=example.org&pbk=\(key)&sid=aa"
        let result = try configuration(uri, mode: .rules)
        let routes = try XCTUnwrap(result["route"] as? [String: Any])
        XCTAssertEqual(routes["final"] as? String, "proxy")
        let out = try self.proxy(in: result)
        XCTAssertEqual(out["flow"] as? String, "xtls-rprx-vision")
        let tls = try XCTUnwrap(out["tls"] as? [String: Any])
        XCTAssertEqual(tls["server_name"] as? String, "example.org")
        XCTAssertEqual((tls["utls"] as? [String: Any])?["fingerprint"] as? String, "chrome")
        XCTAssertEqual((tls["reality"] as? [String: Any])?["public_key"] as? String, key.trimmingCharacters(in: CharacterSet(charactersIn: "=")))
    }

    func testGlobalDirectDoesNotCreateProxyOrDetouredResolver() throws {
        let data = try HubTunnelConfiguration.make(mode: .direct, node: nil)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let outbounds = try XCTUnwrap(config["outbounds"] as? [[String: Any]])
        XCTAssertEqual(outbounds.map { $0["tag"] as? String }, ["direct"])
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("detour"))
    }

    func testFailsClosedOnUnrecognizedAndInsecureParameters() throws {
        for uri in [
            "trojan://fixture@example.test:443?allowInsecure=true",
            "trojan://fixture@example.test:443?type=xhttp",
            "ss://YWVzLTEyOC1nY206Zml4dHVyZQ@example.test:8388?plugin=unsupported",
            #"{"type":"trojan","server":"example.test","server_port":443,"password":"fixture","tls":{"enabled":true,"insecure":true}}"#,
            #"{"type":"trojan","server":"example.test","server_port":443,"password":"fixture","detour":"direct"}"#
        ] {
            XCTAssertThrowsError(try configuration(uri, mode: .proxy))
        }
    }

    func testShadowsocksSIP002KeepsCipherAndPassword() throws {
        let input = "ss://YWVzLTEyOC1nY206Zml4dHVyZQ@example.test:8388"
        let proxy = try proxy(in: configuration(input, mode: .proxy))
        XCTAssertEqual(proxy["type"] as? String, "shadowsocks")
        XCTAssertEqual(proxy["method"] as? String, "aes-128-gcm")
        XCTAssertEqual(proxy["password"] as? String, "fixture")
    }

    func testCustomRulesPreserveOrderBeforeDefaultsAndDNSUsesTLS() throws {
        let input = "trojan://fixture@example.test:443"
        let node = try XCTUnwrap(HubSubscriptionParser.parse(Data(input.utf8)).nodes.first)
        let policy = "DOMAIN-SUFFIX, apple.com, PROXY\nIP-CIDR6, fd00::/8, REJECT"
        let data = try HubTunnelConfiguration.make(mode: .rules, node: node, dns: .tls, customRules: policy)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let dns = try XCTUnwrap(config["dns"] as? [String: Any])
        let servers = try XCTUnwrap(dns["servers"] as? [[String: Any]])
        XCTAssertEqual(servers.last?["type"] as? String, "tls")
        XCTAssertEqual(servers.last?["server_port"] as? Int, 853)
        XCTAssertEqual(servers.last?["detour"] as? String, "proxy")
        let route = try XCTUnwrap(config["route"] as? [String: Any])
        let rules = try XCTUnwrap(route["rules"] as? [[String: Any]])
        XCTAssertEqual(rules[3]["domain_suffix"] as? [String], ["apple.com"])
        XCTAssertEqual(rules[3]["outbound"] as? String, "proxy")
        XCTAssertEqual(rules[4]["action"] as? String, "reject")
        XCTAssertThrowsError(try HubTunnelConfiguration.make(mode: .rules, node: node, customRules: "IP-CIDR, 1.2.3.4/64, DIRECT"))
    }

    func testFilteringDoesNotBlockCriticalOrAllowListedDomains() throws {
        let filter = HubDNSFilter(enabled: true, allowedDomains: "one.example.test",
                                   blockedDomains: "example.test\none.example.test\napple.com")
        let data = try HubTunnelConfiguration.make(mode: .direct, node: nil, filter: filter)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let dns = try XCTUnwrap(root["dns"] as? [String: Any])
        let rules = try XCTUnwrap(dns["rules"] as? [[String: Any]])
        XCTAssertEqual(rules[0]["action"] as? String, "route")
        XCTAssertTrue((rules[0]["domain_suffix"] as? [String])?.contains("apple.com") == true)
        XCTAssertTrue((rules[0]["domain_suffix"] as? [String])?.contains("one.example.test") == true)
        XCTAssertEqual(rules[1]["action"] as? String, "reject")
        XCTAssertFalse((rules[1]["domain_suffix"] as? [String])?.contains("one.example.test") == true)
    }

    func testManualVMessAndShadowsocksValidation() throws {
        var draft = HubManualNode()
        draft.kind = .vmess
        draft.server = "example.test"
        draft.uuid = "a4f0665f-8f72-4f9b-b278-f61a2e85e567"
        draft.transport = "grpc"
        draft.transportPath = "test-service"
        let node = try XCTUnwrap(HubSubscriptionParser.parse(draft.encoded()).nodes.first)
        XCTAssertEqual(node.format, .singBox)
        XCTAssertEqual(node.scheme, "vmess")
        XCTAssertTrue(node.configuration.contains("test-service"))
        draft.kind = .shadowsocks
        draft.cipher = "2022-blake3-aes-128-gcm"
        draft.password = "wrong-length"
        XCTAssertThrowsError(try draft.encoded())
        draft.password = Data(repeating: 17, count: 16).base64EncodedString()
        XCTAssertEqual(try HubSubscriptionParser.parse(draft.encoded()).nodes.first?.scheme, "shadowsocks")
    }

    private func configuration(_ raw: String, mode: HubTunnelMode) throws -> [String: Any] {
        let node = try XCTUnwrap(HubSubscriptionParser.parse(Data(raw.utf8)).nodes.first)
        let data = try HubTunnelConfiguration.make(mode: mode, node: node)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func proxy(in config: [String: Any]) throws -> [String: Any] {
        let outbounds = try XCTUnwrap(config["outbounds"] as? [[String: Any]])
        return try XCTUnwrap(outbounds.first(where: { $0["tag"] as? String == "proxy" }))
    }
}
