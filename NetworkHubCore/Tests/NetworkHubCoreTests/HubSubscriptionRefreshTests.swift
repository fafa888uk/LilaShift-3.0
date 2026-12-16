// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class HubSubscriptionRefreshTests: XCTestCase {
    private func libraryFixture() throws -> (HubLibrary, HubRefreshInput, HubParsedSubscription) {
        let parsed = try HubSubscriptionParser.parse(
            Data("trojan://fixture-password@node.example.test:443#Fixture".utf8))
        let url = try XCTUnwrap(URL(string: "https://feed.example.test/sub"))
        var source = HubSubscription(name: "Fixture", source: url, nodes: parsed.nodes)
        source.validators = HubHTTPValidators(etag: "\"old\"", lastModified: nil)
        source.nodes[0].customName = "Pinned"
        source.nodes[0].samples = [HubProbeSample(milliseconds: 12, failure: nil)]
        source.updated = Date(timeIntervalSince1970: 10)
        source.autoRefreshHours = 1
        var library = HubLibrary()
        library.subscriptions = [source]
        return (library, try XCTUnwrap(HubRefreshInput(source)), parsed)
    }

    func testNotModifiedRetainsNodesAndQuotaWhileUpdatingAttempt() throws {
        let (initial, input, _) = try libraryFixture()
        var library = initial
        library.subscriptions[0].quota = HubQuota(header: "download=9; total=42")
        let date = Date(timeIntervalSince1970: 50)
        let next = HubHTTPValidators(etag: "\"next\"", lastModified: nil)
        library.applyRefresh(input, at: date, response: HubSubscriptionResponse(
            parsed: nil, quota: nil, validators: next))

        let source = try XCTUnwrap(library.subscriptions.first)
        XCTAssertEqual(source.updated, date)
        XCTAssertEqual(source.lastAttempt, date)
        XCTAssertEqual(source.validators, next)
        XCTAssertEqual(source.quota.download, 9)
        XCTAssertEqual(source.nodes[0].id, initial.subscriptions[0].nodes[0].id)
        XCTAssertEqual(source.nodes[0].samples.first?.milliseconds, 12)
        XCTAssertEqual(library.events.map(\.kind), [.refreshed])
    }

    func testDownloadedResponsePreservesLocalNodeMetadata() throws {
        let (initial, input, parsed) = try libraryFixture()
        var library = initial
        library.applyRefresh(input, at: Date(), response: HubSubscriptionResponse(
            parsed: parsed, quota: HubQuota(header: "total=42"), validators: nil))
        let source = try XCTUnwrap(library.subscriptions.first)
        XCTAssertEqual(source.nodes.count, 1)
        XCTAssertEqual(source.nodes[0].customName, "Pinned")
        XCTAssertEqual(source.nodes[0].samples.first?.milliseconds, 12)
        XCTAssertEqual(source.quota.total, 42)
        XCTAssertEqual(library.events.first?.count, 1)
    }

    func testFailureLeavesLastGoodDataAndThrottlesAutomaticRetry() throws {
        let (initial, input, _) = try libraryFixture()
        var library = initial
        let date = Date(timeIntervalSince1970: 50)
        library.applyRefresh(input, at: date, response: nil)
        let source = try XCTUnwrap(library.subscriptions.first)
        XCTAssertEqual(source.updated, initial.subscriptions[0].updated)
        XCTAssertEqual(source.validators, input.validators)
        XCTAssertEqual(source.lastAttempt, date)
        XCTAssertFalse(source.isDue(at: date.addingTimeInterval(60)))
        XCTAssertTrue(source.isDue(at: date.addingTimeInterval(901)))
        XCTAssertEqual(library.events.map(\.kind), [.refreshFailed])
    }

    func testStaleOrDisabledSourceDoesNotAcceptAnOlderResponse() throws {
        let (initial, input, parsed) = try libraryFixture()
        for mutate in [
            { (source: inout HubSubscription) in source.enabled = false },
            { (source: inout HubSubscription) in source.userAgent = "New agent" },
            { (source: inout HubSubscription) in source.validators = nil },
        ] {
            var library = initial
            mutate(&library.subscriptions[0])
            let response = HubSubscriptionResponse(parsed: parsed, quota: nil, validators: nil)
            // Dropped, not thrown: one stale entry must not fail the
            // whole batch or overwrite the newer settings.
            XCTAssertFalse(library.applyRefresh(input, at: Date(), response: response))
            XCTAssertTrue(library.events.isEmpty)
            XCTAssertNil(library.subscriptions[0].lastAttempt)
            XCTAssertEqual(library.subscriptions[0].nodes[0].customName, "Pinned")
        }
    }

    func testStaleEntryDoesNotBlockOtherSubscriptionsInBatch() throws {
        let (initial, input, parsed) = try libraryFixture()
        var library = initial
        let otherURL = try XCTUnwrap(URL(string: "https://other.example.test/sub"))
        let other = HubSubscription(name: "Other", source: otherURL, nodes: [])
        library.subscriptions.append(other)
        let otherInput = try XCTUnwrap(HubRefreshInput(other))
        // First subscription was disabled while its request was in flight.
        library.subscriptions[0].enabled = false
        let response = HubSubscriptionResponse(parsed: parsed, quota: nil, validators: nil)
        XCTAssertFalse(library.applyRefresh(input, at: Date(), response: response))
        XCTAssertTrue(library.applyRefresh(otherInput, at: Date(), response: response))
        XCTAssertEqual(library.subscriptions[1].nodes.count, 1)
        XCTAssertEqual(library.events.map(\.kind), [.refreshed])
    }
}
