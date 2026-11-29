// SPDX-License-Identifier: GPL-3.0-only
// Device-initiated pairing host (iOS 27+, audit §3.3).
// At's iPhone Air on 27.0.1 takes THIS path.
//
// FLOW
// ----
// App calls `startPairing` → the FFI advertises
// `_remotepairing-pairable-host._tcp` and blocks waiting for the
// device → the FFI hands Swift a fresh 6-digit PIN via callback
// → the code is delivered outside the app (see
// `DVTPairingCodeDelivery`: local-notification banner +
// clipboard, chosen in that file) AND to the in-app view via
// `onPIN` → the user leaves the app for
// Settings → Privacy & Security → Developer Mode → Pair with
// <App> → enters the iPhone passcode, then the 6-digit code →
// on success the FFI returns a fresh pairing file + the host
// alt_irk + the peer device identity, which are persisted to
// the Keychain BEFORE `startPairing` returns.
//
// HARD FACTS (verified at the pinned commit)
// -----------------------------------------
// - `PairableHost` model MUST stay a Mac identifier
//   (`"Mac17,7"`): iOS treats the host as a computer. The FFI
//   defaults to it when NULL is passed; this engine passes it
//   explicitly.
// - The wire protocol version (26) lives inside the Rust
//   library; the FFI exposes no setter for it.
// - The FFI accept generates a FRESH host identity on every
//   call (fresh `RpPairingFile`, fresh `alt_irk`) and takes no
//   stored identity as input (gap G-1, see `FFI/README.md`).
//   The returned identity is persisted immediately; the
//   steady-state path afterwards is pair-verify with that file,
//   not another accept. A later re-pairing generates a fresh
//   identity and the user repeats the Settings flow.
// - The accept has NO timeout of its own: the 120 s countdown
//   (`DVTTimeouts.pairingCountdown`) signals the FFI cancel
//   token at zero, and the 180 s hard backstop abandons the
//   wait. A countdown expiry is reported as `.timedOut`, a
//   user cancel as `.userCancelled` — never merged.
// - The PIN callback fires on an FFI thread; the code is
//   copied into a `DVTPairingCode` (memory only) and forwarded
//   to the main actor. It is invalidated the moment pairing
//   ends, whatever the outcome. It is never logged or persisted.
// - The FFI advertises via the Rust `mdns-sd` crate (raw
//   multicast UDP). Whether that works inside the iOS sandbox
//   without the multicast entitlement is UNVERIFIED (risk U-A
//   in `FFI/README.md`). If it is blocked, the broadcast must
//   move to `NetService` — this type is the only place that
//   would change.
import Foundation
import IDevice

/// The device paired by `DVTPairableHost.startPairing`.
struct DVTPairedDevice: Sendable {
    let udid: String
    let model: String
    let name: String
    let accountID: String
    /// The host alt_irk generated for this pairing (16 bytes),
    /// persisted to the Keychain with the pairing file.
    let hostAltIRK: [UInt8]
}

/// Box that carries the Swift PIN handler across the C
/// callback. The handler is `@Sendable` and must only copy the
/// PIN into a `DVTPairingCode` and hop to the main actor; it
/// runs on an FFI thread and must never block.
final class DVTPINCallbackBox: @unchecked Sendable {
    let handler: @Sendable (String) -> Void
    init(handler: @escaping @Sendable (String) -> Void) {
        self.handler = handler
    }
}

/// C trampoline for the FFI PIN callback. The PIN arrives as a
/// null-terminated ASCII string; it is copied exactly once into
/// the Swift handler and the C string is never retained.
private func dvtPairableHostPINCallback(
    pin: UnsafePointer<CChar>?,
    context: UnsafeMutableRawPointer?
) {
    guard let pin, let context else { return }
    let box = Unmanaged<DVTPINCallbackBox>.fromOpaque(context).takeUnretainedValue()
    box.handler(String(cString: pin))
}

/// Drives device-initiated pairing for iOS 27+. One instance
/// serves one pairing attempt at a time; a second `startPairing`
/// while one is running throws `.invalidArgument`.
final class DVTPairableHost: @unchecked Sendable {
    private let pairingStore: DVTPairingStore
    private let codeDelivery: any DVTPairingCodeDelivery
    private let lock = NSLock()
    private var cancelToken: DVTFFIPairableHostCancel?
    private var countdown: DVTCountdown?
    private var currentCode: DVTPairingCode?
    private var countdownExpired = false
    private var running = false

    init(
        pairingStore: DVTPairingStore,
        codeDelivery: any DVTPairingCodeDelivery = DVTDefaultCodeDelivery()
    ) {
        self.pairingStore = pairingStore
        self.codeDelivery = codeDelivery
    }

    /// Runs one pairing attempt. `onPIN` is invoked on the main
    /// actor each time the FFI hands over the 6-digit code
    /// (normally once). The returned device is already
    /// persisted; the caller does not need to store anything.
    /// Throws `.userCancelled` (user cancelled or the FFI
    /// reported it), `.timedOut` (120 s countdown expired), or
    /// the FFI-mapped error (e.g. `.srpAuthFailed` for a wrong
    /// code, `.pairingRejected` for a refusal).
    func startPairing(
        hostName: String = DVTLoopbackEndpoint.hostname,
        onPIN: @escaping @MainActor (DVTPairingCode) -> Void
    ) async throws -> DVTPairedDevice {
        let alreadyRunning = lock.withLock {
            if running { return true }
            running = true
            return false
        }
        guard !alreadyRunning else { throw DVTError.invalidArgument }

        let token = DVTFFIPairableHostCancel()
        lock.withLock {
            cancelToken = token
            countdownExpired = false
        }
        defer {
            lock.withLock {
                cancelToken = nil
                countdown?.cancel()
                countdown = nil
                running = false
                currentCode?.invalidate()
                currentCode = nil
            }
            Task { await codeDelivery.withdraw() }
        }

        // Countdown: ticks for the UI, signals the cancel token
        // at zero (reported as .timedOut, not .userCancelled).
        let countdown = DVTCountdown(duration: DVTTimeouts.pairingCountdown)
        lock.withLock { self.countdown = countdown }
        countdown.start(
            onTick: { _ in },
            onExpire: { [weak self] in
                guard let self else { return }
                self.lock.withLock { self.countdownExpired = true }
                self.cancel()
            })

        let box = DVTPINCallbackBox { [weak self] pinString in
            guard let self, let code = DVTPairingCode(string: pinString) else { return }
            self.lock.withLock { self.currentCode = code }
            Task { @MainActor in
                await onPIN(code)
                await self.codeDelivery.deliver(code)
            }
        }
        // passRetained, not passUnretained: the accept runs on
        // the FFI runner queue and the 180 s hard backstop may
        // abandon the wait while the accept is still running.
        // The box is released inside the runner closure once
        // the accept actually returns; if the accept never
        // returns, the box leaks (one small allocation) instead
        // of dangling — a use-after-free in the PIN callback
        // would be worse than the leak.
        let context = Unmanaged.passRetained(box).toOpaque()

        let result = try await withDVTTimeout(stage: .pairingAccept) {
            try await DVTFFIRunner.run { () throws -> DVTPairedDevice in
                var outAltIRK = [UInt8](repeating: 0, count: 16)
                var outPeer: UnsafeMutablePointer<RpPairingPeerDeviceC>?
                var outFile: UnsafeMutablePointer<RpPairingFileHandle>?
                let err = hostName.withCString { cName in
                    "Mac17,7".withCString { cModel in
                        outAltIRK.withUnsafeMutableBufferPointer { altPointer in
                            pairable_host_accept_with_options(
                                cName, cModel, 0, false,
                                dvtPairableHostPINCallback, context,
                                token.raw,
                                altPointer.baseAddress,
                                &outPeer, &outFile)
                        }
                    }
                }
                // The accept has returned: balance the
                // passRetained above. (If it never returns, the
                // box leaks rather than dangling — see above.)
                Unmanaged<DVTPINCallbackBox>.fromOpaque(context).release()
                // A cancel that came from the countdown expiry is
                // a timeout, not a user cancellation.
                if let err {
                    let code = err.pointee.code
                    let subCode = err.pointee.sub_code
                    let message: String
                    if let cMessage = err.pointee.message {
                        message = String(cString: cMessage)
                    } else {
                        message = "unknown FFI error"
                    }
                    idevice_error_free(err)
                    let mapped = DVTError.fromFFI(
                        code: code, subCode: subCode,
                        message: message, stage: .pairingAccept)
                    if mapped == .userCancelled,
                       self.lock.withLock({ self.countdownExpired }) {
                        throw DVTError.timedOut(
                            stage: .pairingAccept,
                            after: DVTTimeouts.pairingCountdown)
                    }
                    throw mapped
                }
                guard let outFile else { throw DVTError.invalidArgument }
                let peer = DVTFFIPeerDevice.fromFFI(outPeer)
                let file = DVTFFIPairingFile(raw: outFile)
                // Persist BEFORE returning: the pairing file
                // bytes, the host alt_irk, and the peer identity.
                // M7 order: the old record is only replaced once
                // the new bytes are safely stored (the store's
                // update-or-add keeps the old value on failure).
                let bytes = try file.toSecureBytes()
                defer { bytes.wipe() }
                try self.pairingStore.savePairingFile(bytes)
                try self.pairingStore.saveHostAltIRK(outAltIRK)
                if let peer {
                    try self.pairingStore.savePeerDevice(
                        DVTPairingStore.PeerDevice(
                            udid: peer.udid, model: peer.model,
                            name: peer.name, accountID: peer.accountID))
                }
                return DVTPairedDevice(
                    udid: peer?.udid ?? "",
                    model: peer?.model ?? "",
                    name: peer?.name ?? "",
                    accountID: peer?.accountID ?? "",
                    hostAltIRK: outAltIRK)
            }
        }
        return result
    }

    /// Cancels the running attempt (user pressed Cancel, or the
    /// countdown expired). Signals the FFI cancel token; the
    /// accept returns `CanceledByUser` promptly.
    func cancel() {
        lock.withLock {
            cancelToken?.signal()
            countdown?.cancel()
        }
    }
}

// MARK: - DVTError equality for the cancel/timeout distinction

extension DVTError: Equatable {
    static func == (lhs: DVTError, rhs: DVTError) -> Bool {
        switch (lhs, rhs) {
        case (.userCancelled, .userCancelled): return true
        case (.pairVerifyFailed, .pairVerifyFailed): return true
        case (.srpAuthFailed, .srpAuthFailed): return true
        case (.pairingRejected, .pairingRejected): return true
        case (.malformedPairingData, .malformedPairingData): return true
        case (.hostIdentityMismatch, .hostIdentityMismatch): return true
        case (.dvtServiceNotFound, .dvtServiceNotFound): return true
        case (.developerDiskImageMissing, .developerDiskImageMissing): return true
        case (.developerModeNotEnabled, .developerModeNotEnabled): return true
        case (.versionHandshakeFailed, .versionHandshakeFailed): return true
        case (.tunnelFailed, .tunnelFailed): return true
        case (.vpnUnreachable, .vpnUnreachable): return true
        case (.sessionLost, .sessionLost): return true
        case (.dvtChannelFailed, .dvtChannelFailed): return true
        case (.noPairingRecord, .noPairingRecord): return true
        case (.invalidArgument, .invalidArgument): return true
        case let (.timedOut(lStage, lAfter), .timedOut(rStage, rAfter)):
            return lStage == rStage && lAfter == rAfter
        case let (.underlying(lCode, lSub, lMsg), .underlying(rCode, rSub, rMsg)):
            return lCode == rCode && lSub == rSub && lMsg == rMsg
        default: return false
        }
    }
}
