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
    /// A confirmed preference, including an explicit "system" selection.
    static let storageKey = "LilaShift.language.v3"
    private static let v1Key = "LilaShift.language.v1"
    private static let v2Key = "LilaShift.language.v2"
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

    /// 57000005 wrote v2 from the picker OR by copying a supported v1
    /// value verbatim. A distinct persisted v2 (including "system") is
    /// therefore a choice; a copied value or v1 alone needs confirmation.
    /// Do not mistake registered defaults or extension mirrors for evidence.
    /// Leave the originals intact. Once the user answers, v3 ends the prompt.
    @discardableResult
    static func migrateLanguage(in defaults: UserDefaults, domain: String) -> String? {
        let stored = defaults.persistentDomain(forName: domain) ?? [:]
        guard stored[storageKey] == nil else { return nil }
        let v1 = stored[v1Key] as? String
        if let v2 = stored[v2Key] as? String,
           v2 == "system" || (isManualSelection(v2) && v2 != v1) {
            defaults.set(v2, forKey: storageKey)
            return nil
        }
        return isManualSelection(v1) ? v1 : nil
    }

    /// Valid manual choice, never a region-derived fallback.
    static func isManualSelection(_ stored: String?) -> Bool {
        guard let stored, stored != "system" else { return false }
        return supportedCodes.contains(stored)
    }

    /// Effective language for a stored value: manual choice first,
    /// otherwise follow the system preferences.
    static func effectiveCode(stored: String?, preferences: @autoclosure () -> [String]) -> String {
        if isManualSelection(stored), let stored { return stored }
        return resolve(preferences: preferences())
    }

    private static let isExtension = Bundle.main.bundleURL.pathExtension == "appex"
    private static let groupDefaults = GXEntitlementsReader.usableAppGroups().compactMap {
        UserDefaults(suiteName: $0)
    }

    /// The host owns the setting, never the group mirror. An extension
    /// without a usable mirror follows iOS, not a stale process preference.
    static func selection(in defaults: UserDefaults, extensionMirrors: [UserDefaults]? = nil) -> String? {
        guard let mirrors = extensionMirrors else { return defaults.string(forKey: storageKey) }
        for mirror in mirrors {
            let code = mirror.string(forKey: storageKey)
            if code == "system" || isManualSelection(code) { return code }
        }
        return nil
    }

    static var selected: String {
        let code = selection(in: .standard, extensionMirrors: isExtension ? groupDefaults : nil)
        return effectiveCode(stored: code, preferences: Locale.preferredLanguages)
    }

    static func mirrorSelection(_ code: String) {
        mirrorSelection(code, to: groupDefaults)
    }

    /// Mirror the choice, not its resolved language, so "system" continues
    /// following changed preferences without a subsequent app launch.
    static func mirrorSelection(_ code: String, to mirrors: [UserDefaults]) {
        let choice = isManualSelection(code) ? code : "system"
        for mirror in mirrors where mirror.string(forKey: storageKey) != choice {
            mirror.set(choice, forKey: storageKey)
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
