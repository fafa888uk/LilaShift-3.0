// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import GestaltX
import NetworkHubCore

/// VPN keepalive (2026-12-29): the persisted connection intent.
///
/// The defect: "the user wants to stay connected" lived only in
/// the controller's memory, so after the system killed the app, a
/// relaunch that found the tunnel up with on-demand lost could not
/// re-arm it — the arming guard demanded the in-memory generation
/// that died with the process. These tests cover the pure layers:
/// the record's generation discipline, the store's newest-wins
/// merge across backends, and the arming decision matrix. The
/// NetworkExtension side is verified by reading and by the Python
/// wiring tests.
final class HubConnectionIntentTests: XCTestCase {
    private var directory: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("hub-intent-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        suiteName = "hub-intent-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func record(wanted: Bool, generation: String? = nil, now: TimeInterval) {
        HubConnectionIntentStore.record(
            wanted: wanted, profileGeneration: generation,
            directories: [directory], defaults: defaults, now: now)
    }

    private func load() -> HubConnectionIntent? {
        HubConnectionIntentStore.load(directories: [directory], defaults: defaults)
    }

    // MARK: - Set / clear / generation

    func testStatePanelDoesNotExposeASavedNodeOrControlsAsLiveWhileUnreadable() {
        for state in [HubVPNState.unknown, .unreadable] {
            for confirmed in [true, false] {
                XCTAssertEqual(HubVPNConfigurationPanel.resolve(state, busy: true, confirmed: confirmed), .checking)
                XCTAssertEqual(HubVPNConfigurationPanel.resolve(state, busy: false, confirmed: confirmed), .unavailable)
            }
        }
        XCTAssertEqual(HubVPNConfigurationPanel.resolve(.unsupported, busy: false, confirmed: true), .unavailable)
        for state in [HubVPNState.disconnected, .notConfigured, .failed] {
            XCTAssertEqual(HubVPNConfigurationPanel.resolve(state, busy: false, confirmed: true), .edit)
            XCTAssertEqual(HubVPNConfigurationPanel.resolve(state, busy: true, confirmed: false), .checking)
        }
        for state in [HubVPNState.connected, .connecting, .disconnecting, .reasserting] {
            XCTAssertEqual(HubVPNConfigurationPanel.resolve(state, busy: false, confirmed: false), .lastSaved)
            XCTAssertEqual(HubVPNConfigurationPanel.resolve(state, busy: false, confirmed: true), .current)
        }
    }

    func testRestoredChoiceIsProfileScopedAndNeverRetainsRuleSources() throws {
        let node = UUID(), next = UUID()
        let saved = HubTunnelSessionSettings(mode: .rules, nodeID: node, dns: .tls,
                                             directDNS: .dnsPod, proxyDNS: .quad9,
                                             ruleSources: "fixture-private-source")
        let generation = UUID().uuidString
        let data = try XCTUnwrap(HubLastAppliedChoice.encode(saved, generation: generation))
        XCTAssertNil(data.range(of: Data("fixture-private-source".utf8)))
        XCTAssertEqual(HubLastAppliedChoice.restore(data, generation: generation, ruleSources: saved.ruleSources), saved)
        XCTAssertNil(HubLastAppliedChoice.restore(data, generation: UUID().uuidString, ruleSources: ""))
        XCTAssertNil(HubLastAppliedChoice.restore(data, generation: nil, ruleSources: ""))
        XCTAssertNil(HubLastAppliedChoice.restore(Data(count: 4097), generation: generation, ruleSources: ""))
        XCTAssertNil(HubLastAppliedChoice.restore(Data("bad".utf8), generation: generation, ruleSources: ""))
        XCTAssertNil(HubLastAppliedChoice.encode(saved, generation: ""))
        XCTAssertNil(HubLastAppliedChoice.encode(saved, generation: "other/path"))
        XCTAssertNil(HubLastAppliedChoice.encode(HubTunnelSessionSettings(), generation: generation))
        let form = saved.replacingNode(next)
        let active = try XCTUnwrap(HubLastAppliedChoice.restore(data, generation: generation, ruleSources: "fresh"))
        XCTAssertEqual(active.nodeID, node)
        XCTAssertEqual(active.ruleSources, "fresh")
        XCTAssertTrue(HubVPNConfigurationPanel.selectionChanged(active: active, nodeID: form.nodeID, candidates: []))
        XCTAssertFalse(HubVPNConfigurationPanel.selectionChanged(active: active, nodeID: node, candidates: []))
        XCTAssertFalse(HubVPNConfigurationPanel.selectionChanged(active: active, nodeID: nil, candidates: []))
        let other = UUID(), candidates = saved.replacingCandidates([node, next])
        let roundTrip = try XCTUnwrap(HubLastAppliedChoice.encode(candidates, generation: generation))
        XCTAssertEqual(HubLastAppliedChoice.restore(roundTrip, generation: generation, ruleSources: ""), candidates.persistedForm)
        for invalid in [[node, node], [node], [next, node], Array(repeating: next, count: 9)] {
            XCTAssertFalse(HubVPNConfigurationPanel.selectionChanged(active: candidates, nodeID: nil, candidates: invalid))
        }
        XCTAssertTrue(HubVPNConfigurationPanel.selectionChanged(active: candidates, nodeID: nil, candidates: [node, other]))
        XCTAssertFalse(HubVPNConfigurationPanel.selectionChanged(active: .init(mode: .direct), nodeID: next, candidates: []))
    }

    func testTrafficReadingsRequireMonotonicBytesAndACurrentInterval() throws {
        func delta(_ seconds: Double, up: UInt64 = 13, down: UInt64 = 27) -> HubTrafficSample? {
            HubTrafficSample.delta(uploaded: up, downloaded: down, previousUp: 3, previousDown: 7,
                                   seconds: seconds, date: Date(timeIntervalSince1970: 10))
        }
        let sample = try XCTUnwrap(delta(2))
        XCTAssertEqual(sample.uploadPerSecond, 5)
        XCTAssertEqual(sample.downloadPerSecond, 10)
        XCTAssertEqual(delta(2, up: 3, down: 7)?.downloadPerSecond, 0)
        XCTAssertNil(delta(2, up: 2))
        XCTAssertNil(delta(2, down: 6))
        for interval in [-1.0, 0, 0.001, 10, 600, Double.nan, Double.infinity] {
            XCTAssertNil(delta(interval))
        }
        XCTAssertEqual(HubTrafficSample.rate(.nan), "—")
        XCTAssertEqual(HubTrafficSample.rate(-1), "—")
        XCTAssertTrue(HubTrafficSample.rate(128).hasSuffix(" B/s"))
        XCTAssertTrue(HubTrafficSample.rate(1024).hasSuffix(" KB/s"))
        XCTAssertTrue(HubTrafficSample.rate(1_048_576).hasSuffix(" MB/s"))
    }

    func testOnlyVerifiedVPNMeasurementsCanPopulateTheLatencyTile() {
        func reading(_ ms: Double?, address: String? = "192.0.2.10", error: String? = nil) -> Double? {
            HubProxyMeasurement(address: address, milliseconds: ms, error: error, detail: nil).verifiedLatency
        }
        XCTAssertEqual(reading(11.5), 11.5)
        XCTAssertNil(reading(12, address: nil))
        XCTAssertNil(reading(12, address: "  "))
        XCTAssertNil(reading(12, error: "timeout"))
        XCTAssertNil(reading(nil))
        for value in [Double.infinity, .nan, -1, .greatestFiniteMagnitude, Double(Int.max)] {
            XCTAssertNil(reading(value))
        }
    }

    func testWantedRecordCarriesProfileGeneration() {
        record(wanted: true, generation: "gen-1", now: 100)
        let intent = load()
        XCTAssertEqual(intent?.state, .wanted)
        XCTAssertEqual(intent?.profileGeneration, "gen-1")
        XCTAssertEqual(intent?.generation, 1)
    }

    func testStopSupersedesWantedAndDropsProfileGeneration() {
        record(wanted: true, generation: "gen-1", now: 100)
        record(wanted: false, now: 200)
        let intent = load()
        XCTAssertEqual(intent?.state, .stopped)
        XCTAssertNil(intent?.profileGeneration)
        XCTAssertEqual(intent?.generation, 2)
    }

    func testGenerationAdvancesOnEveryWrite() {
        record(wanted: true, generation: "a", now: 1)
        record(wanted: false, now: 2)
        record(wanted: true, generation: "b", now: 3)
        XCTAssertEqual(load()?.generation, 3)
        XCTAssertEqual(load()?.state, .wanted)
        XCTAssertEqual(load()?.profileGeneration, "b")
    }

    func testNewerWriteInOneStoreBeatsOlderInAnother() {
        // Wanted lands in both stores; the stop lands only in
        // defaults (the container write is skipped by passing no
        // directories). The load must still see the stop: newest
        // generation wins across stores, never per-store recency.
        record(wanted: true, generation: "gen-1", now: 100)
        HubConnectionIntentStore.record(
            wanted: false, profileGeneration: nil,
            directories: [], defaults: defaults, now: 200)
        XCTAssertEqual(load()?.state, .stopped)
        XCTAssertEqual(load()?.generation, 2)
    }

    func testCorruptStoreContentIsIgnoredNotFatal() throws {
        try Data("not json".utf8).write(
            to: directory.appendingPathComponent(HubConnectionIntentStore.fileName))
        defaults.set(Data("also not json".utf8), forKey: HubConnectionIntentStore.defaultsKey)
        XCTAssertNil(load())
        // And a subsequent write recovers cleanly from the mess.
        record(wanted: true, generation: "gen-9", now: 300)
        XCTAssertEqual(load()?.state, .wanted)
    }

    func testStoreRoundTripsThroughContainerFile() {
        record(wanted: true, generation: "gen-1", now: 100)
        let file = directory.appendingPathComponent(HubConnectionIntentStore.fileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        // A reader with no defaults mirror (a fresh process that
        // lost UserDefaults sync) still finds the intent.
        let fresh = UserDefaults(suiteName: "hub-intent-fresh-" + UUID().uuidString)!
        let loaded = HubConnectionIntentStore.load(directories: [directory], defaults: fresh)
        XCTAssertEqual(loaded?.state, .wanted)
    }

    // MARK: - Arming decision

    private func intent(_ state: HubConnectionIntent.State?) -> HubConnectionIntent? {
        state.map { HubConnectionIntent(state: $0, generation: 1, profileGeneration: "g", updatedAt: 0) }
    }

    func testArmsOnlyForWantedNetworkHubConnectionThatIsUpAndUnarmed() {
        XCTAssertTrue(HubConnectionIntent.shouldArmOnDemand(
            intent: intent(.wanted), isWizardOrigin: false, tunnelActive: true, onDemandEnabled: false))
    }

    func testNeverArmsForWizardOrigin() {
        XCTAssertFalse(HubConnectionIntent.shouldArmOnDemand(
            intent: intent(.wanted), isWizardOrigin: true, tunnelActive: true, onDemandEnabled: false))
    }

    func testNeverArmsAfterUserStop() {
        XCTAssertFalse(HubConnectionIntent.shouldArmOnDemand(
            intent: intent(.stopped), isWizardOrigin: false, tunnelActive: true, onDemandEnabled: false))
    }

    func testNeverArmsWithoutAnyRecord() {
        // Connections started by builds from before the intent
        // record existed are not silently treated as wanted; the
        // next manual connect writes the record.
        XCTAssertFalse(HubConnectionIntent.shouldArmOnDemand(
            intent: nil, isWizardOrigin: false, tunnelActive: true, onDemandEnabled: false))
    }

    func testNeverArmsWhenTunnelDownOrAlreadyArmed() {
        XCTAssertFalse(HubConnectionIntent.shouldArmOnDemand(
            intent: intent(.wanted), isWizardOrigin: false, tunnelActive: false, onDemandEnabled: false))
        XCTAssertFalse(HubConnectionIntent.shouldArmOnDemand(
            intent: intent(.wanted), isWizardOrigin: false, tunnelActive: true, onDemandEnabled: true))
    }
}
