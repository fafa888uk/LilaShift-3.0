// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class HubSpeedHealthQuotaTests: XCTestCase {
    private func node(_ url: String, samples: [HubProbeSample]) throws -> HubNode {
        var parsed = try XCTUnwrap(HubSubscriptionParser.parse(Data(url.utf8)).nodes.first)
        parsed.samples = samples
        return parsed
    }

    private func ok(_ milliseconds: Double, at offset: TimeInterval = 0) -> HubProbeSample {
        var sample = HubProbeSample(milliseconds: milliseconds, failure: nil)
        sample.date = Date(timeIntervalSince1970: 1_700_000_000 + offset)
        return sample
    }

    private func failed(_ failure: HubProbeFailure, at offset: TimeInterval = 0) -> HubProbeSample {
        var sample = HubProbeSample(milliseconds: nil, failure: failure)
        sample.date = Date(timeIntervalSince1970: 1_700_000_000 + offset)
        return sample
    }

    func testRecommendationPicksLowestMedianAmongSteadyNodes() throws {
        let jittery = try node("trojan://a@one.example.test:443#Jittery",
                               samples: [ok(5), ok(400, at: 1), ok(390, at: 2)])
        let steady = try node("trojan://b@two.example.test:443#Steady",
                              samples: [ok(60), ok(70, at: 1), ok(65, at: 2)])
        let pick = HubNodeRecommendation.recommend(nodes: [jittery, steady])
        XCTAssertEqual(pick?.node.id, steady.id)
        XCTAssertEqual(pick?.medianMilliseconds, 65)
        XCTAssertEqual(pick?.successRate, 1)
        XCTAssertEqual(pick?.lastTestedAt, Date(timeIntervalSince1970: 1_700_000_002))
    }

    func testRecommendationSkipsMostlyFailingNodeWhileSteadyAlternativeExists() throws {
        let flaky = try node("trojan://a@one.example.test:443#Flaky",
                             samples: [ok(10), failed(.timeout, at: 1), failed(.refused, at: 2), ok(12, at: 3)])
        let steady = try node("trojan://b@two.example.test:443#Steady",
                              samples: [ok(90), ok(95, at: 1)])
        XCTAssertEqual(HubNodeRecommendation.recommend(nodes: [flaky, steady])?.node.id, steady.id)
    }

    func testRecommendationRequiresACurrentSuccessfulSample() throws {
        let stale = try node("trojan://a@one.example.test:443#Stale",
                             samples: [ok(10), failed(.timeout, at: 5)])
        let untested = try node("trojan://b@two.example.test:443#Untested", samples: [])
        XCTAssertNil(HubNodeRecommendation.recommend(nodes: [stale, untested]))
        XCTAssertNil(HubNodeRecommendation.recommend(nodes: []))
    }

    func testStabilityReportsLastTestAndFailure() throws {
        let samples = [ok(30), failed(.unsupportedProtocol, at: 9)]
        let stability = HubStability(samples: samples)
        XCTAssertEqual(stability.lastTestedAt, Date(timeIntervalSince1970: 1_700_000_009))
        XCTAssertEqual(stability.lastFailure, .unsupportedProtocol)
        XCTAssertEqual(stability.successRate, 0.5)
    }

    func testQuotaAlertsFireAtDocumentedThresholds() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let soon = HubQuota(header: "upload=100;download=200;total=1000;expire=1700518400")
        XCTAssertEqual(soon.alerts(at: now), [.expiringSoon(daysRemaining: 6)])
        let exhausted = HubQuota(header: "upload=450;download=450;total=1000;expire=1800000000")
        XCTAssertEqual(exhausted.alerts(at: now), [.dataNearlyExhausted(usedFraction: 0.9)])
        let expired = HubQuota(header: "upload=1;download=1;total=1000;expire=1699999999")
        XCTAssertEqual(expired.alerts(at: now), [.expired])
        let calm = HubQuota(header: "upload=10;download=10;total=1000;expire=1800000000")
        XCTAssertTrue(calm.alerts(at: now).isEmpty)
        XCTAssertFalse(HubQuota(header: nil).hasAnyData)
        XCTAssertNil(HubQuota(header: nil).usedFraction)
    }

    func testQuotaParsesPanelJSONAtTopLevelAndUnderData() {
        let top = HubQuota(jsonData: Data(#"{"upload": 100, "download": 200, "total": 1000, "expire": 1800000000}"#.utf8))
        XCTAssertEqual(top?.used, 300)
        XCTAssertEqual(top?.total, 1000)
        XCTAssertEqual(top?.expiration, Date(timeIntervalSince1970: 1_800_000_000))
        let nested = HubQuota(jsonData: Data(#"{"data": {"traffic_total": "2000", "expired_at": "2027-01-15T00:00:00Z"}}"#.utf8))
        XCTAssertEqual(nested?.total, 2000)
        XCTAssertNotNil(nested?.expiration)
    }

    func testQuotaJSONRejectsOrdinaryNodeListDocuments() {
        let singBox = HubQuota(jsonData: Data(#"{"outbounds": [{"type": "vless", "server": "node.example.test"}]}"#.utf8))
        XCTAssertNil(singBox)
        let empty = HubQuota(jsonData: Data(#"{"upload": 5}"#.utf8))
        XCTAssertNil(empty)
        XCTAssertNil(HubQuota(jsonData: Data("not json".utf8)))
    }
}
