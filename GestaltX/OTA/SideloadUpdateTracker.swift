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

public struct AvailableUpdate: Identifiable, Sendable, Equatable {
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
        let ipa = best.assets.first { $0.name.lowercased().hasSuffix(".ipa") }
        return AvailableUpdate(
            appID: app.id, appName: app.name, version: best.tagName,
            downloadURL: ipa?.browserDownloadURL,
            releaseNotes: best.body, isPrerelease: best.prerelease || prerelease(best.tagName))
    }

    public static func releasesURL(repo: String) -> URL? {
        URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=20")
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
         body: update.isPrerelease ? LilaCopy.localized("测试版更新可用", "A prerelease update is available") : LilaCopy.localized("新版本可用", "A new version is available"))
    }
}
