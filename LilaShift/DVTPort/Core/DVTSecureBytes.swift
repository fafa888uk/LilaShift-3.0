// SPDX-License-Identifier: GPL-3.0-only
// Secure byte handling + log redaction (audit §3.4).
//
// RULES (non-negotiable)
// ---------------------
// 1. Pairing-file bytes contain an Ed25519 private key in the
//    clear. They are ONLY ever held as `DVTSecureBytes`, ONLY
//    ever passed to the FFI by pointer, and are zeroed as soon
//    as the FFI call returns (`wipe()` + `deinit`).
// 2. Pairing bytes NEVER touch the filesystem (no Documents, no
//    tmp files, no exports, no sharing, no AirDrop). Storage is
//    Keychain device-only (`DVTPairingStore`).
// 3. The 6-digit pairing code lives ONLY in memory, only for the
//    pairing attempt, and is never logged or persisted.
// 4. NOTHING secret is ever logged: no pairing bytes, no private
//    keys, no PINs, no full pairing dictionaries. Logs carry at
//    most a redacted UDID (first 4 + last 4 characters) and
//    error codes.
// 5. Zeroing is best-effort: Swift `Data` may copy on write, so
//    `wipe()` zeroes every copy this container owns, but cannot
//    prove no other copy exists. The guarantee that matters is
//    structural: secrets never go to disk or to logs.
import Foundation

/// A byte buffer that zeroes its contents when wiped or
/// deallocated. Use for RPPairing file bytes and any other
/// key material that must cross the FFI boundary.
final class DVTSecureBytes: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: [UInt8]
    private var wiped = false

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    init(_ data: Data) {
        self.bytes = [UInt8](data)
    }

    deinit {
        wipe()
    }

    var count: Int {
        lock.withLock { bytes.count }
    }

    var isEmpty: Bool {
        lock.withLock { bytes.isEmpty }
    }

    var isWiped: Bool {
        lock.withLock { wiped }
    }

    /// Runs `body` with a pointer to the bytes. The pointer is
    /// only valid inside `body`. Prefer this over copying the
    /// bytes out.
    func withUnsafeBytes<T>(_ body: (UnsafeRawBufferPointer) throws -> T) rethrows -> T {
        try lock.withLock {
            try bytes.withUnsafeBytes { try body($0) }
        }
    }

    /// A copy as `Data`, for Keychain storage only. The caller
    /// must treat the copy as secret and wipe it as soon as the
    /// Keychain call returns.
    func copyAsData() -> Data {
        lock.withLock { Data(bytes) }
    }

    /// Overwrites the bytes with zeroes and marks the container
    /// wiped. Idempotent. Call as soon as the bytes are no
    /// longer needed, and rely on `deinit` as the backstop.
    func wipe() {
        lock.withLock {
            guard !wiped else { return }
            bytes.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { return }
                memset(base, 0, raw.count)
            }
            wiped = true
        }
    }
}

/// The 6-digit pairing code, held as raw ASCII bytes in memory
/// only. Since fix14 (5.1.1) it is created twice in one attempt:
/// first as a preset (`makeRandom()`) at the start, so the user
/// holds it before leaving the app — then the FFI hands the same
/// code back through the PIN callback, which the host checks
/// against the preset (a mismatch is logged as an event, never
/// with the values, and the callback code wins: it is what the
/// device expects). Invalidated the moment pairing ends
/// (success, failure, cancel, or countdown expiry). Never
/// logged, never persisted, never put in a notification body by
/// the engine itself — code delivery (see
/// `DVTPairingCodeDelivery`) is the only place that renders it,
/// and only while the attempt is live.
struct DVTPairingCode: Sendable {
    private var digits: [UInt8]

    /// The six digits as a string, for display only. The
    /// returned string is a copy; the stored bytes stay owned
    /// by this value until `invalidate()` runs.
    var displayString: String {
        String(bytes: digits, encoding: .utf8) ?? "??????"
    }

    var isValid: Bool {
        digits.count == 6 && digits.allSatisfy { ($0 >= 0x30) && ($0 <= 0x39) }
    }

    init?(string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 6,
            trimmed.utf8.allSatisfy({ ($0 >= 0x30) && ($0 <= 0x39) }) else { return nil }
        self.digits = [UInt8](trimmed.utf8)
    }

    /// Generates a fresh random 6-digit code (fix14, C): the
    /// preset code, drawn at the start of a pairing attempt so
    /// the user holds it before leaving the app for Settings.
    /// Same distribution as the upstream draw (`0..<1_000_000`
    /// formatted `%06d`): six independent uniform digits, so
    /// leading zeroes occur exactly as often as upstream.
    /// The code is valid by construction and is never logged or
    /// persisted; it is handed to the FFI with
    /// `pairable_host_set_setup_code` so the device must type
    /// this code, not a different one drawn later.
    static func makeRandom() -> DVTPairingCode {
        var digits: [UInt8] = []
        digits.reserveCapacity(6)
        for _ in 0..<6 {
            digits.append(UInt8.random(in: 0...9) + 0x30)
        }
        return DVTPairingCode(digits: digits)
    }

    private init(digits: [UInt8]) {
        self.digits = digits
    }

    mutating func invalidate() {
        digits.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            memset(base, 0, raw.count)
        }
        digits.removeAll()
    }
}

/// Log redaction helpers. The engine logs errors (codes, stage
/// names, counts) and never secrets. Use these when a diagnostic
/// legitimately needs to name a device.
enum DVTLogRedaction {
    /// `ABCDEF12…` → `ABCD…EF12`. Returns `"?"` for an empty
    /// value and `"<redacted>"` for anything too short to
    /// shorten safely. Never logs a full UDID, serial, or
    /// identifier.
    static func redactedIdentifier(_ value: String) -> String {
        guard !value.isEmpty else { return "?" }
        guard value.count > 8 else { return "<redacted>" }
        return String(value.prefix(4)) + "…" + String(value.suffix(4))
    }

    /// A byte count for a secret, without any content.
    /// e.g. `pairing file: 581 bytes` — length only.
    static func secretLength(_ count: Int) -> String {
        "\(count) bytes"
    }
}
