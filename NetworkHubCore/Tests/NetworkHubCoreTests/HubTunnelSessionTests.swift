// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class HubTunnelSessionTests: XCTestCase {
    private func settings() -> HubTunnelSessionSettings {
        HubTunnelSessionSettings(
            mode: .rules, nodeID: UUID(), dns: .tls, directDNS: .ali, proxyDNS: .quad9,
            automatic: false, candidateIDs: [], ruleSources: "feed=https://example.test/rules.json")
    }

    func testSettingsRoundTripThroughPersistence() {
        let original = settings()
        XCTAssertEqual(HubTunnelSessionSettings.decoded(from: original.encoded()), original)
        XCTAssertNil(HubTunnelSessionSettings.decoded(from: nil))
        XCTAssertNil(HubTunnelSessionSettings.decoded(from: Data("not json".utf8)))
    }

    func testPersistedFormStripsRuleSources() {
        let original = settings()
        let persisted = original.persistedForm
        XCTAssertEqual(persisted.ruleSources, "",
                       "Rule-set source URLs must not persist in UserDefaults")
        var expected = original
        expected.ruleSources = ""
        XCTAssertEqual(persisted, expected, "Persisted form changed other choices")
        XCTAssertEqual(HubTunnelSessionSettings.decoded(from: persisted.encoded()), persisted)
    }

    func testReplacingNodePreservesEveryOtherChoice() {
        let original = settings()
        let replacement = UUID()
        let switched = original.replacingNode(replacement)
        XCTAssertEqual(switched.nodeID, replacement)
        XCTAssertEqual(switched.mode, original.mode)
        XCTAssertEqual(switched.dns, original.dns)
        XCTAssertEqual(switched.directDNS, original.directDNS)
        XCTAssertEqual(switched.proxyDNS, original.proxyDNS)
        XCTAssertEqual(switched.ruleSources, original.ruleSources)
        XCTAssertFalse(switched.automatic)
    }

    func testReplacingCandidatesPreservesAutomaticAndOtherChoices() {
        var original = settings()
        original.automatic = true
        original.candidateIDs = [UUID(), UUID()]
        let candidates = [UUID(), UUID(), UUID()]
        let switched = original.replacingCandidates(candidates)
        XCTAssertEqual(switched.candidateIDs, candidates)
        XCTAssertTrue(switched.automatic)
        XCTAssertEqual(switched.mode, original.mode)
        XCTAssertEqual(switched.dns, original.dns)
        XCTAssertEqual(switched.directDNS, original.directDNS)
        XCTAssertEqual(switched.proxyDNS, original.proxyDNS)
        XCTAssertEqual(switched.ruleSources, original.ruleSources)
    }

    func testGlobalDirectHasNoNodeSwitchAndNeedsNoSelection() {
        var direct = settings()
        direct.mode = .direct
        direct.nodeID = nil
        XCTAssertFalse(direct.allowsNodeSwitch)
        XCTAssertTrue(direct.hasValidSelection)
        XCTAssertTrue(settings().allowsNodeSwitch)
    }

    func testSelectionValidation() {
        var single = settings()
        single.nodeID = nil
        XCTAssertFalse(single.hasValidSelection)
        var automatic = settings()
        automatic.automatic = true
        automatic.candidateIDs = [UUID()]
        XCTAssertFalse(automatic.hasValidSelection)
        let duplicate = UUID()
        automatic.candidateIDs = [duplicate, duplicate]
        XCTAssertFalse(automatic.hasValidSelection)
        automatic.candidateIDs = [UUID(), UUID()]
        XCTAssertTrue(automatic.hasValidSelection)
    }

    func testOperationGateDisconnectInvalidatesInFlightAttempt() {
        var gate = HubOperationGate()
        let attempt = gate.begin()
        XCTAssertTrue(gate.isCurrent(attempt))
        // Disconnect during the attempt: the attempt must abandon.
        gate.invalidate()
        XCTAssertFalse(gate.isCurrent(attempt))
        // A newer attempt supersedes the previous one (duplicate taps).
        let first = gate.begin()
        let second = gate.begin()
        XCTAssertFalse(gate.isCurrent(first))
        XCTAssertTrue(gate.isCurrent(second))
    }
}
