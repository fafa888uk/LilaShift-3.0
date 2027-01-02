// SPDX-License-Identifier: GPL-3.0-only
//
//  KernelLiveProof.swift
//  LilaShift
//
//  The admission state machine for the experimental kernel
//  channel, layered over the profile gate without changing it.
//
//  The gate's verdict stays exactly what it was: a hard
//  condition on the measured system version alone (inside
//  iOS 27.0–27.2.1 opens, outside does not), with the recorded
//  profile table acting as pure annotation. This file adds the
//  second annotation dimension the live-proof layer provides:
//
//   - The backend resolver proves its layout against the live
//     kernel at session start — every offset from validated
//     objects, nothing from a static table.
//   - A device/build pair whose proof passes is *promoted*: the
//     pair counts as measured-by-this-channel from then on, and
//     the promotion is persisted per pair.
//   - A later proof failure for a promoted pair *revokes* the
//     promotion and keeps the failure reason: a pair that once
//     proved and no longer does is shown as failed-with-reason,
//     never silently as still measured.
//
//  The store is keyed by (productType, osBuild) — the same pair
//  the profile table is keyed by — and holds only the outcome,
//  the reason and the timestamp. It never stores kernel
//  addresses: a proof is per boot, so a persisted record is an
//  annotation about the pair, not a reusable layout.
//

import Foundation

/// Display mapping for the resolver's stage wording. The
/// backend (demo_target.m / KernelBackend.m) reports failures
/// as English stage strings; known stages are shown as a
/// localized sentence, and anything unrecognised falls back to
/// the original string as a secondary diagnostic line — never
/// silently dropped, never presented as if it were a verdict
/// in the user's language.
enum KernelLiveProofReasonText {
    static func localized(_ reason: String) -> String {
        if reason.hasPrefix("live thread kstackptr frame proof found no blocked saved state") {
            return LilaCopy.localized(
                "活证失败：扫描时没有线程处于阻塞的内核保存状态（候选为零），这次采样无法证明布局。技术详情：",
                "Live proof failed: no thread was in a blocked kernel saved state at scan time (zero candidates), so this sample cannot prove the layout. Technical detail: ")
                + reason
        }
        if reason.hasPrefix("live thread kstackptr frame proof was not unique") {
            return LilaCopy.localized(
                "活证失败：内核栈指针槽位出现并列，无法唯一确定，已按失败关闭处理。技术详情：",
                "Live proof failed: the kernel stack pointer slot tied with another slot and could not be uniquely determined; the channel stayed closed. Technical detail: ")
                + reason
        }
        if reason.hasPrefix("live shared cache slide field was not unique") {
            return LilaCopy.localized(
                "活证失败：共享缓存滑动字段无法唯一确定，已按失败关闭处理。技术详情：",
                "Live proof failed: the shared-cache slide field could not be uniquely determined; the channel stayed closed. Technical detail: ")
                + reason
        }
        if reason.hasPrefix("live proc/task/thread layout is ambiguous") {
            return LilaCopy.localized(
                "活证失败：进程/任务/线程布局出现多个候选，无法唯一确定。技术详情：",
                "Live proof failed: the proc/task/thread layout had multiple candidates and could not be uniquely determined. Technical detail: ")
                + reason
        }
        if reason.hasPrefix("KRW has no resolved process") {
            return LilaCopy.localized(
                "活证失败：内核读写后端尚未就绪，布局无法证明。",
                "Live proof failed: the kernel read/write backend is not ready, so the layout cannot be proven.")
        }
        return reason
    }
}

enum KernelLiveProofOutcome: Equatable, Sendable {
    /// No proof has run in this session yet.
    case notRun
    /// The resolver proved the layout against the live kernel in
    /// this session; `summary` is the backend's own one-line
    /// description of what was proven.
    case proven(summary: String)
    /// The last proof attempt failed; `reason` is the resolver's
    /// stage wording.
    case failed(reason: String)
}

/// What the annotation layer may say about a device/build pair,
/// combining the recorded profile (if any) with the live-proof
/// record. The gate verdict itself is computed elsewhere and is
/// not affected by any of this.
enum KernelProofAnnotation: Equatable, Sendable {
    /// A profile-table record exists for the pair.
    case recordedProfile(KernelDeviceProfile)
    /// No table record, but the live proof passed for this pair
    /// (this session, or a persisted promotion from an earlier
    /// session on this channel).
    case liveProven
    /// A proof was attempted for this pair and failed; the
    /// promotion, if any, has been revoked.
    case proofFailed(reason: String)
    /// Nothing is recorded and no proof has passed: the pair is
    /// untested, which is a label, never a block.
    case untested
}

struct KernelLiveProofRecord: Equatable, Sendable {
    var proven: Bool
    var reason: String?
    var updatedAt: Date
}

/// UserDefaults-backed persistence for proof outcomes, one entry
/// per device/build pair.
final class KernelLiveProofStore: @unchecked Sendable {
    static let shared = KernelLiveProofStore()

    private let defaults: UserDefaults
    private let keyPrefix = "kernelChannel.liveProof."

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func key(productType: String, osBuild: String) -> String {
        keyPrefix + productType + "." + osBuild
    }

    func record(productType: String?, osBuild: String?)
        -> KernelLiveProofRecord? {
        guard let productType, let osBuild else { return nil }
        guard let raw = defaults.dictionary(
            forKey: key(productType: productType, osBuild: osBuild))
        else { return nil }
        guard let proven = raw["proven"] as? Bool,
              let stamp = raw["at"] as? TimeInterval else { return nil }
        return KernelLiveProofRecord(
            proven: proven,
            reason: raw["reason"] as? String,
            updatedAt: Date(timeIntervalSince1970: stamp))
    }

    /// A passed proof promotes the pair.
    func markProven(productType: String?, osBuild: String?) {
        guard let productType, let osBuild else { return }
        defaults.set(
            ["proven": true, "at": Date().timeIntervalSince1970],
            forKey: key(productType: productType, osBuild: osBuild))
    }

    /// A failed proof revokes any promotion the pair held and
    /// keeps the reason in its place.
    func markFailed(productType: String?, osBuild: String?,
                    reason: String) {
        guard let productType, let osBuild else { return }
        defaults.set(
            ["proven": false, "reason": reason,
             "at": Date().timeIntervalSince1970],
            forKey: key(productType: productType, osBuild: osBuild))
    }

    /// Folds one session outcome into the store: a pass promotes,
    /// a failure revokes. A session that never ran a proof leaves
    /// the record untouched.
    func apply(_ outcome: KernelLiveProofOutcome,
               productType: String?, osBuild: String?) {
        switch outcome {
        case .notRun:
            break
        case .proven:
            markProven(productType: productType, osBuild: osBuild)
        case .failed(let reason):
            markFailed(productType: productType, osBuild: osBuild,
                       reason: reason)
        }
    }

    /// The annotation for one pair: the recorded profile wins
    /// when present (its grade says where the measurement ran);
    /// otherwise the proof record decides between live-proven,
    /// proof-failed and untested. This session's outcome, when it
    /// exists, is fresher than the persisted record and wins over
    /// it.
    func annotation(productType: String?, osBuild: String?,
                    profile: KernelDeviceProfile?,
                    sessionOutcome: KernelLiveProofOutcome)
        -> KernelProofAnnotation {
        if let profile { return .recordedProfile(profile) }
        switch sessionOutcome {
        case .proven:
            return .liveProven
        case .failed(let reason):
            return .proofFailed(reason: reason)
        case .notRun:
            break
        }
        guard let record = record(productType: productType,
                                  osBuild: osBuild) else {
            return .untested
        }
        if record.proven { return .liveProven }
        return .proofFailed(reason: record.reason
            ?? "live proof failed")
    }
}
