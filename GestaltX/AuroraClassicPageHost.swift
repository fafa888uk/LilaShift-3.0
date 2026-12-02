// SPDX-License-Identifier: GPL-3.0-only
// Aurora (5.4.0 draft): hosts the classic dashboard pages inside
// the Aurora interface, so opening a feature executes the real
// page in place — in the Aurora navigation stack, with the tab
// bar still present — instead of switching the whole app to the
// classic interface.
//
// The page compositions below mirror ContentView's
// dashboardDestination(_:) case for case (same cards, same
// order); only the hosting differs. Each host owns a
// GestaltManager + HomeDiagnosticsCache pair, exactly like
// ContentView does for the classic root, and re-reads on appear
// so a page returned to after a change shows fresh state. The
// one destination not hosted here is .advanced: its classic
// content is the Tools tab body, which is coupled to
// ContentView's tab-level state (import/export flows, share
// sheets, four additional models), so the two catalog pages
// that route to it are hosted through AuroraToolGroupHost
// instead, and the dashboard's own Advanced entry keeps the
// classic-interface handover for now: the dashboard's own
// Advanced entry and the two catalog pages that route to it
// (App Launch Images, File Browser).

import SwiftUI

/// Hosts one classic dashboard destination inside Aurora.
struct AuroraClassicPageHost: View {
    let destination: DashboardV3Destination

    @StateObject private var model = GestaltManager()
    @StateObject private var diagnostics = HomeDiagnosticsCache()
    @State private var showsChanges = false
    @State private var sharesFile: TemporaryExport?
    @State private var activeExport: TemporaryExport?
    @State private var didAutoRead = false

    var body: some View {
        page
            .environmentObject(model)
            .environment(\.homeDiagnosticsCache, diagnostics)
            .sheet(item: $sharesFile, onDismiss: {
                activeExport?.cleanUp()
                activeExport = nil
            }) { ShareSheet(export: $0) }
            .sheet(isPresented: $showsChanges) {
                ChangeReviewView().environmentObject(model)
            }
            .alert(L("LilaShift"), isPresented: Binding(
                get: { model.message != nil && !showsChanges },
                set: { if !$0 { model.message = nil } })) {
                Button(L("OK"), role: .cancel) { model.message = nil }
            } message: { Text(model.message ?? "") }
            .navigationDestination(for: DashboardV3Destination.self) { next in
                AuroraClassicPageHost(destination: next)
            }
            .task {
                guard !didAutoRead else { return }
                didAutoRead = true
                if !model.hasDocument {
                    await model.connect(showErrorAlert: false)
                }
                refreshDiagnostics()
            }
            .onAppear {
                if didAutoRead, model.hasDocument, !model.isBusy {
                    Task { await model.connect(showErrorAlert: false) }
                }
                refreshDiagnostics()
            }
            .onChange(of: model.changeCount) { _, _ in refreshDiagnostics() }
    }

    private func refreshDiagnostics() {
        diagnostics.refresh(
            snapshot: model.snapshot, working: model.working,
            backups: model.backups,
            monitorRows: model.monitorRows, monitorSentinel: model.monitorSentinel,
            readAt: model.lastReadAt ?? model.monitorReadAt)
    }

    private func presentShare(_ export: TemporaryExport) {
        guard sharesFile == nil, activeExport == nil else { export.cleanUp(); return }
        activeExport = export
        sharesFile = export
    }

    // The compositions mirror ContentView.dashboardDestination.
    @ViewBuilder
    private var page: some View {
        switch destination {
        case .unlock:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ChinaUnlockCard { showsChanges = true }
                    ModifiedValuesCard()
                }
                .padding()
            }
            .background(GlassBackground())
            .navigationTitle(destination.title)
        case .aiOnly:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ChinaAIOnlyCard { showsChanges = true }
                    AppleIntelligenceCheckupCard { showsChanges = true }
                }
                .padding()
            }
            .background(GlassBackground())
            .navigationTitle(destination.title)
        case .siriAIMode:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ChinaSiriAIModeCard { showsChanges = true }
                }
                .padding()
            }
            .background(GlassBackground())
            .navigationTitle(destination.title)
        case .esimRegion:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ChinaESIMRegionCard { showsChanges = true }
                }
                .padding()
            }
            .background(GlassBackground())
            .navigationTitle(destination.title)
        case .diagnostics:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    LilaIntelligenceCard()
                    SmartFaultDiagnosisCard()
                    SystemHealthScoreCard()
                    DependencyAnalyzerCard()
                    DiagnosticsExpansionCard()
                    DeviceDiagnosticsCard()
                    StructuredLogView()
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
                    NetworkProbeCard()
                    W7AppleLensCard()
                }
                .padding()
            }
            .background(GlassBackground())
            .navigationTitle(destination.title)
        case .restore:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    RestoreIntelligenceCard()
                    DeviceFingerprintCard()
                    PostModificationAcceptanceCard()
                }
                .padding()
            }
            .background(GlassBackground())
            .navigationTitle(destination.title)
        case .presets:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    FeatureCatalogView()
                    PresetCatalogCard()
                    PersonalizationCenterCard()
                    SafePatchCard()
                }
                .padding()
            }
            .background(GlassBackground())
            .navigationTitle(destination.title)
        case .advanced:
            // Not hosted (see the file header); the detail page
            // keeps the classic handover for this one entry.
            LilaEmptyState(
                title: AL("Open in Classic Interface"),
                message: AL("The full feature page lives in the classic interface in this build. Switching keeps all of your data and settings."),
                systemImage: "rectangle.2.swap")
        case .officialTools:
            OfficialToolsPage()
        case .dvtLocation:
            DVTLocationPage()
        }
    }
}

/// The classic tab pages (Fields / Backups / About) hosted in
/// Aurora with the same environment the classic tabs receive.
struct AuroraClassicTabHost: View {
    enum Page {
        case fields
        case backups
        case about
    }

    let page: Page

    @StateObject private var model = GestaltManager()
    @StateObject private var diagnostics = HomeDiagnosticsCache()
    @State private var sharesFile: TemporaryExport?
    @State private var activeExport: TemporaryExport?

    var body: some View {
        content
            .environmentObject(model)
            .environment(\.homeDiagnosticsCache, diagnostics)
            .sheet(item: $sharesFile, onDismiss: {
                activeExport?.cleanUp()
                activeExport = nil
            }) { ShareSheet(export: $0) }
    }

    private func presentShare(_ export: TemporaryExport) {
        guard sharesFile == nil, activeExport == nil else { export.cleanUp(); return }
        activeExport = export
        sharesFile = export
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .fields:
            FieldsView()
        case .backups:
            BackupsView(share: presentShare)
        case .about:
            AboutView()
        }
    }
}

extension LilaFeature {
    /// Dashboard destination this feature can open in place inside Aurora,
    /// if any. Covers the classic dashboard pages the host can carry.
    var auroraHostedDestination: DashboardV3Destination? {
        if let destination = DashboardV3Destination(rawValue: routeID),
           destination != .advanced {
            return destination
        }
        switch id {
        case "page.chinaUnlock", "dashboard.chinaUnlock": return .unlock
        case "page.aiOnly": return .aiOnly
        case "page.siriAIMode": return .siriAIMode
        case "page.esimRegion": return .esimRegion
        case "page.diagnostics": return .diagnostics
        case "page.restoreCenter": return .restore
        case "page.presetManager": return .presets
        case "page.officialTools": return .officialTools
        case "page.dvtLocation": return .dvtLocation
        default: return nil
        }
    }

    /// Classic tab page this feature can open in place inside Aurora, if any.
    var auroraHostedTabPage: AuroraClassicTabHost.Page? {
        switch routeID {
        case "classic:fields": return .fields
        case "classic:backups": return .backups
        case "classic:about": return .about
        default: break
        }
        switch id {
        case "page.fields": return .fields
        case "page.backups": return .backups
        case "page.about": return .about
        default: return nil
        }
    }
}

/// Direct route for a feature tap: opens the feature page itself, in place,
/// with no intermediate detail step. Only features without an in-place page
/// (still in development, or routed to the classic tools page) land on the
/// detail page, which explains the state and offers the way in.
struct AuroraFeatureRouteView: View {
    let feature: LilaFeature

    @AppStorage(LilaUsageStore.recentKey) private var recentRaw = ""

    var body: some View {
        content
            .onAppear {
                recentRaw = LilaUsageStore.recordingUse(of: feature.id, in: recentRaw)
            }
    }

    @ViewBuilder
    private var content: some View {
        if feature.status == .inDevelopment {
            AuroraFeatureDetailView(feature: feature)
        } else if feature.id == "extra.otaUpdateCenter" {
            OTAUpdateView()
        } else if feature.id == "extra.networkHub" || feature.id == "extra.nodeSubscription" {
            NetworkHubProtectedRoot()
        } else if feature.id == "page.ipaAudit" {
            IPAAuditView()
        } else if let destination = feature.auroraHostedDestination {
            AuroraClassicPageHost(destination: destination)
        } else if let page = feature.auroraHostedTabPage {
            AuroraClassicTabHost(page: page)
        } else {
            AuroraFeatureDetailView(feature: feature)
        }
    }
}
