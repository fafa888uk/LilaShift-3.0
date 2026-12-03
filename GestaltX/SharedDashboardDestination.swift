// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// A shared dashboard route composition. The owning root supplies its review
/// action, Advanced tools and presentation mode; no model or store is created here.
struct SharedDashboardDestination<Advanced: View>: View {
    let destination: DashboardV3Destination
    let presentation: DashboardRoutePresentation
    let review: () -> Void
    let advanced: () -> Advanced

    init(destination: DashboardV3Destination, presentation: DashboardRoutePresentation,
         review: @escaping () -> Void, @ViewBuilder advanced: @escaping () -> Advanced) {
        self.destination = destination
        self.presentation = presentation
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
            switch presentation {
            case .classic:
                IPAAuditView()
            case .aurora:
                HomeDiagnosticsSectionID.ipaAudit.detailContent
                    .background(GlassBackground())
                    .navigationTitle(HomeDiagnosticsSectionID.ipaAudit.title)
                    .navigationBarTitleDisplayMode(.inline)
            }
        } label: {
            GlassCard(cornerRadius: GlassTokens.tileRadius) {
                GlassCategoryTile(
                    title: presentation == .classic ? L("IPA Security Audit") : HomeDiagnosticsSectionID.ipaAudit.title,
                    detail: presentation == .classic ? AL("Static audit of an IPA file. The file is never installed or executed.")
                        : HomeDiagnosticsSectionID.ipaAudit.subtitle,
                    symbol: presentation == .classic ? "shield" : HomeDiagnosticsSectionID.ipaAudit.symbol,
                    tint: .gestaltAccent)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
    }
}
