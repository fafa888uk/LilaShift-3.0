// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class QuotaReminderTests: XCTestCase {
    func testPlanUsesProviderQuotaAndLeavesUnknownOrDisabledSubscriptionsOut() throws {
        let url = try XCTUnwrap(URL(string: "https://example.test/nodes"))
        var known = HubSubscription(name: "Known", source: url, nodes: [])
        var unknown = HubSubscription(name: "Unknown", source: url, nodes: [])
        known.quota = HubQuota(header: "upload=450;download=500;total=1000;expire=1800000000")
        unknown.quota = HubQuota(header: "total=1000")
        var disabled = HubSubscription(name: "Disabled", source: url, nodes: [])
        disabled.quota = known.quota
        disabled.enabled = false
        let now = Date(timeIntervalSince1970: 1_799_800_000)
        let notices = HubQuotaReminder.plan(for: [known, unknown, disabled], at: now)
        XCTAssertEqual(notices.map(\.kind), [.lowData, .expiring])
        XCTAssertEqual(notices.last?.date, Date(timeIntervalSince1970: 1_799_913_600))
        XCTAssertTrue(notices.allSatisfy { $0.id.hasPrefix(known.id.uuidString.lowercased()) })
    }

    func testExpiredSubscriptionsDoNotDeliverNewReminders() throws {
        let url = try XCTUnwrap(URL(string: "https://example.test/nodes"))
        var expired = HubSubscription(name: "Expired", source: url, nodes: [])
        expired.quota = HubQuota(header: "upload=1;download=999;total=1000;expire=1800000000")
        XCTAssertTrue(HubQuotaReminder.plan(for: [expired], at: Date(timeIntervalSince1970: 1_800_000_001)).isEmpty)
    }
}
