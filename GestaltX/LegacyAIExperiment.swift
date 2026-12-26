// SPDX-License-Identifier: GPL-3.0-only
//
//  LegacyAIExperiment.swift
//  「老机型 AI 实验开启」: the reviewed experiment that lets an
//  iPhone older than the 15 Pro report itself as an iPhone 15 Pro
//  so the Apple Intelligence key set can be attempted on it.
//
//  The write set is deliberately minimal and fixed:
//  - region code `LL`;
//  - the seven AI keys, staged through the China Unlock capability
//    definitions, so six land as real Boolean `true` and SiriMode
//    as the integer 2 — never the R2 page's integer-1 group flag;
//  - the target's three identity fields (product type, hardware
//    board, CPU), written ONLY through an
//    `IdentityWriteTransaction` that declares exactly those fields
//    at exactly those values.
//
//  Never written by this flow: the regulatory model number, the
//  sales suffix, the marketing name, `siriOnDevice`, WAPI, the
//  eSIM cache flags and the CacheData AdvAI slots.
//
//  The flow keeps its own state record (physical identity, target,
//  typed pre-flow values of every field it touches, and the id of
//  the standard pre-write backup) so its two restores stay scoped
//  to exactly what it changed:
//  - restore identity only — the four identity fields go back
//    through the verified hardware-restore engine, consuming the
//    flow's standard backup, jointly checked against this record;
//    region and the AI keys stay;
//  - roll back everything — identity as above, plus region and
//    the seven AI keys back to this record's pre-flow values.
//  Nothing the user changed independently, before or after, is in
//  either restore's scope.

import Foundation

/// The one spoof target the first release opens: iPhone 15 Pro is
/// the only target whose product type, board and CPU are all
/// present in the app's own verified tables (the R2 support table
/// and `GestaltFileStore.deviceCPU(for:)`). Other targets stay
/// closed until their board values are verified — never guessed.
enum LegacyAIExperimentTarget {
    static let marketingName = "iPhone 15 Pro"
    static let productType = "iPhone16,1"
    static let hardwareModel = "D83AP"
    static let cpu = "t8130"

    /// The identity fields the experiment's transaction declares,
    /// at the values it must land on. The regulatory model number
    /// is NOT declared: the default write set never writes it.
    static var declaredIdentityValues: [String: String] {
        [GestaltKeys.productType: productType,
         GestaltKeys.hardwareModel: hardwareModel,
         GestaltKeys.cpu: cpu]
    }

    static var transaction: IdentityWriteTransaction {
        IdentityWriteTransaction(kind: .legacyAIIdentityExperiment,
                                 declaredValues: declaredIdentityValues)
    }
}

/// A plist scalar captured with its type, so a restore puts back
/// the exact value AND the exact type (the codebase distinguishes
/// Boolean `true` from integer `1`). Non-scalar values are never
/// captured: the fields this flow touches are scalars by design,
/// and `capture` returning nil for anything else keeps a surprise
/// value out of the record instead of approximating it.
enum LegacyAITypedValue: Codable, Equatable {
    case boolean(Bool)
    case integer(Int64)
    case real(Double)
    case string(String)

    static func capture(_ value: Any?) -> LegacyAITypedValue? {
        guard let value else { return nil }
        switch PlistValueKind.detect(value) {
        case .boolean: return (value as? NSNumber).map { .boolean($0.boolValue) }
        case .integer: return (value as? NSNumber).map { .integer($0.int64Value) }
        case .real: return (value as? NSNumber).map { .real($0.doubleValue) }
        case .string: return (value as? String).map { .string($0) }
        case .dictionary, .array, .data, .date: return nil
        }
    }

    var plistValue: Any {
        switch self {
        case .boolean(let value): return NSNumber(value: value)
        case .integer(let value): return NSNumber(value: value)
        case .real(let value): return NSNumber(value: value)
        case .string(let value): return value
        }
    }

    /// Typed equality against a live plist value: a stored Boolean
    /// never matches a stored integer, even when both read as 1.
    func matches(_ value: Any?) -> Bool {
        guard let value else { return false }
        return LegacyAITypedValue.capture(value) == self
    }
}

/// The experiment's own state record. One record per device; a new
/// run of the flow replaces a finished record, never stacks on it.
struct LegacyAIExperimentRecord: Codable, Equatable {
    enum Phase: String, Codable, Equatable {
        /// Backups taken and the record saved; the write has not
        /// landed (or its outcome is unknown). No restore is owed.
        case prepared
        /// The spoof write landed and was read back.
        case applied
        /// Identity restored through the hardware-restore engine;
        /// region and the AI keys are still in place.
        case identityRestored
        /// Everything the flow changed has been rolled back.
        case rolledBack
    }

    var version = 1
    var phase: Phase
    var createdAt: Date
    var updatedAt: Date
    /// Kernel physical identity at flow start — the ground truth
    /// the eligibility gate and the joint backup check use, never
    /// the (spoofable) cache values.
    var physicalProductType: String
    var physicalBoard: String
    var targetProductType: String
    var targetHardwareModel: String
    var targetCPU: String
    /// Pre-flow values of the four identity fields. A nil entry
    /// means the field was absent before the flow ran.
    var identityBefore: [String: LegacyAITypedValue?]
    /// Pre-flow region code (nil = the key was absent).
    var regionCodeBefore: LegacyAITypedValue?
    /// Pre-flow values of the seven AI keys, by CacheExtra key.
    var aiKeysBefore: [String: LegacyAITypedValue?]
    /// The standard pre-write backup this flow's apply created.
    /// The hardware-restore engine consumes it for both restores;
    /// this record is the joint check on it, never a replacement.
    var preWriteBackupID: String

    /// Every CacheExtra key in the default write set: region code,
    /// the seven AI keys and the three identity fields. The
    /// regulatory model number is not in this set — the default
    /// write set never writes it.
    static var writeSetKeys: Set<String> {
        var keys: Set<String> = [GestaltKeys.regionCode]
        for capability in ChinaUnlock.aiCapabilities { keys.formUnion(capability.keys) }
        keys.formUnion(LegacyAIExperimentTarget.declaredIdentityValues.keys)
        return keys
    }

    /// Captures the pre-flow state from the live document. Returns
    /// nil when any field the flow would touch holds a non-scalar
    /// value the record cannot represent exactly — the flow then
    /// refuses rather than recording an approximation it could not
    /// restore.
    static func capture(from document: GestaltDocument,
                        physicalProductType: String, physicalBoard: String,
                        preWriteBackupID: String) -> LegacyAIExperimentRecord? {
        // `updateValue` (not subscript assignment) so an absent
        // field is recorded as an explicit nil entry: subscript
        // assignment of nil would delete the key and the rollback
        // would silently skip a field it must remove again.
        var identity: [String: LegacyAITypedValue?] = [:]
        for key in GestaltKeys.hardwareIdentity {
            let raw = document.extra[key]
            if raw != nil && LegacyAITypedValue.capture(raw) == nil { return nil }
            identity.updateValue(LegacyAITypedValue.capture(raw), forKey: key)
        }
        let regionRaw = document.extra[GestaltKeys.regionCode]
        if regionRaw != nil && LegacyAITypedValue.capture(regionRaw) == nil { return nil }
        var aiKeys: [String: LegacyAITypedValue?] = [:]
        for capability in ChinaUnlock.aiCapabilities {
            for key in capability.keys {
                let raw = document.extra[key]
                if raw != nil && LegacyAITypedValue.capture(raw) == nil { return nil }
                aiKeys.updateValue(LegacyAITypedValue.capture(raw), forKey: key)
            }
        }
        let now = Date()
        return LegacyAIExperimentRecord(
            phase: .prepared, createdAt: now, updatedAt: now,
            physicalProductType: physicalProductType, physicalBoard: physicalBoard,
            targetProductType: LegacyAIExperimentTarget.productType,
            targetHardwareModel: LegacyAIExperimentTarget.hardwareModel,
            targetCPU: LegacyAIExperimentTarget.cpu,
            identityBefore: identity,
            regionCodeBefore: LegacyAITypedValue.capture(regionRaw),
            aiKeysBefore: aiKeys,
            preWriteBackupID: preWriteBackupID)
    }

    /// The non-identity half of the full rollback: region code and
    /// the seven AI keys back to their pre-flow values (a nil value
    /// removes a key the flow added). Identity fields are NOT here:
    /// they go back through the hardware-restore engine, not
    /// through a staged edit.
    var nonIdentityRollbackValues: [String: LegacyAITypedValue?] {
        var values = aiKeysBefore
        values.updateValue(regionCodeBefore, forKey: GestaltKeys.regionCode)
        return values
    }

    /// Joint verification of the standard backup the restores will
    /// consume: its four identity fields must equal this record's
    /// pre-flow values, and its product type must be the recorded
    /// physical product — the device was unspoofed when the flow
    /// ran, so a backup that disagrees belongs to another flow or
    /// another device and must not be consumed.
    func matchesPreFlowBackup(_ document: GestaltDocument) -> Bool {
        guard document.extra[GestaltKeys.productType] as? String == physicalProductType else { return false }
        for (key, before) in identityBefore {
            if let before {
                guard before.matches(document.extra[key]) else { return false }
            } else if document.extra[key] != nil {
                return false
            }
        }
        return true
    }
}

enum LegacyAIExperimentStore {
    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LilaShift", isDirectory: true)
            .appendingPathComponent("LegacyAIExperiment.json")
    }

    static func load(from url: URL? = nil) -> LegacyAIExperimentRecord? {
        guard let data = try? Data(contentsOf: url ?? fileURL) else { return nil }
        return try? JSONDecoder().decode(LegacyAIExperimentRecord.self, from: data)
    }

    static func save(_ record: LegacyAIExperimentRecord, to url: URL? = nil) throws {
        let target = url ?? fileURL
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(record)
        try data.write(to: target, options: [.atomic])
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

enum LegacyAIExperiment {
    /// Stages the complete default write set onto `document`:
    /// region `LL`, the seven AI keys at their capability enable
    /// values (six Boolean `true`, SiriMode integer 2, taken from
    /// the capability definitions — never hand-copied values), and
    /// the target's three identity fields. Nothing else is touched:
    /// no model number, no sales suffix, no eSIM flags, no CacheData
    /// slots.
    static func stageWriteSet(on document: inout GestaltDocument) {
        document.applyRegion(code: "LL")
        for capability in ChinaUnlock.aiCapabilities {
            for key in capability.keys {
                document.set(capability.values[key] ?? capability.enabled, for: key)
            }
        }
        document.set(LegacyAIExperimentTarget.productType, for: GestaltKeys.productType)
        document.set(LegacyAIExperimentTarget.hardwareModel, for: GestaltKeys.hardwareModel)
        document.set(LegacyAIExperimentTarget.cpu, for: GestaltKeys.cpu)
    }

    /// True when `document` currently reads as this experiment's
    /// applied state: the three identity fields at target values.
    static func readsAsApplied(in document: GestaltDocument) -> Bool {
        document.extra[GestaltKeys.productType] as? String == LegacyAIExperimentTarget.productType
            && document.extra[GestaltKeys.hardwareModel] as? String == LegacyAIExperimentTarget.hardwareModel
            && document.extra[GestaltKeys.cpu] as? String == LegacyAIExperimentTarget.cpu
    }
}
