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

    func testSingleNodeIsHealthCheckedByOneMemberURLTest() throws {
        // Keepalive: a single node must be probed by the core with
        // exactly the parameters the automatic candidate set uses,
        // or a silently dead node leaves the tunnel "connected"
        // forever with no liveness signal.
        let input = "trojan://fixture@example.test:443"
        let node = try XCTUnwrap(HubSubscriptionParser.parse(Data(input.utf8)).nodes.first)
        // Build from this very node instance: HubNode.id is a fresh
        // UUID per parse, so re-parsing through the configuration()
        // helper would mint a different member tag than node.id and
        // the assertions below could never match.
        let data = try HubTunnelConfiguration.make(mode: .proxy, node: node)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let outbounds = try XCTUnwrap(config["outbounds"] as? [[String: Any]])
        let proxy = try XCTUnwrap(outbounds.first(where: { $0["tag"] as? String == "proxy" }))
        XCTAssertEqual(proxy["type"] as? String, "urltest")
        XCTAssertEqual(proxy["outbounds"] as? [String], ["node-" + node.id.uuidString.lowercased()])
        XCTAssertEqual(proxy["url"] as? String, "https://www.gstatic.com/generate_204")
        XCTAssertEqual(proxy["interval"] as? String, "5m")
        XCTAssertEqual(proxy["idle_timeout"] as? String, "30m")
        XCTAssertEqual(proxy["tolerance"] as? Int, 100)
        XCTAssertEqual(proxy["interrupt_exist_connections"] as? Bool, false)
        let member = try XCTUnwrap(outbounds.first(where: {
            $0["tag"] as? String == "node-" + node.id.uuidString.lowercased()
        }))
        XCTAssertEqual(member["type"] as? String, "trojan")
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
            #"{"type":"trojan","server":"example.test","server_port":443,"password":"fixture","detour":"direct"}"#,
            #"{"type":"trojan","server":"example.test","server_port":443,"password":"fixture","tls":{"enabled":true,"ech":{"config_path":"local-file"}}}"#,
            #"{"type":"trojan","server":"example.test","server_port":443,"password":"fixture","tls":{"enabled":true,"spoof":"example.test"}}"#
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

    func testCriticalDNSUsesDomesticDirectResolverAndOtherDNSUsesProxy() throws {
        let node = try XCTUnwrap(HubSubscriptionParser.parse(Data("trojan://fixture@example.test:443".utf8)).nodes.first)
        // Overseas direct provider: unreachable without the proxy on a
        // mainland network, so direct-dns must fall back to AliDNS while
        // proxy-dns keeps the configured provider via the node.
        let data = try HubTunnelConfiguration.make(
            mode: .rules, node: node, dns: .tls, directResolver: .google, proxyResolver: .quad9
        )
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let dns = try XCTUnwrap(root["dns"] as? [String: Any])
        let servers = try XCTUnwrap(dns["servers"] as? [[String: Any]])
        XCTAssertEqual(servers[0]["tag"] as? String, "bootstrap")
        XCTAssertEqual(servers[0]["type"] as? String, "udp")
        XCTAssertEqual(servers[0]["server"] as? String, "223.5.5.5")
        XCTAssertEqual(servers[1]["tag"] as? String, "bootstrap-backup")
        XCTAssertEqual(servers[1]["server"] as? String, "119.29.29.29")
        XCTAssertEqual(servers[2]["tag"] as? String, "direct-dns")
        XCTAssertEqual(servers[2]["server"] as? String, "dns.alidns.com")
        XCTAssertEqual(servers[2]["server_port"] as? Int, 853)
        XCTAssertNil(servers[2]["detour"])
        XCTAssertEqual(servers[3]["tag"] as? String, "proxy-dns")
        XCTAssertEqual(servers[3]["server"] as? String, "9.9.9.9")
        XCTAssertEqual((servers[3]["tls"] as? [String: Any])?["server_name"] as? String, "dns.quad9.net")
        XCTAssertEqual(servers[3]["detour"] as? String, "proxy")
        XCTAssertEqual(dns["final"] as? String, "proxy-dns")
        XCTAssertEqual(dns["strategy"] as? String, "prefer_ipv4")
        let rules = try XCTUnwrap(dns["rules"] as? [[String: Any]])
        XCTAssertEqual(rules.first?["server"] as? String, "direct-dns")
        XCTAssertTrue((rules.first?["domain_suffix"] as? [String])?.contains("apple.com") == true)
        // Fallback chain: primary proxy-dns, backup direct-dns.
        XCTAssertEqual(rules.dropFirst().map { $0["action"] as? String },
                       ["evaluate", "evaluate", "respond", "respond"])
        XCTAssertEqual(rules[1]["server"] as? String, "proxy-dns")
        XCTAssertEqual(rules[2]["server"] as? String, "direct-dns")
        let route = try XCTUnwrap(root["route"] as? [String: Any])
        let defaultResolver = try XCTUnwrap(route["default_domain_resolver"] as? [String: Any])
        XCTAssertEqual(defaultResolver["server"] as? String, "bootstrap")
        XCTAssertEqual(defaultResolver["strategy"] as? String, "prefer_ipv4")
        let proxy = try self.proxy(in: root)
        XCTAssertEqual((proxy["domain_resolver"] as? [String: Any])?["server"] as? String, "bootstrap")
    }

    func testVMessXrayURIAndShadowsocksPluginConvert() throws {
        let vmess = "vmess://a4f0665f-8f72-4f9b-b278-f61a2e85e567@example.test:443?encryption=aes-128-gcm&security=tls&type=ws&host=edge.example.test&path=%2Ffeed&sni=tls.example.test&alterId=4"
        let out = try proxy(in: configuration(vmess, mode: .proxy))
        XCTAssertEqual(out["type"] as? String, "vmess")
        XCTAssertEqual(out["security"] as? String, "aes-128-gcm")
        XCTAssertEqual(out["alter_id"] as? Int, 4)
        let transport = try XCTUnwrap(out["transport"] as? [String: Any])
        XCTAssertEqual(transport["path"] as? String, "/feed")
        XCTAssertEqual((transport["headers"] as? [String: String])?["Host"], "edge.example.test")
        XCTAssertEqual((out["tls"] as? [String: Any])?["server_name"] as? String, "tls.example.test")

        let ss = "ss://YWVzLTEyOC1nY206Zml4dHVyZQ@example.test:8388?plugin=obfs-local%3Bobfs%3Dhttp%3Bobfs-host%3Dcdn.example.test"
        let ssOut = try proxy(in: configuration(ss, mode: .proxy))
        XCTAssertEqual(ssOut["plugin"] as? String, "obfs-local")
        XCTAssertEqual(ssOut["plugin_opts"] as? String, "obfs=http;obfs-host=cdn.example.test")
    }

    func testClashHysteria2AndVMessH2Convert() throws {
        let hy2 = """
        - {name: HY2 fixture, type: hysteria2, server: example.test, port: 443, password: fixture, sni: tls.example.test, obfs: salamander, obfs-password: obfs-fixture, alpn: [h3]}
        """
        let hy2Out = try proxy(in: configuration(hy2, mode: .proxy))
        XCTAssertEqual(hy2Out["type"] as? String, "hysteria2")
        XCTAssertEqual((hy2Out["obfs"] as? [String: Any])?["password"] as? String, "obfs-fixture")
        XCTAssertEqual((hy2Out["tls"] as? [String: Any])?["server_name"] as? String, "tls.example.test")
        XCTAssertNil(hy2Out["transport"])

        let vmess = """
        - name: VMess H2
          type: vmess
          server: example.test
          port: 443
          uuid: a4f0665f-8f72-4f9b-b278-f61a2e85e567
          alterId: 0
          cipher: auto
          tls: true
          servername: tls.example.test
          network: h2
          h2-opts: {host: [edge.example.test], path: /feed}
        """
        let vmessOut = try proxy(in: configuration(vmess, mode: .proxy))
        let transport = try XCTUnwrap(vmessOut["transport"] as? [String: Any])
        XCTAssertEqual(transport["type"] as? String, "http")
        XCTAssertEqual(transport["path"] as? String, "/feed")
        XCTAssertEqual(transport["host"] as? [String], ["edge.example.test"])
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

    func testFinalAndKeywordRulesRequireValidOrder() throws {
        let rules = try HubTunnelCustomRule.parse("DOMAIN-KEYWORD, telemetry, REJECT\nFINAL, PROXY")
        XCTAssertEqual(rules[0].route["domain_keyword"] as? [String], ["telemetry"])
        XCTAssertEqual(rules[0].route["action"] as? String, "reject")
        XCTAssertEqual(rules[1].route["outbound"] as? String, "proxy")
        XCTAssertThrowsError(try HubTunnelCustomRule.parse("FINAL, PROXY\nDOMAIN, example.net, DIRECT"))

        let node = try XCTUnwrap(HubSubscriptionParser.parse(Data("trojan://fixture@example.test:443".utf8)).nodes.first)
        let direct = try HubTunnelConfiguration.make(mode: .rules, node: node, customRules: "FINAL, DIRECT")
        let directConfig = try XCTUnwrap(JSONSerialization.jsonObject(with: direct) as? [String: Any])
        let directRoute = try XCTUnwrap(directConfig["route"] as? [String: Any])
        XCTAssertEqual(directRoute["final"] as? String, "direct")
        let reject = try HubTunnelConfiguration.make(mode: .rules, node: node, customRules: "FINAL, REJECT")
        let rejectConfig = try XCTUnwrap(JSONSerialization.jsonObject(with: reject) as? [String: Any])
        let rejectRoute = try XCTUnwrap(rejectConfig["route"] as? [String: Any])
        let rejectRules = try XCTUnwrap(rejectRoute["rules"] as? [[String: Any]])
        XCTAssertEqual(rejectRules.last?["action"] as? String, "reject")
        XCTAssertEqual(rejectRules.last?["inbound"] as? [String], ["packet-flow"])
        XCTAssertTrue(rejectRules.dropLast().contains { ($0["domain_suffix"] as? [String])?.contains("apple.com") == true })
    }

    func testVMessBase64PreservesTLSAndWebSocketFields() throws {
        let json = """
        {
          "v": "2", "ps": "VMess fixture", "add": "example.test", "port": "443",
          "id": "a4f0665f-8f72-4f9b-b278-f61a2e85e567", "aid": 0,
          "net": "ws", "type": "none", "host": "edge.example.test", "path": "/feed",
          "tls": "tls", "sni": "tls.example.test", "alpn": "http/1.1", "scy": "auto"
        }
        """
        let uri = "vmess://" + Data(json.utf8).base64EncodedString()
        let out = try proxy(in: configuration(uri, mode: .proxy))
        XCTAssertEqual(out["type"] as? String, "vmess")
        XCTAssertEqual(out["alter_id"] as? Int, 0)
        let transport = try XCTUnwrap(out["transport"] as? [String: Any])
        XCTAssertEqual(transport["path"] as? String, "/feed")
        XCTAssertEqual((transport["headers"] as? [String: String])?["Host"], "edge.example.test")
        XCTAssertEqual((out["tls"] as? [String: Any])?["server_name"] as? String, "tls.example.test")
        let invalid = json.replacingOccurrences(of: #""v": "2""#, with: #""allowInsecure": true, "v": "2""#)
        XCTAssertThrowsError(try configuration("vmess://" + Data(invalid.utf8).base64EncodedString(), mode: .proxy))
    }

    func testMihomoRealityVisionPreservesConnectionFields() throws {
        let publicKey = Data(repeating: 17, count: 32).base64EncodedString()
        let yaml = """
        proxies:
          - name: Reality YAML
            type: vless
            server: example.test
            port: 443
            uuid: a4f0665f-8f72-4f9b-b278-f61a2e85e567
            network: tcp
            flow: xtls-rprx-vision
            udp: true
            tls: true
            servername: tls.example.test
            client-fingerprint: chrome
            reality-opts: {public-key: \(publicKey), short-id: aa}
        """
        let out = try proxy(in: configuration(yaml, mode: .proxy))
        XCTAssertEqual(out["flow"] as? String, "xtls-rprx-vision")
        let tls = try XCTUnwrap(out["tls"] as? [String: Any])
        XCTAssertEqual(tls["server_name"] as? String, "tls.example.test")
        XCTAssertEqual((tls["reality"] as? [String: Any])?["short_id"] as? String, "aa")
        XCTAssertEqual((tls["utls"] as? [String: Any])?["fingerprint"] as? String, "chrome")
        // udp:false is a real instruction, not an error (the
        // full-compatibility pass, fixed for TCP-only SOCKS exits):
        // it restricts the outbound to TCP instead of throwing.
        let udpFalse = try proxy(in: configuration(
            yaml.replacingOccurrences(of: "udp: true", with: "udp: false"), mode: .proxy))
        XCTAssertEqual(udpFalse["network"] as? String, "tcp")
        XCTAssertEqual(udpFalse["flow"] as? String, "xtls-rprx-vision")
        // Unknown leftover fields no longer sink the node either:
        // they are ignored here and surfaced by name through
        // conversion warnings. (Named refusals — XHTTP, mlkem,
        // chained proxies, unsafeTLS — still throw; see the
        // dedicated cases later in this file and in
        // NodeConversionMatrixTests.)
        let unknownField = try proxy(in: configuration(
            yaml.replacingOccurrences(of: "udp: true", with: "unsupported: true"), mode: .proxy))
        XCTAssertEqual(unknownField["flow"] as? String, "xtls-rprx-vision")
        XCTAssertNil(unknownField["network"])
    }

    func testClashShadowsocksPreservesCipherAndPlugin() throws {
        let yaml = """
        - {name: SS fixture, type: ss, server: example.test, port: 8388, cipher: aes-128-gcm, password: fixture}
        """
        let out = try proxy(in: configuration(yaml, mode: .proxy))
        XCTAssertEqual(out["type"] as? String, "shadowsocks")
        XCTAssertEqual(out["method"] as? String, "aes-128-gcm")
        XCTAssertEqual(out["password"] as? String, "fixture")
        let obfs = yaml.replacingOccurrences(
            of: "password: fixture",
            with: "password: fixture, plugin: obfs, plugin-opts: {mode: http, host: cdn.example.test}")
        let obfsOut = try proxy(in: configuration(obfs, mode: .proxy))
        XCTAssertEqual(obfsOut["plugin"] as? String, "obfs-local")
        XCTAssertEqual(obfsOut["plugin_opts"] as? String, "obfs=http;obfs-host=cdn.example.test")
        let unsupported = yaml.replacingOccurrences(of: "password: fixture", with: "password: fixture, plugin: unknown-plugin")
        XCTAssertThrowsError(try configuration(unsupported, mode: .proxy))
    }

    func testHTTPSRuleFeedReferencesEnforceDomainAndCIDRTypes() throws {
        let fixture = #"{"version":5,"rules":[{"domain_suffix":["example.net"]},{"domain":"www.example.org"}]}"#
        let feed = try HubTunnelRuleFeed(name: "site-feed", data: Data(fixture.utf8))
        let input = Data("trojan://fixture@example.test:443".utf8)
        let node = try XCTUnwrap(HubSubscriptionParser.parse(input).nodes.first)
        let data = try HubTunnelConfiguration.make(
            mode: .rules, node: node, customRules: "GEOSITE, site-feed, DIRECT", ruleFeeds: [feed]
        )
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let route = try XCTUnwrap(root["route"] as? [String: Any])
        let rules = try XCTUnwrap(route["rules"] as? [[String: Any]])
        let sets = try XCTUnwrap(route["rule_set"] as? [[String: Any]])
        XCTAssertEqual(rules[3]["rule_set"] as? [String], ["site-feed"])
        XCTAssertEqual(sets.first?["type"] as? String, "inline")
        XCTAssertThrowsError(try HubTunnelConfiguration.make(
            mode: .rules, node: node, customRules: "GEOIP, site-feed, DIRECT", ruleFeeds: [feed]
        ))
        XCTAssertThrowsError(try HubTunnelConfiguration.make(
            mode: .rules, node: node, customRules: "RULE-SET, missing, DIRECT", ruleFeeds: [feed]
        ))
        let sources = try HubTunnelRuleFeed.sources("site-feed=https://rules.example.net/geo.json?rev=2")
        XCTAssertEqual(sources.first?.name, "site-feed")
        XCTAssertThrowsError(try HubTunnelRuleFeed.sources("site-feed=http://example.net/feed"))
    }

    func testRuleFeedRejectsUnknownFieldsAndDuplicateKeys() {
        for fixture in [
            #"{"version":5,"rules":[{"domain_suffix":["example.net"],"action":"direct"}]}"#,
            #"{"version":5,"rules":[{"domain":"safe.net","domain":"example.net"}]}"#,
            #"{"version":5,"rules":[{"ip_cidr":"fd00::/233"}]}"#
        ] {
            XCTAssertThrowsError(try HubTunnelRuleFeed(name: "feed", data: Data(fixture.utf8)))
        }
    }

    /// A full 20,000-rule import generates more than the inline
    /// start-options limit and must still produce a complete
    /// configuration for shared-container delivery, with order,
    /// policies and FINAL semantics preserved.
    func testTwentyThousandRulesGenerateCompleteConfiguration() throws {
        let node = try XCTUnwrap(HubSubscriptionParser.parse(Data("trojan://fixture@example.test:443".utf8)).nodes.first)
        let rules = (0..<19_999)
            .map { "DOMAIN-SUFFIX, host\($0).example, PROXY" }
            .joined(separator: "\n") + "\nFINAL, DIRECT"
        let data = try HubTunnelConfiguration.make(mode: .rules, node: node, customRules: rules)
        XCTAssertGreaterThan(data.count, HubTunnelTransport.inlineByteLimit)
        XCTAssertLessThanOrEqual(data.count, HubTunnelTransport.generatedByteLimit)
        XCTAssertEqual(
            HubTunnelTransport.delivery(configurationBytes: data.count, sharedContainerAvailable: true),
            .sharedFile)
        XCTAssertEqual(
            HubTunnelTransport.delivery(configurationBytes: data.count, sharedContainerAvailable: false),
            .sharedContainerUnavailable)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let route = try XCTUnwrap(root["route"] as? [String: Any])
        XCTAssertEqual(route["final"] as? String, "direct")
        let routeRules = try XCTUnwrap(route["rules"] as? [[String: Any]])
        let grouped = try XCTUnwrap(routeRules.first {
            ($0["domain_suffix"] as? [String])?.count == 19_999
        })
        let domains = try XCTUnwrap(grouped["domain_suffix"] as? [String])
        XCTAssertEqual(domains.first, "host0.example")
        XCTAssertEqual(domains.last, "host19998.example")
        XCTAssertEqual(grouped["outbound"] as? String, "proxy")
    }

    /// Alternating policies cannot be grouped without changing
    /// first-match order, so every rule stays its own route entry in
    /// the original sequence.
    func testAlternatingPoliciesPreserveOrderAtScale() throws {
        let node = try XCTUnwrap(HubSubscriptionParser.parse(Data("trojan://fixture@example.test:443".utf8)).nodes.first)
        let count = 5_000
        let rules = (0..<count)
            .map { "DOMAIN-SUFFIX, host\($0).example, \($0 % 2 == 0 ? "DIRECT" : "PROXY")" }
            .joined(separator: "\n")
        let data = try HubTunnelConfiguration.make(mode: .rules, node: node, customRules: rules)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let route = try XCTUnwrap(root["route"] as? [String: Any])
        let routeRules = try XCTUnwrap(route["rules"] as? [[String: Any]])
        // 3 fixed rules, then the custom rules, then 2 defaults.
        XCTAssertEqual(routeRules.count, count + 5)
        XCTAssertEqual(routeRules[3]["domain_suffix"] as? [String], ["host0.example"])
        XCTAssertEqual(routeRules[3]["outbound"] as? String, "direct")
        XCTAssertEqual(routeRules[4]["domain_suffix"] as? [String], ["host1.example"])
        XCTAssertEqual(routeRules[4]["outbound"] as? String, "proxy")
        XCTAssertEqual(routeRules[3 + count - 1]["domain_suffix"] as? [String],
                       ["host\(count - 1).example"])
    }

    func testGeneratedLimitBoundaries() throws {
        XCTAssertEqual(
            HubTunnelTransport.delivery(
                configurationBytes: HubTunnelTransport.inlineByteLimit,
                sharedContainerAvailable: false),
            .inline)
        XCTAssertEqual(
            HubTunnelTransport.delivery(
                configurationBytes: HubTunnelTransport.generatedByteLimit,
                sharedContainerAvailable: true),
            .sharedFile)
        XCTAssertEqual(
            HubTunnelTransport.delivery(
                configurationBytes: HubTunnelTransport.generatedByteLimit + 1,
                sharedContainerAvailable: true),
            .exceedsGeneratedLimit)

        // A node configuration that inflates the generated output
        // past the ceiling is rejected, never truncated.
        let padding = String(repeating: "a", count: HubTunnelTransport.generatedByteLimit)
        let bloated = HubNode(
            name: "bloated", scheme: "trojan", host: "example.test", port: 443,
            format: .singBox,
            configuration: #"{"type":"trojan","server":"example.test","server_port":443,"password":"fixture","padding":"\#(padding)"}"#)
        XCTAssertThrowsError(
            try HubTunnelConfiguration.make(mode: .proxy, node: bloated)
        ) { XCTAssertEqual($0 as? HubError, .tooLarge) }
    }

    func testProfileIdentityValidationMatchesManifestAndLocalDisplayCache() {
        for value in ["g", "Generation-123", String(repeating: "A", count: 64)] {
            XCTAssertTrue(HubTunnelConfigurationManifest.isValidGeneration(value))
            XCTAssertTrue(HubTunnelConfigurationManifest(generation: value, byteCount: 1).isValid)
        }
        for value in ["", ".", "../", "x y", "é", "abc\n", String(repeating: "x", count: 65)] {
            XCTAssertFalse(HubTunnelConfigurationManifest.isValidGeneration(value))
            XCTAssertFalse(HubTunnelConfigurationManifest(generation: value, byteCount: 1).isValid)
        }
    }

    func testManifestValidationAndByteCount() {
        let manifest = HubTunnelConfigurationManifest(
            generation: "123E4567-E89B-12D3-A456-426614174000", byteCount: 388_891)
        XCTAssertTrue(manifest.isValid)
        XCTAssertEqual(
            HubTunnelConfigurationManifest.decoded(from: manifest.encoded()), manifest)
        XCTAssertTrue(manifest.accepts(Data(count: 388_891)))
        XCTAssertFalse(manifest.accepts(Data(count: 388_890)))
        // Path escape, oversize and unknown versions are rejected.
        for bad in [
            HubTunnelConfigurationManifest(generation: "../escape", byteCount: 10),
            HubTunnelConfigurationManifest(generation: "", byteCount: 10),
            HubTunnelConfigurationManifest(generation: "ok", byteCount: 0),
            HubTunnelConfigurationManifest(
                generation: "ok", byteCount: HubTunnelTransport.generatedByteLimit + 1)
        ] {
            XCTAssertFalse(bad.isValid)
            XCTAssertNil(bad.encoded())
        }
        XCTAssertNil(HubTunnelConfigurationManifest.decoded(from: Data("not json".utf8)))
        XCTAssertNil(HubTunnelConfigurationManifest.decoded(from: nil))
    }

    /// The reported field case: an airport "Reality+" node whose only
    /// unusual parameter is Xray's spiderX hint (spx). It used to fail
    /// conversion with the generic English sentence; spiderX has no
    /// sing-box equivalent and does not change the handshake, so the
    /// link now converts.
    func testRealityLinkWithSpiderXConverts() throws {
        let key = Data(repeating: 17, count: 32).base64EncodedString()
        let uri = "vless://a4f0665f-8f72-4f9b-b278-f61a2e85e567@example.test:443?security=reality&encryption=none&type=tcp&flow=xtls-rprx-vision&fp=chrome&sni=example.org&pbk=\(key)&sid=aa&spx=%2Fspider"
        let out = try proxy(in: configuration(uri, mode: .proxy))
        XCTAssertEqual(out["flow"] as? String, "xtls-rprx-vision")
        XCTAssertNotNil((out["tls"] as? [String: Any])?["reality"])
    }

    /// Xray generators may omit the uTLS fingerprint; Xray defaults to
    /// chrome, so import and conversion fill the same default instead
    /// of rejecting the node at either stage.
    func testRealityWithoutFingerprintDefaultsToChrome() throws {
        let key = Data(repeating: 17, count: 32).base64EncodedString()
        let uri = "vless://a4f0665f-8f72-4f9b-b278-f61a2e85e567@example.test:443?security=reality&type=tcp&flow=xtls-rprx-vision&sni=example.org&pbk=\(key)&sid=aa"
        let out = try proxy(in: configuration(uri, mode: .proxy))
        let tls = try XCTUnwrap(out["tls"] as? [String: Any])
        XCTAssertEqual((tls["utls"] as? [String: Any])?["fingerprint"] as? String, "chrome")
    }

    func testVLESSEncryptionGetsItsOwnError() throws {
        let uri = "vless://a4f0665f-8f72-4f9b-b278-f61a2e85e567@example.test:443?security=tls&sni=example.org&encryption=mlkem768x25519plus.native.0rtt.AAAA"
        XCTAssertThrowsError(try configuration(uri, mode: .proxy)) { error in
            guard case HubTunnelConfigurationError.unsupportedEncryption = error else {
                return XCTFail("expected unsupportedEncryption, got \(error)")
            }
        }
        let node = try XCTUnwrap(HubSubscriptionParser.parse(Data(uri.utf8)).nodes.first)
        let issue = try XCTUnwrap(HubTunnelConfiguration.conversionIssue(for: node))
        XCTAssertTrue(issue.contains("mlkem768x25519plus"))
    }

    func testXHTTPTransportGetsItsOwnError() throws {
        let uri = "vless://a4f0665f-8f72-4f9b-b278-f61a2e85e567@example.test:443?security=tls&type=xhttp&path=%2Fx"
        XCTAssertThrowsError(try configuration(uri, mode: .proxy)) { error in
            guard case HubTunnelConfigurationError.unsupportedTransport = error else {
                return XCTFail("expected unsupportedTransport, got \(error)")
            }
        }
        let json = #"{"type":"vless","server":"example.test","server_port":443,"uuid":"a4f0665f-8f72-4f9b-b278-f61a2e85e567","transport":{"type":"xhttp","path":"/x"}}"#
        XCTAssertThrowsError(try configuration(json, mode: .proxy)) { error in
            guard case HubTunnelConfigurationError.unsupportedTransport = error else {
                return XCTFail("expected unsupportedTransport, got \(error)")
            }
        }
    }

    /// mihomo entries routinely carry client-local dialer hints (tfo,
    /// mptcp). They used to sink the whole node as leftover fields.
    func testClashClientLocalFieldsConvert() throws {
        let publicKey = Data(repeating: 17, count: 32).base64EncodedString()
        let yaml = """
        proxies:
          - name: KR Reality+
            type: vless
            server: example.test
            port: 443
            uuid: a4f0665f-8f72-4f9b-b278-f61a2e85e567
            network: tcp
            flow: xtls-rprx-vision
            udp: true
            tls: true
            tfo: false
            mptcp: false
            servername: tls.example.test
            client-fingerprint: chrome
            reality-opts: {public-key: \(publicKey), short-id: aa}
        """
        let out = try proxy(in: configuration(yaml, mode: .proxy))
        XCTAssertEqual(out["flow"] as? String, "xtls-rprx-vision")
        XCTAssertNotNil((out["tls"] as? [String: Any])?["reality"])
    }

    /// Unknown Clash fields no longer sink the node: conversion
    /// ignores them and conversionWarnings reports their names so
    /// the UI can show exactly what was left behind.
    func testClashLeftoverFieldIsIgnoredAndReported() throws {
        let yaml = """
        - {name: SS fixture, type: ss, server: example.test, port: 8388, cipher: aes-128-gcm, password: fixture, unsupported: true}
        """
        let node = try XCTUnwrap(HubSubscriptionParser.parse(Data(yaml.utf8)).nodes.first)
        let out = try proxy(in: configuration(yaml, mode: .proxy))
        XCTAssertEqual(out["type"] as? String, "shadowsocks")
        XCTAssertEqual(out["method"] as? String, "aes-128-gcm")
        XCTAssertEqual(HubTunnelConfiguration.conversionWarnings(for: node), ["unsupported"])
    }

    func testClashXUDPAndSMUXConvert() throws {
        let xudp = """
        - {name: XUDP fixture, type: vless, server: example.test, port: 443, uuid: a4f0665f-8f72-4f9b-b278-f61a2e85e567, xudp: true}
        """
        let xudpOut = try proxy(in: configuration(xudp, mode: .proxy))
        XCTAssertEqual(xudpOut["packet_encoding"] as? String, "xudp")

        let smux = """
        - name: SMUX fixture
          type: vmess
          server: example.test
          port: 443
          uuid: a4f0665f-8f72-4f9b-b278-f61a2e85e567
          alterId: 0
          cipher: auto
          smux: {enabled: true, protocol: yamux, max-connections: 4, padding: true}
        """
        let smuxOut = try proxy(in: configuration(smux, mode: .proxy))
        let multiplex = try XCTUnwrap(smuxOut["multiplex"] as? [String: Any])
        XCTAssertEqual(multiplex["protocol"] as? String, "yamux")
        XCTAssertEqual(multiplex["max_connections"] as? Int, 4)

        let disabled = smux.replacingOccurrences(of: "enabled: true", with: "enabled: false")
        let disabledOut = try proxy(in: configuration(disabled, mode: .proxy))
        XCTAssertNil(disabledOut["multiplex"])
    }

    func testClashDialerProxyIsChainedProxyError() throws {
        let yaml = """
        - {name: Chain fixture, type: ss, server: example.test, port: 8388, cipher: aes-128-gcm, password: fixture, dialer-proxy: Front}
        """
        XCTAssertThrowsError(try configuration(yaml, mode: .proxy)) { error in
            guard case HubTunnelConfigurationError.chainedProxy = error else {
                return XCTFail("expected chainedProxy, got \(error)")
            }
        }
    }

    func testAnyTLSURIAndJSONConvert() throws {
        let uri = "anytls://fixture-password@example.test:443?sni=tls.example.test"
        let out = try proxy(in: configuration(uri, mode: .proxy))
        XCTAssertEqual(out["type"] as? String, "anytls")
        XCTAssertEqual(out["password"] as? String, "fixture-password")
        XCTAssertEqual((out["tls"] as? [String: Any])?["server_name"] as? String, "tls.example.test")

        let json = #"{"type":"anytls","server":"example.test","server_port":443,"password":"fixture","tls":{"enabled":true,"server_name":"tls.example.test"}}"#
        let jsonOut = try proxy(in: configuration(json, mode: .proxy))
        XCTAssertEqual(jsonOut["type"] as? String, "anytls")
    }

    func testWireGuardURIConvertsToEndpoint() throws {
        let privateKey = Data(repeating: 7, count: 32).base64EncodedString()
        let publicKey = Data(repeating: 9, count: 32).base64EncodedString()
        let uri = "wireguard://\(privateKey)@example.test:51820?publickey=\(publicKey)&address=10.0.0.2%2F32&mtu=1280#WG"
        let node = try XCTUnwrap(HubSubscriptionParser.parse(Data(uri.utf8)).nodes.first)
        let data = try HubTunnelConfiguration.make(mode: .proxy, node: node)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let endpoints = try XCTUnwrap(root["endpoints"] as? [[String: Any]])
        let endpoint = try XCTUnwrap(endpoints.first)
        XCTAssertEqual(endpoint["type"] as? String, "wireguard")
        // The endpoint carries its own node tag; "proxy" is the
        // one-member urltest that health-checks it (and that routes
        // and the proxy DNS detour name).
        XCTAssertEqual(endpoint["tag"] as? String, "node-" + node.id.uuidString.lowercased())
        XCTAssertEqual(endpoint["address"] as? [String], ["10.0.0.2/32"])
        let peer = try XCTUnwrap((endpoint["peers"] as? [[String: Any]])?.first)
        XCTAssertEqual(peer["public_key"] as? String, publicKey)
        let outbounds = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        XCTAssertFalse(outbounds.contains { $0["type"] as? String == "wireguard" })
        let route = try XCTUnwrap(root["route"] as? [String: Any])
        XCTAssertEqual(route["final"] as? String, "proxy")
    }

    func testSSRConversionExplainsUnsupportedProtocol() throws {
        let inner = "example.test:8388:origin:aes-128-cfb:plain:"
            + Data("fixture".utf8).base64EncodedString() + "/?remarks="
            + Data("SSR fixture".utf8).base64EncodedString()
        let uri = "ssr://" + Data(inner.utf8).base64EncodedString()
        let node = try XCTUnwrap(HubSubscriptionParser.parse(Data(uri.utf8)).nodes.first)
        let issue = try XCTUnwrap(HubTunnelConfiguration.conversionIssue(for: node))
        XCTAssertTrue(issue.contains("SSR"))
    }

    func testHTTPUpgradeConvertsFromURIAndClash() throws {
        let uri = "vless://a4f0665f-8f72-4f9b-b278-f61a2e85e567@example.test:443?security=tls&sni=tls.example.test&type=httpupgrade&host=edge.example.test&path=%2Ffeed"
        let out = try proxy(in: configuration(uri, mode: .proxy))
        let transport = try XCTUnwrap(out["transport"] as? [String: Any])
        XCTAssertEqual(transport["type"] as? String, "httpupgrade")
        XCTAssertEqual(transport["path"] as? String, "/feed")
        XCTAssertEqual(transport["host"] as? String, "edge.example.test")

        let yaml = """
        - name: WS upgrade
          type: vless
          server: example.test
          port: 443
          uuid: a4f0665f-8f72-4f9b-b278-f61a2e85e567
          network: ws
          tls: true
          servername: tls.example.test
          ws-opts: {path: /feed, headers: {Host: edge.example.test}, v2ray-http-upgrade: true}
        """
        let clashOut = try proxy(in: configuration(yaml, mode: .proxy))
        let clashTransport = try XCTUnwrap(clashOut["transport"] as? [String: Any])
        XCTAssertEqual(clashTransport["type"] as? String, "httpupgrade")
    }

    private func configuration(_ raw: String, mode: HubTunnelMode) throws -> [String: Any] {
        let node = try XCTUnwrap(HubSubscriptionParser.parse(Data(raw.utf8)).nodes.first)
        let data = try HubTunnelConfiguration.make(mode: mode, node: node)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func proxy(in config: [String: Any]) throws -> [String: Any] {
        // "proxy" is a one-member urltest wrapping the node's own
        // outbound/endpoint (single-node health checking, same
        // parameters as the automatic set); unwrap to the node form
        // these conversion tests are about.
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
}
