// SPDX-License-Identifier: GPL-3.0-only
// Swift side of the idevice FFI (the ONLY file that calls C,
// besides `DVTPairingHostRunner.swift` which drives the split
// pairable-host accept and `DVTPairableHost.swift` which used
// to drive the monolithic one).
//
// THREADING
// ---------
// Every FFI call blocks its thread until the Rust runtime
// finishes (the FFI has no async interface). FFI calls therefore
// NEVER run on the Swift cooperative pool or the main actor:
// they run on one private serial DispatchQueue
// (`com.huami.gestultx.dvt.ffi`), bridged back to async Swift
// with continuations. A Swift-level timeout (`withDVTTimeout`)
// unblocks the waiter but cannot stop the in-flight FFI call;
// the late result is discarded and the handles are freed.
//
// OWNERSHIP
// ---------
// Each Rust heap object is wrapped in a small final class whose
// `deinit` calls the matching `*_free`. Handles are freed in
// reverse creation order on teardown (location simulation ->
// remote server -> RSD handshake -> adapter). The pairing-file
// handle is BORROWED by the tunnel calls (never consumed), so
// the session keeps it alive for the whole session and frees it
// at the end.
//
// The header consumed here is `GestaltX/DVTPort/FFI/IDeviceFFI.h`
// via `import IDevice` (xcframework module). The xcframework is
// built in CI by `.github/scripts/build-idevice-xcframework.sh`
// (see `GestaltX/DVTPort/FFI/README.md`) and linked into the
// GestaltX app target in project.pbxproj (link only, do not embed).
import Foundation
import IDevice

/// The RemotePairing service address on the LocalDevVPN
/// loopback (audit §3.5 / §4.3 Layer B). The default port is
/// 49152, but that port is NOT guaranteed: remotepairingd
/// takes whatever ephemeral port iOS hands it at listener
/// start (ports are handed out in order from 49152), so on a
/// device where the listener started late it answers on a
/// later port and 49152 stays silent. The ecosystem precedent
/// (StikJIT, LocSim, siboot) is to fall back to Bonjour
/// discovery of `_remotepairing._tcp` for the real port;
/// `DVTPairingPortDiscovery` implements that fallback, and a
/// port it validates is recorded here so the probe, the
/// pair-verify and the tunnel create all dial the same
/// endpoint. The validated port is also persisted with the
/// pairing record (`DVTPairingStore`) and seeded back on
/// first use after a launch, so a cold start dials it ahead
/// of the default instead of starting from the default alone
/// and depending on a fresh discovery round. A stale seed
/// costs one fast refused connection: the probe's candidate
/// order always re-tests the default right behind it.
enum DVTLoopbackEndpoint {
    static let host = "10.7.0.1"
    static let port: UInt16 = 49152
    /// Host name this app presents to the device in pairing
    /// (used when generating a pairing file and in the
    /// RemotePairing client hello).
    static let hostname = "LilaShift"

    private static let discoveredPortLock = NSLock()
    private static var discoveredPort: UInt16?
    private static var seededPersistedPort = false

    /// The port the engine actually dials: the discovered
    /// port once discovery has validated one, else the
    /// default. On first use after a launch the persisted
    /// record of the last validated port seeds the override
    /// (see the type comment); a seed is only ever a dial
    /// candidate — the probe validates an answer before
    /// pair-verify relies on it, exactly as with a port
    /// discovered in this process.
    static var effectivePort: UInt16 {
        discoveredPortLock.withLock {
            if discoveredPort == nil, !seededPersistedPort {
                seededPersistedPort = true
                if let persisted = (try? DVTPairingStore().loadVerifiedServicePort()) ?? nil,
                   persisted != port {
                    discoveredPort = persisted
                }
            }
            return discoveredPort ?? port
        }
    }

    /// Records a port that discovery found AND the loopback
    /// probe validated (something answered there through the
    /// tunnel). Callers must not record an unprobed port.
    /// The record is persisted at the same moment, so the
    /// next cold start seeds from it; persistence is a hint
    /// for the dial order, never pairing material, so a
    /// Keychain failure here must not fail the probe — the
    /// in-memory record still stands for this process.
    static func noteDiscoveredPort(_ candidate: UInt16) {
        guard candidate != port else { return }
        discoveredPortLock.withLock { discoveredPort = candidate }
        try? DVTPairingStore().saveVerifiedServicePort(candidate)
    }

    /// Drops the override (tests, and any future "forget"
    /// flow that must return the engine to first principles),
    /// in memory and in the persisted record alike.
    static func resetDiscoveredPort() {
        discoveredPortLock.withLock { discoveredPort = nil }
        try? DVTPairingStore().deleteVerifiedServicePort()
    }
}

/// One-time FFI setup: logger (error level in production) +
/// FFI TCP-connect timeout. Safe to call repeatedly.
enum DVTFFIBridge {
    static func configure() {
        DVTLogger.configure()
    }
}

// MARK: - Handle wrappers (one Rust object each, freed in deinit)

// The FFI header declares the handle types as opaque structs
// (`typedef struct RpPairingFileHandle RpPairingFileHandle;`
// etc. — incomplete types with no fields). Swift imports a
// pointer to an incomplete struct as `OpaquePointer`, and the
// type name itself is NOT visible in Swift at all — writing
// `UnsafeMutablePointer<RpPairingFileHandle>` fails with
// "Cannot find type 'RpPairingFileHandle' in scope" (Tests #554;
// same symptom as SDL_Window in Swift Forums #28265, whose
// answer is exactly this: use OpaquePointer). So every handle
// below is stored as `OpaquePointer?`, and every `Foo **`
// out-parameter is passed as `&handle` where `handle` is
// `OpaquePointer?` (which Swift passes as
// `UnsafeMutablePointer<OpaquePointer?>`). `idevice_sockaddr`
// is opaque the same way (see `dvtWithLoopbackSockaddr`).

final class DVTFFIPairingFile: @unchecked Sendable {
    var raw: OpaquePointer?
    init(raw: OpaquePointer?) { self.raw = raw }
    deinit { if let raw { rp_pairing_file_free(raw) } }
}

final class DVTFFIAdapter: @unchecked Sendable {
    var raw: OpaquePointer?
    init(raw: OpaquePointer?) { self.raw = raw }
    deinit { if let raw { adapter_free(raw) } }
}

final class DVTFFIRSDHandshake: @unchecked Sendable {
    var raw: OpaquePointer?
    init(raw: OpaquePointer?) { self.raw = raw }
    deinit { if let raw { rsd_handshake_free(raw) } }
}

final class DVTFFIRemoteServer: @unchecked Sendable {
    var raw: OpaquePointer?
    init(raw: OpaquePointer?) { self.raw = raw }
    deinit { if let raw { remote_server_free(raw) } }
}

final class DVTFFILocationSimulation: @unchecked Sendable {
    var raw: OpaquePointer?
    init(raw: OpaquePointer?) { self.raw = raw }
    deinit { if let raw { location_simulation_free(raw) } }
}

final class DVTFFIPairableHostCancel: @unchecked Sendable {
    var raw: OpaquePointer?
    init() { raw = pairable_host_cancel_new() }
    func signal() { if let raw { pairable_host_cancel_signal(raw) } }
    deinit { if let raw { pairable_host_cancel_free(raw) } }
}

// MARK: - FFI error plumbing

/// Reads an `IdeviceFfiError*` (NULL on success) into a
/// `DVTError`, freeing the error struct. The message is the
/// Rust `Debug` rendering (variant name first); it never
/// contains key material.
func dvtThrowIfFFIError(
    _ err: UnsafeMutablePointer<IdeviceFfiError>?,
    stage: DVTStage
) throws {
    guard let err else { return }
    let code = err.pointee.code
    let subCode = err.pointee.sub_code
    let message: String
    if let cMessage = err.pointee.message {
        message = String(cString: cMessage)
    } else {
        message = "unknown FFI error"
    }
    idevice_error_free(err)
    throw DVTError.fromFFI(code: code, subCode: subCode, message: message, stage: stage)
}

/// Runs a blocking FFI body on the private serial FFI queue.
/// The caller wraps this in `withDVTTimeout` for the stage
/// budget; a timeout abandons the waiter, not the call.
enum DVTFFIRunner {
    static let queue = DispatchQueue(
        label: "com.huami.gestultx.dvt.ffi", qos: .userInitiated)

    static func run<T: Sendable>(
        _ body: @escaping @Sendable () throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    continuation.resume(returning: try body())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

// MARK: - Pairing-file bytes through the FFI

extension DVTFFIPairingFile {
    /// Parses pairing-file bytes into a handle. The bytes are
    /// read synchronously and the caller's `DVTSecureBytes`
    /// should be wiped right after this returns.
    static func fromBytes(_ bytes: DVTSecureBytes) throws -> DVTFFIPairingFile {
        var handle: OpaquePointer?
        try bytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else {
                throw DVTError.invalidArgument
            }
            let err = rp_pairing_file_from_bytes(
                base.assumingMemoryBound(to: UInt8.self),
                UInt(raw.count),
                &handle)
            try dvtThrowIfFFIError(err, stage: .pairVerify)
        }
        guard let handle else { throw DVTError.invalidArgument }
        return DVTFFIPairingFile(raw: handle)
    }

    /// Generates a fresh pairing file for `hostname`. Used only
    /// when no record exists yet (first pairing). The returned
    /// handle's bytes must be persisted immediately.
    static func generate(hostname: String) throws -> DVTFFIPairingFile {
        var handle: OpaquePointer?
        let err = hostname.withCString { cHostname in
            rp_pairing_file_generate(cHostname, &handle)
        }
        try dvtThrowIfFFIError(err, stage: .pairingAccept)
        guard let handle else { throw DVTError.invalidArgument }
        return DVTFFIPairingFile(raw: handle)
    }

    /// Serialises the handle back to bytes. MUST be called after
    /// any FFI call that may have updated the file in place
    /// (`tunnel_create_rppairing`, `rppairing_pair_network`),
    /// and the result re-persisted — even when no pair-setup
    /// ran, so a future library change cannot silently lose an
    /// update. The returned container must be wiped after the
    /// Keychain write.
    func toSecureBytes() throws -> DVTSecureBytes {
        guard let raw else { throw DVTError.invalidArgument }
        var outData: UnsafeMutablePointer<UInt8>?
        var outLength: UInt = 0
        let err = rp_pairing_file_to_bytes(raw, &outData, &outLength)
        try dvtThrowIfFFIError(err, stage: .pairVerify)
        guard let outData, outLength > 0 else { throw DVTError.invalidArgument }
        defer { idevice_data_free(outData, outLength) }
        let bytes = [UInt8](UnsafeBufferPointer(start: outData, count: Int(outLength)))
        return DVTSecureBytes(bytes)
    }
}

// MARK: - Peer device identity (no secrets)

/// The device identity learned from a pair-setup, with the
/// FFI struct freed after copying the strings out.
struct DVTFFIPeerDevice: Sendable {
    let accountID: String
    let altIRK: [UInt8]
    let model: String
    let name: String
    let udid: String

    static func fromFFI(_ pointer: UnsafeMutablePointer<RpPairingPeerDeviceC>?) -> DVTFFIPeerDevice? {
        guard let pointer else { return nil }
        defer { rppairing_peer_device_free(pointer) }
        let value = pointer.pointee
        func string(_ p: UnsafeMutablePointer<CChar>?) -> String {
            guard let p else { return "" }
            return String(cString: p)
        }
        // A C `uint8_t[16]` member imports as a 16-element
        // tuple, not an Array; copy it out through raw bytes.
        let altIRK = withUnsafeBytes(of: value.alt_irk) { Array($0) }
        return DVTFFIPeerDevice(
            accountID: string(value.account_id),
            altIRK: altIRK,
            model: string(value.model),
            name: string(value.name),
            udid: string(value.udid))
    }
}

// MARK: - Loopback sockaddr

/// Builds a `sockaddr_in` for 10.7.0.1 on the endpoint's
/// effective port (49152, or the discovered port once
/// `DVTPairingPortDiscovery` has validated one) and calls
/// `body` with its address as an opaque pointer. `idevice_sockaddr`
/// is an opaque struct in the FFI header (`typedef struct
/// idevice_sockaddr idevice_sockaddr;`, header line 123), so
/// Swift sees it as `OpaquePointer`, not as a rebindable
/// struct type (Tests #554: `withMemoryRebound(to:
/// idevice_sockaddr.self, ...)` fails with "Cannot find type
/// 'idevice_sockaddr' in scope"). The bytes passed are still
/// exactly the `sockaddr_in` above; only the Swift spelling
/// changed.
func dvtWithLoopbackSockaddr<T>(
    _ body: (OpaquePointer, idevice_socklen_t) throws -> T
) rethrows -> T {
    var sin = sockaddr_in()
    sin.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    sin.sin_family = sa_family_t(AF_INET)
    sin.sin_port = DVTLoopbackEndpoint.effectivePort.bigEndian
    sin.sin_addr = in_addr(s_addr: inet_addr(DVTLoopbackEndpoint.host))
    return try withUnsafePointer(to: &sin) { pointer in
        try body(OpaquePointer(pointer), idevice_socklen_t(MemoryLayout<sockaddr_in>.size))
    }
}
