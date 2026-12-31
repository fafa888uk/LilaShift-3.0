// SPDX-License-Identifier: GPL-3.0-only
//
//  WidgetSupport.swift
//  Extension-local stand-ins for the three support symbols the
//  shared Facet core sources (BadgeStore.swift, Hotd0g.swift,
//  BadgeIntents.swift) reference: L(), LilaCopy and FacetLog.
//
//  The main app resolves them from LilaShift/Localization.swift
//  and LilaShift/Facet/Core/FacetSupport.swift, which pull in the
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

func L(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}

enum LilaCopy {
    static func localized(_ chinese: String, _ english: String) -> String {
        let preferred = Locale.preferredLanguages.first ?? "en"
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
