// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class TunnelRecoveryTests: XCTestCase {
    func testProbeWireFormat() {
        typealias Probe = TunnelRecovery.Probe
        XCTAssertEqual(Probe.decode(#"{"address":"192.0.2.8","milliseconds":2}"#), .healthy)
        XCTAssertEqual(Probe.decode(#"{"error":"no_proxy"}"#), .direct)
        XCTAssertEqual(Probe.decode(#"{"error":"not_running"}"#), .coreFailure)
        XCTAssertEqual(Probe.decode(#"{"error":"http_status"}"#), .lookupFailed)
        XCTAssertEqual(Probe.decode(#"{"error":"bad_response"}"#), .lookupFailed)
        XCTAssertEqual(Probe.decode(#"{"error":"timeout"}"#), .upstreamFailure)
        XCTAssertEqual(Probe.decode(""), .coreFailure)
        XCTAssertEqual(Probe.decode("{}"), .coreFailure)
    }

    func testServiceFailureDoesNotKillConnection() {
        var recovery = TunnelRecovery()
        XCTAssertEqual(recovery.observe(.upstreamFailure, now: 0, demand: false), .retry)
        XCTAssertEqual(recovery.retryAt, 10)
        XCTAssertEqual(recovery.observe(.upstreamFailure, now: 10, demand: false), .retry)
        XCTAssertEqual(recovery.retryAt, 55)
        XCTAssertEqual(recovery.observe(.upstreamFailure, now: 55, demand: true), .reset)
        for now in stride(from: 100, through: 1000, by: 45) {
            XCTAssertEqual(recovery.observe(.upstreamFailure, now: Double(now), demand: true), .retry)
        }
        XCTAssertEqual(recovery.observe(.lookupFailed, now: 1045, demand: true), .recovered)
        XCTAssertNil(recovery.retryAt)
        XCTAssertEqual(recovery.observe(.upstreamFailure, now: 1100, demand: true), .retry)
    }

    func testOnlyRepeatedCoreFailuresEscalateAndRealRepliesClearHistory() {
        var recovery = TunnelRecovery()
        XCTAssertEqual(recovery.observe(.coreFailure, now: 0, demand: true), .retry)
        XCTAssertEqual(recovery.observe(.coreFailure, now: 15, demand: true), .reset)
        recovery.recovered()
        XCTAssertNil(recovery.retryAt)
        XCTAssertEqual(recovery.observe(.coreFailure, now: 30, demand: false), .retry)
        XCTAssertEqual(recovery.observe(.coreFailure, now: 45, demand: false), .reset)
        XCTAssertEqual(recovery.observe(.coreFailure, now: 60, demand: false), .restart)
        XCTAssertEqual(recovery.observe(.coreFailure, now: 75, demand: false), .stop)
        XCTAssertEqual(recovery.observe(.healthy, now: 90, demand: true), .recovered)
        XCTAssertEqual(recovery.observe(.direct, now: 105, demand: false), .recovered)
        XCTAssertNil(recovery.retryAt)
    }

    func testRuleFileEncodingsAndLimit() throws {
        let text = "[Rule]\nDOMAIN-SUFFIX,example.test,DIRECT\nFINAL,PROXY"
        let utf16 = Data([0xff, 0xfe]) + (try XCTUnwrap(text.data(using: .utf16LittleEndian)))
        XCTAssertEqual(try HubRuleConfigImporter.decodeFile(utf16), text)
        XCTAssertEqual(try HubRuleConfigImporter.decodeFile(Data(text.utf8)), text)
        XCTAssertThrowsError(try HubRuleConfigImporter.decodeFile(Data([0xff, 0xfe, 1])))
        XCTAssertThrowsError(try HubRuleConfigImporter.decodeFile(Data([1, 0, 1])))
        XCTAssertThrowsError(try HubRuleConfigImporter.decodeFile(
            Data(repeating: 32, count: HubTunnelTransport.ruleTextByteLimit + 1)))
    }

    func testWireGuardIntegerKeepaliveAndHostPrefix() throws {
        func config(_ interval: Int) throws -> Data {
            let key = Data(repeating: 7, count: 32).base64EncodedString()
            let peer = Data(repeating: 9, count: 32).base64EncodedString()
            let uri = "wireguard://\(key)@example.test:51820?publickey=\(peer)&address=10.0.0.2&keepalive=\(interval)#WG"
            let node = try XCTUnwrap(HubSubscriptionParser.parse(Data(uri.utf8)).nodes.first)
            return try HubTunnelConfiguration.make(mode: .proxy, node: node)
        }
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: config(25)) as? [String: Any])
        let endpoint = try XCTUnwrap((root["endpoints"] as? [[String: Any]])?.first)
        XCTAssertEqual(endpoint["address"] as? [String], ["10.0.0.2/32"])
        let peer = try XCTUnwrap((endpoint["peers"] as? [[String: Any]])?.first)
        XCTAssertEqual(peer["persistent_keepalive_interval"] as? Int, 25)
        XCTAssertThrowsError(try config(65536))
        XCTAssertThrowsError(try config(-1))
    }
}
