// SPDX-License-Identifier: GPL-3.0-only
// App source store core: AltStore/ESign-format source subscriptions,
// catalog browsing models and the auto-update decision planner.
//
// Licence note (checked 2026-12-21): the AltStore source JSON
// format is a public interchange format; AltStore itself is
// AGPL-3.0 and Feather is GPL-3.0, BatSign's licence could not be
// verified, so this module borrows only the format and the
// product flow (subscribe -> browse -> download -> sign ->
// install -> auto-update). No code was copied from any of them;
// the parser, planner and UI here are original LilaShift code.
import Foundation

/// One subscribed AltStore-format source. `name` is filled in
/// after the first successful fetch; the URL is the identity.
public struct AppSourceSubscription: Identifiable, Codable, Equatable, Sendable {
    public var url: URL
    public var name: String?
    public var addedAt: Date
    public var id: String { url.absoluteString }

    public init(url: URL, name: String? = nil, addedAt: Date = Date()) {
        self.url = url
        self.name = name
        self.addedAt = addedAt
    }

    // Source URLs can carry private path components or access tokens.
    var shortReference: String { url.host ?? "HTTPS" }
    var rowID: String { String(AppSourceFormat.syntheticID(name: id, subtitle: nil, version: nil, size: nil).dropFirst(6)) }

    public var displayName: String {
        if let name, !name.isEmpty { return name }
        return shortReference
    }
}

public struct AppSourceVersion: Identifiable, Equatable, Sendable {
    public var version: String
    public var buildVersion: String?
    public var date: Date?
    public var downloadURL: URL?
    public var size: Int64?
    public var localizedDescription: String?
    public var minOSVersion: String?
    public var sha256: String?
    public var id: String { version + "|" + (buildVersion ?? "") }

    public init(version: String, buildVersion: String? = nil, date: Date? = nil,
                downloadURL: URL? = nil, size: Int64? = nil,
                localizedDescription: String? = nil, minOSVersion: String? = nil,
                sha256: String? = nil) {
        self.version = version
        self.buildVersion = buildVersion
        self.date = date
        self.downloadURL = downloadURL
        self.size = size
        self.localizedDescription = localizedDescription
        self.minOSVersion = minOSVersion
        self.sha256 = sha256?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Only plain HTTPS download links are ever offered for
    /// install; anything else in a source stays display-only.
    public var isInstallable: Bool {
        guard let downloadURL else { return false }
        if let sha256, sha256.utf8.count != 64 || !sha256.allSatisfy({ $0.isASCII && $0.isHexDigit }) { return false }
        return AppSourceFormat.isSafeHTTPS(downloadURL)
    }
}

public struct AppSourceApp: Identifiable, Equatable, Sendable {
    public var name: String
    public var bundleIdentifier: String
    public var developerName: String?
    public var localizedDescription: String?
    public var iconURL: URL?
    public var screenshotURLs: [URL]
    public var tabletScreenshotURLs: [URL] = []

    /// Device-specific sources may provide only one family. Keep the original
    /// fallback available on a narrow iPad window as well as on iPhone.
    func screenshots(tablet: Bool) -> [URL] {
        let preferred = tablet ? tabletScreenshotURLs : screenshotURLs
        return preferred.isEmpty ? (tablet ? screenshotURLs : tabletScreenshotURLs) : preferred
    }
    public var subtitle: String?
    /// ESign sources can lock entries behind an unlock code;
    /// locked entries carry no download URL until unlocked in
    /// the source's own app, so they browse but cannot install.
    public var isLocked: Bool
    /// ESign entries have no bundleIdentifier; a stable synthetic
    /// ID is derived for identity only and never shown as a real
    /// bundle ID or used to verify a downloaded IPA.
    public private(set) var hasSyntheticBundleID: Bool

    public var versions: [AppSourceVersion]
    public var id: String { bundleIdentifier }

    public init(name: String, bundleIdentifier: String, developerName: String? = nil,
                localizedDescription: String? = nil, iconURL: URL? = nil,
                screenshotURLs: [URL] = [], tabletScreenshotURLs: [URL] = [],
                versions: [AppSourceVersion] = [],
                subtitle: String? = nil, isLocked: Bool = false, synthetic: Bool = false) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.developerName = developerName
        self.localizedDescription = localizedDescription
        self.iconURL = iconURL
        self.screenshotURLs = screenshotURLs
        self.tabletScreenshotURLs = tabletScreenshotURLs
        self.versions = versions
        self.subtitle = subtitle
        self.isLocked = isLocked
        self.hasSyntheticBundleID = synthetic
    }

    public var latestVersion: AppSourceVersion? { versions.first }

    /// The version a one-tap install uses: the newest valid
    /// version with a safe HTTPS link, else the first listed
    /// installable entry (legacy sources with odd version text).
    public var installableVersion: AppSourceVersion? {
        versions.first { $0.isInstallable && VersionCompare.isValidVersion($0.version) }
            ?? versions.first { $0.isInstallable }
    }
}

public struct AppSourceCatalog: Equatable, Sendable {
    public var name: String?
    public var identifier: String?
    public var subtitle: String?
    public var iconURL: URL?
    public var message: String?
    public var apps: [AppSourceApp]
    public var skippedApps: Int = 0

    public init(name: String? = nil, identifier: String? = nil, subtitle: String? = nil,
                iconURL: URL? = nil, message: String? = nil,
                apps: [AppSourceApp] = []) {
        self.name = name
        self.identifier = identifier
        self.subtitle = subtitle
        self.iconURL = iconURL
        self.message = message
        self.apps = apps
    }
}

public enum AppSourceFormat {
    struct ImportPreview: Equatable {
        var accepted: [URL] = []
        var duplicates = 0
        var invalid = 0
        var tooMany = false
    }

    static func preview(_ text: String, existing: [URL]) -> ImportPreview {
        var result = ImportPreview()
        guard text.utf8.count <= 64 * 1024 else { result.tooMany = true; return result }
        let lines = text.split(whereSeparator: \.isNewline)
        guard lines.count <= 20 else { result.tooMany = true; return result }
        var known = Set(existing.map(sourceKey))
        for line in lines {
            let row = line.trimmingCharacters(in: .whitespaces)
            if row.isEmpty { continue }
            guard let url = validatedSourceURL(row) else { result.invalid += 1; continue }
            guard known.insert(sourceKey(url)).inserted else { result.duplicates += 1; continue }
            result.accepted.append(url)
        }
        return result
    }

    public static func isSafeHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false
            && url.user == nil && url.password == nil && url.fragment == nil
    }

    /// A user-entered source address: HTTPS only, no embedded
    /// credentials or fragment. A query string is allowed here
    /// (some sources need one); the update tracker applies its
    /// own stricter rule when it registers the app.
    public static func validatedSourceURL(_ text: String) -> URL? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.count <= 6144, !trimmed.isEmpty else { return nil }
        if let outer = URLComponents(string: trimmed),
           ["altstore", "sidestore"].contains(outer.scheme?.lowercased() ?? "") {
            guard outer.host?.lowercased() == "source", outer.path.isEmpty || outer.path == "/",
                  outer.user == nil, outer.password == nil, outer.port == nil, outer.fragment == nil,
                  let entries = outer.queryItems, entries.count == 1, entries.first?.name.lowercased() == "url",
                  let value = entries.first?.value, value.lowercased().hasPrefix("https://") else { return nil }
            trimmed = value
        }
        guard trimmed.count <= 2048, !trimmed.contains(where: \.isWhitespace),
              !trimmed.contains("\\"), trimmed.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        // Bare host typed by hand (apt.91ios.fun): assume HTTPS.
        if !trimmed.contains("://") {
            guard trimmed.contains("."), !trimmed.contains(" ") else { return nil }
            trimmed = "https://" + trimmed
        }
        guard var url = URL(string: trimmed), isSafeHTTPS(url) else { return nil }
        // Known ESign source host: the catalog lives at /appstore,
        // the bare root is not a source document.
        if url.host?.lowercased() == "apt.91ios.fun",
           url.path.isEmpty || url.path == "/" {
            url = url.appendingPathComponent("appstore")
        }
        return url
    }

    static func isValidBundleIdentifier(_ id: String) -> Bool {
        guard id.count <= 255, id.contains(".") else { return false }
        return id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
            && !id.hasPrefix(".") && !id.hasSuffix(".") && !id.contains("..")
    }

    // MARK: Decoding (tolerant: unknown/missing fields never
    // fail the whole source, broken entries are skipped)

    static let officialCatalog = "https://cdn.altstore.io/file/altstore/apps.json"

    static func sourceKey(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        components.host = components.host?.lowercased()
        components.scheme = components.scheme?.lowercased()
        if components.port == 443 { components.port = nil }
        if components.path.isEmpty { components.path = "/" }
        let normalized = components.string ?? url.absoluteString
        return normalized == "https://apps.altstore.io/" ? officialCatalog : normalized
    }

    /// A malformed optional article must not hide all other apps.
    private struct CatalogEntry<T: Decodable>: Decodable {
        let item: T?
        init(from decoder: Decoder) throws { item = try? T(from: decoder) }
    }

    private struct RawSource: Decodable {
        var name: String?
        var identifier: String?
        var subtitle: String?
        var message: String?
        var iconURL: FlexibleURL?
        var sourceicon: FlexibleURL?
        var apps: [CatalogEntry<RawApp>]
    }

    /// ESign sources emit empty strings for missing URLs; a
    /// plain URL field would fail the whole catalog decode.
    private struct FlexibleURL: Decodable {
        var value: URL?
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let text = (try? container.decode(String.self))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            value = text.flatMap { $0.isEmpty ? nil : URL(string: $0) }
        }
    }

    private struct FlexibleString: Decodable {
        var value: String?
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) { value = text }
            else if let int = try? container.decode(Int.self) { value = String(int) }
            else if let bool = try? container.decode(Bool.self) { value = bool ? "1" : "0" }
            else { value = nil }
        }
    }

    // Accept both generations of the catalogue. Malformed presentation
    // metadata must not make an otherwise usable application disappear.
    private struct Screens: Decodable {
        var phone: [URL] = []
        var tablet: [URL] = []

        private struct ImageEntry: Decodable {
            let url: URL?
            private enum Keys: String, CodingKey { case imageURL }
            init(from decoder: Decoder) throws {
                if let box = try? decoder.container(keyedBy: Keys.self) {
                    url = (try? box.decode(FlexibleURL.self, forKey: .imageURL))?.value
                } else {
                    url = (try? FlexibleURL(from: decoder))?.value
                }
            }
        }
        private enum Family: String, CodingKey { case iphone, ipad }
        init(from decoder: Decoder) throws {
            func unique(_ entries: [ImageEntry]?) -> [URL] {
                guard let entries else { return [] }
                var seen = Set<String>()
                var urls: [URL] = []
                for item in entries {
                    guard let url = item.url, url.absoluteString.utf8.count <= 4096,
                          AppSourceFormat.isSafeHTTPS(url),
                          seen.insert(url.absoluteString).inserted else { continue }
                    urls.append(url)
                    if urls.count == 32 { break }
                }
                return urls
            }
            if let box = try? decoder.container(keyedBy: Family.self) {
                phone = unique(try? box.decode([ImageEntry].self, forKey: .iphone))
                tablet = unique(try? box.decode([ImageEntry].self, forKey: .ipad))
            } else {
                phone = unique(try? [ImageEntry](from: decoder))
            }
        }
    }

    private struct RawApp: Decodable {
        var name: String?
        var bundleIdentifier: String?
        var developerName: String?
        var localizedDescription: String?
        var subtitle: String?
        var lock: FlexibleString?
        var iconURL: FlexibleURL?
        var screenshotURLs: Screens?
        var screenshots: Screens?
        var versions: [CatalogEntry<RawVersion>]?
        var sha256: String?
        // Legacy single-version form.
        var version: String?
        var versionDate: String?
        var versionDescription: String?
        var downloadURL: FlexibleURL?
        var size: FlexibleInt64?
    }

    private struct RawVersion: Decodable {
        var version: String?
        var buildVersion: FlexibleString?
        var sha256: String?
        var date: String?
        var downloadURL: FlexibleURL?
        var size: FlexibleInt64?
        var localizedDescription: String?
        var minOSVersion: String?
    }

    /// AltStore writes `size` as an integer, but some generators
    /// emit a float or a string; accept all three.
    private struct FlexibleInt64: Decodable {
        var value: Int64
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let int = try? container.decode(Int64.self) { value = int }
            else if let double = try? container.decode(Double.self) { value = Int64(exactly: double) ?? 0 }
            else if let text = try? container.decode(String.self), let int = Int64(text) { value = int }
            else { value = 0 }
        }
    }

    public static func parse(_ data: Data) throws -> AppSourceCatalog {
        let raw = try JSONDecoder().decode(RawSource.self, from: data)
        var seen = Set<String>()
        var apps: [AppSourceApp] = []
        for wrapped in raw.apps {
            try Task.checkCancellation()
            guard let entry = wrapped.item else { continue }
            guard let name = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty else { continue }
            // AltStore entries carry a real bundle ID; ESign
            // entries do not, so derive a stable synthetic ID
            // from name+subtitle+version+size for identity only.
            let missingID = (entry.bundleIdentifier ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let bundleID: String
            if let real = entry.bundleIdentifier, isValidBundleIdentifier(real) {
                bundleID = real
            } else if missingID {
                bundleID = syntheticID(
                    name: name, subtitle: entry.subtitle,
                    version: entry.version, size: entry.size?.value)
            } else { continue }
            guard seen.insert(bundleID).inserted else { continue }
            let locked = entry.lock.map { !["0", "false"].contains($0.value?.lowercased() ?? "") } ?? false
            let modern = entry.screenshots?.phone ?? []
            let tablet = entry.screenshots?.tablet ?? []
            apps.append(AppSourceApp(
                name: name,
                bundleIdentifier: bundleID,
                developerName: entry.developerName,
                localizedDescription: entry.localizedDescription
                    ?? entry.versionDescription,
                iconURL: entry.iconURL?.value.flatMap { isSafeHTTPS($0) ? $0 : nil },
                screenshotURLs: modern.isEmpty ? (entry.screenshotURLs?.phone ?? []) : modern,
                tabletScreenshotURLs: tablet.isEmpty ? (entry.screenshotURLs?.tablet ?? []) : tablet,
                versions: versions(of: entry, locked: locked),
                subtitle: entry.subtitle, isLocked: locked, synthetic: missingID))
        }
        guard raw.apps.isEmpty || !apps.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "No valid catalog items"))
        }
        var catalog = AppSourceCatalog(
            name: raw.name, identifier: raw.identifier, subtitle: raw.subtitle,
            iconURL: (raw.iconURL?.value ?? raw.sourceicon?.value)
                .flatMap { isSafeHTTPS($0) ? $0 : nil },
            message: raw.message, apps: apps)
        catalog.skippedApps = raw.apps.count - apps.count
        return catalog
    }

    private static func versions(of entry: RawApp, locked: Bool = false) -> [AppSourceVersion] {
        var list: [AppSourceVersion] = (entry.versions ?? []).compactMap { wrapped in
            guard let raw = wrapped.item else { return nil }
            guard let version = raw.version?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !version.isEmpty else { return nil }
            return AppSourceVersion(
                version: version, buildVersion: raw.buildVersion?.value,
                date: raw.date.flatMap(parseDate), downloadURL: locked ? nil : raw.downloadURL?.value,
                size: raw.size?.value, localizedDescription: raw.localizedDescription,
                minOSVersion: raw.minOSVersion, sha256: raw.sha256)
        }
        if list.isEmpty, let version = entry.version,
           !version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            list = [AppSourceVersion(
                version: version, date: entry.versionDate.flatMap(parseDate),
                downloadURL: locked ? nil : entry.downloadURL?.value, size: entry.size?.value,
                localizedDescription: entry.versionDescription, sha256: entry.sha256)]
        }
        // Dedupe identical version+build, keeping the first entry
        // that carries a download link.
        var byID: [String: AppSourceVersion] = [:]
        var order: [String] = []
        for version in list {
            if let existing = byID[version.id] {
                if existing.downloadURL == nil, version.downloadURL != nil {
                    byID[version.id] = version
                }
            } else {
                byID[version.id] = version
                order.append(version.id)
            }
        }
        let deduped = order.compactMap { byID[$0] }
        let valid = deduped.filter { VersionCompare.isValidVersion($0.version) }
            .sorted { VersionCompare.compare($0.version, $1.version) > 0 }
        let invalid = deduped.filter { !VersionCompare.isValidVersion($0.version) }
        return valid + invalid
    }

    static func syntheticID(name: String, subtitle: String?,
                            version: String?, size: Int64?) -> String {
        let seed = [name, subtitle ?? "", version ?? "", String(size ?? 0)]
            .joined(separator: "|")
        var hash: UInt64 = 1469598103934665603
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return "esign." + String(hash, radix: 16)
    }

    // Shared formatters: creating an ISO8601DateFormatter costs
    // milliseconds, and the old parseDate built three of them
    // per version date — a 4,883-entry source needed ~15,000
    // formatter allocations and appeared to hang on "parsing".
    // Formatters are thread-safe for date(from:) once configured,
    // and parse() runs on the reader actor, so share them.
    private static let fractionalISO8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let plainISO8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func parseDate(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let date = fractionalISO8601.date(from: trimmed) { return date }
        if let date = plainISO8601.date(from: trimmed) { return date }
        return dayFormatter.date(from: trimmed)
    }
}

// MARK: - Auto-update planning

/// A signed app that came from a source: where to look for a
/// newer version when its signature approaches expiry.
/// `installedBundleID` differs from `sourceBundleID` when the
/// package was renamed to the certificate's bound identifier.
public struct AppSourceInstalledLink: Codable, Equatable, Sendable, Identifiable {
    public var sourceBundleID: String
    public var installedBundleID: String
    public var appName: String
    public var sourceURL: URL
    public var installedVersion: String
    public var autoUpdate: Bool
    public var lastAttemptAt: Date?
    public var lastError: String?
    public var lastUpdatedAt: Date?
    public var id: String { installedBundleID }

    public init(sourceBundleID: String, installedBundleID: String, appName: String,
                sourceURL: URL, installedVersion: String, autoUpdate: Bool = true,
                lastAttemptAt: Date? = nil, lastError: String? = nil,
                lastUpdatedAt: Date? = nil) {
        self.sourceBundleID = sourceBundleID
        self.installedBundleID = installedBundleID
        self.appName = appName
        self.sourceURL = sourceURL
        self.installedVersion = installedVersion
        self.autoUpdate = autoUpdate
        self.lastAttemptAt = lastAttemptAt
        self.lastError = lastError
        self.lastUpdatedAt = lastUpdatedAt
    }
}

public enum AppSourceUpdateAction: Equatable, Sendable {
    /// Nothing to do (not due, switched off, or backing off).
    case none
    /// Due, but the source was not checked yet in this pass.
    case checkSource
    /// Due and a newer installable version exists: download,
    /// sign and install it instead of re-signing the old cache.
    case update(AppSourceVersion)
    /// Due and no newer version: the existing renewal of the
    /// cached package is the right action.
    case renewCached
}

public enum AppSourceUpdatePlanner {
    /// Same lead as SigningCenter's renewal window: attempts
    /// start 2 days before expiry (already-expired is due now).
    public static let renewalLead: TimeInterval = 2 * 86400
    /// A failed automatic update retries after 4 hours, matching
    /// the signing centre's per-app failure back-off; the cached
    /// renewal still runs in the meantime as the fallback.
    public static let failureBackoff: TimeInterval = 4 * 3600

    public static func isDue(expiry: Date?, now: Date) -> Bool {
        guard let expiry else { return false }
        return expiry.timeIntervalSince(now) <= renewalLead
    }

    /// Decide for one linked app. `available` is the source's
    /// newest installable version, or nil when the source has not
    /// been fetched in this pass (`sourceChecked == false`) or
    /// has nothing installable (`sourceChecked == true`).
    public static func action(link: AppSourceInstalledLink,
                              expiry: Date?,
                              autoRenewActive: Bool,
                              available: AppSourceVersion?,
                              sourceChecked: Bool,
                              now: Date) -> AppSourceUpdateAction {
        guard link.autoUpdate, autoRenewActive, isDue(expiry: expiry, now: now)
        else { return .none }
        if let attempt = link.lastAttemptAt, link.lastError != nil,
           now.timeIntervalSince(attempt) < failureBackoff {
            return .none
        }
        guard sourceChecked else { return .checkSource }
        if let available, available.isInstallable,
           VersionCompare.isNewer(available.version, than: link.installedVersion) {
            return .update(available)
        }
        return .renewCached
    }
}
