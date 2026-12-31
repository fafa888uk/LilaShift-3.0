// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// A shared dashboard route composition. The owning root supplies its review
/// action and Advanced tools; no model or store is created here.
struct SharedDashboardDestination<Advanced: View>: View {
    let destination: DashboardV3Destination
    let review: () -> Void
    let openPlist: () -> Void
    let advanced: () -> Advanced

    init(destination: DashboardV3Destination,
         review: @escaping () -> Void, openPlist: @escaping () -> Void,
         @ViewBuilder advanced: @escaping () -> Advanced) {
        self.destination = destination
        self.review = review
        self.openPlist = openPlist
        self.advanced = advanced
    }

    var body: some View {
        switch destination {
        case .unlock:
            cards {
                ChinaUnlockCard { review() }
                ModifiedValuesCard()
            }
        case .aiOnly:
            cards {
                ChinaAIOnlyCard { review() }
                LegacyAIExperimentCard()
                AppleIntelligenceCheckupCard { review() }
            }
        case .siriAIMode:
            cards { ChinaSiriAIModeCard { review() } }
        case .esimRegion:
            cards { ChinaESIMRegionCard(onReviewChanges: review, openPlist: openPlist) }
        case .diagnostics:
            cards {
                LilaIntelligenceCard()
                SmartFaultDiagnosisCard()
                SystemHealthScoreCard()
                DependencyAnalyzerCard()
                DiagnosticsExpansionCard()
                DeviceDiagnosticsCard()
                diagnosticLink(.structuredLog)
                diagnosticLink(.ipaAudit)
                diagnosticLink(.networkProbe)
                W7AppleLensCard()
            }
        case .restore:
            cards {
                RestoreIntelligenceCard()
                DeviceFingerprintCard()
                PostModificationAcceptanceCard()
            }
        case .presets:
            cards {
                diagnosticLink(.presetCatalog)
                FeatureCatalogView().environment(\.usesAuroraCatalogRoutes, true)
                PersonalizationCenterCard()
                SafePatchCard()
            }
        case .advanced:
            advanced()
        case .officialTools:
            OfficialToolsPage()
        case .dvtLocation:
            DVTLocationPage()
        }
    }

    private func cards<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .lilaContentWidth()
        }
        .background(GlassBackground())
        .lilaRefreshRateHint()
        .navigationTitle(destination.pageTitle)
    }

    /// Load details only after navigation, and use the same detail host
    /// as More Tools. In particular, IPA audit already owns its List.
    private func diagnosticLink(_ section: HomeDiagnosticsSectionID) -> some View {
        NavigationLink {
            HomeDiagnosticsDetailPage(section: section)
        } label: {
            GlassCard(cornerRadius: GlassTokens.tileRadius) {
                GlassCategoryTile(title: section.title, detail: section.subtitle,
                                  symbol: section.symbol, tint: .gestaltAccent)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
    }
}
