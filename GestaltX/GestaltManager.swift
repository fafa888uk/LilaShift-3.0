// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 huamidev
import Foundation
import Darwin
import SwiftUI
import Combine

/// How an imported plist's ownership was established. Only the first
/// two tiers may drive ownership-gated operations (restore); the
/// preview tier is read-only by construction.
enum PlistVerification: Sendable {
    /// A device-bound export produced by LilaShift whose embedded
    /// proof verified against its payload.
    case deviceBound
    /// Full contents matched independently verified device history.
    case identityMatched
    /// The file is a structurally valid MobileGestalt plist, but no
    /// trusted identity for this device could be obtained in this
    /// installation, so ownership is unproven. Preview only.
    case unverifiedPreview
}

struct PlistImportOffer: Identifiable {
    let id = UUID()
    let data: Data
    let name: String
    let identity: DevicePlistIdentity?
    let verification: PlistVerification
    let sharedSource: (SharedPlistInbox, SharedPlistEntry)?

    /// Confirmation copy that states the verification tier honestly.
    var verificationText: String {
        switch verification {
        case .deviceBound:
            return L("This plist is a device-bound export from LilaShift and its proof verified. Import it?")
        case .identityMatched:
            return L("This plist has been verified for this device. Import it?")
        case .unverifiedPreview:
            return LilaCopy.localized("来源未核实，仅供查看。请在备份列表查找本机原件，或从原安装重新导出。", "Origin not verified. Preview only. Find the original device backup or export again from the original installation.")
        }
    }
}

/// Device facts readable through public system APIs in any
/// installation. Every value is measured on this device; a value the
/// system does not expose stays `nil` and renders as unknown.
struct PublicDeviceProfile: Equatable {
    var productType: String?
    var systemVersion: String?
    var systemBuild: String?
    var appVersion: String?
    var appBuild: String?
    var nativeAppleIntelligence: Bool?
    var checkedAt: Date
}

/// The three device-access tiers of the product, kept separate so no
/// layer can impersonate another:
/// A — public system information (always available, never faked);
/// B — a user-imported MobileGestalt plist (see `PlistVerification`);
/// C — a live read of the system MobileGestalt cache through
/// `acquireLiveAccess`. Below iOS 27.3 that is upstream GestaltX's
/// legacy acquisition: a worse_query lease on the cache directory,
/// each usable App Group tried in turn, and every granted lease
/// coverage-verified before it is accepted (60000005 — see
/// `acquireLiveAccess`). On iOS 27.3+, whose
/// canonicalURLForPart normalisation defeats the legacy symlink
/// lease — and can leave it holding a scope over the group
/// container's own Library/Caches while still returning a handle —
/// the acquisition dispatches straight to the splork D-layer
/// route (`GXMGTokenAccess`, GestaltX 1.2.0's unified cache route:
/// hotd0g parent grant + single-group race on 27.3+, the legacy
/// query through the container-manager API below it), exactly as
/// upstream's own customization access does; below 27.3 the same
/// D layer stays behind the legacy loop as its fallback. Both
/// routes yield the same type3 scope handle. Tier C fails closed
/// with the true reason when no route grants a lease. The
/// `MobileGestaltAccess` inspection above remains as the
/// direct-container diagnostic; it never substitutes for the
/// lease.
enum DeviceAccessProvider {
    static func access() -> MobileGestaltAccess {
        MobileGestaltAccess.inspect(groups: GXEntitlementsReader.effectiveAppGroups(), container: {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: MobileGestaltAccess.group)
        }, target: URL(fileURLWithPath: GestaltKeys.devicePath))
    }

    /// Upstream GestaltX's own acquisition for the system MobileGestalt
    /// cache, replicated exactly: a worse_query lease on the cache
    /// directory, trying each candidate App Group in turn, with the -4
    /// (cache-link setup) result retried after creating the group
    /// container's Library/Caches. No intermediate layer may substitute
    /// a different target, different flags or a canonicalised path: on
    /// a real device those substitutions are the difference between a
    /// lease granted and a lease denied (verified against upstream
    /// GestaltX 1.1.1 and Build 55000012 reading successfully on the
    /// same device and signing where an indirect path failed).
    /// The candidate groups come from
    /// `GXEntitlementsReader.leaseCandidateGroups()` — the one rule
    /// shared with the GX lease path (`acquirePath:`): the usable
    /// groups, or the first signed group when none resolves a
    /// container (P1-2). The Swift copy of that rule that used to
    /// live here was removed so the two paths cannot diverge again;
    /// the rule itself is tested through the reader's pure entry.
    ///
    /// 60000005 route correction, from build 60000002 field
    /// evidence: on iOS 27.3+ the worse_query lease does not
    /// reliably fail. canonicalURLForPart normalisation can leave
    /// it holding a scope over the group container's own
    /// Library/Caches and still return a handle — a fake success
    /// that reads stale bytes (an iPhone Duo on 27.3 read its
    /// pre-write region back after a cold reboot while GestaltX
    /// itself, on the same device, read the new value) and dies
    /// with EPERM at the writer (the same Duo model and iOS whose
    /// neighbour with the same class of signing wrote fine — the
    /// acquisition had reported success, the real open was
    /// refused). Upstream GestaltX never consults worse_query for
    /// the cache on this OS: its customization access dispatches
    /// straight to GXMGTokenAccess. So inside the race window
    /// (see `mgCacheRouteRequired`: iOS 27.3.0, and the later OS
    /// lines that keep the window until field evidence says
    /// otherwise) this acquisition does the same and never enters
    /// the loop below. Outside the window — below 27.3, and on
    /// 27.3.1, whose stable channel field reports show restored —
    /// the loop keeps its order and call shape, but a granted
    /// lease is now accepted only after `leaseCoversCacheTarget`
    /// proves the handle really reaches the cache file — the
    /// equivalent of the token-path prefix check the GX layer
    /// runs before consuming a legacy token (GXMGTokenAccess's
    /// legacy branch), in the only form available here:
    /// worse_query returns a bare handle, no token path, so the
    /// Swift layer trial-reads the target file under the held
    /// handle and requires its bytes to parse as a plist.
    static func acquireLiveAccess() throws -> Int64 {
        #if targetEnvironment(simulator)
        throw GestaltFailure("Device access unavailable")
        #else
        let target = (GestaltKeys.devicePath as NSString).deletingLastPathComponent
        let signedGroups = GXEntitlementsReader.leaseCandidateGroups()
        guard !signedGroups.isEmpty else {
            recordLiveReadFailure("The signed app has no usable App Group. Enable its App Group capability and sign it again.",
                                  detail: signedGroupEvidence(GXEntitlementsReader.signedAppGroups()))
            throw GestaltFailure("The signed app has no usable App Group. Enable its App Group capability and sign it again.")
        }
        // Re-signed certificates often carry several App Groups and only some of
        // them hold a usable container, so try each one instead of trusting one.
        failureStateLock.lock()
        lastGrantedRouteIsDLayer = false
        failureStateLock.unlock()
        // Race window (60000005, patch-aware): never enter the
        // worse_query loop. The legacy lease can fake-succeed on
        // iOS 27.3.0 — a handle whose scope covers only the group
        // container's own Library/Caches — so the loop's "denied,
        // fall back" contract no longer holds there; upstream
        // GestaltX dispatches the cache path straight to
        // GXMGTokenAccess, and so does this acquisition. The D
        // layer verifies the token path itself before consuming,
        // so a handle returned here is coverage-checked by
        // construction.
        if mgCacheRouteRequired {
            if let dHandle = acquireMGCacheAccess(target: target) {
                failureStateLock.lock()
                lastGrantedRouteIsDLayer = true
                failureStateLock.unlock()
                recordAcquireRoute("route=mgcache, via=iOS 27.3+ direct dispatch, coverage=gx token-path verified")
                clearLiveReadFailure()
                return dHandle
            }
            recordAcquireRoute("route=mgcache, via=iOS 27.3+ direct dispatch, result=failed (see recorded failure)")
            throw GestaltFailure(lastLiveReadFailureKey ?? "MobileGestalt access was denied. Check the OS version and App Group signing.")
        }
        var rejection: Int64 = -1
        var unverifiedGroups: [String] = []
        for signedGroup in signedGroups {
            // Flags (P2-4, recorded — not unified): alt_flags=false,
            // create_dir=false, with the -4 create-and-retry below.
            // This target is this app's own group container, so the
            // missing-directory case (-4) is handled here by creating
            // Library/Caches directly and retrying, instead of asking
            // the query to create directories. `GXCustomizationAccess
            // acquirePath:` deliberately uses create_dir=true with no
            // retry, because it leases foreign containers it cannot
            // create directories in. The read/write audit found no
            // evidence either flag set is wrong; do not "align" them
            // without device evidence.
            var handle = worse_query(target, signedGroup, false, false)
            if handle == -4, let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: signedGroup) {
                // The exploit swaps Library/Caches for a symlink, so a container
                // without Library fails until the directory exists.
                try? FileManager.default.createDirectory(at: root.appendingPathComponent("Library/Caches"),
                                                         withIntermediateDirectories: true)
                handle = worse_query(target, signedGroup, false, false)
            }
            if handle >= 0 {
                // A granted handle is not yet access (60000005):
                // the GX layer refuses a legacy token whose path
                // does not cover the cache directory before it
                // consumes it, and the same discipline applies to
                // a worse_query lease. worse_query exposes no
                // token path, so the coverage proof is the
                // equivalent trial read under the held handle
                // (`leaseCoversCacheTarget`). A lease that fails
                // it is the 27.3-style fake success arriving
                // early — scope over the group container's own
                // Library/Caches only — so release it and keep
                // going: the next group, then the D layer, may
                // still grant real access.
                if leaseCoversCacheTarget() {
                    recordAcquireRoute("route=worse_query, group=\(signedGroup), coverage=trial-read plist verified")
                    clearLiveReadFailure()
                    return handle
                }
                worse_query_release(handle)
                unverifiedGroups.append(signedGroup)
                recordAcquireRoute("route=worse_query, group=\(signedGroup), coverage=trial-read FAILED, lease released as fake success")
                continue
            }
            rejection = handle
        }
        if rejection == -1 && unverifiedGroups.isEmpty {
            recordLiveReadFailure("The signed app has no usable App Group. Enable its App Group capability and sign it again.",
                                  detail: signedGroupEvidence(GXEntitlementsReader.signedAppGroups()))
            throw GestaltFailure("The signed app has no usable App Group. Enable its App Group capability and sign it again.")
        }
        // No worse_query lease was accepted: every group was
        // denied, or granted a lease that failed the coverage
        // verification above. Fall back to the splork D-layer
        // route (GXMGTokenAccess) before giving up. The D layer
        // honours the selected GX access route and picks its own
        // method by OS version (race after a hotd0g parent grant
        // inside the race window; the legacy query through the
        // container-manager API outside it, with the race kept
        // behind it on 27.3.1). Since 60000005 this point is only
        // reached outside the race window — the window dispatches
        // to the D layer directly, above — and a working,
        // coverage-verified lease is taken in the loop and never
        // gets here.
        if let dHandle = acquireMGCacheAccess(target: target) {
            failureStateLock.lock()
            lastGrantedRouteIsDLayer = true
            failureStateLock.unlock()
            recordAcquireRoute("route=mgcache, via=fallback after worse_query, coverage=gx token-path verified")
            clearLiveReadFailure()
            return dHandle
        }
        if !unverifiedGroups.isEmpty {
            recordAcquireRoute("route=none granted, worse_query leases failed coverage verification for groups: \(unverifiedGroups.joined(separator: ", ")), mgcache fallback also failed")
        }
        throw GestaltFailure(lastLiveReadFailureKey ?? "MobileGestalt access was denied. Check the OS version and App Group signing.")
        #endif
    }

    /// Whether this OS dispatches the cache acquisition straight
    /// to the D layer (60000005): iOS 27.3.0 is where
    /// canonicalURLForPart normalisation broke the legacy symlink
    /// lease — and, per build 60000002 field evidence, turned its
    /// failure into a possible fake success — and it is the OS
    /// from which upstream GestaltX's own cache route is
    /// GXMGTokenAccess alone. The window is patch-aware: field
    /// reports (2027-01-01) show iOS 27.3.1 reading through the
    /// stable channel again, so 27.3.1 leaves the window and the
    /// verified legacy loop below runs first there, exactly as
    /// below 27.3. Leaving the window does not weaken the
    /// anti-fake-success discipline: a granted lease on 27.3.1 is
    /// still accepted only after `leaseCoversCacheTarget` proves
    /// it reaches the cache file, because a handle alone was
    /// never success — that is the whole lesson of 60000005, and
    /// 27.3.1's lease behaviour is not device-verified yet, so
    /// the trial read is what makes trying the stable route
    /// there safe. OS lines past the 27.3 line keep the window
    /// until field evidence says otherwise.
    /// Swift half of the 27.3 race gate; the Objective-C half is
    /// `GXMGNeedsRace` in GestaltX/Splork/GXMGTokenAccess.m.
    /// The two must agree — if the boundary moves, move both.
    private static var mgCacheRouteRequired: Bool {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        if version.majorVersion == 27, version.minorVersion == 3 {
            return version.patchVersion == 0
        }
        return (version.majorVersion, version.minorVersion) >= (27, 3)
    }

    /// Whether this OS is in the band where the stable reading
    /// route is restored (iOS 27.3.1 within the 27.3 line): the
    /// failure copy keys off it, because a failure there is a
    /// stable-route failure, not the iOS 27.3.0 race.
    private static var mgStableRouteRestored: Bool {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return version.majorVersion == 27 && version.minorVersion == 3 && version.patchVersion >= 1
    }

    /// Coverage proof for a worse_query lease, in the equivalent
    /// form available to the Swift layer (60000005). The GX layer
    /// refuses a legacy token whose path does not cover the cache
    /// directory — it checks the token path's prefix before
    /// consuming (GXMGTokenAccess's legacy branch). worse_query
    /// returns a bare int64 handle and exposes no token path, so
    /// the equivalent check here is behavioural: under the held
    /// handle, trial-read the target cache file itself and
    /// require its bytes to parse as a plist dictionary. A fake
    /// success — a scope covering only the group container's own
    /// Library/Caches — cannot produce the real cache file: the
    /// read fails outright, or yields bytes that are not the
    /// cache plist. The read is the same one the store performs
    /// first under any accepted lease (`loadDevice`), so a lease
    /// that passes here cannot disagree with the read it stands
    /// for; the parse keeps a same-named foreign file from
    /// passing on readability alone.
    private static func leaseCoversCacheTarget() -> Bool {
        let url = URL(fileURLWithPath: GestaltKeys.devicePath)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return false }
        let parsed: Any
        do {
            parsed = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            return false
        }
        return parsed is NSDictionary
    }

    // MARK: - Splork D-layer fallback (GXMGTokenAccess)

    /// The specific reason the last live-read acquisition failed, as
    /// a Localizable key: which route was tried last and what
    /// blocked it. The direct-container inspection can only report
    /// the absent system group; this records why the actual lease
    /// routes failed, so the home page and MG Control can state the
    /// real blocker (no App Group / parent grant / 27.3 race)
    /// instead of a generic "read failed". Set whenever
    /// `acquireLiveAccess` throws, cleared whenever it succeeds.
    private static let failureStateLock = NSLock()
    private static var failureKeyStorage: String?
    private static var failureDetailStorage: String?
    private static var dLayerFailure: (code: Int64, key: String, detail: String?, at: Date)?
    /// Which route produced the lease `acquireLiveAccess` most
    /// recently returned: the legacy worse_query lease, or the
    /// splork D layer. The writability verdict further down reads
    /// the GX diagnostics only when the D layer produced the
    /// handle — those diagnostics describe the last D-layer
    /// attempt, so reading them for a worse_query handle could
    /// resurrect a stale verdict from an earlier, unrelated
    /// attempt.
    private static var lastGrantedRouteIsDLayer = false

    /// The route evidence of the most recent acquisition
    /// (60000005): which route the attempt actually took — the
    /// legacy worse_query lease or the D layer (mgcache), direct
    /// or as fallback — and what the coverage verification
    /// decided. Recorded on every outcome, success or failure, so
    /// a field report can settle in one look whether a bad read
    /// or write ever held real cache access, instead of inferring
    /// it from the symptom. Kept beside the recorded failure
    /// rather than inside it: a success has no failure record,
    /// and its route is exactly what a later failure is compared
    /// against.
    private static var acquireRouteEvidenceStorage: String?

    static var lastAcquireRouteEvidence: String? {
        failureStateLock.lock(); defer { failureStateLock.unlock() }
        return acquireRouteEvidenceStorage
    }

    private static func recordAcquireRoute(_ evidence: String) {
        failureStateLock.lock()
        acquireRouteEvidenceStorage = evidence
        failureStateLock.unlock()
        // P-01: the same recording point also feeds the
        // process-wide route state, so every consumer reads
        // one aggregated outcome instead of re-judging routes.
        AccessRouteState.feed(evidence: evidence)
    }

    /// Coordination for the bounded async probe (`probeLiveAccess`,
    /// in the extension below): the one in-flight detached probe,
    /// shared by every concurrent caller, so a slow acquisition is
    /// never stacked twice behind the GX layer's own lock. Guarded
    /// by its own lock, which is only ever held long enough to read
    /// or replace the task reference — never across an acquisition.
    private static let liveProbeCoordinationLock = NSLock()
    private static var inFlightLiveProbe: Task<Bool, Never>?

    static var lastLiveReadFailureKey: String? {
        failureStateLock.lock(); defer { failureStateLock.unlock() }
        return failureKeyStorage
    }

    /// Evidence recorded alongside `lastLiveReadFailureKey` for
    /// the blockers where the signing itself is in question (no
    /// usable App Group, hotd0g parent grant): the App Groups the
    /// final signature actually carries, read at failure time, so
    /// a signing problem can be pinpointed in one look instead of
    /// a bare "no usable group". Group names are the user's own
    /// certificate data and are shown in full.
    static var lastLiveReadFailureDetail: String? {
        failureStateLock.lock(); defer { failureStateLock.unlock() }
        return failureDetailStorage
    }

    /// The recorded failure as one user-facing text: the localized
    /// reason, with the signed-App-Group evidence appended when
    /// one was recorded.
    static var lastLiveReadFailureText: String? {
        guard let key = lastLiveReadFailureKey else { return nil }
        guard let detail = lastLiveReadFailureDetail else { return L(key) }
        return L(key) + " " + detail
    }

    private static func recordLiveReadFailure(_ key: String, detail: String? = nil) {
        failureStateLock.lock()
        failureKeyStorage = key
        failureDetailStorage = detail
        failureStateLock.unlock()
    }

    private static func clearLiveReadFailure() {
        failureStateLock.lock()
        failureKeyStorage = nil
        failureDetailStorage = nil
        dLayerFailure = nil
        // A success anywhere invalidates a cached probe verdict at
        // once, so a stale "unavailable" cannot outlive the read
        // that just proved the route works.
        liveProbeVerdict = nil
        failureStateLock.unlock()
    }

    /// The App Groups in the final signature, as failure evidence:
    /// the full list when the signature carries any, an explicit
    /// "none" sentence when it carries none. The unsigned IPA
    /// ships no entitlements of its own, so the re-signed result
    /// is whatever the certificate's profile carries — this list
    /// is the ground truth for a signing problem.
    private static func signedGroupEvidence(_ groups: [String]) -> String {
        guard !groups.isEmpty else {
            return L("No App Group was found in the final signature.")
        }
        return String(format: L("Signed App Groups found in the final signature: %@"),
                      groups.joined(separator: ", "))
    }

    /// One splork D-layer acquisition for the cache directory (see
    /// GestaltX/Splork/GXMGTokenAccess.h): the same type3 read-write
    /// scope the legacy lease produces, obtained through the app's
    /// own signed App Groups with no private entitlements. Returns
    /// the consumed handle — released by `releaseLiveAccess`
    /// (worse_query_release, i.e. sandbox_extension_release, the
    /// release the GX header specifies) — or nil after recording
    /// the specific failure.
    ///
    /// A failed attempt is remembered briefly: the access
    /// probe behind `liveAccessAvailable` is re-evaluated on view
    /// refreshes, and re-running a full 120-attempt race on every
    /// evaluation would stall the UI in exactly the state where the
    /// user is reading the failure. The window is 2 seconds
    /// (60000009, D-08: at 5 seconds a manual retry — or a retry
    /// right after pasting a fresh token — replayed the stale
    /// failure without re-running anything; token import also
    /// invalidates the cache immediately, see
    /// `invalidateCachedAccessVerdicts`). A manual retry after
    /// the window runs the full attempt again.
    private static func acquireMGCacheAccess(target: String) -> Int64? {
        failureStateLock.lock()
        if let failure = dLayerFailure, Date().timeIntervalSince(failure.at) < 2 {
            let key = failure.key
            let detail = failure.detail
            failureStateLock.unlock()
            recordLiveReadFailure(key, detail: detail)
            return nil
        }
        failureStateLock.unlock()
        let handle = GXMGTokenAccess.acquire(forPath: target)
        if handle >= 0 { return handle }
        let diagnostics = GXMGTokenAccess.diagnostics()
        let key = mgCacheFailureKey(code: handle, diagnostics: diagnostics)
        let detail = mgCacheGroupEvidence(code: handle, diagnostics: diagnostics)
        failureStateLock.lock()
        dLayerFailure = (code: handle, key: key, detail: detail, at: Date())
        failureStateLock.unlock()
        recordLiveReadFailure(key, detail: detail)
        return nil
    }

    /// The signed-App-Group evidence for the D-layer blockers
    /// where the signature is in question (no usable group, parent
    /// grant). Read from the attempt diagnostics, which carry
    /// every group in the final signature, usable or not: a
    /// signature whose groups exist but resolve no container is a
    /// different problem from a signature with no groups at all,
    /// and the failure text must say which one it is. Other
    /// blockers (race, consume) carry no group evidence — the
    /// groups were usable and the failure was elsewhere. The one
    /// exception is the protected-group refusal (-47): its
    /// evidence is the protected groups themselves, named from
    /// the same diagnostics, so the user can see exactly which
    /// host group the race refused to touch.
    private static func mgCacheGroupEvidence(code: Int64, diagnostics: [String: Any]) -> String? {
        if code == Int64(GXMGTokenError.protectedGroup.rawValue) {
            guard let protected = diagnostics["protectedGroups"] as? [String],
                  !protected.isEmpty else { return nil }
            return String(format: L("Protected App Groups in the final signature: %@"),
                          protected.joined(separator: ", "))
        }
        let mode = diagnostics["mode"] as? String
        let canRace = diagnostics["canRace"] as? Bool
        let isParentBlock = code == Int64(GXMGTokenError.parentGrant.rawValue)
            || (mode == "race" && canRace == false)
        guard code == Int64(GXMGTokenError.noGroup.rawValue) || isParentBlock else { return nil }
        let groups = (diagnostics["signedGroups"] as? [String])
            ?? (diagnostics["groups"] as? [String])
            ?? GXEntitlementsReader.signedAppGroups()
        return signedGroupEvidence(groups)
    }

    /// Maps a GXMGTokenAccess result onto the human reason for the
    /// failure, as a Localizable key. The parent-grant case is read
    /// from the attempt diagnostics: on the race route a failed
    /// parent grant surfaces as a race-failure code with
    /// canRace == false. That signal alone does not say why the
    /// grant did not yield access, so the copy splits on the one
    /// piece of direct evidence available — the signature's own
    /// bundle-id consistency — instead of guessing a cause.
    private static func mgCacheFailureKey(code: Int64, diagnostics: [String: Any]) -> String {
        if code == Int64(GXMGTokenError.noGroup.rawValue) {
            return "The signed app has no usable App Group. Enable its App Group capability and sign it again."
        }
        if code == Int64(GXMGTokenError.library.rawValue) {
            // -42: the container manager's symbols are absent
            // on this build — a root-cause statement, not the
            // generic denial: no signing change can restore a
            // missing system component.
            return "The system container manager component is unavailable on this build (its symbols are missing), so device reading cannot start. This is a system limitation, not a signing problem; re-signing, switching certificates or reinstalling will not help."
        }
        if code == Int64(GXMGTokenError.legacyFailed.rawValue) {
            // -45: the stable (legacy) query route ran and
            // produced no token. Route-level copy, kept apart
            // from the race wording: this route is not a race,
            // and on the bands that reach it there is no other
            // route behind it.
            return "The stable (legacy) query route did not produce an access token on this system, so device reading cannot start. Keep the iPhone unlocked with the screen on and read again; re-signing, switching certificates or reinstalling will not help."
        }
        if code == Int64(GXMGTokenError.consume.rawValue) {
            return "The kernel refused the sandbox extension token for this path."
        }
        if code == Int64(GXMGTokenError.protectedGroup.rawValue) {
            return "The only usable App Group belongs to the host app (such as LiveContainer), so access was refused to protect its certificate and data. Give the host an extra unused App Group, or install LilaShift standalone."
        }
        let mode = diagnostics["mode"] as? String
        let canRace = diagnostics["canRace"] as? Bool
        if code == Int64(GXMGTokenError.parentGrant.rawValue) || (mode == "race" && canRace == false) {
            // Evidence split (60000049, replacing the 60000003
            // copy): canRace == false proves only that the parent
            // grant did not yield write access — not why. The old
            // copy blamed a missing Siri entitlement / VoiceShortcuts
            // exception and sent the user back to re-register and
            // re-sign, but the attempt diagnostics carry no such
            // evidence, and the failure hits fully-enabled partner
            // signatures too. Two causes are actually distinguishable:
            // - The signature's application identifier belongs to a
            //   different bundle id: siriactionsd refuses the
            //   connection on the first message (4097) and the read
            //   cannot start at all. Provable from the signature
            //   itself (Hotd0g.bundleMismatch, the same check the
            //   signing-health page runs); the fix is reinstalling
            //   from the official direct-install page so the
            //   installed bundle id matches the signing.
            // - Everything else splits on the OS band. On iOS
            //   27.3.0 the read rides the parent-authorization
            //   race, which succeeds only intermittently under the
            //   system limit — a perfect signature still loses it.
            //   On iOS 27.3.1 the stable route is restored and
            //   runs first, so a failure there is a stable-route
            //   failure, not the 27.3.0 race. Either way the copy
            //   says retry with the device unlocked and the screen
            //   on, and says plainly that re-signing, switching
            //   certificates or reinstalling will not help.
            if Hotd0g.bundleMismatch() {
                return "The signing's application identifier belongs to a different bundle id, so the system service refused the connection (error 4097) and device reading cannot start. Reinstall from the official direct-install page so the installed bundle id matches the signing; signing again under another mismatched bundle id fails the same way."
            }
            if mgStableRouteRestored {
                return "Device reading did not get through this time. This system (iOS 27.3.1 or a later 27.3 patch) reads through the stable route that 27.3.1 restored — not the iOS 27.3 race — so this failure is not a signing problem: keep the iPhone unlocked with the screen on and read again. Re-signing, switching certificates or reinstalling will not help."
            }
            return "Device reading did not get through this time. On iOS 27.3 it relies on a system parent-authorization race that succeeds only intermittently, so this failure is not a signing problem: keep the iPhone unlocked with the screen on and read again. Re-signing, switching certificates or reinstalling will not help."
        }
        if code == Int64(GXMGTokenError.raceFailed.rawValue) {
            // A bundle-id mismatch refuses the connection before
            // any route runs (4097), so it outranks the race
            // reading here just as it does on the parent-grant
            // branch: blaming the race for a signature refusal
            // sends the user retrying a read that cannot start.
            if Hotd0g.bundleMismatch() {
                return "The signing's application identifier belongs to a different bundle id, so the system service refused the connection (error 4097) and device reading cannot start. Reinstall from the official direct-install page so the installed bundle id matches the signing; signing again under another mismatched bundle id fails the same way."
            }
            // The grant landed and the race itself lost: on
            // 27.3.0 that is the intermittent system limit, so the
            // copy stays on retry — no signing blame there either.
            // On 27.3.1 the race only ran as the fallback behind
            // the restored stable route, and the copy says both
            // routes were tried.
            if mgStableRouteRestored {
                return "Device reading did not get through this time. The stable route restored in iOS 27.3.1 did not get through, and the fallback race did not obtain access either: keep the iPhone unlocked with the screen on and try reading again."
            }
            return "The iOS 27.3 MobileGestalt cache race did not obtain access this time. Under the system limit it succeeds only intermittently: keep the iPhone unlocked with the screen on and try reading again."
        }
        // Every named code has its own copy above; anything
        // left (today only -40, which no current caller can
        // produce, and any future code) keeps the generic
        // sentence but carries the raw code, so the report is
        // diagnosable instead of a bare denial.
        return "MobileGestalt access was denied. Check the OS version and App Group signing. (error \(code))"
    }

    static func releaseLiveAccess(_ handle: Int64) {
        #if !targetEnvironment(simulator)
        worse_query_release(handle)
        #endif
    }

    // MARK: - Writable-verified acquisition (write path)

    /// Bounded retry policy for the writability-verified
    /// acquisition: whether the race lands writable is partly
    /// chance, so one operation may re-acquire a few times — but
    /// the attempts stay inside the operation, with a short pause
    /// between them, and the operation then fails with the
    /// recorded evidence instead of retrying forever or writing
    /// blind.
    static let writableAcquireMaxAttempts = 3
    static let writableAcquireRetryDelay: TimeInterval = 0.3

    /// Acquires a live-access lease and proves it can actually
    /// write before handing it out. `acquireLiveAccess` reports
    /// success for any handle ≥ 0, but a handle granted over a
    /// container the race did not truly rebind is read-capable
    /// only: every write through it dies at the writer's
    /// `open(O_RDWR)` with EPERM — the errno=1 failure users hit
    /// at the device writer, on devices whose neighbours with the
    /// same signing wrote fine. A handle that fails the
    /// writability verdict is released at once and the
    /// acquisition retried within this call; only a verified
    /// handle is returned. When every attempt is granted but not
    /// writable, the failure is recorded with the GX diagnostics
    /// evidence (route, canRace, cachesWritable, errno), so the
    /// user sees why the write stopped instead of a bare errno.
    static func acquireWritableLiveAccess() throws -> Int64 {
        #if targetEnvironment(simulator)
        throw GestaltFailure("Device access unavailable")
        #else
        let target = (GestaltKeys.devicePath as NSString).deletingLastPathComponent
        var attempt = 0
        while true {
            attempt += 1
            let handle = try acquireLiveAccess()
            let verdict = writabilityVerdict(target: target)
            if verdict.writable { return handle }
            releaseLiveAccess(handle)
            let key = "Access was granted but the MobileGestalt cache is not writable, so the write was stopped before it started."
            let detail = verdict.evidence + ", attempt=\(attempt)/\(writableAcquireMaxAttempts)"
            recordLiveReadFailure(key, detail: detail)
            if attempt >= writableAcquireMaxAttempts {
                throw GestaltFailure(lastLiveReadFailureText ?? key)
            }
            Thread.sleep(forTimeInterval: writableAcquireRetryDelay)
        }
        #endif
    }

    /// The writability verdict for the lease `acquireLiveAccess`
    /// just returned, with the evidence the verdict rests on.
    /// The primary judge on the D-layer route is the GX layer's
    /// own `cachesWritable`, which the GX layer measures at grant
    /// time under the consumed scope and records in its
    /// diagnostics; when it is absent — or the lease came from
    /// the legacy worse_query route, whose grants those
    /// diagnostics do not describe — the verdict falls back to
    /// an `access(W_OK)` measurement on the cache directory
    /// under the held lease.
    private static func writabilityVerdict(target: String) -> (writable: Bool, evidence: String) {
        failureStateLock.lock()
        let viaDLayer = lastGrantedRouteIsDLayer
        failureStateLock.unlock()
        var fields: [String] = []
        var preliminary: Bool?
        if viaDLayer {
            let diagnostics = GXMGTokenAccess.diagnostics()
            if let route = diagnostics["parentRoute"] as? String, !route.isEmpty {
                fields.append("parentRoute=\(route)")
            }
            if let mode = diagnostics["mode"] as? String, !mode.isEmpty {
                // This evidence reaches user surfaces (the
                // recorded failure text, and through it the
                // access probe's session-log line), so the mode
                // is named by the shared route display mapping
                // at this generation point only; the diagnostics
                // value itself is unchanged for its parsers.
                fields.append("mode=\(AccessRouteKind.displayName(forDiagnosticsValue: mode))")
            }
            if let canRace = diagnostics["canRace"] as? Bool {
                fields.append("canRace=\(canRace)")
            }
            if let writable = diagnostics["cachesWritable"] as? Bool {
                fields.append("cachesWritable=\(writable)")
                preliminary = writable
            }
        } else {
            fields.append("route=legacy lease")
        }
        if preliminary == nil {
            var accessErrno: Int32 = 0
            let writable = target.withCString { ptr -> Bool in
                if _DarwinFoundation3.access(ptr, W_OK) == 0 { return true }
                accessErrno = errno
                return false
            }
            fields.append("cachesWritable=\(writable) (access, errno=\(accessErrno))")
            preliminary = writable
        }
        // File-level arbiter (60000009, D-07): every measurement
        // above is DIRECTORY-level (the GX layer's cachesWritable
        // is an access(W_OK) on the cache directory; the fallback
        // is the same call here). Directory-writable does not imply
        // the plist FILE opens O_RDWR — build 60000004's field
        // failure was exactly that split: verdict green, writer's
        // open refused with errno=1 EPERM. So the verdict is not
        // final until the file itself has been trial-opened under
        // the held lease, the same open the writer will perform.
        // Opening and closing writes nothing.
        var fileErrno: Int32 = 0
        let fileWritable = GestaltKeys.devicePath.withCString { ptr -> Bool in
            let fd = open(ptr, O_RDWR | O_CLOEXEC | O_NOFOLLOW)
            if fd >= 0 { close(fd); return true }
            fileErrno = errno
            return false
        }
        fields.append("fileWritable=\(fileWritable) (open O_RDWR, errno=\(fileErrno))")
        return ((preliminary ?? false) && fileWritable, fields.joined(separator: ", "))
    }

    /// A real capability probe: take the same lease a read would
    /// take, then release it. The probe and the read share the one
    /// upstream acquisition path, so the probe cannot disagree with
    /// the read it stands for.
    ///
    /// The verdict is kept for a few seconds (60000003): views
    /// re-evaluate this probe on every refresh, and each evaluation
    /// used to run the full acquisition — the worse_query lease
    /// loop plus, on 27.3+, the D-layer race. Beyond stalling the
    /// UI, that churn repeatedly disturbs the race's container
    /// state: a probe that dies mid-swap leaves a swap backup
    /// behind, and the next attempt's entry recovery check then
    /// refuses to start, so one interrupted probe could make every
    /// later read fail the same way. Within the window the probe
    /// replays the last verdict; a real read always runs its own
    /// acquisition and is never served from this cache, and any
    /// successful acquisition clears the cached verdict at once.
    private static var liveProbeVerdict: (available: Bool, at: Date)?

    /// Drops every cached access verdict at once (60000009, D-08).
    /// Called when the inputs change — above all when sandbox
    /// tokens are imported or cleared — so the next probe or
    /// acquisition re-runs against the new state instead of
    /// replaying a verdict reached without the token.
    static func invalidateCachedAccessVerdicts() {
        failureStateLock.lock()
        dLayerFailure = nil
        liveProbeVerdict = nil
        failureStateLock.unlock()
    }

    static var liveAccessAvailable: Bool {
        failureStateLock.lock()
        if let probe = liveProbeVerdict,
           Date().timeIntervalSince(probe.at) < 2 {
            let verdict = probe.available
            failureStateLock.unlock()
            return verdict
        }
        failureStateLock.unlock()
        let verdict: Bool
        if let handle = try? acquireLiveAccess() {
            releaseLiveAccess(handle)
            verdict = true
        } else {
            verdict = false
        }
        failureStateLock.lock()
        liveProbeVerdict = (available: verdict, at: Date())
        failureStateLock.unlock()
        return verdict
    }

    static func publicProfile(now: Date = Date()) -> PublicDeviceProfile {
        let identity = SystemDeviceIdentitySource()
        let productType = identity.productType
        return PublicDeviceProfile(
            productType: productType,
            systemVersion: identity.osVersion,
            systemBuild: identity.osBuild,
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
            appBuild: Bundle.main.infoDictionary?["CFBundleVersion"] as? String,
            nativeAppleIntelligence: productType.map { DeviceAIEligibility.isNativeAppleIntelligence(productType: $0) },
            checkedAt: now)
    }
}

/// Resume-once gate for the bounded probe's deadline race: the
/// probe's verdict and the deadline compete to resume the waiting
/// caller, and exactly one of them may win. The loser is dropped,
/// never double-resumed.
private final class LiveProbeDeadlineGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<DeviceAccessProvider.LiveProbeOutcome, Never>?

    init(_ continuation: CheckedContinuation<DeviceAccessProvider.LiveProbeOutcome, Never>) {
        self.continuation = continuation
    }

    func resume(_ outcome: DeviceAccessProvider.LiveProbeOutcome) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: outcome)
    }
}

extension DeviceAccessProvider {
    /// The outcome of one bounded probe round. A timeout is not a
    /// denial: the underlying acquisition cannot be interrupted
    /// mid-flight (it holds the GX layer's own lock and runs to
    /// completion in the background, recording its verdict for
    /// the next round), so a timed-out round proves nothing about
    /// the route — only that it did not answer within the deadline.
    enum LiveProbeOutcome: Sendable {
        case available
        case denied
        case timedOut
    }

    /// The explicit deadline for one probe round on a user-facing
    /// refresh path (home, MG Control, the eSIM wizard, the
    /// `connect()` gate). A healthy route answers far inside it;
    /// a route that cannot answer settles the round at the
    /// deadline instead of freezing the page that asked.
    static let boundedProbeTimeout: Duration = .seconds(10)

    /// The last completed probe verdict while it is still inside
    /// the replay window, or nil when no verdict is on record.
    /// Pure state read — never starts an acquisition.
    static var cachedLiveProbeVerdict: Bool? {
        failureStateLock.lock()
        defer { failureStateLock.unlock() }
        guard let probe = liveProbeVerdict,
              Date().timeIntervalSince(probe.at) < 5 else { return nil }
        return probe.available
    }

    /// One live-access probe with an explicit deadline, run off
    /// the caller's actor and shared by every concurrent caller
    /// (single-flight): the synchronous acquisition behind
    /// `liveAccessAvailable` — worse_query per signed group, then
    /// the D layer's hotd0g parent grant (XPC waits of seconds
    /// per strategy) and its 120-attempt race — has no internal
    /// time bound, and evaluating it on the main actor froze the
    /// home page for its whole duration. Here the acquisition
    /// runs in one detached task; callers await it only up to
    /// `timeout`. A caller that times out leaves the probe
    /// running: when it lands, its verdict is in the replay
    /// cache for the next round.
    static func probeLiveAccess(timeout: Duration = boundedProbeTimeout) async -> LiveProbeOutcome {
        if let verdict = cachedLiveProbeVerdict {
            return verdict ? .available : .denied
        }
        liveProbeCoordinationLock.lock()
        let task: Task<Bool, Never>
        if let inFlightLiveProbe {
            task = inFlightLiveProbe
        } else {
            let created = Task.detached(priority: .userInitiated) {
                let verdict = liveAccessAvailable
                liveProbeCoordinationLock.lock()
                inFlightLiveProbe = nil
                liveProbeCoordinationLock.unlock()
                return verdict
            }
            inFlightLiveProbe = created
            task = created
        }
        liveProbeCoordinationLock.unlock()
        return await withCheckedContinuation { continuation in
            let gate = LiveProbeDeadlineGate(continuation)
            Task.detached(priority: .userInitiated) {
                gate.resume(await task.value ? .available : .denied)
            }
            Task.detached(priority: .utility) {
                try? await Task.sleep(for: timeout)
                gate.resume(.timedOut)
            }
        }
    }
}

/// Session log storage, deliberately a separate observable
/// object from `GestaltManager`. The log used to be a
/// `@Published` property of the manager itself, so every line
/// appended during a device read republished the shared manager
/// and invalidated every view observing it — the home page
/// included, once per log line (PERF-AUDIT P1-1). Appends now
/// publish only this store, and only the log surfaces (session
/// log page, diagnostics card, apply-progress derivation)
/// observe it.
final class GestaltSessionLog: ObservableObject {
    @Published private(set) var lines: [String] = []

    func append(_ line: String) {
        lines.append(line)
        if lines.count > 1000 { lines.removeFirst(lines.count - 1000) }
    }

    func clear() { lines = [] }
}

@MainActor
final class GestaltManager: ObservableObject {
    typealias WorkspaceBackupPreview = RestoreEngine.SandboxReview
    typealias DeviceBackupPreview = RestoreEngine.DevicePreview
    /// Views name the duplicate-handling choice through the
    /// manager, never the engine (module boundary: engines are
    /// manager-only).
    typealias DuplicatePolicy = RestoreEngine.DuplicatePolicy

    @Published private(set) var snapshot: DocumentSnapshot? {
        didSet { modifiedReportCache = nil }
    }
    @Published private(set) var working: GestaltDocument? { didSet { persistStagedState() } }
    @Published private(set) var isBusy = false
    /// True only while `connect()` is reading the device. Presentation
    /// state for the read-progress card; no read/write behavior depends
    /// on it.
    @Published private(set) var isReading = false
    @Published private(set) var status = "Connect to your device or open a plist."
    @Published private(set) var deviceAccessible = false
    /// Tier A public device facts, refreshed by `refreshDeviceAccess()`
    /// and by a gated `connect()`. `nil` until the first refresh.
    @Published private(set) var publicProfile: PublicDeviceProfile?
    /// Why tier C (live device reading) is unavailable on this
    /// installation, in user-facing terms, with the tier B route named.
    /// `nil` while a live read has not been ruled out.
    @Published private(set) var deviceAccessNote: String?
    @Published private(set) var liveReadBlocked = false
    /// The actual live-access verdict from the most recent
    /// authorization refresh: `true` when a live route was
    /// available (the direct container, the worse_query lease, or
    /// the GX D-layer route behind the lease), `false` when every
    /// route was denied, `nil` before the first refresh — never
    /// assumed granted. Write surfaces whose mechanism the build
    /// sentinel classifies as blocked consult this verdict: the
    /// lease is the real check, not the build number alone.
    @Published private(set) var liveAccessVerdict: Bool?
    @Published private(set) var mobileGestaltAccess = MobileGestaltAccess.unchecked
    @Published private(set) var lastLiveReadAt: Date?
    @Published private(set) var lastLiveReadError: String?
    @Published private(set) var backups: [BackupRecord] = []
    /// The report of the most recent restore attempt (success or
    /// failure), from the eight-step `RestoreEngine` pipeline. Kept
    /// for the Backups view; a failure is a failed outcome in it,
    /// never a thrown error.
    @Published private(set) var lastRestoreReport: RestoreEngine.Report?
    @Published private(set) var lastSandboxRestore: RestoreEngine.SandboxReceipt?
    /// Preference backup awaiting explicit user confirmation;
    /// never restored silently on file selection.
    @Published var pendingPreferencePreview: LilaPreferencePreview?
    /// The session log store (see `GestaltSessionLog` for why it
    /// is not a published property of this manager). `logs`
    /// remains as a read passthrough for non-view callers.
    let sessionLog = GestaltSessionLog()
    var logs: [String] { sessionLog.lines }
    /// Structured operation events recorded this session (reads and
    /// backups only — see `OperationEventRecorder`). Observation
    /// only: recording never changes an operation's outcome.
    let operationEvents = OperationEventRecorder()
    /// Real measured durations of this session's long operations
    /// (backup, restore, live probe, monitor refresh, apply).
    /// Stage 3 only built the monitor (ADR-2-12); Stage 9 wires it
    /// into the operations and shows the samples in the Diagnostics
    /// Centre. Every sample is a real measured duration — an
    /// operation with no runs has no row, never a placeholder.
    let performance = PerformanceMonitor()
    /// When the last successful read happened, or `nil` when no read
    /// has happened yet. Read-path state only.
    @Published private(set) var lastReadAt: Date?
    @Published var message: String?
    @Published var needsRestart = false
    @Published var choices: [String: PresetChoice] = [:] { didSet { persistStagedState() } }
    @Published var regionID = "keep" { didSet { persistStagedState() } }
    @Published var regionCodeID = "keep" { didSet { persistStagedState() } }
    @Published var modelID = "keep" { didSet { persistStagedState() } }
    /// Region mode for China Unlock (default region-code-only).
    /// Persisted across launches; never reset by loading a document.
    /// The one-tap unlock stages the same items in either mode (10 on
    /// non-native hardware, 3 on native Apple Intelligence hardware);
    /// the mode only affects manual region presets and restoring an
    /// unlock applied by an older build.
    @Published var chinaUnlockRegionMode: ChinaUnlockRegionMode = .regionCodeOnly
    /// Whether Full US staging also writes the regulatory model
    /// number (its own switch since 2026-12-26, default off — see
    /// `ChinaUnlockUSModelSetting`). Persisted across launches.
    @Published var chinaUnlockIncludesUSModel: Bool = false
    /// The legacy-device AI experiment's state record, loaded at
    /// launch and refreshed by the experiment's own operations.
    @Published private(set) var legacyAIExperimentRecord: LegacyAIExperimentRecord?
    /// The typed outcome of the last record read. The record
    /// property alone cannot distinguish "no record exists" from
    /// "a record file is present but damaged or in a format this
    /// build cannot read" (LS-AUDIT-0011), and that distinction
    /// decides whether a new run may start: a present-but-unusable
    /// record may be the only recovery basis for the original
    /// identity and must be dealt with, never silently treated as
    /// absent. Refreshed wherever the record is refreshed.
    @Published private(set) var legacyAIExperimentRecordState: LegacyAIExperimentReadResult = .missing
    /// True only after a leftover `.prepared` record was checked
    /// against the live device and its write demonstrably did NOT
    /// land. Only then may the card offer to discard that record.
    @Published private(set) var legacyAIExperimentPreparedWriteDidNotLand = false
    /// The user explicitly confirmed an unverified (warned) AI staging
    /// combination after reading its reason on the checkup card, by
    /// tapping Fix. In-memory only, never persisted: a fresh launch
    /// re-surfaces the warning. Reset whenever a new document is loaded.
    /// Only ever converts a `.warn` decision into `.allow` (see
    /// `AIStagingGuard`); a `.block` is never overridden by it.
    @Published var userConfirmedUnverifiedAICombination = false
    @Published var changesName = false { didSet { persistStagedState() } }
    @Published var modelName = "" { didSet { persistStagedState() } }
    @Published var subtype = 0 { didSet { persistStagedState() } }
    @Published private(set) var wapiChoice: WAPIChoice = .keep { didSet { persistStagedState() } }
    @Published private(set) var cacheOptionChoice: CacheOptionChoice = .keep { didSet { persistStagedState() } }
    /// True when the staged changes now showing were recovered
    /// from the on-disk staged-state record after a relaunch
    /// (see `persistStagedState`), so the UI can tell the user
    /// these are last session's unapplied changes — restored for
    /// review, never silently applied.
    @Published private(set) var restoredStagedChanges = false
    private let files: GestaltFileStore
    private let inspectMobileGestaltAccess: @Sendable () -> MobileGestaltAccess
    /// The backup library directory and this installation's ID,
    /// kept so an imported backup can be registered as a library
    /// card in the same format the store itself writes.
    private let backupDirectoryURL: URL
    private let installationID: String
    let changeJournal: ChangeRecordStore?
    @Published private(set) var changeJournalNotice: String?
    /// Bumped by every new import attempt. A slow earlier task
    /// that finishes after a newer pick must not overwrite the
    /// newer result, message, or receipt.
    private var importGeneration = 0
    private var activeFileRead: Int?
    private var reviewedCopy: (id: UUID, generation: Int)?
    private var restoreConsent: (id: UUID, digest: String, live: String)?
    private let workspaceRoot: URL
    private let restoreBuild: () -> String?
    struct BackupIssue {
        let message: String
        let details: String
        let retryRecord: BackupRecord?
    }
    @Published private(set) var backupIssue: BackupIssue?
    struct RestoreReceipt: Codable {
        let id: UUID
        let digest: String
        let date: Date
        let changes: Int
        let unchanged: Int
        let succeeded: Bool
    }
    @Published private(set) var recentRestore: RestoreReceipt?
    @Published private(set) var recheckResult: String?
    private var restoreReceiptURL: URL { backupDirectoryURL.appendingPathComponent("RecentRestore.v1.json") }

    // MARK: - Staged-state persistence (stability audit #2)
    //
    // Staged-but-unapplied changes used to live only in memory:
    // choices, the region/model selections and the working
    // document's direct edits all vanished when the process died,
    // with no hint anything had been staged. The staged state is
    // now written to Application Support on every staging
    // mutation (the didSet hooks on the properties above) and
    // restored when the SAME baseline document is loaded again
    // after a relaunch. The record is bound to the baseline's
    // SHA-256: a record whose baseline no longer matches is
    // discarded, never applied onto a different document.
    // Restored changes are staged for review only — restoring
    // never writes to the device by itself.

    struct StagedStateRecord: Codable {
        var snapshotSHA256: String
        var sourceIsDevice: Bool
        var choices: [String: Int]
        var regionID: String
        var regionCodeID: String
        var modelID: String
        var changesName: Bool
        var modelName: String
        var subtype: Int
        var cacheOptionChoice: Int
        var wapiChoice: Int
        /// Binary-plist dictionary of CacheExtra keys whose
        /// working value differs from the baseline's (direct
        /// document edits: cache options, field drafts, slots).
        var workingDiff: Data?
        /// CacheExtra keys present in the baseline but removed
        /// in the working document.
        var workingRemovedKeys: [String]
        /// Binary-plist dictionary of changed top-level keys.
        var workingTopDiff: Data?
        /// The working document's whole CacheData when it
        /// differs from the baseline's (slot/marker edits).
        var workingCacheData: Data?
        var savedAt: Date
    }

    private var stagedStateURL: URL {
        backupDirectoryURL.deletingLastPathComponent()
            .appendingPathComponent("StagedGestaltState.v1.json")
    }
    /// Suppresses persistence while `accept` resets or restores
    /// state, so a half-reset manager never overwrites the
    /// record it is about to read.
    private var isRestoringStagedState = false

    private func persistStagedState() {
        guard !isRestoringStagedState, let snapshot, let working else { return }
        guard changeCount > 0 else {
            // Nothing staged: no record. (Also the path by which
            // apply/clear delete the record — their resets drive
            // the count to zero under a new or discarded baseline.)
            deleteStagedStateRecord()
            return
        }
        let before = snapshot.document.extra, after = working.extra
        var diff: [String: Any] = [:]
        var removed: [String] = []
        for key in Set(before.keys).union(after.keys) {
            switch (before[key], after[key]) {
            case (nil, nil): continue
            case (let a?, let b?) where GestaltDocument.valuesEqual(a, b): continue
            case (_, let b?): diff[key] = b
            case (_, nil): removed.append(key)
            }
        }
        var topDiff: [String: Any] = [:]
        for key in Set(snapshot.document.topLevelKeys).union(working.topLevelKeys) {
            let a = snapshot.document.topLevelValue(for: key)
            let b = working.topLevelValue(for: key)
            switch (a, b) {
            case (nil, nil): continue
            case (let x?, let y?) where GestaltDocument.valuesEqual(x, y): continue
            case (_, let y?): topDiff[key] = y
            default: continue // top-level keys are never deletable
            }
        }
        let record = StagedStateRecord(
            snapshotSHA256: snapshot.sha256,
            sourceIsDevice: snapshot.source == .device,
            choices: choices.reduce(into: [:]) { if $1.value != .keep { $0[$1.key] = $1.value.rawValue } },
            regionID: regionID, regionCodeID: regionCodeID, modelID: modelID,
            changesName: changesName, modelName: modelName, subtype: subtype,
            cacheOptionChoice: cacheOptionChoice.rawValue, wapiChoice: wapiChoice.rawValue,
            workingDiff: diff.isEmpty ? nil
                : try? PropertyListSerialization.data(fromPropertyList: diff, format: .binary, options: 0),
            workingRemovedKeys: removed.sorted(),
            workingTopDiff: topDiff.isEmpty ? nil
                : try? PropertyListSerialization.data(fromPropertyList: topDiff, format: .binary, options: 0),
            workingCacheData: working.cacheData != snapshot.document.cacheData ? working.cacheData : nil,
            savedAt: Date())
        guard let data = try? JSONEncoder().encode(record) else { return }
        try? FileManager.default.createDirectory(
            at: stagedStateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: stagedStateURL, options: [.atomic])
    }

    private func deleteStagedStateRecord() {
        try? FileManager.default.removeItem(at: stagedStateURL)
    }

    /// Restores a recorded staged state onto a freshly accepted
    /// baseline. Runs at the end of `accept` (under the
    /// suppression flag) only for real load paths — never for
    /// the test loader, so unit tests stay hermetic.
    private func restoreStagedStateIfRecorded(into loaded: DocumentSnapshot) {
        guard let data = try? Data(contentsOf: stagedStateURL),
              let record = try? JSONDecoder().decode(StagedStateRecord.self, from: data) else { return }
        guard record.snapshotSHA256 == loaded.sha256,
              record.sourceIsDevice == (loaded.source == .device) else {
            // Bound to a baseline that is gone: the diffs were
            // computed against another document's originals and
            // must not land on this one.
            deleteStagedStateRecord()
            return
        }
        var doc = loaded.document
        if let diffData = record.workingDiff,
           let diff = (try? PropertyListSerialization.propertyList(from: diffData, options: [], format: nil)) as? [String: Any] {
            for (key, value) in diff { doc.set(value, for: key) }
        }
        for key in record.workingRemovedKeys { doc.set(nil, for: key) }
        if let topData = record.workingTopDiff,
           let top = (try? PropertyListSerialization.propertyList(from: topData, options: [], format: nil)) as? [String: Any] {
            for (key, value) in top { doc.setTopLevel(value, for: key) }
        }
        if let cacheData = record.workingCacheData { doc.setCacheData(cacheData) }
        working = doc
        choices = record.choices.reduce(into: [:]) { result, pair in
            if let choice = PresetChoice(rawValue: pair.value) { result[pair.key] = choice }
        }
        regionID = record.regionID
        regionCodeID = record.regionCodeID
        modelID = record.modelID
        changesName = record.changesName
        modelName = record.modelName
        subtype = record.subtype
        cacheOptionChoice = CacheOptionChoice(rawValue: record.cacheOptionChoice) ?? .keep
        wapiChoice = WAPIChoice(rawValue: record.wapiChoice) ?? .keep
        restoredStagedChanges = changeCount > 0
        if !restoredStagedChanges { deleteStagedStateRecord() }
    }

    /// Discards staged changes that were restored from the
    /// record (the "start over" half of the restore prompt).
    func discardRestoredStagedChanges() {
        clearStaged()
    }

    enum SaveResult {
        case saved(BackupRecord), existing(BackupRecord), failed(String), cancelled
    }

    func dismissBackupIssue() { backupIssue = nil }

    private func backupFailure(_ text: String, stage: String, category: String,
                               format: String = "—", size: Int? = nil, retry: BackupRecord? = nil) {
        // Only fixed stage/category labels, an integer version and size are copied.
        // Never copy error descriptions, filenames, paths, identifiers or plist values.
        let count = size.map { "\($0) B" } ?? "—"
        let action = retry == nil
            ? LilaCopy.localized("检查下载及访问权限，重新选择原件；若凭证不可用，请解锁或从原安装重新导出。", "Check download/access, unlock and select the original, or export from the original installation.")
            : LilaCopy.localized("核对本机原备份与设备状态后，重新预检。", "Check the original backup and device, then repeat preflight.")
        let details = "\(stage) · \(category)\n\(format) · \(count)\n\(action)"
        backupIssue = BackupIssue(message: text, details: details, retryRecord: retry)
        message = text
    }
    func backupSelectionFailed() {
        backupFailure(LilaCopy.localized("未取得所选文件，请重新选择。", "No file was received. Choose it again."),
                      stage: "selection", category: "provider")
    }


    init(deviceStore: GestaltFileStore? = nil,
         library: URL? = nil, installation: String? = nil,
         restoreBuild: @escaping () -> String? = { SystemDeviceIdentitySource().osBuild },
         inspectMobileGestaltAccess: @escaping @Sendable () -> MobileGestaltAccess = { DeviceAccessProvider.access() }) {
        self.inspectMobileGestaltAccess = inspectMobileGestaltAccess
        let defaults = UserDefaults.standard
        chinaUnlockRegionMode = ChinaUnlockRegionMode.stored
        chinaUnlockIncludesUSModel = ChinaUnlockUSModelSetting.stored
        let legacyAIRead = LegacyAIExperimentStore.read()
        legacyAIExperimentRecordState = legacyAIRead
        legacyAIExperimentRecord = legacyAIRead.record
        let deviceID = installation ?? defaults.string(forKey: "GestaltX.installationID") ?? UUID().uuidString
        if installation == nil { defaults.set(deviceID, forKey: "GestaltX.installationID") }
        self.restoreBuild = restoreBuild
        workspaceRoot = (library ?? URL.applicationSupportDirectory)
            .appending(path: "LocalPlistWorkspace", directoryHint: .isDirectory)
        let directory = library ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GestaltX/Backups", isDirectory: true)
        backupDirectoryURL = directory
        installationID = deviceID
        if let library {
            changeJournal = ChangeRecordStore(directory: library.appendingPathComponent("History", isDirectory: true), deviceID: deviceID)
        } else if deviceStore == nil && installation == nil {
            changeJournal = ChangeRecordStore(directory: RestoreIntelligence.historyDirectory, deviceID: deviceID)
        } else {
            // An injected fixture must not write a live installation's journal.
            changeJournal = nil
        }
        files = deviceStore ?? GestaltFileStore(
            deviceURL: URL(fileURLWithPath: GestaltKeys.devicePath),
            backupDirectory: directory,
            deviceID: deviceID,
            acquire: {
                // Tier C acquisition point: the upstream GestaltX
                // lease, taken by DeviceAccessProvider exactly as
                // upstream takes it. When no usable App Group grants
                // a lease the acquisition throws the true reason.
                // Protected write-back stays fail-closed.
                try DeviceAccessProvider.acquireLiveAccess()
            },
            release: { handle in DeviceAccessProvider.releaseLiveAccess(handle) },
            acquireForWrite: { try DeviceAccessProvider.acquireWritableLiveAccess() },
            // Outside a held lease this is the write gate's
            // fallback, and it reads the bounded probe's
            // cached verdict: the synchronous getter here used
            // to run the full acquisition on whatever thread
            // asked. No verdict on record fails closed, the
            // same posture the store documents for protected
            // write-back.
            mayWriteDevice: { DeviceAccessProvider.cachedLiveProbeVerdict ?? false },
            mirrorsSystemVault: false,
            expectedDeviceURL: URL(fileURLWithPath: GestaltKeys.devicePath))
        if let data = try? Data(contentsOf: directory.appendingPathComponent("RecentRestore.v1.json")) {
            recentRestore = try? JSONDecoder().decode(RestoreReceipt.self, from: data)
        }
    }

    var changeKeys: [String] {
        guard let before = snapshot?.document, let after = preview else { return [] }
        return Self.changeKeys(before: before, after: after)
    }
    var cacheDataChanges: [CachedBooleanChange] {
        guard let original = snapshot?.document, let edited = preview else { return [] }
        return DeviceCacheOptions.changes(from: original, to: edited)
    }
    /// Full CacheData diff for the review sheet, including any changed
    /// byte outside the known slots.
    var cacheDataDiff: CacheDataDiff? {
        guard let original = snapshot?.document, let edited = preview else { return nil }
        return DeviceCacheOptions.diff(from: original, to: edited)
    }
    /// Pre-preview validation gate: the same `validateEdit` that `commit`
    /// enforces, run when the review sheet opens so a staged edit that
    /// fails validation is shown (and Apply disabled) before Apply is
    /// pressed. The commit-time check remains the enforcement point.
    var previewValidationError: String? {
        guard let snapshot, let preview else { return nil }
        do {
            try DeviceCacheOptions.validateEdit(from: snapshot.document, to: preview)
            return nil
        } catch {
            return error.localizedDescription
        }
    }
    /// One preview build per access: `changeKeys` and
    /// `cacheDataChanges` each build the preview on their own, so
    /// counting both here used to build it twice per body
    /// evaluation — and `changeCount` is read on many body paths
    /// (home, cards, review sheet). The count is identical; only
    /// the rebuild is removed.
    var changeCount: Int {
        guard let before = snapshot?.document, let after = preview else { return 0 }
        return Self.changeKeys(before: before, after: after).count
            + Self.topLevelChangeKeys(before: before, after: after).count
            + DeviceCacheOptions.changes(from: before, to: after).count
    }

    /// Top-level keys (everything except CacheExtra) whose value
    /// differs between two documents (checklist 234). Kept apart
    /// from `changeKeys`, which stays CacheExtra-only for the
    /// existing diff consumers.
    private static func topLevelChangeKeys(before: GestaltDocument, after: GestaltDocument) -> [String] {
        // "CacheData" is a top-level key, but its changes are
        // already counted per flag by DeviceCacheOptions.changes
        // in changeCount; counting the whole blob again here
        // would double-count every staged CacheData flag.
        let keys = Set(before.topLevelKeys).union(after.topLevelKeys)
            .subtracting(["CacheData"])
        return keys.filter { key in
            switch (before.topLevelValue(for: key), after.topLevelValue(for: key)) {
            case (nil, nil): return false
            case (nil, _), (_, nil): return true
            case (let a?, let b?): return !GestaltDocument.valuesEqual(a, b)
            }
        }.sorted()
    }

    /// CacheExtra keys whose value differs between two documents.
    private static func changeKeys(before: GestaltDocument, after: GestaltDocument) -> [String] {
        let beforeExtra = before.extra
        let afterExtra = after.extra
        return Set(beforeExtra.keys).union(afterExtra.keys).filter { key in
            switch (beforeExtra[key], afterExtra[key]) {
            case (nil, nil): return false
            case (nil, _), (_, nil): return true
            case (let a?, let b?): return !GestaltDocument.valuesEqual(a, b)
            }
        }.sorted()
    }
    var hasDocument: Bool { snapshot != nil }
    var sourceIsDevice: Bool { snapshot?.source == .device }
    var canWriteCurrentDocument: Bool {
        // The live-route half of the verdict is the settled
        // cache (`liveAccessVerdict`, the same value the
        // diagnostics signals read), never a fresh synchronous
        // acquisition: this property is evaluated on view
        // paths, where the full acquisition froze the page.
        !sourceIsDevice || (snapshot?.writeRequiresReview == false
            && (inspectMobileGestaltAccess().canWrite || liveAccessVerdict == true))
    }
    var artworkEditingError: GestaltFailure? {
        guard let working, !working.canEditArtwork else { return nil }
        return GestaltFailure("The artwork field is not a dictionary. Edit it in MG Control before using these presets.")
    }
    var displayedName: String {
        working?.artwork["ArtworkDeviceProductDescription"] as? String ?? working?.extra["Z/dqyWS6OZTRy10UcmUAhw"] as? String ?? UIDevice.current.model
    }
    var preview: GestaltDocument? {
        guard var doc = working, let snapshot else { return nil }
        for capability in Capability.all {
            capability.apply(choices[capability.id] ?? .keep, to: &doc, restoringFrom: snapshot)
        }
        if subtype != 0, doc.setArtwork(NSNumber(value: subtype), for: "ArtworkDeviceSubType") {
            doc.set(NSNumber(value: true), for: "YlEtTtHlNesRBMal1CqRaA")
        }
        if changesName, doc.setArtwork(modelName.trimmingCharacters(in: .whitespacesAndNewlines), for: "ArtworkDeviceProductDescription") {
            doc.set(modelName.trimmingCharacters(in: .whitespacesAndNewlines), for: "Z/dqyWS6OZTRy10UcmUAhw")
            doc.set(modelName.trimmingCharacters(in: .whitespacesAndNewlines), for: "bbtR9jQx50Fv5Af/affNtA")
        }
        doc.applyRegion(salesRegion: RegionPreset.all.first { $0.id == regionID },
                        regionCode: RegionPreset.all.first { $0.id == regionCodeID },
                        skipCreatingRegionInfoOnModernOS: chinaUnlockRegionMode == .fullUS)
        doc.applyModel(ModelPreset.all.first { $0.id == modelID })
        return doc
    }

    private func log(_ text: String) {
        let time = Date.now.formatted(date: .omitted, time: .standard)
        sessionLog.append("[\(time)] \(text)")
    }

    /// Public session-log append for surfaces that produce
    /// first-class log events of their own (the access probe
    /// page, route-state transitions). Same store, same cap.
    func appendSessionLog(_ text: String) {
        log(text)
    }

    /// Writes any route transitions recorded since the last
    /// drain into the session log (P-01: route changes are
    /// first-class log events, not inferable side effects).
    func drainAccessRouteTransitions() {
        for line in AccessRouteState.shared.drainPendingLogLines() {
            log(line)
        }
    }
    /// Records one structured operation event. Observation only:
    /// the recorder never changes the operation, and recording is
    /// fire-and-forget — a slow record cannot affect the manager.
    /// Callers invoke this only after an operation's outcome is
    /// known, and never from inside the write path (`apply()` /
    /// `stage*` / `restore*` / `DevicePlistWriter`).
    private func recordOperationEvent(_ kind: OperationEventKind, detail: String) {
        let event = OperationEvent(kind: kind, detail: detail)
        Task { await operationEvents.record(event) }
    }
    private func failed(_ error: Error) {
        message = error.localizedDescription
        log(error.localizedDescription)
        if let failure = error as? GestaltFailure {
            // Stage-tagged diagnostic record (DiagnosticDiscipline):
            // tokens and codes only, never the rendered message.
            log(failure.diagnostic(stage: .operation).logLine)
        }
    }
    private func accept(_ loaded: DocumentSnapshot, restoringStagedState: Bool = false) {
        // Real load paths pass `restoringStagedState`: persistence
        // is suppressed while this reset runs, then any recorded
        // staged state for this exact baseline is restored (see
        // the staged-state persistence section). Other callers
        // (apply, clear, tests) keep the plain reset.
        isRestoringStagedState = restoringStagedState
        defer { isRestoringStagedState = false }
        restoredStagedChanges = false
        snapshot = loaded; working = loaded.document
        // First-record factory baseline for feature slots
        // (58000062): only a real device read may seed it — an
        // imported file must never pose as factory state.
        if loaded.source == .device {
            SlotBaseline.recordIfNeeded(document: loaded.document)
        }
        choices = [:]; regionID = "keep"; regionCodeID = "keep"; modelID = "keep"; changesName = false; subtype = 0
        userConfirmedUnverifiedAICombination = false
        cacheOptionChoice = .keep
        wapiChoice = .keep
        modelName = loaded.document.artwork["ArtworkDeviceProductDescription"] as? String ?? ""
        if restoringStagedState { restoreStagedStateIfRecorded(into: loaded) }
    }
    func clearStaged() {
        if let snapshot { accept(snapshot) }
    }

    /// Test-only entry point: loads a fixture snapshot so staging and
    /// preview logic can be verified without a device or signing.
    /// Production code never calls this; it only resets staged state
    /// through the same `accept` path as a real read.
    func loadSnapshotForTests(_ snapshot: DocumentSnapshot) { accept(snapshot) }

    /// Test-only variant that replays the real launch sequence —
    /// load the baseline, then restore any staged-state record
    /// bound to it — so the relaunch round trip is verifiable
    /// without a device.
    func loadSnapshotRestoringStagedStateForTests(_ snapshot: DocumentSnapshot) {
        accept(snapshot, restoringStagedState: true)
    }

    // MARK: - China Unlock

    /// True when the loaded document belongs to hardware that
    /// natively supports Apple Intelligence (exact-match product-type
    /// list in `DeviceAIEligibility`). The document's product type is
    /// the source here — it is the device the file belongs to — and
    /// on a live read it agrees with the profiler's live product
    /// type. Unknown or absent product type reads as non-native, so
    /// the full 10-item proposal is built (2 eSIM + region code + 7 AI).
    /// This is a deliberate availability default, not a fail-closed
    /// gate: unlisted hardware (including future models not yet in the
    /// list) stays unlockable — see the #178 decision (2026-11-15).
    /// The fail-closed gate for model-dependent writes is
    /// `deviceModelDecision`, which already refuses SiriMode on
    /// unknown models.
    var isNativeAppleIntelligence: Bool {
        guard let productType = (working ?? snapshot?.document)?.extra[GestaltKeys.productType] as? String else {
            return false
        }
        return DeviceAIEligibility.isNativeAppleIntelligence(productType: productType)
    }

    /// The fail-closed model decision for this document (see
    /// `DeviceModelSupport`): known only with a verified mapping
    /// entry — an exact product-type entry, or a recorded original
    /// regulatory model that is itself a verified entry. Unknown
    /// product type or regulatory model reads as unknown with a
    /// reason; there is no family or prefix inference.
    private var deviceModelDecision: DeviceModelDecision {
        guard let document = working ?? snapshot?.document else {
            return .unknown(reason: L("No US regulatory model known for this device — region code only."))
        }
        let productType = document.extra[GestaltKeys.productType] as? String ?? ""
        let originalRegModel = snapshot?.originalValue(for: GestaltKeys.modelNumber) as? String
            ?? document.extra[GestaltKeys.modelNumber] as? String
        return DeviceModelSupport.decision(for: productType, originalRegModel: originalRegModel)
    }

    /// The verified US regulatory model preset for this device, or
    /// `nil` when the device has no verified mapping entry. Full US
    /// staging sets `modelID` to this preset, so the preview writes
    /// the mapped US model number through the same `applyModel`
    /// path as the manual model picker; with no entry it stages no
    /// model number at all — never a guessed one.
    var chinaUnlockUSModelPreset: ModelPreset? {
        guard let document = working ?? snapshot?.document else { return nil }
        let productType = document.extra[GestaltKeys.productType] as? String ?? ""
        let originalRegModel = snapshot?.originalValue(for: GestaltKeys.modelNumber) as? String
            ?? document.extra[GestaltKeys.modelNumber] as? String
        guard let mapped = USRegulatoryModelMapping.usRegulatoryModel(originalRegModel: originalRegModel,
                                                                       productType: productType) else { return nil }
        return ModelPreset.all.first { $0.id == mapped }
    }

    /// True while the full China Unlock is staged (not yet applied):
    /// eSIM flags enabled, a region code staged (US by default;
    /// the checklist's chosen preset otherwise) and all seven AI
    /// presets enabled — or, on hardware that natively supports
    /// Apple Intelligence, eSIM and region only, with the seven
    /// AI presets skipped by nativeness instead of staged (see
    /// `stageChinaUnlock`).
    var isChinaUnlockStaged: Bool {
        guard hasDocument else { return false }
        return cacheOptionChoice == .enable
            && regionCodeID != "keep"
            && (isNativeAppleIntelligence
                || ChinaUnlock.aiCapabilityIDs.allSatisfy { (choices[$0] ?? .keep) == .enable })
    }

    /// The unlock subset currently staged, derived from the staged
    /// choices themselves — never stored, so it cannot drift from
    /// what will actually be written. The beginner checklist stages
    /// subsets, so the card keys its review/restore state off this
    /// rather than the all-or-nothing `isChinaUnlockStaged`.
    var stagedChinaUnlockSelection: ChinaUnlockSelection {
        ChinaUnlockSelection(
            includeESIM: cacheOptionChoice == .enable,
            includeRegionCode: regionCodeID != "keep",
            aiCapabilityIDs: Set(ChinaUnlock.aiCapabilityIDs.filter {
                (choices[$0] ?? .keep) == .enable
            }),
            regionCodeID: regionCodeID == "keep" ? ChinaUnlock.regionCodeID : regionCodeID)
    }

    /// Region code shown by the staged preview (`LL` once unlocked).
    var previewRegionCode: String? { preview?.extra[GestaltKeys.regionCode] as? String }

    var previewESIMFlags: CachedOptionFlags? {
        guard let preview else { return nil }
        return try? DeviceCacheOptions.flags(in: preview)
    }

    var isESIMUnlockedInPreview: Bool { previewESIMFlags == .enabled }

    var chinaUnlockEnabledAICapabilityIDs: Set<String> {
        guard let fields = preview?.extra else { return [] }
        // An AI capability reads as enabled when every one of its keys
        // holds the capability's own staged value — boolean true for
        // most, but SiriMode=2 for siriAIMode. Comparing against a
        // hardcoded 1 would never count siriAIMode as enabled.
        return Set(ChinaUnlock.aiCapabilities.filter { capability in
            capability.keys.allSatisfy { key in
                guard let field = fields[key] else { return false }
                return GestaltDocument.valuesEqual(field, capability.values[key] ?? capability.enabled)
            }
        }.map(\.id))
    }

    var chinaUnlockAIEnabledCount: Int { chinaUnlockEnabledAICapabilityIDs.count }

    /// True when the preview already shows the full unlock, whether it was
    /// just staged or applied in an earlier session: eSIM enabled, region
    /// code LL and all seven AI presets enabled — or, on hardware that
    /// natively supports Apple Intelligence, eSIM enabled and region
    /// code LL with the seven AI presets skipped by nativeness. The
    /// sales-region suffix and the regulatory model number are not
    /// required here: this reports the unlock's core state, which is
    /// the same in either region mode (Full US stages them on top).
    var isChinaUnlockedInPreview: Bool {
        isESIMUnlockedInPreview && previewRegionCode == "LL"
            && (isNativeAppleIntelligence
                || chinaUnlockAIEnabledCount == ChinaUnlock.aiCapabilityIDs.count)
    }

    /// True while the AI-only preset is staged: all seven AI presets
    /// enabled. This is the AI part of the one-tap unlock, staged on its
    /// own; eSIM and region are untouched. It is not blocked by the eSIM
    /// cache layout, because the seven AI keys are CacheExtra values and do
    /// not need the layout to resolve.
    var isChinaAIOnlyStaged: Bool {
        guard hasDocument else { return false }
        return ChinaUnlock.aiCapabilityIDs.allSatisfy { (choices[$0] ?? .keep) == .enable }
    }

    /// True when the preview already shows all seven AI presets enabled,
    /// whether staged now or applied in an earlier session.
    var isChinaAIOnlyApplied: Bool {
        chinaUnlockAIEnabledCount == ChinaUnlock.aiCapabilityIDs.count
    }

    /// True while the standalone Siri AI Mode preset is staged:
    /// only the SiriMode key. Unlike the AI-only preset this one is
    /// allowed on native hardware (an explicit single-item opt-in),
    /// so nativeness never clears it; the unknown-model refusal
    /// lives in `stageChinaSiriAIMode`, not here.
    var isChinaSiriAIModeStaged: Bool {
        guard hasDocument else { return false }
        return (choices[ChinaUnlock.siriAIModeID] ?? .keep) == .enable
    }

    /// True when the preview already shows SiriMode set to 2,
    /// whether staged now or applied in an earlier session. This
    /// checks the SiriMode key directly for the value 2: the shared
    /// AI-enabled count only recognizes a value of 1, so it can
    /// never report SiriMode as enabled.
    var isChinaSiriAIModeApplied: Bool {
        guard let fields = preview?.extra else { return false }
        return (fields[GestaltKeys.siriMode] as? NSNumber)?.intValue == 2
    }

    /// True while the eSIM+region preset is staged: eSIM flags enabled
    /// and a region code staged (the stored choice, US by default).
    /// This is the eSIM+region part of the one-tap unlock, staged on
    /// its own; the seven AI presets are untouched.
    var isChinaESIMRegionStaged: Bool {
        guard hasDocument else { return false }
        return cacheOptionChoice == .enable && regionCodeID != "keep"
    }

    /// True when the preview already shows eSIM enabled and region code
    /// LL, whether staged now or applied in an earlier session.
    var isChinaESIMRegionApplied: Bool {
        isESIMUnlockedInPreview && previewRegionCode == "LL"
    }

    /// Read-only "Modified Values" report: fields in the live-read
    /// document whose current value differs from the recorded original.
    /// Computed on demand from the snapshot; never stages or writes
    /// anything.
    ///
    /// Memoized on the snapshot (PERF-AUDIT P1-1): the report is a
    /// pure function of the snapshot, but the home page used to
    /// recompute it — full originals traversal plus CacheData slot
    /// parsing — on every body pass, and the shared manager
    /// republishes constantly. The cache is dropped by the
    /// snapshot's `didSet`, which fires on assignment and on
    /// in-place mutation alike.
    private var modifiedReportCache: ModifiedValuesReport?
    var modifiedValuesReport: ModifiedValuesReport {
        if let modifiedReportCache { return modifiedReportCache }
        let report = ModifiedValues.report(for: snapshot)
        modifiedReportCache = report
        return report
    }

    // MARK: - AI readiness checkup (item 4)

    /// Live on-device probe answers (MGCopyAnswer). `nil` means the probe
    /// could not answer (simulator, or the key is unreadable) — the
    /// checkup renders "live: unknown", never a faked value.
    @Published var liveRegionCode: String?
    @Published var liveRegModel: String?
    @Published var liveAIEnabled: Bool?

    // Home and a pushed diagnostic page can request the same public
    // facts in the same frame. Keep only one outstanding read. Publish
    // once, without invalidating the view tree for equal values.
    private var liveFactsJob: Task<Void, Never>?

    func refreshLiveProbe() async {
        if let liveFactsJob { await liveFactsJob.value; return }
        let job = Task { @MainActor [weak self] in
            guard let self else { return }
            let (region, regModel, aiEnabled) = await self.performance.measure(label: "live-probe") {
                await Task.detached(priority: .userInitiated) {
                    let region = LiveGestaltProbe.queryString(GestaltKeys.regionCode)
                    let regModel = LiveGestaltProbe.queryString(GestaltKeys.modelNumber)
                    let aiEnabled = Capability.all.first { $0.id == "ai" }.flatMap { capability in
                        capability.keys.first.flatMap { LiveGestaltProbe.queryBool($0) }
                    }
                    return (region, regModel, aiEnabled)
                }.value
            }
            if self.liveRegionCode != region { self.liveRegionCode = region }
            if self.liveRegModel != regModel { self.liveRegModel = regModel }
            if self.liveAIEnabled != aiEnabled { self.liveAIEnabled = aiEnabled }
        }
        liveFactsJob = job
        await job.value
        liveFactsJob = nil
    }

    // MARK: - MG monitor (Stage 4)

    /// Monitor rows for every database key (three sources side by
    /// side), or empty before the first refresh. The monitor never
    /// shows an empty list as a result: on a sentinel-blocked build
    /// the rows carry `.readFailed` and the view shows the banner.
    @Published private(set) var monitorRows: [MGMonitorRow] = []
    /// When the live values in `monitorRows` were read.
    @Published private(set) var monitorReadAt: Date?
    /// The version sentinel for the current iOS build. Unknown until
    /// the first refresh classifies the build — never assumed
    /// supported before classification.
    @Published private(set) var monitorSentinel: VersionSentinelState = .unknownBuild(build: "")

    /// Refreshes the monitor rows. Read-only; safe to call from the
    /// monitor view's `onAppear` or its refresh button. The 77 live
    /// MGCopyAnswer queries run off the main thread and the rows are
    /// published back on the main actor. The monitor refreshes on
    /// demand only — no timer polls the device.
    ///
    /// Sources: original values come from the first-read snapshot,
    /// staged values from the working document (or the snapshot when
    /// there is no working document — no staged changes exist then),
    /// live values from MGCopyAnswer. The slot probe resolves the
    /// layout from the snapshot document and reads the slot byte from
    /// the snapshot and the working document; the live column for a
    /// slot key is the MGCopyAnswer answer. A plaintext key (the
    /// parallax key) answers under its readable name, so the live
    /// query retries with it when the obfuscated key returns nothing.
    func refreshMonitor() async {
        let identity = SystemDeviceIdentitySource()
        let productType = preview?.extra[GestaltKeys.productType] as? String ?? identity.productType
        let iosVersion = identity.osVersion ?? ""
        let sentinel = VersionSentinel.state(forBuild: identity.osBuild)
        let livePairs = await performance.measure(label: "monitor-refresh") {
            await Task.detached(priority: .userInitiated) {
                MGDatabase.all.map { record -> (String, MGValue?) in
                    let value = LiveGestaltProbe.query(record.obfuscatedName)
                        ?? (record.readableName != record.obfuscatedName
                            ? LiveGestaltProbe.query(record.readableName) : nil)
                    return (record.obfuscatedName, value.flatMap(MGValue.fromPlistValue))
                }
            }.value
        }
        let liveByKey = Dictionary(
            livePairs.compactMap { pair in pair.1.map { (pair.0, $0) } },
            uniquingKeysWith: { first, _ in first })
        let liveAt = Date()
        let snapshotDoc = snapshot?.document
        let stagedDoc = working ?? snapshotDoc
        let layout = snapshotDoc.flatMap {
            try? LayoutResolver.resolve(cacheUUID: $0.cacheUUID, cacheData: $0.cacheData)
        }
        monitorSentinel = sentinel
        monitorReadAt = liveAt
        monitorRows = MGMonitor.rows(for: MGDatabase.all.map { record in
            MGMonitorInput(
                record: record,
                original: value(of: record, in: snapshotDoc),
                staged: value(of: record, in: stagedDoc),
                live: liveByKey[record.obfuscatedName],
                liveReadAt: liveAt,
                slot: slotProbe(for: record, snapshotDoc: snapshotDoc, stagedDoc: stagedDoc,
                                layout: layout, liveByKey: liveByKey),
                productType: productType,
                iosVersion: iosVersion,
                sentinel: sentinel)
        }, now: liveAt)
    }

    /// The unified diagnostics input for the Diagnostics Centre
    /// (Stage 6, ADR-2-09): every value the engine needs, as plain
    /// snapshots — no live objects cross into the engine. Async only
    /// because the session operation events live in an actor.
    ///
    /// The fingerprint comparison, the backup verifications and the
    /// restart-pending set come from the home cache (the only place
    /// that loads the stored fingerprint, verifies backups and
    /// tracks applied changes); pass `nil`/empty when the cache is
    /// not available and the report says so honestly.
    func diagnosticsInput(
        fingerprintComparison: FingerprintComparison? = nil,
        backupVerifications: [BackupVerification] = [],
        pendingRestartFeatureIDs: Set<String> = []
    ) async -> DiagnosticsInput {
        let document = working ?? snapshot?.document
        let snapshotValues = valuesByKey(in: snapshot?.document)
        let workingValues = valuesByKey(in: document)
        let regionRecord = MGDatabase.all.first { $0.obfuscatedName == GestaltKeys.regionCode }
        let regionCode: String? = {
            guard let value = regionRecord.flatMap({ value(of: $0, in: document) }) else { return nil }
            if case .string(let code) = value { return code }
            return nil
        }()
        let device = DiagnosticsDevice(
            productType: document?.extra[GestaltKeys.productType] as? String,
            osBuild: SystemDeviceIdentitySource().osBuild,
            regionCode: regionCode,
            isNativeAppleIntelligence: isNativeAppleIntelligence)
        // Only the read-state case is diagnosed; the timestamp is
        // never displayed. The fallback is the monitor's live-read
        // time, then the live clock.
        let readAt = lastReadAt ?? monitorReadAt ?? Date()
        let mgReadState: MGReadState = snapshot == nil
            ? .notReadYet
            : .live(values: snapshotValues, readAt: readAt)
        return DiagnosticsInput(
            device: device,
            mgReadState: mgReadState,
            snapshotValues: snapshotValues,
            workingValues: workingValues,
            backups: backups,
            backupVerifications: backupVerifications,
            monitorRows: monitorRows,
            restoreReports: lastRestoreReport.map { [$0] } ?? [],
            events: await operationEvents.recordedEvents(),
            fingerprintComparison: fingerprintComparison,
            pendingRestartFeatureIDs: pendingRestartFeatureIDs,
            liveAccessAvailable: liveAccessVerdict)
    }

    /// The unified diagnostics report for the Diagnostics Centre:
    /// the input from `diagnosticsInput`, run through the pure
    /// engine. Views call this — never the engine directly.
    func diagnosticsReport(
        fingerprintComparison: FingerprintComparison? = nil,
        backupVerifications: [BackupVerification] = [],
        pendingRestartFeatureIDs: Set<String> = []
    ) async -> DiagnosticsReport {
        DiagnosticsEngine.report(await diagnosticsInput(
            fingerprintComparison: fingerprintComparison,
            backupVerifications: backupVerifications,
            pendingRestartFeatureIDs: pendingRestartFeatureIDs))
    }

    /// Values by MG key from a document's CacheExtra, for the
    /// diagnostics input. Keys absent from the document are absent
    /// from the map — never a placeholder value.
    private func valuesByKey(in document: GestaltDocument?) -> [String: MGValue] {
        Dictionary(
            MGDatabase.all.compactMap { record in
                value(of: record, in: document).map { (record.obfuscatedName, $0) }
            },
            uniquingKeysWith: { first, _ in first })
    }

    /// The value of a record in a document. A plaintext key is
    /// staged under its readable name, so the lookup retries with it
    /// when the obfuscated key is absent.
    private func value(of record: MGKeyRecord, in document: GestaltDocument?) -> MGValue? {
        guard let document else { return nil }
        let raw = document.extra[record.obfuscatedName]
            ?? (record.readableName != record.obfuscatedName
                ? document.extra[record.readableName] : nil)
        return raw.flatMap(MGValue.fromPlistValue)
    }

    /// The slot probe for a record: the layout-resolved slot number
    /// and the slot byte at each source. `nil` when the layout did
    /// not resolve, or the key has no slot on this layout — unknown,
    /// never a guessed slot.
    private func slotProbe(for record: MGKeyRecord, snapshotDoc: GestaltDocument?,
                           stagedDoc: GestaltDocument?, layout: MobileGestaltCacheLayout?,
                           liveByKey: [String: MGValue]) -> MGSlotProbe? {
        guard let layout, let slotNumber = layout.slotIndex(forKey: record.obfuscatedName) else { return nil }
        let liveAnswer: Bool? = {
            guard case .bool(let value) = liveByKey[record.obfuscatedName] else { return nil }
            return value
        }()
        func slotByte(in document: GestaltDocument?) -> Bool? {
            guard let document else { return nil }
            switch record.obfuscatedName {
            case DeviceCacheOptions.audioIntelligenceKey, DeviceCacheOptions.personalTranslatorKey:
                return DeviceCacheOptions.advAISlotValue(record.obfuscatedName, in: document, using: layout)
            case DeviceCacheOptions.greenTeaKey:
                return (try? DeviceCacheOptions.flags(in: document, using: layout))?.greenTea
            case DeviceCacheOptions.notGreenTeaKey:
                return (try? DeviceCacheOptions.flags(in: document, using: layout))?.notGreenTea
            case DeviceCacheOptions.wapiKey:
                return try? DeviceCacheOptions.wapi(in: document, using: layout)
            default:
                return nil
            }
        }
        return MGSlotProbe(slotNumber: slotNumber,
                           originalByte: slotByte(in: snapshotDoc),
                           stagedByte: slotByte(in: stagedDoc),
                           liveAnswer: liveAnswer,
                           nativeBaseline: record.slot?.nativeBaseline)
    }

    /// Slot and key conflicts on native-AI hardware, computed from the staged
    /// preview. The Personal Translator case is split per layer: a CacheData
    /// slot reading 0 against its native baseline of 1, and a CacheExtra key
    /// explicitly 0, are separate conflicts. The Audio Intelligence case
    /// stays slot-only (see the #178 note in AIReadinessCheckup.swift): the
    /// unlock sets CacheExtra `audioIntelligence` = 1 by definition, and
    /// whether that key alone harms native-AI iPhones is unverified. An
    /// unresolvable slot means "unknown", never a conflict.
    var aiConflicts: [AIConflict] {
        guard let preview,
              let productType = preview.extra[GestaltKeys.productType] as? String,
              DeviceAIEligibility.isNativeAppleIntelligence(productType: productType),
              let layout = try? LayoutResolver.resolve(cacheUUID: preview.cacheUUID, cacheData: preview.cacheData) else { return [] }
        var conflicts: [AIConflict] = []
        let ptBaseline = DeviceAIEligibility.nativeAdvAISlotValue(
            key: DeviceCacheOptions.personalTranslatorKey, productType: productType)
        if ptBaseline == true {
            let slotValue = DeviceCacheOptions.advAISlotValue(
                DeviceCacheOptions.personalTranslatorKey, in: preview, using: layout)
            if slotValue == false {
                conflicts.append(.personalTranslatorSlotDisabled(
                    slot: layout.slotIndex(forKey: DeviceCacheOptions.personalTranslatorKey)))
            }
            if (preview.extra[DeviceCacheOptions.personalTranslatorKey] as? NSNumber)?.intValue == 0 {
                conflicts.append(.personalTranslatorKeyDisabled)
            }
        }
        let audioBaseline = DeviceAIEligibility.nativeAdvAISlotValue(
            key: DeviceCacheOptions.audioIntelligenceKey, productType: productType)
        if audioBaseline == false,
           DeviceCacheOptions.advAISlotValue(
               DeviceCacheOptions.audioIntelligenceKey, in: preview, using: layout) == true {
            conflicts.append(.audioIntelligenceEnabled(
                slot: layout.slotIndex(forKey: DeviceCacheOptions.audioIntelligenceKey)))
        }
        return conflicts
    }

    /// The staging-guard decision for a document, or `nil` when the guard
    /// has no input. `nil` has two distinct causes, and callers must not
    /// treat them as a block: the layout did not resolve at all (the
    /// eSIM layout gate is the fail-closed enforcement for that case), or
    /// the layout carries no resolved AdvAI slot index at all — the
    /// offline profile and the simulator, where the slots are
    /// unobservable rather than conflicting. The pure guard
    /// (`AIStagingGuard.decide`) still fails closed on an unresolvable
    /// slot when a caller can establish the slot should have resolved;
    /// the manager cannot establish that (a real device scan can
    /// legitimately find no AdvAI descriptors), so it reports no decision
    /// instead of blocking the unlock on unobservable slots. `nil` is
    /// therefore "no guard input", never "safe" and never "blocked".
    /// `proposedUnlock` evaluates the China Unlock proposal (both guarded
    /// CacheExtra keys staged as 1) instead of the document's current
    /// staged values — what Fix is about to stage, rather than what is
    /// already staged.
    static func stagingDecision(for document: GestaltDocument,
                                layout: MobileGestaltCacheLayout,
                                liveAIEnabled: Bool?,
                                userConfirmedUnverifiedCombination: Bool,
                                proposedUnlock: Bool) -> AIStagingDecision? {
        let audioIndex = layout.slotIndex(forKey: DeviceCacheOptions.audioIntelligenceKey)
        let translatorIndex = layout.slotIndex(forKey: DeviceCacheOptions.personalTranslatorKey)
        guard audioIndex != nil || translatorIndex != nil else { return nil }
        let productType = document.extra[GestaltKeys.productType] as? String ?? ""
        var request = AIStagingRequest(productType: productType)
        if proposedUnlock {
            request.audioIntelligenceExtra = true
            request.personalTranslatorExtra = true
        } else {
            request.audioIntelligenceExtra = (document.extra[DeviceCacheOptions.audioIntelligenceKey] as? NSNumber)?.boolValue
            request.personalTranslatorExtra = (document.extra[DeviceCacheOptions.personalTranslatorKey] as? NSNumber)?.boolValue
        }
        request.audioIntelligenceSlot = DeviceCacheOptions.advAISlotValue(
            DeviceCacheOptions.audioIntelligenceKey, in: document, using: layout)
        request.personalTranslatorSlot = DeviceCacheOptions.advAISlotValue(
            DeviceCacheOptions.personalTranslatorKey, in: document, using: layout)
        request.audioIntelligenceSlotIndex = audioIndex
        request.personalTranslatorSlotIndex = translatorIndex
        request.liveAIEnabled = liveAIEnabled
        request.siriHubLive = LiveGestaltProbe.queryBool(SiriHubGuard.siriHubKey)
        request.userConfirmedUnverifiedCombination = userConfirmedUnverifiedCombination
        return AIStagingGuard.decide(request)
    }

    /// The guard decision for the combination currently staged in the
    /// preview, or `nil` when the slots are unobservable (see
    /// `stagingDecision(for:layout:...)`). The checkup surfaces a
    /// `.block`/`.warn` decision in its eSIM/conflict factor with the
    /// decision's specific reason.
    var aiStagingDecision: AIStagingDecision? {
        guard let preview,
              let layout = try? LayoutResolver.resolve(cacheUUID: preview.cacheUUID, cacheData: preview.cacheData) else { return nil }
        return Self.stagingDecision(for: preview, layout: layout, liveAIEnabled: liveAIEnabled,
                                    userConfirmedUnverifiedCombination: userConfirmedUnverifiedAICombination,
                                    proposedUnlock: false)
    }

    /// The guard decision for the China Unlock proposal (all seven AI keys
    /// staged as 1), evaluated on the current preview, or `nil` when the
    /// slots are unobservable. Fix evaluates this before staging: it
    /// answers whether the combination Fix is about to stage is blocked,
    /// warned, or allowed.
    var proposedUnlockStagingDecision: AIStagingDecision? {
        guard let preview,
              let layout = try? LayoutResolver.resolve(cacheUUID: preview.cacheUUID, cacheData: preview.cacheData) else { return nil }
        return Self.stagingDecision(for: preview, layout: layout, liveAIEnabled: liveAIEnabled,
                                    userConfirmedUnverifiedCombination: userConfirmedUnverifiedAICombination,
                                    proposedUnlock: true)
    }

    /// The 4-factor readiness checkup for the staged preview, or `nil`
    /// when no document is loaded.
    var aiReadinessCheckup: AIReadinessCheckup? {
        guard let preview, let snapshot else { return nil }
        let productType = preview.extra[GestaltKeys.productType] as? String
            ?? snapshot.document.extra[GestaltKeys.productType] as? String ?? ""
        return AIReadinessCheckup.evaluate(
            regionCode: preview.extra[GestaltKeys.regionCode] as? String,
            regModel: preview.extra[GestaltKeys.modelNumber] as? String,
            esimEnabled: isESIMUnlockedInPreview,
            conflicts: aiConflicts,
            aiEnabledCount: chinaUnlockAIEnabledCount,
            aiTotal: ChinaUnlock.aiCapabilities.count,
            productType: productType,
            liveRegionCode: liveRegionCode,
            liveRegModel: liveRegModel,
            liveAIEnabled: liveAIEnabled,
            stagingDecision: aiStagingDecision)
    }

    /// Stages slot-only repairs for the detected AI conflicts: each slot
    /// is set to its native baseline through the normal staging path, so
    /// the repair still goes through review + backup + readback. A
    /// CacheExtra key that was explicitly disabled is restored to its
    /// recorded original. Returns true when anything was staged.
    @discardableResult
    func repairAIConflicts() -> Bool {
        guard !isBusy, var document = working, let snapshot,
              let productType = document.extra[GestaltKeys.productType] as? String else { return false }
        var staged = false
        for conflict in aiConflicts {
            switch conflict {
            case .personalTranslatorSlotDisabled:
                if let baseline = DeviceAIEligibility.nativeAdvAISlotValue(
                       key: DeviceCacheOptions.personalTranslatorKey, productType: productType),
                   let current = DeviceCacheOptions.advAISlotValue(
                       DeviceCacheOptions.personalTranslatorKey, in: document),
                   current != baseline {
                    do {
                        try document.setAdvAISlot(DeviceCacheOptions.personalTranslatorKey, value: baseline)
                        staged = true
                    } catch { /* Layout changed under us; leave it unstaged. */ }
                }
            case .personalTranslatorKeyDisabled:
                if (document.extra[DeviceCacheOptions.personalTranslatorKey] as? NSNumber)?.intValue == 0 {
                    document.set(snapshot.originalValue(for: DeviceCacheOptions.personalTranslatorKey),
                                 for: DeviceCacheOptions.personalTranslatorKey)
                    staged = true
                }
            case .audioIntelligenceEnabled:
                if let baseline = DeviceAIEligibility.nativeAdvAISlotValue(
                       key: DeviceCacheOptions.audioIntelligenceKey, productType: productType),
                   let current = DeviceCacheOptions.advAISlotValue(
                       DeviceCacheOptions.audioIntelligenceKey, in: document),
                   current != baseline {
                    do {
                        try document.setAdvAISlot(DeviceCacheOptions.audioIntelligenceKey, value: baseline)
                        staged = true
                    } catch { /* Layout changed under us; leave it unstaged. */ }
                }
            }
        }
        if staged { working = document }
        return staged
    }

    /// Repairs the AI baseline in the staged working document, so a
    /// one-tap unlock (or AI-only staging) leaves a complete and
    /// consistent AI baseline instead of a partial one. Called at the
    /// end of `stageChinaUnlock` and `stageChinaAIOnly` (staging only
    /// — the repair still goes through review + backup + readback
    /// like every other change).
    ///
    /// - CacheData slots: each AdvAI slot is set to its native
    ///   baseline (Personal Translator #266 = 1, Audio Intelligence
    ///   #178 = 0) when a baseline is known for this hardware
    ///   (`DeviceAIEligibility.nativeAdvAISlotValue`, native hardware
    ///   only) and the slot resolves and disagrees. Correct values are
    ///   left untouched; unresolvable slots are left alone (unknown,
    ///   never guessed). This matches Erosion-CN's one-click fix as of
    ///   main `1d5608dd` (v1.0.3, `applyAppleIntelligenceOneClickFix`,
    ///   `GestaltStore.swift:903`): it repairs #178/#266 back to their
    ///   native values and only forces the 3 main AI keys
    ///   (`appIntellAllKeys`) to 1 on non-native hardware — the two
    ///   slots are not in that step's key list. (Whether an older
    ///   Erosion-CN version forced all AI slots to 1 was not verified;
    ///   see Stage 1 U4.)
    /// - CacheExtra keys: when AI staging is active (the seven AI
    ///   choices are staged `.enable`), any AI key absent from the
    ///   working document is filled with its staged value. Present
    ///   values are left untouched. On native hardware the AI keys are
    ///   deliberately NOT filled: the #178 decision skips them there,
    ///   and the slots above are the only baseline repair that applies.
    /// Returns true when anything was staged.
    @discardableResult
    func fixAIBaseline() -> Bool {
        guard !isBusy, var document = working,
              let productType = document.extra[GestaltKeys.productType] as? String else { return false }
        var staged = false
        // CacheData slots to their native baselines (native only:
        // `nativeAdvAISlotValue` returns nil where no baseline is
        // known, so non-native hardware is left alone).
        for key in [DeviceCacheOptions.personalTranslatorKey, DeviceCacheOptions.audioIntelligenceKey] {
            guard let baseline = DeviceAIEligibility.nativeAdvAISlotValue(key: key, productType: productType),
                  let current = DeviceCacheOptions.advAISlotValue(key, in: document),
                  current != baseline else { continue }
            do {
                try document.setAdvAISlot(key, value: baseline)
                staged = true
            } catch {
                // Layout changed under us; leave it unstaged rather
                // than staging a slot we cannot verify.
            }
        }
        // CacheExtra keys: fill absent AI keys with their staged
        // values, only where AI staging is active.
        let aiStaged = ChinaUnlock.aiCapabilityIDs.allSatisfy { (choices[$0] ?? .keep) == .enable }
        if aiStaged {
            for capability in ChinaUnlock.aiCapabilities {
                for key in capability.keys where document.extra[key] == nil {
                    document.set(capability.values[key] ?? capability.enabled, for: key)
                    staged = true
                }
            }
        }
        if staged { working = document }
        return staged
    }

    /// One-tap fix for the AI readiness checkup: repairs any slot
    /// conflicts first, then evaluates the staging guard on the China
    /// Unlock proposal before staging it. A `.block` decision holds the
    /// staging — the reason is shown, while a repair staged above stays
    /// staged for review. A `.warn` decision proceeds: tapping Fix on
    /// the checkup card, after the reason was shown there, is the
    /// explicit confirmation, and it is recorded so the checkup stops
    /// reporting the warned combination as not ready. Never writes
    /// directly; the caller opens the existing review sheet (same as the
    /// unlock card's path).
    @discardableResult
    func fixAIReadiness() -> Bool {
        var didSomething = false
        if repairAIConflicts() { didSomething = true }
        // Re-evaluate on the (possibly repaired) preview: a slot repaired
        // to its native baseline no longer blocks staging.
        if let decision = proposedUnlockStagingDecision {
            if decision.requiresSlotRepair {
                message = decision.reason
                log(decision.reason)
                return didSomething
            }
            if decision.requiresExplicitConfirmation {
                userConfirmedUnverifiedAICombination = true
                didSomething = true
            }
        }
        if !isChinaUnlockedInPreview, stageChinaUnlock() { didSomething = true }
        return didSomething
    }

    /// The reason the cache layout cannot be resolved on this device, if
    /// any. `nil` means the runtime scan matched this document. This is
    /// the UI lock state for the eSIM/WAPI switches: when it is non-nil
    /// the switches stay locked and the reason is shown. Presentation
    /// only; the stage-time throw remains the enforcement point.
    var cacheLayoutError: String? {
        guard let working else { return L("Read MobileGestalt first.") }
        do {
            _ = try LayoutResolver.resolve(cacheUUID: working.cacheUUID, cacheData: working.cacheData)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// The reason the eSIM cache layout cannot be verified, if any.
    /// `nil` means the layout resolves and the eSIM flags can be read,
    /// so the full group may be staged. Read-only: it never writes.
    var chinaUnlockESIMLayoutError: String? {
        guard let working else { return L("Read MobileGestalt first.") }
        do {
            _ = try DeviceCacheOptions.flags(in: working)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Sets the stored China Unlock region mode from a card's
    /// selector: updates the published mode and persists it in one
    /// place, so both cards (and everything that consults the mode)
    /// always agree.
    func setChinaUnlockRegionMode(_ mode: ChinaUnlockRegionMode) {
        chinaUnlockRegionMode = mode
        ChinaUnlockRegionMode.stored = mode
    }

    /// Sets the Full US model-number switch: updates the published
    /// value and persists it in one place, like the region mode.
    func setChinaUnlockIncludesUSModel(_ includes: Bool) {
        chinaUnlockIncludesUSModel = includes
        ChinaUnlockUSModelSetting.stored = includes
    }

    /// Resets the sales-region suffixes and the regulatory model
    /// number in `document` to their recorded originals — decided
    /// by the snapshot diff (recorded original vs current value),
    /// NOT by the currently stored region mode.
    ///
    /// The mode-based version of this decision was a real trap
    /// (2026-12-26, the iMessage investigation): a user who staged
    /// under Full US, later switched the mode back to
    /// region-code-only, and then restored would silently keep the
    /// LL/A suffixes and the US model number — the restore looked
    /// complete while two identity-adjacent fields stayed changed.
    /// The diff cannot lie that way: a field is restored exactly
    /// when its current value differs from its recorded original,
    /// whichever mode is selected now.
    private func restoreSuffixAndModelBySnapshotDiff(into document: inout GestaltDocument, snapshot: DocumentSnapshot) {
        for key in [GestaltKeys.regionInfo, GestaltKeys.legacyRegionInfo, GestaltKeys.modelNumber] {
            let original = snapshot.originalValue(for: key)
            let current = document.extra[key]
            let differs: Bool
            switch (original, current) {
            case (nil, nil): differs = false
            case (let before?, let after?): differs = !GestaltDocument.valuesEqual(before, after)
            default: differs = true
            }
            if differs { document.set(original, for: key) }
        }
    }

    /// Stages the full China Unlock: eSIM cache flags, region code US and
    /// the seven Apple Intelligence presets — exactly the 10 items in
    /// region-code-only mode. On hardware that natively supports Apple Intelligence
    /// only the 3 non-AI items are staged (eSIM + region code) and the
    /// seven AI presets are skipped, never staged — staging them would
    /// only record type-change diffs (1 → true) for values that are
    /// already on. Nothing is written here; the user still reviews the
    /// changes and applies them, and a restart is required before they
    /// take effect. `siriOnDevice` and WAPI are never staged.
    ///
    /// In Full US mode (the stored, user-chosen region mode) staging
    /// additionally passes the US sales region, so the preview writes
    /// the LL/A sales suffix in the same batch; it also sets the model
    /// picker to this device's verified US regulatory model
    /// (`chinaUnlockUSModelPreset`) — but only when the separate
    /// model-number switch is on (default off since 2026-12-26) —
    /// so the preview writes that model number too. A device with no
    /// verified mapping entry stages no model number — never a
    /// guessed one. Region-code-only staging
    /// passes neither, exactly as the one-tap always behaved; it also
    /// withdraws any model selection, so the unlock's own contribution
    /// stays exactly the items above.
    ///
    /// This is an explicit user action, so it is deliberately not gated
    /// by the AI staging guard (see `AIStagingGuard`): it stages
    /// CacheExtra keys only and never writes a CacheData slot, so a
    /// pre-existing slot conflict is surfaced by the checkup with a
    /// repair path instead of disabling the unlock. The guard is enforced
    /// on the checkup card's Fix path (`fixAIReadiness`).
    ///
    /// If the eSIM cache layout cannot be verified, the whole group is
    /// stopped and the reason is shown (`message`); region code and AI
    /// are NOT staged as a fallback. They remain settable through their
    /// individual preset entries.
    @discardableResult
    func stageChinaUnlock() -> Bool {
        stageChinaUnlock(selection: .full)
    }

    /// Stages a chosen subset of the one-tap unlock (the beginner
    /// checklist's apply path). Semantics per part match the full
    /// one-tap exactly; an excluded part is simply not staged. The
    /// eSIM layout gate applies only when eSIM is included, so a
    /// region+AI selection still works on a device whose eSIM cache
    /// layout is unreadable.
    @discardableResult
    func stageChinaUnlock(selection: ChinaUnlockSelection) -> Bool {
        guard !isBusy else { return false }
        // Reset before setting (audit P2-4): this entry used to
        // only ever SET the selected parts, so staging a full
        // unlock and then a subset in the same session left the
        // deselected parts staged — the subset was not a subset.
        // Every part the selection does not name goes back to
        // .keep first; the branches below then set exactly what
        // the selection asks for.
        for id in ChinaUnlock.aiCapabilityIDs { choices[id] = .keep }
        if !selection.includeESIM, cacheOptionChoice != .keep {
            // eSIM was staged by an earlier call: withdraw it.
            // (Only when it was staged — the .keep re-stage reads
            // the snapshot's flags, and a selection without eSIM
            // must not be gated by the eSIM layout at all.)
            _ = stageCacheOption(.keep)
        }
        // The baseline repair (fixAIBaseline, called below) also
        // fills absent AI keys straight into the working document
        // while a fuller selection is staged; resetting choices
        // alone would leave those fills in the preview, still to
        // be written. Withdraw them for the capabilities the new
        // selection drops: a key returns to its snapshot original
        // when the working value is exactly the capability's
        // staged value (what the fill wrote) — a value set
        // differently by hand is not the fill and stays untouched.
        if let snapshot, var document = working {
            var withdrew = false
            for capability in ChinaUnlock.aiCapabilities
            where !selection.aiCapabilityIDs.contains(capability.id) {
                for key in capability.keys {
                    guard let current = document.extra[key] else { continue }
                    let stagedValue = capability.values[key] ?? capability.enabled
                    guard GestaltDocument.valuesEqual(current, stagedValue) else { continue }
                    if let original = snapshot.originalValue(for: key) {
                        if !GestaltDocument.valuesEqual(current, original) {
                            document.set(original, for: key)
                            withdrew = true
                        }
                    } else {
                        document.set(nil, for: key)
                        withdrew = true
                    }
                }
            }
            if withdrew { working = document }
        }
        if selection.includeESIM {
            if let reason = chinaUnlockESIMLayoutError {
                message = reason
                log(reason)
                return false
            }
            guard stageCacheOption(.enable) else { return false }
        }
        if selection.includeRegionCode {
            // The selection's region preset (US unless the user
            // picked another in the checklist) goes through the
            // same regionCodeID / applyRegion path as always.
            regionCodeID = selection.regionCodeID
            // Full US stages the chosen region's sales suffix
            // alongside its region code; the verified US model is
            // staged only when the region is US, its own switch
            // is also on (default off — the model number is a
            // hardware-identity field and AI does not need it).
            // Region-code-only stages neither.
            regionID = chinaUnlockRegionMode == .fullUS ? selection.regionCodeID : "keep"
            modelID = "keep"
            if chinaUnlockRegionMode == .fullUS, selection.regionCodeID == ChinaUnlock.regionCodeID,
               chinaUnlockIncludesUSModel, let usModel = chinaUnlockUSModelPreset {
                modelID = usModel.id
            }
        } else {
            regionCodeID = "keep"
            regionID = "keep"
            modelID = "keep"
        }
        // Native Apple Intelligence hardware already supports the seven
        // AI presets: staging them would claim a change that is not
        // one. Skip them; the staged flag reads the skip as satisfied
        // (see `isChinaUnlockStaged`).
        if !isNativeAppleIntelligence {
            for id in ChinaUnlock.aiCapabilityIDs where selection.aiCapabilityIDs.contains(id) {
                choices[id] = .enable
            }
        }
        // Complete the AI baseline: repair the two AdvAI CacheData
        // slots to their native values and fill any absent AI keys
        // (native hardware: slots only, keys stay skipped). Runs
        // whenever any AI part is in play; a selection with no AI
        // items at all leaves the baseline untouched.
        if !selection.aiCapabilityIDs.isEmpty || isNativeAppleIntelligence {
            _ = fixAIBaseline()
        }
        return true
    }

    /// Stages a restore of the full China Unlock: eSIM flags back to the
    /// recorded originals, region code back to its recorded original and
    /// the seven AI presets back to their recorded originals (`.disable`
    /// removes keys that were originally absent). `siriOnDevice` and WAPI
    /// are left untouched. The sales-region suffixes and the model number
    /// are also restored whenever they differ from their recorded
    /// originals (snapshot diff, not the stored mode — Full US
    /// staging writes them, and an unlock applied by an older build
    /// may have too).
    @discardableResult
    func restoreChinaUnlock() -> Bool {
        guard stageCacheOption(.restoreOriginal) else { return false }
        regionCodeID = "keep"
        regionID = "keep"
        if let snapshot, var document = working {
            // The region overlay is preview-only, so stopping the overlay
            // alone would leave a previously applied `LL` in `working`.
            // Reset the working document itself to the recorded original.
            document.set(snapshot.originalValue(for: GestaltKeys.regionCode), for: GestaltKeys.regionCode)
            // Full-US staging also writes the sales-region suffixes
            // and the regulatory model number; restore whichever of
            // them actually differ from their recorded originals —
            // by snapshot diff, not by the mode selected now (see
            // `restoreSuffixAndModelBySnapshotDiff`). Withdraw any
            // staged model selection too, or the preview would
            // re-apply it over the restored original.
            restoreSuffixAndModelBySnapshotDiff(into: &document, snapshot: snapshot)
            modelID = "keep"
            // ADR-2-02: restore the two AdvAI CacheData slots to their
            // snapshot originals. A failed slot is logged and does not
            // stop the rest of the restore.
            for outcome in AdvAISlotRestore.restore(in: &document, from: snapshot.document) {
                if case .failed(let key, let reason) = outcome {
                    log("[restore] slot \(key) could not be restored: \(reason)")
                }
            }
            working = document
        }
        for id in ChinaUnlock.aiCapabilityIDs { choices[id] = .disable }
        return true
    }

    /// Stages only the seven Apple Intelligence presets — the AI part of the
    /// one-tap unlock, without eSIM or region. Deliberately not gated by
    /// the eSIM cache layout (see `chinaUnlockESIMLayoutError`): the AI
    /// keys are CacheExtra values and do not need the layout. Like the
    /// one-tap, this is an explicit user action, so it is not gated by
    /// the AI staging guard; the checkup surfaces any slot conflict with
    /// a repair path. On hardware that natively supports Apple
    /// Intelligence there is nothing to stage — the presets are already
    /// on — so staging is refused with the reason shown (`message`)
    /// instead of recording type-change diffs (1 → true).
    @discardableResult
    func stageChinaAIOnly() -> Bool {
        guard !isBusy else { return false }
        if isNativeAppleIntelligence {
            let reason = L("Apple Intelligence is already enabled natively on this device — nothing to stage.")
            message = reason
            log(reason)
            return false
        }
        for id in ChinaUnlock.aiCapabilityIDs { choices[id] = .enable }
        // Complete the AI baseline: repair the two AdvAI CacheData
        // slots to their native values and fill any absent AI keys.
        _ = fixAIBaseline()
        return true
    }

    /// Stages a restore of the AI-only preset: the seven AI presets back to
    /// their recorded originals (`.disable` removes keys that were
    /// originally absent). eSIM and region are left untouched. The two
    /// AdvAI CacheData slots are restored to their snapshot originals
    /// too (ADR-2-02): the AI-only staging path repairs them via
    /// `fixAIBaseline`, so its restore path must cover them.
    @discardableResult
    func restoreChinaAIOnly() -> Bool {
        guard !isBusy else { return false }
        if let snapshot, var document = working {
            let outcomes = AdvAISlotRestore.restore(in: &document, from: snapshot.document)
            for outcome in outcomes {
                if case .failed(let key, let reason) = outcome {
                    log("[restore] slot \(key) could not be restored: \(reason)")
                }
            }
            if outcomes.contains(where: \.isRestored) { working = document }
        }
        for id in ChinaUnlock.aiCapabilityIDs { choices[id] = .disable }
        return true
    }

    /// Stages only Siri AI Mode (SiriMode=2) — the standalone
    /// single-item preset, without eSIM, region, or the other AI
    /// keys. Deliberately not gated by the eSIM cache layout: the
    /// SiriMode key is a CacheExtra value and does not need the
    /// layout. Unlike the AI-only preset this one is ALLOWED on
    /// hardware that natively supports Apple Intelligence — that is
    /// the point: an explicit single-item opt-in on a device whose
    /// Siri AI already works, with the experimental warning shown
    /// by the card. It IS gated by the fail-closed model decision
    /// (`deviceModelDecision`): an unknown model refuses with the
    /// reason shown (`message`), so a guessed device never gets a
    /// staged SiriMode value.
    @discardableResult
    func stageChinaSiriAIMode() -> Bool {
        guard !isBusy else { return false }
        if case .unknown(let reason) = deviceModelDecision {
            message = reason
            log(reason)
            return false
        }
        choices[ChinaUnlock.siriAIModeID] = .enable
        return true
    }

    /// Stages a restore of the Siri AI Mode preset: SiriMode back to
    /// its recorded original (`.disable` removes the key when it was
    /// originally absent). eSIM, region, and the other AI presets
    /// are left untouched. Restoring is never gated by the model
    /// decision — returning to the original is always safe.
    @discardableResult
    func restoreChinaSiriAIMode() -> Bool {
        guard !isBusy else { return false }
        choices[ChinaUnlock.siriAIModeID] = .disable
        return true
    }

    /// Stages only the eSIM cache flags and the region code US (LL) — the
    /// eSIM+region part of the one-tap unlock, without the seven AI presets.
    /// Guarded by the eSIM cache layout exactly like `stageChinaUnlock`:
    /// if the layout cannot be verified, the preset is stopped and the
    /// reason is shown (`message`). In Full US mode it stages the sales
    /// suffix — and the verified US model too when its own switch is
    /// on — in the same batch, exactly like `stageChinaUnlock`;
    /// region-code-only stages neither.
    @discardableResult
    func stageChinaESIMRegion() -> Bool {
        guard !isBusy else { return false }
        if let reason = chinaUnlockESIMLayoutError {
            message = reason
            log(reason)
            return false
        }
        guard stageCacheOption(.enable) else { return false }
        // Follows the same stored region choice as the unlock
        // checklist (US unless the user picked another region).
        regionCodeID = ChinaUnlockRegionChoice.stored
        // Full US stages the chosen region's sales suffix (and
        // the verified US model, when the region is US, this
        // device has one and its own switch is on) alongside the
        // region code; region-code-only stages neither.
        regionID = chinaUnlockRegionMode == .fullUS ? ChinaUnlockRegionChoice.stored : "keep"
        modelID = "keep"
        if chinaUnlockRegionMode == .fullUS, ChinaUnlockRegionChoice.stored == ChinaUnlock.regionCodeID,
           chinaUnlockIncludesUSModel, let usModel = chinaUnlockUSModelPreset {
            modelID = usModel.id
        }
        return true
    }

    /// Stages a restore of the eSIM+region preset: eSIM flags back to the
    /// recorded originals and region code back to its recorded original.
    /// The seven AI presets are left untouched. The sales-region
    /// suffixes and the model number — which Full US staging writes —
    /// are reset to their recorded originals too, whenever they differ
    /// from them (snapshot diff, not the stored mode).
    @discardableResult
    func restoreChinaESIMRegion() -> Bool {
        guard stageCacheOption(.restoreOriginal) else { return false }
        regionCodeID = "keep"
        regionID = "keep"
        if let snapshot, var document = working {
            // The region overlay is preview-only, so stopping the overlay
            // alone would leave a previously applied `LL` in `working`.
            // Reset the working document itself to the recorded original.
            document.set(snapshot.originalValue(for: GestaltKeys.regionCode), for: GestaltKeys.regionCode)
            // Full US staging also writes the sales-region suffixes
            // and the US model number; restore whichever of them
            // differ from their recorded originals — by snapshot
            // diff, not by the mode selected now — and withdraw the
            // staged model selection.
            restoreSuffixAndModelBySnapshotDiff(into: &document, snapshot: snapshot)
            modelID = "keep"
            working = document
        }
        return true
    }

    @discardableResult
    func stageCacheOption(_ choice: CacheOptionChoice) -> Bool {
        guard !isBusy, var document = working, let snapshot else { return false }
        do {
            let flags: CachedOptionFlags
            switch choice {
            case .keep: flags = try DeviceCacheOptions.flags(in: snapshot.document)
            case .enable: flags = .enabled
            case .restoreOriginal: flags = try snapshot.originalCachedOptionFlags()
            case .chinaDefault: flags = .restricted
            }
            try document.setCacheOptions(flags)
            working = document
            cacheOptionChoice = choice
            return true
        } catch {
            failed(error)
            return false
        }
    }

    func stageWAPI(_ choice: WAPIChoice) {
        guard !isBusy, var document = working, let snapshot else { return }
        do {
            let value: Bool
            switch choice {
            case .keep: value = try DeviceCacheOptions.wapi(in: snapshot.document)
            case .disable: value = false
            case .restoreOriginal: value = try snapshot.originalWAPI()
            case .chinaDefault: value = true
            }
            try document.setWAPI(value)
            working = document
            wapiChoice = choice
        } catch { failed(error) }
    }

    /// Stages one media/health feature slot (58000062). Turning a
    /// slot on stages 1. Turning it off writes the factory
    /// baseline value back (Erosion-CN's setter semantics), never
    /// an unconditional 0 — a natively-on slot is never staged
    /// off by this path (its row is locked anyway). With no
    /// confirmed baseline, off restores the snapshot's current
    /// value rather than inventing one; with nothing readable at
    /// all the document's own validation makes the stage a no-op.
    func stageFeatureSlot(key: String, value: Bool) {
        guard !isBusy, var document = working, let snapshot else { return }
        do {
            let target: Bool
            if value {
                target = true
            } else {
                target = SlotBaseline.originalSlotValue(
                    forKey: key,
                    productType: snapshot.document.extra[GestaltKeys.productType] as? String ?? "",
                    uuid: snapshot.document.cacheUUID)
                    ?? DeviceCacheOptions.featureSlotValue(key, in: snapshot.document)
                    ?? true
            }
            try document.setFeatureSlot(key, value: target)
            working = document
        } catch { failed(error) }
    }

    /// Stages the Stage Manager choice together with the CacheData
    /// half of Medusa / iPadOS mode. The CacheExtra half (seven
    /// keys) is staged by the capability choice in the preview; the
    /// device-class marker patch is staged here, on the working
    /// document, because it can fail its guards — and a guard
    /// failure must surface before the choice is recorded, so the
    /// two halves are staged together or not at all. Keep unstages
    /// the marker back to the live document's value. Disable and
    /// Remove Added instead stage the marker at its restore
    /// target — the recorded original, or the verified factory
    /// class when no original was recorded — through the same
    /// resolution `restoreCapability` uses: staging it back to the
    /// live value was the bug, because after an earlier apply the
    /// live value IS the enabled (iPad-class) value, so a staged
    /// Disable left the marker on. Views route the stageManager
    /// row through here instead of assigning `choices` directly
    /// (the same interception pattern as the storage confirmation).
    func stageIPadOSMode(_ choice: PresetChoice) {
        guard !isBusy, var document = working, let snapshot else { return }
        do {
            switch choice {
            case .enable:
                try document.applyMedusaIPadOSPatch()
            case .keep:
                if let live = snapshot.document.medusaMarkerValue(),
                   let staged = document.medusaMarkerValue(), live != staged {
                    try document.setMedusaMarker(live)
                }
            case .disable, .removeAdded:
                try snapshot.restoreStageManagerMarker(in: &document)
            }
            working = document
            choices["stageManager"] = choice
        } catch { failed(error) }
    }

    var canRestoreCacheOption: Bool {
        guard !isBusy, let snapshot, let working,
              let original = try? snapshot.originalCachedOptionFlags(),
              let current = try? DeviceCacheOptions.flags(in: working) else { return false }
        return cacheOptionChoice != .keep || current != original
    }

    @discardableResult
    func restoreCacheOption() async -> Bool {
        guard !isBusy, let before = snapshot, let pending = working else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            var restored = before.document
            try restored.setCacheOptions(before.originalCachedOptionFlags())
            let result: DocumentSnapshot
            if restored.matches(before.document) {
                result = before
            } else {
                logChanges(from: before.document, to: restored, prefix: "[restore-option] ")
                result = try await files.commit(restored, expected: before)
                await journalCommit(before, result)
                needsRestart = result.source == .device
                message = L(result.source == .device
                            ? "Write verified. Some features require a device restart."
                            : "Local changes saved. Export the plist to keep a copy.")
            }
            snapshot = result
            working = before.rebasingPendingEdits(pending, onto: result.document, excluding: [], preservingCacheData: false)
            if let value = try? DeviceCacheOptions.wapi(in: pending),
               (try? DeviceCacheOptions.wapi(in: before.document)) != value { try working?.setWAPI(value) }
            cacheOptionChoice = .keep
            log("[restore-option] " + L("Original values restored."))
            await reloadBackups()
            return true
        } catch { failed(error); await reloadBackups(); return false }
    }

    func canRestore(_ capability: Capability) -> Bool {
        guard !isBusy, let snapshot, let working else { return false }
        if (choices[capability.id] ?? .keep) != .keep { return true }
        if capability.id == "dynamicIsland" && subtype != 0 { return true }
        if capability.id == "dynamicIsland" {
            var restored = working
            capability.restoreDynamicIslandLayout(in: &restored, from: snapshot)
            if !restored.matches(working) { return true }
        }
        if capability.id == ModelPreset.restoration.id && modelID != "keep" { return true }
        if capability.id == "stageManager" {
            if let markerOriginal = snapshot.medusaMarkerOriginal {
                if let current = snapshot.document.medusaMarkerValue(), current != markerOriginal.wasIPad { return true }
            } else if snapshot.document.medusaMarkerValue() == true, snapshot.deviceIsIPhoneClass {
                // No recorded original (enabled before originals
                // were kept): the live marker still reads iPad
                // class on an iPhone, which differs from the
                // factory class, so the factory restore stays
                // available instead of the row going grey.
                return true
            }
            // The keys are judged against their restore targets,
            // not `originalValue`'s live-value fallback — with no
            // recorded originals the fallback equals the live
            // (enabled) values and the restore read as a no-op.
            return capability.keys.contains { key in
                switch (snapshot.stageManagerRestoredValue(for: key), working.extra[key]) {
                case (nil, nil): false
                case (let a?, let b?): !GestaltDocument.valuesEqual(a, b)
                default: true
                }
            }
        }
        return capability.keys.contains { key in
            switch (snapshot.originalValue(for: key), working.extra[key]) {
            case (nil, nil): false
            case (let a?, let b?): !GestaltDocument.valuesEqual(a, b)
            default: true
            }
        }
    }

    @discardableResult
    func restoreCapability(_ capability: Capability) async -> Bool {
        guard !isBusy, let before = snapshot, let pending = working else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            var restored = before.document
            let removesAdded = choices[capability.id] == .removeAdded
            let absentKeys = removesAdded ? Set(capability.keys) : Set<String>()
            capability.apply(removesAdded ? .removeAdded : .disable, to: &restored, restoringFrom: before)
            var restoreResultText = "Original values restored."
            if capability.id == "stageManager" {
                // The CacheData half of the restore, through the
                // same resolution the Disable staging uses: the
                // recorded original when one exists, the verified
                // factory class otherwise. A marker that can be
                // neither restored exactly nor verified against
                // the factory conditions throws, so the restore
                // fails openly instead of reporting success with
                // the marker silently left on (the old behaviour
                // when no original was recorded).
                var usedFactoryDefaults = before.stageManagerKeyRestoreUsesFactoryDefaults
                if try before.restoreStageManagerMarker(in: &restored) {
                    usedFactoryDefaults = true
                }
                if usedFactoryDefaults {
                    restoreResultText = "Factory default values restored."
                }
            }
            let result: DocumentSnapshot
            if restored.matches(before.document) && absentKeys.isEmpty {
                result = before
            } else {
                for line in diffLines(before.document.extra, restored.extra) { log("[restore-field] " + line) }
                result = try await files.commit(restored, expected: before, originallyAbsentKeys: absentKeys)
                await journalCommit(before, result)
                needsRestart = result.source == .device
                message = L(result.source == .device ? restoreResultText : "Local changes saved. Export the plist to keep a copy.")
            }
            snapshot = result
            var rebased = before.rebasingPendingEdits(pending, onto: result.document, excluding: Set(capability.keys))
            capability.restoreDynamicIslandLayout(in: &rebased, from: before)
            if capability.id == "stageManager", let restoredMarker = restored.medusaMarkerValue() {
                // The rebase may carry the staged patch forward from
                // the pending edits; the restore just withdrew it, so
                // put the working marker back to the restored class
                // too (recorded original or factory class alike).
                do { try rebased.setMedusaMarker(restoredMarker) }
                catch { log("[restore-field] " + L("Stage Manager") + ": " + error.localizedDescription) }
            }
            working = rebased
            choices[capability.id] = .keep
            if capability.id == "dynamicIsland" { subtype = 0 }
            if capability.id == ModelPreset.restoration.id { modelID = "keep" }
            log("[restore-field] " + L(capability.title) + ": " + L(restoreResultText))
            await reloadBackups()
            return true
        } catch { failed(error); await reloadBackups(); return false }
    }
    func clearLog() { sessionLog.clear() }

    // MARK: - Exploit-process logging

    private func describe(_ value: Any?) -> String {
        guard let value else { return "∅" }
        if let data = value as? Data { return "\(data.count) bytes" }
        let text = PlistValueKind.detect(value).text(for: value)
        return text.count > 80 ? String(text.prefix(80)) + "…" : text
    }

    private func diffLines(_ before: [String: Any], _ after: [String: Any], prefix: String = "") -> [String] {
        enum Difference { case line(String), nested([String]) }
        var changes: [(key: String, value: Difference)] = []
        func path(_ key: String) -> String { prefix.isEmpty ? key : prefix + "." + key }
        var matched = 0
        for (key, oldValue) in before {
            guard let newValue = after[key] else {
                changes.append((key, .line("- \(path(key))  (was \(describe(oldValue)))")))
                continue
            }
            matched += 1
            if let oldDict = oldValue as? [String: Any], let newDict = newValue as? [String: Any] {
                // Recursion identifies changed members directly; comparing
                // the whole dictionary first would traverse it again.
                let nested = diffLines(oldDict, newDict, prefix: path(key))
                if !nested.isEmpty { changes.append((key, .nested(nested))) }
            } else if !GestaltDocument.valuesEqual(oldValue, newValue) {
                changes.append((key, .line("~ \(path(key)): \(describe(oldValue)) → \(describe(newValue))")))
            }
        }
        // A second walk is needed only if some destination keys were not
        // encountered above. Ordinary value edits have no added keys.
        if matched < after.count {
            for (key, value) in after where before[key] == nil {
                changes.append((key, .line("+ \(path(key)) = \(describe(value))")))
            }
        }
        // Preserve the existing depth-first key order, sorting only branches
        // that actually produced log messages.
        changes.sort { $0.key < $1.key }
        var lines: [String] = []
        for (_, difference) in changes {
            switch difference {
            case .line(let line): lines.append(line)
            case .nested(let nested): lines.append(contentsOf: nested)
            }
        }
        return lines
    }

    private func summarize(_ document: GestaltDocument) -> [String] {
        var lines = ["CacheExtra: \(document.extra.count) keys"]
        if let cacheData = document.root["CacheData"] as? Data { lines.append("CacheData: \(cacheData.count) bytes") }
        do {
            let layout = try LayoutResolver.resolve(cacheUUID: document.cacheUUID, cacheData: document.cacheData)
            let source = LayoutResolver.runtimeLayout().map { $0 == layout } == true ? "runtime scan" : "offline profile"
            lines.append("Cache layout: \(layout.uuid), \(layout.slotCount) slots (\(source))")
            lines.append(String(format: "green-tea: index %d, offset 0x%X; not-green-tea: index %d, offset 0x%X",
                                layout.greenTeaIndex, layout.greenTeaOffset, layout.notGreenTeaIndex, layout.notGreenTeaOffset))
        } catch { lines.append("Cache offsets: " + error.localizedDescription) }
        if let model = document.artwork["ArtworkDeviceProductDescription"] as? String { lines.append("model name: \(model)") }
        if let subtype = document.artwork["ArtworkDeviceSubType"] { lines.append("subtype: \(describe(subtype))") }
        if let region = document.extra[GestaltKeys.regionCode] as? String { lines.append("region code: \(region)") }
        for key in [GestaltKeys.regionInfo, GestaltKeys.legacyRegionInfo] {
            if let info = document.extra[key] as? String { lines.append("region info: \(info)") }
        }
        if let product = document.extra[GestaltKeys.productType] as? String { lines.append("product type: \(product)") }
        return lines
    }

    private func logChanges(from original: GestaltDocument, to edited: GestaltDocument, prefix: String) {
        for line in diffLines(original.root, edited.root) { log(prefix + line) }
        for change in DeviceCacheOptions.changes(from: original, to: edited) {
            log(prefix + "CacheData.\(change.name) @\(String(format: "0x%X", change.offset)): \(change.before) → \(change.after)")
        }
    }

    /// Aurora destinations share a session. Opening another view must
    /// not replace an already-loaded document or clear staged edits.
    func connectForAuroraIfNeeded(showErrorAlert: Bool = false) async {
        guard !hasDocument else { return }
        await connect(showErrorAlert: showErrorAlert)
    }

    /// Refresh public facts without replacing a loaded document or its read outcome.
    func refreshDeviceAccess() async {
        publicProfile = DeviceAccessProvider.publicProfile()
        // The device build decides the version sentinel's verdict, so
        // it belongs in the access diagnostics: a failure report
        // without it cannot be checked against the blocked threshold.
        if let build = publicProfile?.systemBuild {
            log("[access] Device build: \(build)")
        }
        async let facts: Void = refreshLiveProbe()
        await refreshMobileGestaltAuthorization()
        _ = await facts
    }

    /// Re-evaluates the direct-container inspection and the live
    /// lease verdict for the pages that show access state (home,
    /// MG Control, the eSIM wizard). The lease verdict comes from
    /// the bounded async probe, never from the synchronous getter:
    /// a slow or wedged acquisition now settles this refresh at
    /// the deadline with the reason recorded, instead of blocking
    /// the main actor — and with it the whole page — for as long
    /// as the slowest route takes to give up.
    func refreshMobileGestaltAuthorization() async {
        guard !isReading else { return }
        let access = inspectMobileGestaltAccess()
        let outcome = await DeviceAccessProvider.probeLiveAccess()
        applyLiveProbeOutcome(outcome, access: access)
    }

    /// Settles one bounded probe round into the published access
    /// state. A denial keeps the recorded failure reason; a
    /// timeout is not a denial — the route was not proven either
    /// way within the deadline, so no blocked verdict is claimed:
    /// the round lands as "not checked" with the reason in the
    /// access note, and the next explicit refresh may probe again.
    private func applyLiveProbeOutcome(_ outcome: DeviceAccessProvider.LiveProbeOutcome,
                                       access: MobileGestaltAccess) {
        drainAccessRouteTransitions()
        switch outcome {
        case .available:
            updateMobileGestaltAccess(access, liveAvailable: true)
        case .denied:
            updateMobileGestaltAccess(access, liveAvailable: false)
        case .timedOut:
            if access.canRead {
                updateMobileGestaltAccess(access, liveAvailable: true)
            } else {
                deviceAccessNote = L("Device reading timed out before access could be confirmed. Try reading again.")
                log("[access] Live probe timed out; settling as not checked")
            }
        }
    }

    /// Applies one access evaluation to the published state. The
    /// live-route verdict arrives as a parameter: this function
    /// must never evaluate the synchronous probe itself. It used
    /// to (through `liveAccessAvailable`), which ran the full
    /// acquisition — worse_query per group, the hotd0g parent
    /// grant's XPC waits, the 120-attempt race — on the main
    /// actor, freezing the home page until the slowest route
    /// gave up. Callers obtain the verdict through the bounded
    /// async probe (`probeLiveAccess`) and pass it in.
    private func updateMobileGestaltAccess(_ access: MobileGestaltAccess, liveAvailable: Bool) {
        if mobileGestaltAccess != access { mobileGestaltAccess = access }
        // The inspection describes the direct-container route; the
        // upstream lease is the other live route, so the installation
        // is only blocked when neither route can read.
        let blocked = !access.canRead && !liveAvailable
        if liveAccessVerdict != !blocked { liveAccessVerdict = !blocked }
        if blocked, let note = DeviceAccessProvider.lastLiveReadFailureText ?? access.unavailableKey.map(AL) {
            // Prefer the lease routes' own failure reason over the
            // direct-container inspection's: the inspection can only
            // report the absent system group, while the acquisition
            // knows whether the blocker was the App Group, the
            // hotd0g parent grant or the 27.3 race.
            deviceAccessNote = note
            deviceAccessible = false
            if !hasDocument { status = "Live reading unavailable — showing public device info" }
        } else if !blocked {
            deviceAccessNote = nil
        }
        if liveReadBlocked != blocked { liveReadBlocked = blocked }
    }

    @Published private(set) var readGatePending = false
    @Published private(set) var lastReadAttemptMilliseconds: Int?
    func connect(showErrorAlert: Bool = true) async {
        guard !isBusy, !readGatePending else { return }
        readGatePending = true
        let started = ContinuousClock.now
        let startedWithoutLocalEdits = changeCount == 0 && (!hasDocument || sourceIsDevice)
        defer {
            let elapsed = started.duration(to: .now).components
            lastReadAttemptMilliseconds = Int(elapsed.seconds * 1_000 + elapsed.attoseconds / 1_000_000_000_000_000)
            readGatePending = false
        }
        // Tier C gate: when no live read is possible on this
        // installation, land on the tier A profile and the tier B
        // import route instead of attempting a read that can only
        // fail. No alert: the outcome is a state, not an error.
        let access = inspectMobileGestaltAccess()
        publicProfile = DeviceAccessProvider.publicProfile()
        // Settle the device-read row on the previous round's
        // verdict before the fresh probe starts: the serial
        // chain behind the probe takes seconds, and a launch
        // that already has a cached verdict on record shows
        // that conclusion as the intermediate state instead of
        // sitting at "not checked" until the new acquisition
        // lands. The fresh outcome below still replaces it,
        // exactly as before.
        if let cachedVerdict = DeviceAccessProvider.cachedLiveProbeVerdict {
            updateMobileGestaltAccess(access, liveAvailable: cachedVerdict)
        }
        // The gate verdict comes from the bounded async probe, so
        // the automatic read at launch settles within the deadline
        // even when an acquisition route wedges: the busy state
        // below is only entered once a route is confirmed, and a
        // timed-out or denied gate lands on the same graceful
        // fallback as before, with the reason recorded.
        let outcome = await DeviceAccessProvider.probeLiveAccess()
        guard !Task.isCancelled, !isBusy else { return }
        // A local document or new edits can arrive during the asynchronous
        // preflight. Never replace those with a late foreground read.
        if startedWithoutLocalEdits && (changeCount != 0 || (hasDocument && !sourceIsDevice)) { return }
        applyLiveProbeOutcome(outcome, access: access)
        guard access.canRead || outcome == .available else {
            lastLiveReadError = deviceAccessNote
            await refreshLiveProbe()
            await reloadBackups()
            return
        }
        deviceAccessNote = nil
        isBusy = true; isReading = true; status = "Checking device access…"
        log("[read] Starting MobileGestalt access")
        defer { isBusy = false; isReading = false }
        do {
            try Task.checkCancellation()
            let result = try await files.loadDevice()
            try Task.checkCancellation()
            if startedWithoutLocalEdits && (changeCount != 0 || (hasDocument && !sourceIsDevice)) { return }
            accept(result, restoringStagedState: true); deviceAccessible = true; status = "Device connected"
            lastReadAt = result.openedAt
            lastLiveReadAt = result.openedAt
            lastLiveReadError = nil
            log("[read] plist: \(result.data.count) bytes")
            for line in summarize(result.document) { log("[read] " + line) }
            log(L("Device connected"))
            recordOperationEvent(.readSucceeded, detail: String(
                format: L("Read %lld bytes from the device."), result.data.count))
        } catch is CancellationError {
            status = "Device access unavailable"
            lastLiveReadError = AL("MobileGestalt reading was interrupted.")
            deviceAccessNote = lastLiveReadError
        } catch {
            deviceAccessible = false; status = "Device access unavailable"
            let latestAccess = inspectMobileGestaltAccess()
            // The read just attempted its own acquisition and
            // failed, so the recorded verdict (or a plain denial
            // when none is on record) is the honest input here —
            // never a fresh synchronous probe on the error path.
            updateMobileGestaltAccess(latestAccess,
                                      liveAvailable: DeviceAccessProvider.cachedLiveProbeVerdict ?? false)
            let detail: String
            if let text = DeviceAccessProvider.lastLiveReadFailureText {
                detail = text
            } else if let issue = latestAccess.unavailableKey {
                detail = AL(issue)
            } else if let error = error as? CocoaError,
                      error.code == .propertyListReadCorrupt || error.code == .propertyListReadUnknownVersion {
                detail = AL("The MobileGestalt cache could not be parsed as a plist.")
            } else {
                detail = (error as? GestaltFailure)?.localizedDescription
                    ?? AL("MobileGestalt could not be read. You can import a MobileGestalt plist from Files.")
            }
            deviceAccessNote = detail
            lastLiveReadError = detail
            if showErrorAlert { message = detail }
            log(error.localizedDescription)
            recordOperationEvent(.readFailed, detail: error.localizedDescription)
        }
        await reloadBackups()
    }

    #if targetEnvironment(simulator)
    func open(_ url: URL) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            guard (values.fileSize ?? 0) <= 16 * 1024 * 1024 else { throw GestaltFailure("Choose a plist smaller than 16 MB.") }
            let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: url) }.value
            let result = try await files.loadLocal(data: data, name: url.lastPathComponent)
            accept(result, restoringStagedState: true); status = "Local file opened"; needsRestart = false
            lastReadAt = Date()
            log("[open] \(url.lastPathComponent): \(result.data.count) bytes")
            for line in summarize(result.document) { log("[open] " + line) }
            log(L("Local file opened") + ": " + url.lastPathComponent)
            recordOperationEvent(.readSucceeded, detail: L("Local file opened") + ": " + url.lastPathComponent)
        } catch {
            failed(error)
            recordOperationEvent(.readFailed, detail: error.localizedDescription)
        }
    }

    #endif

    /// Three-tier import verification. A file proven to belong to
    /// another device is always rejected. A structurally valid plist
    /// whose ownership cannot be established — because no trusted
    /// identity is obtainable on this installation — is offered as an
    /// unverified read-only preview instead of a dead-end failure;
    /// ownership-gated operations stay locked for it (see
    /// `acceptImport` and `canRestoreImportedPlist`).
    private func verifyImport(_ bytes: Data) async throws -> (Data, DevicePlistIdentity?, PlistVerification) {
        let review: WorkspaceBackupPreview
        do {
            review = try await reviewFile(bytes, filename: "import.plist", createdAt: nil)
        } catch RestoreEngine.SandboxFailure.invalidExternalProof(let issue) {
            if case .credentialUnavailable = issue {
                throw SharedPlistError(key: issue.message, retryable: true)
            }
            throw GestaltFailure(issue.message)
        }
        if review.proof == .verifiedExport { return (review.bytes, nil, .deviceBound) }
        if review.matchedOriginal != nil { return (review.bytes, nil, .identityMatched) }
        // Structural gate first: the file must parse as a MobileGestalt
        // document. Malformed files are rejected here, as before.
        _ = try GestaltDocument(data: bytes)
        if let incoming = try? DevicePlistIdentity(plist: bytes), incoming.values.count >= 2 {
            let empty = try DevicePlistIdentity(properties: [:])
            let trusted = (try? DevicePlistIdentity(properties: GXCopyCurrentDeviceIdentity())) ?? empty
            if trusted.values.count >= 2 {
                do { try incoming.requireMatch(with: trusted); return (bytes, trusted, .unverifiedPreview) }
                catch let error as SharedPlistError where error.key == DevicePlistIdentity.mismatch.key { throw error }
                catch { /* The cache may provide an additional identifier. */ }
            }
            // A fresh read from the actual device path is a trusted
            // fallback when tier C is available. Previously imported
            // documents and user-provided backups are never used.
            if let live = try? await files.loadDevice(),
               let merged = try? trusted.mergingTrusted(DevicePlistIdentity(properties: live.document.extra)) {
                do { try incoming.requireMatch(with: merged); return (bytes, merged, .unverifiedPreview) }
                catch let error as SharedPlistError where error.key == DevicePlistIdentity.mismatch.key { throw error }
                catch { /* Identity still unproven: fall through to preview. */ }
            }
        }
        return (bytes, nil, .unverifiedPreview)
    }

    func prepareSharedPlist(_ entry: SharedPlistEntry, from inbox: SharedPlistInbox) async -> SharedImportPreparation<PlistImportOffer> {
        guard !isBusy, changeCount == 0 else { return .deferred(nil) }
        isBusy = true
        defer { isBusy = false }
        do {
            let bytes = try await inbox.readAsync(entry)
            let (payload, identity, verification) = try await verifyImport(bytes)
            try Task.checkCancellation()
            log(verification == .unverifiedPreview
                ? "[share] Ownership unverified; offering read-only preview"
                : "[share] Device ownership verified; waiting for import confirmation")
            return .ready(PlistImportOffer(data: payload, name: entry.name, identity: identity, verification: verification, sharedSource: (inbox, entry)))
        } catch is CancellationError {
            return .deferred(nil)
        } catch {
            // Retry only known access/service failures, not invalid content.
            log("[share] " + error.localizedDescription)
            if !inbox.reject(entry, after: error) {
                return .deferred(error.localizedDescription)
            }
            return .rejected(error.localizedDescription)
        }
    }

    func prepareFileImport(_ url: URL) async -> PlistImportOffer? {
        guard !isBusy, changeCount == 0 else { return nil }
        isBusy = true
        defer { isBusy = false }
        do {
            let bytes = try await SharedPlistInbox.readDocumentAsync(at: url)
            let (payload, identity, verification) = try await verifyImport(bytes)
            try Task.checkCancellation()
            return PlistImportOffer(data: payload, name: url.lastPathComponent, identity: identity, verification: verification, sharedSource: nil)
        } catch is CancellationError { return nil }
        catch { failed(error); return nil }
    }

    func acceptImport(_ offer: PlistImportOffer) async {
        guard !isBusy, changeCount == 0 else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            // Use the immutable bytes that were verified for this confirmation.
            if let identity = offer.identity { try DevicePlistIdentity(plist: offer.data).requireMatch(with: identity) }
            var loaded = try await files.loadLocal(data: offer.data, name: offer.name)
            // Only a proven tier may mark the document ownership-verified;
            // an unverified preview keeps restore locked.
            loaded.ownershipVerified = offer.verification == .deviceBound || offer.verification == .identityMatched
            try Task.checkCancellation()
            let directory = backupDirectoryURL, deviceID = installationID
            let verified = loaded.ownershipVerified
            let importedBytes = offer.data, importedName = offer.name
            if verified {
                let card = try await Task.detached(priority: .userInitiated) {
                    try Self.registerImportedCard(directory: directory, deviceID: deviceID,
                                                  bytes: importedBytes, name: importedName, verified: verified)
                }.value
                let index = try await files.backups()
                guard index.contains(card) else { throw GestaltFailure("Backup file not found.") }
                backups = index
            }
            accept(loaded, restoringStagedState: true)
            status = verified ? "Local file opened" : "Local file opened (unverified preview)"
            needsRestart = false
            discardImport(offer)
            log(offer.verification == .unverifiedPreview
                ? "[share] Unverified plist imported as read-only preview: \(offer.data.count) bytes"
                : "[share] Verified device plist imported: \(offer.data.count) bytes")
        } catch { failed(error) }
    }

    var canRestoreImportedPlist: Bool {
        snapshot?.source == .local && snapshot?.ownershipVerified == true && changeCount == 0 && !isBusy
            && mobileGestaltAccess.canWrite
    }

    func previewImportedPlist() async -> (BackupRecord, DeviceBackupPreview)? {
        guard canRestoreImportedPlist, let imported = snapshot else { return nil }
        let digest = imported.sha256
        guard let record = backups.first(where: {
            $0.sha256 == digest && $0.canVerifyOrigin(installation: installationID)
        }) else {
            message = LilaCopy.localized("找不到匹配的已验证原件，请从备份列表选择原件重新预检。", "No matching verified original. Select the original from Backups.")
            return nil
        }
        guard let preview = await previewDeviceRestore(record) else { return nil }
        return (record, preview)
    }

    func restoreImportedPlist(_ record: BackupRecord, preview: DeviceBackupPreview) async {
        guard canRestoreImportedPlist, snapshot?.sha256 == preview.digest else { return }
        await restore(record, previewDigest: preview.digest)
    }

    func discardImport(_ offer: PlistImportOffer) {
        if let (inbox, entry) = offer.sharedSource {
            do { try inbox.acknowledge(entry) }
            catch { log("[share] Inbox cleanup failed") }
        }
    }

    func stage(_ draft: FieldDraft) throws {
        // Imported plist keys may legitimately contain surrounding whitespace
        // or be empty. Editing their values must not rename those existing keys.
        let preservesKey = draft.originalKey == draft.key && working?.extra[draft.key] != nil
        let key = preservesKey ? draft.key : draft.key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard preservesKey || !key.isEmpty else { throw GestaltFailure("Enter a field key.") }
        guard var doc = working else { throw GestaltFailure("Load a document first.") }
        if draft.originalKey != key && doc.extra[key] != nil { throw GestaltFailure("That key already exists. Edit the existing field instead.") }
        let value = try draft.parsedValue()
        if let originalKey = draft.originalKey, originalKey != key { doc.set(nil, for: originalKey) }
        doc.set(value, for: key); working = doc
        // Explicit field edits take precedence: discard presets that would overwrite the key.
        let changedKeys = Set([key, draft.originalKey].compactMap { $0 })
        for capability in Capability.all where !changedKeys.isDisjoint(with: capability.keys) { choices[capability.id] = .keep }
        if !changedKeys.isDisjoint(with: [GestaltKeys.regionCode, GestaltKeys.regionInfo, GestaltKeys.legacyRegionInfo]) { regionID = "keep"; regionCodeID = "keep" }
        resetLayoutPresets(overriddenBy: changedKeys)
        if changedKeys.contains(GestaltKeys.modelNumber) { modelID = "keep" }
        if !changedKeys.isDisjoint(with: [GestaltKeys.artwork, "Z/dqyWS6OZTRy10UcmUAhw", "bbtR9jQx50Fv5Af/affNtA"]) { changesName = false }
    }
    /// Stages an edit of a top-level key (checklist 234).
    /// Top-level keys keep their names — renaming or deleting
    /// them is not offered — and CacheExtra itself is refused so
    /// the two scopes stay distinct. Like `stage`, the change is
    /// staged only; Apply writes it.
    func stageTopLevel(_ draft: FieldDraft) throws {
        // Line I2 (worstgestalt parity): top-level rename is now
        // allowed. Rename/delete stage only — the change still flows
        // through ChangeReview, Apply and the pre-write backup path
        // exactly like a value edit, so the guard set is: non-empty,
        // not CacheExtra, original exists, rename target free.
        let key = draft.key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw GestaltFailure("Enter a field key.") }
        guard key != "CacheExtra" else { throw GestaltFailure("CacheExtra is edited through its own fields, not as a top-level value.") }
        guard var doc = working else { throw GestaltFailure("Load a document first.") }
        let originalKey = draft.originalKey ?? key
        guard doc.topLevelValue(for: originalKey) != nil else { throw GestaltFailure("That top-level key no longer exists. Read the document again.") }
        if originalKey != key {
            guard doc.topLevelValue(for: key) == nil else { throw GestaltFailure("That key already exists. Edit the existing field instead.") }
        }
        let value = try draft.parsedValue()
        if originalKey != key { doc.setTopLevel(nil, for: originalKey) }
        doc.setTopLevel(value, for: key)
        working = doc
    }

    /// Stages deletion of a top-level key (line I2). Staged only;
    /// Apply, review and the pre-write backup guard it like any
    /// other staged change. CacheExtra itself is never deletable here.
    func removeTopLevelField(_ key: String) {
        guard key != "CacheExtra", !key.isEmpty else { return }
        working?.setTopLevel(nil, for: key)
    }
    func removeField(_ key: String) {
        working?.set(nil, for: key)
        for capability in Capability.all where capability.keys.contains(key) { choices[capability.id] = .keep }
        if [GestaltKeys.regionCode, GestaltKeys.regionInfo, GestaltKeys.legacyRegionInfo].contains(key) { regionID = "keep"; regionCodeID = "keep" }
        resetLayoutPresets(overriddenBy: [key])
        if key == GestaltKeys.modelNumber { modelID = "keep" }
        if [GestaltKeys.artwork, "Z/dqyWS6OZTRy10UcmUAhw", "bbtR9jQx50Fv5Af/affNtA"].contains(key) { changesName = false }
    }

    private func resetLayoutPresets(overriddenBy keys: Set<String>) {
        // A subtype preset writes both the artwork member and the capability
        // flag. Explicit edits to either field must win over that preset.
        if !keys.isDisjoint(with: [GestaltKeys.artwork, "YlEtTtHlNesRBMal1CqRaA"]) { subtype = 0 }
        // Restoring/removing the capability also restores its artwork subtype.
        // Enabling only changes the flag, so it can coexist with artwork edits.
        if keys.contains(GestaltKeys.artwork),
           [.disable, .removeAdded].contains(choices["dynamicIsland"] ?? .keep) {
            choices["dynamicIsland"] = .keep
        }
    }

    /// Record after verified file readback, before any restart. History failure
    /// is separate from device write failure; never repeat a successful write.
    private func journalCommit(_ before: DocumentSnapshot, _ after: DocumentSnapshot) async {
        guard before.source == .device, after.source == .device, let store = changeJournal else { return }
        let build = restoreBuild() ?? ""
        let saved = await Task.detached(priority: .utility) {
            let changes = PostModificationAcceptance.committed(from: before, to: after,
                                                               installation: store.deviceID, osBuild: build)
            do {
                try store.append(contentsOf: changes)
                return true
            } catch {
                return false
            }
        }.value
        if !saved {
            changeJournalNotice = LilaCopy.localized("设备写入已回读，但本次验收记录保存失败。请查看“已修改记录”，无需重复写入。",
                                                      "Write read back, but history was not saved. Review Modified Values; do not apply again.")
            if let changeJournalNotice { log(changeJournalNotice) }
        }
    }

    func apply() async {
        guard !isBusy, let snapshot, let edited = preview else { return }
        if !canWriteCurrentDocument { failed(GestaltFailure("Device access unavailable")); return }
        if (changesName || subtype != 0), let error = artworkEditingError { failed(error); return }
        guard changeCount > 0 else { return }
        if changesName && modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { failed(GestaltFailure("Enter a model name before applying.")); return }
        isBusy = true
        defer { isBusy = false }
        do {
            log("[apply] source=\(snapshot.source.rawValue) fields=\(changeCount)")
            logChanges(from: snapshot.document, to: edited, prefix: "[diff] ")
            let absentKeys = Set(Capability.all.filter { choices[$0.id] == .removeAdded }.flatMap(\.keys))
            // Stage 5 orchestration (§3.4): a fresh pre-write backup
            // first, then commit with its record — commit verifies
            // the record covers the pre-write bytes and does not
            // write a second backup. The measured "apply" duration
            // covers both writes (Stage 9, ADR-2-12: real durations
            // only).
            let result = try await performance.measure(label: "apply") {
                // One writability-verified lease for the whole
                // operation — write verdict, pre-write backup,
                // commit, readback — instead of a fresh lease
                // (and a fresh race landing) per step, where the
                // step that found out the lease could not write
                // was the write itself.
                try await files.withWriteLease {
                    let preWriteBackup = try await BackupEngine.createPreWriteBackup(store: files, snapshot: snapshot, reason: "Before applying")
                    return try await files.commit(edited, expected: snapshot, originallyAbsentKeys: absentKeys, preWriteBackup: preWriteBackup)
                }
            }
            await journalCommit(snapshot, result)
            accept(result); needsRestart = result.source == .device
            status = result.source == .device ? "Changes verified on device" : "Local changes saved"
            let changedCacheOption = !DeviceCacheOptions.changes(from: snapshot.document, to: edited).isEmpty
            message = L(result.source == .device
                        ? (changedCacheOption ? "Write verified. Some features require a device restart." : "Write verified. Some features require a device restart.")
                        : "Local changes saved. Export the plist to keep a copy.")
            log(L(status)); await reloadBackups()
            // 2-19: global auto-respring after a successful device
            // apply (default off). NeoSpring presentation is owned
            // by the Facet module model.
            if result.source == .device, AutoRespringGate.enabled {
                FacetModuleModel.shared.respring()
            }
        } catch { failed(error); await reloadBackups() }
    }

    @discardableResult
    func backup() async -> Bool {
        guard !isBusy, !readGatePending, let snapshot else { return false }
        isBusy = true; defer { isBusy = false }
        do {
            try await performance.measure(label: "backup") { try await files.backup(snapshot) }
            log(L("Backup saved")); message = L("Backup saved")
            recordOperationEvent(.backupCreated, detail: L("Backup saved"))
            await reloadBackups()
            return true
        }
        catch { failed(error); return false }
    }
    private(set) var indexedCloudRevision = ""
    func reloadBackups() async {
        _ = await refreshBackupIndex()
    }

    /// Read-only result for one-time session startup; explicit refresh
    /// callers keep the existing error message and behavior.
    func refreshBackupIndex() async -> Bool {
        do {
            let revision = UserDefaults.standard.string(forKey: CloudBackupPackage.libraryRevisionKey) ?? ""
            backups = try await files.backups()
            indexedCloudRevision = revision
            // Keep the Keychain anchor's manifest in step, so a
            // reinstall can still recognise this device and name
            // the backups it had (the bodies stay in the sandbox).
            // MERGE, never replace: right after a reinstall this
            // list is empty, and overwriting the anchor with it
            // would erase the recognition record on the very
            // first launch that needs it (audit P1-1).
            let entries = backups.map { DeviceAnchor.ManifestEntry(name: $0.reason, savedAt: $0.date) }
            if !entries.isEmpty {
                _ = await Task.detached(priority: .utility) { DeviceAnchor.updateBackupManifest(entries) }.value
            }
            return true
        } catch {
            failed(error)
            return false
        }
    }
    /// Starts a fresh import attempt: prior success state is
    /// cleared so an old receipt can never pose as this import's
    /// result, and the generation invalidates slower old tasks.
    private func beginImport() -> Int {
        importGeneration += 1
        lastSandboxRestore = nil
        lastRestoreReport = nil
        pendingPreferencePreview = nil
        reviewedCopy = nil
        backupIssue = nil
        restoreConsent = nil
        message = nil
        return importGeneration
    }

    private func enrich(_ review: RestoreEngine.SandboxReview) -> RestoreEngine.SandboxReview {
        var review = review
        if let current = snapshot?.document,
           let incoming = try? GestaltDocument(data: review.bytes) {
            let keys = Set(current.extra.keys).union(incoming.extra.keys)
            review.changedFieldCount = keys.filter { key in
                switch (current.extra[key], incoming.extra[key]) {
                case (nil, nil): return false
                case let (a?, b?): return !GestaltDocument.valuesEqual(a, b)
                default: return true
                }
            }.count
        }
        let workspace = LocalPlistWorkspace(root: workspaceRoot)
        reviewedCopy = (review.copyID, importGeneration)
        review.duplicateState = workspace.duplicateState(id: review.copyID, data: review.bytes)
        return review
    }

    func prepareSandboxBackup(_ record: BackupRecord) async -> RestoreEngine.SandboxReview? {
        guard !isBusy else { return nil }
        let generation = beginImport()
        isBusy = true; defer { isBusy = false }
        do {
            let data = try await files.readBackupForSandboxRestore(record)
            try Task.checkCancellation()
            guard generation == importGeneration else { return nil }
            return enrich(try RestoreEngine.prepareSandboxCopy(record, bytes: data))
        } catch is CancellationError {
            return nil
        } catch let failure as RestoreEngine.SandboxFailure {
            if case .invalidExternalProof(let issue) = failure { message = issue.message }
            else { message = LilaCopy.localized("此备份无法打开为配置副本。", "This backup cannot be opened as a configuration copy.") }
            return nil
        } catch LocalPlistWorkspace.Failure.tooLarge {
            message = RestoreEngine.VerificationIssue.tooLarge(
                actual: record.byteCount, limit: LocalPlistWorkspace.maxBytes).message
            return nil
        } catch {
            message = LilaCopy.localized("此备份无法打开为配置副本。", "This backup cannot be opened as a configuration copy.")
            return nil
        }
    }

    /// Format sniffing by content, never by extension alone: the
    /// picker lets every file through and the import routes
    /// itself — plist backup, preference backup, or a plain
    /// explanation of what the file actually is and which page
    /// owns it.
    enum BackupImportFormat {
        case plistBackup
        case preferenceBackup
        case zipArchive
        case networkBackup
        case layoutBackup
        case migrationArchive
        case deidentified
        case jsonUnknown
        case unknown

        nonisolated static func sniff(_ data: Data, filename: String) -> BackupImportFormat {
            let name = filename.lowercased()
            if data.starts(with: Data("LILANETB".utf8)) { return .networkBackup }
            if data.starts(with: [0x50, 0x4b, 0x03, 0x04]) {
                if name.contains("migration") || name.contains("迁移") { return .migrationArchive }
                if name.contains("layout") || name.contains("布局") || name.contains("iconstate") {
                    return .layoutBackup
                }
                return .zipArchive
            }
            // Full JSON structure check: the format marker may
            // sit past any fixed prefix in a large backup.
            if let object = try? JSONSerialization.jsonObject(with: data),
               let root = object as? [String: Any] {
                if let payload = root["payload"] as? [String: Any],
                   payload["format"] as? String == "LilaShift.Preferences" {
                    return .preferenceBackup
                }
                return .jsonUnknown
            }
            if let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                as? [String: Any] {
                if root["LilaShiftDeidentified"] as? Bool == true { return .deidentified }
                if root["iconLists"] != nil { return .layoutBackup }
                return .plistBackup
            }
            return .unknown
        }

        nonisolated var guidance: String? {
            switch self {
            case .plistBackup, .preferenceBackup: return nil
            case .zipArchive:
                return LilaCopy.localized("这是 ZIP 压缩包，不是备份 plist。请先在「文件」中解压，再导入里面的 plist 备份文件；若是迁移包请到「应用数据迁移」恢复，桌面布局包请到「桌面布局备份」导入。", "This is a ZIP archive. Extract it first, then import the plist backup inside.")
            case .networkBackup:
                return LilaCopy.localized("这是网络备份（.lilanetbackup），请到网络页的备份导入入口恢复，这里只导入配置 plist 与偏好备份。", "This is a network backup (.lilanetbackup). Restore it from the network page.")
            case .layoutBackup:
                return LilaCopy.localized("这是桌面布局文件，请到「桌面布局备份」导入，这里只导入配置 plist 与偏好备份。", "This is a home-screen layout file. Import it in Home Layout Backup.")
            case .migrationArchive:
                return LilaCopy.localized("这是应用数据迁移包，请到「应用数据迁移」选择目标应用后恢复，这里只导入配置 plist 与偏好备份。", "This is an app data migration archive. Restore it in App Data Migration.")
            case .deidentified:
                return LilaCopy.localized("这是脱敏文件，仅用于分享。请选择原始完整备份。", "This file is de-identified. Select the original full backup.")
            case .jsonUnknown:
                return LilaCopy.localized("这是 JSON 文件，但不是紫序偏好备份。偏好备份请选紫序导出的偏好文件；网络备份（.lilanetbackup）请到网络页导入。", "This JSON file is not a LilaShift preference backup.")
            case .unknown:
                return LilaCopy.localized("无法识别这个文件：既不是 plist 备份，也不是偏好备份。请确认选择的是紫序导出的备份文件。", "Unrecognized file: neither a plist backup nor a preference backup.")
            }
        }
    }

    /// Per-type size limits, checked before the bytes are trusted:
    /// any pick 16 MiB, sealed plist export about 2.06 MiB
    /// (payload 1 MiB), preference backup 128 KiB.
    nonisolated static func sizeMessage(actual: Int, limit: Int, kind: String) -> String {
        let actualText = ByteCountFormatter.string(fromByteCount: Int64(actual), countStyle: .file)
        let limitText = ByteCountFormatter.string(fromByteCount: Int64(limit), countStyle: .file)
        return LilaCopy.localized("\(kind)过大：当前 \(actualText)，上限 \(limitText)。未导入。可改选原始备份文件，或解压后导入里面的 plist。", "\(kind) too large: \(actualText), limit \(limitText). Not imported.")
    }

    private func reviewFile(_ raw: Data, filename: String, createdAt: Date?) async throws -> WorkspaceBackupPreview {
        let directory = backupDirectoryURL, id = installationID
        let records = try await files.backups()
        return try await Task.detached(priority: .userInitiated) {
            try RestoreEngine.reviewBackupFile(raw, filename: filename, createdAt: createdAt,
                                               records: records, directory: directory, installation: id)
        }.value
    }

    func prepareSandboxBackupExport(_ url: URL) async -> WorkspaceBackupPreview? {
        guard !Task.isCancelled, !isBusy || activeFileRead != nil else { return nil }
        let generation = beginImport()
        isBusy = true
        activeFileRead = generation
        defer {
            if activeFileRead == generation { activeFileRead = nil; isBusy = false }
        }
        var current: Bool { generation == importGeneration && !Task.isCancelled }
        var size: Int?
        var format = "—"
        var stage = "read"
        do {
            let raw = try await LocalPlistWorkspace.readSelectedFileAsync(url, limit: SharedPlistInbox.maximumByteCount)
            guard current else { return nil }
            size = raw.count
            stage = "format"
            let filename = url.lastPathComponent
            let (kind, descriptor) = await Task.detached(priority: .userInitiated) {
                let kind = BackupImportFormat.sniff(raw, filename: filename)
                var info = String(describing: kind)
                if kind == .plistBackup {
                    let root = try? PropertyListSerialization.propertyList(from: raw, options: [], format: nil) as? [String: Any]
                    let proof = root?[DeviceBoundPlist.proofKey] as? [String: Any]
                    let version = (proof?["version"] as? Int).map { "v\($0)" } ?? "legacy / ?"
                    info = (raw.starts(with: Data("bplist".utf8)) ? "Binary plist " : "plist ") + version
                }
                return (kind, info)
            }.value
            guard current else { return nil }
            format = descriptor
            switch kind {
            case .preferenceBackup:
                guard raw.count <= LilaPreferenceBackup.maxBytes else {
                    backupFailure(Self.sizeMessage(actual: raw.count, limit: LilaPreferenceBackup.maxBytes,
                                                   kind: LilaCopy.localized("偏好备份", "Preferences")),
                                  stage: stage, category: "tooLarge", format: format, size: size)
                    return nil
                }
                stage = "preferences"
                let preview = try await LilaPreferenceStore.shared.preview(raw)
                guard current else { return nil }
                if preview.changes.isEmpty {
                    message = LilaCopy.localized("已识别为偏好备份，当前设置与备份一致，无需恢复。", "Preference backup already matches current settings.")
                } else { pendingPreferencePreview = preview }
                return nil
            case .plistBackup:
                stage = "integrity"
                let review = try await reviewFile(raw, filename: filename, createdAt: LocalPlistWorkspace.selectedFileDate(url))
                guard current else { return nil }
                return enrich(review)
            default:
                let truncated = kind == .unknown && (raw.starts(with: Data("bplist".utf8)) || raw.starts(with: Data("<?xml".utf8)))
                let text = truncated ? RestoreEngine.VerificationIssue.corrupted.message : kind.guidance
                backupFailure(text ?? LilaCopy.localized("无效文件", "Invalid file"), stage: stage, category: truncated ? "invalidPlist" : "wrongFormat",
                              format: format, size: size)
                return nil
            }
        } catch is CancellationError { return nil }
        catch {
            guard current else { return nil }
            let text: String
            var category = "readFailed"
            switch error {
            case RestoreEngine.SandboxFailure.invalidExternalProof(let issue):
                text = issue.message
                category = String(describing: issue)
                switch issue {
                case .cannotVerify, .credentialUnavailable, .checksumFailed: stage = "device proof"
                default: break
                }
            case RestoreEngine.SandboxFailure.invalidBackup:
                // A backup that failed its own integrity
                // review is not a "read failure": name it, so
                // the user re-exports instead of retrying the
                // same damaged file.
                category = "invalidBackup"
                text = RestoreEngine.VerificationIssue.corrupted.message
                    ?? LilaCopy.localized("备份文件已损坏或不完整，无法通过完整性校验。请重新导出备份后再导入。",
                                          "The backup file is damaged or incomplete and failed its integrity check. Export the backup again and re-import.")
            case RestoreEngine.SandboxFailure.legacyConfirmationRequired:
                category = "legacyConfirmation"
                text = LilaCopy.localized("这是旧格式备份，需要先在备份页完成一次确认才能导入，文件本身没有损坏。",
                                          "This is a legacy-format backup: it needs one confirmation on the backup page before it can be imported. The file itself is not damaged.")
            case LocalPlistWorkspace.Failure.tooLarge:
                category = "tooLarge"
                size = LocalPlistWorkspace.selectedFileSize(url)
                text = Self.sizeMessage(actual: size ?? SharedPlistInbox.maximumByteCount + 1,
                                        limit: SharedPlistInbox.maximumByteCount, kind: LilaCopy.localized("文件", "File"))
            case LocalPlistWorkspace.Failure.emptyFile:
                category = "empty"; size = 0
                text = LilaCopy.localized("所选文件为 0 字节。请等下载完成或重新导出原件。", "Empty file. Finish downloading or export the original again.")
            case LocalPlistWorkspace.Failure.notReady:
                category = "notReady"
                text = LilaCopy.localized("文件尚未下载完成或仍在变化。请在「文件」中完成下载后重选。", "File not ready. Finish downloading in Files and select again.")
            case LocalPlistWorkspace.Failure.permissionDenied:
                category = "permission"
                text = LilaCopy.localized("文件访问权限失效。请重新选择文件并允许访问。", "File access expired. Select it again and allow access.")
            default:
                category = stage == "preferences" ? "invalidPreferences" : "readFailed"
                text = stage == "preferences"
                    ? LilaCopy.localized("偏好备份校验未通过：", "Preference validation failed: ") + error.localizedDescription
                    : LilaCopy.localized("文件或本地索引读取失败，未导入。请检查文件和储存空间。", "File or index read failed. Check the file and available storage.")
            }
            backupFailure(text, stage: stage, category: category, format: format, size: size)
            return nil
        }
    }

    func confirmPreferenceRestore(_ preview: LilaPreferencePreview) async {
        pendingPreferencePreview = nil
        do {
            let outcome = try await LilaPreferenceStore.shared.restore(preview)
            switch outcome {
            case .applied:
                message = LilaCopy.localized("偏好备份已恢复。", "Preference backup restored.")
            case .alreadyMatching:
                message = LilaCopy.localized("当前设置与备份一致，无需恢复。", "Settings already match the backup.")
            case .alreadyMatchingJournalPending(let issue):
                switch issue {
                case .unreadable:
                    message = LilaCopy.localized("当前设置与备份一致，无需恢复。未完成恢复的记录已损坏、无法读取，记录已原样保留，请先处理该记录。",
                                                 "Settings already match the backup. The unfinished-restore record is damaged and cannot be read; it was kept as-is. Handle that record first.")
                case .otherRestore:
                    message = LilaCopy.localized("当前设置与备份一致，无需恢复。另有一份未完成的恢复记录属于其他备份，已原样保留，请先处理该记录。",
                                                 "Settings already match the backup. An unfinished-restore record from another backup was kept as-is. Handle that record first.")
                case .cleanupFailed:
                    message = LilaCopy.localized("当前设置与备份一致，无需恢复。未完成恢复的记录未能清除，已保留并会在下次打开时提示核对。",
                                                 "Settings already match the backup. The unfinished-restore record could not be cleared; it was kept and will ask for review next time.")
                }
            }
        } catch {
            message = LilaCopy.localized("偏好备份恢复失败：", "Preference backup restore failed: ")
                + error.localizedDescription
        }
    }

    static func preferenceFieldName(_ field: LilaPreferenceField) -> String {
        switch field {
        case .favorites: return LilaCopy.localized("收藏", "Favorites")
        case .recent: return LilaCopy.localized("最近使用", "Recent")
        case .shortcuts: return LilaCopy.localized("首页快捷入口", "Home shortcuts")
        case .grid: return LilaCopy.localized("网格布局", "Grid layout")
        case .professional: return LilaCopy.localized("专业模式", "Professional mode")
        case .toolOrder: return LilaCopy.localized("工具排序", "Tool order")
        case .essentialsOrder: return LilaCopy.localized("首页常用工具排序", "Home essentials order")
        case .appearance: return LilaCopy.localized("应用外观", "App appearance")
        case .hiddenTools: return LilaCopy.localized("隐藏工具", "Hidden tools")
        case .quotaReminders: return LilaCopy.localized("流量提醒", "Quota reminders")
        case .automaticUpdates: return LilaCopy.localized("自动检查更新", "Automatic update checks")
        case .wifiOnly: return LilaCopy.localized("仅 Wi-Fi 下载更新", "Wi-Fi only update downloads")
        }
    }

    /// Registers an imported backup as a library card in the
    /// exact on-disk format the backup store writes
    /// (`<uuid>.plist` + `<uuid>.json`), verified by read-back.
    /// Provenance stays imported history and the source stays
    /// local, so an import can never pose as first-read device
    /// state or suppress the initial device backup. The same
    /// bytes register once; a later verified import of bytes
    /// first seen unverified upgrades the card's proof label.
    nonisolated static func registerImportedCard(directory: URL, deviceID: String,
                                                 bytes: Data, name: String,
                                                 verified: Bool, original: BackupRecord? = nil,
                                                 fileSize: Int? = nil) throws -> BackupRecord {
        _ = try GestaltDocument(data: bytes)
        let digest = BackupEngine.sha256Hex(of: bytes)
        let cleanName = String(name.replacingOccurrences(of: "\n", with: " ").prefix(80))
        let reason = (verified ? "Verified import: " : "Imported backup: ") + cleanName
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let existing = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .compactMap { url -> BackupRecord? in
                guard let record = try? JSONDecoder().decode(BackupRecord.self, from: Data(contentsOf: url)),
                      UUID(uuidString: url.deletingPathExtension().lastPathComponent) == record.id
                else { return nil }
                return record
            }
        if let original {
            guard original.canVerifyOrigin(installation: deviceID), existing.contains(original),
                  let recorded = original.sha256 else { throw GestaltFailure("This backup does not belong to this device.") }
            let source = try Data(contentsOf: directory.appendingPathComponent(original.filename))
            guard original.byteCount == source.count, recorded == BackupEngine.sha256Hex(of: source),
                  try GestaltDocument(data: source).matches(GestaltDocument(data: bytes)) else {
                throw GestaltFailure("The backup could not be verified. No system write was started.")
            }
        }
        if let match = existing.first(where: {
            $0.isImportedCard && $0.deviceID == deviceID && $0.sha256 == digest && $0.byteCount == bytes.count
        }) {
            guard try Data(contentsOf: directory.appendingPathComponent(match.filename)) == bytes else {
                throw GestaltFailure("The backup could not be verified. No system write was started.")
            }
            guard verified, !match.isVerifiedImport else { return match }
            var upgraded = BackupRecord(id: match.id, date: match.date, reason: reason,
                                        source: match.source, deviceID: match.deviceID,
                                        byteCount: match.byteCount, sha256: match.sha256,
                                        provenance: match.provenance, appVersion: original?.appVersion,
                                        appBuild: original?.appBuild, systemVersion: original?.systemVersion)
            upgraded.originalDate = original?.date
            upgraded.originalFileSize = fileSize
            let url = directory.appendingPathComponent(match.id.uuidString + ".json")
            let previous = try Data(contentsOf: url)
            do {
                try JSONEncoder().encode(upgraded).write(to: url, options: .atomic)
                guard try JSONDecoder().decode(BackupRecord.self, from: Data(contentsOf: url)) == upgraded
                else { throw GestaltFailure("The backup could not be verified. No system write was started.") }
            } catch {
                try previous.write(to: url, options: .atomic)
                throw error
            }
            return upgraded
        }
        var record = BackupRecord(
            id: UUID(), date: Date(), reason: reason, source: .local, deviceID: deviceID,
            byteCount: bytes.count, sha256: digest, provenance: .importedHistory,
            appVersion: original?.appVersion, appBuild: original?.appBuild, systemVersion: original?.systemVersion)
        record.originalDate = original?.date
        record.originalFileSize = fileSize
        let payloadURL = directory.appendingPathComponent(record.filename)
        let metadataURL = directory.appendingPathComponent(record.id.uuidString + ".json")
        do {
            try bytes.write(to: payloadURL, options: .atomic)
            guard try Data(contentsOf: payloadURL) == bytes else {
                throw GestaltFailure("The backup could not be verified. No system write was started.")
            }
            let metadata = try JSONEncoder().encode(record)
            try metadata.write(to: metadataURL, options: .atomic)
            guard try JSONDecoder().decode(BackupRecord.self, from: Data(contentsOf: metadataURL)) == record
            else { throw GestaltFailure("The backup could not be verified. No system write was started.") }
        } catch {
            // Never leave a half-registered card behind.
            try? FileManager.default.removeItem(at: payloadURL)
            try? FileManager.default.removeItem(at: metadataURL)
            throw error
        }
        return record
    }

    /// Saves the reviewed backup as a local workspace copy and,
    /// for a picked file, registers its library card. This does
    /// not touch the device; restoring to the device is the
    /// separate explicit action on the card / receipt.
    @discardableResult
    func saveSandboxBackup(_ review: WorkspaceBackupPreview, acceptLegacy: Bool,
                           duplicatePolicy: DuplicatePolicy = .restoreOriginal) async -> SaveResult {
        guard !Task.isCancelled, !isBusy, reviewedCopy?.id == review.copyID,
              reviewedCopy?.generation == importGeneration else { return .cancelled }
        reviewedCopy = nil
        lastSandboxRestore = nil
        lastRestoreReport = nil
        backupIssue = nil
        let generation = importGeneration
        isBusy = true; defer { isBusy = false }
        if review.sourceRecord == nil && review.proof != .verifiedExport && review.matchedOriginal == nil {
            let reason = LilaCopy.localized("来源未验证，仅供查看。请查找本机原始备份，或从原安装导出后重试。", "Preview only. Find a verified local original or export from the original installation.")
            backupFailure(reason, stage: "origin", category: "unverified", size: review.sourceByteCount)
            return .failed(reason)
        }
        let directory = backupDirectoryURL, deviceID = installationID, root = workspaceRoot
        do {
            let previous = try await files.backups()
            try Task.checkCancellation()
            var receipt = try await Task.detached(priority: .userInitiated) {
                let workspace = LocalPlistWorkspace(root: root)
                var receipt = try RestoreEngine.restoreSandboxCopy(
                    review, in: workspace, acceptLegacy: acceptLegacy, duplicatePolicy: duplicatePolicy)
                if let source = review.sourceRecord {
                    receipt.importedRecord = source
                } else {
                    receipt.importedRecord = try Self.registerImportedCard(
                        directory: directory, deviceID: deviceID, bytes: review.bytes, name: review.name,
                        verified: review.proof == .verifiedExport || review.matchedOriginal != nil,
                        original: review.matchedOriginal, fileSize: review.sourceByteCount)
                }
                return receipt
            }.value
            let updated = try await files.backups()
            guard generation == importGeneration, !Task.isCancelled else { return .cancelled }
            backups = updated
            guard let card = receipt.importedRecord, updated.contains(card),
                  try await files.backupData(card) == review.bytes else {
                throw GestaltFailure("The backup could not be verified. No system write was started.")
            }
            guard !Task.isCancelled, generation == importGeneration else { return .cancelled }
            receipt.changedFieldCount = review.changedFieldCount
            lastSandboxRestore = receipt
            if review.sourceRecord != nil {
                message = LilaCopy.localized("工作区副本已核对，未修改设备。", "Workspace copy checked. Device unchanged.")
            } else {
                message = LilaCopy.localized("备份已成功导入，已保存至本地备份列表。", "Backup imported and saved to the local backup list.")
            }
            return previous.contains(where: { $0.id == card.id }) ? .existing(card) : .saved(card)
        } catch is CancellationError { return .cancelled }
        catch let error as LocalPlistWorkspace.Failure {
            switch error {
            case .writeRolledBack:
                message = LilaCopy.localized("本地副本写入未通过验证，已恢复并核对操作前的副本。", "The workspace write failed verification. The previous copy was restored and verified.")
            case .rollbackNotVerified:
                message = LilaCopy.localized("本地副本回滚未能验证。请暂停修改并重新核对本地副本。", "The workspace rollback could not be verified. Stop editing and check the local copy.")
            case .backupIdentityConflict:
                message = LilaCopy.localized("已有不同内容的副本占用此备份标识，两个副本都未被替换。", "A different copy uses this backup identifier. Neither copy was replaced.")
            default:
                message = LilaCopy.localized("此备份无法打开为配置副本。", "This backup cannot be opened as a configuration copy.")
            }
        } catch let failure as RestoreEngine.SandboxFailure {
            if case .legacyConfirmationRequired = failure {
                message = review.proof.label
            } else {
                message = LilaCopy.localized("保存到本地副本未完成。", "Saving the local copy did not complete.")
            }
        } catch {
            message = LilaCopy.localized("本地副本或备份索引读回失败，请检查储存空间后重新导入。", "Local copy or index read-back failed. Check storage and import again.")
        }
        let reason = message ?? L("Backup file not found.")
        backupFailure(reason, stage: "local save", category: "write / index", size: review.sourceByteCount)
        return .failed(reason)
    }

    func previewFields(_ review: WorkspaceBackupPreview) -> [String] {
        guard let doc = try? GestaltDocument(data: review.bytes) else { return [] }
        return doc.extra.keys.sorted()
    }

    func dismissSandboxReceipt() { lastSandboxRestore = nil }

    /// Same original as the vault; never pick an older foreign or imported
    /// entry from a mixed backup library during one-click restore.
    var deviceRestoreOriginal: BackupRecord? {
        guard let record = GestaltFileStore.vaultSource(in: backups, installation: installationID),
              record.sha256 != nil else { return nil }
        return record
    }

    func restoreBlocker(_ record: BackupRecord) -> String? {
        if changeCount != 0 { return L("Save or discard your current changes before opening another plist.") }
        guard record.canVerifyOrigin(installation: installationID) else {
            return LilaCopy.localized("来源未核实，暂不可恢复。请查找本机原件、解锁后重试或从原安装重新导出。", "Origin not verified. Find a local original, unlock and retry, or export again from the original installation.")
        }
        return nil
    }

    /// Even when a workspace document is open, the comparison target is live.
    /// Consent is one-shot and bound to both sides, not just the file name.
    func previewDeviceRestore(_ record: BackupRecord) async -> DeviceBackupPreview? {
        guard !isBusy else { return nil }
        restoreConsent = nil
        backupIssue = nil
        if let text = restoreBlocker(record) {
            backupFailure(text, stage: "preflight", category: "origin / edits", size: record.byteCount, retry: record)
            return nil
        }
        isBusy = true; defer { isBusy = false }
        var stage = "index"
        do {
            guard try await files.backups().contains(record) else { throw GestaltFailure("Backup file not found.") }
            stage = "integrity"
            let bytes = try await files.backupData(record)
            stage = "device read"
            let live = try await files.loadDevice()
            guard !live.writeRequiresReview else {
                throw GestaltFailure("Write verification and recovery failed. Keep the backup and recover the device file before trying again.")
            }
            stage = "device compatibility"
            let preview = try RestoreEngine.preview(record, bytes: bytes, current: live.document, installation: installationID)
            guard !Task.isCancelled, changeCount == 0 else { return nil }
            restoreConsent = (record.id, preview.digest, live.sha256)
            return preview
        } catch {
            guard !Task.isCancelled else { return nil }
            backupFailure(error.localizedDescription, stage: stage, category: "preflight", size: record.byteCount, retry: record)
            return nil
        }
    }

    @discardableResult
    func restore(_ record: BackupRecord, allowLegacyNoDigest: Bool = false, previewDigest: String? = nil) async -> Bool {
        guard !isBusy, !Task.isCancelled else { return false }
        let consent = restoreConsent
        restoreConsent = nil
        lastSandboxRestore = nil
        lastRestoreReport = nil
        recheckResult = nil
        backupIssue = nil
        if let text = restoreBlocker(record) {
            backupFailure(text, stage: "restore", category: "origin / edits", retry: record)
            return false
        }
        isBusy = true; defer { isBusy = false }
        let snapshot: DocumentSnapshot
        let preview: DeviceBackupPreview
        do {
            guard try await files.backups().contains(record) else { throw GestaltFailure("Backup file not found.") }
            let bytes = try await files.backupData(record)
            snapshot = try await files.loadDevice()
            preview = try RestoreEngine.preview(record, bytes: bytes, current: snapshot.document, installation: installationID)
            let usesConsent = previewDigest != nil || record.isImportedCard
            guard !snapshot.writeRequiresReview, !usesConsent ||
                    (consent?.id == record.id && consent?.digest == preview.digest &&
                     previewDigest == preview.digest && consent?.live == snapshot.sha256) else {
                backupFailure(LilaCopy.localized("备份或当前设备配置已变化，或有待核对的写入。请重新检查差异。", "The backup or device changed, or a write needs review. Compare again."),
                              stage: "restore", category: "stale preview", size: bytes.count, retry: record)
                return false
            }
            try Task.checkCancellation()
        } catch is CancellationError { return false }
        catch {
            backupFailure(error.localizedDescription, stage: "restore", category: "preflight", size: record.byteCount, retry: record)
            return false
        }
        var committed: DocumentSnapshot?
        let plan = RestoreEngine.Plan(record: record, allowLegacyNoDigest: allowLegacyNoDigest && record.source == .device)
        let currentBuild = restoreBuild()
        // The engine's version step consults the access
        // verdict as a value; refresh it through the bounded
        // probe when no verdict is on record, so the step
        // still releases on a real probe round — never on a
        // synchronous acquisition inside the step itself. A
        // completed round's verdict is captured here instead
        // of being re-read at the step: the cache's replay
        // window is five seconds and the engine's first steps
        // are not part of that budget, so a slow route whose
        // probe just answered must still release the step. A
        // round that timed out captures nothing — the step
        // then reads the cache, which the still-running
        // acquisition fills when it lands.
        let probedVerdict: Bool?
        if let cached = DeviceAccessProvider.cachedLiveProbeVerdict {
            probedVerdict = cached
        } else {
            switch await DeviceAccessProvider.probeLiveAccess() {
            case .available: probedVerdict = true
            case .denied: probedVerdict = false
            case .timedOut: probedVerdict = nil
            }
        }
        let report = await performance.measure(label: "restore") {
            await RestoreEngine.run(
                plan: plan, snapshot: snapshot, installationDeviceID: installationID,
                currentBuild: currentBuild,
                deviceDisplayName: modelName.isEmpty ? L("This device") : modelName,
                directory: backupDirectoryURL,
                createPreWriteBackup: { snapshot in
                    try Task.checkCancellation()
                    return try await BackupEngine.createPreWriteBackup(store: files, snapshot: snapshot, reason: "Before restoring")
                },
                execute: { record, preWrite in
                    try Task.checkCancellation()
                    let data = try await files.backupData(record)
                    guard BackupEngine.sha256Hex(of: data) == preview.digest else {
                        throw GestaltFailure("The backup could not be verified. No system write was started.")
                    }
                    let restored = try GestaltDocument(data: data)
                    let result = try await files.commit(restored, expected: snapshot, restoring: record, preWriteBackup: preWrite)
                    committed = result
                    return restored
                },
                readBack: {
                    try await files.loadDevice().document
                },
                rollback: { preWrite in
                    // Write the pre-write backup back through
                    // the same commit path, against a fresh
                    // device snapshot. Any failure is reported
                    // by the engine as a failed rollback; the
                    // backup itself stays in the library.
                    do {
                        let data = try await files.backupData(preWrite)
                        let document = try GestaltDocument(data: data)
                        let current = try await files.loadDevice()
                        _ = try await files.commit(document, expected: current, restoring: preWrite)
                        return true
                    } catch {
                        return false
                    }
                },
                accessGranted: { probedVerdict ?? DeviceAccessProvider.cachedLiveProbeVerdict ?? false })
        }
        lastRestoreReport = report
        let changed = committed.map { !$0.document.matches(snapshot.document) } ?? false
        if report.succeeded, let committed {
            await journalCommit(snapshot, committed)
            accept(committed)
            needsRestart = needsRestart || changed
            message = changed
                ? LilaCopy.localized("备份已恢复并回读核对。请重启设备后重新验收。", "Restore verified by read-back. Restart and check again.")
                : L("This backup already matches the device. No changes were made.")
        } else {
            let failure = report.outcomes.first { !$0.passed }
            backupFailure(failure?.detail ?? LilaCopy.localized("恢复未完成", "Restore did not complete"), stage: "restore",
                          category: failure?.step.rawValue ?? "incomplete", size: record.byteCount, retry: record)
        }
        let unchanged = committed.map { result in
            Set(snapshot.document.extra.keys).union(result.document.extra.keys).count - preview.fieldChanges
        } ?? 0
        let receipt = RestoreReceipt(id: record.id, digest: preview.digest, date: Date(),
                                     changes: preview.fieldChanges, unchanged: unchanged, succeeded: report.succeeded)
        recentRestore = receipt
        do {
            try JSONEncoder().encode(receipt).write(to: restoreReceiptURL, options: .atomic)
        } catch {
            recheckResult = LilaCopy.localized("最近恢复记录未能保存，重启后请手动对比原件。", "Restore receipt not saved. Compare with the original after restarting.")
        }
        await reloadBackups()
        return report.succeeded
    }

    func recheckRestoration() async {
        guard !isBusy, let receipt = recentRestore else { return }
        isBusy = true; defer { isBusy = false }
        do {
            guard let record = try await files.backups().first(where: { $0.id == receipt.id }),
                  record.canVerifyOrigin(installation: installationID) else { throw GestaltFailure("Backup file not found.") }
            let bytes = try await files.backupData(record)
            guard BackupEngine.sha256Hex(of: bytes) == receipt.digest else {
                throw GestaltFailure("The backup could not be verified. No system write was started.")
            }
            let live = try await files.loadDevice()
            let diff = try RestoreEngine.preview(record, bytes: bytes, current: live.document, installation: installationID)
            recheckResult = try GestaltDocument(data: bytes).matches(live.document) && !live.writeRequiresReview
                ? LilaCopy.localized("本次读回与恢复目标完全一致。", "Current read-back matches the restore target.")
                : LilaCopy.localized("尚未通过验收，请检查当前配置及写入记录。", "Not verified. Check current configuration and write history.") + "\n" + diff.summary
        } catch { recheckResult = error.localizedDescription }
    }

    /// Restores only the four hardware-identity fields (product type,
    /// hardware board, CPU, model number) from a verified same-device
    /// backup, keeping every other change. This is the Face ID
    /// recovery (upstream GestaltX #128/#146): enabling AI by
    /// spoofing the hardware identity can break Face ID, and this
    /// puts the real hardware back without losing the unlock. The
    /// physical product type and board come from the kernel, not the
    /// cache, so a spoofed cache cannot fake them.
    func restoreHardwareIdentity(from record: BackupRecord? = nil) async {
        // An imported card can be used before any document is
        // loaded: the live device document is read as the target.
        guard !isBusy, snapshot != nil || record != nil else { return }
        guard changeCount == 0 else {
            message = L("Save or discard your current changes before opening another plist.")
            return
        }
        isBusy = true; defer { isBusy = false }
        do {
            let physical = GXCopyPhysicalHardwareIdentity()
            guard let product = physical["hw.machine"], let board = physical["hw.model"] else {
                throw GestaltFailure("This device's hardware identity could not be verified.")
            }
            let result: DocumentSnapshot
            let base: DocumentSnapshot
            if let record, record.source == .local {
                guard record.canVerifyOrigin(installation: installationID), try await files.backups().contains(record) else {
                    throw GestaltFailure("This plist's device proof could not be verified on this device.")
                }
                let data = try await files.backupData(record)
                var imported = try await files.loadLocal(data: data,
                                                         name: record.importedDisplayName ?? record.filename,
                                                         provenance: .importedHistory)
                imported.ownershipVerified = record.canVerifyOrigin(installation: installationID)
                let live = try await files.loadDevice()
                base = live
                result = try await files.restoreHardwareIdentity(from: imported, expected: live,
                                                                 physicalProduct: product, physicalBoard: board)
            } else if let record {
                guard record.canVerifyOrigin(installation: installationID) else {
                    throw GestaltFailure("This backup does not belong to this device.")
                }
                let before = try await files.loadDevice()
                base = before
                result = try await files.restoreHardwareIdentity(from: record, expected: before,
                                                                 physicalProduct: product, physicalBoard: board)
            } else if let before = snapshot {
                // No record: restore from the currently loaded verified
                // import (a local document whose ownership was verified
                // on this device — the same entry point as
                // `restoreImportedPlist`). The live device document is
                // re-read as the restore target.
                guard before.source == .local, before.ownershipVerified else {
                    throw GestaltFailure("A verified original hardware backup matching this device and cache is required.")
                }
                let live = try await files.loadDevice()
                base = live
                result = try await files.restoreHardwareIdentity(from: before, expected: live,
                                                                 physicalProduct: product, physicalBoard: board)
            } else {
                throw GestaltFailure("A verified original hardware backup matching this device and cache is required.")
            }
            logChanges(from: base.document, to: result.document, prefix: "[restore-hardware] ")
            let changed = !result.document.matches(base.document)
            if changed { await journalCommit(base, result) }
            accept(result); needsRestart = result.source == .device && (needsRestart || changed)
            message = changed
                ? LilaCopy.localized("硬件标识已恢复并回读核对。请重启设备，并测试面容 ID 与听写。", "Hardware identity restored and verified. Restart and test Face ID and dictation.")
                : LilaCopy.localized("硬件标识已与备份一致，未做任何更改。", "Hardware identity already matches the backup. No changes were made.")
            log(message ?? ""); await reloadBackups()
        } catch {
            message = LilaCopy.localized("恢复硬件标识失败：", "Hardware identity restore failed: ")
                + error.localizedDescription
            await reloadBackups()
        }
    }
    // MARK: - Legacy AI identity experiment

    /// The kernel's physical identity (product type + board), or
    /// nil when it cannot be read. Eligibility and experiment state
    /// are always judged against this — never against the cache
    /// product type, which this experiment (or another tool) may
    /// have spoofed.
    var legacyAIPhysicalIdentity: (product: String, board: String)? {
        let physical = GXCopyPhysicalHardwareIdentity()
        guard let product = physical["hw.machine"], !product.isEmpty,
              let board = physical["hw.model"], !board.isEmpty else { return nil }
        return (product, board)
    }

    /// True when the physical hardware is what the experiment
    /// exists for: readable, and not natively AI-capable.
    var legacyAIExperimentTargetsThisDevice: Bool {
        guard let physical = legacyAIPhysicalIdentity else { return false }
        return !DeviceAIEligibility.isNativeAppleIntelligence(productType: physical.product)
    }

    /// Re-reads the record file with the typed read and republishes
    /// both the record and its read state. Every refresh path goes
    /// through here so a damaged or unsupported file can never be
    /// silently republished as "no record" (LS-AUDIT-0011).
    private func refreshLegacyAIExperimentRecord() {
        let result = LegacyAIExperimentStore.read()
        legacyAIExperimentRecordState = result
        legacyAIExperimentRecord = result.record
        if result.record?.phase != .prepared {
            legacyAIExperimentPreparedWriteDidNotLand = false
        }
    }

    /// Plain-language diagnosis of why the on-disk record needs the
    /// user's attention before any new run, or nil when the record
    /// is usable or absent. This is the card's read-only diagnosis
    /// for a record this build cannot consume; it never proposes
    /// deleting the record as a first resort.
    var legacyAIExperimentRecordIssue: String? {
        switch legacyAIExperimentRecordState {
        case .missing, .valid:
            return nil
        case .corrupted:
            return LilaCopy.localized("实验记录文件已损坏，无法读取。它可能是原始身份唯一的恢复依据，不能被当作“没有记录”覆盖掉；处理这条记录之前不能开始新实验。", "The experiment record file is damaged and cannot be read. It may be the only recovery basis for the original identity, so it must not be overwritten as if it were absent; no new experiment may start until it is dealt with.")
        case .unreadable:
            return LilaCopy.localized("实验记录文件存在，但当前无法读取。处理这条记录之前不能开始新实验。", "An experiment record file exists but cannot be read right now. No new experiment may start until it is dealt with.")
        case .unsupportedVersion(let found, _):
            return LilaCopy.localized("实验记录由更新的格式写入（版本 \(found)），当前版本读不懂。记录已原样保留、没有被改动；请先用能读懂它的版本处理，不要直接删除。", "The experiment record uses a newer format (version \(found)) that this build cannot read. The record is preserved untouched; deal with it from a build that can read it instead of deleting it.")
        case .unsupportedPhase(let phase):
            return LilaCopy.localized("实验记录包含当前版本不认识的状态（\(phase)），无法判断它是否已经结束。记录已原样保留，处理之前不能开始新实验。", "The experiment record names a state this build does not know (\(phase)), so it cannot be judged finished. The record is preserved untouched, and no new experiment may start until it is dealt with.")
        case .invalidStructure:
            return LilaCopy.localized("实验记录结构不完整，无法作为恢复依据。处理这条记录之前不能开始新实验。", "The experiment record is structurally incomplete and cannot serve as a recovery basis. No new experiment may start until it is dealt with.")
        }
    }

    /// User-facing text for a record-store refusal. A refusal means
    /// the on-disk record was deliberately left byte-for-byte
    /// untouched; the copy says so instead of surfacing the store's
    /// raw diagnostic, and nothing is retried over the old record.
    private func legacyAIExperimentStoreRefusalMessage(_ error: LegacyAIExperimentStoreError) -> String {
        switch error {
        case .wouldOverwriteUnresolvedRecord:
            return LilaCopy.localized("已有的实验记录无法读取，本次没有写入任何内容，原记录保持原样。请先在本卡处理这条记录。", "The existing experiment record could not be read, so nothing was written and the record was left untouched. Deal with that record on this card first.")
        case .wouldOverwriteActiveExperiment(let phase):
            if phase == .prepared {
                return LilaCopy.localized("上一次实验留下了尚未结束的准备记录，本次没有写入任何内容。请先在本卡核对并处理上一轮记录。", "The previous experiment left an unfinished prepared record, so nothing was written. Check and resolve that record on this card first.")
            }
            return LilaCopy.localized("已有一次实验尚未结束，本次没有写入任何内容。先恢复身份或全部回滚再重新开始。", "An experiment run is still open, so nothing was written. Restore the identity or roll back before starting again.")
        case .readBackVerificationFailed:
            return LilaCopy.localized("实验记录写入后回读对不上，已恢复为写入前的内容，本次没有继续。请重试；若反复出现，先导出诊断信息再处理。", "The experiment record failed read-back verification and was restored to its previous contents; nothing further was done. Retry, and if it keeps happening, export diagnostics before going on.")
        }
    }

    /// Presents an experiment-flow failure, translating a
    /// record-store refusal into the card's own copy when that is
    /// what failed.
    private func legacyAIFailed(_ error: Error) {
        if let storeError = error as? LegacyAIExperimentStoreError {
            message = legacyAIExperimentStoreRefusalMessage(storeError)
            log(message ?? "")
        } else {
            failed(error)
        }
    }

    /// True while an experiment record is open (applied, or the
    /// identity already restored with the AI part still in place):
    /// a new run may not stack on top of it.
    var legacyAIExperimentIsOpen: Bool {
        guard let record = legacyAIExperimentRecord else { return false }
        return record.phase == .applied || record.phase == .identityRestored
    }

    /// True when the loaded document currently reads as the
    /// experiment's applied spoof (identity fields at target).
    var legacyAIDeviceReadsSpoofed: Bool {
        guard let snapshot else { return false }
        return LegacyAIExperiment.readsAsApplied(in: snapshot.document)
    }

    /// Why the experiment cannot be started now, or nil when it can.
    var legacyAIExperimentBlockReason: String? {
        guard let snapshot, snapshot.source == .device else {
            return LilaCopy.localized("请先读取设备数据。", "Read the device data first.")
        }
        guard let physical = legacyAIPhysicalIdentity else {
            return LilaCopy.localized("无法读取本机真实硬件身份，实验不能开始。", "The device's real hardware identity could not be read, so the experiment cannot start.")
        }
        if DeviceAIEligibility.isNativeAppleIntelligence(productType: physical.product) {
            return LilaCopy.localized("本机原生支持 Apple Intelligence，不需要这个实验。", "This device supports Apple Intelligence natively; the experiment is not needed.")
        }
        if legacyAIExperimentRecordState.requiresReview {
            return LilaCopy.localized("实验记录无法读取（损坏或格式不支持），请先在本卡处理这条记录，再开始新实验。", "The experiment record cannot be read (damaged or unsupported format). Deal with that record on this card before starting a new experiment.")
        }
        if legacyAIExperimentIsOpen {
            return LilaCopy.localized("已有一次实验开启尚未结束，先恢复身份或全部回滚再重新开始。", "An experiment run is still open. Restore the identity or roll back before starting again.")
        }
        if let record = legacyAIExperimentRecord, record.phase == .prepared {
            return LilaCopy.localized("上一次实验留下了一条尚未结束的准备记录。请先在本卡核对它：写入已生效就转入恢复流程，没有生效才可以放弃。", "The previous experiment left an unfinished prepared record. Check it on this card first: if its write landed, continue into the restore flow; only if it did not may the record be discarded.")
        }
        let cacheProduct = snapshot.document.extra[GestaltKeys.productType] as? String
        if cacheProduct != physical.product {
            return LilaCopy.localized("设备身份已被改动（缓存机型与真实机型不一致）。先恢复原始身份，再开始实验。", "The device identity has already been changed (the cache model disagrees with the real model). Restore the original identity before starting the experiment.")
        }
        if changeCount != 0 {
            return LilaCopy.localized("先应用或放弃当前已暂存的改动，再开始实验。", "Apply or discard the currently staged changes before starting the experiment.")
        }
        return nil
    }

    /// Runs the experiment in one tap: capture the pre-flow record,
    /// take the standard pre-write backup, save the record, then
    /// commit the default write set (region `LL` + the seven AI
    /// keys + the target's three identity fields) through the
    /// reviewed identity transaction. The record is saved BEFORE
    /// the write (phase `.prepared`) and marked `.applied` only
    /// after the commit's verified readback; a failed write leaves
    /// a `.prepared` record that owes no restore and is replaced by
    /// the next run.
    func applyLegacyAIExperiment() async {
        guard !isBusy, let snapshot, snapshot.source == .device else { return }
        if let reason = legacyAIExperimentBlockReason { message = reason; return }
        // Re-read the record at the entry, before anything is
        // captured: a record that turned unreadable, or a leftover
        // prepared record from an earlier run, must stop the run
        // here and route the user to the card's disposition flow —
        // never be discovered by a failed overwrite halfway in.
        refreshLegacyAIExperimentRecord()
        if legacyAIExperimentRecordState.requiresReview || legacyAIExperimentRecord?.phase == .prepared {
            message = legacyAIExperimentBlockReason
                ?? LilaCopy.localized("上一轮实验记录尚未处理完，已拒绝开始，没有写入任何内容。", "The previous experiment record has not been resolved, so the experiment was refused and nothing was written.")
            return
        }
        guard let physical = legacyAIPhysicalIdentity,
              var record = LegacyAIExperimentRecord.capture(from: snapshot.document,
                                                            physicalProductType: physical.product,
                                                            physicalBoard: physical.board,
                                                            preWriteBackupID: "") else {
            message = LilaCopy.localized("实验前状态无法完整记录（有字段不是可记录的类型），已拒绝开始，没有写入任何内容。", "The pre-experiment state could not be recorded exactly, so the experiment was refused and nothing was written.")
            return
        }
        var edited = snapshot.document
        LegacyAIExperiment.stageWriteSet(on: &edited)
        isBusy = true; defer { isBusy = false }
        do {
            let result = try await files.withWriteLease {
                let preWriteBackup = try await BackupEngine.createPreWriteBackup(store: files, snapshot: snapshot, reason: "Before applying")
                record.preWriteBackupID = preWriteBackup.id.uuidString
                record.phase = .prepared
                record.updatedAt = Date()
                try LegacyAIExperimentStore.save(record)
                let committed = try await files.commit(edited, expected: snapshot,
                                                       preWriteBackup: preWriteBackup,
                                                       identityTransaction: LegacyAIExperimentTarget.transaction)
                record.phase = .applied
                record.updatedAt = Date()
                try LegacyAIExperimentStore.save(record)
                return committed
            }
            legacyAIExperimentRecord = record
            await journalCommit(snapshot, result)
            legacyAIExperimentRecordState = .valid(record)
            accept(result); needsRestart = true
            message = LilaCopy.localized("实验开启已写入并回读核对。请重启设备，再到系统设置查看 Apple Intelligence 入口与模型下载；入口出现不等于功能可用，请逐项实际使用验证。", "The experiment write is in and read back. Restart, then check Settings for the Apple Intelligence entry and the model download; an entry appearing does not mean the features work — verify each one by using it.")
            log(message ?? "")
            await reloadBackups()
        } catch {
            // Refresh through the typed read: a record damaged by
            // the failed run must surface as an issue to resolve,
            // never as "no record" (LS-AUDIT-0011). A store refusal
            // is presented in the card's own copy and is never
            // retried over the old record.
            refreshLegacyAIExperimentRecord()
            legacyAIFailed(error); await reloadBackups()
        }
    }

    /// The flow's standard pre-write backup, jointly verified
    /// against the flow record: the backup must belong to this
    /// installation, and its four identity fields must equal the
    /// record's pre-flow values (its product type is the recorded
    /// physical product — the device was unspoofed when the flow
    /// ran). Returns nil, with `message` set, when any check fails:
    /// a backup that disagrees with the record is never consumed.
    private func legacyAIVerifiedFlowBackup() async -> (record: LegacyAIExperimentRecord, backup: BackupRecord, physical: (product: String, board: String))? {
        guard let record = legacyAIExperimentRecord else {
            message = LilaCopy.localized("没有找到实验记录。", "No experiment record was found.")
            return nil
        }
        guard let physical = legacyAIPhysicalIdentity, physical.product == record.physicalProductType else {
            message = LilaCopy.localized("本机真实硬件与实验记录不一致，已拒绝恢复。", "The real hardware disagrees with the experiment record; restore refused.")
            return nil
        }
        do {
            guard let backup = try await files.backups().first(where: { $0.id.uuidString == record.preWriteBackupID }),
                  backup.source == .device, backup.canVerifyOrigin(installation: installationID) else {
                message = LilaCopy.localized("找不到实验开启前的完整备份，已拒绝恢复。", "The pre-experiment backup could not be found; restore refused.")
                return nil
            }
            let backupDocument = try GestaltDocument(data: await files.backupData(backup))
            // The typed check names the first disagreeing field;
            // log it for diagnosis. The gate below (the record's
            // own match check, which the typed check backs) keeps
            // the user copy generic on purpose.
            let flowBackupCheck = record.backupCheck(against: backupDocument)
            if case .backupMismatch(let reason) = flowBackupCheck {
                log("[legacy-ai] pre-flow backup check: \(reason)")
            }
            guard record.matchesPreFlowBackup(backupDocument) else {
                message = LilaCopy.localized("实验记录与开启前的完整备份对不上，已拒绝恢复。", "The experiment record does not match the pre-experiment backup; restore refused.")
                return nil
            }
            return (record, backup, physical)
        } catch { failed(error); return nil }
    }

    /// Restores ONLY the four hardware-identity fields, through the
    /// verified hardware-restore engine consuming the flow's own
    /// pre-write backup. Region `LL` and the seven AI keys stay
    /// exactly as they are — this is the "keep the AI, drop the
    /// spoof" path, and whether the AI survives it is a device
    /// result, not a promise.
    func restoreLegacyAIExperimentIdentity() async {
        guard !isBusy else { return }
        guard let record = legacyAIExperimentRecord, record.phase == .applied else {
            message = LilaCopy.localized("当前没有已开启的实验身份可恢复。", "There is no applied experiment identity to restore.")
            return
        }
        guard changeCount == 0 else {
            message = L("Save or discard your current changes before opening another plist.")
            return
        }
        guard let verified = await legacyAIVerifiedFlowBackup() else { return }
        isBusy = true; defer { isBusy = false }
        do {
            let live = try await files.loadDevice()
            let result = try await files.restoreHardwareIdentity(from: verified.backup, expected: live,
                                                                 physicalProduct: verified.physical.product,
                                                                 physicalBoard: verified.physical.board)
            await journalCommit(live, result)
            accept(result); needsRestart = true
            var updated = record
            updated.phase = .identityRestored
            updated.updatedAt = Date()
            try LegacyAIExperimentStore.save(updated)
            legacyAIExperimentRecord = updated
            legacyAIExperimentRecordState = .valid(updated)
            message = LilaCopy.localized("原始身份已恢复并回读核对，地区与 AI 键保持不变。请重启设备，复验面容 ID、听写与 iMessage，并逐项复测 AI 功能是否保留。", "Original identity restored and read back; region and AI keys are unchanged. Restart, re-test Face ID, dictation and iMessage, and re-check each AI feature.")
            log(message ?? "")
            await reloadBackups()
        } catch { legacyAIFailed(error); await reloadBackups() }
    }

    /// Rolls back everything this flow changed — and only that:
    /// the four identity fields through the hardware-restore engine
    /// (skipped when the identity was already restored), then the
    /// region code and the seven AI keys back to the record's
    /// pre-flow values through a normal commit. The eSIM flags, the
    /// sales suffix, the model number and anything the user changed
    /// independently are outside the record and never touched.
    func rollbackLegacyAIExperiment() async {
        guard !isBusy else { return }
        guard let record = legacyAIExperimentRecord,
              record.phase == .applied || record.phase == .identityRestored else {
            message = LilaCopy.localized("当前没有可回滚的实验记录。", "There is no experiment run to roll back.")
            return
        }
        guard changeCount == 0 else {
            message = L("Save or discard your current changes before opening another plist.")
            return
        }
        isBusy = true; defer { isBusy = false }
        do {
            if record.phase == .applied {
                guard let verified = await legacyAIVerifiedFlowBackup() else { return }
                let live = try await files.loadDevice()
                let restored = try await files.restoreHardwareIdentity(from: verified.backup, expected: live,
                                                                        physicalProduct: verified.physical.product,
                                                                        physicalBoard: verified.physical.board)
                await journalCommit(live, restored)
                accept(restored); needsRestart = true
            }
            if let current = snapshot {
                var edited = current.document
                for (key, before) in record.nonIdentityRollbackValues {
                    edited.set(before?.plistValue, for: key)
                }
                if !edited.matches(current.document) {
                    let result = try await files.withWriteLease {
                        let preWriteBackup = try await BackupEngine.createPreWriteBackup(store: files, snapshot: current, reason: "Before applying")
                        return try await files.commit(edited, expected: current, preWriteBackup: preWriteBackup)
                    }
                    await journalCommit(current, result)
                    accept(result); needsRestart = true
                }
            }
            var updated = record
            updated.phase = .rolledBack
            updated.updatedAt = Date()
            try LegacyAIExperimentStore.save(updated)
            legacyAIExperimentRecord = updated
            legacyAIExperimentRecordState = .valid(updated)
            message = LilaCopy.localized("实验已全部回滚到开启前状态并回读核对。请重启设备，复验面容 ID、听写与 iMessage。", "The experiment is fully rolled back to its pre-experiment state and read back. Restart and re-test Face ID, dictation and iMessage.")
            log(message ?? "")
            await reloadBackups()
        } catch { legacyAIFailed(error); await reloadBackups() }
    }

    /// Disposition step for a leftover `.prepared` record. The
    /// store guard refuses to overwrite such a record, so the user
    /// needs a deliberate way forward that is not "start anyway".
    /// The device itself is the only evidence of whether the
    /// prepared run's write landed: when the live document reads
    /// as the applied spoof, the record is promoted to `.applied`
    /// — a same-run save the store allows — and the card's normal
    /// restore-identity / roll-back entries take over from there.
    /// When it does not read as applied, that run wrote nothing,
    /// and only then is the record marked discardable. This check
    /// never writes identity data and never deletes anything.
    func checkPreparedLegacyAIExperimentRecord() {
        guard let record = legacyAIExperimentRecord, record.phase == .prepared else { return }
        guard snapshot != nil else {
            message = LilaCopy.localized("请先读取设备数据，再核对上一轮记录。", "Read the device data first, then check the previous record.")
            return
        }
        if legacyAIDeviceReadsSpoofed {
            var promoted = record
            promoted.phase = .applied
            promoted.updatedAt = Date()
            do {
                try LegacyAIExperimentStore.save(promoted)
                legacyAIExperimentRecord = promoted
                legacyAIExperimentRecordState = .valid(promoted)
                legacyAIExperimentPreparedWriteDidNotLand = false
                message = LilaCopy.localized("核对结果：上一轮的身份写入已经生效，记录已转入“已开启”状态。现在可以仅恢复身份，或全部回滚。", "Check result: the previous run's identity write did land, so its record is now marked as applied. You can now restore the identity only, or roll back everything.")
            } catch { legacyAIFailed(error) }
        } else {
            legacyAIExperimentPreparedWriteDidNotLand = true
            message = LilaCopy.localized("核对结果：设备当前没有读到上一轮写入的身份，上一轮没有生效。这条准备记录可以放弃，放弃后才能重新开始；放弃不会改动设备上的任何数据。", "Check result: the device does not currently read as the previous run's written identity, so that run did not take effect. Its prepared record may be discarded, and only then can a new experiment start; discarding changes nothing on the device.")
        }
        log(message ?? "")
    }

    /// Deletes the on-disk experiment record, reachable only from
    /// the card's explicit confirmation dialogs and only for a
    /// record that needs review (damaged, unreadable, or an
    /// unsupported format) or a prepared record whose write
    /// demonstrably did not land. Never automatic. It deletes only
    /// the record file: the standard backups in the library are
    /// untouched and no device data is written. If the device is
    /// still spoofed, deleting the record does NOT restore the
    /// identity — the card says so before the user confirms.
    func discardLegacyAIExperimentRecord() {
        let preparedDidNotLand = legacyAIExperimentRecord?.phase == .prepared
            && legacyAIExperimentPreparedWriteDidNotLand
        guard legacyAIExperimentRecordState.requiresReview || preparedDidNotLand else { return }
        do {
            try LegacyAIExperimentStore.deleteRecord()
            refreshLegacyAIExperimentRecord()
            message = LilaCopy.localized("实验记录已删除，备份库里的完整备份没有被动。如果设备当前仍是伪装身份，请先从备份恢复身份，再开始新实验。", "The experiment record was deleted. The full backups in the library were not touched. If the device is still spoofed, restore the identity from a backup before starting a new experiment.")
        } catch { failed(error) }
        log(message ?? "")
    }

    /// Clears and rebuilds the MobileGestalt cache to a clean factory
    /// baseline (Erosion-CN's "清除并重建缓存", reimplemented for
    /// LilaShift's backup model). The current device file is backed up
    /// first, the live cache is deleted so iOS regenerates it from
    /// the hardware on restart, and the loaded document is cleared:
    /// the file does not exist again until the restart, so the user
    /// re-reads after restarting.
    func rebuildCache() async {
        guard !isBusy, let before = snapshot else { return }
        guard changeCount == 0 else {
            message = L("Save or discard your current changes before opening another plist.")
            return
        }
        guard before.source == .device else {
            message = L("Only a live device cache can be rebuilt. Read the device first.")
            return
        }
        isBusy = true; defer { isBusy = false }
        do {
            let record = try await files.rebuildCache(expected: before)
            log("[rebuild-cache] \(record.filename) · \(record.byteCount) bytes · reason=\(record.reason)")
            snapshot = nil; working = nil; choices = [:]
            regionID = "keep"; regionCodeID = "keep"; modelID = "keep"; changesName = false; subtype = 0
            userConfirmedUnverifiedAICombination = false
            cacheOptionChoice = .keep; wapiChoice = .keep
            modelName = ""
            restoredStagedChanges = false
            deleteStagedStateRecord()
            needsRestart = true
            message = L("Cache rebuilt. Restart the device to finish.")
            log(message ?? "")
            await reloadBackups()
        } catch { failed(error); await reloadBackups() }
    }
    func openBackup(_ record: BackupRecord) async {
        guard !isBusy else { return }
        guard changeCount == 0 else {
            message = L("Save or discard your current changes before opening another plist.")
            return
        }
        isBusy = true; defer { isBusy = false }
        do {
            let data = try await files.backupData(record)
            accept(try await files.loadLocal(data: data, name: record.filename, provenance: record.provenance), restoringStagedState: true); status = "Local file opened"
        } catch { failed(error) }
    }
    func deleteBackup(_ record: BackupRecord) async {
        guard !isBusy else { return }
        isBusy = true; defer { isBusy = false }
        do {
            try await files.deleteBackup(record)
            if lastSandboxRestore?.importedRecord?.id == record.id { lastSandboxRestore = nil }
            await reloadBackups()
        } catch { failed(error) }
    }
    func exportBackupArchive(_ records: [BackupRecord]) async -> TemporaryExport? {
        guard !isBusy, !records.isEmpty, records.allSatisfy({ backups.contains($0) }) else { return nil }
        isBusy = true
        defer { isBusy = false }
        do { return try await files.archiveBackups(records, sealingWith: { try DeviceBoundPlist.seal($0) }) }
        catch { failed(error); return nil }
    }
    /// A shareable URL exists only after the bytes on disk pass the picker preflight.
    private func checkedExport(_ data: Data, sealed: Bool, name: String) throws -> TemporaryExport {
        let leaf = (name as NSString).lastPathComponent
        let safe = ["", ".", "..", "/"].contains(leaf) ? "LilaShift.plist" : leaf
        let export = try exportData(data, name: safe)
        do {
            try RestoreEngine.verifyExport(at: export.url, expected: data, sealed: sealed)
            return export
        } catch {
            export.cleanUp()
            throw error
        }
    }

    func exportBackup(_ record: BackupRecord) async -> TemporaryExport? {
        guard !isBusy else { return nil }
        isBusy = true; defer { isBusy = false }
        do {
            guard try await files.backups().contains(record) else { throw GestaltFailure("Backup file not found.") }
            let data = try await files.backupExportData(record, sealingWith: { try DeviceBoundPlist.seal($0) })
            let sealed = record.canVerifyOrigin(installation: installationID) && record.sha256 != nil
            return try checkedExport(data, sealed: sealed, name: record.importedDisplayName ?? record.filename)
        } catch {
            backupFailure(LilaCopy.localized("完整导出或落盘复验未通过，未分享。请检查原件与设备凭证。", "Full export or read-back validation failed. Nothing shared."),
                          stage: "export", category: "verification", size: record.byteCount)
            return nil
        }
    }

    func exportDocument() -> TemporaryExport? {
        guard let doc = preview, let snapshot else { return nil }
        do {
            let plain = try doc.encoded()
            let sealed = snapshot.source == .device || snapshot.ownershipVerified
            let bytes = sealed ? try DeviceBoundPlist.seal(plain) : plain
            return try checkedExport(bytes, sealed: sealed, name: "MobileGestalt-LilaShift.plist")
        } catch { failed(error); return nil }
    }

    /// Exports the current document with the device-identifying
    /// values removed (UDID, serial number, chip ID). The result
    /// is unsealed and explicitly NOT restorable: it has no
    /// recorded digest and no `DeviceBoundPlist` seal, and
    /// `restore` never accepts an unsealed document as a backup.
    /// Use it when a plist must be shared without handing over
    /// this device's identity.
    func exportDocumentDeidentified() -> TemporaryExport? {
        guard let doc = preview else { return nil }
        do {
            let stripped = try DeidentifiedExport.strip(try doc.encoded())
            return try exportData(stripped.data, name: DeidentifiedExport.fileName)
        }
        catch { failed(error); return nil }
    }

    /// The same de-identified export for a backup record: built
    /// from the plain backup bytes, never from the sealed export.
    func exportBackupDeidentified(_ record: BackupRecord) async -> TemporaryExport? {
        do {
            let stripped = try DeidentifiedExport.strip(try await files.backupData(record))
            let base = (record.filename as NSString).deletingPathExtension
            return try exportData(stripped.data, name: base + "-deidentified.plist")
        }
        catch { failed(error); return nil }
    }
    private func exportData(_ data: Data, name: String) throws -> TemporaryExport {
        try TemporaryExport(data: data, name: name)
    }
}
