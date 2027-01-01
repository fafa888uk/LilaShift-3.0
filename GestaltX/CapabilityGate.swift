// SPDX-License-Identifier: GPL-3.0-only
//
//  CapabilityGate.swift
//  The single three-state verdict layer for feature availability.
//
//  This layer only aggregates and adjudicates: it runs no probes
//  of its own. Every input is a verdict an existing reader already
//  produced — CompatibilityStatus (the MG evaluator line),
//  FeatureCapabilityAvailability (the annotation resolver),
//  HomeTokenStatus (the token line) and the signing snapshot's
//  packet-tunnel / entitlement facts (the L1 signing gate). The
//  fixed pipeline is L1 signing/package gate first, L2 version
//  hard lines as a coarse screen, L3 runtime verdicts last; an L1
//  veto overrides everything below it.
//
//  The needs-prerequisite / blocked boundary is deliberate: what
//  the user can fix on this device (import a token, re-sign with
//  a complete certificate, grant a permission, install the target
//  app, make a backup first) is a prerequisite with an action;
//  only what the user cannot fix (hardware absent, version past
//  a hard line, server-assigned features) is blocked. A probe
//  that could not decide never maps to blocked: the entry stays
//  tappable and the feature verifies again at execution time.
//

import Foundation

enum CapabilityGateState: Equatable, Sendable {
    /// Usable: rendered lit, no gate copy.
    case available
    /// Unusable and not fixable on this device: greyed, with the
    /// reason (wording from the support table, carrying the
    /// device's own version where relevant).
    case blocked(reason: String)
    /// Usable after a step the user can complete here: tappable,
    /// and tapping starts the guided step instead of the feature.
    case needsPrerequisite(PrerequisiteAction)
}

enum PrerequisiteAction: Equatable, Sendable {
    /// Import or regenerate the sandbox token (signing health page).
    case importToken
    /// Re-sign / reinstall with a certificate that carries the
    /// missing entitlement (signing health page).
    case replaceCertificate
    /// A system permission or setting, named for the guide.
    case openSystemSetting(String)
    /// The target app is not installed; payload is its name.
    case installTargetApp(String)
    /// Add a wallet card first.
    case addWalletCard
    /// Back up the current values before writing.
    case makeBackupFirst
    /// Enable the experimental kernel channel in its lab page
    /// (risk acknowledgement first). The channel's own gate lives
    /// in KernelChannel/KernelSession.swift.
    case enableExperimentalChannel
    /// Complete (or re-check) the built-in loopback pairing on
    /// the virtual location page: the pairing record is missing,
    /// or its last verify failed.
    case completePairing
}

struct CapabilityVerdict: Equatable, Sendable {
    let featureID: String
    let state: CapabilityGateState
    /// What was actually read, in the existing evidence style.
    let evidence: [String]
}

/// Cache identity for gate verdicts. Verdicts are invalidated by
/// fingerprint change, never by a time expiry: a re-sign or
/// reinstall changes the entitlements digest, an OS update
/// changes the version, and token state is part of the
/// fingerprint because it can change at runtime.
struct CapabilityContextFingerprint: Hashable, Sendable {
    let bundleID: String
    let entitlementsDigest: String
    let osVersion: String
    let productType: String
    let tokenStateKey: String
    let signingMethodKey: String

    static func tokenKey(_ status: HomeTokenStatus) -> String {
        switch status {
        case .notNeeded: return "notNeeded"
        case .usable: return "usable"
        case .partial(let covered): return "partial-\(covered)"
        case .notNeededForSigning: return "notNeededForSigning"
        case .notImported: return "notImported"
        case .stale: return "stale"
        case .unchecked: return "unchecked"
        }
    }

    static func signingKey(_ method: HomeSigningMethod) -> String {
        switch method {
        case .wildcard: return "wildcard"
        case .randomBundle: return "randomBundle"
        case .boundBundle: return "boundBundle"
        case .freeOrDev: return "freeOrDev"
        case .unread: return "unread"
        }
    }
}

enum CapabilityGate {
    // MARK: - Removed features
    //
    // Features removed by product decision are registered here so
    // a stale id surfacing from an old deep link or a saved layout
    // reads as "removed on purpose", never as a missing rule.

    static let removedFeatureIDs: Set<String> = [
        // The in-app Siri model endpoint check: cancelled by
        // product decision (2027-01-01), entry removed from the
        // catalog in 12a3f0ab.
        "page.siriLLM",
    ]

    static func isRemoved(_ featureID: String) -> Bool {
        removedFeatureIDs.contains(featureID)
    }

    // MARK: - Vocabulary mapping (existing verdicts -> three states)

    /// CompatibilityStatus mapping, fixed once: supported-class
    /// states are available; unsupported is blocked with the
    /// evaluator's own wording; unverified / readFailed are never
    /// blocked — they take the caller's prerequisite when one
    /// exists, and otherwise stay available with verification
    /// deferred to execution time.
    static func map(_ status: CompatibilityStatus,
                    unsupportedReason: String,
                    uncertainPrerequisite: PrerequisiteAction? = nil) -> CapabilityGateState {
        switch status {
        case .nativeSupported, .enabled, .modifiable, .staged, .needsRestart:
            return .available
        case .unsupported:
            return .blocked(reason: unsupportedReason)
        case .unverified, .readFailed:
            if let uncertainPrerequisite { return .needsPrerequisite(uncertainPrerequisite) }
            return .available
        }
    }

    /// Annotation mapping: available and experimental are
    /// available (the experimental badge stays with the
    /// annotation, outside the three states); unavailable is
    /// blocked; undetermined follows the unverified rule.
    static func map(_ availability: FeatureCapabilityAvailability,
                    unavailableReason: String,
                    uncertainPrerequisite: PrerequisiteAction? = nil) -> CapabilityGateState {
        switch availability {
        case .available, .experimental:
            return .available
        case .unavailable:
            return .blocked(reason: unavailableReason)
        case .undetermined:
            if let uncertainPrerequisite { return .needsPrerequisite(uncertainPrerequisite) }
            return .available
        }
    }

    /// Token-channel mapping: a live token (or a signing shape
    /// that needs none) is available; a stale token and a
    /// missing token are fixable on this device, so they are
    /// prerequisites, never blocks; an unchecked token stays
    /// available and is verified at execution time.
    ///
    /// Partial coverage follows the ONE token-health table,
    /// `HomeTokenStatus.isHealthy`, where `.partial` is neutral
    /// (nil): the token is live and imported, only the Library
    /// root is uncovered, and importing another token is not
    /// the remedy for that — the features that actually need
    /// the Library root report their own reason at execution
    /// time. This mapping must never re-derive a different
    /// verdict for a token state than `isHealthy` states.
    static func mapToken(_ status: HomeTokenStatus) -> CapabilityGateState {
        switch status {
        case .notNeeded, .usable, .notNeededForSigning, .unchecked, .partial:
            return .available
        case .stale, .notImported:
            return .needsPrerequisite(.importToken)
        }
    }
}

// MARK: - L1 signing gate (the master gate)

/// The L1 stage: package shape and certificate facts, read once
/// by the signing health line and shared by every surface. When
/// the packet-tunnel entitlement is missing, the whole tunnel
/// group falls together with one shared reason, so the VPN page,
/// the node list and virtual location can never disagree about
/// why they are off.
enum CapabilitySigningGate {
    /// Features that cannot work without a packet tunnel.
    static let tunnelGroupFeatureIDs: [String] = [
        "extra.networkHub",
        "page.dvtLocation",
    ]

    /// The signing health page is the landing spot for every
    /// certificate prerequisite; it is never gated itself.
    static let signingHealthFeatureID = "page.signingHealth"

    static func tunnelMissingReason(isFreePackage: Bool) -> String {
        isFreePackage
            ? LilaCopy.localized("Free 版签名没有隧道权限，VPN、节点连接和虚拟定位都用不了。换带 packet-tunnel 权限的证书重签后即可使用。",
                                 "The Free signing has no packet-tunnel entitlement, so VPN, node connections and virtual location are unavailable. Re-sign with a certificate that carries packet-tunnel to use them.")
            : LilaCopy.localized("当前证书缺 packet-tunnel 权限，VPN、节点连接和虚拟定位都用不了。换权限完整的证书重装后即可使用。",
                                 "This certificate is missing the packet-tunnel entitlement, so VPN, node connections and virtual location are unavailable. Reinstall with a complete certificate to use them.")
    }

    /// The L1 verdicts for the tunnel group. A missing tunnel is
    /// fixable by re-signing, so the state is a prerequisite
    /// (replace the certificate), presented with the shared
    /// reason in the evidence; the surfaces render the reason
    /// from here, never their own copy.
    static func tunnelVerdicts(packetTunnelAvailable: Bool,
                               isFreePackage: Bool) -> [CapabilityVerdict] {
        guard !packetTunnelAvailable else {
            return tunnelGroupFeatureIDs.map {
                CapabilityVerdict(featureID: $0, state: .available,
                                  evidence: ["packet-tunnel present"])
            }
        }
        let reason = tunnelMissingReason(isFreePackage: isFreePackage)
        return tunnelGroupFeatureIDs.map {
            CapabilityVerdict(featureID: $0,
                              state: .needsPrerequisite(.replaceCertificate),
                              evidence: [reason])
        }
    }
}

// MARK: - L2 version hard lines (coarse screen)

/// The central hard-line table. Each line registers its id, the
/// features it screens, a one-line statement of the line and the
/// source file whose implementation is authoritative — the table
/// is a coarse screen only; per-feature verdicts still come from
/// the evaluators named in `source`, so the two cannot drift.
struct CapabilityHardLine: Equatable, Sendable {
    let id: String
    let featureIDs: [String]
    let statement: String
    let source: String
}

enum CapabilityHardLines {
    static let all: [CapabilityHardLine] = [
        CapabilityHardLine(
            id: "esim-write-window",
            featureIDs: ["page.esimWizard"],
            statement: "eSIM profile writes are sentinel-gated, not cut off at a version: builds before 24C5049d (through iOS 27.3 beta 1) write directly, and from 24C5049d on (iOS 27.3 beta 2 and later, including 27.3.1) a write still goes through when the live access lease is measured granted on this device. The wizard and its badge judge that dual condition (sentinel + measured lease) per device, so this line alone never decides; already-written profiles may keep working either way.",
            source: "GestaltX/MGMonitor.swift (VersionSentinel)"),
        CapabilityHardLine(
            id: "system-font-effect-window",
            featureIDs: [],
            statement: "System-font effect channel exists on iOS 27.0–27.2.1 with a matching offsets entry for the device and build. Registered ahead of its surface: the font engine is in tree, the effect channel is not exposed yet.",
            source: "GestaltX/Facet/Core/FacetFontEngine.swift"),
        CapabilityHardLine(
            id: "file-channel-window",
            featureIDs: ["page.appGlass"],
            statement: "The hotd0g / worse_query file channel holds through about iOS 27.3 beta 1 builds.",
            source: "GestaltX/MGMonitor.swift (VersionSentinel.blockedFromBuild)"),
        CapabilityHardLine(
            id: "posterboard-write-window",
            featureIDs: ["page.posterBoard"],
            statement: "PosterBoard writes hold from iOS 26.0 through about 27.3 beta 1 builds.",
            source: "GestaltX/MGMonitor.swift (VersionSentinel)"),
        CapabilityHardLine(
            id: "kernel-channel-window",
            featureIDs: ["page.kernelLab"],
            statement: "The experimental kernel channel exists only on iOS 27.0–27.2.1; any device inside that range may open it, recorded device/build pairs carry the measurement records and unrecorded pairs are labelled untested; sessions are temporary and end with the process or a reboot.",
            source: "KernelChannel/KernelProfileGate.swift"),
        CapabilityHardLine(
            id: "statusbar-route",
            featureIDs: ["page.facetStatusBar"],
            statement: "Status bar uses the archive route on iOS 27 and the classic structure on iOS 26 — a route choice, not a gate.",
            source: "GestaltX/Facet/App/StatusBarTool.swift"),
        CapabilityHardLine(
            id: "device-read-route-window",
            featureIDs: [],
            statement: "Device reading uses the stable query route through iOS 27.2.1 and again from iOS 27.3.1; iOS 27.3.0 alone reads through the parent-authorization race, which succeeds only intermittently. Registered for the record: the route is an access-layer choice, not a per-feature gate, and a granted handle on the stable route still has to prove coverage before it counts as a read.",
            source: "GestaltX/GestaltManager.swift (mgCacheRouteRequired); GestaltX/Splork/GXMGTokenAccess.m (GXMGNeedsRace)"),
    ]

    static func line(forFeature featureID: String) -> CapabilityHardLine? {
        all.first { $0.featureIDs.contains(featureID) }
    }
}
