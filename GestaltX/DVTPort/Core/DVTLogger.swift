// SPDX-License-Identifier: GPL-3.0-only
// DVT logging (audit §3.4 — the log-leak rule).
//
// THE LEAK (verified at the pinned commit c8fff6d7)
// ------------------------------------------------
// - `idevice/src/remote_pairing/rp_pairing_file.rs:92`
//   (`from_bytes`):
//   `debug!("Read dictionary for rppairingfile: {p:#?}")`
//   — the dictionary at that point still contains the
//   `private_key` entry (the 32-byte Ed25519 secret). At Debug
//   level the whole pairing dictionary, private key included,
//   goes into the log.
// - `idevice/src/remote_pairing/mod.rs:460`:
//   `debug!("Received pairingData response: {tlv:#?}")`
//   — the SRP TLV exchange (salt + public key).
//
// MITIGATION (enforced here, not by editing upstream)
// ---------------------------------------------------
// Production initialises the Rust logger at ERROR level with
// file logging disabled, exactly once per process, before any
// FFI call. At that level neither `debug!` site can emit.
// Debug/Trace are available in DEBUG builds only, and even
// there the Swift side never logs pairing bytes, PINs, or full
// pairing dictionaries — the Swift logger below has no API
// that accepts secret material at all.
//
// CI / build-time gate: `FFI/build-xcframework.sh` prints the
// upstream `debug!` sites at build time so a pin move that
// adds more such sites is noticed during review. The level is
// what keeps secrets out of logs; the report is the tripwire.
import Foundation
import IDevice

/// The DVT engine's only logging entry point. Error-level only
/// in production; Debug output is compiled out of Release builds
/// entirely. There is deliberately no `logSecret` / `logData`
/// API: anything that must not be logged cannot be passed here.
enum DVTLogger {
    private static let lock = NSLock()
    private static var configured = false

    /// Configures the Rust-side logger once, before any FFI
    /// call. Production: console ERROR, file DISABLED.
    /// DEBUG builds: console INFO (still never Debug — the
    /// upstream `debug!` sites print key material).
    /// Safe to call repeatedly; only the first call acts.
    static func configure() {
        lock.withLock {
            guard !configured else { return }
            configured = true
        }
#if DEBUG
        _ = idevice_init_logger(IdeviceLogLevelInfo, IdeviceLogLevelDisabled, nil)
#else
        _ = idevice_init_logger(IdeviceLogLevelErrorLevel, IdeviceLogLevelDisabled, nil)
#endif
        // FFI-side TCP-connect timeout (audit §5.3: the only
        // timeout the library applies itself).
        idevice_set_global_timeout(UInt64(DVTTimeouts.ffiGlobalTCPConnect))
    }

    /// Logs an engine error: message + FFI codes only. `detail`
    /// must never contain pairing bytes, PINs, keys, or full
    /// identifiers — use `DVTLogRedaction` for anything that
    /// names a device.
    static func error(_ message: String, detail: String? = nil) {
        if let detail {
            NSLog("[DVT] ERROR: %@ (%@)", message, detail)
        } else {
            NSLog("[DVT] ERROR: %@", message)
        }
    }

    /// Logs a pairing-diagnostic event (fix14, D): bind, connect,
    /// PIN-callback-fired, accept-returned, background-task state.
    /// Available in both builds: the message carries an event
    /// name plus non-secret metadata only (a port, a peer
    /// address, a reason code) — never a PIN, key, pairing byte,
    /// or full identifier. Callers must not pass secret material
    /// here; the API takes a plain string, so the discipline is
    /// at the call site (see `DVTPairingDiagnostics`).
    static func info(_ message: String) {
        NSLog("[DVT] %@", message)
    }

#if DEBUG
    /// Debug-only diagnostic (compiled out of Release builds).
    /// Must still never carry secret material.
    static func debug(_ message: String) {
        NSLog("[DVT] %@", message)
    }
#endif
}
