// SPDX-License-Identifier: GPL-3.0-only
// Whitelist field discipline for the structured log — pilot.
//
// Until now, log redaction in LilaShift was a blacklist:
// `LilaLog.redact` masks the identifier shapes it knows about,
// and anything it does not recognise passes through. This file
// pilots the opposite discipline for the StructuredLog
// construction and export paths: every field that can leave
// the app is checked against a whitelist schema (name, type,
// length cap, character set), and a value that fails its rule
// is dropped or normalised — never passed through on the
// assumption that it is probably fine.
//
// The pilot deliberately coexists with the blacklist:
// `LilaLog.redact` still runs on free text afterwards, as a
// second line of defence, and none of its rules are weakened
// or removed here. Fields that are enums, dates or UUIDs are
// safe by construction and are not re-validated.
//
// SCHEMA (StructuredLogEntry fields)
// ----------------------------------
//   id, date, level, source, kind
//       Value types / enums — safe by construction, unchanged.
//   key
//       A MobileGestalt question key: a display name or a
//       base64 question hash. Token rule: ASCII letters and
//       digits plus `+/=_-`, at most 64 characters. Anything
//       else (spaces, quotes, paths, URLs) is dropped to nil.
//   featureID
//       A feature slug. Token rule: ASCII letters and digits
//       plus `-_.`, at most 64 characters, else dropped.
//   title
//       Localised display text. Free-text rule: control
//       characters stripped, whitespace runs collapsed to a
//       single space, capped at 256 characters.
//   detail
//       Free text. Free-text rule as above with a 4096 cap,
//       then `LilaLog.redact` as the second line of defence.
//
// What must never appear in an exported field, by design:
// raw URLs with query parameters, response bodies, arbitrary
// exception strings, pairing dictionaries, device
// identifiers, tokens, private keys, PINs. The token rules
// reject the shapes those come in; the free-text rules plus
// redact handle the rest for the two text fields.
import Foundation

/// Token validation for log fields. A token is accepted only
/// if every character is in the field's approved set and the
/// length is within the cap; there is no partial acceptance.
enum LogToken {
    /// The approved set for slug-like tokens (feature ids,
    /// stage names, endpoint names): ASCII letters, digits
    /// and `-_.`.
    static func safeToken(_ value: String, maxLength: Int = 64) -> String? {
        validated(value, maxLength: maxLength) {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ".")
        }
    }

    /// The approved set for MobileGestalt question keys:
    /// display names and base64 question hashes. ASCII
    /// letters, digits and `+/=_-`.
    static func keyToken(_ value: String, maxLength: Int = 64) -> String? {
        validated(value, maxLength: maxLength) {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "/"
                || $0 == "=" || $0 == "_" || $0 == "-")
        }
    }

    private static func validated(
        _ value: String, maxLength: Int, allow: (Character) -> Bool
    ) -> String? {
        guard !value.isEmpty, value.count <= maxLength else { return nil }
        guard value.allSatisfy(allow) else { return nil }
        return value
    }

    /// Normalises free text for export: control characters are
    /// removed, every whitespace run (including newlines and
    /// tabs) collapses to a single space, leading/trailing
    /// space is trimmed, and the result is capped at
    /// `maxLength` characters. This is a shape rule, not a
    /// secrecy rule — secrecy for known identifier shapes is
    /// still `LilaLog.redact`'s job, applied afterwards.
    static func freeText(_ value: String, maxLength: Int) -> String {
        var result = ""
        result.reserveCapacity(min(value.count, maxLength))
        var pendingSpace = false
        for scalar in value.unicodeScalars {
            // Whitespace first: \n and \t are also in
            // controlCharacters, but they are word separators
            // and must collapse to a space, not vanish.
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                pendingSpace = !result.isEmpty
                continue
            }
            if CharacterSet.controlCharacters.contains(scalar) {
                // Other control characters are removed outright;
                // they do not become spaces.
                continue
            }
            if pendingSpace {
                result.append(" ")
                pendingSpace = false
            }
            result.unicodeScalars.append(scalar)
            if result.count >= maxLength { break }
        }
        return result
    }
}

/// The whitelist schema for structured-log fields, applied at
/// entry construction (identifier-shaped fields) and again at
/// export (every field). See the file header for the schema.
enum LogFieldWhitelist {
    static let titleMaxLength = 256
    static let detailMaxLength = 4096

    /// A MobileGestalt key that passes its token rule, else
    /// nil (the field is dropped, the entry is kept).
    static func sanitizedKey(_ key: String?) -> String? {
        key.flatMap { LogToken.keyToken($0) }
    }

    /// A feature id that passes its token rule, else nil.
    static func sanitizedFeatureID(_ featureID: String?) -> String? {
        featureID.flatMap { LogToken.safeToken($0) }
    }

    /// Title text under the free-text rule.
    static func sanitizedTitle(_ title: String) -> String {
        LogToken.freeText(title, maxLength: titleMaxLength)
    }

    /// Detail text under the free-text rule, then the existing
    /// blacklist redaction as the second line of defence.
    static func sanitizedDetail(_ detail: String) -> String {
        LilaLog.redact(LogToken.freeText(detail, maxLength: detailMaxLength))
    }
}
