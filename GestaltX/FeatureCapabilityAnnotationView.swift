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
//    (`HomeTokenStatus.verdict` over the current token state —
//    observed only, this never consumes or imports a token), and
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
/// mirrors `HomeTokenCertStatus.read` minus the token-consume
/// step (observing must not mutate token state). Held in a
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
                     signingOverviewStale: Bool) -> FeatureCapabilitySignals {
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
        }
        signals.liveAccessAvailable = liveAccessAvailable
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
        signals.hotd0gTokenUsable = HomeTokenStatus.verdict(
            unsandboxed: Hotd0g.isUnsandboxed,
            savedCount: Hotd0g.savedTokenStrings.count,
            activeCount: Hotd0g.activeTokenPaths.count).isHealthy
        signals.signedAppGroupCount = FeatureCapabilityEntitlementCache.signedGroupCount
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
