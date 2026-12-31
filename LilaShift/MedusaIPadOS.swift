// SPDX-License-Identifier: GPL-3.0-or-later
// Medusa / iPadOS mode: the complete Stage Manager write set for
// iPhone — CacheExtra keys plus the CacheData device-class marker
// patch. Adapted from GestaltEdit (frs0n/GestaltEdit, GPL-3.0 or
// later, v3.0.4), GestaltTweaks.swift: the `.iPadOS` preset values
// and `enableIPadOSCacheData()` are ported line for line, including
// the five guards — any guard failure throws and nothing is
// written. The marker location method originates with Nugget
// (AGPL-3.0); only GestaltEdit's GPL implementation is ported
// here, no Nugget code is included. See THIRD_PARTY_NOTICES.md.
//
// Why the whole set is required: SpringBoard reads the device
// class from CacheData first, then the Medusa capability keys,
// then the Stage Manager flag. Writing the flag alone (the old
// single-key preset) therefore had no effect on iPhone.
import Foundation

enum MedusaIPadOS {
    /// The CacheData marker byte's review-sheet name.
    static let changeName = "ipados-mode"

    // MARK: - Write set (GestaltEdit `.iPadOS` preset, verbatim)

    static let floatingLiveAppKey = "mG0AnH/Vy1veoqoLRAIgTA"
    static let overlayAppKey = "UCG5MkVahJxG1YULbbd5Bg"
    static let pinnedAppKey = "ZYqko/XM5zD3XBfN5RmaXA"
    static let pipKey = "nVh/gwNpy7Jv1NOk00CMrw"
    static let deviceIsIPadKey = "uKc7FPnEO++lVhHWHFlGbQ"
    static let stageManagerKey = "qeaj75wk3HF4DwQ8qbIi7g"
    static let iPadAppsKey = "9MZ5AdH43csAUajl/dU+IQ"

    /// All seven CacheExtra keys, in GestaltEdit's preset order.
    static let capabilityKeys = [floatingLiveAppKey, overlayAppKey, pinnedAppKey,
                                 pipKey, deviceIsIPadKey, stageManagerKey, iPadAppsKey]

    /// The staged value for every key: integer 1 for the six flags,
    /// the [1, 2] array for the iPad-app compatibility types —
    /// exactly the values GestaltEdit writes.
    static let capabilityValues: [String: Any] = [
        floatingLiveAppKey: NSNumber(value: 1),
        overlayAppKey: NSNumber(value: 1),
        pinnedAppKey: NSNumber(value: 1),
        pipKey: NSNumber(value: 1),
        deviceIsIPadKey: NSNumber(value: 1),
        stageManagerKey: NSNumber(value: 1),
        iPadAppsKey: [1, 2],
    ]

    // MARK: - Marker location (ported from GestaltEdit)

    /// The located device-class marker: `hexOffset` is the left
    /// point's index into the lowercase hex representation of
    /// CacheData (two characters per byte), `value` its current
    /// character ("1" = iPhone class, "3" = iPad class).
    struct Marker {
        let hexOffset: Int
        var byteOffset: Int { hexOffset / 2 }
        let value: Character
        var isIPad: Bool { value == "3" }
    }

    private static func hexCharacters(of data: Data) -> [Character] {
        Array(data.map { String(format: "%02x", $0) }.joined())
    }

    private static func data(fromHexCharacters hex: [Character]) throws -> Data {
        let updatedHex = String(hex)
        var updatedData = Data(capacity: updatedHex.count / 2)
        var index = updatedHex.startIndex
        while index < updatedHex.endIndex {
            let next = updatedHex.index(index, offsetBy: 2)
            guard let byte = UInt8(updatedHex[index..<next], radix: 16) else {
                throw GestaltFailure("CacheData marker validation failed. No changes were made.")
            }
            updatedData.append(byte)
            index = next
        }
        return updatedData
    }

    /// Locates the marker and validates both points, exactly as
    /// GestaltEdit's `enableIPadOSCacheData()` does before it
    /// writes: slice from hex offset 1616, 200 characters; the
    /// first regex capture with at least three non-zero digits;
    /// left point = capture − 67, right point = capture + 13;
    /// both points must currently hold "1" or "3" flanked by "0"
    /// neighbours. Any failure throws and the caller must not
    /// write anything.
    static func locate(in cacheData: Data) throws -> Marker {
        try locate(in: hexCharacters(of: cacheData))
    }

    private static func locate(in hex: [Character]) throws -> Marker {
        let sliceStart = 1616
        let sliceLength = 200
        guard hex.count > sliceStart else {
            throw GestaltFailure("CacheData is too short to apply iPadOS mode safely.")
        }
        let end = min(hex.count, sliceStart + sliceLength)
        let slice = String(hex[sliceStart..<end])
        let regex = try NSRegularExpression(pattern: "0+(?:5555)*([0-9a-f]{4})")
        let nsRange = NSRange(slice.startIndex..<slice.endIndex, in: slice)
        var matchedOffset: Int?
        regex.enumerateMatches(in: slice, range: nsRange) { match, _, stop in
            guard let range = match.flatMap({ Range($0.range(at: 1), in: slice) }) else { return }
            let value = slice[range]
            if value.filter({ $0 != "0" }).count >= 3 {
                matchedOffset = sliceStart + slice.distance(from: slice.startIndex, to: range.lowerBound)
                stop.pointee = true
            }
        }
        guard let offset = matchedOffset else {
            throw GestaltFailure("The iPadOS marker was not found in CacheData.")
        }
        let rightOffset = offset + 13
        let leftOffset = offset - 67
        guard leftOffset > 0, rightOffset < hex.count - 1 else {
            throw GestaltFailure("CacheData marker validation failed. No changes were made.")
        }
        for position in [leftOffset, rightOffset] {
            guard ["1", "3"].contains(String(hex[position])),
                  hex[position - 1] == "0", hex[position + 1] == "0" else {
                throw GestaltFailure("CacheData marker validation failed. No changes were made.")
            }
        }
        return Marker(hexOffset: leftOffset, value: hex[leftOffset])
    }

    /// The patched CacheData: the marker's left point set to "3"
    /// (GestaltEdit's only write; the right point is validated,
    /// never modified). Throws on any guard failure; the input is
    /// never partially modified because the patch is computed on a
    /// copy and returned whole.
    static func patched(_ cacheData: Data) throws -> Data {
        try setting(cacheData, toIPad: true)
    }

    /// Sets the marker's class character at the located offset,
    /// with the full guard set run first. Used by the patch (to
    /// iPad) and by unstaging (back to the live value).
    static func setting(_ cacheData: Data, toIPad: Bool) throws -> Data {
        var hex = hexCharacters(of: cacheData)
        let marker = try locate(in: hex)
        hex[marker.hexOffset] = toIPad ? "3" : "1"
        return try data(fromHexCharacters: hex)
    }

    /// Sets the marker back to a recorded state at a recorded
    /// offset. The marker is re-located with the full guard set
    /// and must sit at the recorded byte offset; a drifted or
    /// unlocatable marker throws instead of writing blind.
    static func restoring(_ cacheData: Data, byteOffset: Int, toIPad: Bool) throws -> Data {
        var hex = hexCharacters(of: cacheData)
        let marker = try locate(in: hex)
        guard marker.byteOffset == byteOffset else {
            throw GestaltFailure("CacheData marker validation failed. No changes were made.")
        }
        hex[marker.hexOffset] = toIPad ? "3" : "1"
        return try data(fromHexCharacters: hex)
    }

    /// True when the marker reads as iPad class, false when it
    /// reads as iPhone class, nil when the marker cannot be
    /// located or fails validation. Never guesses.
    static func markerEnabled(in cacheData: Data) -> Bool? {
        try? locate(in: cacheData).isIPad
    }

    /// The explained marker change between two documents, for the
    /// review diff and the write validator: the marker must locate
    /// at the same hex offset on both sides and hold different
    /// class characters. Anything else is not a Medusa change and
    /// stays unexplained (and therefore refused) elsewhere.
    static func markerChange(from original: GestaltDocument, to edited: GestaltDocument)
        -> (byteOffset: Int, before: Bool, after: Bool)? {
        guard let beforeData = original.cacheData, let afterData = edited.cacheData,
              beforeData.count == afterData.count,
              let before = try? locate(in: beforeData),
              let after = try? locate(in: afterData),
              before.hexOffset == after.hexOffset, before.value != after.value else { return nil }
        // The byte holding the marker must differ in the marker's
        // nibble only — the neighbouring nibble is not ours to
        // explain. (hexOffset even = high nibble, odd = low.)
        let byteOffset = before.byteOffset
        let beforeByte = beforeData[byteOffset], afterByte = afterData[byteOffset]
        let expectedAfter: UInt8
        if before.hexOffset % 2 == 0 {
            guard let high = UInt8(String(after.value), radix: 16) else { return nil }
            expectedAfter = (high << 4) | (beforeByte & 0x0F)
        } else {
            guard let low = UInt8(String(after.value), radix: 16) else { return nil }
            expectedAfter = (beforeByte & 0xF0) | low
        }
        guard afterByte == expectedAfter else { return nil }
        return (byteOffset, before.isIPad, after.isIPad)
    }
}

/// The recorded original of the CacheData device-class marker,
/// mirroring `CachedOptionsOriginal` / `WAPIOriginal`: bound to
/// the cache layout UUID and the located byte offset, so a record
/// from a different cache generation or a drifted marker can
/// never be restored blind.
struct MedusaMarkerOriginal: Codable, Equatable, Sendable {
    let layoutUUID: String
    let byteOffset: Int
    /// The marker's original class: true = iPad ("3"), false =
    /// iPhone ("1"). Those are the only two values the guards
    /// admit, so a Bool is the whole state.
    let wasIPad: Bool

    init(layoutUUID: String, byteOffset: Int, wasIPad: Bool) {
        self.layoutUUID = layoutUUID
        self.byteOffset = byteOffset
        self.wasIPad = wasIPad
    }

    init(document: GestaltDocument) throws {
        guard let data = document.cacheData else {
            throw GestaltFailure("MobileGestalt is missing CacheData, so iPadOS mode cannot be enabled.")
        }
        let marker = try MedusaIPadOS.locate(in: data)
        layoutUUID = document.cacheUUID ?? ""
        byteOffset = marker.byteOffset
        wasIPad = marker.isIPad
    }

    /// The recorded original value read against a document: the
    /// document must belong to the same cache layout and its
    /// marker must still locate at the recorded offset.
    func value(in document: GestaltDocument) throws -> Bool {
        guard document.matchesCacheUUID(layoutUUID) else {
            throw GestaltFailure("The original value belongs to a different cache layout. A matching backup is needed to restore it.")
        }
        guard let data = document.cacheData,
              let marker = try? MedusaIPadOS.locate(in: data),
              marker.byteOffset == byteOffset else {
            throw GestaltFailure("CacheData marker validation failed. No changes were made.")
        }
        return wasIPad
    }
}

extension GestaltDocument {
    /// The document's marker state: true = iPad class, false =
    /// iPhone class, nil = unlocatable or invalid. Never guesses.
    func medusaMarkerValue() -> Bool? {
        cacheData.flatMap { MedusaIPadOS.markerEnabled(in: $0) }
    }

    /// Stages the CacheData half of iPadOS mode (the device-class
    /// marker patch). Throws on any guard failure, leaving the
    /// document untouched: the patch is computed whole and only
    /// assigned on success.
    mutating func applyMedusaIPadOSPatch() throws {
        guard let data = cacheData else {
            throw GestaltFailure("MobileGestalt is missing CacheData, so iPadOS mode cannot be enabled.")
        }
        setCacheData(try MedusaIPadOS.patched(data))
    }

    /// Stages the marker at an explicit class (used to unstage a
    /// patch back to the live document's value). Same guards as
    /// the patch: an unlocatable marker throws.
    mutating func setMedusaMarker(_ enabled: Bool) throws {
        guard let data = cacheData else {
            throw GestaltFailure("MobileGestalt is missing CacheData, so iPadOS mode cannot be enabled.")
        }
        setCacheData(try MedusaIPadOS.setting(data, toIPad: enabled))
    }

    /// Restores the marker to a recorded original: same cache
    /// layout, marker re-located at the recorded offset, class
    /// character written back. Throws rather than guessing when
    /// any of that does not hold.
    mutating func restoreMedusaMarker(_ original: MedusaMarkerOriginal) throws {
        guard matchesCacheUUID(original.layoutUUID) else {
            throw GestaltFailure("The original value belongs to a different cache layout. A matching backup is needed to restore it.")
        }
        guard let data = cacheData else {
            throw GestaltFailure("MobileGestalt is missing CacheData, so iPadOS mode cannot be enabled.")
        }
        setCacheData(try MedusaIPadOS.restoring(data, byteOffset: original.byteOffset,
                                                toIPad: original.wasIPad))
    }
}

extension DocumentSnapshot {
    /// Whether this snapshot's document describes an iPhone-class
    /// device. The factory device-class marker ("1") may only be
    /// written back on that class: on a real iPad the marker's
    /// iPad class is native state, not something Stage Manager
    /// staging put there.
    var deviceIsIPhoneClass: Bool {
        (document.extra[GestaltKeys.productType] as? String)?.hasPrefix("iPhone") == true
    }

    /// The value one Medusa key must hold after a restore: the
    /// recorded original when one exists (a recorded nil restores
    /// the key's absence); with no record, the factory state —
    /// all seven keys are absent from a factory iPhone's
    /// CacheExtra, so "no record" resolves to deletion. Never the
    /// live value: `originalValue(for:)` falls back to it, which
    /// is what made Disable write the enabled values back onto
    /// themselves for users without recorded originals.
    func stageManagerRestoredValue(for key: String) -> Any? {
        if let original = originals[key] { return original.value }
        return nil
    }

    /// Whether restoring the seven Medusa keys from this snapshot
    /// relies on factory state for at least one key: the key has
    /// no recorded original but currently holds a value the
    /// restore would delete.
    var stageManagerKeyRestoreUsesFactoryDefaults: Bool {
        MedusaIPadOS.capabilityKeys.contains { originals[$0] == nil && document.extra[$0] != nil }
    }

    /// Restores the CacheData marker half of iPadOS mode in
    /// `document` (the restore target, or the working document
    /// when a Disable choice is staged). The recorded original
    /// wins when one exists, verified against its layout and
    /// offset as before. With no recorded original — the state of
    /// users who enabled before originals were kept — the marker
    /// returns to the factory iPhone class, and only under the
    /// verified factory conditions: the marker currently reads
    /// iPad class, this device is an iPhone, and the write is
    /// confirmed by reading the marker back. Anything else (an
    /// unlocatable marker in a document that has CacheData, an
    /// iPad-class marker on a device that is not an iPhone)
    /// throws instead of guessing, so a restore fails openly
    /// rather than reporting success with the marker left on.
    /// (A document with no CacheData has no marker to restore.)
    /// Returns true when factory state was written, so the
    /// result can be reported as a factory restore rather than
    /// an original-value restore.
    @discardableResult
    func restoreStageManagerMarker(in document: inout GestaltDocument) throws -> Bool {
        if let markerOriginal = medusaMarkerOriginal {
            try document.restoreMedusaMarker(markerOriginal)
            return false
        }
        // A document with no CacheData has no marker at all —
        // nothing was ever patched through this feature, so the
        // marker half of the restore is already satisfied. A
        // document whose CacheData exists but whose marker no
        // longer locates is the drift case below and throws.
        guard document.cacheData != nil else { return false }
        switch document.medusaMarkerValue() {
        case .some(false):
            // Already the factory class; nothing to write.
            return false
        case .some(true):
            guard deviceIsIPhoneClass else {
                throw GestaltFailure("The device-class marker reads as iPad class, but this device is not an iPhone, so no factory value can be assumed. No changes were made.")
            }
            try document.setMedusaMarker(false)
            guard document.medusaMarkerValue() == false else {
                throw GestaltFailure("CacheData marker validation failed. No changes were made.")
            }
            return true
        case .none:
            throw GestaltFailure("The device-class marker could not be located, so Stage Manager cannot be restored safely. No changes were made.")
        }
    }
}
