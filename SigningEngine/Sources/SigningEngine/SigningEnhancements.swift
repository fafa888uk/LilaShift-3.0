// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Sign-time enhancements for other apps: 120 Hz opt-in,
/// increased memory limit, display-name / icon replacement
/// and free-form Info.plist edits, applied to the disposable
/// app copy before signing so the signature covers them.
///
/// The feature set follows the idea of Signer
/// (github.com/llamajose/signer, MIT); the implementation
/// here is independent and reuses no Signer code. See
/// THIRD_PARTY_NOTICES.md and LilaShift/Licenses/Signer-MIT.txt.
///
/// Every enhancement is previewable (`preview(infoPlist:)`)
/// and fails loudly: an invalid edit, a bad icon or a memory
/// limit the profile does not grant throws before anything
/// is signed or installed, never a silent skip.

/// One editable Info.plist value. Only the scalar shapes the
/// editor offers; nested dictionaries and arrays of
/// dictionaries stay visible in the editor but read-only.
public enum SigningPlistValue: Codable, Equatable, Sendable {
    case string(String)
    case bool(Bool)
    case int(Int)
    case double(Double)
    case stringArray([String])

    public enum Kind: String, Codable, Equatable, Sendable, CaseIterable {
        case string, bool, int, double, stringArray
    }

    public var kind: Kind {
        switch self {
        case .string: return .string
        case .bool: return .bool
        case .int: return .int
        case .double: return .double
        case .stringArray: return .stringArray
        }
    }

    /// The Foundation object written into the plist.
    public var plistObject: Any {
        switch self {
        case .string(let value): return value
        case .bool(let value): return value
        case .int(let value): return value
        case .double(let value): return value
        case .stringArray(let value): return value
        }
    }

    /// Reads a plist object back. Bool must be checked
    /// before Int: plist booleans bridge to NSNumber, and
    /// `as? Bool` also succeeds for the numbers 0 and 1, so
    /// the NSNumber type encoding decides.
    public init?(plistObject: Any) {
        if let text = plistObject as? String {
            self = .string(text)
        } else if let array = plistObject as? [String] {
            self = .stringArray(array)
        } else if let number = plistObject as? NSNumber {
            // Plist booleans arrive as NSNumber with objCType
            // "c"; integers use the integer encodings and
            // reals "f"/"d" (same check as IPAAuditCSBlob).
            switch String(cString: number.objCType) {
            case "c":
                self = .bool(number.boolValue)
            case "f", "d":
                self = .double(number.doubleValue)
            default:
                self = .int(number.intValue)
            }
        } else {
            return nil
        }
    }

    /// One-line rendering for preview rows and the editor.
    public var displayText: String {
        switch self {
        case .string(let value): return value
        case .bool(let value): return value ? "true" : "false"
        case .int(let value): return String(value)
        case .double(let value): return String(value)
        case .stringArray(let value): return value.joined(separator: ", ")
        }
    }

    /// Parses editor text for `kind`. Throws
    /// `SigningEnhancementError.invalidValue` naming the key
    /// when the text is not a value of that kind, so a typo
    /// can never be saved as a different type than shown.
    public static func parse(_ text: String, kind: Kind,
                             key: String) throws -> SigningPlistValue {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .string:
            return .string(text)
        case .bool:
            switch trimmed.lowercased() {
            case "true", "yes", "1": return .bool(true)
            case "false", "no", "0": return .bool(false)
            default:
                throw SigningEnhancementError.invalidValue(
                    key: key, reason: "expected true or false")
            }
        case .int:
            guard let value = Int(trimmed) else {
                throw SigningEnhancementError.invalidValue(
                    key: key, reason: "expected an integer")
            }
            return .int(value)
        case .double:
            guard let value = Double(trimmed), value.isFinite else {
                throw SigningEnhancementError.invalidValue(
                    key: key, reason: "expected a number")
            }
            return .double(value)
        case .stringArray:
            let items = text.split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            return .stringArray(items)
        }
    }
}

/// One Info.plist edit. `value == nil` deletes the key.
public struct SigningPlistEdit: Codable, Equatable, Sendable {
    public var key: String
    public var value: SigningPlistValue?

    public init(key: String, value: SigningPlistValue?) {
        self.key = key
        self.value = value
    }
}

public enum SigningEnhancementError: Error, Equatable, Sendable {
    /// Display name empty, over-long or with control characters.
    case invalidDisplayName
    /// Icon data is not a usable square PNG; reason is a
    /// stable token the interface localises.
    case invalidIcon(reason: String)
    /// The editor tried to touch a key signing depends on.
    case protectedKey(String)
    /// Key empty or containing characters no plist key may use here.
    case invalidKey(String)
    /// The same key edited twice in one signing job.
    case duplicateKey(String)
    /// Editor text that is not a value of the chosen kind.
    case invalidValue(key: String, reason: String)
    /// Increased memory was requested but the signing
    /// profile does not grant it. Signing with an
    /// ungranted entitlement would fail install, so the
    /// job stops here with the reason instead.
    case memoryLimitNotGranted
    /// Enhancements apply to other apps, never to LilaShift
    /// itself (self-renewal keeps the shipped package shape).
    case notApplicableToSelf
    /// The rewritten bundle did not read back as written.
    case readbackFailed
}

/// One previewed change: what a key held before and what
/// signing will write. `nil` means the key is absent.
public struct SigningEnhancementChange: Equatable, Sendable {
    public let key: String
    public let before: String?
    public let after: String?

    public init(key: String, before: String?, after: String?) {
        self.key = key
        self.before = before
        self.after = after
    }
}

public struct SigningEnhancements: Codable, Equatable, Sendable {
    /// ProMotion opt-in: CADisableMinimumFrameDurationOnPhone.
    public var enable120Hz: Bool
    /// com.apple.developer.kernel.increased-memory-limit
    /// (plus extended virtual addressing when the profile
    /// grants it). Requires the profile grant.
    public var increasedMemory: Bool
    /// Replacement CFBundleDisplayName; nil keeps the original.
    public var displayName: String?
    /// Replacement primary-icon PNG; nil keeps the original.
    public var iconPNG: Data?
    /// Free-form Info.plist edits from the editor.
    public var plistEdits: [SigningPlistEdit]

    public init(enable120Hz: Bool = false,
                increasedMemory: Bool = false,
                displayName: String? = nil,
                iconPNG: Data? = nil,
                plistEdits: [SigningPlistEdit] = []) {
        self.enable120Hz = enable120Hz
        self.increasedMemory = increasedMemory
        self.displayName = displayName
        self.iconPNG = iconPNG
        self.plistEdits = plistEdits
    }

    public static let none = SigningEnhancements()

    public var isEmpty: Bool { self == .none }

    /// Info.plist key that opts an app into 120 Hz on
    /// ProMotion phones.
    public static let highRefreshKey = "CADisableMinimumFrameDurationOnPhone"
    public static let increasedMemoryKey =
        "com.apple.developer.kernel.increased-memory-limit"
    public static let extendedVirtualAddressingKey =
        "com.apple.developer.kernel.extended-virtual-addressing"

    /// Keys the editor may never change: signing, install
    /// and readback all key off them, and the rename flow
    /// owns the identifier.
    public static let protectedKeys: Set<String> = [
        "CFBundleIdentifier", "CFBundleExecutable",
        "CFBundlePackageType"
    ]

    /// Icon files written into the bundle. The asset-catalog
    /// icon name is removed so these files are what the
    /// system shows; sizes follow the classic 60pt/76pt
    /// slots and iOS scales the single PNG.
    static let iconFileNames = ["LilaShiftSignIcon60x60",
                                "LilaShiftSignIcon76x76"]

    public func validate() throws {
        if let displayName {
            let trimmed = displayName
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 60,
                  trimmed.unicodeScalars.allSatisfy({
                      !CharacterSet.controlCharacters.contains($0)
                  }) else { throw SigningEnhancementError.invalidDisplayName }
        }
        if let iconPNG { _ = try Self.pngDimensions(iconPNG) }
        var seen: Set<String> = []
        for edit in plistEdits {
            try Self.validateKey(edit.key)
            guard seen.insert(edit.key).inserted else {
                throw SigningEnhancementError.duplicateKey(edit.key)
            }
        }
    }

    static func validateKey(_ key: String) throws {
        guard !key.isEmpty, key.count <= 128,
              key == key.trimmingCharacters(in: .whitespacesAndNewlines),
              key.unicodeScalars.allSatisfy({
                  !CharacterSet.controlCharacters.contains($0)
                      && $0 != "/" && $0 != "\\"
              }) else { throw SigningEnhancementError.invalidKey(key) }
        guard !protectedKeys.contains(key) else {
            throw SigningEnhancementError.protectedKey(key)
        }
    }

    /// Square-PNG check from the IHDR chunk alone; the
    /// image itself is never decoded here.
    static func pngDimensions(_ data: Data) throws -> (width: Int, height: Int) {
        let signature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
        guard data.count > 24, data.count <= 4 << 20,
              Array(data.prefix(8)) == signature,
              String(bytes: data[12..<16], encoding: .ascii) == "IHDR"
        else { throw SigningEnhancementError.invalidIcon(reason: "notPNG") }
        func be32(_ offset: Int) -> Int {
            data[offset..<offset + 4].reduce(0) { ($0 << 8) | Int($1) }
        }
        let width = be32(16), height = be32(20)
        guard width == height, (120...1024).contains(width) else {
            throw SigningEnhancementError.invalidIcon(reason: "notSquare")
        }
        return (width, height)
    }

    /// Applies the Info.plist part to a parsed dictionary.
    /// Editor edits land first; the named toggles (120 Hz,
    /// display name, icon) then win over an edit of the same
    /// key, which is exactly what the preview shows.
    public func applied(toInfoPlist info: [String: Any]) throws
        -> (info: [String: Any], changes: [SigningEnhancementChange]) {
        try validate()
        var result = info
        var changes: [SigningEnhancementChange] = []
        func record(_ key: String, after: String?) {
            let before = info[key].map { Self.describe($0) }
            if before != after {
                changes.removeAll { $0.key == key }
                changes.append(SigningEnhancementChange(
                    key: key, before: before, after: after))
            }
        }
        for edit in plistEdits {
            if let value = edit.value {
                result[edit.key] = value.plistObject
                record(edit.key, after: value.displayText)
            } else {
                result.removeValue(forKey: edit.key)
                record(edit.key, after: nil)
            }
        }
        if enable120Hz {
            result[Self.highRefreshKey] = true
            record(Self.highRefreshKey, after: "true")
        }
        if let displayName {
            let name = displayName
                .trimmingCharacters(in: .whitespacesAndNewlines)
            result["CFBundleDisplayName"] = name
            record("CFBundleDisplayName", after: name)
        }
        if iconPNG != nil {
            var icons = result["CFBundleIcons"] as? [String: Any] ?? [:]
            var primary = icons["CFBundlePrimaryIcon"] as? [String: Any] ?? [:]
            primary.removeValue(forKey: "CFBundleIconName")
            primary["CFBundleIconFiles"] = Self.iconFileNames
            icons["CFBundlePrimaryIcon"] = primary
            result["CFBundleIcons"] = icons
            result["CFBundleIconFiles"] = Self.iconFileNames
            record("CFBundleIcons.CFBundlePrimaryIcon",
                   after: Self.iconFileNames.joined(separator: ", "))
        }
        return (result, changes)
    }

    /// Preview without touching a bundle: the same change
    /// list `apply(toAppAt:)` will produce for the plist.
    public func preview(infoPlist info: [String: Any]) throws
        -> [SigningEnhancementChange] {
        try applied(toInfoPlist: info).changes
    }

    /// One-line rendering of any plist value, for previews
    /// and the editor's read-only rows.
    public static func describe(_ value: Any) -> String {
        if let parsed = SigningPlistValue(plistObject: value) {
            return parsed.displayText
        }
        if let dict = value as? [String: Any] {
            return "{\(dict.count) keys}"
        }
        if let array = value as? [Any] {
            return "[\(array.count) items]"
        }
        return String(describing: value)
    }

    /// Applies everything to the disposable app copy:
    /// Info.plist rewrite, icon files, and removal of
    /// localised display-name overrides that would shadow
    /// a renamed app. Reads the result back and throws
    /// instead of signing a bundle that did not change as
    /// previewed.
    @discardableResult
    public func apply(toAppAt app: URL) throws -> [SigningEnhancementChange] {
        try validate()
        let fm = FileManager.default
        let plistURL = app.appendingPathComponent("Info.plist")
        guard let info = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: plistURL), format: nil) as? [String: Any]
        else { throw SigningEnhancementError.readbackFailed }
        let applied = try applied(toInfoPlist: info)
        try PropertyListSerialization.data(
            fromPropertyList: applied.info, format: .binary, options: 0)
            .write(to: plistURL, options: .atomic)
        if let iconPNG {
            for name in Self.iconFileNames {
                try iconPNG.write(
                    to: app.appendingPathComponent(name + ".png"),
                    options: .atomic)
            }
        }
        if displayName != nil {
            try Self.stripLocalizedDisplayNames(in: app, fileManager: fm)
        }
        // Readback: every previewed plist change is present
        // with the previewed value, and icon files exist.
        guard let written = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: plistURL), format: nil) as? [String: Any]
        else { throw SigningEnhancementError.readbackFailed }
        for change in applied.changes
        where !change.key.contains(".CFBundlePrimaryIcon") {
            let actual = written[change.key].map { Self.describe($0) }
            guard actual == change.after else {
                throw SigningEnhancementError.readbackFailed
            }
        }
        if iconPNG != nil {
            for name in Self.iconFileNames {
                guard fm.fileExists(
                    atPath: app.appendingPathComponent(name + ".png").path)
                else { throw SigningEnhancementError.readbackFailed }
            }
        }
        return applied.changes
    }

    /// CFBundleDisplayName in a .lproj/InfoPlist.strings
    /// overrides the main plist per language; a rename that
    /// leaves them shows the old name. Remove just those
    /// keys, keeping every other localised string.
    private static func stripLocalizedDisplayNames(
        in app: URL, fileManager fm: FileManager) throws {
        let children = try fm.contentsOfDirectory(
            at: app, includingPropertiesForKeys: [.isDirectoryKey])
        for child in children where child.pathExtension == "lproj" {
            let strings = child.appendingPathComponent("InfoPlist.strings")
            guard fm.fileExists(atPath: strings.path),
                  let table = try? PropertyListSerialization.propertyList(
                    from: Data(contentsOf: strings), format: nil)
                    as? [String: Any],
                  table["CFBundleDisplayName"] != nil
                    || table["CFBundleName"] != nil
            else { continue }
            var updated = table
            updated.removeValue(forKey: "CFBundleDisplayName")
            updated.removeValue(forKey: "CFBundleName")
            try PropertyListSerialization.data(
                fromPropertyList: updated, format: .xml, options: 0)
                .write(to: strings, options: .atomic)
        }
    }

    /// Batch rename template: `{name}` is the app's current
    /// display name, `{n}` its 1-based position. A template
    /// without placeholders renames every app identically,
    /// which is the point of a unified batch rename; the
    /// result still has to pass display-name validation.
    public static func batchDisplayName(template: String,
                                        originalName: String,
                                        index: Int) throws -> String {
        let name = template
            .replacingOccurrences(of: "{name}", with: originalName)
            .replacingOccurrences(of: "{n}", with: String(index))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        try SigningEnhancements(displayName: name).validate()
        return name
    }
}
