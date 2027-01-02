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

/// The recommendation outcome for one slot, with the reason
/// attached when there is none. A cross-carrier recommendation
/// exists only in the `recommend` case, and that case is only
/// reachable from a positively identified stock CMCC binding.
enum CarrierRecommendationDecision: Equatable, Sendable {
    /// Recommend rebinding this slot to the given target.
    case recommend(CarrierTargetID)
    /// Already bound to a profile that carries the standalone
    /// switches; keep it.
    case keepCurrent(CarrierTargetID)
    /// Bound to this slot's local lab profile; keep it.
    case labProfile
    /// The binding names a bundle outside the positively
    /// identified table (another carrier, another region, an
    /// unknown name). No cross-carrier change is recommended:
    /// switching a slot whose operator is not identified
    /// risks rewriting it with the wrong carrier's profile.
    case operatorUnidentified
    /// The binding could not be read at all (inspect error,
    /// no link, no target). Nothing is known, so nothing is
    /// recommended — and the failure is a read/permission
    /// fact, never an operator verdict.
    case bindingUnreadable

    /// Short de-identified tag for the [carrier5g] log line.
    var logTag: String {
        switch self {
        case .recommend(let target): return "recommend(\(target.rawValue))"
        case .keepCurrent(let target): return "keep(\(target.rawValue))"
        case .labProfile: return "lab"
        case .operatorUnidentified: return "unidentified"
        case .bindingUnreadable: return "unreadable"
        }
    }
}

/// A slot's standalone-5G state, layered so the page never
/// has to borrow one layer's wording for another: read
/// failure ≠ configuration not applicable ≠ system not yet
/// shown to accept. Deliberately has no "active" case: a
/// generated file, a written binding, a visible switch or a
/// status icon is not proof of standalone residency, and
/// this type must not be able to say it is.
enum CarrierStandaloneState: Equatable, Sendable {
    /// 读取失败: the binding itself could not be read.
    case bindingUnreadable
    /// 配置不适用: the binding was read but names an operator
    /// outside the positively identified table.
    case operatorUnidentified
    /// 配置不适用: the identified stock profile carries no
    /// standalone switches of its own.
    case profileHasNoStandaloneSwitches
    /// 系统未采纳（未确认）: a switch-carrying profile is
    /// bound; whether the system accepted it is unconfirmed
    /// until the switch is seen in Settings after a restart.
    case featureProfileBoundUnconfirmed
    /// 系统未采纳（未确认）: the local lab profile is bound;
    /// whether the system accepts a locally built bundle is
    /// unconfirmed until the same on-device check.
    case labProfileBoundUnconfirmed

    /// Short de-identified tag for the [carrier5g] log line.
    var logTag: String {
        switch self {
        case .bindingUnreadable: return "unreadable"
        case .operatorUnidentified: return "unidentified"
        case .profileHasNoStandaloneSwitches: return "stock-no-switches"
        case .featureProfileBoundUnconfirmed: return "feature-bound-unconfirmed"
        case .labProfileBoundUnconfirmed: return "lab-bound-unconfirmed"
        }
    }
}

/// One evidence field: either a value this build actually
/// established, or `.unknown`. There is no third "assumed"
/// state, and `.unknown` is the default everywhere below.
enum CarrierEvidence<Value: Equatable & Sendable>: Equatable, Sendable {
    case known(Value)
    case unknown
}

/// What can be said about the network the device is on right
/// now, from public system information only. Current iOS
/// exposes no public API by which an app can distinguish NR
/// standalone from NR non-standalone or LTE (the
/// radio-access-technology surface was removed from
/// CoreTelephony), so the only honest value this build can
/// produce is `.unconfirmed`; the other cases exist so a
/// future public source can be recorded without retyping.
enum CarrierNetworkEvidence: Equatable, Sendable {
    case nrStandalone
    case nrNonStandalone
    case lte
    case unconfirmed
}

/// Per-slot evidence, recorded field by field (§5). The
/// fields that stay `.unknown` are not gaps in the reading
/// code: the system does not expose the device's standalone
/// capability, which line is the current data line, whether
/// the plan includes standalone 5G, the carrier
/// configuration version, whether Settings shows the switch,
/// or whether the system accepted a binding to an app in
/// LilaShift's position. They are displayed as unknown
/// rather than filled in, and each is confirmable only the
/// way its field comment says.
struct CarrierSlotEvidence: Equatable, Sendable {
    /// Device standalone capability — not exposed to apps.
    var deviceStandaloneSupport: CarrierEvidence<Bool> = .unknown
    /// Whether this slot is the current data line — not
    /// exposed to apps on dual-SIM devices.
    var isCurrentDataLine: CarrierEvidence<Bool> = .unknown
    /// Whether the SIM's plan includes standalone 5G — only
    /// the carrier can say.
    var planIncludesStandalone: CarrierEvidence<Bool> = .unknown
    /// Display name of the bound profile, when the binding
    /// was read. This is the one identity fact inspect does
    /// establish.
    var boundProfileName: CarrierEvidence<String> = .unknown
    /// MCC+MNC of the bound profile, when it is in the known
    /// table; unknown names stay unknown.
    var boundOperatorCode: CarrierEvidence<String> = .unknown
    /// Carrier configuration version — the bound bundle
    /// carries no version this route can read back.
    var carrierConfigVersion: CarrierEvidence<String> = .unknown
    /// Whether Settings shows the standalone switch — only
    /// visible to the user, in Settings, after a restart.
    var settingsSwitchVisible: CarrierEvidence<Bool> = .unknown
    /// Whether the system accepted the current binding —
    /// observable only on the device after a restart.
    var systemAccepted: CarrierEvidence<Bool> = .unknown
    /// Current network evidence (NR / NSA / LTE) — see
    /// CarrierNetworkEvidence; unconfirmed from inside the app.
    var networkEvidence: CarrierNetworkEvidence = .unconfirmed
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
        // Recommendation and layered state per slot, as bare
        // case tags only: no numbers, no identifiers, nothing
        // about either SIM beyond which decision it produced.
        let decision1 = status.slots[.slot1].map {
            recommendationDecision(for: $0).logTag } ?? "?"
        let decision2 = status.slots[.slot2].map {
            recommendationDecision(for: $0).logTag } ?? "?"
        let state1 = status.slots[.slot1].map {
            standaloneState(for: $0).logTag } ?? "?"
        let state2 = status.slots[.slot2].map {
            standaloneState(for: $0).logTag } ?? "?"
        log("[carrier5g] status: slot1=\(describe(status.slots[.slot1])) "
            + "slot2=\(describe(status.slots[.slot2])) "
            + "rec1=\(decision1) rec2=\(decision2) "
            + "state1=\(state1) state2=\(state2) "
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

    /// One-tap recommendation: ONLY a slot positively
    /// identified as bound to the stock CMCC profile gets a
    /// cross-carrier recommendation (CMHK, the profile whose
    /// own configuration exposes the standalone switches).
    ///
    /// 6.1.1 G-line fix: the previous body switched on
    /// `currentTargetID` with `default: return .cmhk`, and
    /// `currentTargetID` is nil for far more than stock CMCC —
    /// it is nil for China Unicom, China Telecom, every foreign
    /// carrier, every bundle name outside the known table and
    /// every unreadable binding. All of those fell into the
    /// default and were recommended a CMHK rebind: an
    /// unidentified operator was silently treated as stock
    /// CMCC, and the one-tap batch would then rewrite that
    /// slot with another carrier's profile. Identification
    /// must now be positive: unknown means no recommendation,
    /// never a guess.
    static func recommendedTarget(for status: CarrierSlotStatus) -> CarrierTargetID? {
        // A binding that could not actually be read — an inspect
        // error, a non-link entry, or no target at all — is a
        // read/permission fact, not an operator verdict: the
        // surviving target string must not become a
        // recommendation (the decision layer already treats
        // these as .bindingUnreadable; the recommendation must
        // agree, or the page would recommend and report
        // "unreadable" at the same time).
        if status.accessError != nil || status.linkKind != .symbolicLink
            || (status.linkTarget ?? "").isEmpty {
            return nil
        }
        // A lab binding already carries the switches by
        // construction; never recommend rebinding away from it.
        if isLabBinding(status) { return nil }
        guard currentTargetID(for: status) == .cmcc else { return nil }
        return .cmhk
    }

    /// Why a slot did or did not get a recommendation, so the
    /// page can say which case it is in instead of staying
    /// silent. Each slot is decided from its own binding only;
    /// one slot's identity never leaks into the other's plan.
    static func recommendationDecision(
        for status: CarrierSlotStatus) -> CarrierRecommendationDecision {
        if let target = recommendedTarget(for: status) {
            return .recommend(target)
        }
        if isLabBinding(status) { return .labProfile }
        if status.accessError != nil || status.linkKind != .symbolicLink
            || (status.linkTarget ?? "").isEmpty {
            return .bindingUnreadable
        }
        if let current = currentTargetID(for: status) {
            return .keepCurrent(current)
        }
        return .operatorUnidentified
    }

    // MARK: Layered standalone state and evidence

    /// A slot's standalone-5G situation, in layers that must
    /// not be conflated (6.1.1 handover §5): a read failure is
    /// not an operator verdict, an unidentified operator is not
    /// a permission problem, and a written binding is not a
    /// system acceptance. No case of this enum claims the
    /// network is on standalone 5G: acceptance and residency
    /// can only be confirmed on the device after a restart,
    /// so the strongest statement available here is
    /// "bound, unconfirmed".
    static func standaloneState(
        for status: CarrierSlotStatus) -> CarrierStandaloneState {
        if status.accessError != nil || status.linkKind != .symbolicLink
            || (status.linkTarget ?? "").isEmpty {
            return .bindingUnreadable
        }
        if isLabBinding(status) { return .labProfileBoundUnconfirmed }
        switch currentTargetID(for: status) {
        case .cmcc: return .profileHasNoStandaloneSwitches
        case .cmhk, .ctm, .nonPublic: return .featureProfileBoundUnconfirmed
        case nil: return .operatorUnidentified
        }
    }

    /// The per-slot evidence record (§5): every fact is kept
    /// in its own field, and a fact the app cannot know stays
    /// `.unknown` — it is never filled in with a default, a
    /// guess, or the other slot's value.
    static func evidence(for status: CarrierSlotStatus) -> CarrierSlotEvidence {
        var evidence = CarrierSlotEvidence()
        if status.accessError == nil, status.linkKind == .symbolicLink,
           let target = status.linkTarget, !target.isEmpty {
            evidence.boundProfileName = .known(
                CarrierBundleEngine.displayName(forTarget: target))
            if let code = CarrierBundleEngine.operatorCode(forTarget: target) {
                evidence.boundOperatorCode = .known(code)
            }
        }
        return evidence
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
        let readableSource = listedSource
            && FileManager.default.isReadableFile(
                atPath: current + "/" + CarrierLabBuilder.labPlistName)
        guard readableSource else {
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
            sourceBundle: current, labParent: labBundlesPath, slot: slot)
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
            return result
        }
        if lockAfter {
            recordPreLockModeIfNeeded()
        }
        let result = CarrierBundleEngine.switchLink(
            directory: bundleLinksPath, slot: slot, target: labPath,
            lockDirectory: lockAfter, allowUnverifiedTarget: false)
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
        // Final read-back: a restore result is only believed
        // once a fresh inspection shows each slot bound to
        // its recorded original target. A slot that reported
        // ok but inspects differently gets a failure result
        // appended — the batch never ends on an unverified
        // claim.
        for (index, slot) in CarrierSlot.allCases.enumerated() {
            let after = CarrierBundleEngine.inspect(directory: bundleLinksPath, slot: slot)
            guard let original = after.originalBackup else { continue }
            if after.linkTarget != original.target {
                let text = L("Restore read-back mismatch: this slot is bound to \(after.linkTarget ?? "nothing") instead of its original \(original.target).")
                log("[carrier5g] restore-all read-back mismatch \(slot.linkName)")
                if index < results.count {
                    results[index] = CarrierOperationResult(
                        ok: false, message: text, userMessage: text, status: after)
                }
            }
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
