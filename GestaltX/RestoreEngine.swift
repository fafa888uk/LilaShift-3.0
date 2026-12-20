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
        case recordedDigest, verifiedExport, noProof

        var label: String {
            switch self {
            case .recordedDigest: return AL("Backup digest verified.")
            case .verifiedExport: return AL("This device verified the export proof.")
            case .noProof: return AL("No digest or export proof is recorded. Only continue if you trust the file.")
            }
        }
    }

    struct SandboxReview: Sendable {
        let name: String
        let fieldCount: Int
        let proof: SandboxProof
        var digestVerified: Bool { proof == .recordedDigest }
        var requiresConfirmationWithoutProof: Bool { proof == .noProof }
        fileprivate let copyID: UUID
        fileprivate let bytes: Data
    }

    struct SandboxReceipt: Sendable {
        let copy: LocalPlistWorkspace.Record
        let fieldCount: Int
        let changed: Bool
        let proof: SandboxProof
        var digestVerified: Bool { proof == .recordedDigest }
        let verifiedAt: Date
    }

    enum SandboxFailure: Error {
        case invalidBackup, invalidExternalProof, legacyConfirmationRequired
    }

    /// Validate the existing backup format before presenting an offline preview.
    /// No provenance is inferred from a missing digest or from the plist fields.
    static func prepareSandboxCopy(_ record: BackupRecord, bytes: Data) throws -> SandboxReview {
        guard (1...LocalPlistWorkspace.maxBytes).contains(bytes.count), bytes.count == record.byteCount,
              record.sha256.map({ $0 == BackupEngine.sha256Hex(of: bytes) }) ?? true else {
            throw SandboxFailure.invalidBackup
        }
        let document = try GestaltDocument(data: bytes)
        return SandboxReview(name: record.filename, fieldCount: document.extra.count,
                             proof: record.sha256 == nil ? .noProof : .recordedDigest,
                             copyID: record.id, bytes: bytes)
    }

    /// Files exports lack the internal index record. Use a content-derived
    /// workspace ID, never the filename as a storage path or device ID.
    static func prepareExternalSandboxCopy(
        _ exported: Data, filename: String,
        verifyProof: @Sendable (Data) throws -> Data? = { try DeviceBoundPlist.verifiedPayload($0) }
    ) throws -> SandboxReview {
        guard (1...LocalPlistWorkspace.maxExternalBackupBytes).contains(exported.count),
              let outer = try PropertyListSerialization.propertyList(from: exported, options: [], format: nil)
                  as? [String: Any] else { throw SandboxFailure.invalidBackup }

        let payload: Data
        let proof: SandboxProof
        if outer[DeviceBoundPlist.proofKey] != nil {
            if let result = try? verifyProof(exported), let verified = result {
                payload = verified
                proof = .verifiedExport
            } else if let unverified = DeviceBoundPlist.unverifiedPayload(exported) {
                // Own backup whose device proof cannot verify
                // on this installation: import with a warning
                // (noProof confirmation), never reject outright.
                payload = unverified
                proof = .noProof
            } else {
                throw SandboxFailure.invalidExternalProof
            }
        } else {
            payload = exported
            proof = .noProof
        }
        guard (1...LocalPlistWorkspace.maxBytes).contains(payload.count) else { throw SandboxFailure.invalidBackup }
        let document = try GestaltDocument(data: payload)
        let digest = Array(BackupEngine.sha256Digest(of: Data("LilaShift.Workspace.BackupExport.v1".utf8) + payload))
        let id = UUID(uuid: (digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
                            digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]))
        return SandboxReview(name: String(filename.prefix(100)), fieldCount: document.extra.count,
                             proof: proof, copyID: id, bytes: payload)
    }

    /// The only target of this operation is a record in the app's
    /// local workspace. The existing device restore is not called here.
    static func restoreSandboxCopy(_ review: SandboxReview, in workspace: LocalPlistWorkspace,
                                   acceptLegacy: Bool) throws -> SandboxReceipt {
        guard !review.requiresConfirmationWithoutProof || acceptLegacy else {
            throw SandboxFailure.legacyConfirmationRequired
        }
        let result = try workspace.restoreBackupCopy(id: review.copyID, name: review.name, data: review.bytes)
        return SandboxReceipt(copy: result.record, fieldCount: review.fieldCount,
                              changed: result.changed, proof: review.proof, verifiedAt: Date())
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
