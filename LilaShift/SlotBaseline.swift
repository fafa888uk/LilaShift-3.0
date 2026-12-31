// SPDX-License-Identifier: GPL-3.0-only
// Factory-baseline store for optional feature slots (58000062).
//
// Method follows Erosion-CN (Kianuni, GPL-3.0 — see
// LilaShift/Licenses/ThirdPartyNotices.txt): a feature counts as
// native only when its slot resolves on this device, its current
// bytes pass the single-boolean validation, and the factory
// baseline for the slot is on. The baseline here is a
// first-record archive keyed by CacheUUID: the first valid value
// ever read from a real device document is recorded, and a
// recorded value is never overwritten, so a value staged later
// can never re-baseline itself as factory state. LilaShift's
// OriginalGestalt equivalent is this archive plus the read
// snapshot's recorded originals; there is deliberately no second
// vault system (the study report's C-tier exclusion).
//
// Unreadable is unconfirmed, never native: every lookup here
// fails closed to `nil`, and callers must not present a feature
// as 本机自带 on a `nil` baseline.
import Foundation

enum SlotBaseline {
    private static let defaultsKey = "LilaShift.recordedOriginalSlotFlagsByUUID_v1"

    private static func archive() -> [String: [String: Bool]] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([String: [String: Bool]].self, from: data)
        else { return [:] }
        return decoded
    }

    /// The recorded factory value for one slot on one cache
    /// layout, or `nil` when nothing was ever recorded for it.
    static func recordedValue(uuid: String, key: String) -> Bool? {
        archive()[uuid]?[key]
    }

    /// Records the current valid feature-slot values of a freshly
    /// read device document. First record wins: existing entries
    /// are never overwritten, only missing keys are added. Callers
    /// pass device-read documents only — an imported file must
    /// never seed the factory baseline.
    static func recordIfNeeded(document: GestaltDocument) {
        guard let uuid = document.cacheUUID,
              let layout = try? LayoutResolver.resolve(cacheUUID: document.cacheUUID,
                                                       cacheData: document.cacheData)
        else { return }
        var all = archive()
        var flags = all[uuid] ?? [:]
        var changed = false
        for key in DeviceCacheOptions.allFeatureSlotKeys {
            guard flags[key] == nil,
                  let value = DeviceCacheOptions.featureSlotValue(key, in: document, using: layout)
            else { continue }
            flags[key] = value
            changed = true
        }
        guard changed else { return }
        all[uuid] = flags
        if let data = try? JSONEncoder().encode(all) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    /// The single factory-value oracle for feature slots.
    /// Anti-pollution hard rules first, via DeviceAIEligibility's
    /// verified table (Audio Intelligence is factory-off on the
    /// listed native hardware; Personal Translator is factory-on
    /// on native-AI iPhones — a polluted archive must not
    /// downgrade either); then the first-record archive. `nil`
    /// means unconfirmed.
    static func originalSlotValue(forKey key: String, productType: String, uuid: String?) -> Bool? {
        if let verified = DeviceAIEligibility.nativeAdvAISlotValue(key: key, productType: productType) {
            return verified
        }
        guard let uuid else { return nil }
        return recordedValue(uuid: uuid, key: key)
    }

    /// The three-condition native test (Erosion-CN's
    /// `isFeatureSlotNativeEnabled`): the slot resolves, the
    /// current bytes are valid and on, and the factory baseline
    /// is on. Anything unreadable is not native.
    static func isNativeEnabled(key: String, in document: GestaltDocument, productType: String) -> Bool {
        guard let current = DeviceCacheOptions.featureSlotValue(key, in: document),
              current else { return false }
        return originalSlotValue(forKey: key, productType: productType,
                                 uuid: document.cacheUUID) == true
    }
}
