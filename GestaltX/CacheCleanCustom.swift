// SPDX-License-Identifier: GPL-3.0-only
//
//  CacheCleanCustom.swift
//  缓存清理增强 (W-22): user-picked folders in the cache
//  cleaner, richer selection sets, and a per-app cleaning log.
//
//  Design reference: WQ Files by kolbicz (GPL-3.0,
//  https://github.com/kolbicz/WQFiles), whose Cache Cleaner
//  lets the user long-press any folder to add it to the
//  cleaner ("Add to Cache Cleaner"), in two modes — Always
//  Select and Select by Hand — stored per app so the rule
//  follows the app when its container moves. No WQ Files code
//  is copied; the stores below are LilaShift's own, layered on
//  the existing `CacheCleanEngine` write path and its tier
//  policy (custom folders still pass every hard refusal).
//
//  Identity rule: a rule stores the app's bundle ID plus a
//  container-relative path — never an absolute container path —
//  so a container UUID change (reinstall, container migration)
//  cannot strand or misdirect it: the current container is
//  resolved from the bundle ID at scan/clean time.

import Foundation

/// How a custom folder joins a cleaning round.
enum CacheCleanCustomMode: String, Codable, Equatable, Sendable {
    /// Pre-selected in every scan, cleaned with the batch.
    case alwaysSelect
    /// Listed with its own Clean button; never pre-selected.
    case selectByHand
}

/// One user-added folder in the cache cleaner.
struct CacheCleanCustomRule: Codable, Equatable, Identifiable, Sendable {
    let id: String
    /// App identity the rule follows across container moves.
    let bundleID: String
    let appName: String
    /// Path inside the app's container (never absolute).
    let relativePath: String
    var mode: CacheCleanCustomMode

    init(bundleID: String, appName: String, relativePath: String,
         mode: CacheCleanCustomMode) {
        self.id = bundleID + "|" + relativePath
        self.bundleID = bundleID
        self.appName = appName
        self.relativePath = relativePath
        self.mode = mode
    }
}

/// Persistence for custom rules (UserDefaults JSON).
enum CacheCleanCustomRuleStore {
    static let defaultsKey = "cacheCleanCustomRules.v1"

    static func load(from defaults: UserDefaults = .standard) -> [CacheCleanCustomRule] {
        guard let data = defaults.data(forKey: defaultsKey),
              let rules = try? JSONDecoder().decode([CacheCleanCustomRule].self, from: data)
        else { return [] }
        return rules
    }

    static func save(_ rules: [CacheCleanCustomRule],
                     to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(rules) {
            defaults.set(data, forKey: defaultsKey)
        }
    }

    /// Adds (or replaces, same app + path) a rule and persists.
    @discardableResult
    static func add(_ rule: CacheCleanCustomRule,
                    to defaults: UserDefaults = .standard) -> [CacheCleanCustomRule] {
        var rules = load(from: defaults).filter { $0.id != rule.id }
        rules.append(rule)
        rules.sort { ($0.appName, $0.relativePath) < ($1.appName, $1.relativePath) }
        save(rules, to: defaults)
        return rules
    }

    @discardableResult
    static func remove(id: String,
                       from defaults: UserDefaults = .standard) -> [CacheCleanCustomRule] {
        let rules = load(from: defaults).filter { $0.id != id }
        save(rules, to: defaults)
        return rules
    }

    static func rules(forBundleID bundleID: String,
                      in rules: [CacheCleanCustomRule]) -> [CacheCleanCustomRule] {
        rules.filter { $0.bundleID == bundleID }
    }

    /// The always-select rules of one app: these join the
    /// batch selection automatically after each scan.
    static func alwaysSelectedPaths(forBundleID bundleID: String,
                                    in rules: [CacheCleanCustomRule]) -> [String] {
        Self.rules(forBundleID: bundleID, in: rules)
            .filter { $0.mode == .alwaysSelect }
            .map(\.relativePath)
    }
}

/// Selection-set algebra for the measured app list (W-22):
/// Select All / Invert / None plus the Large Caches set
/// (apps whose cleanable total is at least 50 MB).
enum CacheCleanSelection {
    static let largeCacheThresholdBytes: Int64 = 50 * 1024 * 1024

    static func isLargeCache(totalBytes: Int64) -> Bool {
        totalBytes >= largeCacheThresholdBytes
    }

    static func selectAll(ids: [String]) -> Set<String> { Set(ids) }

    static func invert(ids: [String], selected: Set<String>) -> Set<String> {
        Set(ids).subtracting(selected)
    }

    static func selectNone() -> Set<String> { [] }

    /// IDs whose measured total reaches the Large Caches
    /// threshold.
    static func largeCaches(totals: [String: Int64]) -> Set<String> {
        Set(totals.filter { isLargeCache(totalBytes: $0.value) }.keys)
    }
}

/// One line of the cleaning log: which app, how much was
/// freed (read-back verified by the engine), and when.
struct CacheCleanLogEntry: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let bundleID: String
    let appName: String
    /// Container-relative path for a custom-folder clean;
    /// empty for a whole-app cache clean.
    let relativePath: String
    let freedBytes: Int64
    let date: Date

    init(bundleID: String, appName: String, relativePath: String,
         freedBytes: Int64, date: Date) {
        self.id = UUID().uuidString
        self.bundleID = bundleID
        self.appName = appName
        self.relativePath = relativePath
        self.freedBytes = freedBytes
        self.date = date
    }
}

/// Persistence for the cleaning log (UserDefaults JSON,
/// newest first, capped so the log cannot grow unbounded).
enum CacheCleanLogStore {
    static let defaultsKey = "cacheCleanLog.v1"
    static let maximumEntries = 200

    static func load(from defaults: UserDefaults = .standard) -> [CacheCleanLogEntry] {
        guard let data = defaults.data(forKey: defaultsKey),
              let entries = try? JSONDecoder().decode([CacheCleanLogEntry].self, from: data)
        else { return [] }
        return entries
    }

    @discardableResult
    static func append(_ entry: CacheCleanLogEntry,
                       to defaults: UserDefaults = .standard) -> [CacheCleanLogEntry] {
        var entries = load(from: defaults)
        entries.insert(entry, at: 0)
        entries = Array(entries.prefix(maximumEntries))
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: defaultsKey)
        }
        return entries
    }

    /// Total freed per app across the whole log — the log
    /// page's per-app rollup.
    static func freedTotalsByApp(in entries: [CacheCleanLogEntry]) -> [String: Int64] {
        var totals: [String: Int64] = [:]
        for entry in entries { totals[entry.bundleID, default: 0] += entry.freedBytes }
        return totals
    }
}
