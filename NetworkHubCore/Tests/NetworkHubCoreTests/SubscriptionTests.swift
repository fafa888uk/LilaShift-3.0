// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class SubscriptionTests: XCTestCase {
    private let id = "a4f0665f-8f72-4f9b-b278-f61a2e85e567"
    private var key: String { Data(repeating: 12, count: 32).base64EncodedString() }
    private var reality: String {
        "vless://\(id)@example.test:443?security=reality&type=tcp&flow=xtls-rprx-vision&fp=chrome&sni=example.org&pbk=\(key)&sid=aa#Example"
    }

    private func parse(_ value: String) throws -> HubParsedSubscription {
        try HubSubscriptionParser.parse(Data(value.utf8))
    }

    func testSIP008V1UsesManualValidationAndExportsOnlyTheNode() throws {
        let input = """
        {"version":1,"servers":[{"id":"\(id)","remarks":"交通 · 一","server":"one.test","server_port":8443,
        "method":"aes-128-gcm","password":"sample#1","plugin":"","plugin_opts":"","untrusted":"discard-me",
        "detour":"arbitrary"}],"bytes_remaining":8000}
        """
        let result = try parse(input)
        XCTAssertEqual(result.rejected, 0)
        let node = try XCTUnwrap(result.nodes.first)
        XCTAssertEqual(node.sip008ServerID, UUID(uuidString: id))
        XCTAssertEqual(node.displayName, "交通 · 一")
        XCTAssertEqual(node.port, 8443)
        XCTAssertNil(HubTunnelConfiguration.conversionIssue(for: node))
        XCTAssertFalse(node.export.contains("discard-me"))
        XCTAssertFalse(node.export.contains("detour"))
        XCTAssertFalse(node.export.contains(id))
        let imported = try parse(node.export)
        XCTAssertEqual(imported.nodes.first?.configuration, node.configuration)
        let wrapped = try parse(Data(input.utf8).base64EncodedString())
        XCTAssertEqual(wrapped.nodes.first?.host, node.host)
        for wrong in ["true", "0", "2", "\"1\""] {
            XCTAssertThrowsError(try parse(input.replacingOccurrences(of: "\"version\":1", with: "\"version\":" + wrong)))
        }
        let typed = #"{"version":1,"servers":[{"type":"socks","tag":"old","server":"old.test","server_port":1080}]}"#
        XCTAssertEqual(try parse(typed).nodes.first?.scheme, "socks")
    }

    func testSIP008RejectsPartialOrAmbiguousRecordsWithoutDowngrade() throws {
        let row = """
        {"id":"\(id)","remarks":"","server":"one.test","server_port":8388,"method":"aes-256-gcm","password":"test"}
        """
        let rows = [
            row, row, "null",
            row.replacingOccurrences(of: id, with: "bad"),
            row.replacingOccurrences(of: "8388", with: "true"),
            row.replacingOccurrences(of: "8388", with: "65536"),
            row.replacingOccurrences(of: "aes-256-gcm", with: "unsupported"),
            row.replacingOccurrences(of: "aes-256-gcm", with: "2022-blake3-aes-256-gcm"),
            row.replacingOccurrences(of: "\"test\"", with: "\"\""),
            row.replacingOccurrences(of: "}", with: ",\"plugin\":\"unknown\"}"),
            row.replacingOccurrences(of: "}", with: ",\"plugin_opts\":\"present\"}")
        ]
        let document: ([String]) -> String = { "{\"version\":1,\"servers\":[" + $0.joined(separator: ",") + "]}" }
        let result = try parse(document(rows))
        XCTAssertEqual(result.nodes.count, 1)
        XCTAssertEqual(result.rejected, rows.count - 1)
        for bad in rows.dropFirst(2) { XCTAssertThrowsError(try parse(document([bad]))) }
        XCTAssertThrowsError(try parse(document([row.replacingOccurrences(of: "}", with: ",\"password\":\"twice\"}")])))
    }

    func testSIP008RefreshKeepsLocalEditsButNotStaleCredentialsOrAnotherEndpoint() throws {
        let input = """
        {"version":1,"servers":[{"id":"\(id)","remarks":"Test","server":"one.test","server_port":8388,
        "method":"aes-128-gcm","password":"old-value"}]}
        """
        var first = try XCTUnwrap(parse(input).nodes.first)
        first.favorite = true
        first.customName = "My name"
        first.group = "Group"
        first.samples = [HubProbeSample(milliseconds: 14, failure: nil)]
        var saved = HubSubscription(name: "A", source: URL(string: "https://feed.test"), nodes: [first])
        let updated = input.replacingOccurrences(of: "old-value", with: "new-value")
        saved.apply(try parse(updated), quota: HubQuota(header: nil), at: Date())
        let next = try XCTUnwrap(saved.nodes.first)
        XCTAssertEqual(next.id, first.id)
        XCTAssertTrue(next.favorite)
        XCTAssertEqual(next.customName, "My name")
        XCTAssertEqual(next.group, "Group")
        XCTAssertTrue(next.configuration.contains("new-value"))
        XCTAssertFalse(next.configuration.contains("old-value"))
        XCTAssertTrue(next.samples.isEmpty)
        saved.apply(try parse(updated.replacingOccurrences(of: "one.test", with: "other.test")), quota: HubQuota(header: nil), at: Date())
        XCTAssertNotEqual(saved.nodes.first?.id, first.id)
        XCTAssertNil(saved.nodes.first?.customName)
    }

    func testRealityURIRoundTrip() throws {
        let result = try parse(reality)
        let node = try XCTUnwrap(result.nodes.first)
        XCTAssertEqual(node.host, "example.test")
        XCTAssertEqual(node.port, 443)
        XCTAssertEqual(node.scheme, "vless")
        XCTAssertEqual(node.export, reality + "\n")
    }

    /// The uTLS fingerprint is an optional hint in Xray share links
    /// (chrome when absent); a Reality link without fp must import,
    /// with conversion filling the default.
    func testRealityWithoutFingerprintImports() throws {
        let noFingerprint = reality.replacingOccurrences(of: "&fp=chrome", with: "")
        XCTAssertEqual(try parse(noFingerprint).nodes.count, 1)
    }

    func testBase64URLSafeAndDuplicates() throws {
        let encoded = Data((reality + "\n" + reality).utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: "="))
        XCTAssertEqual(try parse(encoded).nodes.count, 1)
    }

    func testInvalidRealityIsReported() throws {
        let insecure = reality.replacingOccurrences(of: "#", with: "&allowInsecure=1#")
        let wrongTransport = reality.replacingOccurrences(of: "type=tcp", with: "type=ws")
        for invalid in [insecure, wrongTransport, reality.replacingOccurrences(of: "sid=aa", with: "sid=aa1")] {
            XCTAssertThrowsError(try parse(invalid)) { XCTAssertEqual($0 as? HubError, .invalidReality) }
        }
        XCTAssertEqual(try parse(reality + "\n" + wrongTransport + "\nftp://example.test").invalidReality, 1)
        XCTAssertEqual(try parse(reality + "\n" + wrongTransport + "\nftp://example.test").rejected, 1)
    }

    func testWireGuardLinkImports() throws {
        let result = try parse("wireguard://cHJpdmF0ZQ==@example.test:51820?publickey=cHVibGlj&address=10.0.0.2/32#WG\nwg://cHJpdmF0ZQ==@example.org#WG2")
        XCTAssertEqual(result.nodes.map(\.scheme), ["wireguard", "wireguard"])
        XCTAssertEqual(result.nodes.map(\.port), [51820, 51820])
    }

    func testYAMLRetainsTransportAndCanBeReimported() throws {
        let yaml = """
        proxies:
          - {name: Example, type: vless, server: example.test, port: 443, uuid: "\(id)", network: tcp, tls: true, servername: example.org, flow: xtls-rprx-vision, client-fingerprint: chrome, reality-opts: {public-key: "\(key)", short-id: 'aa'}}
        proxy-groups:
          - {name: Proxy, type: select, proxies: [Example]}
        """
        let node = try XCTUnwrap(parse(yaml).nodes.first)
        XCTAssertEqual(node.format, .clash)
        XCTAssertTrue(node.export.contains("reality-opts"))
        XCTAssertEqual(try parse(node.export).nodes.first?.host, "example.test")
    }

    func testJSONRetainsTLSAndRejectsUnsupportedOutbounds() throws {
        let json = """
        {"outbounds":[{"type":"vless","tag":"Example","server":"example.test","server_port":443,"uuid":"\(id)","flow":"xtls-rprx-vision",
          "tls":{"enabled":true,"server_name":"example.org","utls":{"enabled":true,"fingerprint":"chrome"},
          "reality":{"enabled":true,"public_key":"\(key)","short_id":"aa"}}},{"type":"direct","tag":"direct"}]}
        """
        let parsed = try parse(json)
        XCTAssertEqual(parsed.rejected, 1)
        let node = try XCTUnwrap(parsed.nodes.first)
        XCTAssertEqual(node.format, .singBox)
        XCTAssertEqual(try parse(node.export).nodes.first?.configuration, node.configuration)
    }

    func testJSONRejectsDuplicateSecurityKeys() {
        let input = #"{"type":"trojan","server":"example.test","server_port":443,"tls":{"enabled":true,"enabled":false}}"#
        XCTAssertThrowsError(try parse(input)) { XCTAssertEqual($0 as? HubError, .invalidFormat) }
    }

    func testYAMLAnchorsAliasesTagsDuplicatesAndMergeKeys() throws {
        let yaml = """
        defaults: &defaults
          type: trojan
          port: 443
          password: secret
        proxies:
          - <<: *defaults
            name: Anchored
            server: example.test
          - &node {name: Tagged, type: trojan, server: example.org, port: 8443, password: secret}
          - *node
          - {name: Dup, type: socks5, server: first.example.test, server: last.example.test, port: 1080}
          - {? [x, y]: z, name: Complex, type: socks5, server: complex.example.test, port: 1080}
        """
        let result = try parse(yaml)
        XCTAssertEqual(result.nodes.map(\.host),
                       ["example.test", "example.org", "last.example.test", "complex.example.test"])
        // Expanded records re-import without alias syntax.
        for node in result.nodes {
            XCTAssertEqual(try parse(node.export).nodes.first?.host, node.host)
        }
        let tagged = "proxies: [!mytag {name: T, type: socks5, server: tag.example.test, port: 1080}]"
        XCTAssertEqual(try parse(tagged).nodes.first?.host, "tag.example.test")
    }

    func testConfFormatsImport() throws {
        let surge = """
        [Proxy]
        SSNode = ss, example.test, 8388, encrypt-method=aes-128-gcm, password=secret
        TrojanNode = trojan, example.org, 443, password=secret, sni=example.org
        [Proxy Group]
        Proxy = select, SSNode
        """
        XCTAssertEqual(try parse(surge).nodes.map(\.scheme), ["ss", "trojan"])
        let qx = """
        [server_local]
        shadowsocks=example.test:8388, method=aes-128-gcm, password=secret, tag=QXNode
        vmess=example.org:443, method=none, password=\(id), obfs=ws, obfs-host=example.org, tag=QXVMess
        """
        XCTAssertEqual(try parse(qx).nodes.map(\.name), ["QXNode", "QXVMess"])
        let loon = "[Proxy]\nVLESSNode = vless, example.test, 443, username=\(id), transport=ws, host=example.test, path=/ws, tls=true, sni=example.test"
        XCTAssertEqual(try parse(loon).nodes.first?.scheme, "vless")
    }

    func testXrayJSONAndSSRAndOneClick() throws {
        let xray = """
        {"outbounds":[
          {"protocol":"vless","tag":"Xray","settings":{"vnext":[{"address":"example.test","port":443,
            "users":[{"id":"\(id)","flow":"xtls-rprx-vision","encryption":"none"}]}]},
           "streamSettings":{"network":"tcp","security":"reality",
            "realitySettings":{"serverName":"example.org","fingerprint":"chrome","publicKey":"\(key)","shortId":"aa"}}},
          {"protocol":"freedom","tag":"direct"}]}
        """
        let parsed = try parse(xray)
        XCTAssertEqual(parsed.nodes.first?.scheme, "vless")
        XCTAssertEqual(parsed.rejected, 1)
        let remarks = Data("SSRNode".utf8).base64EncodedString()
        let inner = "example.test:8388:origin:aes-128-cfb:plain:\(Data("secret".utf8).base64EncodedString())/?remarks=\(remarks)"
        let ssr = "ssr://" + Data(inner.utf8).base64EncodedString()
        XCTAssertEqual(try parse(ssr).nodes.first?.name, "SSRNode")
        let https = "https://example.test/list?token=fixture"
        let encoded = https.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? https
        for link in ["shadowrocket://add/sub://\(Data(https.utf8).base64EncodedString())",
                     "surge:///install-config?url=\(encoded)",
                     "clash://install-config?url=\(encoded)",
                     "sing-box://import-remote-profile?url=\(encoded)"] {
            XCTAssertEqual(try HubSubscriptionParser.subscriptionURL(link).absoluteString, https, link)
            XCTAssertEqual(HubImportClassifier.classify(link), .remoteSubscription, link)
        }
    }

    func testInputBounds() {
        for input in [
            String(repeating: "[", count: 33) + "null" + String(repeating: "]", count: 33),
            "proxies: " + String(repeating: "[", count: 33) + "null" + String(repeating: "]", count: 33)
        ] {
            XCTAssertThrowsError(try parse(input)) { XCTAssertEqual($0 as? HubError, .tooDeep) }
        }
        XCTAssertThrowsError(try HubSubscriptionParser.parse(Data(count: HubSubscriptionParser.byteLimit + 1))) {
            XCTAssertEqual($0 as? HubError, .tooLarge)
        }
    }

    func testSubscriptionURLValidation() throws {
        let https = "https://example.test/list?token=fixture"
        let encoded = Data(https.utf8).base64EncodedString()
        XCTAssertEqual(try HubSubscriptionParser.subscriptionURL("sub://" + encoded).absoluteString, https)
        XCTAssertEqual(try HubSubscriptionParser.subscriptionURL("sub://" + https).absoluteString, https)
        for invalid in ["http://example.test", "https://user@example.test", "https://example.test/#x", "file:///private"] {
            XCTAssertThrowsError(try HubSubscriptionParser.subscriptionURL(invalid))
        }
    }

    func testShadowrocketCommonFormats() throws {
        let info = Data(#"{"ps":"Test","add":"example.test","port":"443","id":"a4f0665f-8f72-4f9b-b278-f61a2e85e567"}"#.utf8)
        let ss = Data("aes-128-gcm:my-password@example.test:8388".utf8).base64EncodedString()
        let list = "vmess://" + info.base64EncodedString() + "\nss://" + ss + "#Test"
        XCTAssertEqual(try parse(list).nodes.map(\.port), [443, 8388])
    }

    func testLargeSubscriptions() throws {
        for size in [100, 500, 1000, 5000, 10_000] {
            let fixture = (0..<size).map { "trojan://fixture@node-\($0).example.test:443#Test\($0)" }.joined(separator: "\n")
            let start = ContinuousClock.now
            XCTAssertEqual(try parse(fixture).nodes.count, size)
            print("Network Hub URI fixture \(size) nodes: \(start.duration(to: .now))")
        }
        let yaml = "proxies:\n" + (0..<5000).map {
            "  - {name: Test\($0), type: socks5, server: node-\($0).example.test, port: 1080}"
        }.joined(separator: "\n")
        let start = ContinuousClock.now
        XCTAssertEqual(try parse(yaml).nodes.count, 5000)
        print("Network Hub YAML fixture 5000 nodes: \(start.duration(to: .now))")
    }

    func testConditionalHeadersRejectControlCharactersAndDecodeOldLibraries() throws {
        XCTAssertNil(HubHTTPValidators(etag: "opaque\r\nBad: 1", lastModified: nil))
        let validators = try XCTUnwrap(HubHTTPValidators(etag: #""strong""#, lastModified: "Wed, 21 Oct 2015 07:28:00 GMT"))
        XCTAssertEqual(validators.validated, validators)
        let old = HubSubscription(name: "Old", source: nil, nodes: [])
        let oldBytes = try JSONEncoder().encode(old)
        let read = try JSONDecoder().decode(HubSubscription.self, from: oldBytes)
        XCTAssertNil(read.validators)
    }

    func testQuotaAbsentExpiredAndOverflow() {
        XCTAssertNil(HubQuota(header: nil).remaining)
        XCTAssertNil(HubQuota(header: "total=50; download=2").remaining)
        let quota = HubQuota(header: " upload=10 ; download=20 ; total=50 ; expire=1700000000 ")
        XCTAssertEqual(quota.remaining, 20)
        XCTAssertEqual(quota.expiration, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(HubQuota(header: "upload=18446744073709551615; download=1; total=50").remaining, 0)
    }

    func testRefreshPreservesNodeMetadataAndMissingQuota() throws {
        let node = try XCTUnwrap(parse(reality).nodes.first)
        var source = HubSubscription(name: "List", source: try HubSubscriptionParser.subscriptionURL("https://example.test"), nodes: [node])
        source.nodes[0].favorite = true
        source.autoRefreshHours = 6
        let now = Date()
        XCTAssertTrue(source.isDue(at: now))
        source.apply(try parse(reality), quota: HubQuota(header: nil), at: now)
        XCTAssertTrue(source.nodes[0].favorite)
        XCTAssertEqual(source.nodes[0].id, node.id)
        XCTAssertFalse(source.isDue(at: now))
        XCTAssertTrue(source.isDue(at: now.addingTimeInterval(6 * 3600)))
        source.enabled = false
        XCTAssertFalse(source.isDue(at: now.addingTimeInterval(6 * 3600)))
    }

    func testDataValidationAndSecretFreeEvents() throws {
        var library = HubLibrary()
        library.record(.refreshFailed)
        let encoded = try JSONEncoder().encode(library)
        XCTAssertEqual(try JSONDecoder().decode(HubLibrary.self, from: encoded).validated().events.count, 1)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("://"))
        library.version = 2
        XCTAssertThrowsError(try library.validated()) { XCTAssertEqual($0 as? HubError, .unsupportedVersion) }
    }

    func testStatisticsDescribeAvailableSamples() {
        XCTAssertNil(HubStability(samples: []).successRate)
        let samples = [HubProbeSample(milliseconds: 30, failure: nil),
                       HubProbeSample(milliseconds: nil, failure: .timeout),
                       HubProbeSample(milliseconds: 60, failure: nil)]
        let stats = HubStability(samples: samples)
        XCTAssertEqual(stats.attempts, 3)
        XCTAssertEqual(stats.successRate, 2 / 3)
        XCTAssertEqual(stats.median, 45)
        XCTAssertEqual(stats.jitter, 30)
    }

    // MARK: - Whole-file zero-parse regressions

    func testSubURLWrapperVariants() throws {
        // Inner URL with a path token and query parameters: the token in
        // the path/query is not userinfo and must not be rejected.
        let withQuery = "https://example.test/sub/fixture-token?flag=1&token=abc123"
        let wrapped = Data(withQuery.utf8).base64EncodedString()
        XCTAssertEqual(try HubSubscriptionParser.subscriptionURL("sub://" + wrapped).absoluteString, withQuery)
        // A "#name" suffix on the wrapper must not corrupt the decode.
        XCTAssertEqual(try HubSubscriptionParser.subscriptionURL("sub://" + wrapped + "#MySub").absoluteString, withQuery)
        // A "#name" fragment inside the wrapped URL is a display name.
        let withFragment = Data("https://example.test/list?token=fixture#MySub".utf8).base64EncodedString()
        XCTAssertEqual(try HubSubscriptionParser.subscriptionURL("sub://" + withFragment).absoluteString,
                       "https://example.test/list?token=fixture")
        // Double Base64 wrapping.
        let doubleWrapped = Data(wrapped.utf8).base64EncodedString()
        XCTAssertEqual(try HubSubscriptionParser.subscriptionURL("sub://" + doubleWrapped).absoluteString, withQuery)
        // Percent-encoded wrapper payload.
        let percent = wrapped.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? wrapped
        XCTAssertEqual(try HubSubscriptionParser.subscriptionURL("sub://" + percent).absoluteString, withQuery)
        // Direct https stays strict: userinfo and fragments still rejected.
        for invalid in ["https://user:pw@example.test/list", "https://example.test/list#x"] {
            XCTAssertThrowsError(try HubSubscriptionParser.subscriptionURL(invalid)) {
                XCTAssertEqual($0 as? HubError, .invalidURL)
            }
        }
        // A lone sub:// line in local parsing is a remote link, named as such.
        XCTAssertThrowsError(try parse("sub://" + wrapped)) {
            XCTAssertEqual($0 as? HubError, .remoteLinkOnly)
        }
    }

    func testProviderOnlyClashConfigIsNamed() {
        let yaml = """
        proxy-providers:
          Air:
            type: http
            url: "https://example.test/sub/fixture-token"
            interval: 3600
        proxy-groups:
          - {name: Auto, type: url-test, use: [Air]}
        rules:
          - MATCH,Auto
        """
        XCTAssertThrowsError(try parse(yaml)) { XCTAssertEqual($0 as? HubError, .providerOnlyConfig) }
    }

    func testHTMLResponseIsNamed() {
        let page = "<!DOCTYPE html>\n<html><head><title>Login</title></head><body>verify</body></html>"
        XCTAssertThrowsError(try parse(page)) { XCTAssertEqual($0 as? HubError, .htmlResponse) }
        let encoded = Data(page.utf8).base64EncodedString()
        XCTAssertThrowsError(try parse(encoded)) { XCTAssertEqual($0 as? HubError, .htmlResponse) }
    }

    func testBase64WrappedDocumentsParse() throws {
        let yaml = "proxies:\n  - {name: Wrapped, type: socks5, server: example.test, port: 1080}"
        XCTAssertEqual(try parse(Data(yaml.utf8).base64EncodedString()).nodes.count, 1)
        let json = #"{"outbounds":[{"type":"socks","tag":"Wrapped","server":"example.test","server_port":1080}]}"#
        XCTAssertEqual(try parse(Data(json.utf8).base64EncodedString()).nodes.count, 1)
    }

    func testMixedBadElementsAreSkippedNotFatal() throws {
        let yaml = """
        proxies:
          - "not-a-node"
          - {name: Good, type: socks5, server: example.test, port: 1080}
        """
        let yamlResult = try parse(yaml)
        XCTAssertEqual(yamlResult.nodes.count, 1)
        XCTAssertEqual(yamlResult.rejected, 1)
        let json = #"{"outbounds":[{"type":"socks","tag":"Good","server":"example.test","server_port":1080},42]}"#
        let jsonResult = try parse(json)
        XCTAssertEqual(jsonResult.nodes.count, 1)
        XCTAssertEqual(jsonResult.rejected, 1)
    }

    func testSingleBadLinkReportsInvalidNode() {
        XCTAssertThrowsError(try parse("vless://not-a-uuid@example.test:443")) {
            XCTAssertEqual($0 as? HubError, .invalidNode)
        }
    }

    func testQuantumultXRemoteOnlyIsNamed() {
        let remoteOnly = """
        [server_remote]
        https://example.test/sub/fixture-token, tag=RemoteSub
        [filter_local]
        final, DIRECT
        """
        XCTAssertThrowsError(try parse(remoteOnly)) { XCTAssertEqual($0 as? HubError, .remoteSectionsOnly) }
    }

    func testQuantumultXMixedSectionsKeepLocalAndCountRemote() throws {
        let mixed = """
        [server_local]
        shadowsocks=example.test:8388, method=aes-128-gcm, password=fixture, tag=Local
        [server_remote]
        https://example.test/sub/fixture-token, tag=RemoteSub
        """
        let result = try parse(mixed)
        XCTAssertEqual(result.nodes.count, 1)
        XCTAssertEqual(result.rejected, 1)
    }

    func testManagedRemoteOnlyIsNamed() {
        let managed = """
        #!MANAGED-CONFIG http://example.test/config.conf
        [General]
        loglevel = notify
        [Proxy Group]
        Auto = url-test, https://example.test/sub/fixture-token, interval=600
        [Rule]
        FINAL, DIRECT
        """
        XCTAssertThrowsError(try parse(managed)) { XCTAssertEqual($0 as? HubError, .managedRemoteOnly) }
    }

    func testShadowrocketConfRealityWithoutSecurityParameter() throws {
        // Shadowrocket writes Reality conf lines as tls=true + public-key
        // with no security=reality; that used to fail Reality validation.
        let conf = """
        [Proxy]
        Reality = vless, example.test, 443, username=\(id), tls=true, peer=example.org, public-key=\(key), short-id=aa
        """
        let result = try parse(conf)
        XCTAssertEqual(result.nodes.count, 1)
        XCTAssertEqual(result.nodes.first?.scheme, "vless")
    }

    // MARK: - Legacy encoded-authority links (v2rayN / Shadowrocket)

    func testLegacyEncodedAuthorityVLESSReality() throws {
        let authority = Data("auto:\(id)@example.test:443".utf8).base64EncodedString()
        let link = "vless://\(authority)?tls=1&peer=example.org&xtls=2&pbk=\(key)&sid=0123abcd&fingerprint=chrome&remark=Legacy"
        let result = try parse(link)
        let node = try XCTUnwrap(result.nodes.first)
        XCTAssertEqual(node.host, "example.test")
        XCTAssertEqual(node.port, 443)
        XCTAssertTrue(node.configuration.contains("security=reality"))
        XCTAssertTrue(node.configuration.contains("flow=xtls-rprx-vision"))
        XCTAssertTrue(node.configuration.contains("sni=example.org"))
        // The stored form is the standard URI: re-importing it works.
        XCTAssertEqual(try parse(node.configuration).nodes.count, 1)
    }

    func testLegacyEncodedAuthorityVLESSTLSAndPlaintext() throws {
        let authority = Data("\(id)@example.test:8443".utf8).base64EncodedString()
        let tls = try parse("vless://\(authority)?tls=1&peer=example.org#Named")
        XCTAssertEqual(tls.nodes.first?.name, "Named")
        XCTAssertTrue(tls.nodes.first?.configuration.contains("security=tls") ?? false)
        let plain = try parse("vless://\(authority)")
        XCTAssertTrue(plain.nodes.first?.configuration.contains("security=none") ?? false)
    }

    func testLegacyEncodedAuthorityRejectsRetiredXTLS() {
        let authority = Data("auto:\(id)@example.test:443".utf8).base64EncodedString()
        XCTAssertThrowsError(try parse("vless://\(authority)?tls=1&xtls=1&pbk=\(key)")) {
            XCTAssertEqual($0 as? HubError, .invalidNode)
        }
    }

    func testLegacyEncodedAuthorityVMess() throws {
        let authority = Data("auto:\(id)@example.test:443".utf8).base64EncodedString()
        let result = try parse("vmess://\(authority)?tls=1&peer=example.org&remark=LegacyVMess")
        let node = try XCTUnwrap(result.nodes.first)
        XCTAssertEqual(node.scheme, "vmess")
        XCTAssertEqual(node.name, "LegacyVMess")
        let badCipher = Data("chacha20-poly1305:\(id)@example.test:443".utf8).base64EncodedString()
        XCTAssertThrowsError(try parse("vmess://\(badCipher)?tls=1")) {
            XCTAssertEqual($0 as? HubError, .invalidNode)
        }
    }

    func testFragmentWithBarePercentImports() throws {
        let result = try parse("trojan://fixture@example.test:443#100%直连")
        XCTAssertEqual(result.nodes.count, 1)
        XCTAssertEqual(result.nodes.first?.name, "100%直连")
    }

    // MARK: - Percent-encoded names in structured formats (PHASE1 §2)

    func testVMessPSPercentEncodedNameDecodes() throws {
        let info = Data(#"{"ps":"洛杉矶%20双ISP%20节点","add":"example.test","port":"443","id":"a4f0665f-8f72-4f9b-b278-f61a2e85e567"}"#.utf8)
        let node = try XCTUnwrap(parse("vmess://" + info.base64EncodedString()).nodes.first)
        XCTAssertEqual(node.name, "洛杉矶 双ISP 节点")
        XCTAssertEqual(node.displayName, "洛杉矶 双ISP 节点")
    }

    func testVMessNameRewrittenIntoStoredConfigurationExportAndShareLink() throws {
        // 真机形态：ps 含 %20 的中文名，其余字段按 vmess 惯例齐备。
        let json = #"{"v":"2","ps":"洛杉矶%20双ISP%20节点","add":"example.test","port":"443","id":"a4f0665f-8f72-4f9b-b278-f61a2e85e567","aid":"0","net":"ws","type":"none","host":"example.org","path":"/ws","tls":"tls"}"#
        let info = Data(json.utf8)
        let node = try XCTUnwrap(parse("vmess://" + info.base64EncodedString()).nodes.first)
        XCTAssertEqual(node.name, "洛杉矶 双ISP 节点")

        func decodedVMessFields(_ link: String) throws -> [String: Any] {
            let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertTrue(trimmed.hasPrefix("vmess://"), trimmed)
            let payload = String(trimmed.dropFirst("vmess://".count))
            let data = try XCTUnwrap(Data(base64Encoded: payload))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }

        // 入库 configuration 已是重组链接：ps 为解码名、其余字段不变。
        let stored = try decodedVMessFields(node.configuration)
        XCTAssertEqual(stored["ps"] as? String, "洛杉矶 双ISP 节点")
        XCTAssertFalse(node.configuration.contains("%20"), node.configuration)
        XCTAssertEqual(stored["add"] as? String, "example.test")
        XCTAssertEqual(stored["port"] as? String, "443")
        XCTAssertEqual(stored["id"] as? String, id)
        XCTAssertEqual(stored["aid"] as? String, "0")
        XCTAssertEqual(stored["net"] as? String, "ws")
        XCTAssertEqual(stored["host"] as? String, "example.org")
        XCTAssertEqual(stored["path"] as? String, "/ws")
        XCTAssertEqual(stored["tls"] as? String, "tls")
        XCTAssertEqual(stored["v"] as? String, "2")
        XCTAssertEqual(stored.count, 11)

        // 导出与分享链接同源：解开 base64 后 ps 同为解码名、字段不变。
        let exported = try decodedVMessFields(node.export)
        XCTAssertEqual(exported["ps"] as? String, "洛杉矶 双ISP 节点")
        XCTAssertEqual(exported["add"] as? String, "example.test")
        XCTAssertEqual(exported["id"] as? String, id)
        let shareLink = try XCTUnwrap(HubShareLink.uri(for: node))
        let shared = try decodedVMessFields(shareLink)
        XCTAssertEqual(shared["ps"] as? String, "洛杉矶 双ISP 节点")
        XCTAssertEqual(shared["port"] as? String, "443")
        XCTAssertEqual(shared["id"] as? String, id)
        // 分享链接可被导入端原样再解析，名称/端点不漂移。
        let reparsed = try XCTUnwrap(parse(shareLink).nodes.first)
        XCTAssertEqual(reparsed.name, "洛杉矶 双ISP 节点")
        XCTAssertEqual(reparsed.host, "example.test")
        XCTAssertEqual(reparsed.port, 443)
    }

    func testVMessRewriteLeavesOtherURIsAndBadPayloadsUntouched() throws {
        // 非 vmess 的 .uri 一律不被改动：入库配置与分享链接都原样。
        let trojan = "trojan://fixture@example.test:443#Trojan%20Name"
        let trojanNode = try XCTUnwrap(parse(trojan).nodes.first)
        XCTAssertEqual(trojanNode.configuration, trojan)
        XCTAssertEqual(HubShareLink.uri(for: trojanNode), trojan)
        let vlessNode = try XCTUnwrap(parse(reality).nodes.first)
        XCTAssertEqual(HubNode.configurationReplacingName(vlessNode.configuration, format: .uri, with: "新名字"),
                       vlessNode.configuration)

        // 坏 base64：不崩溃、原样返回（直接调重组函数与经分享路径各一）。
        let bad = "vmess://%%%not-base64%%%"
        XCTAssertEqual(HubNode.vmessLinkReplacingName(bad, with: "新名字"), bad)
        XCTAssertEqual(HubNode.configurationReplacingName(bad, format: .uri, with: "新名字"), bad)
        let badNode = HubNode(name: "坏链", scheme: "vmess", host: "example.test", port: 443,
                              format: .uri, configuration: bad)
        XCTAssertEqual(HubShareLink.uri(for: badNode), bad)

        // base64 合法但不是 JSON 对象、或 JSON 里没有字符串 ps：原样返回。
        let notJSON = "vmess://" + Data("hello".utf8).base64EncodedString()
        XCTAssertEqual(HubNode.vmessLinkReplacingName(notJSON, with: "新名字"), notJSON)
        let noPS = "vmess://" + Data(#"{"add":"example.test","port":"443"}"#.utf8).base64EncodedString()
        XCTAssertEqual(HubNode.vmessLinkReplacingName(noPS, with: "新名字"), noPS)
    }

    func testSingBoxTagPercentEncodedNameDecodes() throws {
        let json = #"{"outbounds":[{"type":"socks","tag":"洛杉矶%20双ISP%20207.67.129.219%20①","server":"example.test","server_port":1080}]}"#
        let node = try XCTUnwrap(parse(json).nodes.first)
        XCTAssertEqual(node.name, "洛杉矶 双ISP 207.67.129.219 ①")
        XCTAssertEqual(node.displayName, "洛杉矶 双ISP 207.67.129.219 ①")
    }

    func testSIP008RemarksPercentEncodedNameDecodes() throws {
        let input = """
        {"version":1,"servers":[{"id":"\(id)","remarks":"洛杉矶%20双ISP","server":"one.test","server_port":8388,
        "method":"aes-128-gcm","password":"test"}]}
        """
        let node = try XCTUnwrap(parse(input).nodes.first)
        XCTAssertEqual(node.name, "洛杉矶 双ISP")
        XCTAssertEqual(node.displayName, "洛杉矶 双ISP")
    }

    func testClashNamePercentEncodedNameDecodes() throws {
        let yaml = """
        proxies:
          - {name: "洛杉矶%20双ISP", type: socks5, server: example.test, port: 1080}
        """
        let node = try XCTUnwrap(parse(yaml).nodes.first)
        XCTAssertEqual(node.name, "洛杉矶 双ISP")
        XCTAssertEqual(node.displayName, "洛杉矶 双ISP")
    }

    func testPercentDecodingPreservesIllegalSequencesAndCustomName() throws {
        // 非法 % 序列：节点保留、名称原文保留、不崩溃。
        let json = #"{"outbounds":[{"type":"socks","tag":"坏名%ZZ%20节点","server":"example.test","server_port":1080},{"type":"socks","tag":"尾%2","server":"example.org","server_port":1080}]}"#
        let result = try parse(json)
        XCTAssertEqual(result.nodes.count, 2)
        XCTAssertEqual(result.nodes.map(\.name), ["坏名%ZZ%20节点", "尾%2"])
        XCTAssertEqual(result.nodes.map(\.displayName), ["坏名%ZZ%20节点", "尾%2"])
        // 存量坏名靠 displayName 兜底解码，无需迁移数据。
        var stored = HubNode(name: "洛杉矶%20双ISP%20207.67.129.219%20①", scheme: "socks",
                             host: "example.test", port: 1080, format: .singBox, configuration: "{}")
        XCTAssertEqual(stored.displayName, "洛杉矶 双ISP 207.67.129.219 ①")
        // 用户自设的 customName 不解码。
        stored.customName = "自设%20名"
        XCTAssertEqual(stored.displayName, "自设%20名")
        // URI 路径导入端不二次解码：%2520 在链接层解一轮后字面 %20 入库。
        let uriNode = try XCTUnwrap(parse("trojan://fixture@example.test:443#Literal%2520Name").nodes.first)
        XCTAssertEqual(uriNode.name, "Literal%20Name")
    }

    func testDecodedNameIsWrittenBackToStoredConfigurationAndExports() throws {
        // sing-box：入库 configuration 的 tag 同步回写为解码名，
        // 导出配置与分享链接都只带解码名，分享不出现 %2520。
        let json = #"{"outbounds":[{"type":"socks","tag":"洛杉矶%20双ISP","server":"example.test","server_port":1080}]}"#
        let boxNode = try XCTUnwrap(parse(json).nodes.first)
        XCTAssertTrue(boxNode.configuration.contains("洛杉矶 双ISP"), boxNode.configuration)
        XCTAssertFalse(boxNode.configuration.contains("%20"), boxNode.configuration)
        XCTAssertTrue(boxNode.export.contains("洛杉矶 双ISP"), boxNode.export)
        XCTAssertFalse(boxNode.export.contains("%20"), boxNode.export)
        let boxLink = try XCTUnwrap(HubShareLink.uri(for: boxNode))
        XCTAssertFalse(boxLink.contains("%2520"), boxLink)
        XCTAssertEqual(URLComponents(string: boxLink)?.fragment, "洛杉矶 双ISP")

        // Clash：入库 configuration 的 name 同步回写，导出不再带 %20。
        let yaml = """
        proxies:
          - {name: "洛杉矶%20双ISP", type: socks5, server: example.test, port: 1080}
        """
        let clashNode = try XCTUnwrap(parse(yaml).nodes.first)
        XCTAssertTrue(clashNode.configuration.contains("洛杉矶 双ISP"), clashNode.configuration)
        XCTAssertFalse(clashNode.configuration.contains("%20"), clashNode.configuration)
        XCTAssertTrue(clashNode.export.contains("洛杉矶 双ISP"), clashNode.export)
        XCTAssertFalse(clashNode.export.contains("%20"), clashNode.export)
        let clashLink = try XCTUnwrap(HubShareLink.uri(for: clashNode))
        XCTAssertFalse(clashLink.contains("%2520"), clashLink)
        XCTAssertEqual(URLComponents(string: clashLink)?.fragment, "洛杉矶 双ISP")

        // SIP008：remarks 解码后落进 sing-box 配置的 tag，导出同源。
        let sipInput = """
        {"version":1,"servers":[{"id":"\(id)","remarks":"洛杉矶%20双ISP","server":"one.test","server_port":8388,
        "method":"aes-128-gcm","password":"test"}]}
        """
        let sipNode = try XCTUnwrap(parse(sipInput).nodes.first)
        XCTAssertTrue(sipNode.configuration.contains("洛杉矶 双ISP"), sipNode.configuration)
        XCTAssertFalse(sipNode.configuration.contains("%20"), sipNode.configuration)
        XCTAssertFalse(sipNode.export.contains("%20"), sipNode.export)

        // 存量节点（name 与 configuration 都还是编码名）：导出与
        // 分享由模型 displayName 生成，一样只带解码名、只编码一次。
        let stored = HubNode(name: "洛杉矶%20双ISP", scheme: "socks",
                             host: "example.test", port: 1080, format: .singBox,
                             configuration: #"{"type":"socks","tag":"洛杉矶%20双ISP","server":"example.test","server_port":1080}"#)
        XCTAssertTrue(stored.export.contains("洛杉矶 双ISP"), stored.export)
        XCTAssertFalse(stored.export.contains("%20"), stored.export)
        let storedLink = try XCTUnwrap(HubShareLink.uri(for: stored))
        XCTAssertFalse(storedLink.contains("%2520"), storedLink)
        XCTAssertEqual(URLComponents(string: storedLink)?.fragment, "洛杉矶 双ISP")
    }

    // MARK: - Export (copy link)

    func testShareLinkExport() throws {
        // URI nodes pass through unchanged.
        let uriNode = try XCTUnwrap(try parse(reality).nodes.first)
        XCTAssertEqual(HubShareLink.uri(for: uriNode), reality)
        // Clash records become standard URIs with standard parameter names.
        let yaml = """
        proxies:
          - {name: Exported, type: vless, server: example.test, port: 443, uuid: "\(id)", network: tcp, tls: true, servername: example.org, flow: xtls-rprx-vision, client-fingerprint: chrome, reality-opts: {public-key: "\(key)", short-id: 'aa'}}
        """
        let clashNode = try XCTUnwrap(try parse(yaml).nodes.first)
        let link = try XCTUnwrap(HubShareLink.uri(for: clashNode))
        XCTAssertTrue(link.hasPrefix("vless://\(id)@example.test:443"))
        XCTAssertTrue(link.contains("security=reality"))
        XCTAssertTrue(link.contains("pbk=\(key)"))
        XCTAssertTrue(link.contains("flow=xtls-rprx-vision"))
        XCTAssertTrue(link.hasSuffix("#Exported"))
        XCTAssertEqual(try parse(link).nodes.first?.host, "example.test")
        // sing-box records become standard URIs too.
        let json = """
        {"outbounds":[{"type":"vless","tag":"Boxed","server":"example.test","server_port":443,"uuid":"\(id)","flow":"xtls-rprx-vision","tls":{"enabled":true,"server_name":"example.org","utls":{"enabled":true,"fingerprint":"chrome"},"reality":{"enabled":true,"public_key":"\(key)","short_id":"aa"}}}]}
        """
        let boxNode = try XCTUnwrap(try parse(json).nodes.first)
        let boxLink = try XCTUnwrap(HubShareLink.uri(for: boxNode))
        XCTAssertTrue(boxLink.contains("security=reality"))
        XCTAssertTrue(boxLink.contains("sni=example.org"))
        // The sub:// wrapper round-trips through subscriptionURL.
        let source = URL(string: "https://example.test/sub/fixture-token")!
        XCTAssertEqual(try HubSubscriptionParser.subscriptionURL(HubShareLink.subLink(for: source)).absoluteString,
                       source.absoluteString)
    }

    // MARK: - Preset provenance (R2-04)

    func testPresetIdentityRequiresProvenanceStamp() {
        let seeded = HubPresetSubscription.makeSubscription()
        XCTAssertTrue(seeded.hasPresetProvenance)
        XCTAssertTrue(HubPresetSubscription.isPreset(seeded))

        // Same address, constructed like an import: not the preset.
        var imported = HubSubscription(name: "Imported", source: HubPresetSubscription.source, nodes: [])
        XCTAssertNil(imported.presetProvenance)
        XCTAssertFalse(HubPresetSubscription.isPreset(imported))
        XCTAssertFalse(imported.isPresetFreeSubscription)

        var library = HubLibrary()
        library.subscriptions = [imported]
        XCTAssertTrue(library.presetFreeSubscriptionNodeIDs.isEmpty)
        imported.presetProvenance = true
        library.subscriptions = [imported]
        XCTAssertTrue(library.subscriptions[0].isPresetFreeSubscription)
    }

    func testLegacyLibraryDecodesWithoutStampAndMigrationStampsIt() throws {
        // A library JSON written before the stamp existed has no
        // presetProvenance key; it must still decode, unstamped.
        let legacy = HubSubscription(name: HubPresetSubscription.name,
                                     source: HubPresetSubscription.source, nodes: [])
        let encoded = try JSONEncoder().encode(legacy)
        let json = String(decoding: encoded, as: UTF8.self)
        XCTAssertFalse(json.contains("presetProvenance"))
        let decoded = try JSONDecoder().decode(HubSubscription.self, from: encoded)
        XCTAssertNil(decoded.presetProvenance)
        XCTAssertFalse(HubPresetSubscription.isPreset(decoded))

        var library = HubLibrary()
        library.subscriptions = [decoded]
        XCTAssertTrue(library.stampLegacyPresetProvenance())
        XCTAssertTrue(HubPresetSubscription.isPreset(library.subscriptions[0]))
        // Idempotent: a second pass changes nothing.
        XCTAssertFalse(library.stampLegacyPresetProvenance())
    }
}
