// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

/// The bundled factory-default rules (converted from the maintained
/// Shadowrocket split-routing configuration v4; see
/// docs/default-rules-v4-conversion.md) and the bundled China GEOIP
/// snapshot they depend on.
final class DefaultRulesTests: XCTestCase {
    /// The default rule text must be fully consumable by the rule
    /// engine: every line parses, the count matches the generator's
    /// report, and FINAL is the last line.
    func testDefaultRulesParseCompletely() throws {
        let parsed = try HubTunnelCustomRule.parse(HubDefaultRules.rulesText)
        XCTAssertEqual(parsed.count, HubDefaultRules.ruleCount)
        XCTAssertEqual(HubDefaultRules.ruleCount, 1_665)
        XCTAssertTrue(HubDefaultRules.rulesText.hasSuffix("FINAL, PROXY"))
        XCTAssertTrue(HubDefaultRules.rulesText.contains("GEOIP, cn, DIRECT"))
        XCTAssertFalse(HubDefaultRules.rulesText.contains("IP-ASN"))
    }

    /// The Siri / Apple Intelligence coexistence set must survive
    /// conversion: the China Siri gateway goes DIRECT ahead of the
    /// apple.com catch-all (its protection lived in the source
    /// config's [General] section, which is not bundled), or Siri
    /// fails on device while every other app works.
    func testSiriCoexistenceRulesPrecedeCatchAlls() throws {
        let text = HubDefaultRules.rulesText
        let gateway = try XCTUnwrap(text.range(of: "DOMAIN-SUFFIX, guzzoni.apple.com, DIRECT"))
        let catchAll = try XCTUnwrap(text.range(of: "DOMAIN-SUFFIX, apple.com, PROXY"))
        XCTAssertTrue(gateway.lowerBound < catchAll.lowerBound)
        XCTAssertTrue(text.contains("DOMAIN-SUFFIX, issuer.apple.com, PROXY"))
        XCTAssertTrue(text.contains("DOMAIN, mask-h2.icloud.com, PROXY"))
    }

    /// The China GEOIP snapshot ships in the bundle, resolves by the
    /// name the default rules reference, and is a pure CIDR feed.
    func testBundledChinaFeedIsAvailableOffline() throws {
        let feed = try XCTUnwrap(HubBundledRuleFeeds.feed(named: "cn"))
        XCTAssertEqual(feed.name, "cn")
        XCTAssertTrue(feed.supports("GEOIP"))
        XCTAssertNil(HubBundledRuleFeeds.feed(named: "no-such-feed"))
        XCTAssertEqual(
            HubTunnelConfiguration.referencedFeedNames(in: HubDefaultRules.rulesText),
            ["cn"])
    }

    /// End to end: the factory defaults plus an ordinary VLESS node
    /// plus the bundled feed generate a complete tunnel
    /// configuration — the first-launch, no-network path.
    func testDefaultRulesGenerateConfigurationWithPlainNode() throws {
        let uri = "vless://a4f0665f-8f72-4f9b-b278-f61a2e85e567@example.test:443?security=tls&sni=tls.example.test"
        let node = try XCTUnwrap(HubSubscriptionParser.parse(Data(uri.utf8)).nodes.first)
        let feed = try XCTUnwrap(HubBundledRuleFeeds.feed(named: "cn"))
        let data = try HubTunnelConfiguration.make(
            mode: .rules, node: node, customRules: HubDefaultRules.rulesText,
            ruleFeeds: [feed])
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let route = try XCTUnwrap(config["route"] as? [String: Any])
        XCTAssertEqual(route["final"] as? String, "proxy")
        let ruleSets = try XCTUnwrap(route["rule_set"] as? [[String: Any]])
        XCTAssertEqual(ruleSets.first?["tag"] as? String, "cn")
        let rules = try XCTUnwrap(route["rules"] as? [[String: Any]])
        XCTAssertTrue(rules.contains { ($0["rule_set"] as? [String]) == ["cn"] })
    }
}
