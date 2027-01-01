// SPDX-License-Identifier: GPL-3.0-only
//
//  KernelSession.swift
//  LilaShift
//
//  Session state machine for the experimental kernel channel:
//
//    off -> starting -> ready -> closing -> off
//    any start failure -> failed(reason), with no half-open state
//    relaunch after an unclean end -> expired (the old session
//    died with the process or the reboot; changes it wrote live
//    in SpringBoard's memory and may still be in effect there —
//    they only clear on reboot, and the fresh journal is empty,
//    so they cannot be rolled back from here)
//
//  The window check runs before any backend call: a system
//  outside iOS 27.0–27.2.1 never reaches backend setup. The
//  device/build pair table is annotation only — an unrecorded
//  pair inside the window is labelled untested and still
//  opens. Closing the session first rolls the undo journal
//  back, entry by entry, and only then tears the backend down.
//

import Combine
import Foundation

/// The lab's three display states, kept distinct on purpose:
/// an in-window device with the channel not yet enabled is not
/// "unsupported", and an out-of-window device is not "just
/// closed". `supported` carries the annotation-layer profile:
/// the recorded pair, or nil when this pair is untested.
enum KernelChannelGateState: Equatable, Sendable {
    case supported(profile: KernelDeviceProfile?)
    case unsupported(reason: String)
    case channelClosed
}

@MainActor
final class KernelSession: ObservableObject {
    enum Phase: Equatable {
        case off
        case starting
        case ready
        case closing
        case failed(String)
        case expired
    }

    @Published private(set) var phase: Phase
    @Published private(set) var remoteCallAvailable = false
    @Published private(set) var backlightFadeApplied = false
    @Published private(set) var wakeAnimationApplied = false
    @Published private(set) var logLines: [String] = []
    @Published private(set) var lastRollbackOutcomes: [KernelRollbackOutcome] = []
    /// This session's live-proof outcome. Session start runs the
    /// proof automatically once the raw kernel session is up;
    /// this is the annotation layer's view of the result.
    @Published private(set) var liveProof: KernelLiveProofOutcome = .notRun

    let profileVerdict: KernelProfileVerdict
    let journal = KernelUndoJournal()

    private let productType: String?
    private let osBuild: String?
    private let proofStore = KernelLiveProofStore.shared

    private static let consentKey = "kernelChannel.riskAccepted.v1"
    private static let wasActiveKey = "kernelChannel.sessionWasActive.v1"

    var consentAccepted: Bool {
        get { UserDefaults.standard.bool(forKey: Self.consentKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.consentKey) }
    }

    init(identity: SystemDeviceIdentitySource = SystemDeviceIdentitySource()) {
        productType = identity.productType
        osBuild = identity.osBuild
        profileVerdict = KernelProfileGate.verdict(
            productType: identity.productType,
            osBuild: identity.osBuild,
            osVersion: identity.osVersion)
        // A flag left over from a previous process means that
        // session ended without a clean close (process death or
        // reboot). Its changes died with it; say so instead of
        // presenting a stale "active" state.
        phase = UserDefaults.standard.bool(forKey: Self.wasActiveKey)
            ? .expired : .off
    }

    // MARK: - Gate

    var gateState: KernelChannelGateState {
        switch profileVerdict {
        case .inWindow(let profile):
            return consentAccepted
                ? .supported(profile: profile)
                : .channelClosed
        case .outOfWindow(let reason):
            return .unsupported(reason: reason)
        }
    }

    /// The annotation layer's combined label for this pair: the
    /// recorded profile when one exists, otherwise this pair's
    /// live-proof standing (promoted by a pass, revoked by a
    /// failure, untested when neither has happened). Annotation
    /// only — the gate verdict above never reads this.
    var proofAnnotation: KernelProofAnnotation {
        proofStore.annotation(
            productType: productType, osBuild: osBuild,
            profile: profileVerdict.matchedProfile,
            sessionOutcome: liveProof)
    }

    /// Folds the backend's current proof state into the session
    /// and the persistent store. Called after session start and
    /// after a manual re-run.
    private func refreshLiveProof() {
        if KernelBackendLiveProofPassed() {
            liveProof = .proven(
                summary: KernelBackendLiveProofSummary()
                    ?? "layout resolved")
        } else if let reason = KernelBackendLiveProofFailureReason() {
            liveProof = .failed(reason: reason)
        } else {
            liveProof = .notRun
        }
        proofStore.apply(liveProof, productType: productType,
                         osBuild: osBuild)
    }

    /// Re-runs the live proof against the running session and
    /// returns a user-facing result line. A pass promotes this
    /// pair in the annotation layer; a failure revokes any
    /// promotion and keeps the reason.
    func runLiveProof() async -> String {
        guard phase == .ready else {
            return LilaCopy.localized(
                "会话未就绪，无法运行活证。",
                "The session is not ready, so the live proof cannot run.")
        }
        let sink = KernelLogSink()
        let logger: @Sendable (String) -> Void = { sink.append($0) }
        let result = await Task.detached(priority: .userInitiated) {
            var error: NSError?
            let ok = KernelBackendRunLiveProof({ logger($0) }, &error)
            return (ok, error?.localizedDescription)
        }.value
        logLines = sink.lines
        refreshLiveProof()
        remoteCallAvailable = KernelBackendRemoteCallAvailable()
        if result.0 {
            return LilaCopy.localized(
                "活证通过：布局已在当前内核上逐项证明。",
                "Live proof passed: the layout is proven against the live kernel.")
        }
        return result.1 ?? LilaCopy.localized(
            "活证失败。", "Live proof failed.")
    }

    // The bridge from this gate state into the app's three-state
    // capability vocabulary lives in
    // GestaltX/KernelSessionCapabilityBridge.swift: that
    // vocabulary belongs to the app target's gate layer, so the
    // bridge sits there, not in this shared channel tree (the
    // standalone lab target has no gate layer and presents the
    // gate state directly).

    // MARK: - Lifecycle

    func acceptConsent() {
        consentAccepted = true
        objectWillChange.send()
    }

    func start() async {
        guard case .inWindow = profileVerdict else { return }
        guard consentAccepted else { return }
        switch phase {
        case .off, .expired, .failed: break
        case .starting, .ready, .closing: return
        }
        phase = .starting
        let sink = KernelLogSink()
        let logger: @Sendable (String) -> Void = { sink.append($0) }
        let started = await Task.detached(priority: .userInitiated) {
            var error: NSError?
            let ok = KernelBackendInitialize({ logger($0) }, &error)
            return (ok, error?.localizedDescription)
        }.value
        logLines = sink.lines
        guard started.0 else {
            // No half-open state: tear down whatever partial
            // setup happened before reporting the failure.
            await Task.detached { KernelBackendTeardown() }.value
            liveProof = .notRun
            phase = .failed(started.1 ?? LilaCopy.localized(
                "内核会话建立失败。", "Kernel session setup failed."))
            return
        }
        // Session start already ran the live proof inside the
        // backend; fold its outcome into the annotation layer
        // (a pass promotes this pair, a failure revokes).
        refreshLiveProof()
        remoteCallAvailable = KernelBackendRemoteCallAvailable()
        UserDefaults.standard.set(true, forKey: Self.wasActiveKey)
        phase = .ready
    }

    func close() async {
        guard phase == .ready else { return }
        phase = .closing
        if journal.entries.contains(where: { entry in
            if case .wakeSlot = entry.payload { return !entry.restored }
            return false
        }) {
            _ = await restoreWakeAnimation()
        }
        if journal.entries.contains(where: { entry in
            if case .backlightFade = entry.payload { return !entry.restored }
            return false
        }) {
            _ = await restoreBacklightFade()
        }
        await Task.detached { KernelBackendTeardown() }.value
        UserDefaults.standard.set(false, forKey: Self.wasActiveKey)
        remoteCallAvailable = false
        backlightFadeApplied = false
        wakeAnimationApplied = false
        // The proof is per session and per boot: the next session
        // proves again. The persisted per-pair record stays as
        // annotation history.
        liveProof = .notRun
        journal.pruneRestored()
        phase = .off
    }

    // MARK: - Milestone-1 payload: backlight fade off

    func applyBacklightFadeOff() async -> String? {
        guard phase == .ready, remoteCallAvailable else {
            return LilaCopy.localized(
                "会话或远程调用面未就绪，无法应用。",
                "The session or its remote-call surface is not ready.")
        }
        let sink = KernelLogSink()
        let logger: @Sendable (String) -> Void = { sink.append($0) }
        let result = await Task.detached(priority: .userInitiated) {
            var changes: NSArray?
            var error: NSError?
            let ok = KernelBackendApplyBacklightFadeOff(
                &changes, { logger($0) }, &error)
            let recorded = (changes as? [KernelBacklightChange]) ?? []
            return (ok, recorded, error?.localizedDescription)
        }.value
        logLines = sink.lines
        guard result.0 else { return result.2 }
        for change in result.1 {
            journal.record(
                payload: .backlightFade(settingsObject: change.settingsObject),
                originalBits: change.originalBits, appliedBits: 0)
        }
        backlightFadeApplied = true
        return nil
    }

    @discardableResult
    func restoreBacklightFade() async -> String? {
        let pending = journal.entries.filter { entry in
            guard !entry.restored else { return false }
            if case .backlightFade = entry.payload { return true }
            return false
        }
        guard !pending.isEmpty else {
            backlightFadeApplied = false
            return nil
        }
        let changes = pending.map { entry -> KernelBacklightChange in
            let change = KernelBacklightChange()
            if case .backlightFade(let object) = entry.payload {
                change.settingsObject = object
            }
            change.originalBits = entry.originalBits
            return change
        }
        let sink = KernelLogSink()
        let logger: @Sendable (String) -> Void = { sink.append($0) }
        let result = await Task.detached(priority: .userInitiated) {
            var error: NSError?
            let ok = KernelBackendRestoreBacklightFade(
                changes, { logger($0) }, &error)
            return (ok, error?.localizedDescription)
        }.value
        logLines = sink.lines
        if result.0 {
            for entry in pending { journal.markRestored(entryID: entry.id) }
            lastRollbackOutcomes = pending.map {
                KernelRollbackOutcome(entryID: $0.id, label: $0.label,
                                      restored: true,
                                      detail: "original value written back and verified")
            }
            backlightFadeApplied = false
            return nil
        }
        // The backend restore stops at the first entry that does
        // not verify; which earlier entries already landed is not
        // knowable from here, so every pending entry stays marked
        // unrestored and the failure is reported as-is.
        lastRollbackOutcomes = pending.map {
            KernelRollbackOutcome(entryID: $0.id, label: $0.label,
                                  restored: false,
                                  detail: result.1 ?? "restore failed")
        }
        return result.1
    }

    // MARK: - Wake animation payload

    func applyWakeAnimationOff() async -> String? {
        guard phase == .ready, remoteCallAvailable else {
            return LilaCopy.localized(
                "会话或远程调用面未就绪，无法应用。",
                "The session or its remote-call surface is not ready.")
        }
        let sink = KernelLogSink()
        let logger: @Sendable (String) -> Void = { sink.append($0) }
        let result = await Task.detached(priority: .userInitiated) {
            var changes: NSArray?
            var error: NSError?
            let ok = KernelBackendApplyWakeAnimationOff(
                &changes, { logger($0) }, &error)
            let recorded = (changes as? [KernelWakeSlotChange]) ?? []
            return (ok, recorded, error?.localizedDescription)
        }.value
        logLines = sink.lines
        guard result.0 else { return result.2 }
        for change in result.1 {
            journal.record(
                payload: .wakeSlot(object: change.targetObject,
                                   offset: change.ivarOffset),
                originalBits: change.originalBits,
                appliedBits: change.appliedBits)
        }
        wakeAnimationApplied = true
        return nil
    }

    @discardableResult
    func restoreWakeAnimation() async -> String? {
        let pending = journal.entries.filter { entry in
            guard !entry.restored else { return false }
            if case .wakeSlot = entry.payload { return true }
            return false
        }
        guard !pending.isEmpty else {
            wakeAnimationApplied = false
            return nil
        }
        let changes = pending.map { entry -> KernelWakeSlotChange in
            let change = KernelWakeSlotChange()
            if case .wakeSlot(let object, let offset) = entry.payload {
                change.targetObject = object
                change.ivarOffset = offset
            }
            change.originalBits = entry.originalBits
            return change
        }
        let sink = KernelLogSink()
        let logger: @Sendable (String) -> Void = { sink.append($0) }
        let result = await Task.detached(priority: .userInitiated) {
            var error: NSError?
            let ok = KernelBackendRestoreWakeSlots(
                changes, { logger($0) }, &error)
            return (ok, error?.localizedDescription)
        }.value
        logLines = sink.lines
        if result.0 {
            for entry in pending { journal.markRestored(entryID: entry.id) }
            lastRollbackOutcomes = pending.map {
                KernelRollbackOutcome(entryID: $0.id, label: $0.label,
                                      restored: true,
                                      detail: "original value written back and verified")
            }
            wakeAnimationApplied = false
            return nil
        }
        // Same honesty rule as the backlight restore: the backend
        // stops at the first slot that does not verify, and which
        // earlier slots already landed is not knowable from here,
        // so every pending entry stays marked unrestored.
        lastRollbackOutcomes = pending.map {
            KernelRollbackOutcome(entryID: $0.id, label: $0.label,
                                  restored: false,
                                  detail: result.1 ?? "restore failed")
        }
        return result.1
    }

    // MARK: - Remote-call self test

    /// Runs the backend's cross-process getpid self test against
    /// SpringBoard and returns a user-facing result line: the
    /// remote PID on success, the failure reason otherwise. The
    /// test changes nothing on the device.
    func runRemoteSelfTest() async -> String {
        guard phase == .ready, remoteCallAvailable else {
            return LilaCopy.localized(
                "会话或远程调用面未就绪，无法自检。",
                "The session or its remote-call surface is not ready.")
        }
        let sink = KernelLogSink()
        let logger: @Sendable (String) -> Void = { sink.append($0) }
        let result = await Task.detached(priority: .userInitiated) {
            var pid: pid_t = 0
            var error: NSError?
            let ok = KernelBackendRemoteSelfTest(
                &pid, { logger($0) }, &error)
            return (ok, pid, error?.localizedDescription)
        }.value
        logLines = sink.lines
        if result.0 {
            return LilaCopy.localized(
                "自检通过：远程调用读到 SpringBoard 进程号 \(result.1)。",
                "Self test passed: the remote call read SpringBoard's PID \(result.1).")
        }
        return result.2 ?? LilaCopy.localized(
            "自检失败。", "Self test failed.")
    }
}

/// Thread-safe collector for backend log lines (the backend logs
/// from its own threads).
final class KernelLogSink: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    func append(_ line: String) {
        lock.lock(); defer { lock.unlock() }
        storage.append(line)
        if storage.count > 200 { storage.removeFirst(storage.count - 200) }
    }

    var lines: [String] {
        lock.lock(); defer { lock.unlock() }
        return storage
    }
}

enum KernelChannelFeature {
    /// The catalog page id, so gate verdicts and the catalog can
    /// never drift apart.
    static let id = "page.kernelLab"
}
