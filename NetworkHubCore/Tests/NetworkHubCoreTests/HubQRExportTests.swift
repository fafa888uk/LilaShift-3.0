// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class HubQRExportTests: XCTestCase {
    private func uriNode(_ configuration: String) -> HubNode {
        HubNode(name: "Fixture", scheme: "vless", host: "example.test", port: 443,
                format: .uri, configuration: configuration)
    }

    func testURINodePayloadIsTheStoredLinkItself() {
        let link = "vless://fixture-uuid@example.test:443?security=tls#Fixture"
        XCTAssertEqual(HubQRExport.payload(for: uriNode(link)), .link(link))
    }

    func testOversizedPayloadIsTooLongWithTheCompleteLinkKept() {
        let link = "vless://fixture-uuid@example.test:443?security=tls#"
            + String(repeating: "a", count: HubQRExport.byteCapacity)
        let payload = HubQRExport.payload(for: uriNode(link))
        guard case let .tooLong(kept, bytes) = payload else {
            return XCTFail("expected .tooLong, got \(payload)")
        }
        XCTAssertEqual(kept, link)
        XCTAssertEqual(bytes, link.utf8.count)
        XCTAssertGreaterThan(bytes, HubQRExport.byteCapacity)
    }

    func testPayloadExactlyAtCapacityStillFits() {
        let link = String(repeating: "a", count: HubQRExport.byteCapacity)
        XCTAssertEqual(HubQRExport.payload(for: uriNode(link)), .link(link))
    }

    func testSubscriptionPayloadIsTheOriginalSource() {
        let url = URL(string: "https://example.test/sub?token=fixture")!
        let subscription = HubSubscription(name: "Fixture", source: url, nodes: [])
        XCTAssertEqual(HubQRExport.payload(for: subscription), .link(url.absoluteString))
        guard case .link = HubQRExport.subPayload(for: subscription) else {
            return XCTFail("sub:// payload should fit")
        }
    }

    func testLocalSubscriptionHasNoQRPayload() {
        let subscription = HubSubscription(name: "Local", source: nil, nodes: [])
        XCTAssertEqual(HubQRExport.payload(for: subscription), .notExpressible)
        XCTAssertEqual(HubQRExport.subPayload(for: subscription), .notExpressible)
    }
}

final class HubDNSLeakCheckTests: XCTestCase {
    private func settings(mode: HubTunnelMode, automatic: Bool = false) -> HubTunnelSessionSettings {
        HubTunnelSessionSettings(mode: mode, nodeID: UUID(), automatic: automatic)
    }

    func testNotConnectedCannotBeJudged() {
        let result = HubDNSLeakCheck.assess(
            state: .disconnected, settings: settings(mode: .rules),
            settingsVerifiedActive: false, egressIPv4: nil, nodeHost: nil)
        XCTAssertEqual(result.verdict, .notConnected)
    }

    func testConnectedRulesModeWithMatchingEgressPasses() {
        let result = HubDNSLeakCheck.assess(
            state: .connected, settings: settings(mode: .rules),
            settingsVerifiedActive: true, egressIPv4: "203.0.113.7", nodeHost: "203.0.113.7")
        XCTAssertEqual(result.verdict, .throughTunnel)
        XCTAssertEqual(result.egressMatchesNode, true)
    }

    func testConnectedWithDomainNodeHostPassesOnConfigurationEvidence() {
        let result = HubDNSLeakCheck.assess(
            state: .connected, settings: settings(mode: .proxy),
            settingsVerifiedActive: true, egressIPv4: "203.0.113.7", nodeHost: "node.example.test")
        XCTAssertEqual(result.verdict, .throughTunnel)
        XCTAssertNil(result.egressMatchesNode)
    }

    func testDirectModeIsLeakByDesign() {
        let result = HubDNSLeakCheck.assess(
            state: .connected, settings: settings(mode: .direct),
            settingsVerifiedActive: true, egressIPv4: "203.0.113.7", nodeHost: nil)
        XCTAssertEqual(result.verdict, .suspectedLeak)
        XCTAssertTrue(result.directModeByDesign)
    }

    func testEgressDifferentFromSingleNodeIsSuspectedLeak() {
        let result = HubDNSLeakCheck.assess(
            state: .connected, settings: settings(mode: .rules),
            settingsVerifiedActive: true, egressIPv4: "198.51.100.9", nodeHost: "203.0.113.7")
        XCTAssertEqual(result.verdict, .suspectedLeak)
        XCTAssertEqual(result.egressMatchesNode, false)
    }

    func testMissingEgressCannotClaimThroughTunnel() {
        let result = HubDNSLeakCheck.assess(
            state: .connected, settings: settings(mode: .rules),
            settingsVerifiedActive: true, egressIPv4: nil, nodeHost: "203.0.113.7")
        XCTAssertEqual(result.verdict, .suspectedLeak)
        XCTAssertFalse(result.egressMeasured)
    }

    func testIPv4LiteralValidation() {
        XCTAssertTrue(HubDNSLeakCheck.isIPv4Literal("203.0.113.7"))
        XCTAssertFalse(HubDNSLeakCheck.isIPv4Literal("203.0.113.256"))
        XCTAssertFalse(HubDNSLeakCheck.isIPv4Literal("node.example.test"))
        XCTAssertFalse(HubDNSLeakCheck.isIPv4Literal("203.0.113"))
    }
}
