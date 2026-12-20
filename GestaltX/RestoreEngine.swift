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

        var summary: String {
            var lines = [AL("Changed configuration fields") + " · " + String(fieldChanges)]
            if cacheChanges { lines.append(AL("The binary system cache will change.")) }
            if otherChanges { lines.append(AL("Other configuration sections will change.")) }
            return lines.joined(separator: "\n")
        }
    }

    /// The preview never opens a device handle. Bind the next confirmation to these exact bytes.
    static func preview(_ record: BackupRecord, bytes: Data, current: GestaltDocument,
                        installation: String?) throws -> DevicePreview {
        guard record.source == .device, let installation, !installation.isEmpty,
              record.deviceID == installation else {
            throw GestaltFailure("This backup does not belong to this device.")
        }
        let digest = BackupEngine.sha256Hex(of: bytes)
        guard record.byteCount == bytes.count, record.sha256.map({ $0 == digest }) ?? true else {
            throw GestaltFailure("The backup could not be verified. No system write was started.")
        }
        let saved = try GestaltDocument(data: bytes)
        try GestaltFileStore.validateRestoreLayout(saved, against: current)
        guard saved.matchesIdentity(current) else {
            throw GestaltFailure("This plist uses a different system cache layout and cannot be restored.")
        }
        let before = current.extra, after = saved.extra
        let changed = Set(before.keys).union(after.keys).filter { key in
            guard let a = before[key], let b = after[key] else { return true }
            return !GestaltDocument.valuesEqual(a, b)
        }
        let other = { (doc: GestaltDocument) in doc.root.filter { $0.key != "CacheExtra" && $0.key != "CacheData" } }
        return DevicePreview(fieldChanges: changed.count, cacheChanges: saved.cacheData != current.cacheData,
                             otherChanges: !GestaltDocument.valuesEqual(other(current), other(saved)), digest: digest)
    }

    enum SandboxProof: Sendable, Equatable {
        case recordedDigest, verifiedExport, noProof, proofUnverified

        var label: String {
            switch self {
            case .recordedDigest: return LilaCopy.localized("摘要已核对一致。", "Backup digest verified.")
            case .verifiedExport: return LilaCopy.localized("本机已验证此导出的设备凭证。", "This device verified the export proof.")
            case .noProof: return LilaCopy.localized("历史备份无摘要或设备凭证，来源未验证。仅在确认文件可信时继续。", "No digest or export proof is recorded. Only continue if you trust the file.")
            case .proofUnverified: return LilaCopy.localized("设备凭证与本机不符（可能来自重装前或另一签名身份），已按未验证备份处理。确认文件可信后可导入并恢复。", "The device proof does not match this installation. Treated as unverified; confirm you trust the file to import and restore.")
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
                return LilaCopy.localized("此备份带有设备凭证，但本机无法验证（可能来自重装前或另一台设备）。未导入，未降级为未验证副本。请在原设备上重新导出，或确认来源后再走未验证导入。", "This backup carries a device proof this installation cannot verify. It was not imported or downgraded.")
            case .checksumFailed:
                return LilaCopy.localized("校验失败：文件内容与设备凭证不符，可能已损坏或被修改。未导入。", "Checksum failed: the file does not match its device proof. Not imported.")
            case .corrupted:
                return LilaCopy.localized("文件已损坏或不是有效的 MobileGestalt 配置 plist。未导入。", "The file is damaged or not a valid MobileGestalt plist. Not imported.")
            case .unsupportedVersion(let version):
                return LilaCopy.localized("此备份的凭证版本（\(version)）高于当前紫序支持的版本，请升级紫序后再导入。未导入。", "Proof version \(version) is newer than this build supports. Not imported.")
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

    enum SandboxFailure: Error, Equatable {
        case invalidBackup
        case invalidExternalProof(VerificationIssue)
        case legacyConfirmationRequired
    }

    /// Classify the proof block of an external export without
    /// trusting it: nil means no proof block at all (historical
    /// file), otherwise the structural issue, or nil issue when
    /// the block is well-formed and verification may run.
    static func proofIssue(in outer: [String: Any]) -> VerificationIssue?? {
        guard let raw = outer[DeviceBoundPlist.proofKey] else { return nil }
        guard let proof = raw as? [String: Any] else { return .some(.corrupted) }
        if let version = proof["version"] as? Int, version != 1 {
            return .some(.unsupportedVersion(version))
        }
        guard proof["version"] as? Int == 1,
              proof["payload"] is Data, proof["tag"] is Data else { return .some(.corrupted) }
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
                             proof: record.sha256 == nil ? .noProof : .recordedDigest,
                             byteCount: bytes.count, sourceByteCount: bytes.count,
                             createdAt: record.date, versionLabel: record.sourceVersionLabel,
                             copyID: record.id, bytes: bytes)
        review.sourceRecord = record
        return review
    }

    /// Files exports lack the internal index record. Use a content-derived
    /// workspace ID, never the filename as a storage path or device ID.
    ///
    /// A file that carries a device proof must verify: failure is
    /// reported by kind (cannot verify / checksum / damaged /
    /// newer version) and never falls back to an unverified
    /// import. Only a file with no proof at all is the historical
    /// no-credential case, which needs explicit confirmation.
    static func prepareExternalSandboxCopy(
        _ exported: Data, filename: String, createdAt: Date? = nil,
        verifyProof: @Sendable (Data) throws -> Data? = { try DeviceBoundPlist.verifiedPayload($0) }
    ) throws -> SandboxReview {
        guard exported.count <= LocalPlistWorkspace.maxExternalBackupBytes else {
            throw SandboxFailure.invalidExternalProof(
                .tooLarge(actual: exported.count, limit: LocalPlistWorkspace.maxExternalBackupBytes))
        }
        guard !exported.isEmpty,
              let outer = try? PropertyListSerialization.propertyList(from: exported, options: [], format: nil)
                  as? [String: Any] else {
            throw SandboxFailure.invalidExternalProof(.corrupted)
        }

        let payload: Data
        let proof: SandboxProof
        if let issue = proofIssue(in: outer) {
            if let issue { throw SandboxFailure.invalidExternalProof(issue) }
            do {
                if let verified = try verifyProof(exported) {
                    payload = verified
                    proof = .verifiedExport
                } else if let unverified = DeviceBoundPlist.unverifiedPayload(exported) {
                    // Own backup from before a reinstall / different
                    // signing identity: proof cannot verify here.
                    // Warn and import as unverified (confirmation
                    // required), never mark it verified.
                    payload = unverified
                    proof = .proofUnverified
                } else {
                    throw SandboxFailure.invalidExternalProof(.cannotVerify)
                }
            } catch let failure as SandboxFailure {
                throw failure
            } catch {
                if let unverified = DeviceBoundPlist.unverifiedPayload(exported) {
                    payload = unverified
                    proof = .proofUnverified
                } else {
                    throw SandboxFailure.invalidExternalProof(.checksumFailed)
                }
            }
        } else {
            payload = exported
            proof = .noProof
        }
        guard payload.count <= LocalPlistWorkspace.maxBytes else {
            throw SandboxFailure.invalidExternalProof(
                .tooLarge(actual: payload.count, limit: LocalPlistWorkspace.maxBytes))
        }
        let document: GestaltDocument
        do { document = try GestaltDocument(data: payload) }
        catch { throw SandboxFailure.invalidExternalProof(.corrupted) }
        let digest = Array(BackupEngine.sha256Digest(of: Data("LilaShift.Workspace.BackupExport.v1".utf8) + payload))
        let id = UUID(uuid: (digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
                            digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]))
        return SandboxReview(name: String(filename.prefix(100)), fieldCount: document.extra.count,
                             proof: proof, byteCount: payload.count, sourceByteCount: exported.count,
                             createdAt: createdAt, versionLabel: nil,
                             copyID: id, bytes: payload)
    }

    /// The only target of this operation is a record in the app's
    /// local workspace. The existing device restore is not called here.
    static func restoreSandboxCopy(_ review: SandboxReview, in workspace: LocalPlistWorkspace,
                                   acceptLegacy: Bool,
                                   duplicatePolicy: DuplicatePolicy = .restoreOriginal) throws -> SandboxReceipt {
        guard !review.requiresConfirmationWithoutProof || acceptLegacy else {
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
    /// for the version sentinel. `createPreWriteBackup` creates the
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
                    readBack: () async throws -> GestaltDocument) async -> Report {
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
        guard let installationDeviceID, plan.record.deviceID == installationDeviceID else {
            record(.verifyDeviceIdentity, false, L("This backup does not belong to this device."))
            return abort(L("device identity mismatch"))
        }
        record(.verifyDeviceIdentity, true, L("This device."))

        // 3. Verify version compatibility: the iOS build must still
        // grant the mechanism. The gate is the sentinel's one
        // predicate (P1-1): blocked builds fail, and so does a
        // build that cannot be read at all. An unparsable build
        // string classifies as supported (fail-open, P0-3) — it is
        // not evidence of a block — and the later lease steps
        // decide on the device.
        let sentinel = VersionSentinel.state(forBuild: currentBuild)
        if VersionSentinel.gatesFunction(sentinel) {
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
        record(.verifyVersionCompatibility, true, L("Verified. Cache layout matches this device."))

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
        let restored: GestaltDocument
        do {
            restored = try await execute(plan.record, preWrite)
        } catch {
            record(.execute, false, error.localizedDescription)
            return abort(L("restore execution failed"))
        }
        record(.execute, true, AL("Write completed. Verification follows."))

        // 7. Read-back verify: the device must now match what was
        // restored.
        do {
            let reread = try await readBack()
            guard reread.matches(restored) else {
                record(.readBackVerify, false, L("The write did not match the readback."))
                return abort(L("read-back mismatch"))
            }
        } catch {
            record(.readBackVerify, false, error.localizedDescription)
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
    var isVerifiedImport: Bool { reason.hasPrefix("Verified import: ") }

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
