// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 huamidev
import Foundation
import CoreFoundation

struct GestaltFailure: LocalizedError, Sendable {
    let key: String
    var errorDescription: String? { L(key) }
    init(_ key: String) { self.key = key }
}

enum PlistValueKind: String, CaseIterable, Identifiable, Sendable {
    case string = "String", integer = "Integer", real = "Real", boolean = "Boolean"
    case data = "Data", array = "Array", dictionary = "Dictionary", date = "Date"
    var id: String { rawValue }

    static func detect(_ value: Any) -> Self {
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .boolean }
            return CFNumberIsFloatType(unsafeBitCast(number, to: CFNumber.self)) ? .real : .integer
        }
        if value is Date { return .date }
        if value is Data { return .data }
        if value is [String: Any] { return .dictionary }
        if value is [Any] { return .array }
        return .string
    }

    func parse(_ text: String) throws -> Any {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .string: return text
        case .integer:
            if let value = Int64(trimmed) { return NSNumber(value: value) }
            // Binary plists can also contain unsigned 64-bit identifiers.
            guard let value = UInt64(trimmed) else { throw GestaltFailure("Enter a valid whole number.") }
            return NSNumber(value: value)
        case .real:
            guard let value = Double(trimmed), value.isFinite else { throw GestaltFailure("Enter a finite decimal number.") }
            return NSNumber(value: value)
        case .boolean:
            switch trimmed.lowercased() {
            case "true", "1": return NSNumber(value: true)
            case "false", "0": return NSNumber(value: false)
            default: throw GestaltFailure("Use true or false for a Boolean value.")
            }
        case .date:
            // The formatter can accept a valid date prefix and ignore trailing
            // text. Field edits must consume the complete value the user entered.
            let pattern = #"^[0-9]{4}-[0-9]{2}-[0-9]{2}[Tt][0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?(?:[Zz]|[+-][0-9]{2}:?[0-9]{2})$"#
            guard trimmed.range(of: pattern, options: .regularExpression) != nil else {
                throw GestaltFailure("Enter an ISO 8601 date, such as 2026-11-09T12:00:00Z.")
            }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let value = formatter.date(from: trimmed) { return value }
            formatter.formatOptions = [.withInternetDateTime]
            guard let value = formatter.date(from: trimmed) else { throw GestaltFailure("Enter an ISO 8601 date, such as 2026-11-09T12:00:00Z.") }
            return value
        case .data:
            // JSON direct input for Data: a `json:` prefix stores the
            // parsed JSON re-encoded as UTF-8 JSON data, alongside the
            // existing Base64 form.
            if trimmed.hasPrefix("json:") {
                let jsonText = String(trimmed.dropFirst(5))
                _ = try Self.parseJSONPlist(jsonText)
                return Data(jsonText.utf8)
            }
            guard let value = Data(base64Encoded: trimmed.filter { !$0.isWhitespace }) else { throw GestaltFailure("Enter valid Base64 data.") }
            return value
        case .array, .dictionary:
            // JSON direct input (line I2, worstgestalt parity): a JSON
            // object/array text parses to the same plist object the XML
            // fragment path produces. Tried first when the text opens
            // with { or [ so existing XML/Base64 inputs are untouched.
            if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
                if let value = try? Self.parseJSONPlist(trimmed),
                   (self == .array && value is [Any]) || (self == .dictionary && value is [String: Any]) {
                    return value
                }
                throw GestaltFailure("Enter an XML plist array or dictionary fragment.")
            }
            // An XML plist fragment preserves nested Data, Boolean and integer types.
            let xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\">\(text)</plist>"
            guard let value = try? PropertyListSerialization.propertyList(from: Data(xml.utf8), options: [], format: nil),
                  (self == .array && value is [Any]) || (self == .dictionary && value is [String: Any]) else {
                throw GestaltFailure("Enter an XML plist array or dictionary fragment.")
            }
            return value
        }
    }

    /// Parses JSON text into a plist-compatible object graph
    /// (String/NSNumber/Bool/[Any]/[String: Any]). Numbers keep
    /// their integer/real distinction via NSNumber.
    static func parseJSONPlist(_ text: String) throws -> Any {
        guard let data = text.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data, options: []) else {
            throw GestaltFailure("Enter an XML plist array or dictionary fragment.")
        }
        return value
    }

    func text(for value: Any) -> String {
        switch self {
        case .boolean: return (value as? NSNumber)?.boolValue == true ? "true" : "false"
        case .date:
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return (value as? Date).map { formatter.string(from: $0) } ?? ""
        case .data: return (value as? Data)?.base64EncodedString() ?? ""
        case .array, .dictionary:
            guard let data = try? PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0),
                  let xml = String(data: data, encoding: .utf8),
                  let start = xml.range(of: "<plist version=\"1.0\">"),
                  let end = xml.range(of: "</plist>", options: .backwards) else { return "" }
            return String(xml[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        default: return String(describing: value)
        }
    }
}

enum GestaltKeys {
    static let group = "group.com.fafa.lilashift.aurora" // Keep the existing provisioned App Group.
    static let devicePath = "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist"
    static let artwork = "oPeik/9e8lQWMszEjbPzng"
    static let regionCode = "h63QSdBCiT/z0WU6rdQv6Q"
    static let regionInfo = "zHeENZu+wbg7PUprwNwBWg"
    static let legacyRegionInfo = "yK+xavymRGZ3xWc1tb8XDg"
    static let productType = "h9jDsbgj7xIVeIQ8S3/X3Q"
    static let modelNumber = "97JDvERpVwO+GHtthIh7hA"
    /// CacheExtra key for the hardware board (`hw.model`).
    static let hardwareModel = "oYicEKzVTz4/CxxE05pEgQ"
    /// CacheExtra key for the chip (CPU) identifier.
    static let cpu = "5pYKlGnYYBzGvAlIU8RjEQ"
    static let siriMode = "a3n5T9sFtlyQ74NEp9ESxg"
    /// The four hardware-identity fields a hardware spoof can break
    /// (Face ID, dictation). Restoring them — and only them — from a
    /// verified same-device backup is the Face ID recovery
    /// (upstream GestaltX #128/#146, huamidev/GestaltX).
    static let hardwareIdentity = [productType, hardwareModel, cpu, modelNumber]
}

/// A narrow, one-shot authorization for a single reviewed identity
/// write — currently only the legacy-device AI experiment
/// (「老机型 AI 实验开启」), which spoofs an older device as an
/// iPhone 15 Pro so the AI key set can be attempted on it.
///
/// The transaction is the ONLY way a device commit may change a
/// hardware-identity field outside the hardware-restore path, and
/// it is deliberately not a general bypass:
///
/// - it may declare only hardware-identity fields
///   (`GestaltKeys.hardwareIdentity`) — never an ordinary capability
///   key (those go through the normal allowlist) and never an
///   untouchable device-identity key (serial / UDID / chip);
/// - both commit guards (the identity preflight in
///   `GestaltFileStore.commit` and `SecurityEngine.authorizeWrite`)
///   honour it, and each declared field must land on exactly its
///   declared value — a declared key landing anywhere else, or any
///   undeclared identity change riding along, is rejected;
/// - it is passed per-commit by the one flow that built it and is
///   never stored, so no other preset, editor or future apply can
///   borrow it.
struct IdentityWriteTransaction: Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case legacyAIIdentityExperiment
    }

    let kind: Kind
    /// The only hardware-identity fields this transaction may
    /// change, each mapped to the exact value it must land on.
    let declaredValues: [String: String]

    var declaredKeys: Set<String> { Set(declaredValues.keys) }

    /// True when every declared field is a hardware-identity field
    /// and at least one field is declared.
    var declaresOnlyHardwareIdentity: Bool {
        !declaredValues.isEmpty && declaredKeys.isSubset(of: Set(GestaltKeys.hardwareIdentity))
    }
}

struct GestaltDocument: @unchecked Sendable {
    private(set) var root: [String: Any]
    var extra: [String: Any] { root["CacheExtra"] as? [String: Any] ?? [:] }
    var cacheUUID: String? { root["CacheUUID"] as? String }
    /// Raw CacheData bytes (the layout resolver's second input).
    /// Kept as a computed accessor so callers pass raw parts,
    /// never the document, to `LayoutResolver` (ADR-2-11).
    var cacheData: Data? { root["CacheData"] as? Data }
    func matchesCacheUUID(_ uuid: String) -> Bool { cacheUUID?.caseInsensitiveCompare(uuid) == .orderedSame }
    var artwork: [String: Any] { extra[GestaltKeys.artwork] as? [String: Any] ?? [:] }
    var canEditArtwork: Bool { extra[GestaltKeys.artwork] == nil || extra[GestaltKeys.artwork] is [String: Any] }

    init(data: Data) throws {
        guard let root = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              root["CacheExtra"] is [String: Any] else { throw GestaltFailure("Choose a MobileGestalt plist with a CacheExtra dictionary.") }
        self.root = root
    }

    mutating func set(_ value: Any?, for key: String) {
        var updated = extra
        updated[key] = value
        root["CacheExtra"] = updated
    }

    // MARK: Top-level keys (checklist 234)
    //
    // The advanced editor also covers the plist's top level —
    // every key except CacheExtra itself. Top-level keys are
    // editable but never deletable from the editor, and the
    // CacheExtra key itself is refused here so the two scopes
    // cannot be confused.

    var topLevelKeys: [String] {
        root.keys.filter { $0 != "CacheExtra" }.sorted()
    }

    func topLevelValue(for key: String) -> Any? {
        key == "CacheExtra" ? nil : root[key]
    }

    mutating func setTopLevel(_ value: Any?, for key: String) {
        guard key != "CacheExtra", !key.isEmpty else { return }
        root[key] = value
    }

    mutating func setCacheOptions(_ flags: CachedOptionFlags, using resolvedLayout: MobileGestaltCacheLayout? = nil) throws {
        let layout = try resolvedLayout ?? LayoutResolver.resolve(cacheUUID: cacheUUID, cacheData: cacheData)
        var data = try DeviceCacheOptions.validatedData(in: self, using: layout)
        data[layout.greenTeaOffset] = flags.greenTea ? 1 : 0
        data[layout.notGreenTeaOffset] = flags.notGreenTea ? 1 : 0
        root["CacheData"] = data
    }

    /// Stages a whole replacement CacheData payload produced by a
    /// guarded transform declared outside this file (the Medusa /
    /// iPadOS device-class marker patch, MedusaIPadOS.swift). The
    /// transform computes the full payload first and throws on any
    /// guard failure, so this assignment is the single commit point
    /// and a failed transform leaves the document untouched.
    mutating func setCacheData(_ data: Data) {
        root["CacheData"] = data
    }

    mutating func setWAPI(_ enabled: Bool, using resolvedLayout: MobileGestaltCacheLayout? = nil) throws {
        let layout = try resolvedLayout ?? LayoutResolver.resolve(cacheUUID: cacheUUID, cacheData: cacheData)
        _ = try DeviceCacheOptions.wapi(in: self, using: layout)
        guard let offset = layout.wapiOffset, var data = root["CacheData"] as? Data else { return }
        data[offset] = enabled ? 1 : 0
        root["CacheData"] = data
    }

    /// Stages one Apple Intelligence CacheData slot to its native baseline
    /// value (conflict repair, item 4). Only the two AdvAI keys are
    /// accepted; anything else is a no-op. The staged edit still goes
    /// through review, backup and readback like every other change.
    mutating func setAdvAISlot(_ key: String, value: Bool, using resolvedLayout: MobileGestaltCacheLayout? = nil) throws {
        guard key == DeviceCacheOptions.audioIntelligenceKey
                || key == DeviceCacheOptions.personalTranslatorKey else { return }
        let layout = try resolvedLayout ?? LayoutResolver.resolve(cacheUUID: cacheUUID, cacheData: cacheData)
        guard DeviceCacheOptions.advAISlotValue(key, in: self, using: layout) != nil,
              let offset = layout.slotIndex(forKey: key).map({ $0 * 8 }),
              var data = root["CacheData"] as? Data else { return }
        data[offset] = value ? 1 : 0
        root["CacheData"] = data
    }

    /// Stages one optional feature slot (the AdvAI pair or the
    /// media/health five, 58000062) to `value`. The slot's current
    /// bytes must pass the single-boolean validation first; an
    /// unresolved or invalid slot is a no-op, never a guessed
    /// write. The staged edit still goes through review, the
    /// `validateEdit` byte whitelist and read-back like every
    /// other CacheData change.
    mutating func setFeatureSlot(_ key: String, value: Bool, using resolvedLayout: MobileGestaltCacheLayout? = nil) throws {
        let layout = try resolvedLayout ?? LayoutResolver.resolve(cacheUUID: cacheUUID, cacheData: cacheData)
        guard DeviceCacheOptions.featureSlotValue(key, in: self, using: layout) != nil,
              let offset = layout.slotIndex(forKey: key).map({ $0 * 8 }),
              var data = root["CacheData"] as? Data else { return }
        data[offset] = value ? 1 : 0
        root["CacheData"] = data
    }

    mutating func preservePendingCacheData(_ pending: Self, comparedTo original: Self) {
        // Restoring an unrelated CacheExtra preset must retain staged cache edits.
        // The complete edit is validated again by GestaltFileStore before writing.
        if pending.root["CacheData"] as? Data != original.root["CacheData"] as? Data {
            root["CacheData"] = pending.root["CacheData"]
        }
    }

    mutating func applyRegion(code: String, salesSuffix: String? = nil, skipCreatingRegionInfoOnModernOS: Bool = false) {
        set(code, for: GestaltKeys.regionCode)
        // A code-only edit must leave both sales-region suffix fields untouched.
        guard let salesSuffix else { return }
        let present = [GestaltKeys.regionInfo, GestaltKeys.legacyRegionInfo].filter { extra[$0] != nil }
        if present.isEmpty {
            if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 {
                // On iOS 27 regionInfo is a non-cached key: creating it can
                // trigger a cache reset at boot that reverts every staged
                // change (persistence audit, line E, 2026-12-29). Only
                // create the sysconfig suffix. This guard is unconditional
                // since the audit: previously it applied only when the
                // caller passed `skipCreatingRegionInfoOnModernOS`, and
                // the SafePatch region step did not, so that path could
                // still inject the key on iOS 27. The parameter is kept
                // for call-site compatibility.
                _ = skipCreatingRegionInfoOnModernOS
                set(salesSuffix, for: GestaltKeys.legacyRegionInfo)
            } else {
                set(salesSuffix, for: GestaltKeys.regionInfo)
            }
        } else {
            for key in present { set(salesSuffix, for: key) }
        }
    }

    mutating func applyModel(_ model: ModelPreset?) {
        guard let model, model.id != "keep" else { return }
        set(model.value, for: GestaltKeys.modelNumber)
    }

    mutating func applyRegion(salesRegion: RegionPreset?, regionCode: RegionPreset?,
                              skipCreatingRegionInfoOnModernOS: Bool = false) {
        let sales = salesRegion.flatMap { $0.id == "keep" ? nil : $0 }
        let standaloneCode = regionCode.flatMap { $0.id == "keep" ? nil : $0 }
        guard let code = standaloneCode?.code ?? sales?.code else { return }
        applyRegion(code: code, salesSuffix: sales?.info, skipCreatingRegionInfoOnModernOS: skipCreatingRegionInfoOnModernOS)
    }

    @discardableResult
    mutating func setArtwork(_ value: Any, for key: String) -> Bool {
        // Never replace an existing malformed artwork value and silently lose its data.
        guard canEditArtwork else { return false }
        var updated = artwork
        updated[key] = value
        set(updated, for: GestaltKeys.artwork)
        return true
    }

    func encoded() throws -> Data {
        guard PropertyListSerialization.propertyList(root, isValidFor: .binary) else { throw GestaltFailure("The edited document is not a valid property list.") }
        return try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
    }

    static func valuesEqual(_ a: Any, _ b: Any) -> Bool {
        let kind = PlistValueKind.detect(a)
        guard kind == PlistValueKind.detect(b) else { return false }
        switch kind {
        case .dictionary:
            guard let left = a as? [String: Any], let right = b as? [String: Any], left.count == right.count else { return false }
            // Equal counts plus a successful lookup for every left key prove
            // the key sets match, without allocating two temporary Sets.
            return left.allSatisfy { key, value in right[key].map { valuesEqual(value, $0) } ?? false }
        case .array:
            guard let left = a as? [Any], let right = b as? [Any], left.count == right.count else { return false }
            return zip(left, right).allSatisfy { valuesEqual($0.0, $0.1) }
        case .integer:
            // int64Value wraps unsigned values above Int64.max (for example,
            // UInt64.max becomes -1). Compare the full numeric values without
            // allocating two decimal strings for every integer in the plist.
            guard let left = a as? NSNumber, let right = b as? NSNumber else { return false }
            return left.compare(right) == .orderedSame
        case .real:
            guard let left = (a as? NSNumber)?.doubleValue,
                  let right = (b as? NSNumber)?.doubleValue else { return false }
            // NaN is a valid plist real. IEEE arithmetic equality is not
            // reflexive for it, but an unchanged stored value must compare equal.
            return left == right || (left.isNaN && right.isNaN)
        case .boolean: return (a as? NSNumber)?.boolValue == (b as? NSNumber)?.boolValue
        case .data: return (a as? Data) == (b as? Data)
        case .date: return (a as? Date) == (b as? Date)
        case .string: return (a as? String) == (b as? String)
        }
    }
    func matches(_ other: Self) -> Bool { Self.valuesEqual(root, other.root) }

    func matchesIdentity(_ other: Self) -> Bool {
        let identityKeys = ["re6Zb+zwFKJNlkQTUeT+/w", "VasUgeSzVyHdB27g2XpN0g"]
        for key in identityKeys {
            if let a = extra[key] as? String, let b = other.extra[key] as? String, a != b { return false }
        }
        return true
    }

    /// True when this document agrees with `original` on the fields
    /// that identify the device itself. Unlike upstream (GestaltX
    /// #128), LilaShift's check also covers product type and model
    /// number — which is exactly what a hardware spoof changes. The
    /// Face ID recovery therefore passes
    /// `excludingHardwareIdentity: true` when it verifies that a
    /// backup belongs to the same device: it checks only the serial /
    /// chip fields, while the four hardware-identity fields are the
    /// ones being restored.
    func preservesDeviceIdentity(of original: Self, excludingHardwareIdentity: Bool = false) -> Bool {
        // Keep each actual field and its plist type unchanged. Normalizing an
        // identifier here would also permit edits that invalidate saved history.
        // The product type and model number are hardware-identity fields too:
        // changing them can break Face ID or make the system discard the
        // whole cache at boot, so they must fail this check like the
        // device-identity keys.
        let keys = [GestaltKeys.productType, GestaltKeys.modelNumber,
                    "UniqueDeviceID", "re6Zb+zwFKJNlkQTUeT+/w",
                    "SerialNumber", "VasUgeSzVyHdB27g2XpN0g",
                    "UniqueChipID", "TF31PAB6aO8KAbPyNKSxKA"]
        for key in keys {
            if excludingHardwareIdentity && (key == GestaltKeys.productType || key == GestaltKeys.modelNumber) { continue }
            switch (original.extra[key], extra[key]) {
            case (nil, nil): continue
            case (let before?, let after?) where Self.valuesEqual(before, after): continue
            default: return false
            }
        }
        return true
    }

    /// The transaction form of the identity guard: every field the
    /// plain guard watches — plus the board and CPU keys, which the
    /// plain guard leaves to the allowlist gate — must either be
    /// unchanged, or be one of the transaction's declared fields
    /// landing exactly on its declared value. A declared field that
    /// is missing or lands anywhere else fails, as does any
    /// undeclared identity change.
    func preservesDeviceIdentity(of original: Self, transaction: IdentityWriteTransaction) -> Bool {
        let keys = [GestaltKeys.productType, GestaltKeys.modelNumber,
                    GestaltKeys.hardwareModel, GestaltKeys.cpu,
                    "UniqueDeviceID", "re6Zb+zwFKJNlkQTUeT+/w",
                    "SerialNumber", "VasUgeSzVyHdB27g2XpN0g",
                    "UniqueChipID", "TF31PAB6aO8KAbPyNKSxKA"]
        for key in keys {
            if let declared = transaction.declaredValues[key] {
                guard let after = extra[key] as? String, after == declared else { return false }
                continue
            }
            switch (original.extra[key], extra[key]) {
            case (nil, nil): continue
            case (let before?, let after?) where Self.valuesEqual(before, after): continue
            default: return false
            }
        }
        return true
    }
}

enum DocumentSource: String, Codable, Equatable, Sendable { case device, local }

/// Where a stored backup's bytes come from. First-read device state is
/// explicitly NOT factory state: only `.verifiedFactory` may be presented
/// to the user as the factory/original state. Every backup write records
/// one of these cases; a record that predates provenance tracking decodes
/// as `.unknown` (see `BackupRecord.init(from:)`), never as factory.
enum BackupProvenance: String, Codable, Equatable, CaseIterable, Sendable {
    /// Passed the system-vault gate (ProductType, CacheVersion, CacheUUID,
    /// CacheData length, non-empty) with a matching SHA-256 digest.
    case verifiedFactory
    /// The device plist as first read by this app. It may already have been
    /// modified by another tool, an earlier install, or the system itself,
    /// so it proves nothing about the factory state.
    case firstRead
    /// State recorded immediately before this app wrote the device file
    /// ("Before applying" / "Before restoring" / "Original values snapshot").
    case preModification
    /// User-imported bytes: an earlier export or another tool's file.
    case importedHistory
    /// Origin not recorded (legacy backups written before provenance
    /// tracking, or a record constructed without provenance).
    case unknown

    var isFactory: Bool { self == .verifiedFactory }

    /// User-facing label. First-read state is labelled as what it is, never
    /// as factory/original state.
    var displayLabel: String {
        switch self {
        case .verifiedFactory: return L("Verified factory backup")
        case .firstRead: return L("First-read device state")
        case .preModification: return L("State before change")
        case .importedHistory: return L("Imported backup")
        case .unknown: return L("Unknown source")
        }
    }
}

struct OriginalField: @unchecked Sendable {
    // A stored nil means the field was absent. It must not fall back to the
    // now-modified document's value when resolving a restore.
    let value: Any?
    var plist: [String: Any] {
        var entry: [String: Any] = ["exists": value != nil]
        if let value { entry["value"] = value }
        return entry
    }
}
struct DocumentSnapshot: @unchecked Sendable {
    let data: Data
    let document: GestaltDocument
    let source: DocumentSource
    let name: String
    let openedAt = Date()
    var originals: [String: OriginalField] = [:]
    var cachedOptionsOriginal: CachedOptionsOriginal?
    var wapiOriginal: WAPIOriginal?
    /// Recorded originals of the two AdvAI CacheData slots (#178/#266),
    /// keyed by obfuscated key. Mirrors `OriginalValues.advAISlots`;
    /// see `recordingOriginals(to:)`. Stage 5 (ADR-2-02).
    var advAISlotOriginals: [String: Bool] = [:]
    /// Recorded original of the Medusa / iPadOS CacheData device-class
    /// marker. Mirrors `OriginalValues.medusaMarker`; see
    /// `recordingOriginals(to:)`.
    var medusaMarkerOriginal: MedusaMarkerOriginal?
    var ownershipVerified = false
    /// Where this snapshot's bytes came from. A live device snapshot is
    /// `.firstRead`, never factory state; a locally opened file is
    /// `.importedHistory`. A snapshot produced by writing is `.unknown`
    /// unless it restores a backup, in which case it carries that backup's
    /// provenance.
    var provenance: BackupProvenance = .unknown
    var writeRequiresReview = false

    var sha256: String { BackupEngine.sha256Hex(of: data) }

    func originalWAPI() throws -> Bool {
        if let wapiOriginal { return try wapiOriginal.value(in: document) }
        return try DeviceCacheOptions.wapi(in: document)
    }

    func originalCachedOptionFlags() throws -> CachedOptionFlags {
        if let cachedOptionsOriginal { return try cachedOptionsOriginal.flags(in: document) }
        // No history means the loaded values are the baseline, not a guessed restriction.
        return try DeviceCacheOptions.flags(in: document)
    }

    func recordingOriginals(to edited: GestaltDocument) -> OriginalValues {
        var audio = cachedOptionsOriginal
        if audio == nil, let before = try? CachedOptionsOriginal(document: document),
           let after = try? DeviceCacheOptions.flags(in: edited), before.flags != after {
            audio = before
        }
        var wapi = wapiOriginal
        if wapi == nil, let before = try? WAPIOriginal(document: document),
           let after = try? DeviceCacheOptions.wapi(in: edited), before.enabled != after { wapi = before }
        var medusa = medusaMarkerOriginal
        if medusa == nil, let before = try? MedusaMarkerOriginal(document: document),
           let after = edited.medusaMarkerValue(), before.wasIPad != after { medusa = before }
        return OriginalValues(fields: recordingChanges(to: edited), cachedOptions: audio, wapi: wapi,
                              advAISlots: Self.slotOriginals(before: document, after: edited,
                                                            previouslyRecorded: advAISlotOriginals),
                              medusaMarker: medusa)
    }

    /// Original values of the two AdvAI CacheData slots, read from the
    /// `before` document's CacheData bytes (the snapshot retains the
    /// original bytes — U-2-3, verified by `SlotRestoreTests`). A slot
    /// is recorded only when both sides resolve and differ; an
    /// unresolvable slot is skipped, never guessed, and an equal slot
    /// is not a change. Previously recorded originals are kept: the
    /// first recording wins, so a later edit cannot overwrite the
    /// original. `layout` is the explicit layout for tests; production
    /// passes `nil` and resolves it from the documents.
    /// The Medusa marker original in `recordingOriginals(to:)`
    /// follows the same rule (recorded only when both sides locate
    /// and differ; first recording wins).
    static func slotOriginals(before: GestaltDocument, after: GestaltDocument,
                              previouslyRecorded: [String: Bool] = [:],
                              using layout: MobileGestaltCacheLayout? = nil) -> [String: Bool] {
        var recorded = previouslyRecorded
        for key in [DeviceCacheOptions.audioIntelligenceKey, DeviceCacheOptions.personalTranslatorKey] {
            guard recorded[key] == nil,
                  let original = DeviceCacheOptions.advAISlotValue(key, in: before, using: layout),
                  let current = DeviceCacheOptions.advAISlotValue(key, in: after, using: layout),
                  original != current else { continue }
            recorded[key] = original
        }
        return recorded
    }

    func originalValue(for key: String) -> Any? {
        if let original = originals[key] { return original.value }
        return document.extra[key]
    }

    func recordingChanges(to edited: GestaltDocument) -> [String: OriginalField] {
        var recorded = originals
        let before = document.extra, after = edited.extra
        for key in Set(before.keys).union(after.keys) where recorded[key] == nil {
            switch (before[key], after[key]) {
            case (nil, nil): continue
            case (let a?, let b?) where GestaltDocument.valuesEqual(a, b): continue
            default: recorded[key] = OriginalField(value: before[key])
            }
        }
        return recorded
    }

    func rebasingPendingEdits(_ pending: GestaltDocument, onto updated: GestaltDocument,
                              excluding keys: Set<String>, preservingCacheData: Bool = true) -> GestaltDocument {
        var result = updated
        if preservingCacheData { result.preservePendingCacheData(pending, comparedTo: document) }
        let before = document.extra, staged = pending.extra
        for key in Set(before.keys).union(staged.keys) where !keys.contains(key) {
            switch (before[key], staged[key]) {
            case (nil, nil): continue
            case (let a?, let b?) where GestaltDocument.valuesEqual(a, b): continue
            default: result.set(staged[key], for: key)
            }
        }
        return result
    }
}
struct OriginalValues {
    var fields: [String: OriginalField] = [:]
    var cachedOptions: CachedOptionsOriginal?
    var wapi: WAPIOriginal?
    // A failed legacy migration must not later use backups created after the
    // failure as evidence of the original values for this layout.
    var unavailableCacheOriginals: [String: Set<String>] = [:]
    /// Original values of the two AdvAI CacheData slots (#178/#266),
    /// keyed by obfuscated key. Present only when a slot value was
    /// recorded as differing from its later state (see
    /// `DocumentSnapshot.recordingOriginals`); an absent entry means
    /// "no original recorded", never a guessed value. Stage 5 (ADR-2-02).
    var advAISlots: [String: Bool] = [:]
    /// Original of the Medusa / iPadOS CacheData device-class
    /// marker, recorded under the same rule as the slots: present
    /// only when a differing marker state was recorded; absent
    /// means "no original recorded", never a guessed value.
    var medusaMarker: MedusaMarkerOriginal? = nil

    /// The two slot keys whose originals may be recorded. Any other
    /// key in a persisted slot-originals dict is corruption, never a
    /// future slot: new slots are added here explicitly, not inferred.
    static let advAISlotKeys: Set<String> = [
        DeviceCacheOptions.audioIntelligenceKey,
        DeviceCacheOptions.personalTranslatorKey,
    ]

    /// Validates a persisted slot-originals dict: every key must be a
    /// known AdvAI slot key and every value a Bool. Throws on anything
    /// else — a corrupt record must fail loudly, never guess.
    static func decodeAdvAISlots(_ raw: Any?) throws -> [String: Bool] {
        guard let raw else { return [:] }
        guard let dict = raw as? [String: Bool] else {
            throw GestaltFailure("Original values could not be read. No system changes were made.")
        }
        guard dict.keys.allSatisfy({ advAISlotKeys.contains($0) }) else {
            throw GestaltFailure("Original values could not be read. No system changes were made.")
        }
        return dict
    }
}

struct BackupRecord: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let date: Date
    let reason: String
    let source: DocumentSource
    let deviceID: String
    let byteCount: Int
    let sha256: String?
    /// Where the stored bytes came from. Never inferred from the reason or
    /// the source alone for newly written records; see `saveBackup`.
    let provenance: BackupProvenance
    let appVersion: String?
    let appBuild: String?
    let systemVersion: String?
    /// Imported cards sort by registration date. File dates are not backup creation dates.
    var originalDate: Date?
    var originalFileSize: Int?
    var isOriginalBackup: Bool {
        source == .device && (reason == "Initial backup" || reason == "Original values snapshot")
    }
    var filename: String { id.uuidString + ".plist" }
    /// User-facing provenance label, e.g. "First-read device state".
    var provenanceLabel: String { provenance.displayLabel }
    var sourceVersionLabel: String? {
        guard let appVersion, !appVersion.isEmpty, let appBuild, !appBuild.isEmpty else { return nil }
        let label = "LilaShift \(appVersion) (\(appBuild))"
        guard let systemVersion, !systemVersion.isEmpty else { return label }
        return "\(label) · \(systemVersion)"
    }

    init(id: UUID, date: Date, reason: String, source: DocumentSource, deviceID: String, byteCount: Int, sha256: String? = nil, provenance: BackupProvenance = .unknown,
         appVersion: String? = nil, appBuild: String? = nil, systemVersion: String? = nil) {
        self.id = id; self.date = date; self.reason = reason; self.source = source
        self.deviceID = deviceID; self.byteCount = byteCount; self.sha256 = sha256
        self.provenance = provenance
        self.appVersion = appVersion; self.appBuild = appBuild; self.systemVersion = systemVersion
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        date = try container.decode(Date.self, forKey: .date)
        reason = try container.decode(String.self, forKey: .reason)
        source = try container.decode(DocumentSource.self, forKey: .source)
        deviceID = try container.decode(String.self, forKey: .deviceID)
        byteCount = try container.decode(Int.self, forKey: .byteCount)
        sha256 = try container.decodeIfPresent(String.self, forKey: .sha256)
        appVersion = try container.decodeIfPresent(String.self, forKey: .appVersion)
        appBuild = try container.decodeIfPresent(String.self, forKey: .appBuild)
        systemVersion = try container.decodeIfPresent(String.self, forKey: .systemVersion)
        originalDate = try container.decodeIfPresent(Date.self, forKey: .originalDate)
        originalFileSize = try container.decodeIfPresent(Int.self, forKey: .originalFileSize)
        // Records written before provenance tracking have no provenance key.
        // Infer only what the reason proves; an initial backup is .unknown,
        // never factory state, because a first read cannot prove the device
        // was unmodified.
        provenance = try container.decodeIfPresent(BackupProvenance.self, forKey: .provenance)
            ?? Self.inferredProvenance(reason: reason, source: source)
    }

    static func inferredProvenance(reason: String, source: DocumentSource) -> BackupProvenance {
        switch reason {
        case "Before applying", "Before restoring": return .preModification
        case "Verified import", "Before editing": return .importedHistory
        case "Manual backup": return source == .local ? .importedHistory : .firstRead
        default: return .unknown
        }
    }
}

actor GestaltFileStore {
    private let deviceURL: URL
    private let backupDirectory: URL
    private let deviceID: String
    private let access: DeviceAccessLease
    private let acquireForWrite: @Sendable () throws -> Int64
    private let writeAcquireIsVerified: Bool
    private let mayWriteDevice: @Sendable () -> Bool
    /// The one device lease an outer `withWriteLease` scope is
    /// holding for the operation in flight, and whether that
    /// lease passed the writability gate. Zero/false outside the
    /// scope: every store operation then takes its own lease,
    /// exactly as before the scope existed.
    private var leaseHoldCount = 0
    private var heldLeaseVerifiedWritable = false
    private let mirrorsSystemVault: Bool
    private let writeData: (@Sendable (Data, URL) throws -> Void)?
    private let expectedDeviceURL: URL?
    private let removeBackupItem: @Sendable (URL) throws -> Void
    private let eventSink: @Sendable (String) -> Void

    init(deviceURL: URL, backupDirectory: URL, deviceID: String,
         acquire: @escaping @Sendable () throws -> Int64,
         release: @escaping @Sendable (Int64) -> Void,
         acquireForWrite: (@Sendable () throws -> Int64)? = nil,
         mayWriteDevice: @escaping @Sendable () -> Bool = { true },
         mirrorsSystemVault: Bool = true,
         writeData: (@Sendable (Data, URL) throws -> Void)? = nil,
         expectedDeviceURL: URL? = nil,
         removeBackupItem: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) },
         eventSink: @escaping @Sendable (String) -> Void = { _ in }) {
        self.deviceURL = deviceURL; self.backupDirectory = backupDirectory; self.deviceID = deviceID
        self.access = DeviceAccessLease(acquire: acquire, release: release)
        self.acquireForWrite = acquireForWrite ?? acquire
        self.writeAcquireIsVerified = acquireForWrite != nil
        self.mayWriteDevice = mayWriteDevice
        self.mirrorsSystemVault = mirrorsSystemVault
        self.writeData = writeData; self.eventSink = eventSink
        self.removeBackupItem = removeBackupItem
        self.expectedDeviceURL = expectedDeviceURL
    }

    /// The live on-device store, wired exactly as GestaltManager
    /// wires its own: the real device path, the shared
    /// `GestaltX/Backups` directory, the persisted installation ID
    /// (read from — or first written to — the same UserDefaults
    /// key the manager uses, so backup records written by one
    /// store are readable by the other), and the
    /// DeviceAccessProvider lease points, including the
    /// writability-verified write acquisition. Tools that have no
    /// manager to borrow a store from (dual-vault audit, the MG
    /// three-source probe, full-backup export) take the store
    /// from here instead of re-deriving the wiring per call site.
    /// Unlike the manager's editing store this one keeps the
    /// default `mirrorsSystemVault: true`: the dual-vault mirror
    /// entry points are gated on it.
    static func live() -> GestaltFileStore {
        let defaults = UserDefaults.standard
        let deviceID = defaults.string(forKey: "GestaltX.installationID") ?? UUID().uuidString
        defaults.set(deviceID, forKey: "GestaltX.installationID")
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GestaltX/Backups", isDirectory: true)
        return GestaltFileStore(
            deviceURL: URL(fileURLWithPath: GestaltKeys.devicePath),
            backupDirectory: directory,
            deviceID: deviceID,
            acquire: { try DeviceAccessProvider.acquireLiveAccess() },
            release: { handle in DeviceAccessProvider.releaseLiveAccess(handle) },
            acquireForWrite: { try DeviceAccessProvider.acquireWritableLiveAccess() },
            mayWriteDevice: { DeviceAccessProvider.liveAccessAvailable },
            expectedDeviceURL: URL(fileURLWithPath: GestaltKeys.devicePath))
    }

    private func withAccess<T>(_ operation: () throws -> T) throws -> T {
        if leaseHoldCount > 0 {
            // A `withWriteLease` scope already holds this
            // operation's one lease; join it instead of taking a
            // second lease whose race landing could differ from
            // the one the write will actually use.
            return try operation()
        }
        do { return try access.withAccess(operation) }
        catch DeviceAccessLease.Failure.denied {
            throw GestaltFailure("MobileGestalt access was denied. Check the OS version and App Group signing.")
        }
        catch { eventSink("Access operation failed: " + error.localizedDescription); throw error }
    }

    /// Holds the store's one device lease across a whole apply
    /// operation — the write-permission verdict, the pre-write
    /// backup, the commit and its readback — instead of acquiring
    /// and releasing a lease per step. The race state a lease
    /// carries is not guaranteed to survive a release: the probe
    /// lease, the backup lease and the write lease used to be
    /// three separate gambles, and the write was the step that
    /// found out its gamble had not landed (at the writer's
    /// open, as EPERM). The lease taken here comes from the
    /// writability-verified acquisition (`acquireForWrite`), so
    /// a granted-but-not-writable handle is retried inside the
    /// acquisition and never reaches the write at all.
    /// Operations that do not opt into this scope keep the
    /// per-call lease behaviour unchanged.
    func withWriteLease<T>(_ operation: () async throws -> T) async throws -> T {
        let handle = try beginWriteLease()
        defer { endWriteLease(handle) }
        return try await operation()
    }

    /// Synchronous twin of `withWriteLease` for the store's sync
    /// entry points — above all `commit`, which is sync and
    /// therefore could not join the async scope (60000009, D-03).
    func withWriteLeaseSync<T>(_ operation: () throws -> T) throws -> T {
        let handle = try beginWriteLease()
        defer { endWriteLease(handle) }
        return try operation()
    }

    /// Enters the one-lease scope. Returns the handle to release,
    /// or nil when an outer scope already holds the lease (the
    /// caller then owns nothing and must not release).
    private func beginWriteLease() throws -> Int64? {
        if leaseHoldCount > 0 { return nil }
        let handle: Int64
        do {
            handle = try acquireForWrite()
        } catch {
            eventSink("Access operation failed: " + error.localizedDescription)
            throw error
        }
        guard handle >= 0 else {
            throw GestaltFailure("MobileGestalt access was denied. Check the OS version and App Group signing.")
        }
        leaseHoldCount = 1
        heldLeaseVerifiedWritable = writeAcquireIsVerified
        return handle
    }

    private func endWriteLease(_ handle: Int64?) {
        guard let handle else { return }
        leaseHoldCount = 0
        heldLeaseVerifiedWritable = false
        access.release(handle)
    }

    private func requireDeviceWritePermission() throws {
        // Under a writability-verified lease the acquisition is
        // the verdict: the very handle this write will use was
        // already proven writable, and re-probing here would take
        // a second lease that could disagree with it.
        if leaseHoldCount > 0 && heldLeaseVerifiedWritable { return }
        guard mayWriteDevice() else { throw GestaltFailure("Device access unavailable") }
    }

    func loadDevice() throws -> DocumentSnapshot {
        try withAccess {
            let data = try Data(contentsOf: deviceURL)
            let writeRequiresReview: Bool
            do {
                try inspectPreviousDeviceWrite(current: data)
                writeRequiresReview = false
            } catch {
                // An unfinished write may block further changes, but a valid
                // plist must remain available for diagnosis and export.
                writeRequiresReview = true
                eventSink("Device write journal requires review")
            }
            eventSink("Read: \(data.count) bytes; validating plist")
            let document = try GestaltDocument(data: data)
            let originals = try loadOriginals(for: document)
            if try !backups().contains(where: { $0.source == .device && $0.deviceID == deviceID }) {
                // Fresh install or reinstall: try to recover the earliest
                // known backup from the system vault before creating a fresh
                // initial backup. The vault is best-effort redundancy,
                // never the only backup; a failed recovery falls through
                // to the existing fresh-backup path below. Recovery requires
                // the vault digest (see recoverFromSystemVault), and the
                // recovered bytes keep the vault's recorded provenance:
                // a first read recovered here is first-read state, not
                // factory state.
                if let recovered = recoverFromSystemVault(live: document) {
                    _ = try saveBackup(recovered.data, source: .device, reason: "Initial backup", provenance: recovered.provenance)
                    if recovered.provenance == .verifiedFactory {
                        eventSink("Factory backup recovered from system vault.")
                    } else {
                        eventSink("System vault backup recovered; it is the earliest known state, not a verified factory backup.")
                    }
                    syncSystemVault(data: recovered.data, live: document, provenance: recovered.provenance)
                } else {
                    var baseline = document
                    for (key, original) in originals.fields { baseline.set(original.value, for: key) }
                    if let audio = originals.cachedOptions, let flags = try? audio.flags(in: baseline) {
                        try baseline.setCacheOptions(flags)
                    }
                    if let wapi = originals.wapi, let value = try? wapi.value(in: baseline) { try baseline.setWAPI(value) }
                    for (key, value) in originals.advAISlots {
                        try? baseline.setAdvAISlot(key, value: value)
                    }
                    if let medusa = originals.medusaMarker {
                        try? baseline.restoreMedusaMarker(medusa)
                    }
                    let hasOriginals = !originals.fields.isEmpty || originals.cachedOptions != nil || originals.wapi != nil
                        || !originals.advAISlots.isEmpty || originals.medusaMarker != nil
                    let initialData = hasOriginals ? try baseline.encoded() : data
                    // A baseline rebuilt from recorded pre-write originals is
                    // pre-modification state; a plain first read is first-read
                    // state. Neither is factory state: this app cannot prove
                    // the device was unmodified before its first read.
                    let initialProvenance: BackupProvenance = hasOriginals ? .preModification : .firstRead
                    try saveBackup(initialData, source: .device, reason: hasOriginals ? "Original values snapshot" : "Initial backup", provenance: initialProvenance)
                    // Mirror the earliest known state with its provenance
                    // recorded in the vault sidecar, so a later reinstall
                    // recovers it as what it is, never as factory state.
                    syncSystemVault(data: initialData, live: document, provenance: initialProvenance)
                }
            }
            return DocumentSnapshot(data: data, document: document, source: .device, name: "MobileGestalt",
                                    originals: originals.fields, cachedOptionsOriginal: originals.cachedOptions, wapiOriginal: originals.wapi,
                                    advAISlotOriginals: originals.advAISlots, medusaMarkerOriginal: originals.medusaMarker,
                                    provenance: .firstRead, writeRequiresReview: writeRequiresReview)
        }
    }

    private var writeJournalURL: URL {
        backupDirectory.appending(path: "DeviceWriteJournal.json")
    }

    private func inspectPreviousDeviceWrite(current: Data) throws {
        guard var journal = try DeviceWriteJournal.load(from: writeJournalURL),
              journal.needsInspection else { return }
        journal.observe(current)
        try journal.save(to: writeJournalURL)
        guard !journal.needsInspection else {
            throw GestaltFailure("Write verification and recovery failed. Keep the backup and recover the device file before trying again.")
        }
        eventSink("Previous write inspected: " + journal.stage.rawValue)
    }

    func loadLocal(data: Data, name: String, provenance: BackupProvenance = .importedHistory) throws -> DocumentSnapshot {
        DocumentSnapshot(data: data, document: try GestaltDocument(data: data), source: .local, name: name, provenance: provenance)
    }

    func backups() throws -> [BackupRecord] {
        guard FileManager.default.fileExists(atPath: backupDirectory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: backupDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .compactMap { url -> BackupRecord? in
                guard let record = try? JSONDecoder().decode(BackupRecord.self, from: Data(contentsOf: url)),
                      UUID(uuidString: url.deletingPathExtension().lastPathComponent) == record.id,
                      FileManager.default.fileExists(atPath: backupDirectory.appendingPathComponent(record.filename).path) else { return nil }
                return record
            }.sorted { $0.date > $1.date }
    }

    private var originalsURL: URL { backupDirectory.appendingPathComponent("OriginalValues.plist") }

    private func identity(of document: GestaltDocument) -> [String: String] {
        var identity: [String: String] = [:]
        for key in ["re6Zb+zwFKJNlkQTUeT+/w", "VasUgeSzVyHdB27g2XpN0g"] {
            if let value = document.extra[key] as? String { identity[key] = value }
        }
        return identity
    }

    private func loadOriginals(for document: GestaltDocument) throws -> OriginalValues {
        guard FileManager.default.fileExists(atPath: originalsURL.path) else {
            let recovered = try recoverOriginals(from: document)
            if !recovered.fields.isEmpty || recovered.cachedOptions != nil || recovered.wapi != nil
                || !recovered.advAISlots.isEmpty || recovered.medusaMarker != nil {
                try saveOriginals(recovered, for: document)
            }
            return recovered
        }
        guard let data = try? Data(contentsOf: originalsURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              plist["version"] as? Int == 1,
              let savedID = plist["deviceID"] as? String,
              let savedIdentity = plist["identity"] as? [String: String],
              let values = plist["values"] as? [String: [String: Any]] else {
            throw GestaltFailure("Original values could not be read. No system changes were made.")
        }
        guard savedID == deviceID, savedIdentity.allSatisfy({ document.extra[$0.key] as? String == $0.value }) else {
            throw GestaltFailure("The original-value record belongs to a different device.")
        }
        var originals: [String: OriginalField] = [:]
        for (key, entry) in values {
            guard let exists = entry["exists"] as? Bool, exists == (entry["value"] != nil) else {
                throw GestaltFailure("Original values could not be read. No system changes were made.")
            }
            originals[key] = OriginalField(value: entry["value"])
        }
        var audio: CachedOptionsOriginal?
        if let entry = plist["faceTimeAudio"] {
            guard let bytes = entry as? Data,
                  let decoded = try? PropertyListDecoder().decode(CachedOptionsOriginal.self, from: bytes) else {
                throw GestaltFailure("Original values could not be read. No system changes were made.")
            }
            audio = decoded
        }
        var wapi: WAPIOriginal?
        if let entry = plist["wapi"] {
            guard let bytes = entry as? Data,
                  let decoded = try? PropertyListDecoder().decode(WAPIOriginal.self, from: bytes) else {
                throw GestaltFailure("Original values could not be read. No system changes were made.")
            }
            wapi = decoded
        }
        var medusa: MedusaMarkerOriginal?
        if let entry = plist["medusaMarker"] {
            guard let bytes = entry as? Data,
                  let decoded = try? PropertyListDecoder().decode(MedusaMarkerOriginal.self, from: bytes) else {
                throw GestaltFailure("Original values could not be read. No system changes were made.")
            }
            medusa = decoded
        }
        // AdvAI slot originals (Stage 5): only the two known slot keys
        // are admitted; anything else is a corrupt record, never a
        // guessed slot.
        let advAISlots = try OriginalValues.decodeAdvAISlots(plist["advAISlots"])
        // Recover absent entries once for legacy journals, then migrate any
        // saved cache values that belong to a different system generation.
        let needsMigration = plist["cacheHistoryRecovered"] as? Bool != true
        if needsMigration && (audio == nil || wapi == nil || medusa == nil) {
            let recovered = try recoverOriginals(from: document)
            audio = audio ?? recovered.cachedOptions
            wapi = wapi ?? recovered.wapi
            medusa = medusa ?? recovered.medusaMarker
        }
        var unavailable: [String: Set<String>] = [:]
        if let stored = plist["unavailableCacheOriginals"] as? [String: Any] {
            for (key, value) in stored {
                // Read the earlier single-UUID representation as a one-item set.
                if let uuid = value as? String { unavailable[key] = [uuid] }
                else if let uuids = value as? [String] { unavailable[key] = Set(uuids) }
                else { throw GestaltFailure("Original values could not be read. No system changes were made.") }
            }
        }
        let currentUUID = document.cacheUUID ?? ""
        let migrateAudio = audio.map { $0.layoutUUID.caseInsensitiveCompare(currentUUID) != .orderedSame } == true && !(unavailable["faceTimeAudio"]?.contains { $0.caseInsensitiveCompare(currentUUID) == .orderedSame } ?? false)
        let migrateWAPI = wapi.map { $0.layoutUUID.caseInsensitiveCompare(currentUUID) != .orderedSame } == true && !(unavailable["wapi"]?.contains { $0.caseInsensitiveCompare(currentUUID) == .orderedSame } ?? false)
        let migrateMedusa = medusa.map { $0.layoutUUID.caseInsensitiveCompare(currentUUID) != .orderedSame } == true && !(unavailable["medusaMarker"]?.contains { $0.caseInsensitiveCompare(currentUUID) == .orderedSame } ?? false)
        if migrateAudio || migrateWAPI || migrateMedusa {
            let baseline = try recoverCacheBaseline(from: document)
            if migrateAudio {
                if let recovered = baseline.cachedOptions { audio = recovered }
                else { unavailable["faceTimeAudio", default: []].insert(currentUUID) }
            }
            if migrateWAPI {
                if let recovered = baseline.wapi { wapi = recovered }
                else { unavailable["wapi", default: []].insert(currentUUID) }
            }
            if migrateMedusa {
                if let recovered = baseline.medusaMarker { medusa = recovered }
                else { unavailable["medusaMarker", default: []].insert(currentUUID) }
            }
            // Preserve the complete legacy record before updating either its
            // cache values or the fact that their original state is unavailable.
            try archiveOriginals(data)
        }
        let state = OriginalValues(fields: originals, cachedOptions: audio, wapi: wapi, unavailableCacheOriginals: unavailable, advAISlots: advAISlots, medusaMarker: medusa)
        if needsMigration || migrateAudio || migrateWAPI || migrateMedusa { try saveOriginals(state, for: document) }
        return state
    }

    private func matchesCacheGeneration(_ document: GestaltDocument, _ current: GestaltDocument) -> Bool {
        for key in ["CacheUUID", "CacheVersion"] {
            switch (document.root[key], current.root[key]) {
            case (nil, nil): continue
            case (let old as String, let live as String)
                where key == "CacheUUID" && old.caseInsensitiveCompare(live) == .orderedSame: continue
            case (let old?, let live?) where GestaltDocument.valuesEqual(old, live): continue
            default: return false
            }
        }
        switch (document.root["CacheData"], current.root["CacheData"]) {
        case (nil, nil): return true
        case (let old as Data, let live as Data): return old.count == live.count
        default: return false
        }
    }

    private func recoverCacheBaseline(from current: GestaltDocument) throws -> OriginalValues {
        // Only pre-modification history counts as evidence of the original
        // values. Records whose provenance is unknown (legacy JSON, or a
        // record constructed without provenance) are admitted only when
        // their reason is a pre-write reason; a record explicitly marked
        // with any other provenance is never treated as original history.
        let records = try backups().filter {
            $0.source == .device && $0.deviceID == deviceID && ["Before applying", "Before restoring"].contains($0.reason)
                && ($0.provenance == .preModification || $0.provenance == .unknown)
        }.sorted { $0.date < $1.date }
        for record in records {
            // If an earlier payload cannot be verified, its layout and baseline
            // are unknown. Do not guess from a later, potentially modified file.
            guard let data = try? backupData(record), let document = try? GestaltDocument(data: data) else { return OriginalValues() }
            guard document.matchesIdentity(current), matchesCacheGeneration(document, current) else { continue }
            let medusa: MedusaMarkerOriginal? = {
                guard let recorded = try? MedusaMarkerOriginal(document: document),
                      let currentValue = current.medusaMarkerValue(),
                      recorded.wasIPad != currentValue else { return nil }
                return recorded
            }()
            return OriginalValues(cachedOptions: try? CachedOptionsOriginal(document: document),
                                  wapi: try? WAPIOriginal(document: document),
                                  advAISlots: DocumentSnapshot.slotOriginals(before: document, after: current),
                                  medusaMarker: medusa)
        }
        return OriginalValues()
    }

    private func archiveOriginals(_ data: Data) throws {
        let url = backupDirectory.appendingPathComponent("OriginalValues-" + backupDigest(data) + ".plist")
        do {
            if !FileManager.default.fileExists(atPath: url.path) { try data.write(to: url, options: .atomic) }
            guard try Data(contentsOf: url) == data else { throw GestaltFailure("Original values could not be saved and verified. No system write was started.") }
        } catch { throw GestaltFailure("Original values could not be saved and verified. No system write was started.") }
    }

    private func recoverOriginals(from current: GestaltDocument) throws -> OriginalValues {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: backupDirectory.path, isDirectory: &isDirectory), isDirectory.boolValue else { return OriginalValues() }
        // Only pre-modification history counts as evidence of the original
        // values. Records whose provenance is unknown (legacy JSON, or a
        // record constructed without provenance) are admitted only when
        // their reason is a pre-write reason; a record explicitly marked
        // with any other provenance is never treated as original history.
        let records = try backups().filter {
            $0.source == .device && $0.deviceID == deviceID && ["Before applying", "Before restoring"].contains($0.reason)
                && ($0.provenance == .preModification || $0.provenance == .unknown)
        }.sorted { $0.date < $1.date }
        var previous: GestaltDocument?
        var originals = OriginalValues()
        for record in records {
            eventSink("Original values: reading backup " + record.id.uuidString)
            let document = try GestaltDocument(data: backupData(record))
            guard document.matchesIdentity(current), matchesCacheGeneration(document, current) else { continue }
            if let previous {
                originals = DocumentSnapshot(data: Data(), document: previous, source: .device, name: "",
                                             originals: originals.fields, cachedOptionsOriginal: originals.cachedOptions, wapiOriginal: originals.wapi,
                                             advAISlotOriginals: originals.advAISlots, medusaMarkerOriginal: originals.medusaMarker)
                    .recordingOriginals(to: document)
            }
            previous = document
        }
        if let previous {
            originals = DocumentSnapshot(data: Data(), document: previous, source: .device, name: "",
                                         originals: originals.fields, cachedOptionsOriginal: originals.cachedOptions, wapiOriginal: originals.wapi,
                                         advAISlotOriginals: originals.advAISlots, medusaMarkerOriginal: originals.medusaMarker)
                .recordingOriginals(to: current)
        }
        if !originals.fields.isEmpty || originals.cachedOptions != nil || originals.wapi != nil
            || !originals.advAISlots.isEmpty || originals.medusaMarker != nil {
            eventSink("Original values: recovered from device backups")
        }
        return originals
    }

    private func saveOriginals(_ originals: OriginalValues, for document: GestaltDocument) throws {
        var plist: [String: Any] = ["version": 1, "cacheHistoryRecovered": true,
                                   "deviceID": deviceID, "identity": identity(of: document),
                                   "values": originals.fields.mapValues(\.plist)]
        do {
            if !originals.unavailableCacheOriginals.isEmpty {
                plist["unavailableCacheOriginals"] = originals.unavailableCacheOriginals.mapValues { $0.sorted() }
            }
            if let audio = originals.cachedOptions { plist["faceTimeAudio"] = try PropertyListEncoder().encode(audio) }
            if let wapi = originals.wapi { plist["wapi"] = try PropertyListEncoder().encode(wapi) }
            if let medusa = originals.medusaMarker { plist["medusaMarker"] = try PropertyListEncoder().encode(medusa) }
            if !originals.advAISlots.isEmpty { plist["advAISlots"] = originals.advAISlots }
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            try data.write(to: originalsURL, options: .atomic)
            guard try Data(contentsOf: originalsURL) == data else {
                throw GestaltFailure("Original values could not be saved and verified. No system write was started.")
            }
            eventSink("Original values: fields and cache flags saved and verified")
        } catch {
            throw GestaltFailure("Original values could not be saved and verified. No system write was started.")
        }
    }

    /// Every backup is a new file (a fresh UUID filename); an existing backup
    /// is never overwritten in place. Callers must pass the provenance of the
    /// bytes being saved: a first read is `.firstRead`, never factory state.
    @discardableResult
    private func saveBackup(_ data: Data, source: DocumentSource, reason: String, provenance: BackupProvenance = .unknown) throws -> BackupRecord {
        _ = try GestaltDocument(data: data)
        try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        let record = BackupRecord(id: UUID(), date: Date(), reason: reason, source: source, deviceID: deviceID,
                                  byteCount: data.count, sha256: backupDigest(data), provenance: provenance,
                                  appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                                  appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
                                  systemVersion: ProcessInfo.processInfo.operatingSystemVersionString)
        let url = backupDirectory.appendingPathComponent(record.filename)
        try data.write(to: url, options: .atomic)
        // A failed backup must stop a write. Verify the backup before creating its metadata.
        guard try Data(contentsOf: url) == data else { throw GestaltFailure("The backup could not be verified. No system write was started.") }
        try JSONEncoder().encode(record).write(to: backupDirectory.appendingPathComponent(record.id.uuidString + ".json"), options: .atomic)
        eventSink("Backup: \(data.count) bytes saved and verified")
        return record
    }

    /// Creates a fresh pre-write backup of the snapshot's current
    /// state (Stage 5, §3.4): the AppCore orchestration entry point
    /// for "never write without a fresh backup first". For a device
    /// snapshot the live bytes are re-read and saved with `reason`
    /// ("Before applying" / "Before restoring") and
    /// `.preModification` provenance; for a locally opened file the
    /// file's own bytes are saved as "Before editing" with
    /// `.importedHistory`, matching what `commit` used to do
    /// internally. The store verifies the backup by read-back before
    /// returning, so a returned record always covers bytes on disk.
    func createPreWriteBackup(_ snapshot: DocumentSnapshot, reason: String) throws -> BackupRecord {
        if snapshot.source == .device {
            return try withAccess { try saveBackup(Data(contentsOf: deviceURL), source: .device, reason: reason, provenance: .preModification) }
        } else {
            return try saveBackup(snapshot.data, source: .local, reason: "Before editing", provenance: .importedHistory)
        }
    }

    func backup(_ snapshot: DocumentSnapshot) throws {
        if snapshot.source == .device {
            // A manual backup re-reads the live device: a read of current
            // state, not factory state.
            _ = try withAccess { try saveBackup(Data(contentsOf: deviceURL), source: .device, reason: "Manual backup", provenance: .firstRead) }
        } else { try saveBackup(snapshot.data, source: .local, reason: "Manual backup", provenance: .importedHistory) }
    }

    func backupData(_ record: BackupRecord) throws -> Data {
        let data = try Data(contentsOf: backupDirectory.appendingPathComponent(record.filename))
        // Older metadata has no digest, but its recorded size is still checked.
        // New backups also detect replacement by another same-size valid plist.
        guard data.count == record.byteCount,
              record.sha256.map({ $0 == backupDigest(data) }) ?? true else {
            throw GestaltFailure("The backup could not be verified. No system write was started.")
        }
        _ = try GestaltDocument(data: data)
        return data
    }

    // MARK: Cloud backup library transfer (6.4)

    /// Every file that makes up the sandbox backup library, for the
    /// cloud-backup payload: each record's payload (digest-verified
    /// through `backupData`, never raw file bytes) plus its JSON
    /// sidecar, and the OriginalValues.plist snapshot when present.
    /// Filenames are the on-disk names inside the backup directory.
    func cloudBackupLibraryFiles() throws -> [(filename: String, data: Data)] {
        var files: [(filename: String, data: Data)] = []
        for record in try backups() {
            let payload = try backupData(record)
            let sidecarURL = backupDirectory.appendingPathComponent(record.id.uuidString + ".json")
            let sidecar = try LocalPlistWorkspace.readAppBackupFile(sidecarURL)
            files.append((record.filename, payload))
            files.append((record.id.uuidString + ".json", sidecar))
        }
        if FileManager.default.fileExists(atPath: originalsURL.path) {
            // An unreadable snapshot is not a complete backup.
            let originals = try LocalPlistWorkspace.readAppBackupFile(originalsURL)
            files.append(("OriginalValues.plist", originals))
        }
        return files
    }

    /// Installs cloud-restored library files. Gestalt records are
    /// installed only as verified pairs (sidecar decodes, payload
    /// parses, byte count and recorded digest match) and never
    /// overwrite an existing record. OriginalValues.plist is
    /// installed only when this install has none and the snapshot
    /// belongs to this store's device ID — a foreign or stale
    /// originals file is skipped, never forced in (the records
    /// above let `recoverOriginals` rebuild originals instead).
    /// Returns the filenames installed and skipped.
    func installCloudBackupLibraryFiles(
        _ files: [(filename: String, data: Data)]
    ) throws -> (installed: [String], skipped: [String]) {
        var writes: [(destination: URL, contents: Data)] = []
        var skipped: [String] = []
        var sidecars: [UUID: (record: BackupRecord, data: Data)] = [:]
        var payloads: [UUID: Data] = [:]
        var originals: Data?
        for file in files {
            if file.filename == "OriginalValues.plist" {
                originals = file.data
            } else if file.filename.hasSuffix(".json"),
                      let record = try? JSONDecoder().decode(BackupRecord.self, from: file.data),
                      file.filename == record.id.uuidString + ".json" {
                sidecars[record.id] = (record, file.data)
            } else if file.filename.hasSuffix(".plist"),
                      let id = UUID(uuidString: (file.filename as NSString).deletingPathExtension) {
                payloads[id] = file.data
            } else {
                skipped.append(file.filename)
            }
        }
        try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        for (id, entry) in sidecars {
            let record = entry.record
            guard let payload = payloads[id],
                  payload.count == record.byteCount,
                  record.sha256.map({ $0 == backupDigest(payload) }) ?? true,
                  (try? GestaltDocument(data: payload)) != nil else {
                skipped.append(record.filename)
                skipped.append(id.uuidString + ".json")
                continue
            }
            let payloadURL = backupDirectory.appendingPathComponent(record.filename)
            let sidecarURL = backupDirectory.appendingPathComponent(id.uuidString + ".json")
            if FileManager.default.fileExists(atPath: payloadURL.path)
                || FileManager.default.fileExists(atPath: sidecarURL.path) {
                skipped.append(record.filename)
                skipped.append(id.uuidString + ".json")
                continue
            }
            writes.append((payloadURL, payload))
            writes.append((sidecarURL, entry.data))
        }
        for id in payloads.keys where sidecars[id] == nil {
            skipped.append(id.uuidString + ".plist")
        }
        if let originals {
            let plist = try? PropertyListSerialization.propertyList(from: originals, options: [], format: nil) as? [String: Any]
            if FileManager.default.fileExists(atPath: originalsURL.path) {
                skipped.append("OriginalValues.plist")
            } else if let plist, plist["version"] as? Int == 1,
                      plist["deviceID"] as? String == deviceID {
                writes.append((originalsURL, originals))
            } else {
                skipped.append("OriginalValues.plist")
            }
        }
        try Self.publishCloudLibraryFiles(writes)
        return (writes.map { $0.destination.lastPathComponent }, skipped)
    }

    /// Stage beside each destination. Verify before and after the move;
    /// never replace an existing backup or count half a restored pair.
    /// All destinations above are derived from UUIDs or our own fixed name.
    static func publishCloudLibraryFiles(_ writes: [(destination: URL, contents: Data)]) throws {
        let fm = FileManager.default
        var staged: [URL] = []
        var added: [URL] = []
        defer { for file in staged { try? fm.removeItem(at: file) } }
        do {
            for (destination, contents) in writes {
                try Task.checkCancellation()
                let temp = destination.deletingLastPathComponent()
                    .appendingPathComponent(".cloud-" + UUID().uuidString + ".tmp")
                try contents.write(to: temp, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                staged.append(temp)
                guard try Data(contentsOf: temp, options: .uncached) == contents else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            for (temp, item) in zip(staged, writes) {
                try Task.checkCancellation()
                // moveItem fails if a record has appeared since preflight.
                try fm.moveItem(at: temp, to: item.destination)
                added.append(item.destination)
                guard try Data(contentsOf: item.destination, options: .uncached) == item.contents else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
        } catch {
            // Only unwind new files installed during THIS operation.
            var cleanupFailed = false
            for file in added.reversed() {
                do { try fm.removeItem(at: file) } catch { cleanupFailed = true }
            }
            if cleanupFailed { throw CocoaError(.fileWriteUnknown) }
            throw error
        }
    }

    /// Reads an app-owned backup for an offline restore. This path
    /// never acquires device access or resolves a caller-supplied target.
    func readBackupForSandboxRestore(_ record: BackupRecord) throws -> Data {
        guard (1...LocalPlistWorkspace.maxBytes).contains(record.byteCount) else {
            throw LocalPlistWorkspace.Failure.tooLarge
        }
        let url = backupDirectory.appendingPathComponent(record.filename, isDirectory: false)
        return try LocalPlistWorkspace.readAppBackupFile(url)
    }

    func shouldSealBackupExport(_ record: BackupRecord) -> Bool {
        // A digest proves integrity, not origin. Both must be established;
        // no legacy, foreign or workspace copy can gain a new device proof.
        record.canVerifyOrigin(installation: deviceID) && record.sha256 != nil
    }

    func backupExportData(_ record: BackupRecord, sealingWith seal: @Sendable (Data) throws -> Data) throws -> Data {
        let data = try backupData(record)
        guard shouldSealBackupExport(record) else { return data }
        if record.isImportedCard {
            // An old preview must not outlive a changed/deleted index.
            let index = backupDirectory.appendingPathComponent(record.id.uuidString + ".json")
            guard try JSONDecoder().decode(BackupRecord.self, from: LocalPlistWorkspace.readAppBackupFile(index)) == record
            else { throw GestaltFailure("The backup could not be verified. No system changes were made.") }
        }
        return try seal(data)
    }

    private func backupDigest(_ data: Data) -> String {
        Self.sha256Hex(of: data)
    }

    static func sha256Hex(of data: Data) -> String {
        // The single implementation lives in BackupEngine (Stage 5,
        // ADR-2-08); this is only a delegate so older call sites
        // keep compiling.
        BackupEngine.sha256Hex(of: data)
    }

    /// The system vault lives next to the live plist in the shared
    /// `mobilegestaltcache` Caches directory, so it survives app
    /// uninstall/reinstall and certificate expiry. The filename is
    /// GestaltX-attributable to avoid collisions with other tools.
    private var systemVaultPlistURL: URL {
        deviceURL.deletingLastPathComponent().appendingPathComponent(".gestaltx_factory_vault.plist")
    }
    private var systemVaultSHA256URL: URL {
        systemVaultPlistURL.appendingPathExtension("sha256")
    }

    /// Pure 4-check gate for vault recovery: ProductType, CacheVersion,
    /// CacheUUID (case-insensitive) and CacheData length must all match
    /// the live document, and CacheData must be non-empty. Any mismatch
    /// refuses the vault rather than "helpfully" restoring a stale build
    /// (for example after a system update changed the cache generation).
    static func vaultMatchesLive(vaultData: Data, live: GestaltDocument) -> Bool {
        guard let vault = try? GestaltDocument(data: vaultData),
              let vaultCache = vault.root["CacheData"] as? Data,
              let liveCache = live.root["CacheData"] as? Data,
              !vaultCache.isEmpty, vaultCache.count == liveCache.count,
              let vaultUUID = vault.root["CacheUUID"] as? String,
              let liveUUID = live.root["CacheUUID"] as? String,
              vaultUUID.caseInsensitiveCompare(liveUUID) == .orderedSame else { return false }
        switch (vault.root["CacheVersion"], live.root["CacheVersion"]) {
        case (nil, nil): break
        case (let saved?, let current?) where GestaltDocument.valuesEqual(saved, current): break
        default: return false
        }
        return vault.extra[GestaltKeys.productType] as? String == live.extra[GestaltKeys.productType] as? String
    }

    /// Provenance sidecar for the vault: the `BackupProvenance` raw value of
    /// the vault bytes (for example "firstRead" or "verifiedFactory").
    /// Vaults written before provenance tracking have no sidecar and read
    /// back as `.unknown` — never assumed to be factory state.
    private var systemVaultProvenanceURL: URL {
        systemVaultPlistURL.appendingPathExtension("provenance")
    }

    private func readVaultProvenance() -> BackupProvenance {
        guard let text = try? String(contentsOf: systemVaultProvenanceURL, encoding: .utf8) else { return .unknown }
        return BackupProvenance(rawValue: text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .unknown
    }

    private func excludeFromBackup(_ url: URL) {
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
    }

    /// Mirrors the earliest known backup into the system vault with a
    /// SHA-256 sidecar and a provenance sidecar. Best-effort: failures are
    /// logged, never fatal.
    ///
    /// No-overwrite rule: a vault whose digest verifies is an earlier valid
    /// backup and is never silently replaced — not by a newer state, not by
    /// lower-provenance state, and not when it no longer matches the live
    /// cache generation (stale is not invalid; the factory copy for an older
    /// generation must survive a system update). Only a missing, unreadable
    /// or corrupt-digest vault may be replaced, and only by data that passes
    /// the 4-check gate. The "Factory backup saved" log is emitted only for
    /// `.verifiedFactory` data; first-read data is logged as what it is.
    private func syncSystemVault(data: Data, live: GestaltDocument, provenance: BackupProvenance) {
        guard mirrorsSystemVault, mayWriteDevice() else { return }
        do {
            if let existing = try? Data(contentsOf: systemVaultPlistURL),
               let digest = try? String(contentsOf: systemVaultSHA256URL, encoding: .utf8),
               digest.trimmingCharacters(in: .whitespacesAndNewlines) == Self.sha256Hex(of: existing) {
                excludeFromBackup(systemVaultPlistURL)
                excludeFromBackup(systemVaultSHA256URL)
                excludeFromBackup(systemVaultProvenanceURL)
                eventSink("System vault backup kept: an earlier valid backup already exists.")
                return
            }
            guard Self.vaultMatchesLive(vaultData: data, live: live) else {
                eventSink("System vault backup skipped: the state does not match the live device.")
                return
            }
            do {
                try data.write(to: systemVaultPlistURL, options: .atomic)
            } catch {
                // Atomic rename needs directory-create access; a direct
                // write keeps the same inode-creation semantics as the
                // vault file is new. The readback below still verifies it.
                try data.write(to: systemVaultPlistURL)
            }
            try Self.sha256Hex(of: data).write(to: systemVaultSHA256URL, atomically: true, encoding: .utf8)
            try provenance.rawValue.write(to: systemVaultProvenanceURL, atomically: true, encoding: .utf8)
            guard try Data(contentsOf: systemVaultPlistURL) == data,
                  (try? String(contentsOf: systemVaultSHA256URL, encoding: .utf8))?
                    .trimmingCharacters(in: .whitespacesAndNewlines) == Self.sha256Hex(of: data) else {
                throw GestaltFailure("The backup could not be verified. No system write was started.")
            }
            if (try? String(contentsOf: systemVaultProvenanceURL, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) != provenance.rawValue {
                eventSink("System vault provenance could not be verified.")
            }
            excludeFromBackup(systemVaultPlistURL)
            excludeFromBackup(systemVaultSHA256URL)
            excludeFromBackup(systemVaultProvenanceURL)
            eventSink(provenance == .verifiedFactory
                      ? "Factory backup saved to system vault."
                      : "System vault backup saved (\(provenance.rawValue)).")
        } catch {
            eventSink("System vault backup skipped: " + error.localizedDescription)
        }
    }

    /// Attempts vault recovery for a fresh install/reinstall (no local
    /// device backup for this installation). Returns the vault bytes and
    /// their recorded provenance only when the digest file exists and
    /// verifies and all four checks pass against the live document. A
    /// missing or mismatched digest refuses recovery: a fresh first-read
    /// backup is made instead. A legacy vault without a provenance sidecar
    /// recovers as `.unknown`, never as factory state.
    private func recoverFromSystemVault(live: GestaltDocument) -> (data: Data, provenance: BackupProvenance)? {
        guard let vault = try? Data(contentsOf: systemVaultPlistURL),
              let digest = try? String(contentsOf: systemVaultSHA256URL, encoding: .utf8),
              digest.trimmingCharacters(in: .whitespacesAndNewlines) == Self.sha256Hex(of: vault),
              Self.vaultMatchesLive(vaultData: vault, live: live) else { return nil }
        return (vault, readVaultProvenance())
    }

    struct VaultInspection: Sendable {
        enum State: Equatable, Sendable {
            case missing, unreadable, noDigest, invalid, verified
        }
        let state: State
        var provenance: BackupProvenance = .unknown
        var bytes: Data? = nil
    }

    /// Read-only. Do not call loadDevice() here: it can generate first-read
    /// backups, even though the caller only asked for an inspection.
    func systemVaultStatus() -> VaultInspection {
        let files = FileManager.default
        do {
            _ = try files.attributesOfItem(atPath: systemVaultPlistURL.path)
        } catch {
            let ns = error as NSError
            let missing = ns.domain == NSCocoaErrorDomain &&
                (ns.code == NSFileNoSuchFileError || ns.code == NSFileReadNoSuchFileError)
            return VaultInspection(state: missing ? .missing : .unreadable)
        }
        guard let data = try? LocalPlistWorkspace.readAppBackupFile(systemVaultPlistURL) else {
            return VaultInspection(state: .unreadable)
        }
        guard let sidecar = try? LocalPlistWorkspace.readAppBackupFile(systemVaultSHA256URL, limit: 256),
              let digest = String(data: sidecar, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return VaultInspection(state: .noDigest) }
        guard digest == Self.sha256Hex(of: data), (try? GestaltDocument(data: data)) != nil else {
            return VaultInspection(state: .invalid)
        }
        return VaultInspection(state: .verified, provenance: readVaultProvenance(), bytes: data)
    }

    /// A mirror must come from this installation's original device backup,
    /// never from an import, a newer manual copy or an unverified file.
    static func vaultSource(in records: [BackupRecord], installation: String) -> BackupRecord? {
        records.filter { $0.isOriginalBackup && $0.canVerifyOrigin(installation: installation) }
            .min { $0.date < $1.date }
    }

    func verifiedVaultSource(_ source: BackupRecord) throws -> Data {
        guard source.isOriginalBackup, source.canVerifyOrigin(installation: deviceID),
              let digest = source.sha256 else { throw CocoaError(.fileReadCorruptFile) }
        let data = try readBackupForSandboxRestore(source)
        guard data.count == source.byteCount, Self.sha256Hex(of: data) == digest,
              (try? GestaltDocument(data: data)) != nil else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    /// Explicit action only. Preserve existing, unreadable and damaged copies
    /// for review, even if a local candidate is available.
    @discardableResult
    func ensureSystemVaultMirror() -> VaultInspection {
        let before = systemVaultStatus()
        guard before.state == .missing, mirrorsSystemVault, !Task.isCancelled,
              let records = try? backups(),
              let earliest = Self.vaultSource(in: records, installation: deviceID),
              let data = try? verifiedVaultSource(earliest),
              let live = try? loadDevice(), !live.writeRequiresReview,
              !Task.isCancelled, systemVaultStatus().state == .missing else { return before }
        syncSystemVault(data: data, live: live.document, provenance: earliest.provenance)
        return systemVaultStatus()
    }

    func deleteBackup(_ record: BackupRecord) throws {
        // Keep the listing metadata until the payload is gone. If removal is
        // denied, the complete backup must remain visible and recoverable.
        do { try removeBackupItem(backupDirectory.appendingPathComponent(record.filename)) }
        catch let error as CocoaError where error.code == .fileNoSuchFile {
            // A previous attempt may have removed the payload but failed to
            // remove metadata. Only this exact absence permits cleanup to resume.
        }
        try removeBackupItem(backupDirectory.appendingPathComponent(record.id.uuidString + ".json"))
    }

    /// Validates that a document may be restored over the live cache:
    /// same CacheUUID, same CacheData size, same CacheVersion, and —
    /// unless `excludingHardwareIdentity` is set — the same product
    /// type. The product-type check keeps a backup from another device
    /// out of a whole-document restore. The Face ID recovery passes
    /// `excludingHardwareIdentity: true`: the live product type is
    /// the spoofed value being repaired, so it is expected to differ
    /// from the backup's real one — and same-device is already proven
    /// there by the kernel physical product/board, the CPU, the
    /// device-identity keys and the shared CacheData.
    static func validateRestoreLayout(_ document: GestaltDocument, against current: GestaltDocument,
                                       excludingHardwareIdentity: Bool = false) throws {
        let failure = GestaltFailure("This plist uses a different system cache layout and cannot be restored.")
        guard let uuid = document.cacheUUID, !uuid.isEmpty,
              current.matchesCacheUUID(uuid),
              let data = document.root["CacheData"] as? Data,
              let currentData = current.root["CacheData"] as? Data, data.count == currentData.count else {
            throw failure
        }
        switch (document.root["CacheVersion"], current.root["CacheVersion"]) {
        case (nil, nil): break
        case (let saved?, let live?) where GestaltDocument.valuesEqual(saved, live): break
        default: throw failure
        }
        // The factory baseline must belong to this exact hardware model:
        // a backup from another device must never be restored here.
        // Enforced whenever the live document carries a product type.
        if !excludingHardwareIdentity,
           let liveProduct = current.extra[GestaltKeys.productType] as? String,
           document.extra[GestaltKeys.productType] as? String != liveProduct {
            throw failure
        }
    }

    func restoreVerifiedImport(_ imported: DocumentSnapshot, expected: DocumentSnapshot) throws -> DocumentSnapshot {
        guard imported.source == .local, imported.ownershipVerified, expected.source == .device else {
            throw GestaltFailure("This plist's device proof could not be verified on this device.")
        }
        try Self.validateRestoreLayout(imported.document, against: expected.document)
        if imported.document.matches(expected.document) {
            return try withAccess {
                _ = try currentData(matching: expected)
                eventSink("Restore: the device already matches this plist")
                return expected
            }
        }
        let record = try saveBackup(imported.data, source: .device, reason: "Verified import", provenance: .importedHistory)
        return try commit(imported.document, expected: expected, restoring: record)
    }

    /// Restores only the four hardware-identity fields (product type,
    /// hardware board, CPU, model number) from a verified same-device
    /// backup, keeping every other change — AI, Siri, region and all
    /// unrelated settings. This is the Face ID recovery: enabling AI
    /// by spoofing the hardware identity can break Face ID, and this
    /// puts the real hardware back without losing the unlock.
    /// Ported from upstream GestaltX #128/#146 (huamidev/GestaltX),
    /// with the model table extended to iPhone 16/17/Air (see
    /// `deviceCPU(for:)`).
    ///
    /// The restore is refused unless every check holds: the backup is
    /// a device backup of this device with a recorded digest; the live
    /// document is a device document; the backup's product type and
    /// board match the kernel's physical hardware; its CPU matches the
    /// expected chip for that product type; all four identity fields
    /// are present; the backup and the live document agree on the
    /// device-identity keys (serial / chip); and both share the same
    /// CacheData / CacheUUID / cache version. Unknown models are
    /// rejected rather than guessed.
    func restoreHardwareIdentity(from record: BackupRecord, expected: DocumentSnapshot,
                                 physicalProduct: String, physicalBoard: String) throws -> DocumentSnapshot {
        guard record.source == .device, record.deviceID == deviceID, record.sha256 != nil else {
            throw GestaltFailure("A verified original hardware backup matching this device and cache is required.")
        }
        let original = try GestaltDocument(data: backupData(record))
        return try restoreHardwareIdentity(from: original, expected: expected,
                                          physicalProduct: physicalProduct, physicalBoard: physicalBoard)
    }

    func restoreHardwareIdentity(from imported: DocumentSnapshot, expected: DocumentSnapshot,
                                 physicalProduct: String, physicalBoard: String) throws -> DocumentSnapshot {
        guard imported.source == .local, imported.ownershipVerified else {
            throw GestaltFailure("This plist's device proof could not be verified on this device.")
        }
        return try restoreHardwareIdentity(from: imported.document, expected: expected,
                                          physicalProduct: physicalProduct, physicalBoard: physicalBoard)
    }

    private func restoreHardwareIdentity(from original: GestaltDocument, expected: DocumentSnapshot,
                                         physicalProduct: String, physicalBoard: String) throws -> DocumentSnapshot {
        // Kernel identity and an ownership-verified backup are
        // independent of the spoofed cache. The device-identity check
        // excludes the hardware fields themselves — those are the
        // fields being restored, so they are expected to differ.
        guard expected.source == .device, !physicalProduct.isEmpty, !physicalBoard.isEmpty,
              original.extra[GestaltKeys.productType] as? String == physicalProduct,
              (original.extra[GestaltKeys.hardwareModel] as? String)?.lowercased() == physicalBoard.lowercased(),
              let cpu = Self.deviceCPU(for: physicalProduct),
              original.extra[GestaltKeys.cpu] as? String == cpu,
              GestaltKeys.hardwareIdentity.allSatisfy({ (original.extra[$0] as? String)?.isEmpty == false }),
              original.preservesDeviceIdentity(of: expected.document, excludingHardwareIdentity: true),
              let originalCache = original.root["CacheData"] as? Data,
              originalCache == expected.document.root["CacheData"] as? Data else {
            throw GestaltFailure("A verified original hardware backup matching this device and cache is required.")
        }
        try Self.validateRestoreLayout(original, against: expected.document, excludingHardwareIdentity: true)
        var edited = expected.document
        for key in GestaltKeys.hardwareIdentity { edited.set(original.extra[key], for: key) }
        if edited.matches(expected.document) {
            return try withAccess {
                _ = try currentData(matching: expected)
                eventSink("Hardware restore: original hardware identity already matches")
                return expected
            }
        }
        eventSink("Hardware restore: preserving AI, Siri, region and unrelated settings")
        return try commit(edited, expected: expected, recordingRestoredHardware: true)
    }

    /// Expected CPU (chip) for a product type. Internal (not private)
    /// so the table is directly verifiable by `FaceIDRecoveryTests`:
    /// every entry and every rejection is a test case. Upstream
    /// GestaltX #128 covers iPhone 11 through iPhone 15/15 Plus,
    /// cross-checked with libirecovery; the table is extended here so
    /// the recovery works on the user's iPhone Air (iPhone18,4,
    /// A19 = t8150):
    /// - A17 Pro t8130 (iPhone16,1/16,2; Apple Wiki, CPID T8130)
    /// - A18 / A18 Pro t8140 Tahiti (iPhone17,1–17,5; MacRumors iOS 18
    ///   code lists the whole iPhone 16 range as t8140)
    /// - A19 / A19 Pro t8150 Tilos/Thera (iPhone18,1–18,5; AppleInsider
    ///   leak, CPID T8150; The Apple Wiki lists the base A19 as T8150)
    /// iPhone 19,x (A20 Pro) is deliberately absent: its CPID is not
    /// verifiable from any public source (only the Borneo codenames),
    /// so those models are rejected rather than guessed. Unknown
    /// products return nil (fail closed).
    static func deviceCPU(for product: String) -> String? {
        switch product {
        case "iPhone12,1", "iPhone12,3", "iPhone12,5", "iPhone12,8": "t8030"
        case "iPhone13,1", "iPhone13,2", "iPhone13,3", "iPhone13,4": "t8101"
        case "iPhone14,2", "iPhone14,3", "iPhone14,4", "iPhone14,5",
             "iPhone14,6", "iPhone14,7", "iPhone14,8": "t8110"
        case "iPhone15,2", "iPhone15,3", "iPhone15,4", "iPhone15,5": "t8120"
        case "iPhone16,1", "iPhone16,2": "t8130"
        case "iPhone17,1", "iPhone17,2", "iPhone17,3", "iPhone17,4",
             "iPhone17,5": "t8140"
        case "iPhone18,1", "iPhone18,2", "iPhone18,3", "iPhone18,4",
             "iPhone18,5": "t8150"
        default: nil
        }
    }

    /// Clears and rebuilds the MobileGestalt cache to a clean factory
    /// baseline. The mechanism is Erosion-CN's "清除并重建缓存"
    /// (Kianuni, https://github.com/Kianuni/Erosion-CN, GPL-3.0),
    /// reimplemented for LilaShift's backup model and credited in the
    /// UI and docs: the current device file is backed up first
    /// ("Before cache rebuild"), then the live cache file is deleted
    /// so iOS regenerates it from the hardware on the next restart.
    /// Only a live device document may be rebuilt, and only when the
    /// file on disk still matches the loaded document. The caller
    /// clears the loaded document afterwards: the file does not exist
    /// again until the restart, so the user re-reads after restarting.
    func rebuildCache(expected: DocumentSnapshot) throws -> BackupRecord {
        guard expected.source == .device else {
            throw GestaltFailure("Only a live device cache can be rebuilt. Read the device first.")
        }
        return try withAccess {
            try requireDeviceWritePermission()
            let current = try Data(contentsOf: deviceURL)
            try inspectPreviousDeviceWrite(current: current)
            guard current == expected.data else {
                throw GestaltFailure("MobileGestalt changed since it was loaded. Refresh before applying your edits.")
            }
            let record = try saveBackup(current, source: .device, reason: "Before cache rebuild", provenance: .preModification)
            try FileManager.default.removeItem(at: deviceURL)
            eventSink("Cache rebuild: live cache deleted; iOS regenerates it on restart")
            return record
        }
    }

    private func currentData(matching expected: DocumentSnapshot) throws -> Data {
        let current = try Data(contentsOf: deviceURL)
        guard current == expected.data else { throw GestaltFailure("MobileGestalt changed since it was loaded. Refresh before applying your edits.") }
        return current
    }

    /// Commits `edited` over `expected`. `recordingRestoredHardware`
    /// is set only by the Face ID recovery
    /// (`restoreHardwareIdentity`): the four hardware-identity fields
    /// are restored from a verified same-device backup, so the commit
    /// guard must not reject them — and the recorded originals must
    /// be rewritten to the verified real hardware, so a future
    /// Revert does not restore a spoofed value. `identityTransaction`
    /// is the opposite direction's narrow exception: a reviewed
    /// experiment (legacy-device AI) changing declared
    /// hardware-identity fields to declared values, checked by both
    /// guards instead of rejected by them.
    /// The identity verdict a commit runs before any sandbox
    /// access: the plain guard normally, the hardware-restore
    /// exclusion for the Face ID recovery, and the declared-fields
    /// check when a reviewed identity transaction is presented. A
    /// transaction that declares anything outside the four
    /// hardware-identity fields is refused outright.
    private static func identityPreservedForCommit(expected: GestaltDocument, edited: GestaltDocument,
                                                   recordingRestoredHardware: Bool,
                                                   identityTransaction: IdentityWriteTransaction?) -> Bool {
        if let identityTransaction {
            guard identityTransaction.declaresOnlyHardwareIdentity else { return false }
            return edited.preservesDeviceIdentity(of: expected, transaction: identityTransaction)
        }
        return edited.preservesDeviceIdentity(of: expected, excludingHardwareIdentity: recordingRestoredHardware)
    }

    func commit(_ edited: GestaltDocument, expected: DocumentSnapshot, restoring record: BackupRecord? = nil,
                originallyAbsentKeys: Set<String> = [], recordingRestoredHardware: Bool = false,
                preWriteBackup: BackupRecord? = nil,
                identityTransaction: IdentityWriteTransaction? = nil) throws -> DocumentSnapshot {
        // 60000009 (D-03): a device commit must run under the
        // store's ONE writability-verified lease. Before this,
        // `commit` only joined the lease when a caller happened to
        // wrap it in `withWriteLease`; unwrapped, its write gate
        // degraded to the cached `mayWriteDevice` probe and the
        // write itself took a second, unverified lease — probe
        // lease and write lease could land on different race
        // outcomes, which is the shape of the 60000002/60000004
        // field failure ("acquisition reported success, write open
        // refused with errno=1 EPERM"). Local-file commits take
        // no device lease, as before.
        // The identity preflight is a pure in-memory comparison
        // and runs BEFORE the lease is taken: a rejected identity
        // edit must precede any sandbox access (the guard inside
        // commitImpl stays as the second line of defence).
        guard expected.source != .device || Self.identityPreservedForCommit(expected: expected.document, edited: edited,
                                                                            recordingRestoredHardware: recordingRestoredHardware,
                                                                            identityTransaction: identityTransaction) else {
            throw GestaltFailure("Device identity fields cannot be changed in the system plist. Open a local file to edit these fields.")
        }
        if expected.source == .device && leaseHoldCount == 0 {
            return try withWriteLeaseSync {
                try commitImpl(edited, expected: expected, restoring: record,
                               originallyAbsentKeys: originallyAbsentKeys,
                               recordingRestoredHardware: recordingRestoredHardware,
                               preWriteBackup: preWriteBackup,
                               identityTransaction: identityTransaction)
            }
        }
        return try commitImpl(edited, expected: expected, restoring: record,
                              originallyAbsentKeys: originallyAbsentKeys,
                              recordingRestoredHardware: recordingRestoredHardware,
                              preWriteBackup: preWriteBackup,
                              identityTransaction: identityTransaction)
    }

    private func commitImpl(_ edited: GestaltDocument, expected: DocumentSnapshot, restoring record: BackupRecord? = nil,
                originallyAbsentKeys: Set<String> = [], recordingRestoredHardware: Bool = false,
                preWriteBackup: BackupRecord? = nil,
                identityTransaction: IdentityWriteTransaction? = nil) throws -> DocumentSnapshot {
        guard expected.source != .device || Self.identityPreservedForCommit(expected: expected.document, edited: edited,
                                                                            recordingRestoredHardware: recordingRestoredHardware,
                                                                            identityTransaction: identityTransaction) else {
            throw GestaltFailure("Device identity fields cannot be changed in the system plist. Open a local file to edit these fields.")
        }
        if record == nil && !recordingRestoredHardware {
            try DeviceCacheOptions.validateEdit(from: expected.document, to: edited)
            // Line I1 / T-06: boot-safety classification gate —
            // a boot capability may only be newly enabled on a
            // verified machine (or by a reviewed catalog preset);
            // turning one off is always allowed. Local files are
            // exempt, like the allowlist gate below.
            if expected.source == .device {
                try GestaltBootSafetyPolicy.validateCommit(
                    from: expected.document, to: edited)
            }
            // §3.4 allowlist gate: the apply path may only change
            // keys a feature stages (SecurityEngine). The Face ID
            // hardware-identity restore path skips this gate: its
            // keys are deliberately not allowlisted (see the doc
            // comment on this function). Local files skip it too:
            // the identity check above already exempts local sources
            // ("Open a local file to edit these fields"), and a local
            // file can never reach the device without passing this
            // gate on the device path — so gating local edits only
            // blocks legitimate local editing. A reviewed identity
            // transaction (the legacy-device AI experiment) goes
            // through this gate like any other apply: the gate
            // widens by exactly the transaction's declared fields
            // and verifies each one lands on its declared value.
            if expected.source == .device {
                try SecurityEngine.authorizeWrite(from: expected.document, to: edited,
                                                  identityTransaction: identityTransaction)
            }
        }
        guard originallyAbsentKeys.allSatisfy({ edited.extra[$0] == nil }) else {
            throw GestaltFailure("The selected added fields must be removed before applying.")
        }
        let output = try edited.encoded()
        guard expected.source == .device else {
            // The pre-edit state of a locally opened file is imported
            // history, even when the file was previously verified.
            if let preWriteBackup {
                // AppCore already created the pre-write backup; verify
                // it covers the pre-write bytes instead of writing a
                // second one.
                try SecurityEngine.requirePreWriteBackup(preWriteBackup, covering: expected.data)
            } else {
                try saveBackup(expected.data, source: .local, reason: "Before editing", provenance: .importedHistory)
            }
            var originals = expected.recordingOriginals(to: edited)
            for key in originallyAbsentKeys { originals.fields[key] = OriginalField(value: nil) }
            // A backup replaces the imported payload. Its ownership has not been
            // verified merely because the previously open document was verified.
            let ownershipVerified = record == nil && expected.ownershipVerified
            return DocumentSnapshot(data: output, document: edited, source: .local, name: expected.name,
                                    originals: originals.fields, cachedOptionsOriginal: originals.cachedOptions, wapiOriginal: originals.wapi,
                                    advAISlotOriginals: originals.advAISlots, medusaMarkerOriginal: originals.medusaMarker,
                                    ownershipVerified: ownershipVerified,
                                    provenance: expected.provenance)
        }
        if let record {
            if record.source == .local {
                // An import must still be the *exact* verified, on-disk library card.
                // Never relabel it as a device baseline or create a second restore card.
                guard record.isVerifiedImport, record.canVerifyOrigin(installation: deviceID),
                      preWriteBackup != nil, try backups().contains(record),
                      try GestaltDocument(data: backupData(record)).matches(edited) else {
                    throw GestaltFailure("This plist's device proof could not be verified on this device.")
                }
            }
            guard record.deviceID == deviceID, edited.matchesIdentity(expected.document) else {
                throw GestaltFailure("This backup does not belong to this device. Open it as a local file instead.")
            }
            // Device ownership alone does not make an older OS cache compatible.
            // Apply the same layout checks to saved backups and verified imports.
            try Self.validateRestoreLayout(edited, against: expected.document)
        }
        return try withAccess {
            let current = try currentData(matching: expected)
            try inspectPreviousDeviceWrite(current: current)
            // A restore can be semantically identical even when the source uses
            // a different plist encoding. Validate freshness before skipping it.
            if record != nil, originallyAbsentKeys.isEmpty, edited.matches(expected.document) {
                eventSink("Restore: the device already matches this plist")
                return expected
            }
            try requireDeviceWritePermission()
            var baseline = expected
            let saved = try loadOriginals(for: expected.document)
            // Resolve old history before creating today's pre-write backup, so
            // this current (possibly already modified) state cannot migrate it.
            // The pre-write state is pre-modification state by definition.
            // When AppCore already created the pre-write backup (Stage 5
            // orchestration), verify it covers these exact bytes instead
            // of writing a second backup; otherwise create it here, so
            // a write never proceeds without a fresh backup (§3.4).
            let recoveryBackup: BackupRecord
            if let preWriteBackup {
                try SecurityEngine.requirePreWriteBackup(preWriteBackup, covering: current)
                guard preWriteBackup.deviceID == deviceID, preWriteBackup.source == .device,
                      try backupData(preWriteBackup) == current else {
                    throw GestaltFailure("The backup could not be verified. No system write was started.")
                }
                recoveryBackup = preWriteBackup
            } else {
                recoveryBackup = try saveBackup(current, source: .device,
                                                reason: record == nil ? "Before applying" : "Before restoring",
                                                provenance: .preModification)
            }
            baseline.originals.merge(saved.fields) { _, saved in saved }
            if let audio = saved.cachedOptions { baseline.cachedOptionsOriginal = audio }
            if let wapi = saved.wapi { baseline.wapiOriginal = wapi }
            baseline.advAISlotOriginals.merge(saved.advAISlots) { _, saved in saved }
            if let medusa = saved.medusaMarker { baseline.medusaMarkerOriginal = medusa }
            var originals = baseline.recordingOriginals(to: edited)
            originals.unavailableCacheOriginals = saved.unavailableCacheOriginals
            // Explicitly removing a user-confirmed added field also corrects
            // old zero/one residues whose earlier origin was not recorded.
            for key in originallyAbsentKeys { originals.fields[key] = OriginalField(value: nil) }
            if recordingRestoredHardware {
                // An external spoof may predate our history. Record the
                // verified real hardware so a future Revert uses it, not
                // the spoofed first read.
                for key in GestaltKeys.hardwareIdentity {
                    originals.fields[key] = OriginalField(value: edited.extra[key])
                }
            }
            // Persist absence as well as typed values before the system write.
            // This record is separate from deletable full-file backups.
            try saveOriginals(originals, for: expected.document)
            try requireDeviceWritePermission()
            guard try Data(contentsOf: deviceURL) == current else { throw GestaltFailure("MobileGestalt changed since it was loaded. Refresh before applying your edits.") }
            var journal = DeviceWriteJournal(backupID: recoveryBackup.id, original: current, intended: output)
            try journal.save(to: writeJournalURL)
            let readback: Data
            eventSink("Write: \(output.count) bytes")
            do {
                if let writeData {
                    readback = try writeInjected(output, edited: edited, original: current, using: writeData)
                } else {
                    try DevicePlistWriter.write(output, to: deviceURL, expectedURL: expectedDeviceURL,
                                                expectedOriginal: current)
                    readback = try verifyFreshReadback(edited: edited, original: current)
                }
            } catch {
                if let observed = try? Data(contentsOf: deviceURL) { journal.observe(observed) }
                try? journal.save(to: writeJournalURL)
                eventSink("Write/readback failed: " + error.localizedDescription)
                if let failure = error as? DevicePlistWriter.WriteError { throw GestaltFailure(failure.localizedDescription) }
                throw error
            }
            journal.stage = .verified
            journal.synchronizationVerified = writeData == nil
            // The prepared record still permits re-verification if finalizing
            // its metadata fails after the verified device write.
            do { try journal.save(to: writeJournalURL) }
            catch { eventSink("Device write journal completion could not be recorded") }
            eventSink("Readback: verified")
            // Persistence self-check fingerprint (line E,
            // 2026-12-29): this commit is the one unified entry
            // every device cache write passes through, and the
            // readback just verified — record what was written
            // so the P-02 probe can later tell a system-side
            // revert (e.g. at reboot) from a write that landed.
            PersistenceFingerprint.recordMGCacheWrite(edited: edited, original: expected.document)
            return DocumentSnapshot(data: readback, document: edited, source: .device, name: expected.name,
                                    originals: originals.fields, cachedOptionsOriginal: originals.cachedOptions,
                                    wapiOriginal: originals.wapi, advAISlotOriginals: originals.advAISlots,
                                    medusaMarkerOriginal: originals.medusaMarker,
                                    provenance: record?.provenance ?? .unknown)
        }
    }

    /// Fresh read-back for the real writer path.
    /// DevicePlistWriter already verified the bytes through its
    /// pinned descriptor; this re-reads the file as a new observer
    /// under the lease would see it and requires a semantic match
    /// with the edited document. On the GX D-layer route (iOS
    /// 27.3+) this is the proof the write is actually visible
    /// under the lease, not only written — the same standard the
    /// injected path below already enforces. A mismatch (or an
    /// unreadable file) restores the pre-write bytes in place
    /// before failing; a failed restore reports that the backup
    /// must be kept.
    private func verifyFreshReadback(edited: GestaltDocument, original: Data) throws -> Data {
        var readback = Data()
        var verified = false
        do {
            readback = try Data(contentsOf: deviceURL)
            verified = try edited.matches(GestaltDocument(data: readback))
        } catch {
            verified = false
        }
        guard verified else {
            do {
                try DevicePlistWriter.write(original, to: deviceURL, expectedURL: expectedDeviceURL)
            } catch {
                throw GestaltFailure("Write verification and recovery failed. Keep the backup and recover the device file before trying again.")
            }
            eventSink("Recovery: previous bytes restored and verified")
            throw GestaltFailure("The write did not match the readback. The previous file was restored.")
        }
        return readback
    }

    private func writeInjected(_ output: Data, edited: GestaltDocument, original: Data,
                               using writeData: (Data, URL) throws -> Void) throws -> Data {
        do {
            try writeData(output, deviceURL)
            let readback = try Data(contentsOf: deviceURL)
            guard try edited.matches(GestaltDocument(data: readback)) else {
                throw GestaltFailure("The write did not match the readback.")
            }
            return readback
        } catch {
            eventSink("Write/readback failed: " + error.localizedDescription)
            do {
                try DevicePlistWriter.write(original, to: deviceURL, expectedURL: expectedDeviceURL)
            } catch {
                throw GestaltFailure("Write verification and recovery failed. Keep the backup and recover the device file before trying again.")
            }
            eventSink("Recovery: previous bytes restored and verified")
            throw GestaltFailure("The write failed. The previous file was restored and verified.")
        }
    }
}
