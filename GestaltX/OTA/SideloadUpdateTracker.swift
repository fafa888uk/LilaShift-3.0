// SPDX-License-Identifier: AGPL-3.0-only
// Sideloaded-app update tracking: watch GitHub Releases and AltStore
// sources for new versions of tools the user sideloads (SideStore,
// Feather, LiveContainer, ...), with stable/beta channel filtering
// and local-notification payloads. Behaviour reference:
// ahalotaibi/IPA-Watch (MIT, license verified 2026-12-12 via GitHub
// API). Original implementation; no IPA-Watch code copied.
import Foundation

public enum UpdateChannel: String, Codable, Sendable, CaseIterable {
    case stable, beta
}

public struct TrackedApp: Identifiable, Codable, Sendable {
    public var id: String            // bundle id or source-scoped id
    public var name: String
    public var installedVersion: String
    public var channel: UpdateChannel
    public var githubRepo: String?   // "owner/repo"
    public var altStoreSourceURL: URL?
    public init(id: String, name: String, installedVersion: String,
                channel: UpdateChannel = .stable,
                githubRepo: String? = nil, altStoreSourceURL: URL? = nil) {
        self.id = id; self.name = name
        self.installedVersion = installedVersion
        self.channel = channel
        self.githubRepo = githubRepo
        self.altStoreSourceURL = altStoreSourceURL
    }
}

public struct AvailableUpdate: Identifiable, Codable, Sendable, Equatable {
    public var id: String { appID + "@" + version }
    public var appID: String
    public var appName: String
    public var version: String
    public var downloadURL: URL?
    public var releaseNotes: String?
    public var isPrerelease: Bool
}

public enum VersionCompare {
    /// Numeric dotted-version compare; ignores build metadata and ranks
    /// prereleases below a stable release of the same version. Returns -1/0/1.
    public static func compare(_ a: String, _ b: String) -> Int {
        func parts(_ s: String) -> [Int] {
            var t = s.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("v") || t.hasPrefix("V") { t.removeFirst() }
            t = t.split(whereSeparator: { $0 == "-" || $0 == "+" }).first.map(String.init) ?? t
            return t.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        }
        let pa = parts(a), pb = parts(b)
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        func suffix(_ value: String) -> String? {
            let label = value.split(separator: "+", maxSplits: 1).first ?? ""
            return label.split(separator: "-", maxSplits: 1).dropFirst().first.map(String.init)
        }
        switch (suffix(a), suffix(b)) {
        case (.none, .some): return 1
        case (.some, .none): return -1
        case let (.some(x), .some(y)):
            let order = x.compare(y, options: [.numeric, .caseInsensitive])
            return order == .orderedSame ? 0 : (order == .orderedAscending ? -1 : 1)
        default: return 0
        }
    }

    public static func isNewer(_ candidate: String, than installed: String) -> Bool {
        compare(candidate, installed) > 0
    }

    /// Identity form for ignore/notification dedupe: "v1.5.0" and
    /// "1.5.0" are the same version.
    public static func normalized(_ version: String) -> String {
        var text = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        return text.lowercased()
    }
}

/// Per-app check history. Each tracked app retries on its own clock:
/// 6 hours after a successful check, 15 minutes after a failure. A
/// failure keeps the last successful result visible alongside the
/// error instead of discarding it.
public struct SideloadCheckState: Codable, Equatable, Sendable {
    public static let successInterval: TimeInterval = 6 * 3600
    public static let failureInterval: TimeInterval = 15 * 60

    public var lastAttemptAt: Date?
    public var lastSuccessAt: Date?
    /// Result of the last successful check; nil means that check
    /// found no update (or no check has succeeded yet — tell them
    /// apart with `lastSuccessAt`).
    public var lastUpdate: AvailableUpdate?
    /// Error text of the most recent attempt, nil when it succeeded.
    public var lastError: String?
    /// Normalized version the user chose to ignore, if any.
    public var ignoredVersion: String?
    /// Normalized version last notified about, for dedupe.
    public var notifiedVersion: String?

    public init(lastAttemptAt: Date? = nil, lastSuccessAt: Date? = nil,
                lastUpdate: AvailableUpdate? = nil, lastError: String? = nil,
                ignoredVersion: String? = nil, notifiedVersion: String? = nil) {
        self.lastAttemptAt = lastAttemptAt
        self.lastSuccessAt = lastSuccessAt
        self.lastUpdate = lastUpdate
        self.lastError = lastError
        self.ignoredVersion = ignoredVersion
        self.notifiedVersion = notifiedVersion
    }

    /// When this app may be checked automatically again; nil when it
    /// has never been attempted and is due immediately.
    public var nextEligibleAt: Date? {
        guard let attempt = lastAttemptAt else { return nil }
        let interval = lastError == nil ? Self.successInterval : Self.failureInterval
        return attempt.addingTimeInterval(interval)
    }

    public func isDue(at now: Date) -> Bool {
        nextEligibleAt.map { now >= $0 } ?? true
    }

    public mutating func recordSuccess(update: AvailableUpdate?, at date: Date) {
        lastAttemptAt = date
        lastSuccessAt = date
        lastUpdate = update
        lastError = nil
    }

    public mutating func recordFailure(_ message: String, at date: Date) {
        lastAttemptAt = date
        lastError = message
    }

    public func isIgnored(_ version: String) -> Bool {
        ignoredVersion == VersionCompare.normalized(version)
    }

    /// The update to surface in the UI; an ignored version is hidden
    /// until a different version appears or alerts are resumed.
    public var visibleUpdate: AvailableUpdate? {
        guard let update = lastUpdate, !isIgnored(update.version) else { return nil }
        return update
    }

    public mutating func ignore(version: String) {
        ignoredVersion = VersionCompare.normalized(version)
    }

    /// Resume alerts for the ignored version and allow notifying
    /// about it again.
    public mutating func resumeAlerts() {
        ignoredVersion = nil
        notifiedVersion = nil
    }

    /// Notify only about an installable (unique IPA), non-ignored
    /// version that has not been notified before.
    public func shouldNotify(_ update: AvailableUpdate) -> Bool {
        update.downloadURL != nil && !isIgnored(update.version)
            && notifiedVersion != VersionCompare.normalized(update.version)
    }

    public mutating func markNotified(_ update: AvailableUpdate) {
        notifiedVersion = VersionCompare.normalized(update.version)
    }

    /// Earliest time any of the given apps becomes due, for
    /// background scheduling. Apps already due schedule for `now`.
    public static func earliestNextEligible(in states: [SideloadCheckState],
                                            at now: Date) -> Date {
        if states.contains(where: { $0.isDue(at: now) }) { return now }
        return states.compactMap(\.nextEligibleAt).min() ?? now
    }
}

// MARK: - GitHub Releases

public struct GitHubRelease: Decodable, Sendable {
    public var tagName: String
    public var name: String?
    public var prerelease: Bool
    public var draft: Bool
    public var body: String?
    public var assets: [Asset]
    public struct Asset: Decodable, Sendable {
        public var name: String
        public var browserDownloadURL: URL
        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }
    enum CodingKeys: String, CodingKey {
        case name, prerelease, draft, body, assets
        case tagName = "tag_name"
    }
}

public enum SideloadUpdateTracker {
    static func prerelease(_ version: String) -> Bool {
        version.split(separator: "+").first?.contains("-") == true
    }

    /// Pick the newest applicable release for a tracked app.
    public static func update(from releases: [GitHubRelease],
                              for app: TrackedApp) -> AvailableUpdate? {
        let applicable = releases.filter { release in
            guard !release.draft else { return false }
            if app.channel == .stable, release.prerelease || prerelease(release.tagName) { return false }
            return VersionCompare.isNewer(release.tagName, than: app.installedVersion)
        }
        guard let best = applicable.max(by: {
            VersionCompare.compare($0.tagName, $1.tagName) < 0
        }) else { return nil }
        // No IPA, or no uniquely matching IPA: report the version
        // only, never as an installable update.
        let ipa = uniqueIPA(in: best, for: app)
        return AvailableUpdate(
            appID: app.id, appName: app.name, version: best.tagName,
            downloadURL: ipa?.browserDownloadURL,
            releaseNotes: best.body, isPrerelease: best.prerelease || prerelease(best.tagName))
    }

    /// The single IPA asset that unambiguously belongs to the app.
    /// With several IPAs, narrow by app name (display name, bundle-id
    /// tail or repo name) and version; any tier that stays ambiguous
    /// yields nil instead of guessing.
    static func uniqueIPA(in release: GitHubRelease,
                          for app: TrackedApp) -> GitHubRelease.Asset? {
        let ipas = release.assets.filter { $0.name.lowercased().hasSuffix(".ipa") }
        guard ipas.count > 1 else { return ipas.first }
        func key(_ text: String) -> String {
            text.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        // Split into typed sub-expressions: the single array literal
        // with map(String.init) overloads exceeded the type-checker's
        // time budget on the CI compiler.
        let bundleTail: String = app.id.split(separator: ".").last
            .map { String($0) } ?? ""
        let repoTail: String = app.githubRepo?.split(separator: "/").last
            .map { String($0) } ?? ""
        let rawNameKeys: [String] = [app.name, bundleTail, repoTail]
        let nameKeys: [String] = rawNameKeys.map(key).filter { !$0.isEmpty }
        let version = VersionCompare.normalized(release.tagName)
        func matchesName(_ asset: GitHubRelease.Asset) -> Bool {
            let assetKey = key(asset.name)
            return nameKeys.contains { assetKey.contains($0) }
        }
        func matchesVersion(_ asset: GitHubRelease.Asset) -> Bool {
            !version.isEmpty && asset.name.lowercased().contains(version)
        }
        let tiers = [ipas.filter { matchesName($0) && matchesVersion($0) },
                     ipas.filter { matchesName($0) },
                     ipas.filter { matchesVersion($0) }]
        for tier in tiers where !tier.isEmpty {
            return tier.count == 1 ? tier.first : nil
        }
        return nil
    }

    public static let releasePageSize = 100
    public static let maxReleasePages = 10

    public static func releasesURL(repo: String, page: Int = 1) -> URL? {
        guard (1...maxReleasePages).contains(page) else { return nil }
        return URL(string: "https://api.github.com/repos/\(repo)/releases"
            + "?per_page=\(releasePageSize)&page=\(page)")
    }

    public enum ReleasePagination: Equatable, Sendable {
        case nextPage(Int)
        case complete
        /// All 10 pages were full, so releases beyond the check
        /// limit may exist; the result must not be updated.
        case incomplete
    }

    public static func pagination(afterPage page: Int,
                                  receivedCount: Int) -> ReleasePagination {
        if receivedCount < releasePageSize { return .complete }
        return page < maxReleasePages ? .nextPage(page + 1) : .incomplete
    }

    // MARK: - AltStore source

    public struct AltStoreSource: Decodable, Sendable {
        public var apps: [App]
        public struct App: Decodable, Sendable {
            public var name: String
            public var bundleIdentifier: String
            public var versions: [Version]?
            public var version: String?       // legacy single-version form
            public var downloadURL: URL?
            public struct Version: Decodable, Sendable {
                public var version: String
                public var downloadURL: URL?
                public var localizedDescription: String?
            }
        }
    }

    public static func update(from source: AltStoreSource,
                              for app: TrackedApp) -> AvailableUpdate? {
        guard let entry = source.apps.first(where: { $0.bundleIdentifier == app.id })
        else { return nil }
        if let versions = entry.versions, !versions.isEmpty {
            let newer = versions.filter {
                (app.channel == .beta || !prerelease($0.version)) &&
                VersionCompare.isNewer($0.version, than: app.installedVersion)
            }
            guard let best = newer.max(by: {
                VersionCompare.compare($0.version, $1.version) < 0
            }) else { return nil }
            return AvailableUpdate(
                appID: app.id, appName: entry.name, version: best.version,
                downloadURL: best.downloadURL,
                releaseNotes: best.localizedDescription, isPrerelease: prerelease(best.version))
        }
        guard let v = entry.version, app.channel == .beta || !prerelease(v),
              VersionCompare.isNewer(v, than: app.installedVersion)
        else { return nil }
        return AvailableUpdate(
            appID: app.id, appName: entry.name, version: v,
            downloadURL: entry.downloadURL,
            releaseNotes: nil, isPrerelease: prerelease(v))
    }

    /// Local-notification content for a found update. The app layer
    /// schedules it with UNUserNotificationCenter; kept pure here.
    public static func notificationText(for update: AvailableUpdate)
        -> (title: String, body: String) {
        (title: "\(update.appName) \(update.version)",
         body: update.isPrerelease ? "测试版更新可用" : "新版本可用")
    }
}
