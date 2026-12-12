// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class HubNodeProjectionSessionTests: XCTestCase {
    private typealias Session = HubNodeProjectionSession

    func testRapidQueriesAndReturnToSameIdentityAcceptOnlyNewestTicket() throws {
        var session = Session()
        let first = Session.Identity(query: .init(text: "s"), revision: 1)
        let middle = Session.Identity(query: .init(text: "ss"), revision: 1)
        let old = session.begin(first)
        let interim = session.begin(middle)
        let newest = session.begin(first)
        let result = try HubNodeListProjection.build(subscriptions: [], query: first.query)
        XCTAssertFalse(session.finish(.failed, ticket: interim, current: first))
        XCTAssertFalse(session.finish(.ready(result), ticket: old, current: first))
        XCTAssertTrue(session.finish(.ready(result), ticket: newest, current: first))
        guard case .ready = session.phase(for: first) else { return XCTFail("Latest result not visible") }
        guard case .loading = session.phase(for: middle) else { return XCTFail("Another query must not render") }
    }

    func testRevisionChangesRejectUnpublishedAndHidePreviouslyAcceptedResult() {
        var session = Session()
        let old = Session.Identity(query: .init(), revision: 2)
        let updated = Session.Identity(query: .init(), revision: 3)
        let running = session.begin(old)
        XCTAssertFalse(session.finish(.failed, ticket: running, current: updated))
        XCTAssertTrue(session.finish(.failed, ticket: running, current: old))
        guard case .failed = session.phase(for: old) else { return XCTFail("Current failure not visible") }
        guard case .loading = session.phase(for: updated) else { return XCTFail("Old revision still visible") }
    }

    func testDisappearanceInvalidatesEvenNonCooperativeResultAndReentryReloads() throws {
        var session = Session()
        let key = Session.Identity(query: .init(), revision: 2)
        let old = session.begin(key)
        let empty = try HubNodeListProjection.build(subscriptions: [], query: key.query)
        session.invalidate()
        XCTAssertFalse(session.finish(.ready(empty), ticket: old, current: key))
        let returned = session.begin(key)
        XCTAssertFalse(session.finish(.ready(empty), ticket: old, current: key))
        XCTAssertTrue(session.finish(.ready(empty), ticket: returned, current: key))
        guard case let .ready(result) = session.phase(for: key) else { return XCTFail("Reentry did not publish") }
        XCTAssertTrue(result.nodes.isEmpty)
    }

    func testAlreadyCancelledTaskCannotPublishOrProjectEvenAnEmptyLibrary() async {
        let key = Session.Identity(query: .init(), revision: 1)
        let outcome = await Task.detached {
            var session = Session()
            let ticket = session.begin(key)
            withUnsafeCurrentTask { $0?.cancel() }
            let published = session.finish(.failed, ticket: ticket, current: key)
            do {
                _ = try HubNodeListProjection.build(subscriptions: [], query: key.query)
                return (published, false)
            } catch is CancellationError {
                return (published, true)
            } catch {
                return (published, false)
            }
        }.value
        XCTAssertFalse(outcome.0)
        XCTAssertTrue(outcome.1)
    }

    func testDuplicateIDsAndInvalidLatencyDoNotBreakStableResultsOrGroupChoices() throws {
        var first = node(1)
        first.group = "Z"
        first.customName = "same"
        first.samples = [HubProbeSample(milliseconds: .nan, failure: nil)]
        var duplicate = node(2)
        duplicate.id = first.id
        duplicate.group = "Excluded"
        var other = node(3)
        other.group = "A"
        other.customName = "same"
        other.samples = [HubProbeSample(milliseconds: 3, failure: nil)]
        let subscriptions = [HubSubscription(name: "Fixture", source: nil, nodes: [first, duplicate, other])]
        let result = try HubNodeListProjection.build(subscriptions: subscriptions, query: HubNodeQuery(text: "  "))
        XCTAssertEqual(result.nodes.map(\.id), [first.id, other.id], "Duplicate names are not duplicate IDs")
        XCTAssertEqual(result.groups, ["A", "Z"])
        let byLatency = try HubNodeListProjection.build(subscriptions: subscriptions, query: .init(sort: .latency))
        XCTAssertEqual(byLatency.nodes.map(\.id), [other.id, first.id])
        let byProtocol = try HubNodeListProjection.build(subscriptions: subscriptions, query: .init(sort: .protocolName))
        XCTAssertEqual(byProtocol.nodes.map(\.id), [other.id, first.id])
        let reachable = try HubNodeListProjection.build(subscriptions: subscriptions, query: .init(reachableOnly: true))
        XCTAssertEqual(reachable.nodes.map(\.id), [other.id])
        XCTAssertEqual(reachable.groups, ["A", "Z"], "Group choices are not narrowed by search or reachability")
    }

    func testDeterministicProjectionUpToStorageLimit() throws {
        for size in [100, 500, 1_000, 5_000, 10_000, HubLibrary.maxStoredNodes] {
            let nodes = (0..<size).map(node)
            let subscriptions = stride(from: 0, to: size, by: 5_000).map {
                HubSubscription(name: "Fixture \($0)", source: nil, nodes: Array(nodes[$0..<min($0 + 5_000, size)]))
            }
            let start = ProcessInfo.processInfo.systemUptime
            let projected = try HubNodeListProjection.build(subscriptions: subscriptions, query: .init())
            let ordered = ProcessInfo.processInfo.systemUptime
            XCTAssertEqual(projected.nodes.count, size)
            XCTAssertEqual(Set(projected.nodes.map(\.id)).count, size)
            XCTAssertEqual(projected.nodes.first?.id, nodes.first?.id)
            XCTAssertEqual(projected.nodes.last?.id, nodes.last?.id)
            XCTAssertEqual(projected.groups.count, 12)
            let narrowed = try HubNodeListProjection.build(subscriptions: subscriptions, query: .init(group: "Group 0"))
            XCTAssertEqual(narrowed.nodes.count, (size + 11) / 12)
            XCTAssertEqual(narrowed.groups, projected.groups)
            let grouped = ProcessInfo.processInfo.systemUptime
            let match = try HubNodeListProjection.build(
                subscriptions: subscriptions, query: .init(text: "NODE\(size - 1).example.test", sort: .latency))
            XCTAssertEqual(match.nodes.map(\.id), [nodes[size - 1].id])
            XCTAssertEqual(match.groups, projected.groups)
            let searched = ProcessInfo.processInfo.systemUptime
            let sorted = try HubNodeListProjection.build(subscriptions: subscriptions, query: .init(sort: .latency))
            XCTAssertEqual(sorted.nodes.map(\.id), projected.nodes.map(\.id))
            let end = ProcessInfo.processInfo.systemUptime
            print("Hub projection n=\(size) name_ms=\((ordered - start) * 1000) group_ms=\((grouped - ordered) * 1000) search_ms=\((searched - grouped) * 1000) latency_ms=\((end - searched) * 1000)")
        }
    }

    private func node(_ index: Int) -> HubNode {
        let scheme = index.isMultiple(of: 3) ? "ss" : "trojan"
        var node = HubNode(name: "Node \(index)", scheme: scheme, host: "node\(index).example.test", port: 443,
                           format: .uri, configuration: "\(scheme)://fixture@node\(index).example.test:443")
        node.id = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                             UInt8(index >> 8), UInt8(truncatingIfNeeded: index)))
        node.group = "Group \(index % 12)"
        return node
    }
}
