// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Retry only the read-only IPA transfer. The catalog, validation, signing
/// and installation each have separate lifecycles and are never replayed here.
struct AppPackageTransfer: Sendable {
    static let maximum: Int64 = 1 << 30
    static let resourceTimeout: TimeInterval = 600

    enum Route: Sendable { case original, metadata, asset }
    struct Request: Sendable {
        let url: URL
        let route: Route
        let budget: BoundedDownloadBudget
        var limit: Int64 { route == .metadata ? 2 << 20 : AppPackageTransfer.maximum }
        var accept: String? {
            switch route {
            case .original: return nil
            case .metadata: return "application/vnd.github+json"
            case .asset: return "application/octet-stream"
            }
        }

        func allows(_ target: URL) -> Bool {
            guard AppSourceFormat.isSafeHTTPS(target), SideloadHTTPS.allowed(target) else { return false }
            if route == .original { return true }
            guard target.port == nil else { return false }
            if target == url { return true }
            guard route == .asset, let host = target.host?.lowercased() else { return false }
            return ["release-assets.githubusercontent.com", "objects.githubusercontent.com",
                    "github-releases.githubusercontent.com"].contains(host)
        }
    }

    struct File: Sendable {
        let url: URL
        let digest: String?
    }

    // These seams keep clocks, backoff, and the actual transport deterministic in tests.
    var now: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var backoff: @Sendable () async throws -> Void = { try await Task.sleep(for: .milliseconds(850)) }
    var read: @Sendable (Request) async throws -> URL = { request in
        try await BoundedDownloader.shared.download(
            request.url, maximum: request.limit, budget: request.budget, accept: request.accept,
            validateURL: { request.allows($0) })
    }

    static func canRetry(_ error: Error) -> Bool {
        if let transport = error as? URLError {
            switch transport.code {
            case .timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed, .cannotFindHost:
                return true
            default: return false
            }
        }
        if let failure = error as? BoundedDownloadError, case .httpStatus(let response) = failure {
            return [408, 502, 503, 504].contains(response.statusCode)
                && response.value(forHTTPHeaderField: "Retry-After") == nil
        }
        return false
    }

    func fetch(_ version: AppSourceVersion, retrying: @MainActor @Sendable () -> Void) async throws -> File {
        guard version.isInstallable, let original = version.downloadURL else { throw AppSourceIssue.noDownload }
        if let size = version.size, size > Self.maximum { throw AppSourceIssue.large }
        let deadline = now() + Self.resourceTimeout
        func load(_ url: URL, route: Route, stall: TimeInterval) async throws -> URL {
            try Task.checkCancellation()
            let remaining = min(deadline - now(), route == .metadata ? 12 : Self.resourceTimeout)
            guard remaining >= 1 else { throw URLError(.timedOut) }
            let budget = BoundedDownloadBudget(requestTimeout: min(stall, remaining), resourceTimeout: remaining)
            let file = try await read(Request(url: url, route: route, budget: budget))
            do {
                try Task.checkCancellation()
                guard now() <= deadline else { throw URLError(.timedOut) }
                return file
            } catch {
                try? FileManager.default.removeItem(at: file)
                throw error
            }
        }

        do {
            let file = try await load(original, route: .original, stall: 45)
            return File(url: file, digest: version.sha256)
        } catch {
            try Task.checkCancellation()
            guard Self.canRetry(error), deadline - now() >= 3 else { throw error }
        }
        await retrying()
        try await backoff()
        try Task.checkCancellation()

        // A release asset's temporary redirect may have expired. Never cache or
        // replay it. Only a canonical public download may use the same release's
        // official API. Custom sources and URLs with a query stay on the original.
        if deadline - now() > 15, let release = PublicRelease(original) {
            let metadata: URL?
            do {
                metadata = try await load(release.metadata, route: .metadata, stall: 8)
            } catch {
                try Task.checkCancellation()
                // Metadata is optional. A transient API error can still use
                // the original URL, but never ignore cancellation, a rejected
                // redirect, TLS failure, an oversized response or rate limit.
                if let failure = error as? BoundedDownloadError,
                   case .httpStatus(let response) = failure, response.statusCode == 404 {
                    metadata = nil
                } else if Self.canRetry(error) {
                    metadata = nil
                } else {
                    throw error
                }
            }
            if let metadata {
                let asset = try release.asset(at: metadata, version: version)
                if let asset {
                    let file = try await load(asset.url, route: .asset, stall: 60)
                    guard (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(asset.size) else {
                        try? FileManager.default.removeItem(at: file)
                        throw AppSourceIssue.badDigest
                    }
                    return File(url: file, digest: asset.digest)
                }
            }
        }
        let file = try await load(original, route: .original, stall: 60)
        return File(url: file, digest: version.sha256)
    }

    struct PublicRelease: Sendable {
        let original: URL
        let metadata: URL
        private let base: String
        private let tag: String
        private let name: String

        init?(_ original: URL) {
            guard AppSourceFormat.isSafeHTTPS(original), original.host == "github.com",
                  original.port == nil, original.query == nil,
                  let path = URLComponents(url: original, resolvingAgainstBaseURL: false)?.percentEncodedPath,
                  original.absoluteString == "https://github.com" + path else { return nil }
            let parts = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 6, parts[2] == "releases", parts[3] == "download",
                  parts[5].lowercased().hasSuffix(".ipa"),
                  parts.allSatisfy({ part in
                      (1...255).contains(part.utf8.count) && part != "." && part != ".."
                          && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-._".contains($0)) }
                  }) else { return nil }
            let base = "https://api.github.com/repos/\(parts[0])/\(parts[1])/releases"
            guard let metadata = URL(string: "\(base)/tags/\(parts[4])") else { return nil }
            self.original = original
            self.metadata = metadata
            self.base = base
            tag = String(parts[4])
            name = String(parts[5])
        }

        private struct Response: Decodable {
            struct Asset: Decodable {
                let id, size: Int64
                let name, state, browser_download_url: String
                let digest: String?
            }
            let tag_name: String
            let draft: Bool
            let assets: [Asset]
        }

        struct Asset: Sendable {
            let url: URL
            let digest: String
            let size: Int64
        }

        func asset(at file: URL, version: AppSourceVersion) throws -> Asset? {
            defer { try? FileManager.default.removeItem(at: file) }
            try Task.checkCancellation()
            guard let data = try? Data(contentsOf: file),
                  let release = try? JSONDecoder().decode(Response.self, from: data),
                  !release.draft, release.tag_name == tag else { return nil }
            let items = release.assets.filter { $0.name == name && $0.browser_download_url == original.absoluteString }
            guard items.count == 1, let item = items.first, item.state == "uploaded", item.id > 0,
                  let sum = item.digest?.lowercased(), sum.hasPrefix("sha256:"),
                  let url = URL(string: "\(base)/assets/\(item.id)") else { return nil }
            let digest = String(sum.dropFirst(7))
            guard digest.utf8.count == 64, digest.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
            guard item.size > 0, item.size <= AppPackageTransfer.maximum else { throw AppSourceIssue.large }
            if let expected = version.sha256, expected != digest { throw AppSourceIssue.badDigest }
            if let size = version.size, size > 0, size != item.size { throw AppSourceIssue.mismatch }
            return Asset(url: url, digest: digest, size: item.size)
        }
    }
}
