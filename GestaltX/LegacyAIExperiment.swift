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

    /// The record format version this build writes.
    static let currentVersion = 1
    /// Every format version the typed reader accepts. A file
    /// carrying any other version is reported as
    /// `.unsupportedVersion` and preserved read-only: never
    /// overwritten, never guessed at, never cleared. There is no
    /// older migratable format — the version field has been
    /// written since the record was introduced — so a file
    /// without one is structurally invalid, not a "version 0".
    static let supportedVersions: Set<Int> = [currentVersion]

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
        backupCheck(against: document) == .match
    }

    /// The typed form of the joint backup check: "the backup is
    /// not there" and "the backup is there but disagrees" are
    /// different situations with different remedies, and a caller
    /// deciding whether a restore may proceed must not have to
    /// collapse them into one Boolean.
    func backupCheck(against document: GestaltDocument?) -> LegacyAIExperimentBackupCheck {
        guard let document else { return .backupMissing }
        guard document.extra[GestaltKeys.productType] as? String == physicalProductType else {
            return .backupMismatch(reason: "backup product type is not the recorded physical product")
        }
        for (key, before) in identityBefore {
            if let before {
                guard before.matches(document.extra[key]) else {
                    return .backupMismatch(reason: "backup field \(key) differs from the pre-flow value")
                }
            } else if document.extra[key] != nil {
                return .backupMismatch(reason: "backup field \(key) is present but was absent before the flow")
            }
        }
        return .match
    }

    /// True when `other` is a later state of THIS experiment run
    /// (a phase transition saved by the same flow), as opposed to
    /// a new run trying to take the record's place. The store's
    /// overwrite guard keys on this: transitions of one run may
    /// replace its own record; a different run may not replace an
    /// unfinished one.
    func isSameExperiment(as other: LegacyAIExperimentRecord) -> Bool {
        createdAt == other.createdAt
            && preWriteBackupID == other.preWriteBackupID
            && physicalProductType == other.physicalProductType
            && physicalBoard == other.physicalBoard
    }
}

/// The outcome of the joint check between an experiment record
/// and the standard pre-write backup its restores consume.
enum LegacyAIExperimentBackupCheck: Equatable {
    /// The backup agrees with the record's pre-flow values.
    case match
    /// No backup document was available to check at all.
    case backupMissing
    /// A backup was available but disagrees with the record; it
    /// must not be consumed. The reason names the first mismatch.
    case backupMismatch(reason: String)
}

/// The typed result of reading the experiment record file. The
/// store's old `load` collapsed every failure into the same nil
/// as "no record exists" (LS-AUDIT-0011/0012): a corrupted file,
/// an unknown format version and a genuinely absent file were
/// indistinguishable, so the flow could treat a device with an
/// unreadable record as a device with no experiment and start a
/// new run on top of it. Every state a caller might act on is a
/// distinct case here, and only a file that truly does not exist
/// is `.missing`.
enum LegacyAIExperimentReadResult: Equatable {
    /// No record file exists. This is the ONLY case that means
    /// "no history".
    case missing
    /// The file decoded and passed every structural check.
    case valid(LegacyAIExperimentRecord)
    /// The file exists but is not intact JSON (empty, truncated,
    /// or otherwise unparseable).
    case corrupted(reason: String)
    /// The file exists but could not be read at all (I/O error,
    /// a directory in its place, permissions).
    case unreadable(reason: String)
    /// The file is intact JSON whose format version this build
    /// does not support. The record is preserved read-only.
    case unsupportedVersion(found: Int64, supported: [Int])
    /// The file names a phase this build does not know.
    case unsupportedPhase(String)
    /// The file is intact JSON but a required field is missing
    /// or carries the wrong type (including a non-integer
    /// `version`, an unrepresentable number, or a non-finite
    /// value): the structure cannot be trusted as a record.
    case invalidStructure(reason: String)

    /// The record, when the read was `.valid`.
    var record: LegacyAIExperimentRecord? {
        guard case .valid(let record) = self else { return nil }
        return record
    }

    /// True when a human (or a deliberate resolution flow) must
    /// deal with the file before any new experiment may start:
    /// something IS there, and it is not a usable record.
    var requiresReview: Bool {
        switch self {
        case .missing, .valid: return false
        case .corrupted, .unreadable, .unsupportedVersion, .unsupportedPhase, .invalidStructure:
            return true
        }
    }
}

/// Why the store refused a save. A refusal always leaves the
/// existing file byte-for-byte untouched.
enum LegacyAIExperimentStoreError: Error, Equatable {
    /// The file on disk is not a usable record (corrupted,
    /// unreadable, unsupported version/phase, invalid structure).
    /// It is evidence of a past experiment and is never treated
    /// as an empty slot.
    case wouldOverwriteUnresolvedRecord(String)
    /// A different experiment run is still unfinished (prepared,
    /// applied, or identity-restored). Only a fully rolled-back
    /// record may be replaced by a new run.
    case wouldOverwriteActiveExperiment(phase: LegacyAIExperimentRecord.Phase)
    /// The write landed but the read-back did not reproduce the
    /// record; the previous file contents were restored.
    case readBackVerificationFailed(String)
}

extension LegacyAIExperimentStoreError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .wouldOverwriteUnresolvedRecord(let detail):
            return "The existing experiment record could not be read (\(detail)); it was left untouched instead of being overwritten."
        case .wouldOverwriteActiveExperiment(let phase):
            return "Another experiment run is still open (phase: \(phase.rawValue)); its record was left untouched."
        case .readBackVerificationFailed(let detail):
            return "The experiment record failed read-back verification (\(detail)); the previous record was restored."
        }
    }
}

enum LegacyAIExperimentStore {
    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LilaShift", isDirectory: true)
            .appendingPathComponent("LegacyAIExperiment.json")
    }

    /// The typed read. Pure: it never writes, migrates in place,
    /// or deletes, so reading the same file twice always yields
    /// the same result and leaves the file byte-for-byte intact —
    /// including for versions this build does not support, which
    /// are preserved read-only for a build that does.
    static func read(from url: URL? = nil) -> LegacyAIExperimentReadResult {
        let target = url ?? fileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory) else {
            return .missing
        }
        guard !isDirectory.boolValue else {
            return .unreadable(reason: "a directory occupies the record path")
        }
        let data: Data
        do {
            data = try Data(contentsOf: target)
        } catch {
            return .unreadable(reason: error.localizedDescription)
        }
        guard !data.isEmpty else {
            return .corrupted(reason: "the record file is empty")
        }
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: data)
        } catch {
            return .corrupted(reason: "the record file is not intact JSON")
        }
        guard let object = parsed as? [String: Any] else {
            return .invalidStructure(reason: "the record root is not a JSON object")
        }
        // Version gate, checked on the raw tree so an unsupported
        // or mistyped version is reported as itself instead of
        // surfacing as a generic decode failure. The version must
        // be a strict integer: Boolean `true` is not 1 and the
        // real number 1.0 is not 1 (the same type discipline the
        // record's typed values enforce).
        guard let rawVersion = object["version"] else {
            return .invalidStructure(reason: "the record has no version field")
        }
        switch PlistValueKind.detect(rawVersion) {
        case .integer:
            break
        case .boolean:
            return .invalidStructure(reason: "the version field is a Boolean, not an integer")
        case .real:
            return .invalidStructure(reason: "the version field is a real number, not an integer")
        case .string, .dictionary, .array, .data, .date:
            return .invalidStructure(reason: "the version field is not a number")
        }
        guard let versionNumber = rawVersion as? NSNumber else {
            return .invalidStructure(reason: "the version field is not a number")
        }
        let version = versionNumber.int64Value
        guard LegacyAIExperimentRecord.supportedVersions.contains(Int(version)) else {
            return .unsupportedVersion(
                found: version,
                supported: LegacyAIExperimentRecord.supportedVersions.sorted())
        }
        // Phase gate, for the same reason: an unknown phase is a
        // distinct state, not generic corruption.
        guard let rawPhase = object["phase"] else {
            return .invalidStructure(reason: "the record has no phase field")
        }
        guard let phaseName = rawPhase as? String else {
            return .invalidStructure(reason: "the phase field is not a string")
        }
        guard LegacyAIExperimentRecord.Phase(rawValue: phaseName) != nil else {
            return .unsupportedPhase(phaseName)
        }
        // Strict decode. Every failure is classified, never
        // collapsed: a missing required field, a wrongly typed
        // field, an out-of-range number and damaged JSON are all
        // different from "no record", and from each other.
        let record: LegacyAIExperimentRecord
        do {
            record = try JSONDecoder().decode(LegacyAIExperimentRecord.self, from: data)
        } catch let error as DecodingError {
            return classify(error)
        } catch {
            return .corrupted(reason: "the record could not be decoded")
        }
        // Post-decode validation of what the decoder cannot see:
        // a syntactically valid file can still carry a non-finite
        // timestamp or typed value (e.g. `1e999`), which no
        // restore may ever consume. Numbers JSON cannot represent
        // exactly have already failed the decode above.
        guard record.createdAt.timeIntervalSinceReferenceDate.isFinite,
              record.updatedAt.timeIntervalSinceReferenceDate.isFinite else {
            return .invalidStructure(reason: "a record timestamp is not a finite number")
        }
        let typedValues = Array(record.identityBefore.values) + Array(record.aiKeysBefore.values)
            + [record.regionCodeBefore]
        for typedValue in typedValues {
            if case .real(let value) = typedValue, !value.isFinite {
                return .invalidStructure(reason: "a recorded value is not a finite number")
            }
        }
        return .valid(record)
    }

    private static func classify(_ error: DecodingError) -> LegacyAIExperimentReadResult {
        switch error {
        case .dataCorrupted(let context):
            return .corrupted(reason: context.debugDescription)
        case .keyNotFound(let key, _):
            return .invalidStructure(reason: "a required field is missing: \(key.stringValue)")
        case .typeMismatch(let type, let context):
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            return .invalidStructure(reason: "a field has the wrong type (expected \(type) at \(path))")
        case .valueNotFound(_, let context):
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            return .invalidStructure(reason: "a required field has no value at \(path)")
        @unknown default:
            return .corrupted(reason: "the record could not be decoded")
        }
    }

    /// Compatibility load for DISPLAY ONLY (e.g. rendering whether
    /// a record exists). It is implemented on top of `read`, and
    /// it still answers nil for every non-valid state — callers
    /// making safety decisions (starting a run, restoring,
    /// deleting) must use `read` and handle `requiresReview`
    /// states explicitly instead of treating them as "no record".
    static func load(from url: URL? = nil) -> LegacyAIExperimentRecord? {
        read(from: url).record
    }

    /// The guarded save. The record file is the only on-disk
    /// evidence of what the flow changed, so a save may only:
    /// - create the file when none exists;
    /// - replace a record of the SAME experiment run (its own
    ///   phase transitions);
    /// - replace a fully rolled-back record with a new run.
    /// Anything else — an unfinished run of a different
    /// experiment, or a file that cannot be read as a valid
    /// record at all — is refused and left byte-for-byte
    /// untouched. After writing, the file is read back and must
    /// reproduce the record exactly; if it does not, the previous
    /// contents are restored and the save throws.
    static func save(_ record: LegacyAIExperimentRecord, to url: URL? = nil) throws {
        let target = url ?? fileURL
        switch read(from: target) {
        case .missing:
            break
        case .valid(let current):
            if current.isSameExperiment(as: record) {
                break
            }
            guard current.phase == .rolledBack else {
                throw LegacyAIExperimentStoreError.wouldOverwriteActiveExperiment(phase: current.phase)
            }
        case .corrupted(let reason):
            throw LegacyAIExperimentStoreError.wouldOverwriteUnresolvedRecord("corrupted: \(reason)")
        case .unreadable(let reason):
            throw LegacyAIExperimentStoreError.wouldOverwriteUnresolvedRecord("unreadable: \(reason)")
        case .unsupportedVersion(let found, _):
            throw LegacyAIExperimentStoreError.wouldOverwriteUnresolvedRecord("unsupported version \(found)")
        case .unsupportedPhase(let phase):
            throw LegacyAIExperimentStoreError.wouldOverwriteUnresolvedRecord("unsupported phase \(phase)")
        case .invalidStructure(let reason):
            throw LegacyAIExperimentStoreError.wouldOverwriteUnresolvedRecord("invalid structure: \(reason)")
        }
        let previous = try? Data(contentsOf: target)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(record)
        try data.write(to: target, options: [.atomic])
        guard case .valid(let stored) = read(from: target), stored == record else {
            // The write landed but does not read back as the
            // record: put the previous state back rather than
            // leaving an unverified file in the record's place.
            if let previous {
                try? previous.write(to: target, options: [.atomic])
            } else {
                try? FileManager.default.removeItem(at: target)
            }
            throw LegacyAIExperimentStoreError.readBackVerificationFailed(
                "the stored record did not match the record that was saved")
        }
    }

    /// The throwing delete. Deleting the record is a safety
    /// decision (it destroys the only restore evidence), so a
    /// failure must surface to the caller instead of being
    /// swallowed. Deleting an absent file is a success.
    static func deleteRecord(from url: URL? = nil) throws {
        let target = url ?? fileURL
        guard FileManager.default.fileExists(atPath: target.path) else { return }
        try FileManager.default.removeItem(at: target)
    }

    /// Compatibility wrapper kept for existing call sites;
    /// new code should use `deleteRecord` and handle its error.
    static func clear() {
        try? deleteRecord()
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
