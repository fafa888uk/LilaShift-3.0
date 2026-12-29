// SPDX-License-Identifier: GPL-3.0-only
import Foundation
/// Swift packages own their resource bundle. The application continues
/// to use the main bundle, including the user's per-app language.
enum LilaResources {
    static var bundle: Bundle {
        #if SWIFT_PACKAGE
        return .module
        #else
        return .main
        #endif
    }
    #if SWIFT_PACKAGE
    private static let testInfo: [String: String] = {
        guard let url = bundle.url(forResource: "Version", withExtension: "plist"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? PropertyListDecoder().decode([String: String].self, from: data)) ?? [:]
    }()
    #endif
    static func info(_ key: String) -> String? {
        #if SWIFT_PACKAGE
        return testInfo[key]
        #else
        return Bundle.main.object(forInfoDictionaryKey: key) as? String
        #endif
    }
    static let marketingVersion = info("CFBundleShortVersionString")
    static let buildNumber = info("CFBundleVersion")
}
/// In-app language selection. Default follows the system language;
/// the user can switch in Settings （我的 → 外观与偏好 → 语言）, the
/// choice applies immediately (the root view is rebuilt via
/// `.id(appLanguage)`) and persists in UserDefaults across restarts.
/// Every table resolves through `SharedLocalization`, which walks
/// candidate `.lproj` bundles per table: pinning one bundle for all
/// tables made Aurora/NetworkHub keys fall back to their English
/// source on Traditional devices, because the selected
/// `zh-Hant-TW.lproj` contained no Aurora/NetworkHub table while the
/// generic `zh-Hant.lproj` that did was never consulted.
enum LilaLanguage {
    static let storageKey = SharedLocalization.storageKey
    static let languages: [(code: String, title: String)] = [
        ("zh-Hans", "简体中文"), ("zh-Hant", "繁體中文"), ("en", "English"),
        ("ja", "日本語"), ("ko", "한국어"), ("es", "Español"),
        ("vi", "Tiếng Việt"), ("ru", "Русский"), ("fa", "فارسی"),
        ("ar", "العربية"),
    ]
    static var options: [(code: String, title: String)] {
        [("system", localized("Follow System", table: "W11Appearance"))] + languages
    }
    /// Default follows the system language; a Settings choice
    /// overrides it. Chinese variants map to Hans/Hant explicitly.
    static var systemDefault: String { SharedLocalization.systemDefault }

    /// Delegates to `SharedLocalization`: the host owns the
    /// selection, stored variants are normalized to picker
    /// codes, and the extension follows the App Group mirror.
    static var selected: String { SharedLocalization.selected }
    static var isChinese: Bool { selected.hasPrefix("zh") }
    static var isTraditional: Bool { selected.hasPrefix("zh-Hant") }
    /// Locale for the SwiftUI environment. Traditional maps to the
    /// concrete `zh-Hant-TW` variant the catalogs ship: a bare
    /// `zh-Hant` environment locale made SwiftUI `LocalizedStringKey`
    /// lookups miss the main catalog (which has no generic zh-Hant
    /// table) and render raw keys such as `screen.heading`.
    static func locale(for selection: String,
                       preferences: [String] = SharedLocalization.systemPreferences) -> Locale {
        let code = SharedLocalization.effectiveCode(stored: selection, preferences: preferences)
        return Locale(identifier: code == "zh-Hant" ? "zh-Hant-TW" : code)
    }
    static var locale: Locale { locale(for: selected) }
    /// One-line source diagnostic for Settings, so a device report
    /// shows the effective language, whether it came from a manual
    /// choice or the system, and the system's first preference.
    static var diagnostic: String {
        let stored = UserDefaults.standard.string(forKey: storageKey)
        let manual = SharedLocalization.isManualSelection(stored)
        let code = selected
        let title = languages.first(where: { $0.code == code })?.title ?? code
        let systemFirst = SharedLocalization.systemPreferences.first.map {
            locale.localizedString(forIdentifier: $0) ?? $0
        } ?? "—"
        if manual {
            return LilaCopy.localized(LilaCopy.format("当前：%@ · 来源：手动选择 · 系统首选：%@", "Current: %@ · Source: manual · System first: %@", [title, systemFirst]))
        }
        return LilaCopy.localized(LilaCopy.format("当前：%@ · 来源：跟随系统 · 系统首选：%@", "Current: %@ · Source: system · System first: %@", [title, systemFirst]))
    }
    /// Resolve a key in any shipped table for the selected language.
    static func localized(_ key: String, table: String? = nil) -> String {
        SharedLocalization.localized(key, table: table,
                                     baseBundle: LilaResources.bundle, code: selected)
    }
}
func L(_ key: String) -> String { LilaLanguage.localized(key) }

/// Product copy that is new in 5.6. For migrated strings, continue
/// to use the existing localization tables. Resolve the language from
/// the app's chosen localization, including per-app language settings.
enum LilaCopy {
    private static var language: String { LilaLanguage.selected }
    private static let traditionalStrings: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 512
        cache.totalCostLimit = 256 * 1024
        return cache
    }()

    static func localized(_ chinese: String, _ english: String) -> String {
        let selection = language
        // Arabic has no Chinese intermediate: the English source string
        // is the key in the Arabic table, so the same pair of arguments
        // serves every language instead of leaning on the Chinese copy.
        if selection.hasPrefix("ar") {
            if let arabic = LilaArabicCatalog.text(english, table: "LilaCopy") {
                return arabic
            }
            // The data layer keeps its keys in the source language, so a
            // caller that passes the same string twice (the MobileGestalt
            // name/description accessors do) still resolves here.
            if let arabic = LilaArabicData.table[english] ?? LilaArabicData.table[chinese] {
                return arabic
            }
        }
        guard selection.hasPrefix("zh") else { return english }
        guard selection == "zh-Hant" else { return chinese }
        let key = chinese as NSString
        if let cached = traditionalStrings.object(forKey: key) { return cached as String }
        let text = chinese.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? chinese
        traditionalStrings.setObject(text as NSString, forKey: key, cost: chinese.utf8.count + text.utf8.count)
        return text
    }

    /// A sentence that already went through `format` is fully localized:
    /// the template was resolved and the values were filled in. The call
    /// sites keep the `localized(...)` shape for readability, so this
    /// overload passes such a sentence straight through.
    static func localized(_ formatted: String) -> String { formatted }

    /// Copy that carries runtime values. `%@` marks a value slot in both
    /// source strings, so the Arabic template can order the sentence
    /// freely while the slots keep their original order. Sentences that
    /// used string interpolation in place produced text the tables can
    /// never match (the value is baked in before the lookup), which is
    /// why those sentences stayed English in every earlier build.
    static func format(_ chinese: String, _ english: String, _ values: [Any]) -> String {
        fill(localized(chinese, english), values)
    }

    /// Substitutes `%@` slots in order. A missing value leaves the slot
    /// visible rather than crashing, and surplus values are ignored.
    private static func fill(_ template: String, _ values: [Any]) -> String {
        guard template.contains("%@") else { return template }
        var out = ""
        var rest = Substring(template)
        var index = 0
        while let range = rest.range(of: "%@") {
            out += rest[..<range.lowerBound]
            if index < values.count {
                out += String(describing: values[index])
                index += 1
            } else {
                out += "%@"
            }
            rest = rest[range.upperBound...]
        }
        out += rest
        return out
    }
}

enum GestaltBrand {
    static let displayName = LilaResources.info("CFBundleDisplayName")
        ?? "紫序 Aurora"
    static var productTitle: String { LilaCopy.localized("紫序 LilaShift", "LilaShift") }
    static let help = URL(string: "https://fafa888.uk/help/")!
    static let tutorial = URL(string: "https://fafa888.uk/tutorial/")!
    static let englishName = "LilaShift"
    static let markAsset = "AppMark"
    static let developer = "Telegram"
    static let website = URL(string: "https://fafa888.uk/")!
    static let updates = URL(string: "https://t.me/LilaShiftUpdates")!
    static let contact = URL(string: "https://t.me/steam8871")!
    static let discussion = (Bundle.main.object(forInfoDictionaryKey: "LilaTelegramDiscussionURL") as? String)
        .flatMap { URL(string: $0) }
    static let lilashift = URL(string: "https://github.com/fafa888uk/LilaShift-3.0")!
    static let buildDate: String = {
        guard let url = Bundle.main.url(forResource: "BuildDate", withExtension: "txt"),
              let date = try? String(contentsOf: url, encoding: .utf8) else { return "—" }
        return date.trimmingCharacters(in: .whitespacesAndNewlines)
    }()
    static let version = LilaResources.marketingVersion ?? "—"
    static let build = LilaResources.buildNumber ?? "—"
    static var versionLabel: String { "\(version) (\(build))" }
    static let minimumOS = LilaResources.info("MinimumOSVersion") ?? "26.0"
    static func releaseLabel(_ value: String?) -> String {
        switch value {
        case "stable", "Stable": return "Stable"
        case "beta", "Beta": return "Beta"
        default: return "Validation Build"
        }
    }
    static let releaseType = releaseLabel(LilaResources.info("LilaReleaseType"))
}
