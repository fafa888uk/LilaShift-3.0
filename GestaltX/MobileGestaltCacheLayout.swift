// SPDX-License-Identifier: GPL-3.0-only
import Foundation

struct MobileGestaltCacheLayout: Codable, Equatable, Sendable {
    let uuid: String
    let slotCount: Int
    let greenTeaIndex: Int
    let notGreenTeaIndex: Int
    var wapiIndex: Int? = nil
    /// Dynamically resolved Apple Intelligence CacheData slots (item 4).
    /// `nil` means the slot did not resolve on this library: the guard that
    /// needs it reports "unknown", never a guessed number. These are
    /// resolved, never hardcoded: #178/#266 are per-device observations,
    /// not constants.
    var audioIntellIndex: Int? = nil
    var personalTranslatorIndex: Int? = nil
    /// Media/health feature slots (58000062), resolved by the same
    /// scan under the same uniqueness and alignment rules as the
    /// AdvAI pair: obfuscated key → slot index for every key that
    /// resolved. A key that did not resolve is absent from the
    /// dictionary — never guessed. (Method follows Erosion-CN's
    /// optional-feature-slot scan; see SlotBaseline.swift.)
    var featureSlotIndices: [String: Int] = [:]

    var wapiOffset: Int? { wapiIndex.map { $0 * 8 } }
    var audioIntellOffset: Int? { audioIntellIndex.map { $0 * 8 } }
    var personalTranslatorOffset: Int? { personalTranslatorIndex.map { $0 * 8 } }

    /// Slot index for a known obfuscated key, or `nil` when the key has no
    /// resolved CacheData slot on this layout.
    func slotIndex(forKey key: String) -> Int? {
        switch key {
        case DeviceCacheOptions.greenTeaKey: return greenTeaIndex
        case DeviceCacheOptions.notGreenTeaKey: return notGreenTeaIndex
        case DeviceCacheOptions.wapiKey: return wapiIndex
        case DeviceCacheOptions.audioIntelligenceKey: return audioIntellIndex
        case DeviceCacheOptions.personalTranslatorKey: return personalTranslatorIndex
        default: return featureSlotIndices[key]
        }
    }

    var byteCount: Int { slotCount * 9 }
    var greenTeaOffset: Int { greenTeaIndex * 8 }
    var notGreenTeaOffset: Int { notGreenTeaIndex * 8 }
    func validityOffset(for index: Int) -> Int { slotCount * 8 + index }

    /// Single-boolean slot validation (Erosion-CN's
    /// `validateSingleBooleanSlot`): the slot's validity byte is 1,
    /// its value byte is 0 or 1, and the seven padding bytes after
    /// the value are all zero. Anything else means the bytes at
    /// that offset are not a trusted boolean slot on this device.
    func validateSingleBooleanSlot(index: Int, in data: Data) -> Bool {
        guard data.count == byteCount, (0..<slotCount).contains(index) else { return false }
        let offset = index * 8
        return data[validityOffset(for: index)] == 1
            && data[offset] <= 1
            && data[(offset + 1)..<(offset + 8)].allSatisfy { $0 == 0 }
    }

    /// The validated boolean at a slot, or `nil` when the slot's
    /// bytes fail validation.
    func booleanSlotValue(index: Int, in data: Data) -> Bool? {
        guard validateSingleBooleanSlot(index: index, in: data) else { return nil }
        return data[index * 8] == 1
    }

    // Retain offline editing of the previously verified layout. Other layouts
    // are resolved from the device's own library, never selected by model/OS.
    // Simulator/offline fixtures ONLY: on a device build `LayoutResolver`
    // never consults this profile (see the `#if` in `LayoutResolver.resolve`),
    // so an unknown device can never silently borrow it. Do not use it as a
    // fallback anywhere else.
    static let originalProfile = Self(uuid: "7F1DF278-18B7-4E5A-8425-09E8830DE9AF",
                                      slotCount: 720, greenTeaIndex: 383, notGreenTeaIndex: 506, wapiIndex: 694)

    /// The runtime layout resolved from this launch's loaded library, if
    /// the scan succeeded. Exposed only so diagnostics can name which
    /// profile matched; resolution itself goes through `LayoutResolver`.
    static func runtimeLayout() -> Self? { LayoutResolver.runtimeLayout() }

    static func scan(image: [String: Any]) throws -> Self {
        guard let strings = image["strings"] as? Data,
              let address = image["stringAddress"] as? NSNumber,
              let constants = image["constants"] as? [Data] else {
            throw GestaltFailure("Unable to resolve this device's MobileGestalt cache layout.")
        }
        return try scan(strings: strings, stringAddress: address.uint64Value, constants: constants,
                        cfUUIDs: image["cfUUIDs"] as? [String] ?? [])
    }

    // Modern MobileGestalt query descriptors are 64 bytes. Their first pointer
    // identifies the exact obfuscated key; +0x3A is the signed cache index and
    // +0x3C is the query type (11 = Boolean). Resolve both independently.
    // `cfUUIDs` are UUID strings harvested from the library's `__cfstring`
    // section (see GXMobileGestaltImage.m): if a future iOS moves the
    // CacheUUID string out of `__cstring`, the scan still resolves.
    static func scan(strings: Data, stringAddress: UInt64, constants: [Data], cfUUIDs: [String] = []) throws -> Self {
        let failure = GestaltFailure("Unable to resolve this device's MobileGestalt cache layout.")
        guard !strings.isEmpty, strings.count <= 32 * 1024 * 1024,
              stringAddress <= UInt64.max - UInt64(strings.count),
              !constants.isEmpty, constants.count <= 8, constants.allSatisfy({ $0.count <= 32 * 1024 * 1024 }) else { throw failure }
        let bytes = [UInt8](strings)
        var hashes: [UInt64: String] = [:]
        var uuids = Set<String>()
        for uuid in cfUUIDs {
            if let parsed = UUID(uuidString: uuid) { uuids.insert(parsed.uuidString) }
        }
        var start = 0
        for end in bytes.indices where bytes[end] == 0 {
            let token = bytes[start..<end]
            if token.count == 22 && token.allSatisfy({
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 43 || $0 == 47
            }) {
                hashes[stringAddress + UInt64(start)] = String(decoding: token, as: UTF8.self)
            } else if token.count == 36, let text = String(bytes: token, encoding: .utf8), let uuid = UUID(uuidString: text) {
                uuids.insert(uuid.uuidString)
            }
            start = end + 1
        }
        // Ambiguous UUIDs or descriptors are rejected rather than guessed.
        guard uuids.count == 1, let uuid = uuids.first else { throw failure }
        var indices = Set<Int>()
        var targets: [String: Set<Int>] = [:]
        var wapiIndices = Set<Int>()
        var wapiLocations = Set<String>()
        var targetLocations: [String: Set<String>] = [:]
        // Apple Intelligence CacheData slots: resolved only when unique,
        // in range and alignment-matched. An ambiguous or invalid AdvAI
        // descriptor leaves the slot unresolved (nil), never guessed.
        var advTargets: [String: Set<Int>] = [:]
        var advLocations: [String: Set<String>] = [:]
        for (sectionID, section) in constants.enumerated() where section.count >= 64 {
            try section.withUnsafeBytes { raw in
                for offset in stride(from: 0, through: section.count - 64, by: 8) {
                    // Loaded pointers may carry arm64e PAC bits; no pointer is
                    // dereferenced. Compare its canonical user address only.
                    // Darwin arm64e userland VA space is 47-bit, so bits
                    // 63:47 are stripped (a 48-bit mask would keep a set
                    // bit 47 and map a PAC-tagged pointer to a wrong address).
                    let pointer = UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) & 0x0000_7FFF_FFFF_FFFF
                    guard let key = hashes[pointer] else { continue }
                    let index = Int(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: offset + 0x3A, as: Int16.self)))
                    let type = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: offset + 0x3C, as: UInt32.self))
                    if key == DeviceCacheOptions.wapiKey {
                        // A wapi descriptor that exists but is unusable
                        // fails the whole scan: silently dropping it would
                        // let the scan claim a layout it cannot verify.
                        guard type == 11, (0..<16384).contains(index) else { throw failure }
                        wapiIndices.insert(index)
                        wapiLocations.insert("\(sectionID):\(offset % 64)")
                    }
                    if key == DeviceCacheOptions.greenTeaKey || key == DeviceCacheOptions.notGreenTeaKey {
                        // Every reference to a target must be usable. Ignoring an
                        // invalid duplicate would silently select another offset.
                        guard type == 11, (0..<16384).contains(index) else { throw failure }
                        targets[key, default: []].insert(index)
                        targetLocations[key, default: []].insert("\(sectionID):\(offset % 64)")
                    }
                    if key == DeviceCacheOptions.audioIntelligenceKey || key == DeviceCacheOptions.personalTranslatorKey
                        || DeviceCacheOptions.mediaHealthSlotKeys.contains(key) {
                        if type == 11, (0..<16384).contains(index) {
                            advTargets[key, default: []].insert(index)
                            advLocations[key, default: []].insert("\(sectionID):\(offset % 64)")
                        }
                    }
                    guard (-1..<16384).contains(index), (1...11).contains(type) else { continue }
                    if index >= 0 { indices.insert(index) }
                }
            }
        }
        guard let maximum = indices.max(), maximum >= 1,
              indices.count > (maximum + 1) / 2,
              let green = targets[DeviceCacheOptions.greenTeaKey], green.count == 1,
              let notGreen = targets[DeviceCacheOptions.notGreenTeaKey], notGreen.count == 1,
              let greenIndex = green.first, let notGreenIndex = notGreen.first, greenIndex != notGreenIndex,
              let greenLocation = targetLocations[DeviceCacheOptions.greenTeaKey], greenLocation.count == 1,
              greenLocation == targetLocations[DeviceCacheOptions.notGreenTeaKey] else { throw failure }
        let wapi = wapiIndices.count == 1 && !wapiIndices.contains(greenIndex) && !wapiIndices.contains(notGreenIndex) && wapiLocations == greenLocation
            ? wapiIndices.first : nil
        // A wapi descriptor that resolved to several indices, or to an index
        // colliding with the eSIM pair, is ambiguous too: refuse it rather
        // than picking one. No descriptor at all still means "no WAPI".
        if !wapiIndices.isEmpty && wapi == nil { throw failure }
        func featureSlot(for key: String) -> Int? {
            guard let found = advTargets[key], found.count == 1,
                  let index = found.first, index != greenIndex, index != notGreenIndex,
                  index != wapi, advLocations[key] == greenLocation else { return nil }
            return index
        }
        var mediaHealthIndices: [String: Int] = [:]
        for key in DeviceCacheOptions.mediaHealthSlotKeys {
            if let index = featureSlot(for: key) { mediaHealthIndices[key] = index }
        }
        return Self(uuid: uuid, slotCount: maximum + 1, greenTeaIndex: greenIndex,
                    notGreenTeaIndex: notGreenIndex, wapiIndex: wapi,
                    audioIntellIndex: featureSlot(for: DeviceCacheOptions.audioIntelligenceKey),
                    personalTranslatorIndex: featureSlot(for: DeviceCacheOptions.personalTranslatorKey),
                    featureSlotIndices: mediaHealthIndices)
    }
}
