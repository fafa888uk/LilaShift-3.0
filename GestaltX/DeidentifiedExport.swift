// SPDX-License-Identifier: GPL-3.0-only
// De-identified PUBLIC export (Stage 6, audit R-3; allowlist
// rewrite for LS-AUDIT-0001): a minimized diagnostic report
// built from a plist, for sharing without handing over this
// device's UDID, serial number or chip ID.
//
// Three kinds of export exist in this app and must not be
// confused:
//   - the PRIVATE full backup: sealed, restorable, produced
//     elsewhere and untouched by this type. A full backup must
//     never be renamed and passed off as a de-identified
//     report;
//   - this PUBLIC diagnostic report: allowlist-minimized,
//     unsealed, explicitly NOT restorable (no recorded digest,
//     no seal; `restore` never accepts an unsealed document
//     as a backup);
//   - DEMO data: synthetic fixtures, produced by tests, never
//     by this type — this type removes and verifies, it never
//     fabricates values.
//
// The old implementation was a denylist: it deleted three
// identity keys at the top level and passed everything else
// through, so identity values nested in arrays, deep inside
// CacheExtra, under unknown keys or inside Data blobs reached
// the shared file (LS-AUDIT-0001, reproduced against the real
// function in the third audit round). This rewrite is
// allowlist-first: a field reaches the report only when it is
// a known, non-identifying diagnostic field. Unknown keys,
// unknown Data, dates and unreviewed free-form containers are
// dropped by default, at every depth.
//
// Stripping is a pure function on plist bytes — it never reads
// the device, never touches a backup, never writes anything,
// and never mutates its input. Any failure (malformed input,
// limit breach, failed verification) throws: the caller then
// shares nothing. There is no fallback that shares the
// original bytes.
import Foundation

enum DeidentifiedExportError: Error, LocalizedError {
    case notADictionaryPlist
    case inputTooLarge
    case nestingTooDeep
    case tooManyNodes
    case outputTooLarge
    case verificationFailed

    var errorDescription: String? {
        switch self {
        case .notADictionaryPlist: return L("The export is not a dictionary plist.")
        case .inputTooLarge: return L("The export is too large to de-identify safely.")
        case .nestingTooDeep: return L("The export is nested too deeply to de-identify safely.")
        case .tooManyNodes: return L("The export has too many entries to de-identify safely.")
        case .outputTooLarge: return L("The de-identified export is too large to share.")
        case .verificationFailed: return L("The de-identified export failed its safety check and was not shared.")
        }
    }
}

enum DeidentifiedExport {
    /// The MG keys whose values identify this device, by their
    /// obfuscated plist name — and, for a local file that kept the
    /// readable names, by readable name too. The same three names
    /// `LoggingEngine.redact` masks:
    ///   UniqueDeviceID / re6Zb+zwFKJNlkQTUeT+/w
    ///   SerialNumber   / VasUgeSzVyHdB27g2XpN0g
    ///   UniqueChipID   / TF31PAB6aO8KAbPyNKSxKA
    static let identityKeys: Set<String> = [
        "re6Zb+zwFKJNlkQTUeT+/w", "UniqueDeviceID",
        "VasUgeSzVyHdB27g2XpN0g", "SerialNumber",
        "TF31PAB6aO8KAbPyNKSxKA", "UniqueChipID",
    ]

    /// The de-identified file name for a full export of the same
    /// document.
    static let fileName = "MobileGestalt-LilaShift-deidentified.plist"

    /// Marker written into every report this type produces;
    /// import routing keys off it to refuse the file as a
    /// restorable backup.
    static let markerKey = "LilaShiftDeidentified"

    // MARK: - Safety limits
    //
    // A pathological or hostile plist must fail closed, not
    // crash or exhaust memory. Real MobileGestalt documents
    // are shallow (a handful of levels) and far below these
    // counts; the limits only bite on data that is not a
    // plausible device document.

    static let maximumInputBytes = 16 * 1024 * 1024
    static let maximumOutputBytes = 1024 * 1024
    static let maximumDepth = 16
    static let maximumNodeCount = 4096

    // MARK: - Allowlist
    //
    // The allowed diagnostic fields are the known MobileGestalt
    // keys from `AppleWikiKeyTable` whose plain name does not
    // denote an identifying value, plus two structural keys of
    // the document format itself. A key that is not in the
    // table, or whose plain name classifies as identifying, is
    // dropped — at the top level and at every nested level,
    // inside dictionaries and inside arrays alike.

    /// Document-structure keys whose dictionary value is the
    /// diagnostic payload itself and is filtered recursively.
    private static let structuralContainerKeys: Set<String> = ["CacheExtra"]

    /// Document-structure keys with a plain scalar value that
    /// carries no identity (a format version counter).
    private static let structuralScalarKeys: Set<String> = ["CacheVersion"]

    /// Plain-name tokens that mark a field as identifying.
    /// Matching is by whole token (camel-case and punctuation
    /// split), so "DeviceClass" passes while "UniqueChipID",
    /// "ScreenSerialNumber" and "device-name-localized" do not.
    private static let sensitiveNameTokens: Set<String> = [
        "serial", "udid", "unique", "imei", "meid", "iccid", "imsi",
        "ecid", "seid", "chipid", "uuid", "mac", "address",
        "bluetooth", "phone", "email", "mail", "token", "secret",
        "password", "passwd", "credential", "credentials",
        "certificate", "cert", "private", "name", "id", "identity",
        "identifier", "identifiers", "sim",
    ]

    /// Splits a plain key name into lowercase word tokens,
    /// breaking on punctuation and on camel-case boundaries
    /// (including acronym runs: "HWModelStr" -> hw/model/str).
    static func plainNameTokens(_ name: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var previous: Character?
        func flush() {
            if !current.isEmpty {
                tokens.append(current.lowercased())
                current = ""
            }
        }
        for character in name {
            guard character.isLetter || character.isNumber else {
                flush()
                previous = nil
                continue
            }
            if let prior = previous {
                if prior.isLowercase && character.isUppercase {
                    flush()
                } else if prior.isUppercase && character.isLowercase && current.count > 1 {
                    // Acronym run handing over to a new word:
                    // "SDIOProduct" -> "SDIO" + "Product".
                    let last = current.removeLast()
                    flush()
                    current = String(last)
                }
            }
            current.append(character)
            previous = character
        }
        flush()
        return tokens
    }

    /// Whether a plain key name denotes an identifying value
    /// (a serial, a unique ID, an address, a device name, ...).
    static func isSensitivePlainName(_ plain: String) -> Bool {
        plainNameTokens(plain).contains { sensitiveNameTokens.contains($0) }
    }

    /// Readable names of every known diagnostic field that may
    /// appear in a public report.
    static let allowedPlainNames: Set<String> = {
        var names = Set<String>()
        for plain in AppleWikiKeyTable.names.values where !isSensitivePlainName(plain) {
            names.insert(plain)
        }
        return names
    }()

    /// Obfuscated names of the same allowed fields.
    private static let allowedObfuscatedKeys: Set<String> = {
        var keys = Set<String>()
        for (obfuscated, plain) in AppleWikiKeyTable.names where !isSensitivePlainName(plain) {
            keys.insert(obfuscated)
        }
        return keys
    }()

    /// The single decision every level of the filter and of
    /// the verifier shares: may this key appear in a public
    /// report at all?
    static func isAllowedKey(_ key: String) -> Bool {
        if identityKeys.contains(key) { return false }
        if structuralContainerKeys.contains(key) || structuralScalarKeys.contains(key) { return true }
        if allowedObfuscatedKeys.contains(key) { return true }
        if allowedPlainNames.contains(key) { return true }
        return false
    }

    /// Whether a key carries an identity value (an identity key
    /// itself, or a known field whose plain name classifies as
    /// identifying). Values under such keys are harvested and
    /// byte-scanned for in the finished report.
    private static func isIdentityBearingKey(_ key: String) -> Bool {
        if identityKeys.contains(key) { return true }
        if let plain = AppleWikiKeyTable.names[key] {
            return isSensitivePlainName(plain)
        }
        return isSensitivePlainName(key)
    }

    // MARK: - Filtering

    /// Mutable bookkeeping for one filter pass.
    private final class FilterContext {
        var nodeCount = 0
        var removed: [String] = []
        var forbiddenValues: Set<String> = []

        func countNode() throws {
            nodeCount += 1
            if nodeCount > maximumNodeCount {
                throw DeidentifiedExportError.tooManyNodes
            }
        }
    }

    /// Collects the string form of every scalar inside a
    /// dropped identity-bearing value, so the verifier can
    /// prove none of those values survived anywhere in the
    /// report — including under an innocent allowed key.
    /// Bounded and non-throwing: harvesting must never turn a
    /// safe drop into a crash.
    private static func harvestForbiddenValues(from value: Any, into context: FilterContext, depth: Int = 0) {
        guard depth <= maximumDepth else { return }
        switch value {
        case let string as String:
            if string.count >= 4 { context.forbiddenValues.insert(string) }
        case let number as NSNumber:
            let text = number.stringValue
            if text.count >= 4 { context.forbiddenValues.insert(text) }
        case let dict as [String: Any]:
            for nested in dict.values {
                harvestForbiddenValues(from: nested, into: context, depth: depth + 1)
            }
        case let array as [Any]:
            for element in array {
                harvestForbiddenValues(from: element, into: context, depth: depth + 1)
            }
        default:
            break
        }
    }

    private static func filterDictionary(_ dict: [String: Any], depth: Int, context: FilterContext) throws -> [String: Any] {
        guard depth <= maximumDepth else {
            throw DeidentifiedExportError.nestingTooDeep
        }
        var output: [String: Any] = [:]
        for (key, value) in dict {
            try context.countNode()
            guard isAllowedKey(key) else {
                context.removed.append(key)
                if isIdentityBearingKey(key) {
                    harvestForbiddenValues(from: value, into: context)
                }
                continue
            }
            if let filtered = try filterValue(value, depth: depth, context: context) {
                output[key] = filtered
            } else {
                // Allowed key, unsharable value type (Data,
                // Date, null, ...): the field is dropped, and
                // the drop is reported like any other.
                context.removed.append(key)
                if isIdentityBearingKey(key) {
                    harvestForbiddenValues(from: value, into: context)
                }
            }
        }
        return output
    }

    /// Filters one value. Returns nil for value types that
    /// never reach a public report (Data, Date, null, and any
    /// non-plist type). Dictionaries and arrays are rebuilt
    /// element by element, so the input graph is never mutated.
    private static func filterValue(_ value: Any, depth: Int, context: FilterContext) throws -> Any? {
        switch value {
        case let dict as [String: Any]:
            return try filterDictionary(dict, depth: depth + 1, context: context)
        case let array as [Any]:
            guard depth + 1 <= maximumDepth else {
                throw DeidentifiedExportError.nestingTooDeep
            }
            var output: [Any] = []
            for element in array {
                try context.countNode()
                if let filtered = try filterValue(element, depth: depth + 1, context: context) {
                    output.append(filtered)
                }
            }
            return output
        case is String, is NSNumber:
            return value
        default:
            return nil
        }
    }

    // MARK: - Verification
    //
    // The filter is not trusted to grade its own work. Before
    // a report is returned for sharing, it is re-read from its
    // serialized bytes and checked independently: every key
    // must pass the same allowlist decision, no Data or Date
    // node may exist, no string may be shaped like a device
    // UDID, and neither an identity key name nor a harvested
    // identity value may appear anywhere in the raw bytes.

    static func verifyPublicReport(_ data: Data, forbiddenValues: Set<String>) throws {
        guard data.count <= maximumOutputBytes else {
            throw DeidentifiedExportError.outputTooLarge
        }
        for key in identityKeys {
            if data.range(of: Data(key.utf8)) != nil {
                throw DeidentifiedExportError.verificationFailed
            }
        }
        for value in forbiddenValues where value.count >= 4 {
            if data.range(of: Data(value.utf8)) != nil {
                throw DeidentifiedExportError.verificationFailed
            }
        }
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format),
              let dict = plist as? [String: Any] else {
            throw DeidentifiedExportError.verificationFailed
        }
        let context = FilterContext()
        try verifyDictionary(dict, depth: 0, context: context)
    }

    private static func verifyDictionary(_ dict: [String: Any], depth: Int, context: FilterContext) throws {
        guard depth <= maximumDepth else {
            throw DeidentifiedExportError.verificationFailed
        }
        for (key, value) in dict {
            try context.countNode()
            guard isAllowedKey(key) || key == markerKey else {
                throw DeidentifiedExportError.verificationFailed
            }
            try verifyValue(value, depth: depth, context: context)
        }
    }

    private static func verifyValue(_ value: Any, depth: Int, context: FilterContext) throws {
        switch value {
        case let dict as [String: Any]:
            try verifyDictionary(dict, depth: depth + 1, context: context)
        case let array as [Any]:
            guard depth + 1 <= maximumDepth else {
                throw DeidentifiedExportError.verificationFailed
            }
            for element in array {
                try context.countNode()
                try verifyValue(element, depth: depth + 1, context: context)
            }
        case let string as String:
            if looksLikeDeviceUDID(string) {
                throw DeidentifiedExportError.verificationFailed
            }
        case is NSNumber:
            break
        default:
            // Data, Date, null or a non-plist type in a finished
            // report means the filter was bypassed.
            throw DeidentifiedExportError.verificationFailed
        }
    }

    /// UDID shapes: the current 8-hex, dash, 16-hex form and
    /// the legacy 40-hex form. A diagnostic field has no
    /// legitimate reason to hold either.
    private static func looksLikeDeviceUDID(_ string: String) -> Bool {
        func isHex(_ text: Substring) -> Bool {
            !text.isEmpty && text.allSatisfy { $0.isHexDigit }
        }
        if string.count == 40 {
            return isHex(Substring(string))
        }
        let parts = string.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 8, parts[1].count == 16 else {
            return false
        }
        return isHex(parts[0]) && isHex(parts[1])
    }

    // MARK: - Entry point

    /// Returns the public diagnostic report for a plist, plus
    /// the keys that were actually removed (sorted, unique).
    /// Only allowlisted diagnostic fields survive; identity
    /// keys are removed at every depth, including inside
    /// CacheExtra and inside arrays. Throws when the data is
    /// not a dictionary plist, exceeds a safety limit, or
    /// fails verification — in every failure case nothing is
    /// returned and the caller shares nothing. Binary plist
    /// in, binary plist out; XML input is accepted and
    /// normalized to binary.
    static func strip(_ data: Data) throws -> (data: Data, removed: [String]) {
        guard data.count <= maximumInputBytes else {
            throw DeidentifiedExportError.inputTooLarge
        }
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: &format) as? [String: Any] else {
            throw DeidentifiedExportError.notADictionaryPlist
        }
        let context = FilterContext()
        var output = try filterDictionary(plist, depth: 0, context: context)
        output[markerKey] = true
        let stripped = try PropertyListSerialization.data(fromPropertyList: output, format: .binary, options: 0)
        guard stripped.count <= maximumOutputBytes else {
            throw DeidentifiedExportError.outputTooLarge
        }
        try verifyPublicReport(stripped, forbiddenValues: context.forbiddenValues)
        return (stripped, Array(Set(context.removed)).sorted())
    }
}
