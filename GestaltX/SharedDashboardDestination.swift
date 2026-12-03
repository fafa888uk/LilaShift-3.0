// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// A shared dashboard route composition. The owning root supplies its review
/// action, Advanced tools and presentation mode; no model or store is created here.
struct SharedDashboardDestination<Advanced: View>: View {
    let destination: DashboardV3Destination
    let review: () -> Void
    let advanced: () -> Advanced

    init(destination: DashboardV3Destination,
         review: @escaping () -> Void, @ViewBuilder advanced: @escaping () -> Advanced) {
        self.destination = destination
        self.review = review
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
                AppleIntelligenceCheckupCard { review() }
            }
        case .siriAIMode:
            cards { ChinaSiriAIModeCard { review() } }
        case .esimRegion:
            cards { ChinaESIMRegionCard { review() } }
        case .diagnostics:
            cards {
                LilaIntelligenceCard()
                SmartFaultDiagnosisCard()
                SystemHealthScoreCard()
                DependencyAnalyzerCard()
                DiagnosticsExpansionCard()
                DeviceDiagnosticsCard()
                StructuredLogView()
                auditLink
                NetworkProbeCard()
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
                FeatureCatalogView().environment(\.usesAuroraCatalogRoutes, true)
                PresetCatalogCard()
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
                .padding()
        }
        .background(GlassBackground())
        .navigationTitle(destination.title)
    }

    private var auditLink: some View {
        NavigationLink {
            HomeDiagnosticsSectionID.ipaAudit.detailContent
                .background(GlassBackground())
                .navigationTitle(HomeDiagnosticsSectionID.ipaAudit.title)
                .navigationBarTitleDisplayMode(.inline)
        } label: {
            GlassCard(cornerRadius: GlassTokens.tileRadius) {
                GlassCategoryTile(
                    title: HomeDiagnosticsSectionID.ipaAudit.title,
                    detail: HomeDiagnosticsSectionID.ipaAudit.subtitle,
                symbol: presentation == .classic ? "shield" : HomeDiagnosticsSectionID.ipaAudit.symbol,
                    tint: .gestaltAccent)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
    }
}
