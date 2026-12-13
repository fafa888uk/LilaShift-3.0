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
/// In-app language selection. Default Simplified Chinese; the user
/// can switch in Settings （我的 → 外观与偏好 → 语言） and it applies
/// immediately without relying on the device region (zh-TW devices
/// previously fell back to English for tables without that variant).
enum LilaLanguage {
    static let storageKey = "LilaShift.language.v1"
    static let options: [(code: String, title: String)] = [
        ("zh-Hans", "简体中文"), ("zh-Hant", "繁體中文"), ("en", "English"),
        ("ja", "日本語"), ("ko", "한국어"), ("es", "Español"),
        ("vi", "Tiếng Việt"), ("ru", "Русский"), ("fa", "فارسی"),
    ]
    /// Default follows the system language; a Settings choice
    /// overrides it. Chinese variants map to Hans/Hant explicitly.
    static var systemDefault: String {
        let preferred = Locale.preferredLanguages.first ?? "en"
        if preferred.hasPrefix("zh-Hans") || preferred == "zh-CN" || preferred == "zh-SG" {
            return "zh-Hans"
        }
        if preferred.hasPrefix("zh") { return "zh-Hant" }
        let base = String(preferred.prefix(2))
        return options.contains { $0.code == base } ? base : "en"
    }
    static var selected: String {
        UserDefaults.standard.string(forKey: storageKey) ?? systemDefault
    }
    static var isChinese: Bool { selected.hasPrefix("zh") }
    static var isTraditional: Bool { selected.hasPrefix("zh-Hant") }
    static var locale: Locale { Locale(identifier: selected) }
    static var bundle: Bundle {
        let candidates = isTraditional
            ? ["zh-Hant-TW", "zh-Hant-HK", "zh-Hant"] : [selected]
        for code in candidates {
            if let path = LilaResources.bundle.path(forResource: code, ofType: "lproj"),
               let bundle = Bundle(path: path) { return bundle }
        }
        return LilaResources.bundle
    }
}
func L(_ key: String) -> String { NSLocalizedString(key, bundle: LilaLanguage.bundle, comment: "") }

/// Product copy that is new in 5.6. For migrated strings, continue
/// to use the existing localization tables. Resolve the language from
/// the app's chosen localization, including per-app language settings.
enum LilaCopy {
    private static var language: String { LilaLanguage.selected }
    private static var traditional: Bool { LilaLanguage.isTraditional }
    private static let traditionalStrings: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 512
        cache.totalCostLimit = 256 * 1024
        return cache
    }()

    static func localized(_ chinese: String, _ english: String) -> String {
        guard language.hasPrefix("zh") else { return english }
        guard traditional else { return chinese }
        let key = chinese as NSString
        if let cached = traditionalStrings.object(forKey: key) { return cached as String }
        let text = chinese.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? chinese
        traditionalStrings.setObject(text as NSString, forKey: key, cost: chinese.utf8.count + text.utf8.count)
        return text
    }
}

enum GestaltBrand {
    static let displayName = LilaResources.info("CFBundleDisplayName")
        ?? "紫序 Aurora"
    static let productTitle = LilaCopy.localized("紫序 LilaShift", "LilaShift")
    static let help = URL(string: "https://fafa888.uk/help/")!
    static let englishName = "LilaShift"
    static let markAsset = "AppMark"
    static let developer = "@steam8871"
    static let website = URL(string: "https://fafa888.uk/")!
    static let updates = URL(string: "https://t.me/LilaShiftUpdates")!
    static let contact = URL(string: "https://t.me/steam8871")!
    static let discussion = (Bundle.main.object(forInfoDictionaryKey: "LilaTelegramDiscussionURL") as? String)
        .flatMap { URL(string: $0) }
    static let github = URL(string: "https://github.com/huamidev")!
    static let projects = URL(string: "https://github.com/huamidev/GestaltX")!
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
