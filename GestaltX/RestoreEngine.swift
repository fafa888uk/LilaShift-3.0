// SPDX-License-Identifier: GPL-3.0-only
// Restore engine (Stage 5, DATA_MODELS §5 / ADR-2-08): the
// eight-step restore pipeline. Each step is a gate: a failed step
// records its reason and stops the pipeline — no later step runs
// on a failed gate, and the report always lists all eight steps
// (steps that never ran are marked not-run, never passed).
//
// The engine orchestrates; it does not duplicate the existing
// restore machinery: integrity uses `RestoreIntelligence
// .verifyBackups`, preview uses `RestorePreviewChecklistBuilder`,
// the pre-write backup uses `BackupEngine`, and execution /
// read-back are caller-supplied closures (the manager's commit
// path), so the pipeline cannot drift from the code that actually
// writes. Adoption into `GestaltManager.restore(_:)` is a Stage 6
// handoff item — the UI must supply `allowLegacyNoDigest` from the
// user's explicit confirmation of the legacy warning first.
import CryptoKit
import Foundation

enum RestoreEngine {
    struct DevicePreview: Equatable {
        let fieldChanges: Int
        let cacheChanges: Bool
        let otherChanges: Bool
        let digest: String
        /// Per-field before/after lines (checklist 235): a
        /// recursive comparison of the full plist — CacheExtra
        /// fields and top-level keys alike — with nested paths.
        /// CacheData is binary and layout-bound, so it appears as
        /// a single "changed" line instead of a byte diff.
        let fieldDiff: [String]

        var summary: String {
            var lines = [AL("Changed configuration fields") + " · " + String(fieldChanges)]
            if cacheChanges { lines.append(AL("The binary system cache will change.")) }
            if otherChanges { lines.append(AL("Other configuration sections will change.")) }
            return lines.joined(separator: "\n")
        }

        /// The field-by-field diff, capped for display; the full
        /// count stays available in `fieldDiff`.
        var diffText: String {
            let cap = 200
            var lines = Array(fieldDiff.prefix(cap))
            if fieldDiff.count > cap {
                lines.append("… +\(fieldDiff.count - cap)")
            }
            return lines.joined(separator: "\n")
        }
    }

    /// Recursive plist comparison producing one line per changed
    /// leaf: `path: before → after`. Missing sides render as ∅.
    static func recursiveDiff(before: Any?, after: Any?, path: String, into lines: inout [String]) {
        switch (before, after) {
        case (nil, nil):
            return
        case let (a as [String: Any], b as [String: Any]):
            for key in Set(a.keys).union(b.keys).sorted() {
                recursiveDiff(before: a[key], after: b[key],
                              path: path.isEmpty ? key : path + "." + key, into: &lines)
            }
        case let (a as [Any], b as [Any]):
            if a.count != b.count {
                lines.append("\(path): \(describeValue(before)) → \(describeValue(after))")
            } else {
                for index in a.indices {
                    recursiveDiff(before: a[index], after: b[index],
                                  path: path + "[\(index)]", into: &lines)
                }
            }
        default:
            let equal: Bool
            switch (before, after) {
            case (nil, _), (_, nil): equal = false
            case let (a?, b?): equal = GestaltDocument.valuesEqual(a, b)
            }
            if !equal {
                lines.append("\(path): \(describeValue(before)) → \(describeValue(after))")
            }
        }
    }

    private static func describeValue(_ value: Any?) -> String {
        guard let value else { return "∅" }
        if let data = value as? Data { return "Data(\(data.count) bytes)" }
        let kind = PlistValueKind.detect(value)
        let text = kind.text(for: value)
        return text.count > 80 ? String(text.prefix(80)) + "…" : text
    }

    /// The preview never opens a device handle. Bind the next confirmation to these exact bytes.
    static func preview(_ record: BackupRecord, bytes: Data, current: GestaltDocument,
                        installation: String?) throws -> DevicePreview {
        guard record.canVerifyOrigin(installation: installation) else {
            throw GestaltFailure("This backup does not belong to this device.")
        }
        let digest = BackupEngine.sha256Hex(of: bytes)
        guard record.byteCount == bytes.count, record.sha256.map({ $0 == digest }) ?? true else {
            throw GestaltFailure("The backup could not be verified. No system write was started.")
        }
        let saved = try GestaltDocument(data: bytes)
        try GestaltFileStore.validateRestoreLayout(saved, against: current)
        guard saved.matchesIdentity(current), saved.preservesDeviceIdentity(of: current) else {
            throw GestaltFailure("This backup does not belong to this device.")
        }
        let before = current.extra, after = saved.extra
        let changed = Set(before.keys).union(after.keys).filter { key in
            guard let a = before[key], let b = after[key] else { return true }
            return !GestaltDocument.valuesEqual(a, b)
        }
        let other = { (doc: GestaltDocument) in doc.root.filter { $0.key != "CacheExtra" && $0.key != "CacheData" } }
        // Checklist 235: full recursive diff over both documents.
        // CacheData is compared as a whole (its byte layout is not
        // a field list), so it contributes one summary line.
        var diff: [String] = []
        let beforeRoot = current.root.filter { $0.key != "CacheData" }
        let afterRoot = saved.root.filter { $0.key != "CacheData" }
        recursiveDiff(before: beforeRoot, after: afterRoot, path: "", into: &diff)
        if saved.cacheData != current.cacheData {
            diff.append("CacheData: \(describeValue(current.cacheData)) → \(describeValue(saved.cacheData))")
        }
        return DevicePreview(fieldChanges: changed.count, cacheChanges: saved.cacheData != current.cacheData,
                             otherChanges: !GestaltDocument.valuesEqual(other(current), other(saved)), digest: digest,
                             fieldDiff: diff)
    }

    enum SandboxProof: Sendable, Equatable {
        case recordedDigest, verifiedExport, noProof, proofUnverified

        var label: String {
            switch self {
            case .recordedDigest: return LilaCopy.localized("摘要已核对一致。", "Backup digest verified.")
            case .verifiedExport: return LilaCopy.localized("本机已验证此导出的设备凭证。", "This device verified the export proof.")
            case .noProof: return LilaCopy.localized("历史文件未附来源凭证。请查找本机原始备份，或从原安装重新完整导出。", "No source proof. Look for the local original or export again from the original installation.")
            case .proofUnverified: return LilaCopy.localized("原导入未核实来源，仅供查看。请重新选择原始完整导出核验。", "The earlier import has no verified source. Select the original full export to verify it.")
            }
        }
    }

    /// Why an external backup could not be accepted as verified.
    /// These stay distinct in the UI: a historical file with no
    /// credential at all (`.noProof`, handled by confirmation) is
    /// not the same as a credential that failed, a damaged file,
    /// or a proof written by a newer format version.
    enum VerificationIssue: Sendable, Equatable {
        /// A proof is present but this installation cannot check it
        /// (no key / verifier returned nothing). Never silently
        /// downgraded to an unverified import.
        case cannotVerify
        case credentialUnavailable
        case deidentified
        /// The proof check ran and failed: the bytes do not match
        /// the recorded proof (tampered or from another device).
        case checksumFailed
        /// The file or its proof structure is damaged / not a
        /// MobileGestalt dictionary plist.
        case corrupted
        /// The proof format version is newer than this build knows.
        case unsupportedVersion(Int)
        /// The file exceeds the size limit for its type.
        case tooLarge(actual: Int, limit: Int)

        var message: String {
            switch self {
            case .cannotVerify:
                return LilaCopy.localized("当前安装未取得原导出凭证，来源尚未核实。请查找原安装的本机备份，或从该安装重新完整导出。", "Original export credentials are unavailable. Look for a trusted local backup, or export again from the original installation.")
            case .credentialUnavailable:
                return LilaCopy.localized("本机凭证暂不可用。请解锁设备，回到前台后重新验证。", "The device credential is temporarily unavailable. Unlock the device and retry in the foreground.")
            case .deidentified:
                return LilaCopy.localized("这是脱敏文件，只能用于分享，请选择原始完整备份。", "This de-identified file is for sharing. Select a full original backup.")
            case .checksumFailed:
                return LilaCopy.localized("文件内容与凭证或本地摘要不匹配。签名身份或内容变化均可能导致此结果。未导入，请查找本机原始备份或从原安装重新完整导出。", "Proof or digest mismatch. The signing identity or content may have changed. Look for a local original or export again from the original installation.")
            case .corrupted:
                return LilaCopy.localized("文件已损坏或不是有效的 MobileGestalt 配置 plist。未导入。", "The file is damaged or not a valid MobileGestalt plist. Not imported.")
            case .unsupportedVersion(let version):
                return LilaCopy.localized("当前紫序不支持凭证版本 \(version)，请使用兼容版本重新导出。未导入。", "Proof version \(version) is unsupported. Not imported.")
            case .tooLarge(let actual, let limit):
                let actualText = ByteCountFormatter.string(fromByteCount: Int64(actual), countStyle: .file)
                let limitText = ByteCountFormatter.string(fromByteCount: Int64(limit), countStyle: .file)
                return LilaCopy.localized("文件过大：当前 \(actualText)，此类型上限 \(limitText)。未导入。可改选原始备份文件，或先解压后导入里面的 plist。", "File too large: \(actualText), limit \(limitText). Not imported.")
            }
        }
    }

    /// What already sits in the local workspace for this backup.
    enum DuplicateState: Sendable, Equatable {
        case none
        /// Same bytes already saved; re-import changes nothing.
        case identical
        /// A copy exists and was edited locally. The user picks
        /// keep / save-as-new / restore-original; never overwritten
        /// silently.
        case editedCopy
    }

    enum DuplicatePolicy: Sendable, Equatable {
        case keepEdited, saveAsNew, restoreOriginal
    }

    struct SandboxReview: Sendable {
        let name: String
        let fieldCount: Int
        let proof: SandboxProof
        /// Payload size that will be stored (after unsealing).
        let byteCount: Int
        /// Size of the file the user picked.
        let sourceByteCount: Int
        /// File creation/modification time when known.
        let createdAt: Date?
        /// Version label recorded on the source record, if any.
        let versionLabel: String?
        /// Fields that differ from the currently loaded document,
        /// when one is loaded; nil means "not compared".
        var changedFieldCount: Int?
        var duplicateState: DuplicateState = .none
        /// Set when the review came from an existing library card;
        /// nil for a file the user just picked.
        var sourceRecord: BackupRecord?
        /// Independently verified, same-installation local history. It is
        /// metadata evidence, never the destination for an imported card.
        var matchedOriginal: BackupRecord?
        var digestVerified: Bool { proof == .recordedDigest }
        var requiresConfirmationWithoutProof: Bool { proof == .noProof || proof == .proofUnverified }
        let copyID: UUID
        let bytes: Data
    }

    struct SandboxReceipt: Sendable {
        let copy: LocalPlistWorkspace.Record
        let fieldCount: Int
        let changed: Bool
        let proof: SandboxProof
        var digestVerified: Bool { proof == .recordedDigest }
        let verifiedAt: Date
        var sourceName: String = ""
        var sourceByteCount: Int = 0
        var createdAt: Date?
        var versionLabel: String?
        var changedFieldCount: Int?
        /// The backup-library card registered for this import, so
        /// the imported backup sits next to the first backup with
        /// the same actions. Nil when registration did not happen.
        var importedRecord: BackupRecord?
    }

    enum SandboxFailure: LocalizedError, Equatable {
        case invalidBackup
        case invalidExternalProof(VerificationIssue)
        case legacyConfirmationRequired

        var errorDescription: String? {
            switch self {
            case .invalidBackup: return VerificationIssue.corrupted.message
            case .invalidExternalProof(let issue): return issue.message
            case .legacyConfirmationRequired: return SandboxProof.noProof.label
            }
        }
    }

    /// Classify the proof block of an external export without
    /// trusting it: nil means no proof block at all (historical
    /// file), otherwise the structural issue, or nil issue when
    /// the block is well-formed and verification may run.
    static func proofIssue(in outer: [String: Any]) -> VerificationIssue?? {
        guard let raw = outer[DeviceBoundPlist.proofKey] else { return nil }
        guard let proof = raw as? [String: Any], let rawVersion = proof["version"],
              PlistValueKind.detect(rawVersion) == .integer,
              let version = rawVersion as? Int else { return .some(.corrupted) }
        guard version == 1 else { return .some(.unsupportedVersion(version)) }
        guard let payload = proof["payload"] as? Data, !payload.isEmpty,
              let tag = proof["tag"] as? Data, tag.count == 32 else { return .some(.corrupted) }
        return .some(nil)
    }

    /// Validate the existing backup format before presenting an offline preview.
    /// No provenance is inferred from a missing digest or from the plist fields.
    static func prepareSandboxCopy(_ record: BackupRecord, bytes: Data) throws -> SandboxReview {
        guard bytes.count <= LocalPlistWorkspace.maxBytes else {
            throw SandboxFailure.invalidExternalProof(.tooLarge(actual: bytes.count, limit: LocalPlistWorkspace.maxBytes))
        }
        guard !bytes.isEmpty, bytes.count == record.byteCount,
              record.sha256.map({ $0 == BackupEngine.sha256Hex(of: bytes) }) ?? true else {
            throw SandboxFailure.invalidExternalProof(.checksumFailed)
        }
        let document: GestaltDocument
        do { document = try GestaltDocument(data: bytes) }
        catch { throw SandboxFailure.invalidExternalProof(.corrupted) }
        var review = SandboxReview(name: record.importedDisplayName ?? record.reason,
                             fieldCount: document.extra.count,
                             proof: record.isImportedCard && !record.isVerifiedImport ? .proofUnverified
                                 : (record.sha256 == nil ? .noProof : .recordedDigest),
                             byteCount: bytes.count, sourceByteCount: bytes.count,
                             createdAt: record.date, versionLabel: record.sourceVersionLabel,
                             copyID: record.id, bytes: bytes)
        review.sourceRecord = record
        return review
    }

    typealias ProofVerifier = @Sendable (Data) throws -> Data?

    /// Same parser for import and final export read-back. It has no
    /// implicit access to the library; a bad proof is always a hard stop.
    static func prepareExternalSandboxCopy(
        _ exported: Data, filename: String, createdAt: Date? = nil,
        verifyProof: ProofVerifier = { try DeviceBoundPlist.verifiedPayload($0) }
    ) throws -> SandboxReview {
        try preflight(exported, filename: filename, createdAt: createdAt, verifyProof: verifyProof,
                      lookup: { _ in nil })
    }

    /// Old v1 exports stored no metadata and re-encoded their payload. Match
    /// the complete typed dictionary (not filename, model or a few fields)
    /// to independently indexed, re-read and SHA-checked device history.
    /// Never use a failed authentication as a reason to search for a match.
    static func reviewBackupFile(
        _ exported: Data, filename: String, createdAt: Date? = nil,
        records: [BackupRecord], directory: URL, installation: String,
        verifyProof: ProofVerifier = { try DeviceBoundPlist.verifiedPayload($0) }
    ) throws -> SandboxReview {
        try preflight(exported, filename: filename, createdAt: createdAt, verifyProof: verifyProof) { document in
            for record in records.sorted(by: { $0.date < $1.date }) {
                try Task.checkCancellation()
                guard record.source == .device, record.canVerifyOrigin(installation: installation),
                      [.firstRead, .verifiedFactory, .preModification].contains(record.provenance),
                      let digest = record.sha256, (1...LocalPlistWorkspace.maxBytes).contains(record.byteCount)
                else { continue }
                let index = directory.appendingPathComponent(record.id.uuidString + ".json")
                let file = directory.appendingPathComponent(record.filename)
                guard let metadata = try? LocalPlistWorkspace.readAppBackupFile(index),
                      (try? JSONDecoder().decode(BackupRecord.self, from: metadata)) == record,
                      let original = try? LocalPlistWorkspace.readAppBackupFile(file),
                      original.count == record.byteCount, BackupEngine.sha256Hex(of: original) == digest,
                      let known = try? GestaltDocument(data: original), known.matches(document) else { continue }
                return (record, original)
            }
            return nil
        }
    }

    private static func preflight(
        _ exported: Data, filename: String, createdAt: Date?, verifyProof: ProofVerifier,
        lookup: (GestaltDocument) throws -> (BackupRecord, Data)?
    ) throws -> SandboxReview {
        try Task.checkCancellation()
        guard exported.count <= LocalPlistWorkspace.maxExternalBackupBytes else {
            throw SandboxFailure.invalidExternalProof(
                .tooLarge(actual: exported.count, limit: LocalPlistWorkspace.maxExternalBackupBytes))
        }
        guard !exported.isEmpty,
              var outer = try? PropertyListSerialization.propertyList(from: exported, options: [], format: nil)
                  as? [String: Any] else {
            throw SandboxFailure.invalidExternalProof(.corrupted)
        }
        guard outer["LilaShiftDeidentified"] == nil else { throw SandboxFailure.invalidExternalProof(.deidentified) }
        let payload: Data
        let hasProof = outer[DeviceBoundPlist.proofKey] != nil
        if let issue = proofIssue(in: outer) {
            if let issue { throw SandboxFailure.invalidExternalProof(issue) }
            guard let block = outer.removeValue(forKey: DeviceBoundPlist.proofKey) as? [String: Any],
                  let plain = block["payload"] as? Data else { throw SandboxFailure.invalidExternalProof(.corrupted) }
            payload = plain
        } else {
            payload = exported
        }
        guard payload.count <= LocalPlistWorkspace.maxBytes else {
            throw SandboxFailure.invalidExternalProof(
                .tooLarge(actual: payload.count, limit: LocalPlistWorkspace.maxBytes))
        }
        guard let document = try? GestaltDocument(data: payload),
              document.root[DeviceBoundPlist.proofKey] == nil else {
            throw SandboxFailure.invalidExternalProof(.corrupted)
        }
        var proof: SandboxProof = .noProof
        if hasProof {
            guard GestaltDocument.valuesEqual(outer, document.root) else {
                throw SandboxFailure.invalidExternalProof(.checksumFailed)
            }
            do {
                if let verified = try verifyProof(exported) {
                    guard verified == payload else { throw SandboxFailure.invalidExternalProof(.checksumFailed) }
                    proof = .verifiedExport
                }
            } catch let failure as SandboxFailure { throw failure }
            catch is CancellationError { throw CancellationError() }
            catch let failure as SharedPlistError where failure.proofFailure == .mismatch {
                throw SandboxFailure.invalidExternalProof(.checksumFailed)
            } catch let failure as SharedPlistError where failure.proofFailure == .missingCredential {
                // Only an independent original may be used below, not the external bytes.
            } catch {
                throw SandboxFailure.invalidExternalProof(
                    SharedPlistError.canRetry(error) ? .credentialUnavailable : .cannotVerify)
            }
        }
        let match = try lookup(document)
        let bytes: Data
        if proof == .noProof, let match {
            // No proof or missing key: use ONLY the authenticated local
            // history bytes, not even a semantically equivalent input.
            bytes = match.1
            proof = .recordedDigest
        } else {
            guard !hasProof || proof == .verifiedExport else { throw SandboxFailure.invalidExternalProof(.cannotVerify) }
            bytes = payload
        }
        let digest = Array(BackupEngine.sha256Digest(of: Data("LilaShift.Workspace.BackupExport.v1".utf8) + bytes))
        let id = UUID(uuid: (digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
                            digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]))
        return SandboxReview(name: String(filename.prefix(100)), fieldCount: document.extra.count,
                             proof: proof, byteCount: bytes.count, sourceByteCount: exported.count,
                             createdAt: match?.0.date ?? createdAt, versionLabel: match?.0.sourceVersionLabel,
                             matchedOriginal: match?.0, copyID: id, bytes: bytes)
    }

    static func verifyExport(at url: URL, expected: Data, sealed: Bool,
                             verifyProof: ProofVerifier = { try DeviceBoundPlist.verifiedPayload($0) }) throws {
        let actual = try LocalPlistWorkspace.readAppBackupFile(url, limit: LocalPlistWorkspace.maxExternalBackupBytes)
        guard actual == expected else { throw SandboxFailure.invalidExternalProof(.checksumFailed) }
        try verifyExportData(actual, filename: url.lastPathComponent, sealed: sealed, verifyProof: verifyProof)
    }

    static func verifyExportData(_ data: Data, filename: String, sealed: Bool, verifyProof: ProofVerifier) throws {
        let review = try prepareExternalSandboxCopy(data, filename: filename, verifyProof: verifyProof)
        guard review.proof == (sealed ? .verifiedExport : .noProof) else {
            throw SandboxFailure.invalidExternalProof(.cannotVerify)
        }
    }

    /// The only target of this operation is a record in the app's
    /// local workspace. The existing device restore is not called here.
    static func restoreSandboxCopy(_ review: SandboxReview, in workspace: LocalPlistWorkspace,
                                   acceptLegacy: Bool,
                                   duplicatePolicy: DuplicatePolicy = .restoreOriginal) throws -> SandboxReceipt {
        guard !review.requiresConfirmationWithoutProof ||
                (acceptLegacy && review.proof == .noProof && review.sourceRecord != nil) else {
            throw SandboxFailure.legacyConfirmationRequired
        }
        let result = try workspace.restoreBackupCopy(id: review.copyID, name: review.name,
                                                     data: review.bytes, policy: duplicatePolicy)
        var receipt = SandboxReceipt(copy: result.record, fieldCount: review.fieldCount,
                                     changed: result.changed, proof: review.proof, verifiedAt: Date())
        receipt.sourceName = review.name
        receipt.sourceByteCount = review.sourceByteCount
        receipt.createdAt = review.createdAt
        receipt.versionLabel = review.versionLabel
        receipt.changedFieldCount = review.changedFieldCount
        return receipt
    }

    /// The eight steps of a restore, in order.
    enum Step: String, CaseIterable, Sendable {
        case verifyIntegrity
        case verifyDeviceIdentity
        case verifyVersionCompatibility
        case preview
        case backUpFirst
        case execute
        case readBackVerify
        case report

        /// The user-facing name shown in the Backups view's restore
        /// report. The `rawValue` stays the stable identifier used
        /// in logs and in `StepOutcome` equality.
        var displayName: String {
            switch self {
            case .verifyIntegrity: return L("Verify integrity")
            case .verifyDeviceIdentity: return L("Verify device identity")
            case .verifyVersionCompatibility: return L("Check iOS version")
            case .preview: return L("Preview changes")
            case .backUpFirst: return L("Back up first")
            case .execute: return L("Write changes")
            case .readBackVerify: return L("Read back and verify")
            case .report: return L("Report")
            }
        }
    }

    /// The outcome of one step. `passed` is false for a failed step
    /// and for a step that never ran because an earlier step failed.
    struct StepOutcome: Equatable, Sendable {
        let step: Step
        let passed: Bool
        let detail: String
    }

    /// What to restore. `allowLegacyNoDigest` is true only when the
    /// user explicitly confirmed a legacy backup (no digest) after
    /// seeing the warning — a legacy backup is never restored
    /// silently, and never shown as verified.
    struct Plan: Equatable, Sendable {
        let record: BackupRecord
        let allowLegacyNoDigest: Bool
    }

    /// The pipeline's report (step 8): one outcome per step, in
    /// order, plus the pre-write backup record when one was created.
    /// `succeeded` is true only when all eight steps ran and passed.
    struct Report: Equatable, Sendable {
        let plan: Plan
        let outcomes: [StepOutcome]
        let preWriteBackup: BackupRecord?

        var succeeded: Bool {
            outcomes.count == Step.allCases.count && outcomes.allSatisfy(\.passed)
        }
    }

    /// Runs the eight-step pipeline for `plan` against `snapshot`.
    /// `installationDeviceID` is the random installation ID (never
    /// the UDID); `currentBuild` is the device's iOS build string
    /// for the version sentinel. `accessGranted` (last, so existing
    /// call sites keep their argument order) is the caller's
    /// live-access probe (the same lease the restore itself will
    /// write through): on a sentinel-gated build it is the real
    /// check that can release the version step. `createPreWriteBackup` creates the
    /// step-5 backup; `execute` performs the restore given the
    /// backup record and the pre-write record and returns the
    /// restored document; `readBack` re-reads the device after the
    /// write. The report is always returned, never thrown — a
    /// failure is a failed outcome in it.
    static func run(plan: Plan,
                    snapshot: DocumentSnapshot,
                    installationDeviceID: String?,
                    currentBuild: String?,
                    deviceDisplayName: String,
                    directory: URL? = nil,
                    createPreWriteBackup: (DocumentSnapshot) async throws -> BackupRecord,
                    execute: (BackupRecord, BackupRecord) async throws -> GestaltDocument,
                    readBack: () async throws -> GestaltDocument,
                    rollback: (BackupRecord) async -> Bool = { _ in false },
                    accessGranted: @Sendable () -> Bool = { false }) async -> Report {
        var outcomes: [StepOutcome] = []
        var preWriteBackup: BackupRecord?
        func record(_ step: Step, _ passed: Bool, _ detail: String) {
            outcomes.append(StepOutcome(step: step, passed: passed, detail: detail))
        }
        func abort(_ reason: String) -> Report {
            for step in Step.allCases where !outcomes.contains(where: { $0.step == step }) {
                record(step, false, L("Not run:") + " " + reason)
            }
            return Report(plan: plan, outcomes: outcomes, preWriteBackup: preWriteBackup)
        }

        // 1. Verify integrity: the file must exist, match its byte
        // count and SHA-256, and parse. A legacy backup (no digest)
        // passes only with explicit user confirmation.
        let verifications = RestoreIntelligence.verifyBackups(
            [plan.record], against: snapshot.document, directory: directory)
        guard let verification = verifications.first else {
            record(.verifyIntegrity, false, L("The backup could not be verified. No system changes were made."))
            return abort(L("integrity verification failed"))
        }
        var integrityDetail = L("Verified.")
        switch verification.status {
        case .verified:
            break
        case .legacyNoDigest:
            guard plan.allowLegacyNoDigest else {
                record(.verifyIntegrity, false, L("This is a legacy backup with no recorded digest, so its integrity cannot be verified. No system changes were made."))
                return abort(L("legacy backup without explicit confirmation"))
            }
            // The step passes because the user explicitly confirmed
            // the legacy backup — but the detail must never call it
            // "verified": integrity was not proven.
            integrityDetail = L("Legacy backup — integrity not verified (no digest recorded).")
        case .failed(let reason):
            record(.verifyIntegrity, false, reason)
            return abort(L("integrity verification failed"))
        case .notFound:
            record(.verifyIntegrity, false, L("Backup file not found."))
            return abort(L("backup file not found"))
        }
        if verification.layoutMatchesCurrent == false {
            record(.verifyIntegrity, false, L("Verified, but the cache layout differs from this device."))
            return abort(L("cache layout differs from this device"))
        }
        record(.verifyIntegrity, true, integrityDetail)

        // 2. Verify device identity: the backup must belong to this
        // installation. Fail closed when no installation ID exists.
        guard snapshot.source == .device, let installationDeviceID,
              plan.record.canVerifyOrigin(installation: installationDeviceID) else {
            record(.verifyDeviceIdentity, false, L("This backup does not belong to this device."))
            return abort(L("device identity mismatch"))
        }
        record(.verifyDeviceIdentity, true, L("This device."))

        // 3. Verify version compatibility: the iOS build must still
        // grant a write route. The sentinel classifies the legacy
        // worse_query mechanism only (P1-1): a gated build — blocked,
        // or a build that cannot be read at all — fails here *unless*
        // the caller's live-access probe granted the lease anyway
        // (the GX D-layer route behind the same acquisition, the
        // route the execute step itself writes through). The probe
        // is the real check; when it denies, the step fails with
        // the sentinel's reason, exactly as before. An unparsable
        // build string classifies as supported (fail-open, P0-3) —
        // it is not evidence of a block — and the later lease steps
        // decide on the device.
        let sentinel = VersionSentinel.state(forBuild: currentBuild)
        if VersionSentinel.gatesFunction(sentinel), !accessGranted() {
            switch sentinel {
            case .blocked(let build):
                record(.verifyVersionCompatibility, false,
                       L("This iOS version blocks the mechanism.") + " (\(build))")
                return abort(L("iOS version blocks the mechanism"))
            default:
                record(.verifyVersionCompatibility, false,
                       L("The iOS build could not be confirmed, so the monitor cannot tell whether the mechanism is granted on this version."))
                return abort(L("iOS build could not be confirmed"))
            }
        }
        if VersionSentinel.gatesFunction(sentinel) {
            // Released by the actual lease on a gated build: the
            // pass detail says so, never a silent pass.
            record(.verifyVersionCompatibility, true,
                   L("Verified. This iOS build blocks the legacy mechanism, but live device access was granted, so the restore can proceed."))
        } else {
            record(.verifyVersionCompatibility, true, L("Verified. Cache layout matches this device."))
        }

        // 4. Preview: the restore checklist must have no failed
        // check (unknown checks are shown, not passed silently).
        let layout = try? LayoutResolver.resolve(cacheUUID: snapshot.document.cacheUUID,
                                                 cacheData: snapshot.document.cacheData)
        let checklist = RestorePreviewChecklistBuilder.buildForBackup(
            record: plan.record, verifications: verifications,
            deviceID: installationDeviceID, deviceDisplayName: deviceDisplayName,
            current: snapshot.document, layout: layout)
        guard checklist.noCheckFailed else {
            record(.preview, false, checklist.fileIntegrity)
            return abort(L("restore preview has a failed check"))
        }
        record(.preview, true, L("Restore preview checked."))

        // 5. Back up first: a fresh pre-write backup of the current
        // state, before anything is written.
        do {
            preWriteBackup = try await createPreWriteBackup(snapshot)
        } catch {
            record(.backUpFirst, false, error.localizedDescription)
            return abort(L("pre-write backup failed"))
        }
        record(.backUpFirst, true, L("Backup saved."))

        // 6. Execute the restore through the caller's path.
        guard let preWrite = preWriteBackup else {
            record(.execute, false, L("Pre-write backup missing. No system changes were made."))
            return abort(L("pre-write backup missing"))
        }
        // A write that failed midway, or whose read-back does
        // not match, must not leave the device in the
        // half-restored state: the pre-write backup is written
        // back automatically and the rollback's own result is
        // recorded in the failing step's detail — success is
        // never claimed for the rollback either; its outcome
        // is stated, and on failure the pre-write backup stays
        // in the library for a manual restore.
        func rollbackNote() async -> String {
            if await rollback(preWrite) {
                return L("Rolled back to the pre-write backup automatically.")
            }
            return L("Automatic rollback FAILED — restore the pre-write backup manually from the backup library.")
        }
        let restored: GestaltDocument
        do {
            restored = try await execute(plan.record, preWrite)
        } catch {
            let note = await rollbackNote()
            record(.execute, false, error.localizedDescription + " " + note)
            return abort(L("restore execution failed"))
        }
        record(.execute, true, AL("Write completed. Verification follows."))

        // 7. Read-back verify: the device must now match what was
        // restored.
        do {
            let reread = try await readBack()
            guard reread.matches(restored) else {
                let note = await rollbackNote()
                record(.readBackVerify, false, L("The write did not match the readback.") + " " + note)
                return abort(L("read-back mismatch"))
            }
        } catch {
            let note = await rollbackNote()
            record(.readBackVerify, false, error.localizedDescription + " " + note)
            return abort(L("read-back failed"))
        }
        record(.readBackVerify, true, L("Readback: verified."))

        // 8. Report.
        record(.report, true, L("Restore complete."))
        return Report(plan: plan, outcomes: outcomes, preWriteBackup: preWriteBackup)
    }
}


extension BackupRecord {
    /// Cards registered from a user-picked backup file. They sit in
    /// the same library as the first backup, with the same actions,
    /// but their provenance stays imported history — never device
    /// state — and the reason carries the original file name.
    var isImportedCard: Bool {
        source == .local && provenance == .importedHistory
            && (reason.hasPrefix("Imported backup: ") || reason.hasPrefix("Verified import: "))
    }

    /// The import proof verified on this device at import time.
    /// A plain historical file is an imported card too, but its
    /// origin was never verified and the UI must say so.
    var isVerifiedImport: Bool {
        isImportedCard && reason.hasPrefix("Verified import: ") && sha256?.count == 64 && byteCount > 0
    }

    /// A local workspace hash proves only integrity. Reject old derived
    /// device records produced by restoring an unverified import on 44.
    /// This gate never replaces the byte-count, digest and live layout checks.
    func canVerifyOrigin(installation: String?) -> Bool {
        guard let installation, !installation.isEmpty, installation == deviceID else { return false }
        if source == .device { return provenance != .importedHistory }
        return isVerifiedImport
    }

    var importedDisplayName: String? {
        guard isImportedCard, let separator = reason.range(of: ": ") else { return nil }
        return String(reason[separator.upperBound...])
    }

    var cardTitle: String {
        if isImportedCard {
            return LilaCopy.localized("导入的备份", "Imported backup")
        }
        return L(reason)
    }
}
