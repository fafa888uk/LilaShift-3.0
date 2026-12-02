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

    func testRealityURIRoundTrip() throws {
        let result = try parse(reality)
        let node = try XCTUnwrap(result.nodes.first)
        XCTAssertEqual(node.host, "example.test")
        XCTAssertEqual(node.port, 443)
        XCTAssertEqual(node.scheme, "vless")
        XCTAssertEqual(node.export, reality + "\n")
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

    func testWireGuardIsRejectedAsUnsupported() throws {
        let wireguard = "wireguard://example.test:51820#WireGuard"
        let wg = "wg://example.test:51820#WireGuard"
        for unsupported in [wireguard, wg] {
            XCTAssertThrowsError(try parse(unsupported)) { XCTAssertEqual($0 as? HubError, .unsupportedFormat) }
        }
        let mixed = try parse(reality + "\n" + wireguard + "\n" + wg)
        XCTAssertEqual(mixed.nodes.count, 1)
        XCTAssertEqual(mixed.nodes.first?.scheme, "vless")
        XCTAssertEqual(mixed.rejected, 2)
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

    func testYAMLBlocksAliasesTagsAndDuplicates() {
        for yaml in [
            "proxies: [&anchor {name: X}, *anchor]",
            "proxies: [!command x]",
            "proxies: []\nproxies: []",
            "proxies: [{? [x, y]: z}]",
            "proxies: [{<<: {name: X}}]"
        ] {
            XCTAssertThrowsError(try parse(yaml)) { XCTAssertEqual($0 as? HubError, .unsafeYAML, yaml) }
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
}
