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
func L(_ key: String) -> String { NSLocalizedString(key, bundle: LilaResources.bundle, comment: "") }

/// Product copy that is new in 5.6. For migrated strings, continue
/// to use the existing localization tables. Resolve the language from
/// the app's chosen localization, including per-app language settings.
enum LilaCopy {
    private static let language = LilaResources.bundle.preferredLocalizations.first ?? "en"
    private static let traditional = language.hasPrefix("zh-Hant") || ["zh-TW", "zh-HK", "zh-MO"].contains(language)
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
