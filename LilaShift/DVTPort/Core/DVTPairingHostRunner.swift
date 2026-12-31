// SPDX-License-Identifier: GPL-3.0-only
// Split pairable-host FFI runner (fix14, 5.1.1, §7 B/C).
//
// This file is the only place (besides `DVTFFI.swift`) that
// calls the idevice C functions, and the only place that
// drives the split pairing API: `pairable_host_prepare` →
// `pairable_host_set_setup_code` (LilaShift-local patch) →
// `pairable_host_accept_fd`. The engine (`DVTPairableHost`)
// depends on the `DVTPairingHostRunner` protocol, not on this
// class: tests inject a fake that scripts the same calls
// without the xcframework.
//
// LIFETIME
// --------
// `DVTPairingHostHandle` owns the Rust handle: `deinit` frees
// it exactly once with `pairable_host_free`. The handle is
// created by `prepare`, used by at most one `acceptFD`, and
// freed when the attempt drops it — even when the attempt
// times out before any device connects (the old monolithic
// accept had no handle to free at all).
//
// PIN CALLBACK
// ------------
// The callback box follows the old accept's pattern
// (`passRetained`, released when the accept returns; if the
// accept never returns the box leaks one small allocation
// instead of dangling — a use-after-free in the PIN callback
// would be worse). The handler only copies the PIN into a
// `String` and forwards it; it runs on an FFI thread and must
// never block. The code is never logged here.
import Foundation
import IDevice

/// A prepared pairable host: the Rust handle plus everything
/// Swift needs to publish the service itself.
struct DVTPairingPreparation: Sendable {
    let handle: DVTPairingHostHandle
    /// The Bonjour service instance name (the pairing-file
    /// identifier).
    let serviceID: String
    /// The TXT records to publish (`name`, `identifier`,
    /// `authTag`, `model`, `flags`, `ver`, `minVer`).
    let txtRecords: [String: String]
    /// The host's 16-byte altIRK, persisted with the pairing
    /// file on success.
    let hostAltIRK: [UInt8]
}

/// The result of a successful `acceptFD`: the fresh pairing
/// file bytes (wipe after persisting) and the peer identity.
struct DVTPairingAcceptResult: Sendable {
    let pairingFileBytes: DVTSecureBytes
    let peer: DVTPairingStore.PeerDevice?
}

/// The split pairing FFI surface the engine depends on.
protocol DVTPairingHostRunner: Sendable {
    /// Generates a fresh host identity and returns the
    /// publication data. Fast and non-blocking.
    func prepare(
        name: String,
        model: String,
        allowsPinlessPairing: Bool
    ) throws -> DVTPairingPreparation

    /// Presets the 6-digit code the accept will use (fix14,
    /// C). Must be called after `prepare` and before
    /// `acceptFD`; throws `.invalidArgument` unless the code
    /// is six digits (the FFI validates it too).
    func setSetupCode(
        handle: DVTPairingHostHandle,
        code: DVTPairingCode
    ) throws

    /// Runs pair-setup against an already-connected socket.
    /// Blocks (on the FFI runner queue) until pairing
    /// succeeds or fails. `onPIN` is invoked on an FFI thread
    /// each time the library hands over the setup code
    /// (normally once, with the preset code).
    func acceptFD(
        handle: DVTPairingHostHandle,
        fd: Int32,
        onPIN: @escaping @Sendable (String) -> Void
    ) async throws -> DVTPairingAcceptResult
}

/// The Rust `PairableHostHandle`, freed exactly once.
final class DVTPairingHostHandle: @unchecked Sendable {
    var raw: OpaquePointer?
    init(raw: OpaquePointer?) { self.raw = raw }
    deinit { if let raw { pairable_host_free(raw) } }
}

/// Box that carries the Swift PIN handler across the C
/// callback. The handler is `@Sendable` and must only copy the
/// PIN into a `String` and forward it; it runs on an FFI
/// thread and must never block.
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

/// The live split-API runner: calls the idevice FFI.
final class DVTFFIPairingHostRunner: DVTPairingHostRunner, @unchecked Sendable {
    init() {}

    func prepare(
        name: String,
        model: String,
        allowsPinlessPairing: Bool
    ) throws -> DVTPairingPreparation {
        var outHandle: OpaquePointer?
        var outServiceID: UnsafeMutablePointer<CChar>?
        var outTXTData: UnsafeMutablePointer<UInt8>?
        var outTXTLength: UInt = 0
        var outAltIRK = [UInt8](repeating: 0, count: 16)
        let err = name.withCString { cName in
            model.withCString { cModel in
                outAltIRK.withUnsafeMutableBufferPointer { altPointer in
                    pairable_host_prepare(
                        cName, cModel, allowsPinlessPairing,
                        &outHandle, &outServiceID, &outTXTData,
                        &outTXTLength, altPointer.baseAddress)
                }
            }
        }
        try dvtThrowIfFFIError(err, stage: .pairingAccept)
        guard let rawHandle = outHandle else {
            throw DVTError.invalidArgument
        }
        let handle = DVTPairingHostHandle(raw: rawHandle)
        guard let serviceIDPtr = outServiceID else {
            throw DVTError.invalidArgument
        }
        let serviceID = String(cString: serviceIDPtr)
        idevice_string_free(serviceIDPtr)
        guard let txtData = outTXTData, outTXTLength > 0 else {
            throw DVTError.invalidArgument
        }
        defer { idevice_data_free(txtData, outTXTLength) }
        let txtBytes = Data(bytes: txtData, count: Int(outTXTLength))
        guard
            let plist = try? PropertyListSerialization.propertyList(
                from: txtBytes, format: nil),
            let txtRecords = plist as? [String: String]
        else {
            throw DVTError.invalidArgument
        }
        return DVTPairingPreparation(
            handle: handle, serviceID: serviceID,
            txtRecords: txtRecords, hostAltIRK: outAltIRK)
    }

    func setSetupCode(
        handle: DVTPairingHostHandle,
        code: DVTPairingCode
    ) throws {
        guard code.isValid, let raw = handle.raw else {
            throw DVTError.invalidArgument
        }
        let err = code.displayString.withCString { cCode in
            pairable_host_set_setup_code(raw, cCode)
        }
        try dvtThrowIfFFIError(err, stage: .pairingAccept)
    }

    func acceptFD(
        handle: DVTPairingHostHandle,
        fd: Int32,
        onPIN: @escaping @Sendable (String) -> Void
    ) async throws -> DVTPairingAcceptResult {
        guard let raw = handle.raw else {
            throw DVTError.invalidArgument
        }
        let box = DVTPINCallbackBox(handler: onPIN)
        // passRetained, not passUnretained: the accept runs on
        // the FFI runner queue and the backstop may abandon the
        // wait while the accept is still running. The box is
        // released inside the runner closure once the accept
        // actually returns; if it never returns, the box leaks
        // (one small allocation) instead of dangling.
        let context = Unmanaged.passRetained(box).toOpaque()
        return try await DVTFFIRunner.run { () throws -> DVTPairingAcceptResult in
            var outPeer: UnsafeMutablePointer<RpPairingPeerDeviceC>?
            var outFile: OpaquePointer?
            let err = pairable_host_accept_fd(
                raw, fd, dvtPairableHostPINCallback, context,
                &outPeer, &outFile)
            // The accept has returned: balance the passRetained
            // above. (If it never returns, the box leaks rather
            // than dangling — see above.)
            Unmanaged<DVTPINCallbackBox>.fromOpaque(context).release()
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
                throw DVTError.fromFFI(
                    code: code, subCode: subCode,
                    message: message, stage: .pairingAccept)
            }
            guard let outFile else { throw DVTError.invalidArgument }
            let file = DVTFFIPairingFile(raw: outFile)
            let bytes = try file.toSecureBytes()
            let peer = DVTFFIPeerDevice.fromFFI(outPeer)
            return DVTPairingAcceptResult(
                pairingFileBytes: bytes,
                peer: peer.map {
                    DVTPairingStore.PeerDevice(
                        udid: $0.udid, model: $0.model,
                        name: $0.name, accountID: $0.accountID)
                })
        }
    }
}
