// SPDX-License-Identifier: GPL-3.0-or-later
//
//  Hotd0g.swift
//  Swift wrapper over the AirBeep hotd0g shim (Hotd0gShim.{h,m}).
//
//  The shim reconnects after an interrupted/invalidated XPC connection and
//  writes files in place with open(O_WRONLY) instead of Foundation's
//  atomic temp-file + rename, which the granted sandbox extension does not
//  always cover. Facet's status-bar and call-tone tools go through it.
//
//  Write hardening aligned with upstream Facet v0.2.6 (2ab2de0): writes no
//  longer truncate on open — the descriptor writer lands every byte first
//  (retrying on EINTR), then ftruncates to the new length and fsyncs, and
//  `writeVerified` adds a byte-for-byte readback with rollback to the
//  previous file state on any failure.
//

import Foundation
import Darwin
import Security

enum Hotd0gError: LocalizedError {
    case xpc(String)
    case access(String)
    case io(String)

    var errorDescription: String? {
        switch self {
        case .xpc(let s): return L("Could not reach the helper service:") + " " + s
        case .access(let s): return L("Could not obtain access:") + " " + s
        case .io(let s): return L("Read/write failed:") + " " + s
        }
    }
}

enum Hotd0g {
    // MARK: - Dictionary helpers

    private static func dict(_ value: Any?) -> [String: Any] {
        if let d = value as? [String: Any] { return d }
        if let d = value as? NSDictionary {
            var out: [String: Any] = [:]
            for (k, v) in d { if let k = k as? String { out[k] = v } }
            return out
        }
        return [:]
    }

    private static func check(_ result: [String: Any]) throws {
        if result["ok"] as? Bool == true { return }
        let stage = result["stage"] as? String ?? "?"
        let detail = result["detail"] as? String ?? "unknown"
        switch stage {
        case "connect", "interrupted", "timeout": throw Hotd0gError.xpc(detail)
        case "open", "read", "write": throw Hotd0gError.io(detail)
        default: throw Hotd0gError.access(detail)
        }
    }

    // MARK: - External sandbox tokens (blobswap / token helper compatibility)

    private static let tokenDefaultsKey = "Facet.sandboxTokens.v1"
    private static let tokenLock = NSLock()
    private static var consumedRoots: Set<String> = []
    /// Roots the shim already granted in this process. A sandbox
    /// extension can only be consumed once; re-granting the same
    /// root (PlistStore grants Library on every read and write)
    /// made the second consume fail with "the sandbox extension
    /// could not be consumed" even though access was already held.
    private static var grantedRoots: Set<String> = []
    private static var lastConsumedSignature: Int?

    static var activeTokenPaths: [String] {
        tokenLock.lock()
        defer { tokenLock.unlock() }
        return consumedRoots.sorted()
    }

    // MARK: Token persistence (keychain)
    //
    // Sandbox tokens are reusable access credentials, so they live
    // in the data-protection keychain — device-only, like every
    // other credential in this codebase — not in UserDefaults
    // (audit R2-03). Older builds kept them in UserDefaults; the
    // first read migrates them over, and the plaintext copy is
    // removed once the keychain copy verifies by read-back.

    private static let tokenKeychainService = "com.fafa.lilashift.aurora.hotd0g"
    private static let tokenKeychainAccount = "sandbox-tokens-v1"

    private static func tokenKeychainQuery() -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: tokenKeychainService,
         kSecAttrAccount: tokenKeychainAccount, kSecAttrSynchronizable: false,
         kSecUseDataProtectionKeychain: true]
    }

    private static func readKeychainTokens() -> [String]? {
        var query = tokenKeychainQuery()
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
              let data = found as? Data,
              let tokens = try? JSONDecoder().decode([String].self, from: data) else { return nil }
        return tokens
    }

    @discardableResult
    private static func writeKeychainTokens(_ tokens: [String]) -> Bool {
        guard let data = try? JSONEncoder().encode(tokens) else { return false }
        SecItemDelete(tokenKeychainQuery() as CFDictionary)
        var add = tokenKeychainQuery()
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecValueData] = data
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return false }
        return readKeychainTokens() == tokens
    }

    private static func storeTokenStrings(_ tokens: [String]) {
        if writeKeychainTokens(tokens) {
            UserDefaults.standard.removeObject(forKey: tokenDefaultsKey)
        } else {
            // Keychain unavailable (for example a locked device):
            // keep the legacy copy rather than losing working
            // tokens; the next successful write completes the
            // migration.
            UserDefaults.standard.set(tokens, forKey: tokenDefaultsKey)
        }
    }

    static var savedTokenStrings: [String] {
        if let tokens = readKeychainTokens() { return tokens }
        let legacy = UserDefaults.standard.stringArray(forKey: tokenDefaultsKey) ?? []
        if !legacy.isEmpty { storeTokenStrings(legacy) }
        return legacy
    }

    private static func extractPath(from token: String) -> String? {
        let parts = token.split(separator: ";")
        guard let last = parts.last else { return nil }
        let path = String(last).trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/") ? path : nil
    }

    private static func normalizePath(_ path: String) -> String {
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        if p.hasPrefix("/var/") { p = "/private" + p }
        // Sandbox-extension tokens carry a downcased path, so a
        // token for Containers/Data/Application extracts as
        // .../containers/data/application and never matched the
        // real-case target in coverage checks. Canonicalise the
        // known hotd0g roots (coverage only; the token string
        // itself is never altered, its MAC covers the remainder).
        let knownRoots = [
            "/private/var/mobile/containers/data/application":
                "/private/var/mobile/Containers/Data/Application",
            "/private/var/mobile/containers":
                "/private/var/mobile/Containers",
            "/private/var/mobile/library": "/private/var/mobile/Library",
            "/private/var/mobile/media": "/private/var/mobile/Media",
        ]
        let lowered = p.lowercased()
        for (downcased, canonical) in knownRoots {
            if lowered == downcased { return canonical }
            if lowered.hasPrefix(downcased + "/") {
                return canonical + String(p.dropFirst(downcased.count))
            }
        }
        return p
    }

    /// Extract sandbox-extension tokens from arbitrary pasted text.
    /// The hotd0g/blobswap Token copy can arrive wrapped across
    /// lines, space- or pipe-separated, quoted, or with labels
    /// around it; the old newline-only split then handed the
    /// kernel a mangled string and reported "no valid token" for
    /// a complete token. A token is a 64-hex MAC followed by
    /// semicolon fields ending in an absolute path.
    ///
    /// Matching runs per whitespace-separated segment first: the
    /// helper hands over one token per root (Application, Media,
    /// Library), pasted side by side, and flattening the whole
    /// input before matching glued the second token's MAC onto
    /// the first token's path (the path charset excludes
    /// whitespace, but flattened text has none), so the first
    /// match swallowed every following token and only one root
    /// was ever consumed. Flattening survives only as a fallback
    /// for a single token wrapped across lines.
    static func extractTokens(from raw: String) -> [String] {
        let pattern = "[0-9a-fA-F]{64}(?:;[^;\\s\"'|,]+)+;/[^\\s\"'|,]+"
        var found: [String] = []
        if let regex = try? NSRegularExpression(pattern: pattern) {
            func collect(in text: String) {
                let range = NSRange(text.startIndex..., in: text)
                for match in regex.matches(in: text, range: range) {
                    if let r = Range(match.range, in: text) {
                        let token = String(text[r])
                        if !found.contains(token) { found.append(token) }
                    }
                }
            }
            let segments = raw
                .replacingOccurrences(of: "\u{00A0}", with: " ")
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
            for segment in segments {
                collect(in: segment)
            }
            if found.isEmpty {
                collect(in: segments.joined())
            }
        }
        // A label glued after the path (whitespace was flattened)
        // pollutes the last field; also offer the token truncated
        // at a known root so the kernel sees the exact string.
        var variants: [String] = []
        for token in found {
            variants.append(token)
            let lowered = token.lowercased()
            for root in ["/private/var/mobile/containers/data/application",
                         "/private/var/mobile/containers",
                         "/private/var/mobile/library",
                         "/private/var/mobile/media",
                         "/var/mobile/containers/data/application",
                         "/var/mobile/library", "/var/mobile/media"] {
                if let r = lowered.range(of: ";" + root),
                   r.upperBound < lowered.endIndex {
                    let cut = token.index(token.startIndex,
                                          offsetBy: lowered.distance(
                                            from: lowered.startIndex, to: r.upperBound))
                    let truncated = String(token[..<cut])
                    if !variants.contains(truncated) { variants.append(truncated) }
                }
            }
        }
        found = variants
        if found.isEmpty {
            // Fall back to the original line split for any token
            // shape the pattern does not recognise.
            found = raw.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        return found
    }

    static func hasTokenCoverage(for path: String) -> Bool {
        if isUnsandboxed { return true }
        let target = normalizePath(path)
        tokenLock.lock()
        let roots = consumedRoots
        tokenLock.unlock()
        for root in roots {
            if target == root || target.hasPrefix(root + "/") {
                return true
            }
        }
        return false
    }

    /// Consumes any previously saved external sandbox tokens on launch.
    ///
    /// 60000006 fix: the consumed-set signature used to be latched
    /// BEFORE any token was actually consumed, so a first call in
    /// which every consume failed (e.g. all tokens stale after a
    /// reboot, or a transient kernel refusal) poisoned the rest of
    /// the process — every later call short-circuited on `already`
    /// and never retried. Now the signature is
    /// latched only after at least one token consumed
    /// successfully; a fully failed pass leaves it unset so the
    /// next caller retries for real. `force` lets a caller (the
    /// home token/certificate recheck) bypass the latch once and
    /// re-attempt consumption of the same saved set.
    @discardableResult
    static func consumeSavedTokens(force: Bool = false) -> [String] {
        let saved = savedTokenStrings
        guard !saved.isEmpty else { return [] }
        // Consuming the same token twice fails in the kernel, so
        // only re-consume when the saved set actually changed
        // (new import, or first call in this process).
        var hasher = Hasher()
        for raw in saved { hasher.combine(raw) }
        let signature = hasher.finalize()
        tokenLock.lock()
        let already = !force && lastConsumedSignature == signature
        let current = consumedRoots.sorted()
        tokenLock.unlock()
        if already { return current }
        var okRoots: Set<String> = []
        // Each consume goes through the timed shim wrapper
        // (60000017): one stalled consume must not park the
        // caller forever, and a whole pass gets a total budget —
        // tokens past the budget stay unconsumed and the pass
        // reports partial success instead of hanging.
        let passDeadline = Date().addingTimeInterval(20)
        consumeLoop: for raw in saved {
            for tok in extractTokens(from: raw) {
                if Date() > passDeadline { break consumeLoop }
                let fd = timedShimCall("consume token", timeout: 8) {
                    hd_consume_token(tok)
                }
                if let fd, fd >= 0, let p = extractPath(from: tok) {
                    okRoots.insert(normalizePath(p))
                }
            }
        }
        tokenLock.lock()
        consumedRoots.formUnion(okRoots)
        // Latch only on real success: an all-failed pass must not
        // suppress retries for the rest of this process.
        if !okRoots.isEmpty { lastConsumedSignature = signature }
        let all = consumedRoots.sorted()
        tokenLock.unlock()
        return all
    }

    /// Parses one or more newline-separated sandbox-extension tokens (e.g. copied
    /// from YangJiiii/blobswap), consumes them immediately, and persists valid ones.
    /// `candidates` counts well-formed tokens found in the text: a
    /// well-formed token the kernel still rejects is almost always
    /// a stale token minted before the last reboot (the helper
    /// keeps showing the old token under "Ready to Active"), not a
    /// copy error, and the UI must say so instead of blaming the
    /// paste. `lastErrno` carries the kernel's reason.
    @discardableResult
    static func importTokens(_ raw: String)
        -> (consumed: Int, paths: [String], candidates: Int, lastErrno: Int32) {
        let candidates = extractTokens(from: raw)
        var lastErrno: Int32 = 0

        var validTokens = savedTokenStrings
        var consumedCount = 0
        var addedPaths: [String] = []

        // Whole-pass budget (60000020 audit): the same
        // 20-second cap consumeSavedTokens already had.
        // Candidates past the budget stay unconsumed; the
        // caller sees them as not consumed rather than
        // hanging on a long paste.
        let passDeadline = Date().addingTimeInterval(20)
        for tok in candidates {
            if Date() > passDeadline { break }
            let fd = timedShimCall("consume token", timeout: 8) {
                hd_consume_token(tok)
            }
            if let fd, fd >= 0 {
                consumedCount += 1
                if let p = extractPath(from: tok) {
                    let norm = normalizePath(p)
                    tokenLock.lock()
                    consumedRoots.insert(norm)
                    tokenLock.unlock()
                    addedPaths.append(norm)
                }
                if !validTokens.contains(tok) {
                    validTokens.append(tok)
                }
            } else {
                // The consume now runs on the wrapper's thread, so
                // this thread's errno is not the kernel's answer;
                // EIO stands in as "the consume did not succeed".
                lastErrno = EIO
            }
        }
        if consumedCount > 0 {
            storeTokenStrings(validTokens)
            // The core access layer caches its failure verdicts
            // briefly; a fresh token changes the inputs, so those
            // verdicts must not be replayed against it (D-08).
            // DeviceAccessProvider lives in the app process only
            // (GestaltManager.swift is not compiled into the
            // widget extension, which holds no verdict cache of
            // its own), so the invalidation is app-only — the
            // same guard BadgeStore.swift uses for its app-only
            // sections.
            #if !WIDGET_EXTENSION
            DeviceAccessProvider.invalidateCachedAccessVerdicts()
            #endif
        }
        return (consumedCount, addedPaths, candidates.count, lastErrno)
    }

    // MARK: - Clipboard auto-import recognition

    /// Verdict for clipboard text that may hold a freshly minted
    /// blobswap token. Pure and side-effect free so it is unit
    /// testable; the caller decides whether to import or prompt.
    enum ClipboardTokenVerdict: Equatable {
        /// Ordinary clipboard content — stay silent.
        case none
        /// Looks like a token but is malformed (truncated copy,
        /// missing sandbox class or container path).
        case invalid(reason: String)
        /// Every recognised token is already saved — stay silent.
        case duplicate
        /// New well-formed token(s) ready to import silently.
        case ready(tokens: [String])
    }

    /// A token counts as well-formed for auto-import only when it
    /// carries the sandbox read-write class and a Containers/Data
    /// path; anything looser risks importing random hex strings
    /// the user copied for other reasons.
    static func isWellFormedSandboxToken(_ token: String) -> Bool {
        let lowered = token.lowercased()
        guard lowered.contains("com.apple.app-sandbox.read-write") else {
            return false
        }
        guard lowered.contains("/private/var/mobile/containers/data/")
                || lowered.contains("/var/mobile/containers/data/") else {
            return false
        }
        let fields = token.split(separator: ";")
        guard fields.count >= 4, let mac = fields.first,
              mac.count == 64,
              mac.allSatisfy({ $0.isHexDigit }) else { return false }
        return extractPath(from: token) != nil
    }

    static func clipboardTokenVerdict(
        _ raw: String?, saved: [String]
    ) -> ClipboardTokenVerdict {
        guard let raw,
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return .none }
        let lowered = raw.lowercased()
        let tokenLike = lowered.contains("com.apple.app-sandbox")
            || lowered.contains("containers/data")
        let candidates = extractTokens(from: raw)
            .filter { isWellFormedSandboxToken($0) }
        if candidates.isEmpty {
            // Only complain when the clipboard clearly aimed at a
            // token; ordinary text must never raise a prompt.
            return tokenLike
                ? .invalid(reason: "truncated-or-malformed")
                : .none
        }
        let fresh = candidates.filter { !saved.contains($0) }
        if fresh.isEmpty { return .duplicate }
        return .ready(tokens: fresh)
    }

    static func clearImportedTokens() {
        SecItemDelete(tokenKeychainQuery() as CFDictionary)
        UserDefaults.standard.removeObject(forKey: tokenDefaultsKey)
        tokenLock.lock()
        consumedRoots.removeAll()
        lastConsumedSignature = nil
        tokenLock.unlock()
        // grantedRoots stays: extensions already consumed in this
        // process cannot be un-consumed, access is still held.
        // App-only cache invalidation: see importTokens (the
        // widget extension compiles this file without
        // DeviceAccessProvider and keeps no verdict cache).
        #if !WIDGET_EXTENSION
        DeviceAccessProvider.invalidateCachedAccessVerdicts()
        #endif
    }

    // MARK: - Connection

    @discardableResult
    static func connect() -> Bool {
        if !activeTokenPaths.isEmpty { return true }
        guard let result = timedShimCall("connect", timeout: 8, {
            dict(hd_connect())
        }) else { return false }
        return result["ok"] as? Bool == true
    }

    /// True when the binary carries the TrollStore no-sandbox entitlement, so
    /// every system path is reachable with a plain syscall and hotd0g's XPC
    /// grant dance is unnecessary. Probed once against a directory no sandboxed
    /// app can open and no hotd0g token ever covers, so token order can't fool it.
    ///
    /// The probe path is `/private/var/mobile` itself — NOT one of
    /// its children. This used to probe `.../Media` on the theory
    /// that "no hotd0g token ever covers" it, but the token helper
    /// issues exactly three tokens and Media is one of them
    /// (60000009, F-01): after the Media token was consumed, the
    /// probe opened successfully and the process was misjudged
    /// unsandboxed for its whole lifetime — `grant()` then returned
    /// early for every path and the access tier was pinned to
    /// `.unsandboxed`, silencing every token-tier failure message.
    /// A consumed child extension never grants its parent, so the
    /// parent directory is a token-proof probe.
    static let isUnsandboxed: Bool = {
        let fd = open("/private/var/mobile", O_RDONLY | O_DIRECTORY)
        if fd >= 0 { close(fd); return true }
        return false
    }()

    private static func recordGranted(_ target: String) {
        tokenLock.lock()
        grantedRoots.insert(target)
        tokenLock.unlock()
    }

    /// True when the directory can already be opened, i.e. an
    /// extension for it was consumed earlier in this process
    /// (by the shim, a token, or another tool) even if no root
    /// was recorded here.
    private static func isAccessibleDirectory(_ path: String) -> Bool {
        let fd = open(path, O_RDONLY | O_DIRECTORY)
        if fd >= 0 { close(fd); return true }
        return false
    }

    /// Result holder for `timedShimCall`. Declared at type level:
    /// Swift forbids nested types inside generic functions.
    private final class ShimCallResultBox<T>: @unchecked Sendable {
        var result: T?
    }

    /// Runs one shim C entry point on a background thread and
    /// waits at most `timeout` seconds for its value; nil means
    /// the wait timed out. The C entry points cannot be
    /// cancelled: when the shim/XPC channel stalls (seen on iOS
    /// 27.3.1, where the call simply never returns), a caller on
    /// the calling thread blocks forever — for the wallet that
    /// meant the scan never finished, `busy` never reset, and the
    /// busy overlay swallowed every tap until the app was killed.
    /// On timeout the caller falls back / reports as usual; the
    /// parked thread is abandoned inside the C call and a later
    /// call retries on a fresh thread. The success path is
    /// unchanged: the call's own value is returned as-is.
    ///
    /// 60000017: this used to exist only for the two grant entry
    /// points; the CarPlay / one-click-restore device hangs
    /// proved every other shim entry (read, write, token consume,
    /// connect, file flags, signing info) stalls the same way, so
    /// the wrapper is now generic and every shim call goes
    /// through it.
    private static func timedShimCall<T>(
        _ label: String, timeout: TimeInterval,
        _ call: @escaping @Sendable () -> T
    ) -> T? {
        let box = ShimCallResultBox<T>()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            box.result = call()
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            FacetLog.shared.append(
                "[access] \(label) timed out after \(Int(timeout))s; thread abandoned")
            return nil
        }
        return box.result
    }

    // MARK: - 4097 / interrupted: reconnect once + signature diagnosis

    /// When the VoiceShortcuts XPC connection is interrupted
    /// (NSCocoaErrorDomain 4097), the shim's hd_connect already
    /// rebuilds the connection on the next call — what was
    /// missing is the policy around it (3106 v3.2.14 / Erosion-CN
    /// v1.0.19 route plan): record the failure, reset and
    /// reconnect ONCE, then retry the grant; never loop. A
    /// successful grant re-arms the guard, so a later, separate
    /// interruption gets its own single reconnect.
    private static let reconnectGuardLock = NSLock()
    private static var lastInterruptedFailureAt: Date?
    private static var reconnectAttemptsSinceSuccess = 0
    private static var totalReconnectAttempts = 0

    // MARK: - 4097 circuit breaker (line I2, 2-23)

    /// On top of the reconnect-once guard and the four-way
    /// diagnosis: repeated 4097/interrupted failures trip a
    /// breaker. While it is open, grants fail fast, background
    /// scans must stop (they poll `circuitBreakerBlocksWork`),
    /// and one targeted alert is logged + posted per trip.
    static let circuitBreakerThreshold = 3
    static let circuitBreakerCooldown: TimeInterval = 120
    static let circuitBreakerTrippedNotification = Notification.Name("lila.hotd0g.circuitBreakerTripped")
    private static var breakerFailureCount = 0
    private static var breakerTrippedUntil: Date?
    private static var breakerTripCount = 0

    static var circuitBreakerTripCount: Int {
        reconnectGuardLock.lock(); defer { reconnectGuardLock.unlock() }
        return breakerTripCount
    }

    /// True while the breaker is inside its cooldown: grants fail
    /// fast and background scanning callers must stop.
    static var circuitBreakerBlocksWork: Bool {
        reconnectGuardLock.lock(); defer { reconnectGuardLock.unlock() }
        if let until = breakerTrippedUntil {
            if until > Date() { return true }
            breakerTrippedUntil = nil; breakerFailureCount = 0
        }
        return false
    }

    private static func record4097FailureForBreaker() {
        reconnectGuardLock.lock()
        breakerFailureCount += 1
        let shouldTrip = breakerFailureCount >= circuitBreakerThreshold && breakerTrippedUntil == nil
        if shouldTrip {
            breakerTrippedUntil = Date().addingTimeInterval(circuitBreakerCooldown)
            breakerTripCount += 1
        }
        reconnectGuardLock.unlock()
        if shouldTrip {
            // Targeted alert: one log line + one notification per
            // trip, not one per failure.
            FacetLog.shared.append(
                "[access] 4097 circuit breaker tripped after \(circuitBreakerThreshold) interrupted failures; cooling down \(Int(circuitBreakerCooldown))s, background scans stopped")
            NotificationCenter.default.post(name: circuitBreakerTrippedNotification, object: nil)
        }
    }

    /// Most recent 4097/interrupted grant failure, for diagnostics.
    static var lastInterruptionFailureDate: Date? {
        reconnectGuardLock.lock()
        defer { reconnectGuardLock.unlock() }
        return lastInterruptedFailureAt
    }

    /// Total reconnects performed by the guard in this process.
    static var reconnectAttemptCount: Int {
        reconnectGuardLock.lock()
        defer { reconnectGuardLock.unlock() }
        return totalReconnectAttempts
    }

    private static func isInterruptedGrantFailure(_ result: [String: Any]) -> Bool {
        let stage = result["stage"] as? String ?? ""
        let detail = result["detail"] as? String ?? ""
        return stage == "interrupted" || detail.contains("4097")
    }

    /// Records an interrupted failure and, if the guard has not
    /// already spent its one reconnect since the last successful
    /// grant, resets the connection via hd_connect (which drops
    /// an interrupted connection and rebuilds it). Returns true
    /// when the caller should retry its grant exactly once.
    private static func reconnectOnceAfterInterruption() -> Bool {
        record4097FailureForBreaker()
        reconnectGuardLock.lock()
        lastInterruptedFailureAt = Date()
        guard reconnectAttemptsSinceSuccess == 0 else {
            reconnectGuardLock.unlock()
            FacetLog.shared.append(
                "[access] interrupted grant: reconnect already spent, not retrying")
            return false
        }
        reconnectAttemptsSinceSuccess += 1
        totalReconnectAttempts += 1
        reconnectGuardLock.unlock()
        FacetLog.shared.append(
            "[access] interrupted grant: resetting the connection once and retrying")
        return connect()
    }

    private static func noteGrantSuccessForReconnectGuard() {
        reconnectGuardLock.lock()
        reconnectAttemptsSinceSuccess = 0
        breakerFailureCount = 0
        reconnectGuardLock.unlock()
    }

    /// The four 4097 signature failure shapes (3106 v3.2.14
    /// diagnostic categories). Classification uses ONLY fields
    /// the existing diagnostics already produce: the failure
    /// detail string and hd_signing_info's applicationIdentifier
    /// / bundleMismatch. Anything the fields cannot prove falls
    /// back to `serviceUnresponsive` — no invented evidence.
    enum Hotd0g4097Diagnosis: String {
        case machLookupDenied
        case missingApplicationIdentifier
        case bundleIDMismatch
        case serviceUnresponsive

        var message: String {
            switch self {
            case .machLookupDenied:
                return L("The sandbox denied the lookup of the VoiceShortcuts service (mach-lookup). Check the signing entitlements and that the app is not running inside a host sandbox such as LiveContainer.")
            case .missingApplicationIdentifier:
                return L("The signature carries no application-identifier, so the VoiceShortcuts service will not answer. Re-sign with a profile that includes an application identifier.")
            case .bundleIDMismatch:
                return L("The signature's application-identifier belongs to a different bundle id, so the VoiceShortcuts service refused the connection (4097). Re-sign using the certificate's own bundle id.")
            case .serviceUnresponsive:
                return L("The signing identity looks consistent, but the VoiceShortcuts service did not answer or the connection was interrupted. Make sure the Shortcuts app is present and has been opened once, then retry.")
            }
        }
    }

    static func classify4097(detail: String, signing: [String: Any]) -> Hotd0g4097Diagnosis {
        let lowered = detail.lowercased()
        if lowered.contains("mach") {
            // The only mach evidence available is the error text
            // the shim already records (e.g. NSMachErrorDomain or
            // an explicit mach-lookup denial in the detail).
            return .machLookupDenied
        }
        if (signing["bundleMismatch"] as? NSNumber)?.boolValue == true {
            return .bundleIDMismatch
        }
        let appID = signing["applicationIdentifier"] as? String ?? ""
        if appID.isEmpty {
            return .missingApplicationIdentifier
        }
        return .serviceUnresponsive
    }

    static func diagnose4097(detail: String) -> Hotd0g4097Diagnosis {
        guard let signing = timedShimCall("signing info", timeout: 8, {
            dict(hd_signing_info())
        }) else { return .serviceUnresponsive }
        return classify4097(detail: detail, signing: signing)
    }

    private static func timedShimGrantResult(_ path: String,
                                        timeout: TimeInterval = 8) throws -> [String: Any] {
        guard let result = timedShimCall("grant", timeout: timeout, {
            dict(hd_grant_path(path))
        }) else {
            throw Hotd0gError.xpc(String(
                format: "grant request timed out after %.0f seconds", timeout))
        }
        return result
    }

    static func grant(_ path: String) throws {
        if isUnsandboxed { return }
        if circuitBreakerBlocksWork {
            throw Hotd0gError.access(LilaCopy.localized("4097 熔断已打开：多次连接失败后正在冷却，稍后再试。请在诊断区查看签名诊断。", "The 4097 circuit breaker is open after repeated connection failures; cooling down before retrying. Check the signing diagnosis in Diagnostics."))
        }
        let target = normalizePath(path)
        if hasTokenCoverage(for: target) { return }
        // 60000009 (F-02): no ancestor-grant shortcut here either.
        // `hasGrantedCoverage` used to return early whenever any
        // ancestor had been granted through the shim, but a root
        // grant does not cascade into per-directory access on
        // device (see the shim's GrantPath note) — per-container
        // grants in AppGlass, the QQ container + Preferences
        // grants, CardStore's Passes→Cards step and BadgeStore's
        // FrontBoard grant were all silently skipped once a root
        // was granted. The shim keeps its own exact-path cache, so
        // re-granting the SAME path stays cheap; a NEW subpath now
        // really asks the shim for its own extension.
        // Pages reached straight from Home (Metal HUD, clock
        // freeze, system adjust) never opened the Facet module,
        // so saved blobswap tokens were never consumed in this
        // process and every Library grant fell through to the
        // shim. Consume them here, once, before asking the shim.
        consumeSavedTokens()
        if hasTokenCoverage(for: target) { return }
        // 60000009 (F-03): the reverse shortcut is gone too. A
        // consumed token for a CHILD path (e.g. the Application
        // root) does not grant its parent (e.g. the Containers
        // root); the old early return reported success for the
        // parent and the caller then failed listing it, with
        // guidance telling the user to mint a Containers-root
        // token the helper cannot issue. The shim's fid route
        // grants the Containers root directly, so falling through
        // is the correct behaviour.
        do {
            let firstResult = try timedShimGrantResult(path)
            if isInterruptedGrantFailure(firstResult),
               reconnectOnceAfterInterruption() {
                // Connection was interrupted (4097): the guard
                // has reset and reconnected once — retry the
                // grant exactly once, never in a loop.
                try check(timedShimGrantResult(path))
            } else {
                try check(firstResult)
            }
            recordGranted(target)
            noteGrantSuccessForReconnectGuard()
        } catch {
            // The shim may report a consume failure for an
            // extension this process already holds; if the
            // directory opens, access is real and the grant
            // has effectively succeeded.
            if isAccessibleDirectory(target) {
                recordGranted(target)
                return
            }
            // A real grant failure invalidates any cached
            // access verdict: a verdict recorded while access
            // still worked must not keep reporting "available"
            // after the channel has demonstrably failed.
            #if !WIDGET_EXTENSION
            DeviceAccessProvider.invalidateCachedAccessVerdicts()
            #endif
            throw error
        }
    }

    // MARK: - File I/O

    /// Reads a whole file, or nil when it does not exist.
    static func readOptional(_ path: String) throws -> Data? {
        if hasTokenCoverage(for: path) {
            var fd: Int32 = -1
            repeat { fd = open(path, O_RDONLY) } while fd < 0 && errno == EINTR
            if fd < 0 {
                if errno == ENOENT { return nil }
                throw Hotd0gError.io(String(cString: strerror(errno)) + " (open)")
            }
            defer { close(fd) }
            var out = Data()
            var buf = [UInt8](repeating: 0, count: 16384)
            while true {
                let n = Darwin.read(fd, &buf, buf.count)
                if n < 0 && errno == EINTR { continue }
                if n > 0 {
                    out.append(contentsOf: buf[0..<n])
                } else if n == 0 {
                    break
                } else {
                    throw Hotd0gError.io(String(cString: strerror(errno)) + " (read)")
                }
            }
            return out
        }
        // Timed wrapper (60000017): hd_read_file is one of the
        // shim entries that can stall forever on iOS 27.x; a
        // timeout surfaces as a readable .xpc error instead of
        // parking the caller. 15 seconds leaves room for the
        // largest files read this way (the 18MB Douyin store).
        guard let result = timedShimCall("read file", timeout: 15, {
            dict(hd_read_file(path))
        }) else {
            throw Hotd0gError.xpc("read request timed out after 15 seconds")
        }
        if result["ok"] as? Bool == true { return result["data"] as? Data ?? Data() }
        if (result["errnoValue"] as? NSNumber)?.int32Value == ENOENT { return nil }
        try check(result)
        return nil
    }

    /// Lands every byte on an already-open descriptor with
    /// `pwrite` from offset 0 (retrying on EINTR), then truncates
    /// to the new length and flushes with `F_FULLFSYNC` (falling
    /// back to `fsync`). Truncating only after the bytes land
    /// means a failed write never zeroes the file first. This is
    /// the in-place write protocol (persistence audit, line E,
    /// 2026-12-29): the descriptor was opened without O_TRUNC and
    /// the file is never replaced by rename, so its inode and
    /// owner survive the write — replacing a system file can make
    /// iOS 27 discard the edit at the next boot.
    /// Upstream Facet v0.2.6 (2ab2de0), adapted to this file's style.
    private static func writeDescriptor(_ fd: Int32, _ data: Data) throws {
        var writeErrno: Int32 = 0
        var ok = true
        data.withUnsafeBytes { raw in
            var remaining = raw.count
            var offset = 0
            while remaining > 0 {
                guard let base = raw.baseAddress else { break }
                let n = Darwin.pwrite(fd, base.advanced(by: offset), remaining, off_t(offset))
                if n < 0 && errno == EINTR { continue }
                if n <= 0 {
                    writeErrno = n < 0 ? errno : EIO
                    ok = false
                    break
                }
                remaining -= n
                offset += n
            }
        }
        if !ok {
            throw Hotd0gError.io(String(cString: strerror(writeErrno)) + " (write)")
        }
        var truncRes: Int32 = 0
        repeat { truncRes = Darwin.ftruncate(fd, off_t(data.count)) } while truncRes < 0 && errno == EINTR
        guard truncRes == 0 else {
            throw Hotd0gError.io(String(cString: strerror(errno)) + " (ftruncate)")
        }
        var syncRes: Int32 = 0
        repeat { syncRes = Darwin.fcntl(fd, F_FULLFSYNC) } while syncRes < 0 && errno == EINTR
        if syncRes != 0 {
            repeat { syncRes = Darwin.fsync(fd) } while syncRes < 0 && errno == EINTR
        }
        guard syncRes == 0 else {
            throw Hotd0gError.io(String(cString: strerror(errno)) + " (fsync)")
        }
    }

    /// Writes in place without pre-truncating on open (truncates only after
    /// all bytes land, retrying on EINTR). The file must already exist.
    static func write(_ path: String, _ data: Data) throws {
        if hasTokenCoverage(for: path) {
            var fd: Int32 = -1
            repeat { fd = open(path, O_WRONLY) } while fd < 0 && errno == EINTR
            guard fd >= 0 else {
                throw Hotd0gError.io(String(cString: strerror(errno)) + " (open)")
            }
            var needsClose = true
            defer { if needsClose { close(fd) } }
            try writeDescriptor(fd, data)
            needsClose = false
            guard close(fd) == 0 else {
                throw Hotd0gError.io(String(cString: strerror(errno)) + " (close)")
            }
            return
        }
        guard let result = timedShimCall("write file", timeout: 15, {
            dict(hd_write_file(path, data))
        }) else {
            throw Hotd0gError.xpc("write request timed out after 15 seconds")
        }
        try check(result)
    }

    /// Writes, creating the file if needed: grant the parent directory, then
    /// open with O_CREAT (without O_TRUNC so a failed write does not zero
    /// out an existing file before bytes are written). The consumed sandbox
    /// extension is process-wide, so the Darwin open here sees the same
    /// access the shim's own writes do.
    static func writeCreating(_ path: String, _ data: Data) throws {
        let dir = (path as NSString).deletingLastPathComponent
        try grant(dir)
        try openWriteCreate(path, data, regrantDir: dir)
    }

    private static func openWriteCreate(_ path: String, _ data: Data, regrantDir dir: String) throws {
        var fd: Int32 = -1
        repeat { fd = open(path, O_CREAT | O_WRONLY, 0o644) } while fd < 0 && errno == EINTR
        if fd < 0, errno == EACCES || errno == EPERM {
            try grant(dir)
            repeat { fd = open(path, O_CREAT | O_WRONLY, 0o644) } while fd < 0 && errno == EINTR
        }
        guard fd >= 0 else {
            throw Hotd0gError.io(String(cString: strerror(errno)) + " (open)")
        }
        var needsClose = true
        defer { if needsClose { close(fd) } }
        try writeDescriptor(fd, data)
        needsClose = false
        guard close(fd) == 0 else {
            throw Hotd0gError.io(String(cString: strerror(errno)) + " (close)")
        }
    }

    /// Transactional write with byte-for-byte readback verification and
    /// automatic rollback to the prior file state if writing or
    /// verification fails. Upstream Facet v0.2.6 (2ab2de0); upstream wraps
    /// the transaction in its transport lock — this port has no such lock,
    /// so callers that need mutual exclusion hold their own (PlistStore
    /// holds its transaction lock; the remaining callers are one-shot user
    /// actions). Byte equality is the right check for the plain files this
    /// serves; preference plists keep PlistStore's semantic read-back,
    /// because cfprefsd may normalize those files after a write.
    static func writeVerified(_ path: String, _ data: Data, creating: Bool) throws {
        let previous = try readOptional(path)
        do {
            if creating {
                try writeCreating(path, data)
            } else {
                try write(path, data)
            }
            guard let actual = try readOptional(path), actual == data else {
                throw Hotd0gError.io("readback mismatch after writing \((path as NSString).lastPathComponent)")
            }
        } catch {
            if let previous {
                try? writeCreating(path, previous)
            } else if creating {
                try? remove(path)
            }
            throw error
        }
    }

    /// Removes a file after granting its parent directory.
    static func remove(_ path: String) throws {
        let dir = (path as NSString).deletingLastPathComponent
        try grant(dir)
        if unlink(path) != 0, errno != ENOENT {
            throw Hotd0gError.io(String(cString: strerror(errno)) + " (unlink)")
        }
    }

    /// Grants access to the nearest existing ancestor and creates `path` (including intermediate directories).
    static func ensureDirectory(_ path: String) throws {
        let norm = normalizePath(path)
        var probe = norm
        while probe.count > 1 {
            var st = stat()
            if stat(probe, &st) == 0 {
                try? grant(probe)
                break
            }
            let parent = (probe as NSString).deletingLastPathComponent
            if parent == probe { break }
            try? grant(parent)
            probe = parent
        }
        try? grant("/private/var/mobile/Library")

        let comps = norm.split(separator: "/").map(String.init)
        var current = ""
        for comp in comps {
            current += "/" + comp
            var st = stat()
            if stat(current, &st) == 0 { continue }
            if mkdir(current, 0o755) != 0 && errno != EEXIST {
                let parent = (current as NSString).deletingLastPathComponent
                try? grant(parent)
                if mkdir(current, 0o755) != 0 && errno != EEXIST {
                    throw Hotd0gError.io("mkdir \((current as NSString).lastPathComponent): " + String(cString: strerror(errno)))
                }
            }
        }
    }

    static func fileExists(_ path: String) -> Bool {
        let norm = normalizePath(path)
        let dir = (norm as NSString).deletingLastPathComponent
        try? grant(dir)
        var st = stat()
        if stat(norm, &st) == 0 { return true }
        try? grant("/private/var/mobile/Library")
        return stat(norm, &st) == 0
    }

    static func modificationDate(_ path: String) -> Date? {
        let norm = normalizePath(path)
        let dir = (norm as NSString).deletingLastPathComponent
        try? grant(dir)
        var st = stat()
        if stat(norm, &st) != 0 {
            try? grant("/private/var/mobile/Library")
            guard stat(norm, &st) == 0 else { return nil }
        }
        let sec = TimeInterval(st.st_mtimespec.tv_sec) + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000
        return Date(timeIntervalSince1970: sec)
    }

    static func listDirectory(_ path: String) -> [String] {
        let norm = normalizePath(path)
        try? grant(norm)
        var dp = opendir(norm)
        if dp == nil {
            try? grant((norm as NSString).deletingLastPathComponent)
            try? grant("/private/var/mobile/Library")
            dp = opendir(norm)
        }
        guard let dirp = dp else { return [] }
        defer { closedir(dirp) }
        var out: [String] = []
        while let ent = readdir(dirp) {
            let name = withUnsafePointer(to: ent.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) {
                    String(cString: $0)
                }
            }
            if name != "." && name != ".." {
                out.append(name)
            }
        }
        return out.sorted()
    }

    /// `listDirectory` with the failure kept: when the directory
    /// cannot be opened, `error` carries the errno text instead
    /// of the caller having to guess why the listing is empty.
    /// An opened-but-empty directory reports `error == nil` with
    /// zero names — "empty" and "unreadable" are different
    /// facts and enumeration pages must not collapse them.
    static func listDirectoryDetailed(_ path: String)
        -> (names: [String], error: String?) {
        let norm = normalizePath(path)
        try? grant(norm)
        var dp = opendir(norm)
        if dp == nil {
            let firstErrno = errno
            try? grant((norm as NSString).deletingLastPathComponent)
            try? grant("/private/var/mobile/Library")
            dp = opendir(norm)
            if dp == nil {
                let code = errno != 0 ? errno : firstErrno
                return ([], String(cString: strerror(code))
                    + " (opendir, errno \(code))")
            }
        }
        guard let dirp = dp else { return ([], "opendir failed") }
        defer { closedir(dirp) }
        var out: [String] = []
        while let ent = readdir(dirp) {
            let name = withUnsafePointer(to: ent.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) {
                    String(cString: $0)
                }
            }
            if name != "." && name != ".." {
                out.append(name)
            }
        }
        return (out.sorted(), nil)
    }

    /// Asks the shim for a fresh extension for `path` itself,
    /// bypassing every coverage cache. Coverage early-return in
    /// `grant` (and the shim's granted-ancestor cache behind the
    /// old version of this function) meant a Library grant was
    /// treated as enough for WebClips deletion, yet unlink/rmdir
    /// there still came back EPERM on device (custom-icon
    /// restore): the Library extension allows creating the clip
    /// but the sandbox denies removing it, while a shim-issued
    /// extension for the WebClips directory itself does not.
    /// `hd_grant_path_forced` always runs the fid grant for the
    /// exact path, even when an ancestor is already granted.
    /// Runs the forced shim grant for `path` on a background
    /// thread and waits at most `timeout` seconds, mirroring
    /// `grantPathResult`. `hd_grant_path_forced` is the same
    /// uncancellable synchronous C/XPC call as `hd_grant_path`;
    /// on iOS 27.3.1 it can stall without returning, which left
    /// WebClips deletion (IconThemeStore) blocked forever on the
    /// calling thread. `grantForced` does not throw, so a timeout
    /// comes back as a readable detail string and callers report
    /// it like any other grant failure; the parked thread is
    /// abandoned inside the C call. The success path is
    /// unchanged: the shim's result dictionary is used as-is.
    private static func grantPathForcedResult(_ path: String,
                                              timeout: TimeInterval = 8) -> [String: Any]? {
        timedShimCall("forced grant", timeout: timeout) {
            dict(hd_grant_path_forced(path))
        }
    }

    @discardableResult
    static func grantForced(_ path: String) -> String {
        if isUnsandboxed { return "unsandboxed" }
        consumeSavedTokens()
        let target = normalizePath(path)
        guard let result = grantPathForcedResult(path) else {
            return "grant request timed out after 8 seconds"
        }
        if result["ok"] as? Bool == true {
            recordGranted(target)
            return result["detail"] as? String ?? "granted"
        }
        return result["detail"] as? String ?? "grant failed"
    }

    // MARK: - Storage-class grant (WebClips, P-05)

    /// `/private/var/mobile/Library/WebClips` is a storage-class
    /// root: broad token coverage reports the path as covered,
    /// yet writes still fail with EPERM (Samae's
    /// docs/webclips-storage-class.md records the same failure
    /// shape on device). Storage-class paths therefore get their
    /// own grant entry — a forced grant that bypasses the
    /// coverage early return, plus a denial cooldown in the
    /// shape of Samae's grantStorageClassPath: a refused grant
    /// is cached for 20 seconds and repeat calls inside the
    /// cooldown fail fast with the cached detail instead of
    /// hammering the daemon for every clip in a batch.
    static let storageClassWebClipsRoot = "/private/var/mobile/Library/WebClips"
    private static let storageClassDenialCooldown: TimeInterval = 20
    private static let storageClassLock = NSLock()
    private static var storageClassDenial: (at: Date, detail: String)?

    static func isStorageClassPath(_ path: String) -> Bool {
        let target = normalizePath(path)
        return target == storageClassWebClipsRoot
            || target.hasPrefix(storageClassWebClipsRoot + "/")
    }

    /// Forced grant for a storage-class (WebClips) path.
    /// Returns the grant detail like `grantForced`; a denial
    /// inside the 20-second cooldown returns the cached denial
    /// detail without asking the daemon again.
    @discardableResult
    static func grantStorageClass(_ path: String) -> String {
        if isUnsandboxed { return "unsandboxed" }
        let target = normalizePath(path)
        storageClassLock.lock()
        if let denial = storageClassDenial,
           Date().timeIntervalSince(denial.at) < storageClassDenialCooldown {
            storageClassLock.unlock()
            return "storage-class grant denied \(Int(Date().timeIntervalSince(denial.at)))s ago, "
                + "in 20s cooldown: \(denial.detail)"
        }
        storageClassLock.unlock()
        consumeSavedTokens()
        guard let result = grantPathForcedResult(target) else {
            let detail = "grant request timed out after 8 seconds"
            storageClassLock.lock()
            storageClassDenial = (Date(), detail)
            storageClassLock.unlock()
            return detail
        }
        if result["ok"] as? Bool == true {
            recordGranted(target)
            storageClassLock.lock()
            storageClassDenial = nil
            storageClassLock.unlock()
            return result["detail"] as? String ?? "granted"
        }
        let detail = result["detail"] as? String ?? "grant failed"
        storageClassLock.lock()
        storageClassDenial = (Date(), detail)
        storageClassLock.unlock()
        return detail
    }

    static func removeDirectoryRecursive(_ path: String) {
        _ = removeDirectoryRecursiveDetailed(path)
    }

    /// Recursive removal that reports why it failed instead of
    /// swallowing every errno. `knownChildren` are unlinked even
    /// when listing the directory is denied (opendir EPERM made
    /// the old version see an empty clip, rmdir then failed
    /// ENOTEMPTY, and the UI only said "could not remove").
    ///
    /// Grant order matters: the parent (WebClips) and the clip
    /// itself get forced shim extensions *before* anything
    /// grants Library, whose ancestor coverage otherwise makes
    /// every later grant a cache no-op. Parent, clip and every
    /// child have immutable/append flags cleared and are made
    /// writable, with each failure's errno kept for the report.
    /// Children are removed with unlinkat against an open dirfd
    /// so a denied path walk cannot block deletion, and a
    /// failure carries stat diagnostics (uid/mode/flags) for
    /// the parent and the clip.
    @discardableResult
    static func removeDirectoryRecursiveDetailed(
        _ path: String, knownChildren: [String] = []
    ) -> (removed: Bool, detail: String) {
        let norm = normalizePath(path)
        let parent = (norm as NSString).deletingLastPathComponent
        // WebClips first, clip second, Library never: granting
        // Library first poisoned the ancestor cache and the
        // WebClips extension was never actually requested.
        let parentGrant = grantForced(parent)
        var st = stat()
        if lstat(norm, &st) != 0 {
            let code = errno
            return code == ENOENT
                ? (true, "already gone")
                : (false, "lstat \(norm): \(String(cString: strerror(code)))"
                    + " (errno \(code)); grant \(parent): \(parentGrant); "
                    + statDetail(parent))
        }
        let clipGrant = (st.st_mode & S_IFMT) == S_IFDIR
            ? grantForced(norm) : "not a directory"

        var lastDetail = ""
        for attempt in 0..<3 {
            if attempt > 0 {
                _ = grantForced(parent)
                if (st.st_mode & S_IFMT) == S_IFDIR { _ = grantForced(norm) }
            }
            let result = removeOnce(norm, knownChildren: knownChildren)
            if result.removed { return result }
            lastDetail = result.detail
        }
        return (false, lastDetail
            + "; grant \(parent): \(parentGrant)"
            + "; grant clip: \(clipGrant)"
            + "; parent \(statDetail(parent))"
            + "; clip \(statDetail(norm))")
    }

    /// uid/mode/flags of `path` for deletion-failure reports,
    /// so EPERM can be told apart: wrong owner, read-only mode
    /// and immutable flags each need a different fix.
    private static func statDetail(_ path: String) -> String {
        var st = stat()
        guard lstat(path, &st) == 0 else {
            let code = errno
            return "stat \((path as NSString).lastPathComponent) failed: "
                + "\(String(cString: strerror(code))) (errno \(code))"
        }
        return String(
            format: "%@ uid=%d mode=%04o flags=0x%x",
            (path as NSString).lastPathComponent,
            Int(st.st_uid), Int(st.st_mode & 0o7777), Int(st.st_flags))
    }

    /// Clears immutable/append-only flags and makes `path`
    /// writable, returning every failure with its errno instead
    /// of swallowing it. Either condition makes unlink/rmdir
    /// fail with EPERM even under a valid sandbox extension.
    private static func unlockForRemoval(_ path: String, isDirectory: Bool) -> [String] {
        var failures: [String] = []
        let name = (path as NSString).lastPathComponent
        if chflags(path, 0) != 0 {
            let code = errno
            failures.append(
                "chflags \(name): \(String(cString: strerror(code))) (errno \(code))")
        }
        do {
            try setLocked(path, false)
        } catch {
            failures.append("unlock \(name): \(error.localizedDescription)")
        }
        if chmod(path, isDirectory ? 0o755 : 0o644) != 0 {
            let code = errno
            failures.append(
                "chmod \(name): \(String(cString: strerror(code))) (errno \(code))")
        }
        return failures
    }

    private static func removeOnce(
        _ norm: String, knownChildren: [String]
    ) -> (removed: Bool, detail: String) {
        let parent = (norm as NSString).deletingLastPathComponent
        let name = (norm as NSString).lastPathComponent
        // rmdir/unlink need write access on the parent, not just
        // on the clip; the old version never unlocked WebClips.
        var unlockFailures = unlockForRemoval(parent, isDirectory: true)
        let parentFd = open(parent, O_RDONLY | O_DIRECTORY)
        defer { if parentFd >= 0 { close(parentFd) } }
        let result = removeEntry(
            parentFd: parentFd, name: name, path: norm,
            knownChildren: knownChildren)
        unlockFailures.append(contentsOf: result.unlockFailures)
        if result.removed { return (true, "removed") }
        var detail = result.detail
        if !unlockFailures.isEmpty {
            detail += "; " + unlockFailures.joined(separator: "; ")
        }
        return (false, detail)
    }

    /// Removes one entry, recursing into directories. Children
    /// go through unlinkat on the open dirfd when available so
    /// deletion does not depend on re-walking a denied path.
    private static func removeEntry(
        parentFd: Int32, name: String, path: String,
        knownChildren: [String]
    ) -> (removed: Bool, detail: String, unlockFailures: [String]) {
        var st = stat()
        guard lstat(path, &st) == 0 else {
            let code = errno
            return code == ENOENT
                ? (true, "already gone", [])
                : (false, "lstat \(name): \(String(cString: strerror(code)))"
                    + " (errno \(code)); \(statDetail(path))", [])
        }
        let isDirectory = (st.st_mode & S_IFMT) == S_IFDIR
        var unlockFailures = unlockForRemoval(path, isDirectory: isDirectory)

        if isDirectory {
            let dirFd = open(path, O_RDONLY | O_DIRECTORY)
            var names = Set(listDirectory(path))
            names.formUnion(knownChildren)
            var childDetail = ""
            for childName in names.sorted() {
                let child = removeEntry(
                    parentFd: dirFd, name: childName,
                    path: path + "/" + childName, knownChildren: [])
                unlockFailures.append(contentsOf: child.unlockFailures)
                if !child.removed { childDetail = child.detail }
            }
            if dirFd >= 0 { close(dirFd) }
            let removed = parentFd >= 0
                ? unlinkat(parentFd, name, AT_REMOVEDIR) == 0
                : rmdir(path) == 0
            if removed || errno == ENOENT {
                return (true, "removed", unlockFailures)
            }
            let code = errno
            let detail = "rmdir \(name): \(String(cString: strerror(code)))"
                + " (errno \(code)); \(statDetail(path))"
            return (false,
                    childDetail.isEmpty ? detail : childDetail + "; " + detail,
                    unlockFailures)
        }

        let removed = parentFd >= 0
            ? unlinkat(parentFd, name, 0) == 0
            : unlink(path) == 0
        if removed || errno == ENOENT {
            return (true, "removed", unlockFailures)
        }
        let code = errno
        return (false, "unlink \(name): \(String(cString: strerror(code)))"
            + " (errno \(code)); \(statDetail(path))", unlockFailures)
    }

    /// Renames `path` aside within the same parent so a
    /// `.webclip` SpringBoard no longer recognises it even when
    /// rmdir is denied, then retries deletion of the renamed
    /// directory. Returns the new path on rename success.
    /// Rename needs the same parent write access as rmdir, so
    /// the parent is force-granted and unlocked first; without
    /// that this fallback failed with the same EPERM.
    static func renameAsideAndRemove(_ path: String) -> (renamedTo: String?, detail: String) {
        let norm = normalizePath(path)
        let parent = (norm as NSString).deletingLastPathComponent
        let parentGrant = grantForced(parent)
        _ = grantForced(norm)
        var unlockFailures = unlockForRemoval(parent, isDirectory: true)
        unlockFailures.append(
            contentsOf: unlockForRemoval(norm, isDirectory: true))
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = norm + ".facet-removed-\(stamp)"
        let parentFd = open(parent, O_RDONLY | O_DIRECTORY)
        defer { if parentFd >= 0 { close(parentFd) } }
        let renamed = parentFd >= 0
            ? renameat(parentFd, (norm as NSString).lastPathComponent,
                       parentFd, (aside as NSString).lastPathComponent) == 0
            : rename(norm, aside) == 0
        guard renamed else {
            let code = errno
            var detail = "rename: \(String(cString: strerror(code)))"
                + " (errno \(code)); grant \(parent): \(parentGrant)"
                + "; parent \(statDetail(parent)); clip \(statDetail(norm))"
            if !unlockFailures.isEmpty {
                detail += "; " + unlockFailures.joined(separator: "; ")
            }
            return (nil, detail)
        }
        let r = removeDirectoryRecursiveDetailed(aside)
        return (aside, r.removed ? "renamed and removed" : "renamed aside; delete: \(r.detail)")
    }

    // MARK: - Immutable flag

    static func isLocked(_ path: String) -> Bool? {
        guard let result = timedShimCall("file flags", timeout: 8, {
            dict(hd_file_flags(path))
        }), result["ok"] as? Bool == true else { return nil }
        return (result["locked"] as? NSNumber)?.boolValue
    }

    static func setLocked(_ path: String, _ locked: Bool) throws {
        guard let result = timedShimCall("set file locked", timeout: 8, {
            dict(hd_set_file_locked(path, locked))
        }) else {
            throw Hotd0gError.xpc("set-locked request timed out after 8 seconds")
        }
        try check(result)
    }

    // MARK: - Diagnostics / logging

    static func signingSummary() -> String {
        guard let result = timedShimCall("signing info", timeout: 8, {
            dict(hd_signing_info())
        }) else { return "unknown" }
        return result["summary"] as? String ?? "unknown"
    }

    /// True when the signature's application-identifier belongs to another app.
    /// siriactionsd refuses such clients with 4097 on the first message, which
    /// looks like a permission bug but is really a signing-profile mismatch.
    static func bundleMismatch() -> Bool {
        guard let result = timedShimCall("signing info", timeout: 8, {
            dict(hd_signing_info())
        }) else { return false }
        return (result["bundleMismatch"] as? NSNumber)?.boolValue ?? false
    }

    private static var loggerInstalled = false
    static func installLogger() {
        guard !loggerInstalled else { return }
        loggerInstalled = true
        hd_set_logger { _, message in
            guard let message else { return }
            FacetLog.shared.append("[access] " + String(cString: message))
        }
    }
}

// MARK: - Page-layer work deadline (60000017)

/// The page-layer half of the timeout discipline: every model
/// that waits on channel work runs it through here instead of a
/// bare `Task.detached { … }.value`, so a page load has an
/// OVERALL deadline, not just per-call ones. The detached worker
/// cannot be force-stopped (a synchronous C call does not check
/// cancellation), but the per-call shim timeouts in `Hotd0g`
/// bound each call, the worker checks cancellation at its start,
/// and — the part the user sees — the WAITING page always gets
/// an answer: the real result, the real error, or a timeout
/// error naming the stage that did not finish. `busy` flags are
/// reset by the caller from this result, so no page can sit on a
/// spinner forever again (CarPlay wallpaper / one-click restore
/// device reports, 60000016).
enum WorkDeadline {
    struct TimeoutError: LocalizedError {
        let stage: String
        let seconds: Int
        var errorDescription: String? {
            LilaCopy.localized(
                "操作超时：「\(stage)」超过 \(seconds) 秒仍未完成。访问通道可能已卡住，本次操作已停止，页面可以继续使用；请稍后重试，反复出现请把日志截图反馈。",
                "Timed out: “\(stage)” did not finish within \(seconds) seconds. The access channel may be stuck; the operation was stopped and the page is usable again. Try again later, and screenshot the log if it keeps happening.")
        }
    }

    /// Lock-protected result slot for the detached worker.
    /// Declared at type level: Swift forbids nested types inside
    /// generic functions.
    private final class ResultSlot<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Result<T, Error>?
        func store(_ result: Result<T, Error>) {
            lock.lock()
            value = result
            lock.unlock()
        }
        func load() -> Result<T, Error>? {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    /// Deadline race core (60000017, gate #19/#20 repair): the
    /// first implementation raced the worker against a sleep
    /// child inside a task group whose child result type was
    /// `Result<T, Error>?`. That shape — generic + async + task
    /// group + throwing closure — deterministically crashed the
    /// Xcode 27.2 swift-frontend SIL verifier ("swifterror value
    /// can only be loaded and stored from, or as a swifterror
    /// argument", Broken module found) in the Release
    /// whole-module package build, while the Debug gate build
    /// compiled the same code fine. This version keeps the exact
    /// public API and semantics (real result, real error, or a
    /// TimeoutError naming the stage; worker cancelled on
    /// deadline / caller cancellation) but races through a
    /// lock-protected slot polled in 50 ms slices: no task group,
    /// no throwing closure crossing the generic boundary.
    private static func race<T: Sendable>(
        stage: String, seconds: TimeInterval,
        _ work: @escaping @Sendable () -> Result<T, Error>
    ) async -> Result<T, Error> {
        let slot = ResultSlot<T>()
        let worker = Task.detached(priority: .userInitiated) {
            if Task.isCancelled {
                slot.store(.failure(CancellationError()))
            } else {
                slot.store(work())
            }
        }
        let deadline = Date().addingTimeInterval(seconds)
        while true {
            if let result = slot.load() { return result }
            if Task.isCancelled {
                worker.cancel()
                return .failure(CancellationError())
            }
            if Date() >= deadline {
                worker.cancel()
                return .failure(TimeoutError(
                    stage: stage, seconds: Int(seconds.rounded())))
            }
            do {
                try await Task.sleep(nanoseconds: 50_000_000)
            } catch {
                worker.cancel()
                return .failure(CancellationError())
            }
        }
    }

    /// Throwing-work variant.
    static func run<T: Sendable>(
        stage: String, seconds: TimeInterval,
        _ work: @escaping @Sendable () throws -> T
    ) async -> Result<T, Error> {
        await race(stage: stage, seconds: seconds) {
            do {
                try Task.checkCancellation()
                return .success(try work())
            } catch {
                return .failure(error)
            }
        }
    }

    /// Result-returning variant for the Facet model pattern,
    /// whose work closures already build their own `Result`.
    static func runResult<T: Sendable>(
        stage: String, seconds: TimeInterval,
        _ work: @escaping @Sendable () -> Result<T, Error>
    ) async -> Result<T, Error> {
        await race(stage: stage, seconds: seconds, work)
    }
}
