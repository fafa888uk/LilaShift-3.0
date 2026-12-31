// SPDX-License-Identifier: GPL-3.0-only
// Line G1 group 1 — file organisation for the W6 browser:
// extended open scope + Go to Path (W-01), sorting + A–Z section
// index (W-13), recursive search inside folders (W-14) and
// Largest Files (W-15). Design reference: kolbicz/WQFiles
// (GPL-3.0); see THIRD_PARTY_NOTICES.md. No upstream code is
// copied; everything runs over LilaShift's existing access layer
// (`W6FileBrowser` / `GXCustomizationAccess` leased listing) —
// this file adds no new bridge and no direct worse_query call.
//
// Honesty rules: a scope root that cannot be listed yields an
// empty listing through the existing browser, never invented
// entries; System Data is read-only by construction (it is only
// ever passed to listing/measurement, and the operations layer
// refuses it — see `W6FileOperations.isReadOnlyScope`).
import Foundation

// MARK: - W-01 Extended open scope

/// One extra starting scope beyond the app's own container:
/// the app bundle, shared system groups resolved by name, and
/// the read-only system data area.
struct W6ScopeRoot: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let url: URL
    let readOnly: Bool
}

enum W6ExtendedScope {
    /// Well-known shared group identifiers tried one by one when
    /// building the System Groups scope. A group is only listed
    /// when the system actually resolves it to a container —
    /// unresolved names are skipped, never shown as empty groups.
    static let systemGroupCandidates: [String] = [
        "group.com.apple.FileProvider.LocalStorage",
        "group.com.apple.chrono",
        "group.com.apple.notes",
        "group.com.apple.reminders",
        "group.com.apple.shortcuts",
        "group.com.apple.transcriptBackgroundAssets",
        "group.com.apple.weather",
    ]

    /// Extra roots: the app's own bundle (read-only), every
    /// system group the system resolves, any user-added group
    /// name that resolves, and the system data directory
    /// (read-only listing only).
    static func extraRoots(customGroupIDs: [String] = []) -> [W6ScopeRoot] {
        var roots: [W6ScopeRoot] = []
        let bundle = Bundle.main.bundleURL
        roots.append(W6ScopeRoot(id: "bundle:" + bundle.path,
                                 title: L("App Bundle"), url: bundle, readOnly: true))
        let fm = FileManager.default
        for groupID in systemGroupCandidates + customGroupIDs {
            guard let url = fm.containerURL(forSecurityApplicationGroupIdentifier: groupID) else { continue }
            roots.append(W6ScopeRoot(id: "sysgroup:" + groupID, title: groupID,
                                     url: url, readOnly: false))
        }
        let systemData = URL(fileURLWithPath: "/var/mobile/Library", isDirectory: true)
        roots.append(W6ScopeRoot(id: "systemdata:" + systemData.path,
                                 title: L("System Data (read-only)"), url: systemData,
                                 readOnly: true))
        return roots
    }

    /// Whether a path sits inside a read-only scope (system data
    /// or the app bundle). The operations layer refuses writes
    /// there; listing and measurement stay allowed.
    static func isReadOnlyScope(path: String) -> Bool {
        if path.hasPrefix("/var/mobile/Library") { return true }
        let bundlePath = Bundle.main.bundleURL.standardizedFileURL.path
        return path == bundlePath || path.hasPrefix(bundlePath + "/")
    }
}

// MARK: - W-01 Go to Path

enum W6GoToPath {
    enum Resolution: Equatable, Sendable {
        /// Absolute path exists; `isDirectory` tells the caller
        /// whether to navigate into it or select the file.
        case found(path: String, isDirectory: Bool)
        case notFound(path: String)
        case notAbsolute(input: String)
    }

    /// Resolves a user-typed absolute path. Existence is checked
    /// directly first; when the direct check fails the path may
    /// live in another app's container, so the parent directory
    /// is probed through the held-lease listing
    /// (`W6FileBrowser.leasedEntries`) before declaring it
    /// missing — a path is only "not found" when neither route
    /// can see it.
    static func resolve(_ rawInput: String) -> Resolution {
        let input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard input.hasPrefix("/") else { return .notAbsolute(input: rawInput) }
        let path = URL(fileURLWithPath: input).standardizedFileURL.path
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) {
            return .found(path: path, isDirectory: isDirectory.boolValue)
        }
        let parent = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        if let entries = W6FileBrowser.leasedEntries(atPath: parent),
           let match = entries.first(where: { $0.name == name }) {
            return .found(path: match.id, isDirectory: match.isDirectory)
        }
        return .notFound(path: path)
    }

    /// Splits an absolute file path into (parent directory,
    /// file name) so the browser can navigate to the parent and
    /// highlight the file.
    static func parentAndName(of path: String) -> (directory: String, name: String) {
        ((path as NSString).deletingLastPathComponent, (path as NSString).lastPathComponent)
    }
}

// MARK: - W-13 Sorting + A–Z index

enum W6SortOrder: String, CaseIterable, Codable, Sendable {
    case name
    case modifiedDate
    case createdDate
    case size

    var title: String {
        switch self {
        case .name: return L("Name")
        case .modifiedDate: return L("Modified date")
        case .createdDate: return L("Created date")
        case .size: return L("Size")
        }
    }
}

enum W6Sorting {
    /// Sorts one listing. Directories always come first (the
    /// browser's long-standing convention); within each group the
    /// chosen key applies, with the name as a stable tie-break.
    /// Creation dates are read from the file system at sort time
    /// because `W6FileEntry` does not carry them.
    static func sorted(_ entries: [W6FileEntry], by order: W6SortOrder) -> [W6FileEntry] {
        entries.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            switch order {
            case .name:
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .modifiedDate:
                let a = lhs.modifiedAt ?? .distantPast, b = rhs.modifiedAt ?? .distantPast
                if a != b { return a > b }
            case .createdDate:
                let a = creationDate(of: lhs) ?? .distantPast, b = creationDate(of: rhs) ?? .distantPast
                if a != b { return a > b }
            case .size:
                if lhs.byteCount != rhs.byteCount { return lhs.byteCount > rhs.byteCount }
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    static func creationDate(of entry: W6FileEntry) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: entry.id))?[.creationDate] as? Date
    }

    /// A–Z section grouping for long name-sorted listings:
    /// returns (section title, entries) pairs in letter order,
    /// with non-letter names grouped under "#". Only meaningful
    /// for the name sort; callers show the index only then.
    static func sections(_ entries: [W6FileEntry]) -> [(title: String, entries: [W6FileEntry])] {
        // Sections follow the order the (already sorted) entries
        // arrive in — directories sort first, so re-sorting the
        // section titles alphabetically would bury the folder
        // section behind file sections. The "#" bucket (names
        // with no leading ASCII letter) always goes last, as in
        // `indexTitles`.
        var grouped: [String: [W6FileEntry]] = [:]
        var order: [String] = []
        for entry in entries {
            let key = sectionKey(for: entry.name)
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(entry)
        }
        let ordered = order.filter { $0 != "#" }
            + (order.contains("#") ? ["#"] : [])
        return ordered.map { (title: $0, entries: grouped[$0] ?? []) }
    }

    static func sectionKey(for name: String) -> String {
        guard let first = name.uppercased().first, first.isLetter, first.isASCII else { return "#" }
        return String(first)
    }

    static let indexTitles: [String] = "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { String($0) } + ["#"]
}

// MARK: - W-14 Recursive search

struct W6SearchResult: Equatable, Sendable {
    let entries: [W6FileEntry]
    let truncated: Bool
    let reachable: Bool
}

enum W6RecursiveSearch {
    static let maximumDepth = 12
    static let maximumResults = 500
    static let maximumVisited = 20_000

    /// Case-insensitive name search through every subfolder of
    /// `root`. Bounded like the rest of the browser: depth,
    /// visited-count and result caps stop the walk and report
    /// `truncated`, so a huge container cannot hang the caller
    /// and a partial result is never presented as complete.
    /// Symlinks are never followed.
    static func search(in root: URL, query: String) -> W6SearchResult {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return W6SearchResult(entries: [], truncated: false, reachable: true) }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return W6SearchResult(entries: [], truncated: false, reachable: false)
        }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: [], errorHandler: nil) else {
            return W6SearchResult(entries: [], truncated: false, reachable: false)
        }
        var found: [W6FileEntry] = []
        var visited = 0
        var truncated = false
        for case let url as URL in enumerator {
            visited += 1
            if visited > maximumVisited { truncated = true; break }
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true else { continue }
            // Depth cap, applied by hand: `DirectoryEnumerator`
            // has no settable depth limit, so a directory sitting
            // at the cap is yielded (and matched/collected like
            // any other entry) but never descended into — nothing
            // deeper than `maximumDepth` is ever produced, which
            // is exactly the result set a depth limit defines.
            // `level` counts from the root: its direct children
            // are level 1. Symlinked directories never reach this
            // point and are never descended into either way.
            if values.isDirectory == true, enumerator.level >= maximumDepth {
                enumerator.skipDescendants()
            }
            let name = url.lastPathComponent
            guard name.lowercased().contains(needle) else { continue }
            let isDir = values.isDirectory ?? false
            found.append(W6FileEntry(
                id: url.path, name: name, isDirectory: isDir,
                byteCount: isDir ? 0 : Int64(values.fileSize ?? 0),
                modifiedAt: values.contentModificationDate))
            if found.count >= maximumResults { truncated = true; break }
        }
        return W6SearchResult(entries: found, truncated: truncated, reachable: true)
    }
}

// MARK: - W-15 Largest Files

enum W6LargestFiles {
    static let limit = 100

    /// The largest regular files under `root`, measured with the
    /// same bounded walk discipline as search (no symlink
    /// following, visited cap, honest `truncated` flag), largest
    /// first, at most `limit` entries.
    static func largest(in root: URL, limit: Int = W6LargestFiles.limit) -> W6SearchResult {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return W6SearchResult(entries: [], truncated: false, reachable: false)
        }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: [], errorHandler: nil) else {
            return W6SearchResult(entries: [], truncated: false, reachable: false)
        }
        var files: [W6FileEntry] = []
        var visited = 0
        var truncated = false
        for case let url as URL in enumerator {
            visited += 1
            if visited > W6RecursiveSearch.maximumVisited { truncated = true; break }
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true, values.isRegularFile == true else { continue }
            files.append(W6FileEntry(
                id: url.path, name: url.lastPathComponent, isDirectory: false,
                byteCount: Int64(values.fileSize ?? 0),
                modifiedAt: values.contentModificationDate))
        }
        files.sort { $0.byteCount > $1.byteCount }
        if files.count > limit { truncated = true }
        return W6SearchResult(entries: Array(files.prefix(limit)), truncated: truncated, reachable: true)
    }
}
