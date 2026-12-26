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
//   • Pairing host (fix14, 5.1.1): preset code delivered
//     before publishing, keep-alive held for the attempt,
//     bounded no-connection timeout, prompt cancel, late
//     success discarded, retry refused while the old accept
//     is in flight, blackhole connection naming the
//     unresponsive phase, notification-denied reporting, the
//     real POSIX listener reachable over TCP, and the
//     advertiser TXT wire format.
//
// What is NOT covered here (needs a Mac / device / CI):
//   • Any real FFI call (needs IDevice.xcframework) — the
//     split `pairable_host_*` path is fake-tested only; the
//     real call chain is compile-verified by CI and
//     device-verified by At.
//   • Real pairing, tunnel, RSD, DVT, or map movement.
//   • The slow path of `withDVTTimeout` (stage budgets are
//     10–30 s; the fast path + error passthrough are tested).
//   • The real `BGTaskScheduler` submission path (the
//     simulator cannot reproduce background-suspension
//     timing); the keep-alive contract is fake-tested.
import Darwin
import Foundation
import Network
import XCTest
import ZIPFoundation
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
    /// Scripted authorization answer (fix14, C).
    var authorizationGranted = true
    private(set) var requestAuthorizationCount = 0

    func requestAuthorization() async -> Bool {
        lock.withLock { requestAuthorizationCount += 1 }
        return authorizationGranted
    }

    func deliver(_ code: DVTPairingCode) async {
        lock.withLock { delivered.append(code.displayString) }
    }

    func withdraw() async {
        lock.withLock { withdrawCount += 1 }
    }
}

/// Scriptable split-API runner (fix14, B/C): records the
/// preset code and scripts the accept without the FFI.
final class DVTPairingHostRunnerFake: DVTPairingHostRunner, @unchecked Sendable {
    enum AcceptBehavior {
        /// Never returns until `completeAccept()` is called.
        case hang
        /// Fires the PIN callback with the preset code after
        /// `delay`, then returns success.
        case succeedFiringPIN(delay: TimeInterval = 0.1)
        /// Fires the PIN callback, then hangs (the handshake
        /// never completes).
        case firePINThenHang
    }

    private let lock = NSLock()
    var behavior: AcceptBehavior = .succeedFiringPIN()
    private(set) var setCodes: [String] = []
    private(set) var acceptCallCount = 0
    private var completion: CheckedContinuation<DVTPairingAcceptResult, Error>?

    var successResult: DVTPairingAcceptResult {
        DVTPairingAcceptResult(
            pairingFileBytes: DVTSecureBytes([7, 7, 7]),
            peer: DVTPairingStore.PeerDevice(
                udid: "udid-test", model: "iPhone18,1",
                name: "Test iPhone", accountID: "account-test"))
    }

    func prepare(
        name: String, model: String, allowsPinlessPairing: Bool
    ) throws -> DVTPairingPreparation {
        DVTPairingPreparation(
            handle: DVTPairingHostHandle(raw: nil),
            serviceID: "test-service",
            txtRecords: ["name": "LilaShift", "identifier": "test-id"],
            hostAltIRK: [UInt8](repeating: 1, count: 16))
    }

    func setSetupCode(handle: DVTPairingHostHandle, code: DVTPairingCode) throws {
        lock.withLock { setCodes.append(code.displayString) }
    }

    func acceptFD(
        handle: DVTPairingHostHandle,
        fd: Int32,
        onPIN: @escaping @Sendable (String) -> Void
    ) async throws -> DVTPairingAcceptResult {
        lock.withLock { acceptCallCount += 1 }
        switch behavior {
        case .hang, .firePINThenHang:
            if case .firePINThenHang = behavior {
                let preset = lock.withLock { setCodes.last }
                if let preset { onPIN(preset) }
            }
            return try await withCheckedThrowingContinuation { continuation in
                lock.withLock { completion = continuation }
            }
        case .succeedFiringPIN(let delay):
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            let preset = lock.withLock { setCodes.last }
            if let preset { onPIN(preset) }
            return successResult
        }
    }

    /// Resumes a hanging accept with the success result (the
    /// late-success path: the waiter may already have left).
    func completeAccept() {
        let continuation = lock.withLock {
            let stored = completion
            completion = nil
            return stored
        }
        continuation?.resume(returning: successResult)
    }
}

/// Scriptable pairing listener (fix14, B): the test drives
/// the device side by calling `simulateConnection()`.
final class DVTPairingListenerFake: DVTPairingListenerProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: CheckedContinuation<DVTPairingConnection, Error>?
    private var closedFlag = false
    private(set) var bindCount = 0
    private(set) var acceptNextCount = 0
    private(set) var closeCount = 0
    var port: UInt16 = 49999

    func bindAndListen() throws -> UInt16 {
        lock.withLock { bindCount += 1 }
        return port
    }

    func acceptNext() async throws -> DVTPairingConnection {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                acceptNextCount += 1
                if closedFlag {
                    continuation.resume(throwing: DVTPairingListenerError.closed)
                    return
                }
                waiting = continuation
            }
        }
    }

    /// Simulates the device connecting (D2). The fd is -1: no
    /// real socket exists, and the host closes its copy after
    /// the accept returns — `close(-1)` is a harmless EBADF.
    func simulateConnection(peer: String = "127.0.0.1:54321") {
        let waiter = lock.withLock {
            let stored = waiting
            waiting = nil
            return stored
        }
        waiter?.resume(returning: DVTPairingConnection(fd: -1, peerDescription: peer))
    }

    func close() {
        let waiter = lock.withLock {
            closeCount += 1
            closedFlag = true
            let stored = waiting
            waiting = nil
            return stored
        }
        waiter?.resume(throwing: DVTPairingListenerError.closed)
    }

    /// Clears the closed flag so the same fake can serve a
    /// second attempt (the retry test reuses the host, whose
    /// factory returns this instance).
    func reset() {
        lock.withLock { closedFlag = false }
    }
}

/// Scriptable pairing advertiser (fix14, B).
final class DVTPairingAdvertiserFake: DVTPairingAdvertiserProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var publishedServiceID: String?
    private(set) var publishedPort: Int?
    private(set) var stopCount = 0
    /// When set, `publish` reports failure instead of success.
    var publishError: Error?
    var holdsPublication = false
    var didStartPublication: Bool { lock.withLock { publishedPort != nil } }

    func publish(
        serviceID: String,
        txtRecords: [String: String],
        port: Int,
        onPublished: @escaping @Sendable () -> Void,
        onFailure: @escaping @Sendable (Error) -> Void
    ) {
        lock.withLock {
            publishedServiceID = serviceID
            publishedPort = port
        }
        guard !holdsPublication else { return }
        if let publishError { onFailure(publishError) } else { onPublished() }
    }

    func stop() {
        lock.withLock { stopCount += 1 }
    }
}

/// Exercises the real NetServiceDelegate adapter without sending network traffic.
private final class DVTPairingNetServiceSpy: NetService, @unchecked Sendable {
    var nextError: [String: NSNumber]?
    var txt: Data?
    var scheduleCount = 0
    var removeCount = 0
    var stopCount = 0

    override func setTXTRecord(_ recordData: Data?) -> Bool {
        txt = recordData
        return true
    }

    override func schedule(in runLoop: RunLoop, forMode mode: RunLoop.Mode) {
        XCTAssertTrue(Thread.isMainThread)
        XCTAssertEqual(runLoop, .main)
        XCTAssertEqual(mode, .common)
        scheduleCount += 1
    }

    override func remove(from runLoop: RunLoop, forMode mode: RunLoop.Mode) {
        XCTAssertTrue(Thread.isMainThread)
        XCTAssertEqual(runLoop, .main)
        XCTAssertEqual(mode, .common)
        removeCount += 1
    }

    override func publish() {
        XCTAssertTrue(Thread.isMainThread)
        if let nextError {
            delegate?.netService?(self, didNotPublish: nextError)
        } else {
            delegate?.netServiceDidPublish?(self)
            delegate?.netServiceDidPublish?(self) // Only the first callback counts.
        }
    }

    override func stop() {
        XCTAssertTrue(Thread.isMainThread)
        stopCount += 1
    }
}

/// Scriptable pairing keep-alive (fix14, A).
final class DVTPairingKeepAliveFake: DVTPairingKeepAliveProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var beginGenerations: [Int] = []
    private(set) var endGenerations: [Int] = []
    /// Scripted submit result (false = BG submit failed,
    /// bridge only).
    var beginResult = true
    private var activeFlag = false

    var isActive: Bool { lock.withLock { activeFlag } }

    func begin(generation: Int) -> Bool {
        lock.withLock {
            beginGenerations.append(generation)
            activeFlag = beginResult
        }
        return beginResult
    }

    func end(generation: Int) {
        lock.withLock {
            endGenerations.append(generation)
            activeFlag = false
        }
    }

    /// Simulates the BG task expiring while the attempt runs.
    func simulateExpiration() {
        lock.withLock { activeFlag = false }
    }
}

/// Thread-safe collector for `DVTPairingEvent`s (the events
/// arrive on the main actor; the test reads them from its own
/// executor, so the collection is lock-guarded).
final class DVTPairingEventCollector: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var events: [DVTPairingEvent] = []

    func record(_ event: DVTPairingEvent) {
        lock.withLock { events.append(event) }
    }

    var phases: [DVTPairingPhase] {
        lock.withLock {
            events.compactMap {
                if case .phase(let phase) = $0 { return phase }
                return nil
            }
        }
    }

    var pins: [String] {
        lock.withLock {
            events.compactMap {
                if case .pin(let code) = $0 { return code.displayString }
                return nil
            }
        }
    }

    var authorizationOutcomes: [Bool] {
        lock.withLock {
            events.compactMap {
                if case .notificationAuthorization(let granted) = $0 { return granted }
                return nil
            }
        }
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
        // The pairing diagnostics are a shared ring buffer;
        // each test starts from an empty log.
        DVTPairingDiagnostics.shared.clear()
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
        // fix14 (5.1.1): a retry refused while the old accept
        // is in flight is a pair-setup (M7) failure, not a
        // timeout or a cancel.
        XCTAssertEqual(DVTError.pairingRetryBlocked.mechanism, .m7PairSetup)
        XCTAssertEqual(DVTError.pairingRetryBlocked.outcome, .failed)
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

    func testCachedLocationCannotReconfirmAResumedSession() async {
        let provider = DVTReadingProviderFake()
        provider.reading = DVTLocationReading(latitude: 37, longitude: -122, isSimulatedBySoftware: true,
                                             timestamp: Date(timeIntervalSinceNow: -60))
        let outcome = await DVTSessionConfirmation.confirm(requestedLatitude: 37, requestedLongitude: -122,
                                                             provider: provider)
        XCTAssertEqual(outcome, .unconfirmed(.locationUnavailable))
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

    func testHeartbeatTracksAcceptedMovementAndStopClears() async throws {
        let transport = DVTTransportFake()
        let session = makeSession(transport: transport, keepAliveInterval: 0.1)
        _ = try await session.start(latitude: 30, longitude: 105)
        try await session.move(latitude: 31, longitude: 106)
        let repeated = await waitUntil(timeout: 3) { await transport.setCount >= 4 }
        XCTAssertTrue(repeated)
        let failure = await session.stop()
        XCTAssertNil(failure)
        XCTAssertEqual(transport.openCount, 1)
        XCTAssertEqual(transport.clearCount, 1)
        let accepted = transport.setCoordinates.drop(while: { $0.0 != 31 })
        XCTAssertGreaterThanOrEqual(accepted.count, 2)
        XCTAssertTrue(accepted.allSatisfy { $0.0 == 31 && $0.1 == 106 })
        do {
            try await session.move(latitude: 40, longitude: 115)
            XCTFail("A stopped session must reject movement")
        } catch {}
    }

    func testRejectedMoveDoesNotAdvanceKeepAlive() async throws {
        let transport = DVTTransportFake()
        transport.failSetCalls = [2]
        let session = makeSession(transport: transport, keepAliveInterval: 0.2)
        _ = try await session.start(latitude: 30, longitude: 105)
        do {
            try await session.move(latitude: 31, longitude: 106)
            XCTFail("Transport failure must propagate")
        } catch {}
        let repeated = await waitUntil(timeout: 3) { await transport.setCount >= 3 }
        XCTAssertTrue(repeated)
        await session.stop()
        XCTAssertEqual(transport.setCoordinates.last?.0, 30)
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

    // MARK: - Pairing-port discovery fallback

    /// Fake discoverer: returns a fixed candidate list, no mDNS.
    private struct FakePairingPortDiscoverer: DVTPairingPortDiscovering {
        let ports: [UInt16]
        func discoverCandidatePorts(timeout: TimeInterval) async -> [UInt16] { ports }
    }

    func testPairingPortCandidatesNormalization() {
        // Invalid values dropped, duplicates removed, the
        // default port excluded, order preserved.
        let normalized = DVTPairingPortCandidates.normalized(
            [-1, 0, 49152, 49153, 49153, 70000, 49154],
            excluding: DVTLoopbackEndpoint.port)
        XCTAssertEqual(normalized, [49153, 49154])
        XCTAssertEqual(
            DVTPairingPortCandidates.normalized([], excluding: 49152), [])
    }

    func testLoopbackEndpointDiscoveredPortOverride() {
        DVTLoopbackEndpoint.resetDiscoveredPort()
        defer { DVTLoopbackEndpoint.resetDiscoveredPort() }
        XCTAssertEqual(
            DVTLoopbackEndpoint.effectivePort, DVTLoopbackEndpoint.port)
        // Recording the default port itself is a no-op.
        DVTLoopbackEndpoint.noteDiscoveredPort(DVTLoopbackEndpoint.port)
        XCTAssertEqual(
            DVTLoopbackEndpoint.effectivePort, DVTLoopbackEndpoint.port)
        DVTLoopbackEndpoint.noteDiscoveredPort(49160)
        XCTAssertEqual(DVTLoopbackEndpoint.effectivePort, 49160)
        DVTLoopbackEndpoint.resetDiscoveredPort()
        XCTAssertEqual(
            DVTLoopbackEndpoint.effectivePort, DVTLoopbackEndpoint.port)
    }

    func testProbeDiscoveredEndpointSelectsAnsweringPort() async {
        DVTLoopbackEndpoint.resetDiscoveredPort()
        defer { DVTLoopbackEndpoint.resetDiscoveredPort() }
        let discoverer = FakePairingPortDiscoverer(ports: [49153, 49154])
        let found = await DVTVPNProbe.probeDiscoveredEndpoint(
            discoverer: discoverer,
            probe: { port in port == 49154 })
        XCTAssertEqual(found, 49154)
        // The validated port becomes the endpoint's effective
        // port, so pair-verify / tunnel create dial it too.
        XCTAssertEqual(DVTLoopbackEndpoint.effectivePort, 49154)
    }

    func testProbeDiscoveredEndpointReturnsNilWhenNothingAnswers() async {
        DVTLoopbackEndpoint.resetDiscoveredPort()
        defer { DVTLoopbackEndpoint.resetDiscoveredPort() }
        let discoverer = FakePairingPortDiscoverer(ports: [49153])
        let found = await DVTVPNProbe.probeDiscoveredEndpoint(
            discoverer: discoverer,
            probe: { _ in false })
        XCTAssertNil(found)
        XCTAssertEqual(
            DVTLoopbackEndpoint.effectivePort, DVTLoopbackEndpoint.port)
        let empty = await DVTVPNProbe.probeDiscoveredEndpoint(
            discoverer: FakePairingPortDiscoverer(ports: []),
            probe: { _ in true })
        XCTAssertNil(empty, "no candidates must mean no fallback hit")
    }

    func testProbeDiscoveredEndpointAgainstRealListener() async throws {
        // End-to-end with the real probe: a POSIX listener on
        // an ephemeral port stands in for a listener that
        // started on a non-default port; the fake discoverer
        // "advertises" that port.
        DVTLoopbackEndpoint.resetDiscoveredPort()
        defer { DVTLoopbackEndpoint.resetDiscoveredPort() }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        addr.sin_port = 0
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(bound, 0)
        guard bound == 0 else { return }
        XCTAssertEqual(listen(fd, 1), 0)
        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &boundLen)
            }
        }
        XCTAssertEqual(named, 0)
        guard named == 0 else { return }
        let port = UInt16(bigEndian: boundAddr.sin_port)
        XCTAssertGreaterThan(port, 0)
        let found = await DVTVPNProbe.probeDiscoveredEndpoint(
            discoverer: FakePairingPortDiscoverer(ports: [port]),
            probe: { candidate in
                await DVTLoopbackProbe.probe(
                    host: "127.0.0.1", port: candidate, timeout: 2)
            })
        XCTAssertEqual(found, port)
        XCTAssertEqual(DVTLoopbackEndpoint.effectivePort, port)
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
            .invalidArgument, .pairingRetryBlocked,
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

    /// Stage 7 (§8.4): the "recovering" phase is a busy phase
    /// with its own `dvt.status.*` key — a rebuild after a
    /// disconnect must never read as a fresh start, and a fresh
    /// start must never be stuck showing "recovering" (the view
    /// model clears the flag on start/stop/terminal states).
    @MainActor
    func testRecoveringPhaseIsBusyAndHasStatusKey() {
        XCTAssertEqual(DVTStrings.Status.recovering, "dvt.status.recovering")
        XCTAssertTrue(DVTLocationViewModel.SessionPhase.recovering.isBusy)
        XCTAssertFalse(DVTLocationViewModel.SessionPhase.recovering.isLive)
        XCTAssertNotEqual(
            DVTLocationViewModel.SessionPhase.recovering,
            DVTLocationViewModel.SessionPhase.verifying)
    }

    // MARK: - Pairing host (fix14, 5.1.1)

    /// A pairing host wired to scriptable fakes, with short
    /// budgets so the timeout/cancel paths run in seconds.
    private func makePairingHost(
        runner: DVTPairingHostRunnerFake,
        listener: DVTPairingListenerFake,
        advertiser: DVTPairingAdvertiserFake,
        keepAlive: DVTPairingKeepAliveFake,
        delivery: DVTCodeDeliveryFake,
        countdown: TimeInterval = 2,
        backstopGrace: TimeInterval = 1,
        silence: TimeInterval = 1,
        publish: TimeInterval = 10
    ) -> DVTPairableHost {
        DVTPairableHost(
            pairingStore: store,
            codeDelivery: delivery,
            runner: runner,
            listenerFactory: { listener },
            advertiserFactory: { advertiser },
            keepAlive: keepAlive,
            diagnostics: DVTPairingDiagnostics.shared,
            configuration: DVTPairingAttemptConfiguration(
                countdown: countdown, backstopGrace: backstopGrace,
                handshakeSilenceThreshold: silence, publishTimeout: publish))
    }

    private func diagnosticKinds() -> [DVTPairingDiagnosticKind] {
        DVTPairingDiagnostics.shared.entries.map { $0.kind }
    }

    func testPairingPresetCodeDeliveredBeforePublish() async throws {
        // (a) The preset code is set on the handle, shown, and
        // delivered — all before anything is published, so the
        // user holds it before leaving the app.
        let delivery = DVTCodeDeliveryFake()
        let runner = DVTPairingHostRunnerFake()
        let listener = DVTPairingListenerFake()
        let advertiser = DVTPairingAdvertiserFake()
        let keepAlive = DVTPairingKeepAliveFake()
        let host = makePairingHost(
            runner: runner, listener: listener, advertiser: advertiser,
            keepAlive: keepAlive, delivery: delivery)
        let collector = DVTPairingEventCollector()
        let attempt = Task {
            try await host.startPairing { event in collector.record(event) }
        }
        // Reaching the accept wait means deliver + bind +
        // publish already happened; the code was in the user's
        // hands before the device could even connect.
        let waiting = await waitUntil(timeout: 5) { listener.acceptNextCount >= 1 }
        XCTAssertTrue(waiting, "host must reach the accept wait")
        XCTAssertEqual(runner.setCodes.count, 1, "exactly one preset code must be set")
        let preset = runner.setCodes.first ?? ""
        XCTAssertEqual(preset.count, 6)
        XCTAssertTrue(preset.allSatisfy { $0.isNumber })
        XCTAssertEqual(delivery.delivered.first, preset)
        XCTAssertEqual(collector.pins.first, preset)
        XCTAssertEqual(listener.bindCount, 1)
        XCTAssertEqual(advertiser.publishedServiceID, "test-service")
        XCTAssertEqual(advertiser.publishedPort, 49999)
        listener.simulateConnection()
        let device = try await attempt.value
        XCTAssertEqual(device.udid, "udid-test")
        XCTAssertEqual(device.model, "iPhone18,1")
        XCTAssertEqual(device.name, "Test iPhone")
        XCTAssertEqual(device.accountID, "account-test")
        // The callback code is the same preset code (a second
        // .pin event + delivery, on a detached MainActor hop).
        let secondDelivery = await waitUntil(timeout: 3) { delivery.delivered.count >= 2 }
        XCTAssertTrue(secondDelivery, "callback code must be delivered too")
        XCTAssertTrue(delivery.delivered.allSatisfy { $0 == preset })
        XCTAssertTrue(collector.pins.allSatisfy { $0 == preset })
        // Keep-alive held for the whole attempt.
        XCTAssertEqual(keepAlive.beginGenerations, [1])
        XCTAssertEqual(keepAlive.endGenerations, [1])
        XCTAssertFalse(keepAlive.isActive)
        // The publication is withdrawn when the attempt ends.
        XCTAssertEqual(advertiser.stopCount, 1)
        // Diagnostics: the code is set before the bind, the
        // bind before the publish; the PIN callback fired.
        let kinds = diagnosticKinds()
        XCTAssertTrue(kinds.contains(.attemptStarted))
        XCTAssertTrue(kinds.contains(.backgroundTaskSubmitted))
        XCTAssertTrue(kinds.contains(.presetCodeSet))
        XCTAssertTrue(kinds.contains(.bindSucceeded))
        XCTAssertTrue(kinds.contains(.servicePublished))
        XCTAssertTrue(kinds.contains(.connectionAccepted))
        XCTAssertTrue(kinds.contains(.pinCallbackFired))
        XCTAssertTrue(kinds.contains(.acceptReturned))
        let presetIndex = kinds.firstIndex(of: .presetCodeSet)
        let bindIndex = kinds.firstIndex(of: .bindSucceeded)
        let publishIndex = kinds.firstIndex(of: .servicePublished)
        XCTAssertNotNil(presetIndex)
        XCTAssertNotNil(bindIndex)
        XCTAssertNotNil(publishIndex)
        if let presetIndex, let bindIndex, let publishIndex {
            XCTAssertLessThan(presetIndex, bindIndex)
            XCTAssertLessThan(bindIndex, publishIndex)
        }
        // No diagnostic entry contains the code value.
        let export = DVTPairingDiagnostics.shared.exportText()
        XCTAssertFalse(export.contains(preset), "no diagnostic entry may contain the code")
        // The pairing file was persisted.
        XCTAssertTrue(try store.hasPairingFile())
        XCTAssertEqual(try store.loadPeerDevice()?.udid, "udid-test")
    }

    func testPairingNoConnectionTimeoutIsBounded() async {
        // (b) No device ever connects: the attempt throws
        // .timedOut near the 2 s countdown (not the 3 s
        // backstop), names the stage, and releases everything.
        let delivery = DVTCodeDeliveryFake()
        let runner = DVTPairingHostRunnerFake()
        let listener = DVTPairingListenerFake()
        let advertiser = DVTPairingAdvertiserFake()
        let keepAlive = DVTPairingKeepAliveFake()
        let host = makePairingHost(
            runner: runner, listener: listener, advertiser: advertiser,
            keepAlive: keepAlive, delivery: delivery)
        let collector = DVTPairingEventCollector()
        let start = Date()
        do {
            _ = try await host.startPairing { event in collector.record(event) }
            XCTFail("expected timedOut")
        } catch let error as DVTError {
            XCTAssertEqual(error, .timedOut(stage: .pairingAccept, after: 2))
        } catch {
            XCTFail("expected DVTError.timedOut, got \(error)")
        }
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertGreaterThanOrEqual(
            elapsed, 1.9, "must wait out the countdown before timing out")
        XCTAssertLessThan(
            elapsed, 5, "timeout must be bounded near the countdown, not hang")
        XCTAssertTrue(collector.phases.contains(.timedOut(.noConnection)))
        XCTAssertEqual(keepAlive.endGenerations, [1])
        XCTAssertFalse(keepAlive.isActive)
        XCTAssertEqual(listener.closeCount, 1)
        XCTAssertEqual(advertiser.stopCount, 1)
        XCTAssertEqual(runner.acceptCallCount, 0, "no connection, no accept")
        XCTAssertFalse(try store.hasPairingFile())
        let kinds = diagnosticKinds()
        XCTAssertTrue(kinds.contains(.bindSucceeded))
        XCTAssertTrue(kinds.contains(.servicePublished))
        XCTAssertTrue(kinds.contains(.acceptReturned))
        XCTAssertFalse(kinds.contains(.connectionAccepted))
    }

    func testPairingCancelIsBounded() async {
        // (c) Cancel while waiting returns promptly — it must
        // not wait out the 30 s countdown.
        let delivery = DVTCodeDeliveryFake()
        let runner = DVTPairingHostRunnerFake()
        let listener = DVTPairingListenerFake()
        let advertiser = DVTPairingAdvertiserFake()
        let keepAlive = DVTPairingKeepAliveFake()
        let host = makePairingHost(
            runner: runner, listener: listener, advertiser: advertiser,
            keepAlive: keepAlive, delivery: delivery, countdown: 30)
        let attempt = Task {
            try await host.startPairing { _ in }
        }
        let waiting = await waitUntil(timeout: 5) { listener.acceptNextCount >= 1 }
        XCTAssertTrue(waiting, "host must reach the accept wait")
        let start = Date()
        host.cancel()
        do {
            _ = try await attempt.value
            XCTFail("expected userCancelled")
        } catch let error as DVTError {
            XCTAssertEqual(error, .userCancelled)
        } catch {
            XCTFail("expected DVTError.userCancelled, got \(error)")
        }
        XCTAssertLessThan(
            Date().timeIntervalSince(start), 3,
            "cancel must return promptly, not wait for the countdown")
        XCTAssertEqual(listener.closeCount, 1)
        XCTAssertEqual(keepAlive.endGenerations, [1])
        XCTAssertFalse(keepAlive.isActive)
        XCTAssertFalse(try store.hasPairingFile())
        XCTAssertTrue(diagnosticKinds().contains(.attemptCancelled))
    }

    func testPairingLateSuccessDoesNotPersist() async {
        // (d) The accept hangs, the countdown expires, and the
        // late success must neither persist nor clear the
        // timed-out phase.
        let delivery = DVTCodeDeliveryFake()
        let runner = DVTPairingHostRunnerFake()
        runner.behavior = .hang
        let listener = DVTPairingListenerFake()
        let advertiser = DVTPairingAdvertiserFake()
        let keepAlive = DVTPairingKeepAliveFake()
        let host = makePairingHost(
            runner: runner, listener: listener, advertiser: advertiser,
            keepAlive: keepAlive, delivery: delivery)
        let collector = DVTPairingEventCollector()
        let attempt = Task {
            try await host.startPairing { event in collector.record(event) }
        }
        let waiting = await waitUntil(timeout: 5) { listener.acceptNextCount >= 1 }
        XCTAssertTrue(waiting, "host must reach the accept wait")
        listener.simulateConnection()
        let acceptStarted = await waitUntil(timeout: 5) { runner.acceptCallCount >= 1 }
        XCTAssertTrue(acceptStarted, "accept must be in flight before the timeout")
        do {
            _ = try await attempt.value
            XCTFail("expected timedOut")
        } catch let error as DVTError {
            XCTAssertEqual(error, .timedOut(stage: .pairingAccept, after: 2))
        } catch {
            XCTFail("expected DVTError.timedOut, got \(error)")
        }
        XCTAssertTrue(host.isAcceptOutstanding, "the old accept is still in flight")
        XCTAssertTrue(collector.phases.contains(.timedOut(.connectedNoHandshake)))
        // The late accept now completes — it must be discarded.
        runner.completeAccept()
        let discarded = await waitUntil(timeout: 3) {
            self.diagnosticKinds().contains(.lateResultDiscarded)
        }
        XCTAssertTrue(discarded, "late accept return must be logged as discarded")
        let cleared = await waitUntil(timeout: 3) { !host.isAcceptOutstanding }
        XCTAssertTrue(cleared, "gate must clear when the old accept returns")
        XCTAssertFalse(try store.hasPairingFile())
        XCTAssertNil(try store.loadPeerDevice())
        XCTAssertTrue(collector.phases.contains(.timedOut(.connectedNoHandshake)),
                      "phase must stay timed-out after the late success")
    }

    func testPairingRetryRefusedWhileAcceptOutstanding() async throws {
        // (e) Cancel ends the waiter promptly, but the FFI
        // call is still in flight: a retry is refused with
        // .pairingRetryBlocked, and allowed once the old call
        // returns.
        let delivery = DVTCodeDeliveryFake()
        let runner = DVTPairingHostRunnerFake()
        runner.behavior = .hang
        let listener = DVTPairingListenerFake()
        let advertiser = DVTPairingAdvertiserFake()
        let keepAlive = DVTPairingKeepAliveFake()
        let host = makePairingHost(
            runner: runner, listener: listener, advertiser: advertiser,
            keepAlive: keepAlive, delivery: delivery)
        let attempt = Task {
            try await host.startPairing { _ in }
        }
        let waiting = await waitUntil(timeout: 5) { listener.acceptNextCount >= 1 }
        XCTAssertTrue(waiting, "host must reach the accept wait")
        listener.simulateConnection()
        let acceptStarted = await waitUntil(timeout: 5) { runner.acceptCallCount >= 1 }
        XCTAssertTrue(acceptStarted, "accept must be in flight before the cancel")
        host.cancel()
        do {
            _ = try await attempt.value
            XCTFail("expected userCancelled")
        } catch let error as DVTError {
            XCTAssertEqual(error, .userCancelled)
        } catch {
            XCTFail("expected DVTError.userCancelled, got \(error)")
        }
        XCTAssertTrue(host.isAcceptOutstanding)
        do {
            _ = try await host.startPairing { _ in }
            XCTFail("expected pairingRetryBlocked")
        } catch let error as DVTError {
            XCTAssertEqual(error, .pairingRetryBlocked)
            XCTAssertEqual(error.mechanism, .m7PairSetup)
        } catch {
            XCTFail("expected DVTError.pairingRetryBlocked, got \(error)")
        }
        XCTAssertTrue(diagnosticKinds().contains(.retryRefused))
        // Once the old call returns, a retry is allowed again.
        runner.completeAccept()
        let cleared = await waitUntil(timeout: 3) { !host.isAcceptOutstanding }
        XCTAssertTrue(cleared, "gate must clear when the old accept returns")
        runner.behavior = .succeedFiringPIN()
        listener.reset()
        let collector2 = DVTPairingEventCollector()
        let retry = Task {
            try await host.startPairing { event in collector2.record(event) }
        }
        let waiting2 = await waitUntil(timeout: 5) { listener.acceptNextCount >= 2 }
        XCTAssertTrue(waiting2, "retry must reach the accept wait")
        listener.simulateConnection()
        let device = try await retry.value
        XCTAssertEqual(device.udid, "udid-test")
        XCTAssertTrue(try store.hasPairingFile())
    }

    func testPairingBlackholeConnectionNamesUnresponsiveThenTimesOut() async {
        // (f) The device connects but the handshake never
        // answers: the unresponsive phase fires at the silence
        // threshold, then the timeout names the stage.
        let delivery = DVTCodeDeliveryFake()
        let runner = DVTPairingHostRunnerFake()
        runner.behavior = .hang
        let listener = DVTPairingListenerFake()
        let advertiser = DVTPairingAdvertiserFake()
        let keepAlive = DVTPairingKeepAliveFake()
        let host = makePairingHost(
            runner: runner, listener: listener, advertiser: advertiser,
            keepAlive: keepAlive, delivery: delivery)
        let collector = DVTPairingEventCollector()
        let attempt = Task {
            try await host.startPairing { event in collector.record(event) }
        }
        let waiting = await waitUntil(timeout: 5) { listener.acceptNextCount >= 1 }
        XCTAssertTrue(waiting, "host must reach the accept wait")
        listener.simulateConnection()
        let unresponsive = await waitUntil(timeout: 3) {
            collector.phases.contains(.handshakeUnresponsive)
        }
        XCTAssertTrue(unresponsive, "silence watchdog must name the unresponsive phase")
        do {
            _ = try await attempt.value
            XCTFail("expected timedOut")
        } catch let error as DVTError {
            XCTAssertEqual(error, .timedOut(stage: .pairingAccept, after: 2))
        } catch {
            XCTFail("expected DVTError.timedOut, got \(error)")
        }
        XCTAssertEqual(
            collector.phases,
            [.waitingForDevice, .deviceConnected, .handshakeUnresponsive,
             .timedOut(.connectedNoHandshake)])
        let kinds = diagnosticKinds()
        XCTAssertTrue(kinds.contains(.connectionAccepted))
        XCTAssertTrue(kinds.contains(.handshakeSilenceNoted))
        XCTAssertTrue(kinds.contains(.acceptReturned))
        // Clean up the hanging fake so the suite does not leak
        // a suspended task.
        runner.completeAccept()
        _ = await waitUntil(timeout: 3) { !host.isAcceptOutstanding }
    }

    func testPairingNotificationDeniedIsReported() async throws {
        // (g) Authorization refused at the start: the event
        // says so, the diagnostic records it, and delivery
        // still happens (clipboard first, banner skipped).
        let delivery = DVTCodeDeliveryFake()
        delivery.authorizationGranted = false
        let runner = DVTPairingHostRunnerFake()
        let listener = DVTPairingListenerFake()
        let advertiser = DVTPairingAdvertiserFake()
        let keepAlive = DVTPairingKeepAliveFake()
        let host = makePairingHost(
            runner: runner, listener: listener, advertiser: advertiser,
            keepAlive: keepAlive, delivery: delivery)
        let collector = DVTPairingEventCollector()
        let attempt = Task {
            try await host.startPairing { event in collector.record(event) }
        }
        let waiting = await waitUntil(timeout: 5) { listener.acceptNextCount >= 1 }
        XCTAssertTrue(waiting, "host must reach the accept wait")
        XCTAssertEqual(delivery.requestAuthorizationCount, 1)
        XCTAssertEqual(collector.authorizationOutcomes, [false])
        listener.simulateConnection()
        let device = try await attempt.value
        XCTAssertEqual(device.udid, "udid-test")
        XCTAssertFalse(delivery.delivered.isEmpty, "code must still be delivered")
        XCTAssertTrue(diagnosticKinds().contains(.notificationAuthorizationDenied))
    }

    func testPairingListenerIsReachableOverTCP() async throws {
        // (h) The real POSIX listener (not a fake): a plain
        // TCP client connects like the device would, the
        // accept yields the loopback peer, and closing ends
        // a waiting accept with .closed.
        let listener = DVTPairingListener()
        let port = try listener.bindAndListen()
        XCTAssertGreaterThan(port, 0, "kernel must assign an ephemeral port")
        let clientFD = socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(clientFD, 0, "socket() must succeed")
        guard clientFD >= 0 else { return }
        defer { close(clientFD) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        addr.sin_port = port.bigEndian
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(clientFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(connected, 0, "TCP connect to the pairing listener must succeed")
        guard connected == 0 else { return }
        let connection = try await listener.acceptNext()
        XCTAssertTrue(
            connection.peerDescription.contains("127.0.0.1"),
            "accepted peer must be the loopback client")
        close(connection.fd)
        listener.close()
        do {
            _ = try await listener.acceptNext()
            XCTFail("accept after close must throw .closed")
        } catch let error as DVTPairingListenerError {
            if case .closed = error { } else {
                XCTFail("expected .closed, got \(error)")
            }
        }
    }

    func testPairingCodeMakeRandomFormat() {
        // (i) The preset generator: six independent uniform
        // digits, same distribution as the upstream %06d draw.
        for _ in 0..<100 {
            let code = DVTPairingCode.makeRandom()
            XCTAssertEqual(code.displayString.count, 6)
            XCTAssertTrue(code.displayString.allSatisfy { $0.isNumber })
            XCTAssertTrue(code.isValid)
        }
    }

    func testAdvertiserTXTRecordRoundTrip() {
        // (j) The mDNS TXT wire format: length-prefixed
        // key=value entries, keys sorted for a stable layout.
        let records = ["name": "LilaShift", "identifier": "abc", "ver": "1"]
        let data = DVTPairingAdvertiser.txtRecordData(from: records)
        var decoded: [String: String] = [:]
        var offset = data.startIndex
        while offset < data.endIndex {
            let length = Int(data[offset])
            offset = data.index(after: offset)
            let entry = data[offset..<data.index(offset, offsetBy: length)]
            offset = data.index(offset, offsetBy: length)
            let text = String(decoding: entry, as: UTF8.self)
            let parts = text.split(separator: "=", maxSplits: 1)
            XCTAssertEqual(parts.count, 2)
            if parts.count == 2 {
                decoded[String(parts[0])] = String(parts[1])
            }
        }
        XCTAssertEqual(decoded, records)
    }

    func testPairingBonjourDeclarationMatchesHostedApp() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let declared = try XCTUnwrap(info["NSBonjourServices"] as? [String])
        XCTAssertEqual(declared.filter { $0 + "." == DVTPairingAdvertiser.serviceType }.count, 1)
        XCTAssertTrue(DVTPairingAdvertiser.hasBonjourDeclaration(in: info))
        XCTAssertFalse(DVTPairingAdvertiser.hasBonjourDeclaration(in: [
            "NSBonjourServices": [DVTPairingAdvertiser.serviceType],
            "NSLocalNetworkUsageDescription": "Uses Bonjour"
        ]))
    }

    @MainActor
    func testPairingBonjourDelegatePublishesOnceAndStopsOnMain() async {
        let spy = DVTPairingNetServiceSpy(domain: "local.", type: DVTPairingAdvertiser.serviceType,
                                          name: "test-service", port: 49999)
        let advertiser = DVTPairingAdvertiser(makeService: { domain, type, name, port in
            XCTAssertEqual(domain, "local.")
            XCTAssertEqual(type, DVTPairingAdvertiser.serviceType)
            XCTAssertEqual(name, "test-service")
            XCTAssertEqual(port, 49999)
            return spy
        }, declared: { true })
        let published = expectation(description: "reported once")
        published.assertForOverFulfill = true
        let txt = ["name": "LilaShift 紫序", "identifier": "fixture", "ver": "1"]
        advertiser.publish(serviceID: "test-service", txtRecords: txt, port: 49999,
                           onPublished: { published.fulfill() },
                           onFailure: { _ in XCTFail("unexpected failure") })
        await fulfillment(of: [published], timeout: 3)
        XCTAssertEqual(spy.scheduleCount, 1)
        XCTAssertEqual(spy.stopCount, 0)
        XCTAssertEqual(spy.txt, DVTPairingAdvertiser.txtRecordData(from: txt))
        if let bytes = spy.txt {
            XCTAssertEqual(NetService.dictionary(fromTXTRecord: bytes)["name"], Data("LilaShift 紫序".utf8))
        }
        advertiser.stop()
        advertiser.stop()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
        XCTAssertNil(spy.delegate)
        XCTAssertEqual(spy.stopCount, 1)
        XCTAssertEqual(spy.removeCount, 1)
    }

    @MainActor
    func testPairingBonjourDelegatePreservesFailureAndReleasesService() async {
        let spy = DVTPairingNetServiceSpy(domain: "local.", type: DVTPairingAdvertiser.serviceType,
                                          name: "test-service", port: 49999)
        let system: [String: NSNumber] = [NetService.errorDomain: 10, NetService.errorCode: -65570]
        spy.nextError = system
        let advertiser = DVTPairingAdvertiser(makeService: { _, _, _, _ in spy }, declared: { true })
        let failed = expectation(description: "system failure")
        let expected = DVTError.pairingPublication(DVTPairingPublishFailure(system: system))
        advertiser.publish(serviceID: "test-service", txtRecords: ["name": "Fixture"], port: 49999,
                           onPublished: { XCTFail("failure must not report success") },
                           onFailure: { error in
                               XCTAssertEqual(error as? DVTError, expected)
                               failed.fulfill()
                           })
        await fulfillment(of: [failed], timeout: 3)
        XCTAssertEqual(spy.stopCount, 1)
        XCTAssertEqual(spy.removeCount, 1)
        XCTAssertNil(spy.delegate)
        XCTAssertEqual(expected.messageKey, DVTStrings.Error.pairingNetworkDenied)
        let unknown = DVTPairingPublishFailure(system: [NetService.errorDomain: 10])
        XCTAssertEqual(unknown.diagnosticDetail, "domain=10 code=unreported")
        XCTAssertFalse(unknown.isPermissionDenied)
    }

    func testPairingPublishFailureRecordsOnlyDomainAndCodeAndClosesListener() async throws {
        let advertiser = DVTPairingAdvertiserFake()
        let system = DVTPairingPublishFailure(system: [
            NetService.errorDomain: 10, NetService.errorCode: -65570, "other-field": 999
        ])
        advertiser.publishError = DVTError.pairingPublication(system)
        let listener = DVTPairingListenerFake()
        let keepAlive = DVTPairingKeepAliveFake()
        let host = makePairingHost(runner: .init(), listener: listener, advertiser: advertiser,
                                   keepAlive: keepAlive, delivery: .init())
        do {
            _ = try await host.startPairing { _ in }
            XCTFail("failed advertisement must not pair")
        } catch let error as DVTError {
            XCTAssertEqual(error, .pairingPublication(system))
        }
        let events = DVTPairingDiagnostics.shared.entries
        XCTAssertEqual(events.last(where: { $0.kind == .servicePublishFailed })?.detail, "domain=10 code=-65570")
        XCTAssertFalse(events.contains { $0.kind == .servicePublished })
        XCTAssertEqual(listener.acceptNextCount, 0)
        XCTAssertEqual(listener.closeCount, 1)
        XCTAssertEqual(advertiser.stopCount, 1)
        XCTAssertEqual(keepAlive.endGenerations, [1])
    }

    func testCancelDuringBonjourPublishAllowsRetryWithFreshAdvertiser() async throws {
        let first = DVTPairingAdvertiserFake()
        first.holdsPublication = true
        let second = DVTPairingAdvertiserFake()
        let runner = DVTPairingHostRunnerFake()
        let firstListener = DVTPairingListenerFake()
        let secondListener = DVTPairingListenerFake()
        let host = DVTPairableHost(
            pairingStore: store, codeDelivery: DVTCodeDeliveryFake(), runner: runner,
            listenerFactory: { first.didStartPublication ? secondListener : firstListener },
            advertiserFactory: { first.didStartPublication ? second : first },
            keepAlive: DVTPairingKeepAliveFake(), diagnostics: DVTPairingDiagnostics(),
            configuration: DVTPairingAttemptConfiguration(countdown: 5, publishTimeout: 10))
        let attempt = Task { try await host.startPairing { _ in } }
        let firstStarted = await waitUntil(timeout: 3) { first.didStartPublication }
        XCTAssertTrue(firstStarted)
        host.cancel()
        do {
            _ = try await attempt.value
            XCTFail("publication cancellation must not pair")
        } catch let error as DVTError {
            XCTAssertEqual(error, .userCancelled)
        }
        XCTAssertEqual(first.stopCount, 1)
        XCTAssertEqual(firstListener.acceptNextCount, 0)
        let retry = Task { try await host.startPairing { _ in } }
        let accepting = await waitUntil(timeout: 3) { secondListener.acceptNextCount == 1 }
        XCTAssertTrue(accepting)
        secondListener.simulateConnection()
        let device = try await retry.value
        XCTAssertEqual(device.udid, "udid-test")
        XCTAssertTrue(second.didStartPublication)
        XCTAssertEqual(second.stopCount, 1)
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

// MARK: - Install pipeline (task 20261210-1537)

/// Scriptable install transport: records every call, fails
/// where told, never touches the FFI.
final class DVTInstallTransportFake: DVTInstallTransport, @unchecked Sendable {
    var installed: DVTInstalledAppInfo?
    /// What a successful install leaves on the device.
    var afterInstallEntry: DVTInstalledAppInfo?
    var calls: [String] = []
    var onUpload: (@Sendable () -> Void)?
    var lookupSleepNanoseconds: UInt64 = 0

    func lookupInstalledApp(bundleID: String) async throws -> DVTInstalledAppInfo? {
        calls.append("lookup")
        if lookupSleepNanoseconds > 0 {
            try await Task.sleep(nanoseconds: lookupSleepNanoseconds)
        }
        return installed
    }

    func ensureStagingDirectory() async throws {
        calls.append("mkdir")
    }

    func uploadPackage(
        from fileURL: URL, to stagingPath: String,
        shouldContinue: @escaping @Sendable () -> Bool,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        calls.append("upload")
        onUpload?()
        if !shouldContinue() { throw DVTInstallError.cancelled }
        progress(1)
    }

    func installPackage(
        at stagingPath: String, upgrade: Bool,
        progress: @escaping @Sendable (Int) -> Void
    ) async throws {
        calls.append(upgrade ? "upgrade" : "install")
        progress(100)
        installed = afterInstallEntry
    }

    func removeStagedItem(at path: String) async throws {
        calls.append("remove")
    }
}

final class DVTInstallPipelineTests: XCTestCase {
    /// Builds a minimal IPA in a temp directory: an XML
    /// Info.plist and a thin Mach-O 64 whose only load command
    /// is LC_ENCRYPTION_INFO_64 with the given cryptid.
    private func makeIPA(
        bundleID: String = "com.example.testapp",
        version: String? = "1.2.3",
        build: String? = "100",
        cryptid: UInt32 = 0
    ) throws -> URL {
        var machO = Data()
        func appendLE(_ value: UInt32) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { machO.append(contentsOf: $0) }
        }
        appendLE(0xfeed_facf) // MH_MAGIC_64
        appendLE(0x0100_000c) // CPU_TYPE_ARM64
        appendLE(0)
        appendLE(2) // MH_EXECUTE
        appendLE(1) // ncmds
        appendLE(24) // sizeofcmds
        appendLE(0)
        appendLE(0) // reserved
        appendLE(0x2c) // LC_ENCRYPTION_INFO_64
        appendLE(24)
        appendLE(0) // cryptoff
        appendLE(16) // cryptsize
        appendLE(cryptid)
        appendLE(0) // pad

        var info: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleExecutable": "TestApp",
        ]
        if let version { info["CFBundleShortVersionString"] = version }
        if let build { info["CFBundleVersion"] = build }
        let infoData = try PropertyListSerialization.data(
            fromPropertyList: info, format: .xml, options: 0)

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lilashift-test-\(UUID().uuidString).ipa")
        let archive = try Archive(url: url, accessMode: .create)
        for (path, data) in [
            ("Payload/TestApp.app/Info.plist", infoData),
            ("Payload/TestApp.app/TestApp", machO),
        ] {
            try archive.addEntry(
                with: path, type: .file, uncompressedSize: Int64(data.count)
            ) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        return url
    }

    func testInspectorReadsPlainPackage() throws {
        let url = try makeIPA(cryptid: 0)
        defer { try? FileManager.default.removeItem(at: url) }
        let info = try DVTIPAPackageInspector.inspect(url)
        XCTAssertEqual(info.bundleID, "com.example.testapp")
        XCTAssertEqual(info.version, "1.2.3")
        XCTAssertEqual(info.build, "100")
        XCTAssertFalse(info.isFairPlayEncrypted)
    }

    func testInspectorFlagsFairPlayEncryption() throws {
        let url = try makeIPA(cryptid: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        let info = try DVTIPAPackageInspector.inspect(url)
        XCTAssertTrue(info.isFairPlayEncrypted)
    }

    func testPipelineInstallsFreshPackage() async throws {
        let url = try makeIPA()
        defer { try? FileManager.default.removeItem(at: url) }
        let fake = DVTInstallTransportFake()
        fake.afterInstallEntry = DVTInstalledAppInfo(
            bundleID: "com.example.testapp", version: "1.2.3", build: "100")
        let pipeline = DVTInstallPipeline(transport: fake)
        let result = try await pipeline.install(packageAt: url)
        XCTAssertEqual(result.bundleID, "com.example.testapp")
        XCTAssertEqual(
            fake.calls,
            ["lookup", "mkdir", "upload", "install", "lookup", "remove"])
    }

    func testPipelineUpgradesExistingPackage() async throws {
        let url = try makeIPA()
        defer { try? FileManager.default.removeItem(at: url) }
        let fake = DVTInstallTransportFake()
        fake.installed = DVTInstalledAppInfo(
            bundleID: "com.example.testapp", version: "1.2.2", build: "99")
        fake.afterInstallEntry = DVTInstalledAppInfo(
            bundleID: "com.example.testapp", version: "1.2.3", build: "100")
        let pipeline = DVTInstallPipeline(transport: fake)
        _ = try await pipeline.install(packageAt: url)
        XCTAssertTrue(fake.calls.contains("upgrade"))
        XCTAssertFalse(fake.calls.contains("install"))
    }

    func testPipelineRejectsEncryptedPackageBeforeUpload() async throws {
        let url = try makeIPA(cryptid: 7)
        defer { try? FileManager.default.removeItem(at: url) }
        let fake = DVTInstallTransportFake()
        let pipeline = DVTInstallPipeline(transport: fake)
        do {
            _ = try await pipeline.install(packageAt: url)
            XCTFail("encrypted package must be rejected")
        } catch let error as DVTInstallError {
            guard case .fairPlayEncrypted = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }
        XCTAssertTrue(fake.calls.isEmpty)
    }

    func testPipelineFailsOnPostInstallMismatchAndCleansUp() async throws {
        let url = try makeIPA()
        defer { try? FileManager.default.removeItem(at: url) }
        let fake = DVTInstallTransportFake()
        fake.afterInstallEntry = DVTInstalledAppInfo(
            bundleID: "com.example.testapp", version: "1.2.3", build: "999")
        let pipeline = DVTInstallPipeline(transport: fake)
        do {
            _ = try await pipeline.install(packageAt: url)
            XCTFail("mismatched build must fail verification")
        } catch let error as DVTInstallError {
            guard case .lookupMismatch = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }
        XCTAssertEqual(fake.calls.last, "remove")
    }

    func testReinstallDoesNotOverwriteChangedBuild() async throws {
        let url = try makeIPA()
        defer { try? FileManager.default.removeItem(at: url) }
        let fake = DVTInstallTransportFake()
        fake.installed = DVTInstalledAppInfo(
            bundleID: "com.example.testapp", version: "1.2.3", build: "101")
        do {
            _ = try await DVTInstallPipeline(transport: fake).install(
                packageAt: url, expectation: .reinstall(version: "1.2.3", build: "100"))
            XCTFail("a newer installation must not be downgraded")
        } catch let error as DVTInstallError {
            guard case .installedMismatch = error else { return XCTFail("unexpected error: \(error)") }
        }
        XCTAssertEqual(fake.calls, ["lookup"])
    }

    func testPipelineRequiresExactInstalledIdentity() async throws {
        let url = try makeIPA()
        defer { try? FileManager.default.removeItem(at: url) }
        for entry in [
            DVTInstalledAppInfo(bundleID: "com.example.other", version: "1.2.3", build: "100"),
            DVTInstalledAppInfo(bundleID: "com.example.testapp", version: nil, build: "100"),
            DVTInstalledAppInfo(bundleID: "com.example.testapp", version: "1.2.3", build: nil)
        ] {
            let fake = DVTInstallTransportFake()
            fake.afterInstallEntry = entry
            do {
                _ = try await DVTInstallPipeline(transport: fake).install(packageAt: url)
                XCTFail("Incomplete device lookup must not commit an install")
            } catch let error as DVTInstallError {
                guard case .lookupMismatch = error else { return XCTFail("unexpected error: \(error)") }
            }
            XCTAssertEqual(fake.calls.last, "remove")
        }
    }

    func testPipelineCancellationDuringUploadCleansUp() async throws {
        let url = try makeIPA()
        defer { try? FileManager.default.removeItem(at: url) }
        let fake = DVTInstallTransportFake()
        let pipeline = DVTInstallPipeline(transport: fake)
        fake.onUpload = { pipeline.cancel() }
        do {
            _ = try await pipeline.install(packageAt: url)
            XCTFail("cancelled upload must fail the install")
        } catch let error as DVTInstallError {
            guard case .cancelled = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }
        XCTAssertEqual(fake.calls, ["lookup", "mkdir", "upload", "remove"])
    }

    func testPipelineRejectsConcurrentInstall() async throws {
        let url = try makeIPA()
        defer { try? FileManager.default.removeItem(at: url) }
        let fake = DVTInstallTransportFake()
        fake.lookupSleepNanoseconds = 1_000_000_000
        fake.afterInstallEntry = DVTInstalledAppInfo(
            bundleID: "com.example.testapp", version: "1.2.3", build: "100")
        let pipeline = DVTInstallPipeline(transport: fake)
        let first = Task { try await pipeline.install(packageAt: url) }
        try await Task.sleep(nanoseconds: 200_000_000)
        do {
            _ = try await pipeline.install(packageAt: url)
            XCTFail("concurrent install must be rejected")
        } catch let error as DVTInstallError {
            guard case .alreadyInProgress = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }
        _ = try await first.value
    }
}
