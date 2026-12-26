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
//  verified — and it matters less than it first looked: the
//  60000017 audit established that only a route whose process
//  can change directory entries can rebind at all, so the page
//  does not present any channel as writable on the grant's word
//  alone. The entry-write probe's verdict is what enables or
//  disables the controls; the grant text is surfaced unchanged
//  next to it.
//

import Foundation

struct Carrier5GStatus: Sendable {
    var slots: [CarrierSlot: CarrierSlotStatus] = [:]
    var directoryMode: UInt32 = 0
    var directoryLocked = false
    /// Whether the directory-mode (chmod) probe passed. Named
    /// for what it actually measures (60000017): a no-op chmod
    /// says nothing about whether directory *entries* can be
    /// created, renamed or deleted — that is `entryWrite`.
    var modeControlProbePassed = false
    /// The entry-write probe's verdict: the single fact that
    /// decides whether the page's write controls are enabled.
    var entryWrite: CarrierBundleEngine.EntryWriteVerdict = .notProbed("not run")
    /// Per-step probe detail for the log.
    var entryWriteSteps: [String] = []
    /// The route the grant took, as far as it can be known: the
    /// shim grant does not distinguish a real extension from the
    /// helper service's read-only fallback, and the status says
    /// so instead of guessing.
    var grantRoute = ""
    var accessChannel = ""
    var accessError: String?
    /// Entry-write probe verdict for the lab bundle's parent
    /// directory: building a lab bundle needs the same entry
    /// writes there as rebinding needs in BundleLinks, so the
    /// lab controls key off their own probe, not BundleLinks'.
    var labEntryWrite: CarrierBundleEngine.EntryWriteVerdict = .notProbed("not run")
    var labEntryWriteSteps: [String] = []

    func status(for slot: CarrierSlot) -> CarrierSlotStatus? { slots[slot] }
}

enum Carrier5GStore {

    static let bundleLinksPath =
        "/private/var/mobile/Library/Carrier Bundles/BundleLinks"
    static let carrierBundlesPath =
        "/private/var/mobile/Library/Carrier Bundles"
    static let systemBundlesPath =
        "/System/Library/Carrier Bundles/iPhone"
    /// Where lab bundles live: the same layout as the system
    /// bundles, under the Facet grant root. See
    /// CARRIER5G-LAB-DESIGN.md for why this parent was chosen
    /// and what about it is still unverified.
    static let labBundlesPath =
        "/private/var/mobile/Library/Carrier Bundles/iPhone"

    static func labBundlePath(for slot: CarrierSlot) -> String {
        labBundlesPath + "/" + CarrierLabBuilder.labBundleName(for: slot)
    }

    /// The /var override-area candidate for a system source
    /// path: carrier updates land in
    /// `/private/var/mobile/Library/Carrier Bundles/iPhone/<name>`
    /// under the same name as the system bundle they override,
    /// inside the Facet grant root. Returns nil when the link
    /// target is not a system bundle path, when the candidate
    /// would be the target itself, or when it would be one of
    /// this slot's own lab bundles (a lab bundle is a build
    /// product, never a source).
    static func varOverrideSource(for target: String) -> String? {
        guard target.hasPrefix(systemBundlesPath + "/") else { return nil }
        let name = (target as NSString).lastPathComponent
        guard !name.isEmpty else { return nil }
        let candidate = labBundlesPath + "/" + name
        guard candidate != target,
              !CarrierLabBuilder.isLabBundleName(name) else { return nil }
        return candidate
    }

    /// Whether a slot status shows a lab binding (any bundle
    /// whose folder carries the lab name, whichever parent).
    static func isLabBinding(_ status: CarrierSlotStatus) -> Bool {
        guard let target = status.linkTarget, !target.isEmpty else { return false }
        let trimmed = target.hasSuffix("/") ? String(target.dropLast()) : target
        return CarrierLabBuilder.isLabBundleName(
            (trimmed as NSString).lastPathComponent)
    }

    private static let preLockModeKey = "Carrier5G.preLockDirectoryMode.v1"

    // MARK: Access

    /// Grants BundleLinks through the Facet layer. Returns the
    /// readable error (nil on success) and the route taken, as
    /// far as it can be known; callers still run the (read-only)
    /// inspection afterwards so the page can show the engine's
    /// own verdict next to the grant's. The route is honest
    /// about its limit: a shim grant that "succeeds" may be a
    /// real extension or the helper service's read-only
    /// fallback, and the shim does not say which.
    private static func grantAccess() -> (error: String?, route: String) {
        Hotd0g.installLogger()
        Hotd0g.consumeSavedTokens()
        let route: String
        if Hotd0g.isUnsandboxed {
            route = "unsandboxed"
        } else if !Hotd0g.activeTokenPaths.isEmpty {
            route = "sandbox token"
        } else {
            route = "helper service (grant cannot distinguish a shim extension from the read-only fallback)"
        }
        // The lab bundle's parent sits next to BundleLinks;
        // grant it too (best effort — the lab probe reports what
        // the route can actually do there, and the BundleLinks
        // grant below stays the one whose error is surfaced).
        _ = try? Hotd0g.grant(carrierBundlesPath)
        do {
            try Hotd0g.grant(bundleLinksPath)
        } catch {
            // The shim may still hold an extension for this path
            // from an earlier grant in this process; the forced
            // grant is the second attempt before giving up.
            let detail = Hotd0g.grantForced(bundleLinksPath)
            if detail == "unsandboxed" { return (nil, route) }
            return (error.localizedDescription, route)
        }
        return (nil, route)
    }

    static var accessChannelDescription: String {
        if Hotd0g.isUnsandboxed { return L("Direct (no sandbox)") }
        if !Hotd0g.activeTokenPaths.isEmpty { return L("Sandbox token") }
        return L("Helper service")
    }

    // MARK: Status

    static func loadStatus(log: (String) -> Void) -> Carrier5GStatus {
        let grant = grantAccess()
        let grantError = grant.error
        var status = Carrier5GStatus()
        status.accessChannel = accessChannelDescription
        status.grantRoute = grant.route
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
            status.modeControlProbePassed = CarrierBundleEngine
                .probeDirectoryModeControl(directory: bundleLinksPath)
            // The entry-write probe runs on every status load:
            // its verdict is what the page's controls key off,
            // and on a route that cannot write it costs four
            // syscalls that fail fast.
            let probe = CarrierBundleEngine.probeEntryWrite(directory: bundleLinksPath)
            status.entryWrite = probe.verdict
            status.entryWriteSteps = probe.steps
            // Lab probe: the lab parent when it already exists,
            // else the Carrier Bundles folder the builder would
            // create it in — that is the write the build needs
            // first either way.
            let labProbeDirectory = FileManager.default.fileExists(atPath: labBundlesPath)
                ? labBundlesPath : carrierBundlesPath
            let labProbe = CarrierBundleEngine.probeEntryWrite(directory: labProbeDirectory)
            status.labEntryWrite = labProbe.verdict
            status.labEntryWriteSteps = labProbe.steps
        }
        log("[carrier5g] status: slot1=\(describe(status.slots[.slot1])) "
            + "slot2=\(describe(status.slots[.slot2])) "
            + "mode=\(String(status.directoryMode, radix: 8)) "
            + "modeControlProbe=\(status.modeControlProbePassed) "
            + "entryWrite=\(status.entryWrite) "
            + "entryWriteSteps=\(status.entryWriteSteps.joined(separator: " | ")) "
            + "labEntryWrite=\(status.labEntryWrite) "
            + "labEntryWriteSteps=\(status.labEntryWriteSteps.joined(separator: " | ")) "
            + "grantRoute=\(status.grantRoute) "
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
        // A lab binding already carries the switches by
        // construction; never recommend rebinding away from it.
        if isLabBinding(status) { return nil }
        switch currentTargetID(for: status) {
        case .cmhk, .ctm, .nonPublic: return nil
        default: return .cmhk
        }
    }

    // MARK: Operations

    static func applyTarget(slot: CarrierSlot, target: CarrierTargetID,
                            lockAfter: Bool, allowUnverifiedTarget: Bool,
                            log: (String) -> Void) -> CarrierOperationResult {
        if let grantError = grantAccess().error {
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

    /// Lab mode: build this slot's lab bundle from its current
    /// profile and bind the slot to it, through the same
    /// backup → switch → read-back path as a stock rebind. The
    /// build is staged and verified before the switch starts,
    /// so a build failure changes nothing at all.
    static func applyLabProfile(slot: CarrierSlot, lockAfter: Bool,
                                log: (String) -> Void) -> CarrierOperationResult {
        if let grantError = grantAccess().error {
            log("[carrier5g] grant failed before lab build: \(grantError)")
        }
        let before = CarrierBundleEngine.inspect(
            directory: bundleLinksPath, slot: slot)
        guard before.linkKind == .symbolicLink, let current = before.linkTarget else {
            // First gate: the binding itself gave no target.
            // Its copy says exactly that, distinct from the
            // source-visibility refusal below (60000023 field
            // reports had the two failures sharing one line).
            let text = L("The current carrier binding could not be read, so no local profile was built and nothing was changed.")
            log("[carrier5g] lab \(slot.linkName): no readable current binding")
            return CarrierOperationResult(
                ok: false, message: text, userMessage: text, status: before)
        }
        // Readability pre-check, so the refusal can say plainly
        // that the source profile could not be read (the helper
        // route cannot see /System at all) instead of surfacing
        // a build error. The listing error is kept, not
        // swallowed: its NSError domain/code (POSIX errno) goes
        // to the log so a field report can name the wall.
        var listingError: NSError?
        let listedSource: Bool
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: current)
            listedSource = true
        } catch {
            listedSource = false
            listingError = error as NSError
        }
        func sourceReadable(_ path: String) -> Bool {
            // Secondary probe only (the primary listing above
            // keeps its errno for the log); a plain Bool is all
            // the fallback decisions need here.
            do {
                _ = try FileManager.default.contentsOfDirectory(atPath: path)
            } catch { return false }
            return FileManager.default.isReadableFile(
                atPath: path + "/" + CarrierLabBuilder.labPlistName)
        }
        var source = current
        var sourceNote: String?
        if !(listedSource && sourceReadable(current)) {
            // Zero-cost probe for the carrier bookmark channel
            // (diag-5g-carrier-read-20261226.md, option 1): try a
            // real grant on the source path itself and log where
            // it dies, so a field report can name the wall before
            // the channel work is built. Diagnostic only — the
            // refusal below stands unless the re-check passes.
            do {
                try Hotd0g.grant(current)
                log("[carrier5g] lab \(slot.linkName): grant probe on source path returned without error")
            } catch {
                log("[carrier5g] lab \(slot.linkName): grant probe on source path failed: \(error.localizedDescription); forced detail: \(Hotd0g.grantForced(current))")
            }
            if sourceReadable(current) {
                log("[carrier5g] lab \(slot.linkName): source readable after grant probe")
            } else if let override = varOverrideSource(for: current),
                      sourceReadable(override) {
                // Option 2 from the same diagnosis: a same-named
                // carrier bundle in the /var override area (where
                // carrier updates land, inside the grant root) is
                // the profile the system actually loads, so build
                // from it when the system copy is invisible. The
                // builder still parses and verifies it like any
                // source; a malformed copy fails the build, never
                // slips through.
                source = override
                sourceNote = L("The system carrier bundle folder is not visible on this access route, so the local profile was built from the same-named carrier bundle in the on-device override area.")
                log("[carrier5g] lab \(slot.linkName): using /var override source at \(override)")
            }
        }
        guard source == current || sourceNote != nil else {
            let text = L("This access route cannot see the system carrier bundle folder, so the current carrier profile could not be read to build a local profile from. Nothing was changed.")
            let detail = listingError.map {
                "listing failed: \($0.domain) \($0.code)"
            } ?? "carrier.plist not readable"
            log("[carrier5g] lab \(slot.linkName): source profile unreadable at \(current) (\(detail))")
            return CarrierOperationResult(
                ok: false, message: text,
                userMessage: text + "\n" + current, status: before)
        }
        let build = CarrierLabBuilder.buildBundle(
            sourceBundle: source, labParent: labBundlesPath, slot: slot)
        log("[carrier5g] lab build \(slot.linkName): ok=\(build.ok) \(build.message) "
            + "changed=\(build.changedKeys.joined(separator: ",")) "
            + "gateRemoved=\(build.entitlementGateRemoved) "
            + "warnings=\(build.warnings.joined(separator: " | "))")
        guard build.ok, let labPath = build.labBundlePath else {
            let text = L("The local profile could not be built or verified, so the binding was not changed.")
            return CarrierOperationResult(
                ok: false, message: build.message, userMessage: text, status: before)
        }
        if current == labPath {
            // Already bound to this slot's lab bundle: the
            // rebuild above refreshed it in place from its own
            // preserved original, and the link already points
            // at it — no switch is needed or possible.
            let after = CarrierBundleEngine.inspect(
                directory: bundleLinksPath, slot: slot)
            var result = CarrierOperationResult(
                ok: true,
                message: "Rebuilt the local lab profile in place",
                status: after)
            result.resultingTarget = labPath
            result.warnings = build.warnings
            if let sourceNote { result.warnings.append(sourceNote) }
            return result
        }
        if lockAfter {
            recordPreLockModeIfNeeded()
        }
        var result = CarrierBundleEngine.switchLink(
            directory: bundleLinksPath, slot: slot, target: labPath,
            lockDirectory: lockAfter, allowUnverifiedTarget: false)
        if let sourceNote { result.warnings.append(sourceNote) }
        log("[carrier5g] lab switch \(slot.linkName) -> \(labPath): "
            + "ok=\(result.ok) \(result.message)")
        return result
    }

    /// One-tap unlock: build the lab profile for every slot
    /// and bind the slot to it, slot by slot, in slot order.
    /// Each slot goes through the exact `applyLabProfile` path
    /// (backup → build → verify → switch → read-back, automatic
    /// rollback on failure), so one slot's failure lands in its
    /// own result and never stops the other slot.
    static func applyLabProfileAllSlots(lockAfter: Bool,
                                        log: (String) -> Void) -> [CarrierOperationResult] {
        CarrierSlot.allCases.map {
            applyLabProfile(slot: $0, lockAfter: lockAfter, log: log)
        }
    }

    static func restoreOriginal(slot: CarrierSlot,
                                log: (String) -> Void) -> CarrierOperationResult {
        if let grantError = grantAccess().error {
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
        if let grantError = grantAccess().error {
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
        if let grantError = grantAccess().error {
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
        if let grantError = grantAccess().error {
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
