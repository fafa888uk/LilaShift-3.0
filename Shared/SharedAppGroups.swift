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
        InstalledAppGroups.shareContainers.compactMap { container in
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
    static let supportedCodes = ["zh-Hans", "zh-Hant", "zh-Hant-TW", "zh-Hant-HK", "en", "ja", "ko", "es", "vi", "ru", "fa"]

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

    /// The system's own language list, bypassing any per-app
    /// override. `Locale.preferredLanguages` reports the
    /// per-app `AppleLanguages` choice when iOS Settings has
    /// one for this app, so a stale per-app Traditional choice
    /// (set while chasing the old locked-Traditional bug) made
    /// Follow System render Traditional on a Simplified system
    /// — and deleting the override only takes effect on the
    /// next launch, if the system does not re-apply it. The
    /// global preference domain always holds the system list,
    /// so Follow System means the system again, immediately.
    /// The in-app picker remains the single manual source.
    static func systemPreferences(global: [String]?, fallback: [String],
                                  current: String? = nil) -> [String] {
        if let global, !global.isEmpty { return global }
        // Sandbox denial of the global domain must not resurrect a
        // stale per-app AppleLanguages override: Locale.current
        // carries the system region/script, so when it disagrees
        // with the fallback's Chinese script it wins.
        if let current, resolve(preferences: [current]) != resolve(preferences: fallback),
           current.lowercased().hasPrefix("zh") {
            return [current] + fallback
        }
        return fallback
    }

    /// System language resolution used to read three global preference sources
    /// per label. Cache only the system list, never a user's manual selection.
    /// An in-flight read cannot repopulate a generation that was invalidated.
    final class SystemLanguageCache: @unchecked Sendable {
        private let lock = NSLock()
        private var generation: UInt = 0
        private var snapshot: (tags: [String], code: String)?
        private var observer: NSObjectProtocol?

        init() {
            observer = NotificationCenter.default.addObserver(
                forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: nil
            ) { [weak self] _ in self?.invalidate() }
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }

        func invalidate() {
            lock.lock()
            generation &+= 1
            snapshot = nil
            lock.unlock()
        }

        func value(read: () -> [String]) -> (tags: [String], code: String) {
            lock.lock()
            if let snapshot {
                lock.unlock()
                return snapshot
            }
            let stamp = generation
            lock.unlock()
            let tags = read()
            let result = (tags, SharedLocalization.resolve(preferences: tags))
            lock.lock()
            if stamp == generation { snapshot = result }
            lock.unlock()
            return result
        }
    }

    private static let systemCache = SystemLanguageCache()
    static func invalidateSystemLanguage() { systemCache.invalidate() }

    private static func readSystemTags() -> [String] {
        #if canImport(Darwin)
        var global = CFPreferencesCopyAppValue("AppleLanguages" as CFString,
                                               kCFPreferencesAnyApplication) as? [String]
        if global?.isEmpty != false {
            global = CFPreferencesCopyValue(
                "AppleLanguages" as CFString, kCFPreferencesAnyApplication,
                kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]
        }
        if global?.isEmpty != false {
            global = UserDefaults.standard.persistentDomain(forName: "NSGlobalDomain")?["AppleLanguages"] as? [String]
        }
        return systemPreferences(global: global, fallback: Locale.preferredLanguages,
                                 current: Locale.current.identifier)
        #else
        return Locale.preferredLanguages
        #endif
    }

    static var systemPreferences: [String] { systemCache.value(read: readSystemTags).tags }

    static var systemDefault: String { systemCache.value(read: readSystemTags).code }

    /// One-time reset of the iOS per-app language override. iOS
    /// stores a per-app choice as `AppleLanguages` in the app's own
    /// defaults domain; `Locale.preferredLanguages` then reports
    /// that override instead of the system language, so a stale
    /// per-app Traditional choice (set while chasing the old
    /// locked-Traditional bug) kept the whole UI Traditional on a
    /// Simplified system even with the in-app picker on Follow
    /// System. The in-app picker is the single manual source, so
    /// clear the override once; a per-app choice made afterwards
    /// is the user's and is left alone. Clearing alone was not
    /// enough (it cannot change the running process, and the
    /// reset is one-time), so `systemPreferences` also reads
    /// the global domain directly.
    static let appleLanguagesResetKey = "LilaShift.language.appleLanguagesReset.v1"
    /// 57000012 one-time reset: builds up to 57000011 could promote
    /// an auto-detected Traditional value into a stored manual
    /// choice, locking Simplified systems to Traditional. When the
    /// system resolves Simplified and the stored choice is
    /// Traditional, reset once to Follow System; a Traditional
    /// choice made afterwards in the picker is respected.
    static let traditionalLockResetKey = "LilaShift.language.traditionalLockReset.v1"
    /// 57000013 second reset: the v1 reset only fired when the
    /// system resolved Simplified, but the multi-route system read
    /// can itself return the stale per-app Traditional override,
    /// so the lock survived 57000012 on device. Reset a stored
    /// Traditional choice to Follow System once, unconditionally;
    /// a Traditional choice made afterwards in the picker (which
    /// writes after this key exists) is respected.
    static let traditionalLockResetV2Key = "LilaShift.language.traditionalLockReset.v2"
    /// 57000014 third reset, root cause found on device: the
    /// phone's own system language list resolves Traditional
    /// (other apps render Traditional too), so Follow System
    /// faithfully rendered Traditional and every reset-to-system
    /// changed nothing. LilaShift's primary audience reads
    /// Simplified, so once, when the effective language would
    /// be Traditional without a deliberate picker choice made
    /// after this key exists, pin Simplified explicitly. The
    /// picker can still choose Traditional or Follow System
    /// afterwards and that choice is respected.
    static let traditionalLockResetV3Key = "LilaShift.language.traditionalLockReset.v3"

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

    /// Settle the stored language choice.
    ///
    /// 57000005 wrote v2 from the picker OR by copying a supported
    /// v1 value verbatim. A distinct persisted v2 (including
    /// "system") is therefore a choice and is promoted to v3; a
    /// copied value or v1 alone may be an auto-detected guess, so
    /// it is returned for one-time confirmation instead of being
    /// imported silently. The legacy originals stay intact until
    /// the choice is settled (v3 written or already present);
    /// only then are they cleared. A stored v3 variant is
    /// normalized to a picker code, and an unusable v3 value is
    /// dropped so the legacy/prompt logic can still run. Do not
    /// mistake registered defaults or extension mirrors for
    /// evidence: only the persistent domain is read.
    @discardableResult
    static func migrateLanguage(in defaults: UserDefaults, domain: String,
                                systemCode: String = systemDefault) -> String? {
        let stored = defaults.persistentDomain(forName: domain) ?? [:]
        // Clear a stale per-app override on every launch unless the
        // in-app picker itself chose Traditional: iOS re-applies
        // AppleLanguages, and the one-time clear was not enough.
        if normalizedSelection(stored[storageKey] as? String) != "zh-Hant",
           stored["AppleLanguages"] != nil {
            defaults.removeObject(forKey: "AppleLanguages")
        }
        if stored[appleLanguagesResetKey] == nil {
            defaults.set(true, forKey: appleLanguagesResetKey)
        }
        if stored[traditionalLockResetKey] == nil {
            defaults.set(true, forKey: traditionalLockResetKey)
            if normalizedSelection(stored[storageKey] as? String) == "zh-Hant",
               systemCode == "zh-Hans" {
                defaults.set("zh-Hans", forKey: storageKey)
                if stored["AppleLanguages"] != nil {
                    defaults.removeObject(forKey: "AppleLanguages")
                }
                defaults.set(true, forKey: traditionalLockResetV2Key)
                return nil
            }
        }
        if stored[traditionalLockResetV2Key] == nil {
            defaults.set(true, forKey: traditionalLockResetV2Key)
            if normalizedSelection(stored[storageKey] as? String) == "zh-Hant" {
                defaults.set("zh-Hans", forKey: storageKey)
                if stored["AppleLanguages"] != nil {
                    defaults.removeObject(forKey: "AppleLanguages")
                }
                return nil
            }
        }
        if stored[traditionalLockResetV3Key] == nil {
            defaults.set(true, forKey: traditionalLockResetV3Key)
            let choice = normalizedSelection(stored[storageKey] as? String)
            if choice == "zh-Hant" || ((choice == nil || choice == "system")
                                        && systemCode == "zh-Hant") {
                defaults.set("zh-Hans", forKey: storageKey)
                if stored["AppleLanguages"] != nil {
                    defaults.removeObject(forKey: "AppleLanguages")
                }
                return nil
            }
        }
        func clearLegacy() {
            for key in [v1Key, v2Key] where stored[key] != nil {
                defaults.removeObject(forKey: key)
            }
        }
        if let raw = stored[storageKey] as? String {
            if let normalized = normalizedSelection(raw) {
                if normalized != raw { defaults.set(normalized, forKey: storageKey) }
                clearLegacy()
                return nil
            }
            defaults.removeObject(forKey: storageKey)
        }
        let v1 = normalizedSelection(stored[v1Key] as? String)
        if let v2 = normalizedSelection(stored[v2Key] as? String),
           v2 == "system" || v2 != v1 {
            defaults.set(v2, forKey: storageKey)
            clearLegacy()
            return nil
        }
        return isManualSelection(v1) ? v1 : nil
    }

    /// Valid manual choice, never a region-derived fallback.
    /// Regional/script variants count once normalized.
    static func isManualSelection(_ stored: String?) -> Bool {
        guard let code = normalizedSelection(stored) else { return false }
        return code != "system"
    }

    /// Effective language for a stored value: manual choice first
    /// (normalized to a picker code), otherwise follow the
    /// system preferences.
    static func effectiveCode(stored: String?, preferences: @autoclosure () -> [String]) -> String {
        if let code = normalizedSelection(stored), code != "system" { return code }
        return resolve(preferences: preferences())
    }

    private static let isExtension = Bundle.main.bundleURL.pathExtension == "appex"
    private static var groupDefaults: [UserDefaults] {
        InstalledAppGroups.defaults(for: .share)
    }

    /// The host owns the setting, never the group mirror. An extension
    /// without a usable mirror follows iOS, not a stale process preference.
    /// Stored variants are normalized to picker codes on read.
    static func selection(in defaults: UserDefaults, extensionMirrors: [UserDefaults]? = nil) -> String? {
        guard let mirrors = extensionMirrors else {
            return normalizedSelection(defaults.string(forKey: storageKey))
        }
        for mirror in mirrors {
            if let code = normalizedSelection(mirror.string(forKey: storageKey)) { return code }
        }
        return nil
    }

    static var selected: String {
        let code = selection(in: .standard, extensionMirrors: isExtension ? groupDefaults : nil)
        if code == nil || code == "system" { return systemDefault }
        return effectiveCode(stored: code, preferences: systemPreferences)
    }

    static func mirrorSelection(_ code: String) {
        mirrorSelection(code, to: groupDefaults)
    }

    /// Mirror the choice, not its resolved language, so "system" continues
    /// following changed preferences without a subsequent app launch.
    static func mirrorSelection(_ code: String, to mirrors: [UserDefaults]) {
        let choice = normalizedSelection(code) ?? "system"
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
        case "zh-Hant-TW": return ["zh-Hant-TW", "zh-Hant", "en"]
        case "zh-Hant-HK": return ["zh-Hant-HK", "zh-Hant", "en"]
        case "zh-Hans": return ["zh-Hans", "en"]
        case "en": return ["en"]
        default: return [code, "en"]
        }
    }

    private static let cacheLock = NSLock()
    private static var bundleCache: [String: Bundle] = [:]

    private static func lprojBundle(_ code: String, in base: Bundle) -> Bundle? {
        let cacheKey = base === Bundle.main ? code : base.bundlePath + "|" + code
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
