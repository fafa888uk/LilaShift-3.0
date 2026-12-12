// SPDX-License-Identifier: GPL-3.0-only
import Foundation
func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }

/// Product copy that is new in 5.6. For migrated strings, continue
/// to use the existing localization tables. Resolve the language from
/// the app's chosen localization, including per-app language settings.
enum LilaCopy {
    private static let language = Bundle.main.preferredLocalizations.first ?? "en"

    static func localized(_ chinese: String, _ english: String) -> String {
        guard language.hasPrefix("zh") else { return english }
        if language.hasPrefix("zh-Hant") || ["zh-TW", "zh-HK", "zh-MO"].contains(language) {
            return chinese.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? chinese
        }
        return chinese
    }
}

enum GestaltBrand {
    static let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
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
              let date = try? String(contentsOf: url, encoding: .utf8) else { return "2026-11-09" }
        return date.trimmingCharacters(in: .whitespacesAndNewlines)
    }()
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    static var versionLabel: String { "\(version) (\(build))" }
    static let minimumOS = Bundle.main.object(forInfoDictionaryKey: "MinimumOSVersion") as? String ?? "26.0"
    static func releaseLabel(_ value: String?) -> String {
        switch value {
        case "stable", "Stable": return "Stable"
        case "beta", "Beta": return "Beta"
        default: return "Validation Build"
        }
    }
    static let releaseType = releaseLabel(Bundle.main.object(forInfoDictionaryKey: "LilaReleaseType") as? String)
}
