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
                presetCatalogLink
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
        .navigationTitle(destination.title)
    }

    /// Keep preset eligibility, saved combinations and simulation reachable
    /// without mounting a second searchable catalog on the overview.
    private var presetCatalogLink: some View {
        let section = HomeDiagnosticsSectionID.presetCatalog
        return NavigationLink {
            ScrollView { section.detailContent.padding() }
                .background(GlassBackground())
                .navigationTitle(section.title)
        } label: {
            GlassCard(cornerRadius: GlassTokens.tileRadius) {
                GlassCategoryTile(title: section.title, detail: section.subtitle,
                                  symbol: section.symbol, tint: .gestaltAccent)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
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
                    symbol: HomeDiagnosticsSectionID.ipaAudit.symbol,
                    tint: .gestaltAccent)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
    }
}
