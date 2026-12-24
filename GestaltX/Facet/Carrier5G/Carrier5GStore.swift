// SPDX-License-Identifier: GPL-3.0-only
//
//  Carrier5GStore.swift
//  Device-facing store for the Standalone 5G tool: grants the
//  BundleLinks directory through LilaShift's existing Facet
//  access layer, runs the rebinding engine against the real
//  paths, and records the directory mode from before the first
//  lock so a restore can put it back.
//
//  Access notes (verified against the Facet layer, not assumed):
//  the BundleLinks directory sits under the Facet grant root
//  /private/var/mobile/Library, but a root grant does not always
//  cover operations inside a child directory (the WebClips
//  lesson), so the store force-grants BundleLinks itself before
//  touching it. Whether the blobswap token set of the
//  random-bundle signing tier covers this directory is NOT
//  verified — the store uses the existing Facet grant verdicts
//  and surfaces their error text unchanged instead of inventing
//  a new channel.
//

import Foundation

struct Carrier5GStatus: Sendable {
    var slots: [CarrierSlot: CarrierSlotStatus] = [:]
    var directoryMode: UInt32 = 0
    var directoryLocked = false
    /// Whether the lock reversibility probe passed, i.e. whether
    /// offering the 0555 lock is safe on this access route.
    var lockProbePassed = false
    var accessChannel = ""
    var accessError: String?

    func status(for slot: CarrierSlot) -> CarrierSlotStatus? { slots[slot] }
}

enum Carrier5GStore {

    static let bundleLinksPath =
        "/private/var/mobile/Library/Carrier Bundles/BundleLinks"
    static let carrierBundlesPath =
        "/private/var/mobile/Library/Carrier Bundles"
    static let systemBundlesPath =
        "/System/Library/Carrier Bundles/iPhone"

    private static let preLockModeKey = "Carrier5G.preLockDirectoryMode.v1"

    // MARK: Access

    /// Grants BundleLinks through the Facet layer. Returns a
    /// readable error when the grant fails; callers still run
    /// the (read-only) inspection afterwards so the page can
    /// show the engine's own verdict next to the grant's.
    private static func grantAccess() -> String? {
        Hotd0g.installLogger()
        Hotd0g.consumeSavedTokens()
        do {
            try Hotd0g.grant(bundleLinksPath)
        } catch {
            // The shim may still hold an extension for this path
            // from an earlier grant in this process; the forced
            // grant is the second attempt before giving up.
            let detail = Hotd0g.grantForced(bundleLinksPath)
            if detail == "unsandboxed" { return nil }
            return error.localizedDescription
        }
        return nil
    }

    static var accessChannelDescription: String {
        if Hotd0g.isUnsandboxed { return L("Direct (no sandbox)") }
        if !Hotd0g.activeTokenPaths.isEmpty { return L("Sandbox token") }
        return L("Helper service")
    }

    // MARK: Status

    static func loadStatus(log: (String) -> Void) -> Carrier5GStatus {
        let grantError = grantAccess()
        var status = Carrier5GStatus()
        status.accessChannel = accessChannelDescription
        status.accessError = grantError
        for slot in CarrierSlot.allCases {
            let slotStatus = CarrierBundleEngine.inspect(
                directory: bundleLinksPath, slot: slot)
            status.slots[slot] = slotStatus
            if slot == .slot1 {
                status.directoryMode = slotStatus.directoryMode
                status.directoryLocked = slotStatus.directoryLocked
            }
            if slotStatus.accessError != nil, status.accessError == nil {
                status.accessError = slotStatus.accessError
            }
        }
        if status.directoryMode != 0 || status.slots[.slot1]?.directoryExists == true {
            status.lockProbePassed = CarrierBundleEngine
                .probeDirectoryModeControl(directory: bundleLinksPath)
        }
        log("[carrier5g] status: slot1=\(describe(status.slots[.slot1])) "
            + "slot2=\(describe(status.slots[.slot2])) "
            + "mode=\(String(status.directoryMode, radix: 8)) "
            + "lockProbe=\(status.lockProbePassed) "
            + "grantError=\(grantError ?? "none")")
        return status
    }

    private static func describe(_ status: CarrierSlotStatus?) -> String {
        guard let status else { return "?" }
        if let error = status.accessError { return "error(\(error))" }
        return status.linkTarget ?? "(no link)"
    }

    // MARK: Recommendation

    /// The target a slot is currently bound to, when it is one
    /// of the four switchable targets.
    static func currentTargetID(for status: CarrierSlotStatus) -> CarrierTargetID? {
        guard let target = status.linkTarget else { return nil }
        let name = ((target.hasSuffix("/") ? String(target.dropLast()) : target)
            as NSString).lastPathComponent
        switch name {
        case "46000", "CMCC_cn.bundle": return .cmcc
        case "45412", "CMCC_hk.bundle": return .cmhk
        case "45501", "CTM_mo.bundle": return .ctm
        case "NonPublicNetwork.bundle": return .nonPublic
        default: return nil
        }
    }

    /// One-tap recommendation: a slot still on its stock
    /// (mainland) profile gets CMHK, the profile whose own
    /// configuration exposes the standalone switches; a slot
    /// already on a feature profile is left alone.
    static func recommendedTarget(for status: CarrierSlotStatus) -> CarrierTargetID? {
        switch currentTargetID(for: status) {
        case .cmhk, .ctm, .nonPublic: return nil
        default: return .cmhk
        }
    }

    // MARK: Operations

    static func applyTarget(slot: CarrierSlot, target: CarrierTargetID,
                            lockAfter: Bool, allowUnverifiedTarget: Bool,
                            log: (String) -> Void) -> CarrierOperationResult {
        if let grantError = grantAccess() {
            log("[carrier5g] grant failed before switch: \(grantError)")
        }
        let candidates = target.candidates(systemRoot: systemBundlesPath)
        guard let resolved = CarrierBundleEngine.resolveTarget(candidates: candidates)
        else {
            let before = CarrierBundleEngine.inspect(
                directory: bundleLinksPath, slot: slot)
            log("[carrier5g] switch \(slot.linkName) -> \(target.rawValue): no candidate found")
            let text = L("No usable carrier bundle was found for this target on this device.")
            return CarrierOperationResult(
                ok: false, message: text, userMessage: text, status: before)
        }
        if !resolved.verified, !allowUnverifiedTarget {
            let before = CarrierBundleEngine.inspect(
                directory: bundleLinksPath, slot: slot)
            log("[carrier5g] switch \(slot.linkName) -> \(target.rawValue): target unverified, refused")
            let text = L("The target carrier bundle cannot be confirmed to exist from this access route, so nothing was written. You can allow unverified targets under Advanced, at your own risk.")
            return CarrierOperationResult(
                ok: false, message: text, userMessage: text, status: before)
        }
        if lockAfter {
            recordPreLockModeIfNeeded()
        }
        let result = CarrierBundleEngine.switchLink(
            directory: bundleLinksPath, slot: slot, target: resolved.path,
            lockDirectory: lockAfter, allowUnverifiedTarget: allowUnverifiedTarget)
        log("[carrier5g] switch \(slot.linkName) -> \(resolved.path): "
            + "ok=\(result.ok) \(result.message) "
            + "warnings=\(result.warnings.joined(separator: " | "))")
        return result
    }

    static func restoreOriginal(slot: CarrierSlot,
                                log: (String) -> Void) -> CarrierOperationResult {
        if let grantError = grantAccess() {
            log("[carrier5g] grant failed before restore: \(grantError)")
        }
        let before = CarrierBundleEngine.inspect(directory: bundleLinksPath, slot: slot)
        guard let original = before.originalBackup else {
            log("[carrier5g] restore \(slot.linkName): no original backup")
            let text = L("No original backup exists for this slot yet. It is created automatically before the first switch.")
            return CarrierOperationResult(
                ok: false, message: text, userMessage: text, status: before)
        }
        let result = CarrierBundleEngine.restoreBackup(
            directory: bundleLinksPath, slot: slot, backupName: original.name,
            restoreDirectoryMode: restoreMode(current: before))
        log("[carrier5g] restore original \(slot.linkName): ok=\(result.ok) \(result.message)")
        return result
    }

    static func restoreBackup(slot: CarrierSlot, name: String,
                              log: (String) -> Void) -> CarrierOperationResult {
        if let grantError = grantAccess() {
            log("[carrier5g] grant failed before restore: \(grantError)")
        }
        let before = CarrierBundleEngine.inspect(directory: bundleLinksPath, slot: slot)
        let result = CarrierBundleEngine.restoreBackup(
            directory: bundleLinksPath, slot: slot, backupName: name,
            restoreDirectoryMode: restoreMode(current: before))
        log("[carrier5g] restore \(slot.linkName) from \(name): ok=\(result.ok) \(result.message)")
        return result
    }

    /// One-tap restore of BOTH slots to their original backups,
    /// then the directory mode recorded before the first lock.
    static func restoreAllDefaults(log: (String) -> Void) -> [CarrierOperationResult] {
        var results: [CarrierOperationResult] = []
        for slot in CarrierSlot.allCases {
            results.append(restoreOriginal(slot: slot, log: log))
        }
        // Directory mode last: restores above already applied
        // their per-operation mode; finish on the recorded
        // pre-lock mode when one exists.
        if let recorded = recordedPreLockMode() {
            _ = CarrierBundleEngine.setLocked(
                directory: bundleLinksPath, slot: .slot1, locked: false)
            let status = CarrierBundleEngine.inspect(
                directory: bundleLinksPath, slot: .slot1)
            if status.directoryExists, status.directoryMode != recorded,
               CarrierBundleEngine.setDirectoryModeValue(
                directory: bundleLinksPath, mode: recorded) {
                log("[carrier5g] directory mode restored to \(String(recorded, radix: 8))")
            }
        }
        return results
    }

    static func setLocked(_ locked: Bool,
                          log: (String) -> Void) -> CarrierOperationResult {
        if let grantError = grantAccess() {
            log("[carrier5g] grant failed before lock change: \(grantError)")
        }
        if locked { recordPreLockModeIfNeeded() }
        let result = CarrierBundleEngine.setLocked(
            directory: bundleLinksPath, slot: .slot1, locked: locked)
        log("[carrier5g] setLocked(\(locked)): ok=\(result.ok) \(result.message)")
        return result
    }

    static func deleteBackup(slot: CarrierSlot, name: String,
                             log: (String) -> Void) -> CarrierOperationResult {
        if let grantError = grantAccess() {
            log("[carrier5g] grant failed before backup deletion: \(grantError)")
        }
        let result = CarrierBundleEngine.deleteBackups(
            directory: bundleLinksPath, slot: slot, backupNames: [name])
        log("[carrier5g] delete backup \(name): ok=\(result.ok) \(result.message)")
        return result
    }

    // MARK: Directory mode memory

    private static func recordPreLockModeIfNeeded() {
        guard recordedPreLockMode() == nil else { return }
        let status = CarrierBundleEngine.inspect(
            directory: bundleLinksPath, slot: .slot1)
        guard status.directoryExists else { return }
        UserDefaults.standard.set(Int(status.directoryMode),
                                  forKey: preLockModeKey)
    }

    private static func recordedPreLockMode() -> UInt32? {
        let value = UserDefaults.standard.object(forKey: preLockModeKey) as? Int
        return value.map { UInt32($0) }
    }

    /// The mode a restore should leave the directory in: the
    /// recorded pre-lock mode when there is one, else the
    /// current mode when it is writable, else 0755.
    private static func restoreMode(current: CarrierSlotStatus) -> UInt32 {
        if let recorded = recordedPreLockMode() { return recorded }
        let mode = current.directoryMode & 0o777
        return mode & 0o200 != 0 ? mode : 0o755
    }
}
