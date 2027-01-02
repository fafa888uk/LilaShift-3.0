// SPDX-License-Identifier: GPL-3.0-only
//
//  HubDefaultRulesLock.swift
//  The bundled default rule set is a factory asset, not user
//  content: it must never land in the editable rule store, where
//  it could be modified or copied out as if it were the user's
//  own rules. The store uses the empty string as the "bundled
//  defaults apply" sentinel; this helper recognises the bundled
//  text (in stored or pasted form) so the UI layer can collapse
//  it back to the sentinel instead of persisting a copy.
//  User-imported configurations are unaffected: they are stored
//  and edited exactly as before, whatever they contain.
//

import Foundation

extension HubDefaultRules {
    /// Canonical form used for comparisons: trimmed non-empty
    /// lines joined by newlines, so a stored copy with different
    /// surrounding whitespace still matches.
    public static func canonicalForm(of text: String) -> String {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// True when `text` is the bundled default rule set itself
    /// (modulo whitespace), as opposed to user-authored rules.
    public static func isBundledText(_ text: String) -> Bool {
        !text.isEmpty && canonicalForm(of: text) == canonicalForm(of: rulesText)
    }

    /// True when `text` is the bundled set or a near-copy of
    /// it: at least 90% of the bundled lines survive verbatim
    /// in the candidate. The exact-match check above could be
    /// walked around by changing a single line (or adding a
    /// comment) and then persisting/exporting the whole
    /// factory set as "user rules"; a one-line difference does
    /// not make the factory asset user-authored. Genuinely
    /// rewritten rule sets (a minority of bundled lines left)
    /// are unaffected.
    public static func isBundledOrNearCopy(_ text: String) -> Bool {
        if isBundledText(text) { return true }
        guard !text.isEmpty else { return false }
        let bundledLines = Set(canonicalForm(of: rulesText).split(separator: "\n").map(String.init))
        guard !bundledLines.isEmpty else { return false }
        let candidateLines = Set(canonicalForm(of: text).split(separator: "\n").map(String.init))
        let surviving = bundledLines.intersection(candidateLines).count
        return Double(surviving) / Double(bundledLines.count) >= 0.9
    }
}
