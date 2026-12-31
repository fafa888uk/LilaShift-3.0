// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class NetworkStateTests: XCTestCase {
    func testPowerSetupSeparatesImportSelectionAndSystemRefreshWithoutStarting() {
        func action(_ state: HubVPNState, nodes: Int = 0, auto: Bool = false,
                    ready: Bool = true, direct: Bool = false, enabled: Bool = true,
                    valid: Bool = false, idle: Bool = true) -> HubVPNState.SetupAction? {
            state.setupAction(idle: idle, networkEnabled: enabled, libraryReady: ready,
                              requiresNode: !direct, automatic: auto, nodeCount: nodes, validSelection: valid)
        }
        XCTAssertEqual(action(.unreadable), .refreshStatus)
        XCTAssertEqual(action(.unknown, ready: false), .refreshStatus)
        XCTAssertNil(action(.unreadable, idle: false))
        XCTAssertEqual(action(.notConfigured), .importNodes)
        XCTAssertEqual(action(.disconnected, nodes: 1, auto: true), .importNodes)
        XCTAssertEqual(action(.failed, nodes: 2, auto: true), .chooseNodes)
        XCTAssertEqual(action(.disconnected, nodes: 1), .chooseNodes)
        XCTAssertNil(action(.disconnected, nodes: 1, valid: true))
        XCTAssertNil(action(.disconnected, enabled: false))
        XCTAssertNil(action(.disconnected, direct: true))
        XCTAssertNil(action(.notConfigured, ready: false))
        for state: HubVPNState in [.unsupported, .connecting, .reasserting, .connected, .disconnecting] {
            XCTAssertNil(action(state))
        }
    }

    func testStartupWaitsThroughTransientSystemDisconnects() {
        var window = HubStartWindow()
        func failed(_ state: HubVPNState.RawStatus, _ t: TimeInterval) -> Bool {
            window.confirmedFailure(rawStatus: state.rawValue, elapsed: t)
        }
        XCTAssertFalse(failed(.invalid, 0))
        XCTAssertFalse(failed(.disconnected, 1.2))
        XCTAssertFalse(failed(.connecting, 2.8))
        XCTAssertFalse(failed(.disconnected, 3.2))
        XCTAssertFalse(failed(.invalid, 3.8))
        XCTAssertFalse(failed(.connected, 4))
        XCTAssertFalse(failed(.disconnected, 5))
        XCTAssertFalse(failed(.reasserting, 6.1))
        XCTAssertFalse(failed(.disconnected, 7.2))
        XCTAssertFalse(window.confirmedFailure(rawStatus: 230, elapsed: 8.4))
        XCTAssertFalse(failed(.disconnected, 9))
        XCTAssertTrue(failed(.invalid, 10))
        XCTAssertFalse(failed(.connected, 10.1))
        XCTAssertFalse(failed(.disconnected, 10.3))
    }

    func testOnDemandUnknownIsDistinctFromAnExplicitOff() {
        for state: HubVPNState in [.unsupported, .unreadable, .unknown] {
            XCTAssertNil(state.confirmedOnDemand(false, unconfirmed: false))
            XCTAssertNil(state.confirmedOnDemand(true, unconfirmed: false))
        }
        XCTAssertNil(HubVPNState.connected.confirmedOnDemand(false, unconfirmed: true))
        XCTAssertEqual(HubVPNState.reasserting.confirmedOnDemand(true, unconfirmed: false), true)
        XCTAssertEqual(HubVPNState.disconnected.confirmedOnDemand(false, unconfirmed: false), false)
        XCTAssertEqual(HubVPNState.notConfigured.confirmedOnDemand(true, unconfirmed: false), false)
    }

    func testVPNStateResolution() {
        // Free/degraded package: unsupported, never "not configured".
        XCTAssertEqual(
            HubVPNState.resolve(extensionEmbedded: false, managerPresent: nil, rawStatus: nil),
            .unsupported)
        XCTAssertEqual(
            HubVPNState.resolve(extensionEmbedded: false, managerPresent: true, rawStatus: 3),
            .unsupported)
        // Unread or unreadable preferences: unknown, not a guess.
        XCTAssertEqual(
            HubVPNState.resolve(extensionEmbedded: true, managerPresent: nil, rawStatus: nil),
            .unreadable)
        XCTAssertEqual(
            HubVPNState.resolve(
                extensionEmbedded: true, loadFailed: true, managerPresent: true, rawStatus: 3),
            .unreadable)
        // Read successfully, nothing saved.
        XCTAssertEqual(
            HubVPNState.resolve(extensionEmbedded: true, managerPresent: false, rawStatus: nil),
            .notConfigured)
        // Every system status maps to its own state.
        let expected: [(Int, HubVPNState)] = [
            (0, .notConfigured), (1, .disconnected), (2, .connecting),
            (3, .connected), (4, .reasserting), (5, .disconnecting)
        ]
        for (raw, state) in expected {
            XCTAssertEqual(
                HubVPNState.resolve(extensionEmbedded: true, managerPresent: true, rawStatus: raw),
                state, "raw status \(raw)")
        }
        // A failed attempt is distinct from a clean disconnect, but
        // never overrides a live or transitioning tunnel.
        XCTAssertEqual(
            HubVPNState.resolve(
                extensionEmbedded: true, managerPresent: true, rawStatus: 1,
                lastAttemptFailed: true),
            .failed)
        XCTAssertEqual(
            HubVPNState.resolve(
                extensionEmbedded: true, managerPresent: true, rawStatus: 3,
                lastAttemptFailed: true),
            .connected)
        // Future system statuses stay unknown.
        XCTAssertEqual(
            HubVPNState.resolve(extensionEmbedded: true, managerPresent: true, rawStatus: 99),
            .unknown)
        XCTAssertEqual(
            HubVPNState.resolve(extensionEmbedded: true, managerPresent: true, rawStatus: nil),
            .unknown)
    }

    func testCheckTrackerProgressAndSuccessTime() {
        var tracker = HubCheckTracker()
        let start = Date(timeIntervalSince1970: 1_000)
        let token = tracker.begin(total: 3, at: start)
        XCTAssertTrue(tracker.isRunning)
        XCTAssertEqual(tracker.progressText, "0 / 3")
        XCTAssertTrue(tracker.advance(token))
        XCTAssertTrue(tracker.advance(token))
        XCTAssertEqual(tracker.progressText, "2 / 3")
        let done = Date(timeIntervalSince1970: 1_010)
        XCTAssertTrue(tracker.finish(token, succeeded: true, at: done))
        XCTAssertFalse(tracker.isRunning)
        XCTAssertEqual(tracker.lastSuccessAt, done)
        XCTAssertFalse(tracker.isStale)
        XCTAssertTrue(tracker.hasResult)
    }

    func testCheckTrackerOldRunCannotOverwriteNewer() {
        var tracker = HubCheckTracker()
        let old = tracker.begin(total: 2)
        let new = tracker.begin(total: 2)
        XCTAssertFalse(tracker.isCurrent(old))
        XCTAssertFalse(tracker.advance(old))
        XCTAssertFalse(tracker.finish(old, succeeded: true))
        XCTAssertTrue(tracker.isRunning)
        XCTAssertNil(tracker.lastSuccessAt)
        XCTAssertTrue(tracker.finish(new, succeeded: true))
        XCTAssertNotNil(tracker.lastSuccessAt)
    }

    func testCheckTrackerNetworkChangeMarksHistoryAndRejectsLateResult() {
        var tracker = HubCheckTracker()
        let first = tracker.begin(total: 1, at: Date(timeIntervalSince1970: 100))
        XCTAssertTrue(tracker.finish(first, succeeded: true, at: Date(timeIntervalSince1970: 110)))
        // A second run starts, then the network changes under it.
        let second = tracker.begin(total: 1, at: Date(timeIntervalSince1970: 200))
        tracker.invalidateForNetworkChange()
        XCTAssertTrue(tracker.isStale, "previous result is historical after a network change")
        XCTAssertFalse(tracker.isRunning)
        XCTAssertFalse(tracker.finish(second, succeeded: true),
                       "late result from the old network must be rejected")
        XCTAssertEqual(tracker.lastSuccessAt, Date(timeIntervalSince1970: 110),
                       "last success stays at the real measurement time")
    }

    func testCheckTrackerFailureKeepsHistoryAndCancelIsClean() {
        var tracker = HubCheckTracker()
        let first = tracker.begin(total: 1, at: Date(timeIntervalSince1970: 100))
        XCTAssertTrue(tracker.finish(first, succeeded: true, at: Date(timeIntervalSince1970: 110)))
        let retry = tracker.begin(total: 1, at: Date(timeIntervalSince1970: 200))
        XCTAssertTrue(tracker.finish(retry, succeeded: false, at: Date(timeIntervalSince1970: 205)))
        XCTAssertTrue(tracker.lastOutcomeFailed)
        XCTAssertTrue(tracker.isStale, "failed retry leaves the old result labelled historical")
        XCTAssertEqual(tracker.lastSuccessAt, Date(timeIntervalSince1970: 110))

        let cancelled = tracker.begin(total: 5)
        tracker.cancel()
        XCTAssertFalse(tracker.isCurrent(cancelled))
        XCTAssertFalse(tracker.isRunning)
        XCTAssertEqual(tracker.lastSuccessAt, Date(timeIntervalSince1970: 110))
    }
}
