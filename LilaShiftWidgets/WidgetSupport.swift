// SPDX-License-Identifier: GPL-3.0-only
//
//  WidgetSupport.swift
//  Extension-local stand-ins for the three support symbols the
//  shared Facet core sources (BadgeStore.swift, Hotd0g.swift,
//  BadgeIntents.swift) reference: L(), LilaCopy and FacetLog.
//
//  The main app resolves them from GestaltX/Localization.swift
//  and GestaltX/Facet/Core/FacetSupport.swift, which pull in the
//  app's language-selection state and session-log UI plumbing —
//  none of which exists in a widget extension process. The
//  extension therefore carries these minimal equivalents, the
//  same shape Facet's own widget target uses: strings resolve
//  from this extension's own copy of Localizable.xcstrings (the
//  generated catalog is a resource of this target too, so the
//  wording and translations match the app's), and the log is an
//  NSLog-backed buffer instead of the app's session log.
//

import Foundation

/// The host app's in-app language choice, mirrored into
/// the App Group suites (the host writes
/// `LilaShift.language.v3` there for exactly this purpose).
/// The extension's own `Locale.preferredLanguages` only
/// reflects the system / per-app iOS setting, so without
/// this read the widget kept rendering in the system
/// language after the user picked another language in the
/// app. "system" (and no mirror) means follow the system.
private var mirroredLanguageCode: String? {
    for defaults in InstalledAppGroups.defaults(for: .widget) {
        guard let code = defaults.string(forKey: "LilaShift.language.v3"),
              !code.isEmpty, code != "system" else { continue }
        return code
    }
    return nil
}

func L(_ key: String) -> String {
    if let code = mirroredLanguageCode {
        // Resolve from the mirrored language's own lproj in
        // this extension's copy of the catalog; fall back to
        // the script-level lproj (zh-Hant for the regional
        // Traditional codes), then to the default lookup.
        let candidates = code.hasPrefix("zh-Hant") ? [code, "zh-Hant"] : [code]
        for candidate in candidates {
            if let path = Bundle.main.path(forResource: candidate, ofType: "lproj"),
               let bundle = Bundle(path: path) {
                return NSLocalizedString(key, bundle: bundle, comment: "")
            }
        }
    }
    return NSLocalizedString(key, comment: "")
}

enum LilaCopy {
    static func localized(_ chinese: String, _ english: String) -> String {
        let preferred = mirroredLanguageCode ?? Locale.preferredLanguages.first ?? "en"
        guard preferred.hasPrefix("zh") else { return english }
        if preferred.hasPrefix("zh-Hant") || preferred.hasPrefix("zh-TW") || preferred.hasPrefix("zh-HK") {
            return chinese.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? chinese
        }
        return chinese
    }
}

final class FacetLog {
    static let shared = FacetLog()

    private let lock = NSLock()
    private(set) var lines: [String] = []
    private let capacity = 200

    func append(_ text: String) {
        lock.lock()
        lines.append(text)
        if lines.count > capacity {
            lines.removeFirst(lines.count - capacity)
        }
        lock.unlock()
        NSLog("[LilaShiftWidgets] %@", text)
    }
}
