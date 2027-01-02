// SPDX-License-Identifier: GPL-3.0-only
// Feature capability annotation — view-layer wiring (next-version
// item 9). Two pieces:
//
// 1. `FeatureCapabilitySignals.live(...)` builds the resolver's
//    input from the readers that already exist: the cached device
//    report (`HomeDiagnosticsCache.deviceReport`), the manager's
//    live access verdict, the signed entitlements of the running
//    executable (the same read `HomeTokenCertStatus` performs,
//    classified by its pure `classify`), the hotd0g token verdict
//    (`HomeTokenStatus.verdict` over the token state, tiered by
//    the classify snapshot's signing method and judged over the
//    consumed dual-ledger state exactly like the home read —
//    it consumes saved tokens but never imports new ones), and
//    the signed App Group list. The entitlement facts of the
//    running binary cannot change mid-process, so they are read
//    once and cached; everything else is read per build.
//
// 2. The badge and the detail section rendering one
//    `FeatureCapabilityAnnotation`: availability badge,
//    recommendation line, prerequisite rows with their real
//    states, and the evidence line. Undetermined annotations
//    render their static note instead of a verdict — the section
//    never upgrades an unknown into a claim.
import SwiftUI

/// Process-cached entitlement facts of the running build.
/// `HomeTokenCertSnapshot.classify` is pure; the read itself
/// mirrors the classification half of `HomeTokenCertStatus.read`;
/// the token-consume half lives with the verdict in
/// `FeatureCapabilitySignals.live`, which judges the same
/// consumed, dual-ledger state the home card shows. Held in a
/// file-scope namespace because extensions cannot store
/// properties.
private enum FeatureCapabilityEntitlementCache {
    static let signedGroupCount = GXEntitlementsReader.signedAppGroups().count
    static let snapshot: HomeTokenCertSnapshot = {
        var entitlements: [String: Any]?
        if let executable = Bundle.main.executableURL,
           let data = try? Data(contentsOf: executable, options: .mappedIfSafe) {
            entitlements = GXEntitlementsReader.entitlements(inMachOData: data)
                as? [String: Any]
        }
        return HomeTokenCertSnapshot.classify(
            entitlements: entitlements,
            bundleID: Bundle.main.bundleIdentifier ?? "",
            expiry: nil)
    }()
}

extension FeatureCapabilitySignals {

    /// Builds the signals from the live readers. `report` is the
    /// shared diagnostics cache's device report (nil before the
    /// first device read); `liveAccessAvailable` is
    /// `GestaltManager.liveAccessVerdict` at build time.
    /// `signingOverview` / `signingOverviewStale` are the
    /// `SigningCenter` overview snapshot taken by the caller on
    /// the main actor: `SigningCenter` is `@MainActor`, while
    /// this builder is deliberately nonisolated (one caller runs
    /// it in a detached background task), so the overview is
    /// passed in rather than read from the shared centre here.
    static func live(report: LilaDeviceReport?,
                     liveAccessAvailable: Bool?,
                     signingOverview: SigningOverview,
                     signingOverviewStale: Bool,
                     beautifyFacetAccessAvailable: Bool? = nil,
                     beautifyContainerAccessAvailable: Bool? = nil) -> FeatureCapabilitySignals {
        var signals = FeatureCapabilitySignals()
        if let report {
            signals.deviceRead = true
            signals.evaluations = Dictionary(
                uniqueKeysWithValues: report.evaluations.map { ($0.featureID, $0) })
            signals.productType = report.profile.productType.value
            signals.osVersion = report.profile.osVersion.value
            signals.modelNumber = report.profile.modelNumber.value
            signals.esimSentinel = report.profile.osBuild.value.map {
                VersionSentinel.state(forBuild: $0)
            }
            // The same build classification for the
            // file-channel surfaces (app glass, splash lock,
            // PosterBoard): one reading, shared by every
            // annotation that gates on the build.
            signals.fileChannelSentinel = signals.esimSentinel
        }
        signals.liveAccessAvailable = liveAccessAvailable
        // The Beautify Centre probe's measured channel
        // verdicts, when the support centre has been fed them:
        // resolver inputs only — this builder opens no probe of
        // its own for them.
        signals.beautifyFacetAccessAvailable = beautifyFacetAccessAvailable
        signals.beautifyContainerAccessAvailable = beautifyContainerAccessAvailable
        // The same device-language reading the eligibility
        // self-check uses, and the signing overview the support
        // centre already subscribes to — both are existing
        // readings, no new probe is opened here.
        signals.deviceLanguage = Locale.preferredLanguages.first
        let signing = FeatureCapabilitySignals.signingMaterial(
            overview: signingOverview,
            stale: signingOverviewStale)
        signals.signingMaterialUsable = signing.usable
        signals.signingMaterialBlocker = signing.blocker
        let own = FeatureCapabilityEntitlementCache.snapshot
        signals.packetTunnelEntitlement = own.packetTunnel
        signals.siriEntitlement = own.siri
        signals.healthKitEntitlement = own.healthKit
        // The signing method rides along from the same
        // classify snapshot, and the package variant is read
        // off the bundle itself: the tunnel verdicts' Free
        // reason text is chosen from these measured facts,
        // never from a written-down constant. The component
        // name is the tunnel extension's bundle file name,
        // the same one the installed-grants read keys on.
        signals.signingMethod = own.method
        if let plugInsURL = Bundle.main.builtInPlugInsURL,
           let bundled = try? FileManager.default
               .contentsOfDirectory(atPath: plugInsURL.path) {
            signals.tunnelComponentBundled =
                bundled.contains("LilaShiftPacketTunnel.appex")
        }
        // The token verdict, judged with the same full inputs
        // as the home snapshot read (HomeTokenCertStatus.read):
        // consume the saved tokens first — with the same single
        // forced retry — so a saved-but-unconsumed token is not
        // misread as missing; tier by the signing method (a
        // signing that grants by itself — wildcard, bound-bundle,
        // free/dev, per the cached classify snapshot above —
        // must not be reported as a missing token); and pass the
        // real Library coverage, so a token set without Library
        // lands on the neutral .partial instead of reading as
        // fully usable here while the feature pages stay gated.
        // Liveness is judged across BOTH token ledgers: the GX
        // layer consumes the same saved strings at launch and
        // may own the live record, so either ledger's active
        // paths count — the union FacetAccessTier's liveness
        // uses. Judging from the Hotd0g ledger alone, without
        // consuming, reported live tokens as stale here while
        // the home card showed them usable.
        if !Hotd0g.isUnsandboxed, Hotd0g.activeTokenPaths.isEmpty,
           !Hotd0g.savedTokenStrings.isEmpty {
            Hotd0g.consumeSavedTokens()
            if Hotd0g.activeTokenPaths.isEmpty {
                Hotd0g.consumeSavedTokens(force: true)
            }
        }
        let liveTokenPaths = Set(Hotd0g.activeTokenPaths)
            .union(GXSandboxToken.activeTokenPaths())
        signals.hotd0gTokenUsable = HomeTokenStatus.verdict(
            unsandboxed: Hotd0g.isUnsandboxed,
            savedCount: Hotd0g.savedTokenStrings.count,
            activeCount: liveTokenPaths.count,
            libraryCovered: Hotd0g.hasTokenCoverage(
                for: "/private/var/mobile/Library"),
            signingDirect: own.method.grantsWithoutToken).isHealthy
        signals.signedAppGroupCount = FeatureCapabilityEntitlementCache.signedGroupCount
        // Cloud backup state, read from the backup layer's own
        // stored records — the binding token, the confirmed
        // (read-back-verified) upload markers and the pending
        // marker are all local reads; no network probe is
        // opened for a badge. The scope verdict reuses the
        // signing-scope rule over the signed groups; with no
        // groups readable it stays unjudged rather than false.
        let signedGroups = GXEntitlementsReader.signedAppGroups()
        signals.cloudBackupScopeOurs = signedGroups.isEmpty
            ? nil
            : CloudBackupSigningScope.isOurs(signedGroups: signedGroups)
        signals.cloudBackupBound = CloudBackupKeyStore.loadToken() != nil
        let backupDefaults = UserDefaults.standard
        if backupDefaults.double(forKey: CloudBackupAuto.confirmedUploadKey) > 0 {
            signals.cloudBackupConfirmedVersion =
                backupDefaults.integer(forKey: CloudBackupAuto.confirmedVersionKey)
        }
        signals.cloudBackupUploadPending =
            backupDefaults.data(forKey: CloudBackupAuto.pendingUploadKey) != nil
        // DVT pairing record: the pairing store's durable fact
        // (a record exists only after a completed pairing; a
        // Keychain failure reads as unjudged, never as absent).
        // Applicability follows the selected provider resolved
        // the same way the location view model resolves it;
        // the support centre refines both from the live view
        // model, including this process's verify outcome.
        signals.dvtPairingRecordPresent = try? DVTPairingStore().hasPairingFile()
        signals.dvtPairingApplicable = signals.tunnelComponentBundled.map {
            DVTTunnelApp.resolve(
                storedRawValue: UserDefaults.standard.string(forKey: DVTTunnelApp.defaultsKey),
                hasTunnelExtension: $0) == .builtIn
        }
        return signals
    }
}

/// The availability badge for one annotation. Tint follows the
/// unified card's badge tokens: success for available, warning
/// for experimental, danger for unavailable, secondary for
/// undetermined.
struct FeatureCapabilityBadge: View {
    let availability: FeatureCapabilityAvailability

    var body: some View {
        GlassStatusBadge(text: availability.title, tint: tint)
            .accessibilityLabel(availability.title)
    }

    private var tint: Color {
        switch availability {
        case .available: return GlassTokens.successColor
        case .experimental: return GlassTokens.warningColor
        case .unavailable: return GlassTokens.dangerColor
        case .undetermined: return .secondary
        }
    }
}

/// The full annotation section, shown at the top of the unified
/// feature card (the catalog's expanded detail): badge +
/// recommendation, the recommendation's one-line reason, every
/// prerequisite with its real state, and the evidence line.
struct FeatureCapabilityAnnotationSection: View {
    let annotation: FeatureCapabilityAnnotation

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                FeatureCapabilityBadge(availability: annotation.availability)
                Text(annotation.recommendation.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(NativeDesign.ink2)
                Spacer(minLength: 4)
            }
            .accessibilityElement(children: .combine)
            Text(annotation.recommendationReason)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(annotation.prerequisites.enumerated()), id: \.offset) { _, prereq in
                HStack(spacing: 6) {
                    Image(systemName: symbol(for: prereq.satisfied))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(color(for: prereq.satisfied))
                        .accessibilityHidden(true)
                    Text(prereq.title)
                        .font(.caption)
                        .foregroundStyle(NativeDesign.ink)
                    Text(prereq.stateTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                }
                .accessibilityElement(children: .combine)
            }
            if !annotation.evidence.isEmpty {
                Text(annotation.evidence.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if annotation.availability == .undetermined, let note = annotation.staticNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func symbol(for satisfied: Bool?) -> String {
        switch satisfied {
        case true: return "checkmark.circle.fill"
        case false: return "xmark.circle.fill"
        case nil: return "minus.circle"
        }
    }

    private func color(for satisfied: Bool?) -> Color {
        switch satisfied {
        case true: return GlassTokens.successColor
        case false: return GlassTokens.dangerColor
        case nil: return .secondary
        }
    }
}
