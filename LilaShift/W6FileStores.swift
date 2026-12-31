// SPDX-License-Identifier: GPL-3.0-only
// Line G1 group 3 — the W6 browser's local stores: favorites
// that follow an app into its new container (W-02/W-03),
// recents + clipboard path (W-16 / 2-38), the file-settings
// governance set (W-24), the browser settings page values
// (2-17) and the Apps page filter (W-27). Design references:
// kolbicz/WQFiles (GPL-3.0) and QuinnTangO/3106 `FileFavoritesStore`
// (GPL-3.0); see THIRD_PARTY_NOTICES.md. No upstream code is
// copied. All stores are plain Codable JSON under the app's
// Application Support, injectable roots for tests.
import Foundation

private enum W6StoreIO {
    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to url: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(value) {
            try? data.write(to: url, options: [.atomic])
        }
    }

    static var supportRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LilaShiftFileBrowser", isDirectory: true)
    }
}

// MARK: - W-02/W-03 Favorites (follow the app to a new container)

/// One favorite folder. The durable identity is the app
/// (`bundleID`) plus the path *inside* its container
/// (`relativePath`): when the app is reinstalled and its
/// container UUID changes, the favorite re-resolves against the
/// app's current container instead of pointing at a dead path
/// (W-03). Favorites outside any app container keep their raw
/// path and are reported unresolved when the path is gone.
struct W6Favorite: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var title: String
    var bundleID: String?
    var relativePath: String
    var rawPath: String
    var addedAt: Date
}

enum W6FavoriteStore {
    static var fileOverride: URL?
    private static var fileURL: URL { fileOverride ?? W6StoreIO.supportRoot.appendingPathComponent("favorites.json") }

    static func load() -> [W6Favorite] { W6StoreIO.load([W6Favorite].self, from: fileURL) ?? [] }

    static func save(_ favorites: [W6Favorite]) { W6StoreIO.save(favorites, to: fileURL) }

    /// Builds a favorite for a browsed folder. When the folder
    /// sits inside a known app's container, the favorite is
    /// stored by app identity + relative path (W-03); otherwise
    /// the raw path is stored.
    static func makeFavorite(path: String, title: String,
                             apps: [W6CrossAppTarget]) -> W6Favorite {
        for app in apps {
            guard let container = app.containerPath else { continue }
            if path == container || path.hasPrefix(container + "/") {
                let relative = path == container ? "" : String(path.dropFirst(container.count + 1))
                return W6Favorite(id: UUID().uuidString, title: title, bundleID: app.bundleID,
                                  relativePath: relative, rawPath: path, addedAt: Date())
            }
        }
        return W6Favorite(id: UUID().uuidString, title: title, bundleID: nil,
                          relativePath: "", rawPath: path, addedAt: Date())
    }

    @discardableResult
    static func add(path: String, title: String, apps: [W6CrossAppTarget]) -> W6Favorite {
        var favorites = load()
        let favorite = makeFavorite(path: path, title: title, apps: apps)
        favorites.removeAll { $0.rawPath == path || ($0.bundleID == favorite.bundleID && favorite.bundleID != nil && $0.relativePath == favorite.relativePath) }
        favorites.insert(favorite, at: 0)
        save(favorites)
        return favorite
    }

    static func remove(id: String) {
        save(load().filter { $0.id != id })
    }

    static func isFavorite(path: String, apps: [W6CrossAppTarget]) -> Bool {
        load().contains { resolve($0, apps: apps) == path }
    }

    /// Resolves a favorite to a live path. For an app-bound
    /// favorite the app's *current* container is used, so a
    /// reinstalled app (new container UUID) is followed
    /// automatically; the stored raw path is the fallback when
    /// the app cannot be listed. Returns nil when neither route
    /// reaches an existing directory.
    static func resolve(_ favorite: W6Favorite, apps: [W6CrossAppTarget]) -> String? {
        let fm = FileManager.default
        if let bundleID = favorite.bundleID,
           let app = apps.first(where: { $0.bundleID == bundleID }),
           let container = app.containerPath {
            let candidate = favorite.relativePath.isEmpty
                ? container
                : container + "/" + favorite.relativePath
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: candidate, isDirectory: &isDirectory), isDirectory.boolValue {
                return candidate
            }
        }
        var isDirectory: ObjCBool = false
        if fm.fileExists(atPath: favorite.rawPath, isDirectory: &isDirectory), isDirectory.boolValue {
            return favorite.rawPath
        }
        return nil
    }
}

// MARK: - W-16 / 2-38 Recents + clipboard path

/// One recent item: a folder or file the user opened, with the
/// owning app's bundle ID when known (W-16 shows the app).
struct W6RecentItem: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let path: String
    let isDirectory: Bool
    let bundleID: String?
    var visitedAt: Date
}

enum W6RecentStore {
    /// 2-38 caps the recent-directories list at 15.
    static let directoryLimit = 15
    static let itemLimit = 50

    static var fileOverride: URL?
    private static var fileURL: URL { fileOverride ?? W6StoreIO.supportRoot.appendingPathComponent("recents.json") }

    static func load() -> [W6RecentItem] { W6StoreIO.load([W6RecentItem].self, from: fileURL) ?? [] }

    static func record(path: String, isDirectory: Bool, bundleID: String? = nil) {
        var items = load()
        items.removeAll { $0.path == path }
        items.insert(W6RecentItem(id: UUID().uuidString, path: path, isDirectory: isDirectory,
                                  bundleID: bundleID, visitedAt: Date()), at: 0)
        // Keep at most `directoryLimit` directories and
        // `itemLimit` items overall, most recent first.
        var directories = 0
        items = items.filter { item in
            if item.isDirectory {
                directories += 1
                return directories <= directoryLimit
            }
            return true
        }
        W6StoreIO.save(Array(items.prefix(itemLimit)), to: fileURL)
    }

    static func remove(path: String) {
        W6StoreIO.save(load().filter { $0.path != path }, to: fileURL)
    }

    static func clear() { W6StoreIO.save([W6RecentItem](), to: fileURL) }

    static func recentDirectories() -> [W6RecentItem] { load().filter(\.isDirectory) }
}

enum W6ClipboardPath {
    /// Extracts an absolute path from clipboard text (2-38:
    /// paste a copied path and jump straight to it). Accepts a
    /// bare path or a `file://` URL; anything else is not a path.
    static func path(fromClipboardText text: String?) -> String? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.hasPrefix("file://") {
            return URL(string: raw)?.path
        }
        guard raw.hasPrefix("/"), !raw.contains("\n") else { return nil }
        return raw
    }
}

// MARK: - W-24 File settings governance

/// The file-line governance switches (W-24). Defaults match
/// the safe posture: deleting allowed but routed to Recently
/// Deleted, reopen-last-folder on, counts and folder sizes off
/// (they cost a walk per row).
struct W6FileSettings: Codable, Equatable, Sendable {
    var allowDeleting: Bool = true
    var shortcutsReadEnabled: Bool = false
    var shortcutsWriteEnabled: Bool = false
    var keepDataBeforeRestore: Bool = true
    var reopenLastFolder: Bool = true
    var showItemCounts: Bool = false
    var showFolderSizes: Bool = false
    /// Last folder shown in the browser, for Reopen Last Folder.
    var lastFolderPath: String? = nil
    /// User-added system group names (W-01 manual add).
    var customGroupIDs: [String] = []

    private static let key = "w6.fileSettings.v1"

    static func load(defaults: UserDefaults = .standard) -> W6FileSettings {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(W6FileSettings.self, from: data) else {
            return W6FileSettings()
        }
        return decoded
    }

    func save(defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.key)
        }
    }
}

// MARK: - 2-17 Browser settings

enum W6ListStyle: String, CaseIterable, Codable, Sendable {
    case plain
    case grouped
}

/// Browser-appearance settings (2-17): inode display, list
/// style and font size for the file browser.
struct W6BrowserSettings: Codable, Equatable, Sendable {
    var showInode: Bool = false
    var listStyle: W6ListStyle = .plain
    /// Point size for entry names, clamped to a readable range.
    var fontSize: Double = 15

    static let fontSizeRange: ClosedRange<Double> = 12...22

    var clampedFontSize: Double { min(max(fontSize, Self.fontSizeRange.lowerBound), Self.fontSizeRange.upperBound) }

    private static let key = "w6.browserSettings.v1"

    static func load(defaults: UserDefaults = .standard) -> W6BrowserSettings {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(W6BrowserSettings.self, from: data) else {
            return W6BrowserSettings()
        }
        return decoded
    }

    func save(defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.key)
        }
    }
}

/// Inode for one entry when the browser settings ask for it
/// (2-17); nil when the file cannot be stat'ed.
enum W6Inode {
    static func of(path: String) -> UInt64? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return UInt64(info.st_ino)
    }
}

// MARK: - W-27 Apps page filter + copyable identity

enum W6AppFilter: String, CaseIterable, Sendable {
    case all
    case apple
    case thirdParty
    case backedUp
    case installed
    case uninstalled

    var title: String {
        switch self {
        case .all: return L("All")
        case .apple: return L("Apple")
        case .thirdParty: return L("Third-party")
        case .backedUp: return L("Backed up")
        case .installed: return L("Installed")
        case .uninstalled: return L("Not installed")
        }
    }

    /// Apple apps are the ones whose bundle ID carries an
    /// `com.apple.` prefix; everything else is third-party.
    static func isApple(_ app: W6CrossAppTarget) -> Bool {
        app.bundleID.hasPrefix("com.apple.")
    }

    static func apply(_ filter: W6AppFilter, to apps: [W6CrossAppTarget],
                      backedUpBundleIDs: Set<String>,
                      uninstalledBundleIDs: Set<String>) -> [W6CrossAppTarget] {
        switch filter {
        case .all: return apps
        case .apple: return apps.filter { isApple($0) }
        case .thirdParty: return apps.filter { !isApple($0) }
        case .backedUp: return apps.filter { backedUpBundleIDs.contains($0.bundleID) }
        case .installed: return apps.filter { !uninstalledBundleIDs.contains($0.bundleID) }
        case .uninstalled: return apps.filter { uninstalledBundleIDs.contains($0.bundleID) }
        }
    }

    /// The long-press copy payloads for one app row (W-27):
    /// bundle ID and container path, each copied separately.
    static func copyValues(for app: W6CrossAppTarget) -> (bundleID: String, containerPath: String?) {
        (app.bundleID, app.containerPath)
    }
}
