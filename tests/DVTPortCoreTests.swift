// SPDX-License-Identifier: GPL-3.0-only
// Core-engine tests for the DVT port (GestaltX/DVTPort/Core/).
//
// What is covered here (all without hardware, network, or the
// FFI — the session runs against `DVTTransportFake`):
//   • FFI error-code mapping (the verified code table) + the
//     four-state outcome mapping (M16).
//   • Haversine distance + session confirmation decisions.
//   • Secure bytes / pairing code / log redaction.
//   • Keychain device-only store round-trips (isolated test
//     service prefix; cleaned up in tearDown).
//   • Session chain: success, invalid coordinates, service
//     missing, pair-verify failure, stop, keep-alive
//     disconnect + one automatic rebuild, rebuild failure.
//   • Keep-alive failure budget, pairing countdown ticks,
//     loopback probe against a local listener.
//   • The `dvt.*` key contract (every engine-referenced key
//     has the `dvt.` prefix and is unique).
//
// What is NOT covered here (needs a Mac / device / CI):
//   • Any real FFI call (needs IDevice.xcframework).
//   • Real pairing, tunnel, RSD, DVT, or map movement.
//   • The slow path of `withDVTTimeout` (stage budgets are
//     10–30 s; the fast path + error passthrough are tested).
import Darwin
import Foundation
import Network
import XCTest
@testable import GestaltX

// MARK: - Fakes

/// Scriptable transport: records every call, fails where told.
final class DVTTransportFake: DVTTransport, @unchecked Sendable {
    private let lock = NSLock()
    var verifyError: DVTError?
    var tunnelError: DVTError?
    var serviceAvailable = true
    var openError: DVTError?
    var setError: DVTError?
    /// Fails `setLocation` on exactly these call numbers
    /// (1-based, counting every set including the start set).
    /// Empty = never fails.
    var failSetCalls: Set<Int> = []
    var clearError: DVTError?

    private(set) var verifyCount = 0
    private(set) var tunnelCount = 0
    private(set) var serviceCheckCount = 0
    private(set) var openCount = 0
    private(set) var setCount = 0
    private(set) var setCoordinates: [(Double, Double)] = []
    private(set) var clearCount = 0
    private(set) var closeCount = 0
    private(set) var persistCount = 0
    var didRunPairSetup = false

    func verifyPairing() async throws -> DVTPairingVerification {
        lock.withLock { verifyCount += 1 }
        if let verifyError { throw verifyError }
        return DVTPairingVerification(didRunPairSetup: didRunPairSetup, peerDevice: nil)
    }

    func createTunnel() async throws -> UUID {
        lock.withLock { tunnelCount += 1 }
        if let tunnelError { throw tunnelError }
        return UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    }

    func checkDVTServiceAvailable() async throws -> Bool {
        lock.withLock { serviceCheckCount += 1 }
        return serviceAvailable
    }

    func openLocationSimulation() async throws {
        lock.withLock { openCount += 1 }
        if let openError { throw openError }
    }

    func setLocation(latitude: Double, longitude: Double) async throws {
        let call: Int = lock.withLock {
            setCount += 1
            setCoordinates.append((latitude, longitude))
            return setCount
        }
        if let setError { throw setError }
        if failSetCalls.contains(call) {
            throw DVTError.sessionLost
        }
    }

    func clearLocation() async throws {
        lock.withLock { clearCount += 1 }
        if let clearError { throw clearError }
    }

    func close() async {
        lock.withLock { closeCount += 1 }
    }

    func persistPairingFileIfNeeded() async throws {
        lock.withLock { persistCount += 1 }
    }
}

/// Scriptable location provider for confirmation tests.
final class DVTReadingProviderFake: DVTLocationReadingProvider {
    var reading: DVTLocationReading?
    var error: Error?

    func currentReading(timeout: TimeInterval) async throws -> DVTLocationReading {
        if let error { throw error }
        guard let reading else { throw DVTConfirmationError.locationUnavailable }
        return reading
    }
}

/// Recording code delivery for pairing tests.
final class DVTCodeDeliveryFake: DVTPairingCodeDelivery {
    private let lock = NSLock()
    private(set) var delivered: [String] = []
    private(set) var withdrawCount = 0

    func deliver(_ code: DVTPairingCode) async {
        lock.withLock { delivered.append(code.displayString) }
    }

    func withdraw() async {
        lock.withLock { withdrawCount += 1 }
    }
}

// MARK: - Tests

final class DVTPortCoreTests: XCTestCase {
    private var store: DVTPairingStore!

    override func setUp() {
        super.setUp()
        // Isolated Keychain namespace; never touches production.
        store = DVTPairingStore(servicePrefix: "com.huami.gestultx.dvt.test")
        try? store.deleteAll()
    }

    override func tearDown() {
        try? store.deleteAll()
        store = nil
        super.tearDown()
    }

    // MARK: - FFI error mapping (verified code table)

    func testFFIErrorMapping() {
        func mapped(_ code: Int32, _ sub: Int32, _ stage: DVTStage) -> DVTError {
            DVTError.fromFFI(code: code, subCode: sub, message: "Test", stage: stage)
        }
        XCTAssertEqual(mapped(103, 5, .pairVerify), .pairVerifyFailed)
        XCTAssertEqual(mapped(103, 6, .pairVerify), .srpAuthFailed)
        XCTAssertEqual(mapped(103, 3, .pairVerify), .pairingRejected)
        XCTAssertEqual(mapped(103, 1, .pairVerify), .malformedPairingData)
        XCTAssertEqual(mapped(103, 2, .pairVerify), .malformedPairingData)
        XCTAssertEqual(mapped(103, 4, .pairVerify), .malformedPairingData)
        XCTAssertEqual(mapped(103, 7, .pairVerify), .malformedPairingData)
        XCTAssertEqual(mapped(21, 0, .rsdHandshake), .dvtServiceNotFound)
        XCTAssertEqual(mapped(29, 0, .rsdHandshake), .developerDiskImageMissing)
        XCTAssertEqual(mapped(24, 0, .openChannel), .developerModeNotEnabled)
        XCTAssertEqual(mapped(27, 0, .pairingAccept), .userCancelled)
        XCTAssertEqual(mapped(18, 0, .pairVerify), .hostIdentityMismatch)
        XCTAssertEqual(mapped(105, 0, .openChannel), .dvtChannelFailed)
        XCTAssertEqual(mapped(101, 0, .tunnelCreate), .tunnelFailed)
        XCTAssertEqual(mapped(33, 0, .setLocation), .invalidArgument)
        // M5: a vague handshake failure is a version failure,
        // never a pairing failure.
        XCTAssertEqual(mapped(13, 0, .rsdHandshake), .versionHandshakeFailed)
        XCTAssertEqual(mapped(13, 0, .dtxHandshake), .versionHandshakeFailed)
        // The same code elsewhere is not a version failure.
        if case .underlying = mapped(13, 0, .setLocation) { } else {
            XCTFail("UnexpectedResponse at setLocation must map to .underlying")
        }
        // Timeout (FFI code 109) becomes a stage timeout.
        if case let .timedOut(stage, after) = mapped(109, 0, .setLocation) {
            XCTAssertEqual(stage, .setLocation)
            XCTAssertEqual(after, DVTTimeouts.setLocation)
        } else {
            XCTFail("code 109 must map to .timedOut")
        }
        // Socket errors depend on the stage: before the tunnel
        // exists they mean "VPN unreachable", on a live session
        // they mean "session lost" (M12 vs M13).
        XCTAssertEqual(mapped(1, 0, .pairVerify), .vpnUnreachable)
        XCTAssertEqual(mapped(1, 0, .tunnelCreate), .vpnUnreachable)
        XCTAssertEqual(mapped(1, 0, .setLocation), .sessionLost)
        XCTAssertEqual(mapped(22, 0, .pairVerify), .vpnUnreachable)
        // Unknown codes fall through, never guessed.
        if case let .underlying(code, sub, _) = mapped(999, 0, .setLocation) {
            XCTAssertEqual(code, 999)
            XCTAssertEqual(sub, 0)
        } else {
            XCTFail("unknown code must map to .underlying")
        }
    }

    func testFourStateOutcomes() {
        XCTAssertEqual(DVTError.pairVerifyFailed.outcome, .needsRePairing)
        XCTAssertEqual(DVTError.hostIdentityMismatch.outcome, .needsRePairing)
        XCTAssertEqual(DVTError.timedOut(stage: .setLocation, after: 10).outcome, .timedOut)
        XCTAssertEqual(DVTError.vpnUnreachable.outcome, .failed)
        XCTAssertEqual(DVTError.versionHandshakeFailed.outcome, .failed)
        XCTAssertEqual(DVTError.sessionLost.outcome, .failed)
        XCTAssertEqual(DVTError.developerModeNotEnabled.outcome, .failed)
        // Mechanism ownership (M16): VPN, version and pairing
        // failures belong to different mechanisms.
        XCTAssertEqual(DVTError.vpnUnreachable.mechanism, .m12VPNReturnRecheck)
        XCTAssertEqual(DVTError.versionHandshakeFailed.mechanism, .m5HandshakeVersion)
        XCTAssertEqual(DVTError.pairVerifyFailed.mechanism, .m6PairVerify)
        XCTAssertEqual(DVTError.sessionLost.mechanism, .m13KeepAliveRecovery)
        XCTAssertEqual(DVTError.dvtServiceNotFound.mechanism, .m10RSDService)
        XCTAssertEqual(DVTError.tunnelFailed.mechanism, .m9TLSPSKTunnel)
    }

    func testTimeoutHelperFastPathAndPassthrough() async throws {
        let value = try await withDVTTimeout(stage: .setLocation) { "ok" }
        XCTAssertEqual(value, "ok")
        do {
            _ = try await withDVTTimeout(stage: .setLocation) { () throws -> String in
                throw DVTError.sessionLost
            }
            XCTFail("expected sessionLost to pass through")
        } catch let error as DVTError {
            XCTAssertEqual(error, .sessionLost)
        }
    }

    func testTimeoutHelperSlowPathThrowsTimedOut() async {
        // Slow path (Tests #564): the operation never returns,
        // so the timeout must unblock the waiter. A task-group
        // race would hang here forever — the old shape did
        // exactly that in the loopback probe. Uses the shortest
        // stage budget (loopbackProbe, 5 s) to keep the suite
        // fast; the operation task is cancelled when the timer
        // fires, so the 60 s sleep never runs out.
        let start = Date()
        do {
            _ = try await withDVTTimeout(stage: .loopbackProbe) { () -> String in
                try await Task.sleep(nanoseconds: 60_000_000_000)
                return "never"
            }
            XCTFail("expected timedOut to be thrown")
        } catch let error as DVTError {
            XCTAssertEqual(error, .timedOut(stage: .loopbackProbe, after: 5))
        } catch {
            XCTFail("expected DVTError.timedOut, got \(error)")
        }
        XCTAssertLessThan(
            Date().timeIntervalSince(start), 10,
            "timeout must unblock the waiter near the 5 s budget, not hang")
    }

    // MARK: - Haversine + confirmation

    func testHaversineDistance() {
        // Same point: zero.
        XCTAssertEqual(
            DVTSessionConfirmation.haversineMeters(
                fromLatitude: 37.0, fromLongitude: -122.0,
                toLatitude: 37.0, toLongitude: -122.0),
            0, accuracy: 0.001)
        // 0.0009 degrees of latitude ≈ 100 m.
        let hundred = DVTSessionConfirmation.haversineMeters(
            fromLatitude: 37.334606, fromLongitude: -122.009102,
            toLatitude: 37.335506, toLongitude: -122.009102)
        XCTAssertEqual(hundred, 100, accuracy: 2)
        // One degree of longitude at the equator ≈ 111,195 m.
        let degree = DVTSessionConfirmation.haversineMeters(
            fromLatitude: 0, fromLongitude: 0,
            toLatitude: 0, toLongitude: 1)
        XCTAssertEqual(degree, 111_195, accuracy: 50)
    }

    func testConfirmationDecisions() async {
        let provider = DVTReadingProviderFake()
        let lat = 37.334606, lon = -122.009102
        // Matching + simulated → confirmed.
        provider.reading = DVTLocationReading(
            latitude: lat, longitude: lon,
            isSimulatedBySoftware: true, timestamp: Date())
        provider.error = nil
        let confirmed = await DVTSessionConfirmation.confirm(
            requestedLatitude: lat, requestedLongitude: lon, provider: provider)
        XCTAssertEqual(confirmed, .confirmed)
        // Matching but NOT simulated → unconfirmed (real GPS).
        provider.reading = DVTLocationReading(
            latitude: lat, longitude: lon,
            isSimulatedBySoftware: false, timestamp: Date())
        let notSimulated = await DVTSessionConfirmation.confirm(
            requestedLatitude: lat, requestedLongitude: lon, provider: provider)
        XCTAssertEqual(notSimulated, .unconfirmed(.notSimulated))
        // Simulated but far away → coordinate mismatch.
        provider.reading = DVTLocationReading(
            latitude: 37.0, longitude: -122.0,
            isSimulatedBySoftware: true, timestamp: Date())
        let mismatch = await DVTSessionConfirmation.confirm(
            requestedLatitude: lat, requestedLongitude: lon, provider: provider)
        XCTAssertEqual(mismatch, .unconfirmed(.coordinateMismatch))
        // Denied permission → authorizationDenied, not an error.
        provider.reading = nil
        provider.error = DVTConfirmationError.authorizationDenied
        let denied = await DVTSessionConfirmation.confirm(
            requestedLatitude: lat, requestedLongitude: lon, provider: provider)
        XCTAssertEqual(denied, .unconfirmed(.authorizationDenied))
        // Timeout → timedOut.
        provider.error = DVTConfirmationError.timedOut
        let timedOut = await DVTSessionConfirmation.confirm(
            requestedLatitude: lat, requestedLongitude: lon, provider: provider)
        XCTAssertEqual(timedOut, .unconfirmed(.timedOut))
    }

    // MARK: - Secure bytes / pairing code / redaction

    func testSecureBytesWipe() {
        let bytes = DVTSecureBytes([1, 2, 3, 4, 5])
        XCTAssertFalse(bytes.isWiped)
        XCTAssertEqual(bytes.count, 5)
        bytes.wipe()
        XCTAssertTrue(bytes.isWiped)
        bytes.withUnsafeBytes { raw in
            XCTAssertTrue(raw.allSatisfy { $0 == 0 }, "wiped bytes must read as zero")
        }
        bytes.wipe() // idempotent
        XCTAssertTrue(bytes.isWiped)
    }

    func testPairingCode() {
        var code = DVTPairingCode(string: "123456")
        XCTAssertNotNil(code)
        XCTAssertEqual(code?.displayString, "123456")
        XCTAssertEqual(code?.isValid, true)
        XCTAssertNil(DVTPairingCode(string: "12345"))
        XCTAssertNil(DVTPairingCode(string: "12345a"))
        XCTAssertNil(DVTPairingCode(string: "1234567"))
        code?.invalidate()
        XCTAssertEqual(code?.isValid, false)
        XCTAssertEqual(code?.displayString, "")
    }

    func testCodeDeliveryFakeDeliverWithdrawContract() async throws {
        let delivery = DVTCodeDeliveryFake()
        let code = DVTPairingCode(string: "123456")
        XCTAssertNotNil(code)
        await delivery.deliver(code!)
        XCTAssertEqual(delivery.delivered, ["123456"])
        XCTAssertEqual(delivery.withdrawCount, 0)
        await delivery.withdraw()
        XCTAssertEqual(delivery.withdrawCount, 1)
    }

    func testLogRedaction() {
        XCTAssertEqual(DVTLogRedaction.redactedIdentifier("ABCDEF1234567890"), "ABCD…7890")
        XCTAssertEqual(DVTLogRedaction.redactedIdentifier("short"), "<redacted>")
        XCTAssertEqual(DVTLogRedaction.redactedIdentifier(""), "?")
        XCTAssertEqual(DVTLogRedaction.secretLength(581), "581 bytes")
    }

    // MARK: - Pairing store (isolated Keychain namespace)

    func testPairingStoreRoundTrip() throws {
        XCTAssertFalse(try store.hasPairingFile())
        XCTAssertNil(try store.loadPairingFile())
        let bytes = DVTSecureBytes([10, 20, 30, 40])
        try store.savePairingFile(bytes)
        XCTAssertTrue(try store.hasPairingFile())
        let loaded = try store.loadPairingFile()
        XCTAssertNotNil(loaded)
        var copied: [UInt8] = []
        loaded?.withUnsafeBytes { copied = [UInt8]($0) }
        XCTAssertEqual(copied, [10, 20, 30, 40])
        // Overwrite keeps the newest value (M7 order).
        try store.savePairingFile(DVTSecureBytes([9, 9]))
        var copied2: [UInt8] = []
        try store.loadPairingFile()?.withUnsafeBytes { copied2 = [UInt8]($0) }
        XCTAssertEqual(copied2, [9, 9])
        try store.deletePairingFile()
        XCTAssertFalse(try store.hasPairingFile())
    }

    func testPairingStoreAltIRKAndUUID() throws {
        XCTAssertNil(try store.loadHostAltIRK())
        try store.saveHostAltIRK([UInt8](repeating: 7, count: 16))
        XCTAssertEqual(try store.loadHostAltIRK(), [UInt8](repeating: 7, count: 16))
        XCTAssertThrowsError(try store.saveHostAltIRK([1, 2, 3]))
        // The RSD handshake UUID is stable across calls.
        let first = try store.rsdHandshakeUUID()
        let second = try store.rsdHandshakeUUID()
        XCTAssertEqual(first, second)
        // Recording a handshake UUID replaces it.
        let recorded = UUID()
        try store.recordHandshakeUUID(recorded)
        XCTAssertEqual(try store.rsdHandshakeUUID(), recorded)
    }

    func testPairingStorePeerDeviceAndDeleteAll() throws {
        let peer = DVTPairingStore.PeerDevice(
            udid: "udid-1", model: "iPhone18,1",
            name: "At's iPhone", accountID: "account-1")
        try store.savePeerDevice(peer)
        XCTAssertEqual(try store.loadPeerDevice()?.udid, "udid-1")
        try store.savePairingFile(DVTSecureBytes([1]))
        try store.deleteAll()
        XCTAssertNil(try store.loadPairingFile())
        XCTAssertNil(try store.loadPeerDevice())
        XCTAssertNil(try store.loadHostAltIRK())
    }

    // MARK: - Session chain (fake transport)

    private func makeSession(
        transport: DVTTransportFake,
        keepAliveInterval: TimeInterval = 5
    ) -> DVTSession {
        DVTSession(
            transport: transport,
            pairingStore: store,
            confirmationProvider: DVTReadingProviderFake(),
            keepAlive: DVTKeepAlive(
                interval: keepAliveInterval, maxConsecutiveFailures: 2))
    }

    func testSessionStartStop() async throws {
        let transport = DVTTransportFake()
        let session = makeSession(transport: transport)
        let result = try await session.start(latitude: 37.334606, longitude: -122.009102)
        XCTAssertEqual(result.latitude, 37.334606, accuracy: 0.000001)
        XCTAssertEqual(result.confirmation, .pending)
        XCTAssertEqual(transport.verifyCount, 1)
        XCTAssertEqual(transport.tunnelCount, 1)
        XCTAssertEqual(transport.serviceCheckCount, 1)
        XCTAssertEqual(transport.openCount, 1)
        XCTAssertEqual(transport.setCount, 1)
        XCTAssertEqual(transport.setCoordinates.first?.0 ?? 0, 37.334606, accuracy: 0.000001)
        if case .simulating = await session.state { } else {
            XCTFail("expected .simulating after start")
        }
        await session.stop()
        XCTAssertEqual(transport.clearCount, 1)
        XCTAssertEqual(transport.closeCount, 1)
        if case .idle = await session.state { } else {
            XCTFail("expected .idle after stop")
        }
    }

    func testSessionRejectsInvalidCoordinates() async throws {
        let session = makeSession(transport: DVTTransportFake())
        do {
            _ = try await session.start(latitude: 91, longitude: 0)
            XCTFail("latitude 91 must be rejected")
        } catch let error as DVTError {
            XCTAssertEqual(error, .invalidArgument)
        }
        do {
            _ = try await session.start(latitude: 0, longitude: 181)
            XCTFail("longitude 181 must be rejected")
        } catch let error as DVTError {
            XCTAssertEqual(error, .invalidArgument)
        }
    }

    func testSessionServiceMissingFailsAsDVTServiceNotFound() async throws {
        let transport = DVTTransportFake()
        transport.serviceAvailable = false
        let session = makeSession(transport: transport)
        do {
            _ = try await session.start(latitude: 37.0, longitude: -122.0)
            XCTFail("expected dvtServiceNotFound")
        } catch let error as DVTError {
            XCTAssertEqual(error, .dvtServiceNotFound)
            XCTAssertEqual(error.mechanism, .m10RSDService)
            XCTAssertEqual(error.outcome, .failed)
        }
        if case .failed = await session.state { } else {
            XCTFail("expected .failed after service-missing start")
        }
        // The transport was closed after the failure.
        XCTAssertEqual(transport.closeCount, 1)
    }

    func testSessionPairVerifyFailureNeedsRePairing() async throws {
        let transport = DVTTransportFake()
        transport.verifyError = .pairVerifyFailed
        let session = makeSession(transport: transport)
        do {
            _ = try await session.start(latitude: 37.0, longitude: -122.0)
            XCTFail("expected pairVerifyFailed")
        } catch let error as DVTError {
            XCTAssertEqual(error, .pairVerifyFailed)
            XCTAssertEqual(error.outcome, .needsRePairing)
            XCTAssertEqual(error.mechanism, .m6PairVerify)
        }
        // No tunnel was attempted after a verify failure.
        XCTAssertEqual(transport.tunnelCount, 0)
    }

    func testSessionVerifyPairingPassthrough() async throws {
        let transport = DVTTransportFake()
        let session = makeSession(transport: transport)
        let verification = try await session.verifyPairing()
        XCTAssertFalse(verification.didRunPairSetup)
        XCTAssertEqual(transport.verifyCount, 1)
        XCTAssertEqual(transport.persistCount, 1)
    }

    func testSessionDisconnectRebuildsOnce() async throws {
        let transport = DVTTransportFake()
        // Start set is call 1; beat 1 is call 2; beats 3 and 4
        // fail (two consecutive failures → disconnect); the
        // rebuild's set is call 5 and must succeed.
        transport.failSetCalls = [3, 4]
        let session = makeSession(transport: transport, keepAliveInterval: 0.1)
        _ = try await session.start(latitude: 37.0, longitude: -122.0)
        // Wait for: beat failures ×2 → disconnect → rebuild
        // (verify + tunnel + set again), with generous margin.
        let rebuilt = await waitUntil(timeout: 5) {
            await transport.verifyCount >= 2 && transport.setCount >= 5
        }
        XCTAssertTrue(rebuilt, "session should rebuild once after disconnect")
        if case .simulating = await session.state { } else {
            XCTFail("expected .simulating again after rebuild")
        }
        await session.stop()
    }

    func testSessionDisconnectRebuildFailureLandsInFailed() async throws {
        let transport = DVTTransportFake()
        // Every set after the start set fails: beats fail,
        // the disconnect fires, and the rebuild's set fails too.
        transport.failSetCalls = [2, 3, 4, 5, 6, 7, 8, 9, 10]
        let session = makeSession(transport: transport, keepAliveInterval: 0.1)
        _ = try await session.start(latitude: 37.0, longitude: -122.0)
        let failed = await waitUntil(timeout: 5) {
            if case .failed = await session.state { return true }
            return false
        }
        XCTAssertTrue(failed, "session should land in .failed when the rebuild also fails")
        await session.stop()
    }

    // MARK: - Keep-alive + countdown

    func testKeepAliveDisconnectsAfterBudget() async {
        let keepAlive = DVTKeepAlive(interval: 0.05, maxConsecutiveFailures: 2)
        let disconnected = expectation(description: "onDisconnect fires")
        var beatCount = 0
        keepAlive.start(
            beat: {
                beatCount += 1
                throw DVTError.sessionLost
            },
            onDisconnect: { _ in disconnected.fulfill() })
        await fulfillment(of: [disconnected], timeout: 3)
        XCTAssertGreaterThanOrEqual(beatCount, 2)
        keepAlive.stop()
    }

    func testKeepAliveSurvivesSingleFailure() async {
        let keepAlive = DVTKeepAlive(interval: 0.05, maxConsecutiveFailures: 2)
        var beatCount = 0
        var disconnected = false
        keepAlive.start(
            beat: {
                beatCount += 1
                if beatCount == 1 { throw DVTError.sessionLost }
            },
            onDisconnect: { _ in disconnected = true })
        try? await Task.sleep(nanoseconds: 400_000_000)
        keepAlive.stop()
        XCTAssertFalse(disconnected, "one failed beat must not disconnect")
        XCTAssertGreaterThanOrEqual(beatCount, 3)
    }

    func testPairingCountdownTicksAndExpires() async {
        let countdown = DVTCountdown(duration: 2)
        let expired = expectation(description: "countdown expires")
        var ticks: [TimeInterval] = []
        countdown.start(
            onTick: { remaining in ticks.append(remaining) },
            onExpire: { expired.fulfill() })
        await fulfillment(of: [expired], timeout: 5)
        XCTAssertEqual(ticks.first, 2)
        XCTAssertEqual(ticks.last, 0)
        XCTAssertGreaterThanOrEqual(ticks.count, 3)
    }

    // MARK: - Loopback probe (local listener only, no LAN)

    func testLoopbackProbe() async throws {
        // A POSIX socket listener, not NWListener: in the CI
        // simulator NWListener's socket creation fails
        // (`SO_NECP_LISTENUUID`, Tests #564) while the listener
        // still reports `.ready`, so it listens on nothing and
        // the probe can never succeed against it. A BSD socket
        // binds lo0 directly and really listens; the probe
        // under test (NWConnection) still gets a real TCP target.
        // The kernel completes the handshake into the backlog,
        // so no accept loop is needed for the probe to see
        // `.ready`.
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0, "socket() must succeed")
        guard fd >= 0 else { return }
        var openFD = fd
        defer { if openFD >= 0 { close(openFD) } }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        addr.sin_port = 0 // ephemeral port, chosen by the kernel
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(bound, 0, "bind() must succeed")
        guard bound == 0 else { return }
        XCTAssertEqual(listen(fd, 1), 0, "listen() must succeed")
        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &boundLen)
            }
        }
        XCTAssertEqual(named, 0, "getsockname() must succeed")
        guard named == 0 else { return }
        let port = UInt16(bigEndian: boundAddr.sin_port)
        XCTAssertGreaterThan(port, 0, "kernel must assign an ephemeral port")
        let reachable = await DVTLoopbackProbe.probe(
            host: "127.0.0.1", port: port)
        XCTAssertTrue(reachable, "probe must succeed against the local listener")
        close(openFD)
        openFD = -1
        try? await Task.sleep(nanoseconds: 300_000_000)
        let unreachable = await DVTLoopbackProbe.probe(
            host: "127.0.0.1", port: port)
        XCTAssertFalse(unreachable, "probe must fail after the listener stops")
    }

    func testLoopbackProbeTimeoutIsBounded() async {
        // Regression test for Tests #564: the probe must return
        // even when the connection never reaches a terminal
        // state. 10.255.255.1 blackholes the SYN (no route, no
        // refusal), so only the probe's own timer can end the
        // call; with the old task-group shape this test would
        // hang the suite. 2 s timer, generous 5 s bound for a
        // loaded CI runner.
        let start = Date()
        let reachable = await DVTLoopbackProbe.probe(
            host: "10.255.255.1", port: 49152, timeout: 2)
        XCTAssertFalse(reachable, "probe must fail against a blackhole address")
        XCTAssertLessThan(
            Date().timeIntervalSince(start), 5,
            "probe must return near its 2 s timeout, not hang")
    }

    // MARK: - `dvt.*` key contract

    func testAllEngineErrorKeysAreDVTKeys() {
        let errors: [DVTError] = [
            .pairVerifyFailed, .srpAuthFailed, .pairingRejected,
            .malformedPairingData, .hostIdentityMismatch,
            .dvtServiceNotFound, .developerDiskImageMissing,
            .developerModeNotEnabled, .versionHandshakeFailed,
            .tunnelFailed, .vpnUnreachable, .sessionLost,
            .dvtChannelFailed, .userCancelled, .noPairingRecord,
            .timedOut(stage: .setLocation, after: 10),
            .invalidArgument,
            .underlying(code: 0, subCode: 0, message: "x"),
        ]
        var messageKeys: [String] = []
        var recoveryKeys: [String] = []
        for error in errors {
            XCTAssertTrue(error.messageKey.hasPrefix("dvt."),
                          "message key must use the dvt. prefix: \(error.messageKey)")
            XCTAssertTrue(error.recoveryKey.hasPrefix("dvt."),
                          "recovery key must use the dvt. prefix: \(error.recoveryKey)")
            XCTAssertFalse(error.messageKey.contains(" "),
                           "keys must not contain spaces: \(error.messageKey)")
            messageKeys.append(error.messageKey)
            recoveryKeys.append(error.recoveryKey)
        }
        XCTAssertEqual(Set(messageKeys).count, messageKeys.count,
                       "message keys must be unique per error case")
        XCTAssertEqual(Set(recoveryKeys).count, recoveryKeys.count,
                       "recovery keys must be unique per error case")
    }

    // MARK: - Helpers

    /// Polls `condition` until it is true or `timeout` elapses.
    private func waitUntil(
        timeout: TimeInterval,
        condition: @escaping () async -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return await condition()
    }
}
