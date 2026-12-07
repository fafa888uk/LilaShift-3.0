// SPDX-License-Identifier: GPL-3.0-only
// Notification-sound capture tests (55000020, batch A4).
//
// The log-line samples below are CONSTRUCTED lines shaped
// after the documented os_log / syslog format (timestamp,
// process[pid], message carrying a bundle identifier and a
// sound-file path). They are not lines captured from a real
// device: the parser's message patterns are pending
// real-device calibration (see NotificationSoundCapture.swift),
// and these tests pin the parser's STRUCTURE — path reduction,
// known-id preference, hint gating — not any claim that a
// real SpringBoard line looks byte-identical to a sample.
import XCTest

@testable import GestaltX

final class NotificationSoundCaptureLogParserTests: XCTestCase {

    // MARK: - Positive parses

    func testParsesLabelledBundleIDAndLibrarySoundsPath() {
        let line = "Jun  7 14:02:11 iPhone SpringBoard[47:2f07] [com.apple.SpringBoard:Notifications] "
            + "Playing notification sound for bundleID: com.tencent.xin "
            + "file=/private/var/mobile/Containers/Data/Application/9F3C2A/Library/Sounds/message.caf"
        let parsed = NotificationSoundCaptureLogParser.parse(line: line)
        XCTAssertEqual(parsed?.bundleID, "com.tencent.xin")
        XCTAssertEqual(parsed?.soundPath, "Library/Sounds/message.caf")
    }

    func testParsesBundlePathInsideAppBundle() {
        let line = "Jun  7 14:04:01 iPhone SpringBoard[47:2f07] "
            + "Playing alert sound /private/var/containers/Bundle/Application/BEEF/Foo.app/Assets/ping.wav "
            + "bundleId=org.example.foo"
        let parsed = NotificationSoundCaptureLogParser.parse(line: line)
        XCTAssertEqual(parsed?.bundleID, "org.example.foo")
        XCTAssertEqual(parsed?.soundPath, "Foo.app/Assets/ping.wav")
    }

    func testKnownInstalledBundleIDWinsWithoutLabel() {
        // One-dot id: the labelled patterns cannot produce it,
        // so only the known-id pass can attribute this line.
        let line = "Jun  7 14:03:40 iPhone mediaserverd[88:1a2b] "
            + "Playing audio file /var/mobile/Containers/Data/Application/77AA/Library/Sounds/ding.aif "
            + "for net.example.chat"
        XCTAssertNil(NotificationSoundCaptureLogParser.parse(line: line))
        let parsed = NotificationSoundCaptureLogParser.parse(
            line: line, knownBundleIDs: ["net.example.chat"])
        XCTAssertEqual(parsed?.bundleID, "net.example.chat")
        XCTAssertEqual(parsed?.soundPath, "Library/Sounds/ding.aif")
    }

    // MARK: - Negative parses

    func testRejectsLineWithoutSoundPath() {
        let line = "Jun  7 14:02:11 iPhone SpringBoard[47:2f07] "
            + "Playing notification for bundleID: com.tencent.xin"
        XCTAssertNil(NotificationSoundCaptureLogParser.parse(line: line))
    }

    func testRejectsLineWithoutBundleID() {
        let line = "Jun  7 14:02:11 iPhone SpringBoard[47:2f07] "
            + "Playing sound /private/var/mobile/Containers/Data/Application/9F3C/Library/Sounds/message.caf"
        XCTAssertNil(NotificationSoundCaptureLogParser.parse(line: line))
    }

    func testRejectsFileManagementNoiseWithoutPlaybackHint() {
        // Same path and bundle id, but nothing in the line
        // (outside the path itself) says a sound played.
        let line = "Jun  7 14:05:00 iPhone fileproviderd[12:0034] "
            + "Copied bundleID: com.tencent.xin asset "
            + "/private/var/mobile/Containers/Data/Application/9F3C/Library/Sounds/message.caf"
        XCTAssertNil(NotificationSoundCaptureLogParser.parse(line: line))
    }

    func testRejectsNonAudioPath() {
        let line = "Jun  7 14:02:11 iPhone SpringBoard[47:2f07] "
            + "Playing notification image /private/var/mobile/Containers/Data/Application/9F3C/Library/Sounds/poster.png "
            + "bundleID: com.tencent.xin"
        XCTAssertNil(NotificationSoundCaptureLogParser.parse(line: line))
    }

    func testRejectsUnreduciblePath() {
        let line = "Jun  7 14:02:11 iPhone SpringBoard[47:2f07] "
            + "Playing notification sound /tmp/beep.caf bundleID: com.tencent.xin"
        XCTAssertNil(NotificationSoundCaptureLogParser.parse(line: line))
    }

    // MARK: - Path reduction

    func testReduceToContainerRelative() {
        XCTAssertEqual(
            NotificationSoundCaptureLogParser.reduceToContainerRelative(
                "/var/mobile/Containers/Data/Application/ABC/Library/Sounds/a.caf"),
            "Library/Sounds/a.caf")
        XCTAssertEqual(
            NotificationSoundCaptureLogParser.reduceToContainerRelative(
                "/var/containers/Bundle/Application/ABC/Foo.app/Sounds/b.wav"),
            "Foo.app/Sounds/b.wav")
        XCTAssertNil(
            NotificationSoundCaptureLogParser.reduceToContainerRelative("/tmp/beep.caf"))
        XCTAssertNil(
            NotificationSoundCaptureLogParser.reduceToContainerRelative(
                "/var/mobile/Containers/Data/Application/ABC/Documents/a.caf"))
    }
}

final class CapturedSoundStoreTests: XCTestCase {
    private var directory: URL!
    private var store: CapturedSoundStore!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CapturedSoundStoreTests-" + UUID().uuidString, isDirectory: true)
        store = CapturedSoundStore(storage: directory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    func testRecordDedupAndQueries() {
        let first = store.record(
            ParsedNotificationSound(bundleID: "com.tencent.xin", soundPath: "Library/Sounds/message.caf"),
            at: Date(timeIntervalSince1970: 1000))
        XCTAssertNotNil(first)
        // Same (app, path) again: no duplicate, first date stands.
        let dupe = store.record(
            ParsedNotificationSound(bundleID: "com.tencent.xin", soundPath: "Library/Sounds/message.caf"),
            at: Date(timeIntervalSince1970: 2000))
        XCTAssertNil(dupe)
        store.record(ParsedNotificationSound(bundleID: "com.tencent.xin", soundPath: "Library/Sounds/call.aif"))
        store.record(ParsedNotificationSound(bundleID: "org.example.foo", soundPath: "Foo.app/ping.wav"))

        XCTAssertEqual(store.load().count, 3)
        XCTAssertEqual(store.sounds(for: "com.tencent.xin").count, 2)
        XCTAssertEqual(store.observedBundleIDs(), ["com.tencent.xin", "org.example.foo"])
        XCTAssertEqual(
            store.sounds(for: "com.tencent.xin").first?.capturedAt,
            Date(timeIntervalSince1970: 1000))
    }

    func testPersistenceAcrossInstances() {
        store.record(ParsedNotificationSound(bundleID: "com.tencent.xin", soundPath: "Library/Sounds/message.caf"))
        let reloaded = CapturedSoundStore(storage: directory)
        XCTAssertEqual(reloaded.load().map(\.bundleID), ["com.tencent.xin"])
    }

    func testRemoveAllForOneApp() {
        store.record(ParsedNotificationSound(bundleID: "com.tencent.xin", soundPath: "Library/Sounds/message.caf"))
        store.record(ParsedNotificationSound(bundleID: "org.example.foo", soundPath: "Foo.app/ping.wav"))
        store.removeAll(for: "com.tencent.xin")
        XCTAssertEqual(store.observedBundleIDs(), ["org.example.foo"])
    }
}

// MARK: - Session state machine

private final class CaptureTransportFake: NotificationSoundCaptureTransport, @unchecked Sendable {
    var hasRecord = true
    var probeResult = true
    var verifyError: Error?
    var serviceAvailable = true
    var openError: Error?
    var streamLines: [String] = []
    var hangStream = false
    private(set) var closeCount = 0

    func hasPairingRecord() async -> Bool { hasRecord }
    func probeLoopback() async -> Bool { probeResult }
    func verifyPairing() async throws { if let verifyError { throw verifyError } }
    func logServiceAvailable() async throws -> Bool { serviceAvailable }
    func openLogStream() async throws -> AsyncThrowingStream<String, Error> {
        if let openError { throw openError }
        if hangStream {
            // Never yields, never finishes: capture stays live
            // until the session cancels consumption (stop).
            return AsyncThrowingStream { _ in }
        }
        let lines = streamLines
        return AsyncThrowingStream { continuation in
            for line in lines { continuation.yield(line) }
            continuation.finish()
        }
    }
    func close() async { closeCount += 1 }
}

final class NotificationSoundCaptureSessionTests: XCTestCase {
    private var directory: URL!
    private var store: CapturedSoundStore!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CaptureSessionTests-" + UUID().uuidString, isDirectory: true)
        store = CapturedSoundStore(storage: directory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func waitForTerminalState(
        _ session: NotificationSoundCaptureSession
    ) async -> NotificationSoundCaptureSession.State {
        for _ in 0..<200 {
            let snapshot = await session.snapshot()
            switch snapshot.state {
            case .blocked, .failed, .stopped:
                return snapshot.state
            default:
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
        }
        return await session.snapshot().state
    }

    func testBlockedWithoutPairingRecord() async {
        let fake = CaptureTransportFake()
        fake.hasRecord = false
        let session = NotificationSoundCaptureSession(transport: fake, store: store)
        await session.start()
        let snapshot = await session.snapshot()
        XCTAssertEqual(snapshot.state, .blocked(.noPairingRecord))
        XCTAssertTrue(store.load().isEmpty)
    }

    func testBlockedWhenTunnelUnreachable() async {
        let fake = CaptureTransportFake()
        fake.probeResult = false
        let session = NotificationSoundCaptureSession(transport: fake, store: store)
        await session.start()
        let snapshot = await session.snapshot()
        XCTAssertEqual(snapshot.state, .blocked(.tunnelUnreachable))
    }

    func testBlockedWhenPairVerifyFails() async {
        let fake = CaptureTransportFake()
        fake.verifyError = DVTError.pairVerifyFailed
        let session = NotificationSoundCaptureSession(transport: fake, store: store)
        await session.start()
        let snapshot = await session.snapshot()
        XCTAssertEqual(snapshot.state, .blocked(.pairingVerificationFailed))
    }

    func testBlockedWhenLogServiceUnavailable() async {
        let fake = CaptureTransportFake()
        fake.serviceAvailable = false
        let session = NotificationSoundCaptureSession(transport: fake, store: store)
        await session.start()
        let snapshot = await session.snapshot()
        XCTAssertEqual(snapshot.state, .blocked(.logServiceUnavailable))
    }

    func testBlockedWhenLogChannelUnavailable() async {
        // The production FFI gap, driven through the fake:
        // every check passes, the channel refuses to open.
        let fake = CaptureTransportFake()
        fake.openError = NotificationSoundCaptureError.logChannelUnavailable
        let session = NotificationSoundCaptureSession(transport: fake, store: store)
        await session.start()
        let snapshot = await session.snapshot()
        XCTAssertEqual(snapshot.state, .blocked(.logChannelUnavailable))
        XCTAssertTrue(store.load().isEmpty, "A blocked run must record nothing")
        XCTAssertTrue(snapshot.capturedThisRun.isEmpty)
    }

    func testCapturesParsesAndPersistsStreamedLines() async {
        let fake = CaptureTransportFake()
        fake.streamLines = [
            "Jun  7 14:02:11 iPhone SpringBoard[47:2f07] Playing notification sound for bundleID: com.tencent.xin file=/private/var/mobile/Containers/Data/Application/9F3C2A/Library/Sounds/message.caf",
            "Jun  7 14:02:12 iPhone SpringBoard[47:2f07] Unrelated log noise with no sound at all",
            "Jun  7 14:02:13 iPhone mediaserverd[88:1a2b] Playing audio file /var/mobile/Containers/Data/Application/77AA/Library/Sounds/ding.aif for net.example.chat",
        ]
        let session = NotificationSoundCaptureSession(
            transport: fake, store: store, knownBundleIDs: { ["net.example.chat"] })
        await session.start()
        let terminal = await waitForTerminalState(session)
        XCTAssertEqual(terminal, .stopped, "A stream that ends on its own stops the session")
        let snapshot = await session.snapshot()
        XCTAssertEqual(snapshot.capturedThisRun.count, 2)
        XCTAssertEqual(store.observedBundleIDs(), ["com.tencent.xin", "net.example.chat"])
        XCTAssertEqual(
            store.sounds(for: "com.tencent.xin").map(\.soundPath),
            ["Library/Sounds/message.caf"])
    }

    func testStopEndsCapturing() async {
        // A stream that never finishes: capture stays live
        // until stop.
        let hanging = CaptureTransportFake()
        hanging.hangStream = true
        let session = NotificationSoundCaptureSession(transport: hanging, store: store)
        await session.start()
        var snapshot = await session.snapshot()
        XCTAssertEqual(snapshot.state, .capturing)
        await session.stop()
        snapshot = await session.snapshot()
        XCTAssertEqual(snapshot.state, .stopped)
    }

    func testProductionTransportRefusesToFakeTheLogStream() async {
        // Pins the honest FFI gap: the production transport
        // must throw logChannelUnavailable, never return an
        // empty or fabricated stream.
        let transport = DVTNotificationSoundCaptureTransport()
        do {
            _ = try await transport.openLogStream()
            XCTFail("openLogStream must throw until the FFI grows a log-relay channel")
        } catch let error as NotificationSoundCaptureError {
            XCTAssertEqual(error, .logChannelUnavailable)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
