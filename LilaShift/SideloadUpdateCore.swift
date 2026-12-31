// SPDX-License-Identifier: GPL-3.0-only
//
//  SideloadUpdateCore.swift
//  Sideload update tracking: watch GitHub releases for apps the
//  user sideloaded, compare them honestly against the installed
//  version the user recorded, and surface updates with a badge
//  and local notifications. Original Swift implementation of a
//  mechanism design cross-checked 2026-12-26 (channel filtering,
//  version comparison, badge/notification state machine); see
//  THIRD_PARTY_NOTICES.md for the attribution entry. No upstream
//  code is bundled.
//
//  Honesty rules baked into the model:
//  - The installed version is only ever what the user typed,
//    what an imported IPA's Info.plist said, or what a manifest
//    import carried. It is never guessed from a file name or URL.
//  - A build number is never inferred from a file name or URL
//    either; when builds cannot be compared, the status is
//    `buildUnverified` and no update is reported.
//  - An update only counts when the release's verified package
//    (when one was recorded) carries the same bundle ID — a
//    same-named release for another app must not badge.
//

import Foundation
import ZIPFoundation

// MARK: - Channel classification

enum SideloadChannel: String, Codable, CaseIterable, Sendable {
    case stable, beta, nightly

    var title: String {
        switch self {
        case .stable: return LilaCopy.localized("稳定版", "Stable")
        case .beta: return LilaCopy.localized("测试版", "Beta")
        case .nightly: return LilaCopy.localized("夜间版", "Nightly")
        }
    }
}

enum SideloadChannelFilter {
    /// Classify one release from its tag / prerelease flag /
    /// title. Returns nil for releases that must never surface
    /// (withdrawn-style titles). Pure and total: same input, same
    /// answer, no I/O.
    static func classify(tag: String, prerelease: Bool, title: String) -> SideloadChannel? {
        let titleText = title.lowercased()
        for banned in ["do not use", "withdrawn", "recalled", "yanked"] where titleText.contains(banned) {
            return nil
        }
        let tagText = tag.lowercased()
        let combined = tagText + " " + titleText
        for marker in ["nightly", "dev", "canary", "snapshot", "experimental"]
        where combined.contains(marker) {
            return .nightly
        }
        if prerelease { return .beta }
        for marker in ["alpha", "beta", "rc", "preview", "pre-release",
                       "release candidate", "testflight"] where combined.contains(marker) {
            return .beta
        }
        // Letter-suffixed builds such as 1.2a / 1.2b are betas.
        let core = tagText.hasPrefix("v") ? String(tagText.dropFirst()) : tagText
        if let last = core.split(separator: ".").last,
           let tail = last.last, tail.isLetter,
           last.dropLast().allSatisfy({ $0.isNumber }) {
            return .beta
        }
        return .stable
    }

    /// Whether a release of `releaseChannel` is visible to a user
    /// following `userChannel`: stable releases reach everyone,
    /// beta releases reach beta and nightly followers, nightly
    /// releases only nightly followers.
    static func accepts(userChannel: SideloadChannel, releaseChannel: SideloadChannel) -> Bool {
        switch releaseChannel {
        case .stable: return true
        case .beta: return userChannel != .stable
        case .nightly: return userChannel == .nightly
        }
    }

    static func matchesChannel(tag: String, prerelease: Bool, title: String,
                        userChannel: SideloadChannel) -> Bool {
        guard let releaseChannel = classify(tag: tag, prerelease: prerelease, title: title) else {
            return false
        }
        return accepts(userChannel: userChannel, releaseChannel: releaseChannel)
    }
}

// MARK: - Version comparison

struct SideloadVersion: Equatable, Sendable {
    var numbers: [Int]
    /// Single-letter revision after the last numeric segment
    /// (the "c" in 1.3.6c).
    var letter: Character?
    var prerelease: [String]

    /// Parse a marketing version. A leading "v" is dropped; the
    /// prerelease part follows the first "-". Returns nil when
    /// the core is not numeric segments (a nightly tag like
    /// "nightly-2026-01" is not a marketing version).
    static func parse(_ raw: String) -> SideloadVersion? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text = String(text.dropFirst()) }
        guard !text.isEmpty else { return nil }
        let halves = text.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = String(halves[0])
        let pre: [String] = halves.count > 1
            ? halves[1].split(separator: ".").map(String.init) : []
        var numbers: [Int] = []
        var letter: Character?
        let segments = core.split(separator: ".", omittingEmptySubsequences: false)
        guard !segments.isEmpty else { return nil }
        for (index, segment) in segments.enumerated() {
            let digits = segment.prefix(while: { $0.isNumber })
            guard !digits.isEmpty, let value = Int(digits) else { return nil }
            numbers.append(value)
            let rest = segment.dropFirst(digits.count)
            if !rest.isEmpty {
                // A letter revision is only meaningful on the
                // final segment ("1.3.6c"); anything else is not
                // a marketing version we can order.
                guard index == segments.count - 1, rest.count == 1,
                      let ch = rest.first, ch.isLetter else { return nil }
                letter = ch
            }
        }
        return SideloadVersion(numbers: numbers, letter: letter, prerelease: pre)
    }

    /// -1 / 0 / 1 ordering: numeric segments first (missing
    /// segments count as 0), then the letter revision (a letter
    /// sorts after no letter), then prerelease (no prerelease
    /// sorts above any prerelease).
    static func compare(_ lhs: SideloadVersion, _ rhs: SideloadVersion) -> Int {
        let count = max(lhs.numbers.count, rhs.numbers.count)
        for index in 0..<count {
            let a = index < lhs.numbers.count ? lhs.numbers[index] : 0
            let b = index < rhs.numbers.count ? rhs.numbers[index] : 0
            if a != b { return a < b ? -1 : 1 }
        }
        switch (lhs.letter, rhs.letter) {
        case (nil, nil): break
        case (nil, .some): return -1
        case (.some, nil): return 1
        case let (.some(a), .some(b)) where a != b: return a < b ? -1 : 1
        default: break
        }
        if lhs.prerelease.isEmpty && rhs.prerelease.isEmpty { return 0 }
        if lhs.prerelease.isEmpty { return 1 }
        if rhs.prerelease.isEmpty { return -1 }
        for index in 0..<min(lhs.prerelease.count, rhs.prerelease.count) {
            let a = lhs.prerelease[index], b = rhs.prerelease[index]
            if a == b { continue }
            if let ai = Int(a), let bi = Int(b) { return ai < bi ? -1 : 1 }
            return a < b ? -1 : 1
        }
        if lhs.prerelease.count != rhs.prerelease.count {
            return lhs.prerelease.count < rhs.prerelease.count ? -1 : 1
        }
        return 0
    }
}

// MARK: - Data model

struct SideloadReleaseAsset: Codable, Equatable, Sendable {
    var name: String
    var downloadURL: String
    var size: Int64
}

/// Facts about a release asset that were actually verified by
/// parsing the package (never inferred from its file name).
struct SideloadVerifiedPackage: Codable, Equatable, Sendable {
    var bundleId: String
    var version: String
    var build: String?
}

struct SideloadRelease: Codable, Equatable, Sendable {
    var tag: String
    var title: String
    var url: String
    var prerelease: Bool
    var publishedAt: Date?
    var assets: [SideloadReleaseAsset]
    var channel: SideloadChannel
    /// Explicitly recorded build (from the source manifest or a
    /// parsed package); never parsed out of the tag or file name
    /// beyond the marketing version the tag itself carries.
    var build: String?
    var verifiedPackage: SideloadVerifiedPackage?

    /// The marketing version carried by the tag, if it is one.
    var marketingVersion: SideloadVersion? { SideloadVersion.parse(tag) }

    var ipaAsset: SideloadReleaseAsset? {
        assets.first { $0.name.lowercased().hasSuffix(".ipa") }
    }
}

struct TrackedSideloadApp: Identifiable, Codable, Equatable, Sendable {
    var name: String
    var repo: String
    var bundleId: String
    var installedVersion: String
    var installedBuild: String?
    var installedCommit: String?
    var channel: SideloadChannel
    var installationConfirmed: Bool
    var monitorUpdates: Bool
    /// Tags this app has already been notified about; a version
    /// is announced at most once per app.
    var notifiedReleases: [String]
    var lastNotifiedTag: String?
    var latestRelease: SideloadRelease?
    var lastChecked: Date?
    /// Set when a download was handed to an installer; cleared
    /// only by the confirmed-install flow.
    var downloadedReleaseTag: String?

    /// Identity: bundle ID wins, then the repository.
    var id: String {
        if !bundleId.isEmpty { return "bundle:" + bundleId.lowercased() }
        return "github:" + repo.lowercased()
    }

    init(name: String, repo: String = "", bundleId: String = "",
         installedVersion: String = "", installedBuild: String? = nil,
         installedCommit: String? = nil, channel: SideloadChannel = .stable,
         installationConfirmed: Bool = false, monitorUpdates: Bool = true,
         notifiedReleases: [String] = [], lastNotifiedTag: String? = nil,
         latestRelease: SideloadRelease? = nil, lastChecked: Date? = nil,
         downloadedReleaseTag: String? = nil) {
        self.name = name
        self.repo = repo
        self.bundleId = bundleId
        self.installedVersion = installedVersion
        self.installedBuild = installedBuild
        self.installedCommit = installedCommit
        self.channel = channel
        self.installationConfirmed = installationConfirmed
        self.monitorUpdates = monitorUpdates
        self.notifiedReleases = notifiedReleases
        self.lastNotifiedTag = lastNotifiedTag
        self.latestRelease = latestRelease
        self.lastChecked = lastChecked
        self.downloadedReleaseTag = downloadedReleaseTag
    }
}

struct PendingSideloadInstall: Codable, Equatable, Sendable {
    var appID: String
    var offeredVersion: String
    var offeredBuild: String?
    var handedOverAt: Date
}

struct SideloadUpdateLibrary: Codable, Equatable, Sendable {
    var apps: [TrackedSideloadApp] = []
    var pendingInstalls: [PendingSideloadInstall] = []
}

enum SideloadUpdateStatus: String, Sendable {
    case update, current, ahead, unknown, buildUnverified, nightlyUnverified
}

enum SideloadUpdateEvaluator {
    static func status(of app: TrackedSideloadApp) -> SideloadUpdateStatus {
        guard let release = app.latestRelease else { return .unknown }
        guard let installed = SideloadVersion.parse(app.installedVersion) else { return .unknown }
        guard let offered = release.marketingVersion else {
            return app.channel == .nightly ? .nightlyUnverified : .unknown
        }
        let order = SideloadVersion.compare(offered, installed)
        if order > 0 { return .update }
        if order < 0 { return .ahead }
        // Same marketing version: the build decides, and only
        // when both builds are actually known.
        guard let offeredBuild = release.build, !offeredBuild.isEmpty,
              let installedBuild = app.installedBuild, !installedBuild.isEmpty else {
            return .buildUnverified
        }
        if offeredBuild == installedBuild { return .current }
        if let offeredNumber = Int(offeredBuild), let installedNumber = Int(installedBuild) {
            return offeredNumber > installedNumber ? .update : .ahead
        }
        return offeredBuild > installedBuild ? .update : .ahead
    }

    /// The badge gate: status says update, and a verified package
    /// (when one exists) must belong to this app — no cross-app
    /// false positives.
    static func hasUpdate(_ app: TrackedSideloadApp) -> Bool {
        guard status(of: app) == .update, let release = app.latestRelease else { return false }
        if let verified = release.verifiedPackage, !app.bundleId.isEmpty {
            return verified.bundleId.lowercased() == app.bundleId.lowercased()
        }
        return true
    }

    /// The badge is a derived count of apps with a real update.
    /// Browsing, downloading and handing over never change it;
    /// only a confirmed install that clears the update does.
    static func badgeCount(_ library: SideloadUpdateLibrary) -> Int {
        library.apps.filter { hasUpdate($0) }.count
    }
}

// MARK: - Persistence

enum SideloadUpdateStorage {
    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LilaShift", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("sideload-updates.json")
    }

    static func load() -> SideloadUpdateLibrary {
        guard let data = try? Data(contentsOf: fileURL),
              let library = try? JSONDecoder().decode(SideloadUpdateLibrary.self, from: data) else {
            return SideloadUpdateLibrary()
        }
        return library
    }

    static func save(_ library: SideloadUpdateLibrary) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(library) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

// MARK: - GitHub token (Keychain)

enum SideloadTokenStore {
    private static let service = "com.fafa.lilashift.sideload-updates"

    /// Saves the token and verifies it by reading it back.
    /// The SecItemAdd result used to be discarded while the
    /// page reported "saved to the Keychain" unconditionally
    /// (audit P1-2, same class).
    @discardableResult
    static func save(_ token: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "github-token",
        ]
        SecItemDelete(query as CFDictionary)
        guard !token.isEmpty else { return load() == nil }
        var attributes = query
        attributes[kSecValueData as String] = Data(token.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else { return false }
        return load() == token
    }

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "github-token",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - Release fetching

enum SideloadFetchError: Error, Equatable {
    case badRepo
    case http(Int)
    case rateLimited(Date?)
    case malformed
}

private struct CachedReleases: Codable {
    var etag: String?
    var fetchedAt: Date
    var releases: [SideloadRelease]
}

/// Fetches releases with per-repo+channel request coalescing, a
/// 15-minute success cache with ETag revalidation, an Atom-feed
/// fallback (5-minute cache) on failure or rate limiting, and a
/// /releases/latest redirect check as the last stable fallback.
actor SideloadReleaseFetcher {
    private var cache: [String: CachedReleases] = [:]
    private var atomCache: [String: CachedReleases] = [:]
    private var inFlight: [String: Task<SideloadRelease?, Error>] = [:]

    func latestRelease(repo: String, channel: SideloadChannel,
                       token: String?) async throws -> SideloadRelease? {
        let key = repo.lowercased() + "|" + channel.rawValue
        if let task = inFlight[key] { return try await task.value }
        let task = Task { [self] in
            try await fetch(repo: repo, channel: channel, token: token)
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        return try await task.value
    }

    private func fetch(repo: String, channel: SideloadChannel,
                       token: String?) async throws -> SideloadRelease? {
        let parts = repo.split(separator: "/")
        guard parts.count == 2 else { throw SideloadFetchError.badRepo }
        let key = repo.lowercased() + "|" + channel.rawValue
        if let cached = cache[key], Date().timeIntervalSince(cached.fetchedAt) < 15 * 60 {
            return cached.releases.first
        }
        do {
            return try await fetchAPI(repo: repo, channel: channel, token: token, key: key)
        } catch {
            // Rate limiting keeps its specific error if the Atom
            // fallback also fails; other failures fall back too.
            if let atom = try? await fetchAtom(repo: repo, channel: channel, key: key) {
                return atom
            }
            if channel == .stable,
               let latest = try? await fetchLatestRedirect(repo: repo, token: token) {
                return latest
            }
            throw error
        }
    }

    private func request(url: URL, token: String?, etag: String?) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        request.timeoutInterval = 30
        return request
    }

    private func fetchAPI(repo: String, channel: SideloadChannel,
                          token: String?, key: String) async throws -> SideloadRelease? {
        let url = URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=100")!
        let cached = cache[key]
        let (data, response) = try await URLSession.shared.data(
            for: request(url: url, token: token, etag: cached?.etag))
        guard let http = response as? HTTPURLResponse else { throw SideloadFetchError.malformed }
        if http.statusCode == 304, let cached {
            cache[key] = CachedReleases(etag: cached.etag, fetchedAt: Date(),
                                        releases: cached.releases)
            return cached.releases.first
        }
        if http.statusCode == 403 || http.statusCode == 429 {
            throw SideloadFetchError.rateLimited(rateLimitReset(from: http))
        }
        guard http.statusCode == 200 else { throw SideloadFetchError.http(http.statusCode) }
        let releases = try Self.parseAPIReleases(data, channel: channel)
        cache[key] = CachedReleases(etag: http.value(forHTTPHeaderField: "ETag"),
                                    fetchedAt: Date(), releases: releases)
        return releases.first
    }

    private func rateLimitReset(from http: HTTPURLResponse) -> Date? {
        if let retryAfter = http.value(forHTTPHeaderField: "Retry-After"),
           let seconds = TimeInterval(retryAfter) {
            return Date().addingTimeInterval(seconds)
        }
        if let reset = http.value(forHTTPHeaderField: "X-RateLimit-Reset"),
           let epoch = TimeInterval(reset) {
            return Date(timeIntervalSince1970: epoch)
        }
        return nil
    }

    private func fetchAtom(repo: String, channel: SideloadChannel,
                           key: String) async throws -> SideloadRelease? {
        if let cached = atomCache[key], Date().timeIntervalSince(cached.fetchedAt) < 5 * 60 {
            return cached.releases.first
        }
        let url = URL(string: "https://github.com/\(repo)/releases.atom")!
        let (data, response) = try await URLSession.shared.data(for: request(url: url, token: nil, etag: nil))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SideloadFetchError.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        let releases = Self.parseAtomFeed(data, repo: repo, channel: channel)
        atomCache[key] = CachedReleases(etag: nil, fetchedAt: Date(), releases: releases)
        return releases.first
    }

    private func fetchLatestRedirect(repo: String, token: String?) async throws -> SideloadRelease? {
        let url = URL(string: "https://github.com/\(repo)/releases/latest")!
        let (_, response) = try await URLSession.shared.data(for: request(url: url, token: token, etag: nil))
        guard let finalPath = response.url?.path,
              let tagRange = finalPath.range(of: "/tag/") else { return nil }
        let tag = String(finalPath[tagRange.upperBound...])
        guard !tag.isEmpty,
              SideloadChannelFilter.matchesChannel(tag: tag, prerelease: false, title: tag,
                                            userChannel: .stable) else { return nil }
        return SideloadRelease(tag: tag, title: tag, url: response.url?.absoluteString ?? "",
                               prerelease: false, publishedAt: nil, assets: [],
                               channel: .stable, build: nil, verifiedPackage: nil)
    }

    // MARK: Parsing (pure, testable)

    static func parseAPIReleases(_ data: Data, channel: SideloadChannel) throws -> [SideloadRelease] {
        guard let raw = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw SideloadFetchError.malformed
        }
        var releases: [SideloadRelease] = []
        let formatter = ISO8601DateFormatter()
        for entry in raw {
            if entry["draft"] as? Bool == true { continue }
            guard let tag = entry["tag_name"] as? String else { continue }
            let title = entry["name"] as? String ?? tag
            let prerelease = entry["prerelease"] as? Bool ?? false
            guard SideloadChannelFilter.matchesChannel(tag: tag, prerelease: prerelease,
                                                title: title, userChannel: channel),
                  let releaseChannel = SideloadChannelFilter.classify(
                    tag: tag, prerelease: prerelease, title: title) else { continue }
            let assets: [SideloadReleaseAsset] = (entry["assets"] as? [[String: Any]] ?? []).compactMap { asset in
                guard let name = asset["name"] as? String,
                      let url = asset["browser_download_url"] as? String else { return nil }
                return SideloadReleaseAsset(name: name, downloadURL: url,
                                            size: (asset["size"] as? NSNumber)?.int64Value ?? 0)
            }
            releases.append(SideloadRelease(
                tag: tag, title: title, url: entry["html_url"] as? String ?? "",
                prerelease: prerelease,
                publishedAt: (entry["published_at"] as? String).flatMap { formatter.date(from: $0) },
                assets: assets, channel: releaseChannel, build: nil, verifiedPackage: nil))
        }
        return releases
    }

    static func parseAtomFeed(_ data: Data, repo: String,
                              channel: SideloadChannel) -> [SideloadRelease] {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        var releases: [SideloadRelease] = []
        // Entries carry /releases/tag/<tag> links and a <title>.
        let entries = text.components(separatedBy: "<entry>")
        for entry in entries.dropFirst() {
            guard let tagStart = entry.range(of: "/releases/tag/") else { continue }
            let rest = entry[tagStart.upperBound...]
            guard let tagEnd = rest.firstIndex(where: { $0 == "\"" || $0 == "<" || $0 == "/" }) else { continue }
            let tag = String(rest[..<tagEnd])
                .removingPercentEncoding ?? String(rest[..<tagEnd])
            var title = tag
            if let titleStart = entry.range(of: "<title>"),
               let titleEnd = entry.range(of: "</title>", range: titleStart.upperBound..<entry.endIndex) {
                title = String(entry[titleStart.upperBound..<titleEnd.lowerBound])
            }
            guard SideloadChannelFilter.matchesChannel(tag: tag, prerelease: false,
                                                title: title, userChannel: channel),
                  let releaseChannel = SideloadChannelFilter.classify(
                    tag: tag, prerelease: false, title: title) else { continue }
            releases.append(SideloadRelease(
                tag: tag, title: title,
                url: "https://github.com/\(repo)/releases/tag/\(tag)",
                prerelease: false, publishedAt: nil, assets: [],
                channel: releaseChannel, build: nil, verifiedPackage: nil))
        }
        return releases
    }
}

// MARK: - Imports

enum SideloadImportError: Error {
    case malformed
    case noApps
}

enum SideloadImporter {
    /// The installed-apps manifest format:
    /// {"installedApps":[{"bundleIdentifier","installedVersion",
    /// "installedBuildVersion","originalBundleIdentifier"?}]}
    static func importManifest(_ data: Data) throws -> [TrackedSideloadApp] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["installedApps"] as? [[String: Any]] else {
            throw SideloadImportError.malformed
        }
        let apps = entries.compactMap { entry -> TrackedSideloadApp? in
            guard let bundle = entry["bundleIdentifier"] as? String, !bundle.isEmpty,
                  let version = entry["installedVersion"] as? String else { return nil }
            return TrackedSideloadApp(
                name: bundle, repo: "", bundleId: bundle,
                installedVersion: version,
                installedBuild: entry["installedBuildVersion"] as? String,
                installationConfirmed: true, monitorUpdates: false)
        }
        guard !apps.isEmpty else { throw SideloadImportError.noApps }
        return apps
    }

    /// An app-source-format document (the common source JSON
    /// shape): apps are
    /// registered for tracking with their identity only — a source
    /// lists what exists, not what is installed, so the installed
    /// version stays for the user (or an IPA/manifest import) to
    /// record, and monitoring stays off until a repo is set.
    static func importSource(_ data: Data) throws -> [TrackedSideloadApp] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["apps"] as? [[String: Any]] else {
            throw SideloadImportError.malformed
        }
        let apps = entries.compactMap { entry -> TrackedSideloadApp? in
            guard let bundle = entry["bundleIdentifier"] as? String, !bundle.isEmpty else { return nil }
            return TrackedSideloadApp(
                name: entry["name"] as? String ?? bundle,
                repo: "", bundleId: bundle,
                installedVersion: "", monitorUpdates: false)
        }
        guard !apps.isEmpty else { throw SideloadImportError.noApps }
        return apps
    }
}

// MARK: - IPA parsing

struct SideloadIPAInfo: Equatable {
    var name: String
    var bundleId: String
    var version: String
    var build: String?
    var iconData: Data?
}

enum SideloadIPAParser {
    /// Read an IPA's Payload/<App>.app/Info.plist (and its app
    /// icon) without installing anything. Uses the bundled ZIP
    /// reader; the archive is only read, never extracted to disk.
    static func parse(at url: URL) throws -> SideloadIPAInfo {
        guard let archive = try? Archive(url: url, accessMode: .read) else {
            throw SideloadImportError.malformed
        }
        var plistEntry: Entry?
        var iconEntry: Entry?
        for entry in archive {
            let path = entry.path
            if path.hasPrefix("Payload/"), path.hasSuffix(".app/Info.plist"),
               path.split(separator: "/").count == 3 {
                plistEntry = entry
            }
            if path.hasPrefix("Payload/"), path.contains(".app/"),
               path.lowercased().contains("appicon"), path.hasSuffix(".png"),
               iconEntry == nil {
                iconEntry = entry
            }
        }
        guard let plistEntry else { throw SideloadImportError.malformed }
        var plistData = Data()
        _ = try archive.extract(plistEntry) { plistData.append($0) }
        guard let plist = try PropertyListSerialization.propertyList(
            from: plistData, options: [], format: nil) as? [String: Any],
              let bundleId = plist["CFBundleIdentifier"] as? String,
              let version = plist["CFBundleShortVersionString"] as? String else {
            throw SideloadImportError.malformed
        }
        var iconData: Data?
        if let iconEntry {
            var data = Data()
            _ = try archive.extract(iconEntry) { chunk in
                if data.count < 512 * 1024 { data.append(chunk) }
            }
            iconData = data.isEmpty ? nil : data
        }
        return SideloadIPAInfo(
            name: (plist["CFBundleDisplayName"] as? String)
                ?? (plist["CFBundleName"] as? String) ?? bundleId,
            bundleId: bundleId, version: version,
            build: plist["CFBundleVersion"] as? String, iconData: iconData)
    }
}
