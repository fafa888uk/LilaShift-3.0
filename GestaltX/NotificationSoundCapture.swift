// SPDX-License-Identifier: GPL-3.0-only
// Notification-sound capture (55000020, batch A4): LilaShift's
// own capture backend for the App Audio Library, replacing the
// W12 guide's old "do it in upstream GestaltX" flow.
//
// DVTPORT CAPABILITY AUDIT (read the code before believing this)
// --------------------------------------------------------------
// What the in-repo DVTPort subsystem already provides:
// - Pairing: DVTPairableHost broadcasts LilaShift as the
//   RemotePairing host; the user finishes in Settings →
//   Developer Mode; DVTPairingStore persists the pairing file
//   in the device-only Keychain. Pairing is fully LilaShift's
//   own — the capture session reuses that record as-is
//   (`DVTPairingStore.hasPairingFile` / the M6 pair-verify in
//   `DVTFFITransport.verifyPairing`).
// - Tunnel: `DVTFFITransport.createTunnel()` builds the
//   TLS-PSK tunnel over the LocalDevVPN loopback
//   (10.7.0.1:49152) and runs the RSD handshake.
// - Service table: the FFI exposes `rsd_service_available`
//   for ANY service name, so the session can prove whether the
//   device offers the log service `com.apple.os_trace_relay`
//   over the tunnel (`DVTFFITransport.checkServiceAvailable`).
//
// THE GAP (code-level evidence)
// -----------------------------
// `GestaltX/DVTPort/FFI/IDeviceFFI.h` is the complete FFI
// surface. Its only channel-opening functions are
// `remote_server_connect_rsd` (hard-wired to
// `com.apple.instruments.dtservicehub`, DTX) and
// `location_simulation_new/set/clear`. There is NO function
// that connects to an arbitrary RSD service and reads from
// it: no os_trace_relay / syslog connect, no provider socket
// open, no stream read. The RSD service table can be queried,
// but the log byte stream cannot be opened with this FFI.
//
// CONSEQUENCE (honest scope of this file)
// ---------------------------------------
// Everything up to the log channel is real and wired:
// pairing-record reuse, loopback probe, M6 pair-verify,
// tunnel creation, log-service presence check, the capture
// session state machine, the syslog line parser, and the
// on-disk App → sound-file store the AppSound flow reads.
// The one step that cannot run today is opening the log
// stream itself: the production transport throws
// `NotificationSoundCaptureError.logChannelUnavailable` and
// the session lands in `.blocked(.logChannelUnavailable)` —
// it never fabricates a captured sound. When the FFI grows a
// log-relay connect/read, only
// `DVTNotificationSoundCaptureTransport.openLogStream()` has
// to change; parser, store, state machine and UI already
// consume a real line stream (proven by the unit tests with a
// fake transport feeding constructed log lines).
//
// The parser's field patterns are structured after the real
// os_log / syslog line shape (timestamp, process[pid], message
// carrying a bundle identifier and a sound-file path). The
// exact message wording of the notification-playback lines
// has NOT been confirmed on a real device — every pattern
// below is marked as pending real-device calibration, and the
// unit-test samples are constructed lines, not captured ones.
import Foundation

// MARK: - Captured record (AppSound-aligned)

/// One captured "this app played this sound file" fact. The
/// path form matches `AppSoundEntry.path`: container-relative,
/// e.g. `Library/Sounds/message.caf`, so the App Audio Library
/// can line a capture up with the file the replacement flow
/// would target.
struct CapturedNotificationSound: Codable, Equatable, Hashable, Identifiable, Sendable {
    let bundleID: String
    let soundPath: String
    let capturedAt: Date

    var id: String { bundleID + "|" + soundPath }
    var fileName: String { (soundPath as NSString).lastPathComponent }
}

// MARK: - Log line parser

/// The (bundleID, soundPath) pair a parser hit produces,
/// before the session stamps it with a capture date.
struct ParsedNotificationSound: Equatable, Sendable {
    let bundleID: String
    let soundPath: String
}

/// Pure parser for device-log lines: recognises a
/// notification-sound playback event and extracts which app
/// played which sound file.
///
/// A line counts as an event only when ALL of these hold:
/// 1. it carries a sound-file path whose extension is one of
///    `AppSoundDirectory.extensions`, reducible to the
///    container-relative form AppSound uses (a path under
///    `Library/Sounds/`, or a path inside an `.app` bundle);
/// 2. it names a bundle identifier — either a bundle id the
///    caller already knows (installed apps win: a known id
///    appearing in the line is the strongest signal) or one
///    of the labelled patterns below;
/// 3. it mentions playback in words (hint list below), so
///    file-management log noise mentioning the same path is
///    not mistaken for a playback.
///
/// CALIBRATION: the labelled patterns (`bundleID:` /
/// `bundleId=` / `bundleIdentifier:`) and the hint list are
/// written against the documented os_log message style, NOT
/// against a line captured from a real device. Recalibrate
/// both against real SpringBoard / mediaserverd output before
/// trusting capture results; the parser's structure (path
/// reduction + known-id preference) is the stable part.
enum NotificationSoundCaptureLogParser {
    /// Playback hint words (lowercased substring match).
    /// Pending real-device calibration, see header.
    private static let playbackHints = [
        "notification", "sound", "tone", "alert", "play",
    ]

    /// Labelled bundle-id patterns, tried in order after the
    /// known-id pass. Pending real-device calibration.
    private static let bundleIDPatterns: [String] = [
        #"(?:bundleID|bundleId|bundleIdentifier)\s*[:=]\s*([A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+)"#,
        #"\bfor\s+([A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+){3,})\b"#,
    ]

    // Compiled with `try?`, never force-try (ModuleBoundaryTests
    // bans it): a pattern that fails to compile yields
    // nil / an empty list and the parser fails closed (no
    // match, no crash) instead of trapping at launch.
    private static let soundPathRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(/[^\s\"'\[\]<>]+\.(?:caf|aiff|aif|wav|m4a|mp3|aac|flac))"#,
        options: [.caseInsensitive])
    private static let bundleIDRegexes: [NSRegularExpression] = bundleIDPatterns.compactMap {
        try? NSRegularExpression(pattern: $0)
    }
    private static let bundleIDShape: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#)

    static func parse(
        line: String, knownBundleIDs: Set<String> = []
    ) -> ParsedNotificationSound? {
        // Hint words are checked on the line with sound paths
        // stripped: a path under Library/Sounds/ itself
        // contains "sound", and must not supply the playback
        // evidence on its own. If the path regex failed to
        // compile, fail closed: no parse, no crash.
        guard let soundPathRegex else { return nil }
        let hintText = soundPathRegex.stringByReplacingMatches(
            in: line,
            range: NSRange(line.startIndex..., in: line),
            withTemplate: " ").lowercased()
        guard playbackHints.contains(where: { hintText.contains($0) }) else {
            return nil
        }
        guard let soundPath = firstReducibleSoundPath(in: line) else {
            return nil
        }
        guard let bundleID = bundleID(in: line, knownBundleIDs: knownBundleIDs) else {
            return nil
        }
        return ParsedNotificationSound(bundleID: bundleID, soundPath: soundPath)
    }

    /// First sound-file path in the line that reduces to the
    /// AppSound container-relative form; paths that cannot be
    /// reduced (loose files outside any container or bundle)
    /// are skipped, not guessed at.
    private static func firstReducibleSoundPath(in line: String) -> String? {
        guard let soundPathRegex else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        for match in soundPathRegex.matches(in: line, range: range) {
            guard let swiftRange = Range(match.range(at: 1), in: line) else { continue }
            if let reduced = reduceToContainerRelative(String(line[swiftRange])) {
                return reduced
            }
        }
        return nil
    }

    /// `/…/Library/Sounds/x.caf` → `Library/Sounds/x.caf`;
    /// `/…/Foo.app/Sounds/x.caf` → `Foo.app/Sounds/x.caf`;
    /// anything else → nil.
    static func reduceToContainerRelative(_ absolutePath: String) -> String? {
        if let marker = absolutePath.range(of: "/Library/Sounds/") {
            return "Library/Sounds/" + absolutePath[marker.upperBound...]
        }
        let components = absolutePath.split(separator: "/", omittingEmptySubsequences: true)
        if let appIndex = components.firstIndex(where: { $0.hasSuffix(".app") }),
           appIndex + 1 < components.count {
            return components[appIndex...].joined(separator: "/")
        }
        return nil
    }

    private static func bundleID(in line: String, knownBundleIDs: Set<String>) -> String? {
        // Known installed ids first, longest first so a longer
        // id wins over a prefix of it that is also installed.
        for candidate in knownBundleIDs.sorted(by: { $0.count > $1.count }) {
            if line.contains(candidate) { return candidate }
        }
        let range = NSRange(line.startIndex..., in: line)
        for regex in bundleIDRegexes {
            guard let match = regex.firstMatch(in: line, range: range),
                  let swiftRange = Range(match.range(at: 1), in: line) else { continue }
            let candidate = String(line[swiftRange])
            if isPlausibleBundleID(candidate) { return candidate }
        }
        return nil
    }

    /// A plausible bundle id: dotted reverse-DNS shape, and
    /// not itself a sound file name that wandered into a
    /// labelled field.
    private static func isPlausibleBundleID(_ candidate: String) -> Bool {
        guard candidate.count <= 255 else { return false }
        let ext = (candidate as NSString).pathExtension.lowercased()
        guard !AppSoundDirectory.extensions.contains(ext) else { return false }
        guard let bundleIDShape else { return false }
        let range = NSRange(candidate.startIndex..., in: candidate)
        return bundleIDShape.firstMatch(in: candidate, range: range) != nil
    }
}

// MARK: - On-disk store (read by the AppSound flow)

/// The captured App → sound-file mapping, persisted as one
/// JSON file under `AppDirectories.captureStorage`. The App
/// Audio Library reads it for its "observed" signal (an app
/// with a captured sound is listed even before its container
/// scan finds files) and the per-app file page shows the
/// captured entries for that app. Writes are atomic; a
/// corrupt file reads as empty rather than crashing the
/// library.
final class CapturedSoundStore: @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()

    init(storage: URL) {
        fileURL = storage.appendingPathComponent("captured-sounds.json")
    }

    func load() -> [CapturedNotificationSound] {
        lock.lock(); defer { lock.unlock() }
        return loadUnlocked()
    }

    /// Records one parsed event. Returns the stored record,
    /// or nil when the (app, path) pair was already known —
    /// a repeat playback refreshes nothing, so the first
    /// capture date stands.
    @discardableResult
    func record(_ parsed: ParsedNotificationSound, at date: Date = Date()) -> CapturedNotificationSound? {
        lock.lock(); defer { lock.unlock() }
        var entries = loadUnlocked()
        guard !entries.contains(where: {
            $0.bundleID == parsed.bundleID && $0.soundPath == parsed.soundPath
        }) else { return nil }
        let entry = CapturedNotificationSound(
            bundleID: parsed.bundleID, soundPath: parsed.soundPath, capturedAt: date)
        entries.append(entry)
        saveUnlocked(entries)
        return entry
    }

    /// Capture order: earliest capture first, so `.first` is
    /// the first time this app was observed playing a sound.
    func sounds(for bundleID: String) -> [CapturedNotificationSound] {
        load().filter { $0.bundleID == bundleID }
            .sorted { $0.capturedAt < $1.capturedAt }
    }

    func observedBundleIDs() -> Set<String> {
        Set(load().map(\.bundleID))
    }

    func removeAll(for bundleID: String) {
        lock.lock(); defer { lock.unlock() }
        saveUnlocked(loadUnlocked().filter { $0.bundleID != bundleID })
    }

    func removeAll() {
        lock.lock(); defer { lock.unlock() }
        saveUnlocked([])
    }

    private func loadUnlocked() -> [CapturedNotificationSound] {
        guard let data = try? Data(contentsOf: fileURL),
              let entries = try? Self.decoder.decode([CapturedNotificationSound].self, from: data)
        else { return [] }
        return entries.sorted { ($0.bundleID, $0.soundPath) < ($1.bundleID, $1.soundPath) }
    }

    private func saveUnlocked(_ entries: [CapturedNotificationSound]) {
        let sorted = entries.sorted { ($0.bundleID, $0.soundPath) < ($1.bundleID, $1.soundPath) }
        guard let data = try? Self.encoder.encode(sorted) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()
    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

// MARK: - Transport seam

enum NotificationSoundCaptureError: Error, Equatable, Sendable {
    /// The bundled idevice FFI exposes no log-relay channel
    /// (see this file's header for the code-level evidence).
    /// Thrown by the production transport's `openLogStream`;
    /// never caught-and-hidden — the session surfaces it as
    /// `.blocked(.logChannelUnavailable)`.
    case logChannelUnavailable
}

/// The capture transport contract. Unit tests drive the
/// session with a fake; production uses
/// `DVTNotificationSoundCaptureTransport`.
protocol NotificationSoundCaptureTransport: Sendable {
    /// A pairing record exists in DVTPairingStore.
    func hasPairingRecord() async -> Bool
    /// The LocalDevVPN loopback RSD port answers.
    func probeLoopback() async -> Bool
    /// M6 pair-verify against the saved record.
    func verifyPairing() async throws
    /// Builds the tunnel and reports whether the device
    /// offers the log service over it.
    func logServiceAvailable() async throws -> Bool
    /// Opens the device log stream. PRODUCTION THROWS
    /// `NotificationSoundCaptureError.logChannelUnavailable`
    /// today — the FFI gap documented in the header.
    func openLogStream() async throws -> AsyncThrowingStream<String, Error>
    /// Frees any tunnel handles (idempotent).
    func close() async
}

/// Production transport over DVTPort: reuses the existing
/// pairing store, loopback probe and FFI transport. Only
/// `openLogStream` is unimplemented, for the documented FFI
/// reason — every earlier stage is the real DVTPort chain.
final class DVTNotificationSoundCaptureTransport: NotificationSoundCaptureTransport, @unchecked Sendable {
    /// The RemoteXPC log relay service the capture needs.
    static let logServiceName = "com.apple.os_trace_relay"

    private let pairingStore: DVTPairingStore
    private let ffiTransport: DVTFFITransport

    init(pairingStore: DVTPairingStore = DVTPairingStore()) {
        self.pairingStore = pairingStore
        self.ffiTransport = DVTFFITransport(pairingStore: pairingStore)
        DVTFFIBridge.configure()
    }

    func hasPairingRecord() async -> Bool {
        (try? pairingStore.hasPairingFile()) ?? false
    }

    func probeLoopback() async -> Bool {
        await DVTLoopbackProbe.probe()
    }

    func verifyPairing() async throws {
        _ = try await ffiTransport.verifyPairing()
        try await ffiTransport.persistPairingFileIfNeeded()
    }

    func logServiceAvailable() async throws -> Bool {
        _ = try await ffiTransport.createTunnel()
        try await ffiTransport.persistPairingFileIfNeeded()
        return try await ffiTransport.checkServiceAvailable(named: Self.logServiceName)
    }

    func openLogStream() async throws -> AsyncThrowingStream<String, Error> {
        // FFI GAP: IDeviceFFI.h has no os_trace_relay connect
        // or read (see header). Do not fake a stream here.
        throw NotificationSoundCaptureError.logChannelUnavailable
    }

    func close() async {
        await ffiTransport.close()
    }
}

// MARK: - Capture session state machine

/// One capture run. `start` walks the checks in order —
/// pairing record → loopback probe → pair-verify → tunnel +
/// log-service check → open log channel → consume lines — and
/// lands in exactly one honest end state: `.capturing` (lines
/// are being parsed and recorded), `.blocked` (a named,
/// user-actionable or FFI-gap reason), `.failed` (an
/// unexpected error, kept as text), or back to rest via
/// `stop`. The session never reports `.capturing` before the
/// log stream is actually open.
actor NotificationSoundCaptureSession {
    enum Stage: Equatable, Sendable {
        case checkingPairingRecord
        case probingTunnel
        case verifyingPairing
        case checkingLogService
        case openingLogChannel
    }

    enum BlockReason: Equatable, Sendable {
        case noPairingRecord
        case tunnelUnreachable
        case pairingVerificationFailed
        case logServiceUnavailable
        case logChannelUnavailable
    }

    enum State: Equatable, Sendable {
        case idle
        case preparing(Stage)
        case capturing
        case blocked(BlockReason)
        case failed(String)
        case stopped
    }

    private let transport: any NotificationSoundCaptureTransport
    private let store: CapturedSoundStore
    private let knownBundleIDs: @Sendable () -> Set<String>

    private(set) var state: State = .idle
    /// Sounds recorded during THIS run (the store keeps the
    /// full history; the capture page lists the store).
    private(set) var capturedThisRun: [CapturedNotificationSound] = []
    private var consumeTask: Task<Void, Never>?

    init(
        transport: any NotificationSoundCaptureTransport,
        store: CapturedSoundStore,
        knownBundleIDs: @escaping @Sendable () -> Set<String> = { [] }
    ) {
        self.transport = transport
        self.store = store
        self.knownBundleIDs = knownBundleIDs
    }

    func snapshot() -> (state: State, capturedThisRun: [CapturedNotificationSound]) {
        (state, capturedThisRun)
    }

    /// Runs the check chain and, if the log channel opens,
    /// starts consuming it. Returns once the run reaches
    /// `.capturing`, `.blocked` or `.failed`; consumption
    /// continues in the background until `stop`.
    func start() async {
        switch state {
        case .preparing, .capturing: return
        default: break
        }
        capturedThisRun = []

        state = .preparing(.checkingPairingRecord)
        guard await transport.hasPairingRecord() else {
            state = .blocked(.noPairingRecord)
            return
        }

        state = .preparing(.probingTunnel)
        guard await transport.probeLoopback() else {
            state = .blocked(.tunnelUnreachable)
            await transport.close()
            return
        }

        state = .preparing(.verifyingPairing)
        do {
            try await transport.verifyPairing()
        } catch {
            state = .blocked(.pairingVerificationFailed)
            await transport.close()
            return
        }

        state = .preparing(.checkingLogService)
        do {
            guard try await transport.logServiceAvailable() else {
                state = .blocked(.logServiceUnavailable)
                await transport.close()
                return
            }
        } catch {
            state = .failed(String(describing: error))
            await transport.close()
            return
        }

        state = .preparing(.openingLogChannel)
        let stream: AsyncThrowingStream<String, Error>
        do {
            stream = try await transport.openLogStream()
        } catch let error as NotificationSoundCaptureError where error == .logChannelUnavailable {
            // The documented FFI gap: every check passed, the
            // channel itself cannot be opened yet. Nothing is
            // recorded and the UI says exactly this.
            state = .blocked(.logChannelUnavailable)
            await transport.close()
            return
        } catch {
            state = .failed(String(describing: error))
            await transport.close()
            return
        }

        state = .capturing
        consumeTask = Task { [weak self] in
            guard let self else { return }
            do {
                for try await line in stream {
                    await self.ingest(line: line)
                }
                await self.streamEnded(throwing: nil)
            } catch {
                await self.streamEnded(throwing: error)
            }
        }
    }

    /// Stops capture: cancels line consumption and closes the
    /// transport. Recorded sounds stay in the store.
    func stop() async {
        consumeTask?.cancel()
        consumeTask = nil
        await transport.close()
        if state != .idle {
            state = .stopped
        }
    }

    /// Parses one log line and records a hit. Exposed for the
    /// consumption task; also the seam a future push-based
    /// log source would feed.
    func ingest(line: String) {
        guard state == .capturing else { return }
        guard let parsed = NotificationSoundCaptureLogParser.parse(
            line: line, knownBundleIDs: knownBundleIDs()) else { return }
        if let entry = store.record(parsed) {
            capturedThisRun.append(entry)
        }
    }

    private func streamEnded(throwing error: Error?) {
        // A stop() cancels first and owns the end state; only
        // a stream that ends on its own moves the session.
        guard state == .capturing else { return }
        consumeTask = nil
        if let error {
            state = .failed(String(describing: error))
        } else {
            state = .stopped
        }
        Task { await transport.close() }
    }
}
