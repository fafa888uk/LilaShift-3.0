// SPDX-License-Identifier: GPL-3.0-only
// Bounded streaming downloader (P0-6, 2026-12-22 optimization
// audit).
//
// App-source catalogs/IPAs, the sideload tracker's feeds/IPAs
// and icon-theme archives used to each carry their own copy of
// the same download dance: ephemeral session, redirect guard,
// size guard during transfer, status check, temp-file size
// verification. This is the single implementation: it streams
// to a temporary file (never an in-memory Data), enforces the
// caller's byte cap while bytes arrive (via the shared
// `SideloadHTTPS` delegate) and again from the landed file,
// validates the initial and final URLs with the caller's own
// rule, and reports failures as typed cases so each caller can
// map them onto its existing error vocabulary — the per-caller
// error codes and messages are unchanged.
//
// Timeouts are a per-use budget: the caller passes the stall
// (request) and total (resource) intervals it already used, so
// no call site's deadline semantics change.
import Foundation

/// Failures of a bounded download, in caller-neutral terms.
/// Callers translate these into their own error types at the
/// boundary; nothing user-facing is worded here.
enum BoundedDownloadError: Error {
    /// The initial URL or a redirect target failed the caller's
    /// URL rule.
    case unsafeURL
    /// The server answered with a non-200 status. Carries the
    /// response so callers read the exact status code when they
    /// map it onto their own error vocabulary.
    case httpStatus(HTTPURLResponse)
    /// The transfer exceeded the byte cap (during transfer or
    /// in the landed file), or the landed file was empty.
    case tooLarge
}

/// Timeout budget for one bounded download: `requestTimeout`
/// is the maximum stall between bytes, `resourceTimeout` the
/// maximum total transfer time.
struct BoundedDownloadBudget: Sendable {
    var requestTimeout: TimeInterval
    var resourceTimeout: TimeInterval

    /// The size-based rule the app-source and sideload readers
    /// shared before this consolidation: 25 s stall, and a
    /// 600 s total budget for payloads over 10 MB, else 45 s.
    static func sizeBased(maximum: Int64, requestTimeout: TimeInterval = 25) -> BoundedDownloadBudget {
        BoundedDownloadBudget(
            requestTimeout: requestTimeout,
            resourceTimeout: maximum > 10_000_000 ? 600 : 45)
    }
}

/// The one streaming-to-disk downloader. Stateless apart from
/// the user agent, so a single shared instance serves every
/// caller; each download still gets its own ephemeral session,
/// exactly as the per-module copies did.
actor BoundedDownloader {
    static let shared = BoundedDownloader()

    /// The user agent every bounded download sends. Read from
    /// the brand at call time so it never goes stale on a build
    /// bump (the per-module copies built the same string).
    private var userAgent: String {
        "LilaShift/\(GestaltBrand.version) (\(GestaltBrand.build))"
    }

    /// Downloads `url` to a temporary file and returns its URL.
    /// The caller owns the returned file and deletes it when
    /// done (the same contract the per-module copies used).
    ///
    /// - `maximum`: hard byte cap, enforced during the transfer
    ///   by the session delegate and re-checked on the landed
    ///   file; an empty file is also a failure (`.tooLarge`,
    ///   matching the old `count > 0` guard at both call sites).
    /// - `validateURL`: the caller's URL rule, applied to the
    ///   initial URL, to every redirect target (inside the
    ///   delegate) and to the final response URL.
    func download(_ url: URL, maximum: Int64, budget: BoundedDownloadBudget,
                  accept: String? = nil,
                  validateURL: @escaping @Sendable (URL) -> Bool) async throws -> URL {
        guard validateURL(url) else { throw BoundedDownloadError.unsafeURL }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = budget.requestTimeout
        config.timeoutIntervalForResource = budget.resourceTimeout
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let delegate = SideloadHTTPS(limit: maximum, validateRedirect: validateURL)
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: budget.requestTimeout)
        if let accept { request.setValue(accept, forHTTPHeaderField: "Accept") }
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (temp, response) = try await session.download(for: request)
        do {
            guard let http = response as? HTTPURLResponse, let final = http.url,
                  validateURL(final) else { throw BoundedDownloadError.unsafeURL }
            guard http.statusCode == 200 else { throw BoundedDownloadError.httpStatus(http) }
            guard let count = try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  count > 0, count <= maximum else { throw BoundedDownloadError.tooLarge }
            return temp
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }
}
