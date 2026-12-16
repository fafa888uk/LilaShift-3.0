// SPDX-License-Identifier: GPL-3.0-only
import Foundation

// Uses LCSign's runtime entitlement reader in both processes. Re-signing must
// preserve at least one group shared by the app and its embedded extension.
enum SharedAppGroups {
    private static var hostBundle: Bundle {
        let bundle = Bundle.main
        if bundle.bundleURL.pathExtension == "appex" {
            let parent = bundle.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            if let host = Bundle(url: parent) { return host }
        }
        return bundle
    }
    static var hostBundleIdentifier: String { hostBundle.bundleIdentifier ?? "com.fafa.lilashift.aurora" }
    static var hostURLScheme: String {
        let types = hostBundle.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        return (types?.first?["CFBundleURLSchemes"] as? [String])?.first ?? "lilashiftaurora"
    }

    static var inboxes: [SharedPlistInbox] {
        inboxes(kind: .mobileGestalt)
    }

    static var wallpaperInboxes: [SharedPlistInbox] {
        inboxes(kind: .wallpaper)
    }

    private static func inboxes(kind: SharedPlistInbox.Kind) -> [SharedPlistInbox] {
        GXEntitlementsReader.usableAppGroups().compactMap { group in
            guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
            return try? SharedPlistInbox(container: container, namespace: hostBundleIdentifier, kind: kind)
        }
    }

    static func oldestEntry() throws -> (SharedPlistInbox, SharedPlistEntry)? {
        var pending: [(SharedPlistInbox, SharedPlistEntry)] = []
        for inbox in inboxes { pending.append(contentsOf: try inbox.entries().map { (inbox, $0) }) }
        return pending.min { $0.1.created < $1.1.created }
    }
}

/// Single string-resolution path shared by the app and the share
/// extension. The in-app language choice is mirrored into the App
/// Group defaults so the extension follows the same manual selection;
/// without a choice both processes follow the system language.
///
/// Resolution walks candidate `.lproj` bundles per table instead of
/// pinning one bundle for every table. Pinning was the zh-Hant bug:
/// the main catalog ships `zh-Hant-TW`/`zh-Hant-HK` while the Aurora,
/// NetworkHub and W-series tables historically shipped only generic
/// `zh-Hant`, so looking an Aurora key up inside the selected
/// `zh-Hant-TW.lproj` found no Aurora table at all and the English
/// key was shown (Home/Tools/Network/Battery/… on Traditional
/// devices) while main-catalog strings rendered in Traditional.
enum SharedLocalization {
    /// Manual-choice-only key. v1/v2 values were written by older
    /// builds that auto-detected a language (e.g. zh-Hant from a
    /// region-only tag) and then treated that guess as a manual
    /// choice, locking the UI against the system language. v3 is
    /// only ever written by the Settings picker, so a stored v3
    /// value is a real manual selection.
    static let storageKey = "LilaShift.language.v3"
    static let legacyStorageKeys = ["LilaShift.language.v1", "LilaShift.language.v2"]
    static let supportedCodes = ["zh-Hans", "zh-Hant", "en", "ja", "ko", "es", "vi", "ru", "fa"]

    /// Resolve the script before the region. A Hong Kong region is valid
    /// alongside an explicitly requested Simplified Chinese script.
    static func resolve(preferences: [String]) -> String {
        for tag in preferences {
            let parts = tag.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" })
            guard let language = parts.first else { continue }
            if language == "zh" {
                // A singleton starts an extension (e.g. u or x). Its values
                // are not part of the language/script/region selection.
                let subtags = parts.dropFirst().prefix(while: { $0.count > 1 })
                if let script = subtags.first(where: { $0.count == 4 }) {
                    if script == "hans" { return "zh-Hans" }
                    if script == "hant" { return "zh-Hant" }
                    continue
                }
                let region = subtags.first(where: { $0.count == 2 })
                return region == "hk" || region == "tw" || region == "mo" ? "zh-Hant" : "zh-Hans"
            }
            if supportedCodes.contains(String(language)) { return String(language) }
        }
        return "en"
    }

    static var systemDefault: String { resolve(preferences: Locale.preferredLanguages) }

    /// One-time reset of the iOS per-app language override. iOS
    /// stores a per-app choice as `AppleLanguages` in the app's own
    /// defaults domain; `Locale.preferredLanguages` then reports
    /// that override instead of the system language, so a stale
    /// per-app Traditional choice (set while chasing the old
    /// locked-Traditional bug) kept the whole UI Traditional on a
    /// Simplified system even with the in-app picker on Follow
    /// System. The in-app picker is the single manual source, so
    /// clear the override once; a per-app choice made afterwards
    /// is the user's and is left alone.
    static let appleLanguagesResetKey = "LilaShift.language.appleLanguagesReset.v1"

    /// Canonical form of a stored selection, or nil when the value
    /// carries no usable choice. Regional/script variants written
    /// by other builds (`zh-Hant-TW`, `zh-Hans-CN`) map to the
    /// picker codes; a bare `zh` or an unknown value means no
    /// manual choice, so the app follows the system language.
    static func normalizedSelection(_ stored: String?) -> String? {
        guard let stored else { return nil }
        if stored == "system" || supportedCodes.contains(stored) { return stored }
        let parts = stored.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" })
        guard parts.first == "zh", parts.count > 1 else { return nil }
        return resolve(preferences: [stored])
    }

    /// Reset the old migration: legacy v1/v2 values may be an
    /// auto-detected guess, never a proven manual choice, so they
    /// must not be carried into v3. Clearing them makes the app
    /// follow the system language again until the user picks a
    /// language in Settings (which writes v3). A stored v3 manual
    /// choice is preserved, normalized to a picker code; an
    /// unusable v3 value is dropped back to Follow System.
    static func migrateLanguage(in defaults: UserDefaults, domain: String) {
        let stored = defaults.persistentDomain(forName: domain) ?? [:]
        for key in legacyStorageKeys where stored[key] != nil {
            defaults.removeObject(forKey: key)
        }
        if let raw = stored[storageKey] as? String {
            if let normalized = normalizedSelection(raw) {
                if normalized != raw { defaults.set(normalized, forKey: storageKey) }
            } else {
                defaults.removeObject(forKey: storageKey)
            }
        }
        if stored[appleLanguagesResetKey] == nil {
            if stored["AppleLanguages"] != nil {
                defaults.removeObject(forKey: "AppleLanguages")
            }
            defaults.set(true, forKey: appleLanguagesResetKey)
        }
    }

    /// True only for a real manual selection stored under v3.
    static func isManualSelection(_ stored: String?) -> Bool {
        guard let stored, stored != "system" else { return false }
        return supportedCodes.contains(stored)
    }

    /// Effective language for a stored value: manual choice first,
    /// otherwise follow the system preferences.
    static func effectiveCode(stored: String?, preferences: [String]) -> String {
        if isManualSelection(stored), let stored { return stored }
        return resolve(preferences: preferences)
    }

    /// Manual choice first (App Group mirror, then this process's
    /// standard defaults, which is where the app stores it), then the
    /// system language. Restart persistence comes from UserDefaults.
    static var selected: String {
        for group in GXEntitlementsReader.usableAppGroups() {
            if let code = normalizedSelection(
                UserDefaults(suiteName: group)?.string(forKey: storageKey)),
               code != "system" {
                return code
            }
        }
        return effectiveCode(stored: UserDefaults.standard.string(forKey: storageKey),
                             preferences: Locale.preferredLanguages)
    }

    /// Mirror the app's manual choice where the extension can read it.
    static func mirrorSelection(_ code: String) {
        for group in GXEntitlementsReader.usableAppGroups() {
            if code == "system" {
                UserDefaults(suiteName: group)?.removeObject(forKey: storageKey)
            } else {
                UserDefaults(suiteName: group)?.set(code, forKey: storageKey)
            }
        }
    }

    /// Ordered `.lproj` candidates for a selection. Traditional walks
    /// TW → HK → generic Hant so every table is found wherever it
    /// ships; English is the final fallback for tables that do not
    /// carry the selected language (their source language is English,
    /// so this renders the source text, never a raw dotted key that
    /// has an English value).
    static func candidateCodes(for code: String) -> [String] {
        switch code {
        case "zh-Hant": return ["zh-Hant-TW", "zh-Hant-HK", "zh-Hant", "en"]
        case "zh-Hans": return ["zh-Hans", "en"]
        case "en": return ["en"]
        default: return [code, "en"]
        }
    }

    private static let cacheLock = NSLock()
    private static var bundleCache: [String: Bundle] = [:]

    private static func lprojBundle(_ code: String, in base: Bundle) -> Bundle? {
        let cacheKey = base.bundlePath + "|" + code
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let cached = bundleCache[cacheKey] { return cached }
        guard let path = base.path(forResource: code, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return nil }
        bundleCache[cacheKey] = bundle
        return bundle
    }

    /// Resolve `key` in `table` (nil = Localizable) for `code`,
    /// trying each candidate bundle until one actually contains the
    /// key. A sentinel distinguishes "missing" from a translation
    /// that legitimately equals the key.
    static func localized(_ key: String, table: String?, baseBundle: Bundle, code: String) -> String {
        let sentinel = "\u{1}LilaShift.missingLocalization"
        for candidate in candidateCodes(for: code) {
            guard let bundle = lprojBundle(candidate, in: baseBundle) else { continue }
            let value = bundle.localizedString(forKey: key, value: sentinel, table: table)
            if value != sentinel { return value }
        }
        // No candidate table contains the key: fall back to the main
        // bundle's own preferred localization, then the key itself
        // (English source text for sentence keys).
        let value = baseBundle.localizedString(forKey: key, value: sentinel, table: table)
        return value == sentinel ? key : value
    }

    static func localized(_ key: String, table: String? = nil) -> String {
        localized(key, table: table, baseBundle: .main, code: selected)
    }
}
